import AppKit
import CompanionCore
import CryptoKit
import IOKit
import IOKit.hid
import SwiftUI

// MARK: Tablet algılama (sürücü gerekmez, izin gerekmez)

struct DetectedTablet: Identifiable, Hashable {
    enum Link: String { case usb = "USB kablo", bluetooth = "Bluetooth (bağlı)", paired = "Bluetooth (eşleşmiş, şu an bağlı değil)" }
    var name: String
    var vendorID: Int
    var productID: Int
    var serial: String?
    var link: Link
    var address: String?
    var id: String { "\(vendorID):\(productID):\(serial ?? address ?? "")" }
}

enum TabletDetector {
    /// macOS'un aygıt kaydındaki (IORegistry) Wacom HID aygıtları: kabloyla ya da Bluetooth ile o an bağlı olanlar.
    static func connected() -> [DetectedTablet] {
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(kIOHIDDeviceKey), &it) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(it) }
        var out: [String: DetectedTablet] = [:]
        while case let s = IOIteratorNext(it), s != 0 {
            defer { IOObjectRelease(s) }
            func prop(_ k: String) -> Any? { IORegistryEntryCreateCFProperty(s, k as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
            guard let v = prop(kIOHIDVendorIDKey) as? Int, DriverCatalog.vendorIDs.contains(v),
                  let p = prop(kIOHIDProductIDKey) as? Int else { continue }
            let transport = (prop(kIOHIDTransportKey) as? String ?? "").lowercased()
            let t = DetectedTablet(name: prop(kIOHIDProductKey) as? String ?? "Wacom tablet", vendorID: v, productID: p,
                                   serial: (prop(kIOHIDSerialNumberKey) as? String).flatMap { $0.isEmpty ? nil : $0 },
                                   link: transport.contains("bluetooth") ? .bluetooth : .usb)
            out[t.id] = t   // bir tablet birden çok HID arayüzü açar; tekilleştir
        }
        return Array(out.values).sorted { $0.name < $1.name }
    }

    /// Bluetooth ile eşleşmiş Wacom aygıtları (uykudakiler dahil). `system_profiler` ile; yalnız kullanıcı isteyince çağrılır.
    static func pairedBluetooth() -> [DetectedTablet] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        p.arguments = ["SPBluetoothDataType", "-json"]
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let blocks = root["SPBluetoothDataType"] as? [[String: Any]] else { return [] }
        var out: [DetectedTablet] = []
        for b in blocks {
            for (key, link) in [("device_connected", DetectedTablet.Link.bluetooth), ("device_not_connected", .paired)] {
                for entry in b[key] as? [[String: Any]] ?? [] {
                    for (name, raw) in entry {
                        let info = raw as? [String: Any] ?? [:]
                        let vid = (info["device_vendorID"] as? String).flatMap { Int($0.dropFirst(2), radix: 16) }
                        let pid = (info["device_productID"] as? String).flatMap { Int($0.dropFirst(2), radix: 16) }
                        guard vid.map(DriverCatalog.vendorIDs.contains) ?? name.localizedCaseInsensitiveContains("wacom") else { continue }
                        out.append(DetectedTablet(name: name, vendorID: vid ?? 0x056A, productID: pid ?? 0, serial: nil,
                                                  link: link, address: info["device_address"] as? String))
                    }
                }
            }
        }
        return out
    }
}

// MARK: Kurulu sürücü

enum InstalledDriver {
    static let bundle = URL(fileURLWithPath: "/Applications/Wacom Tablet.localized/.Tablet/WacomTabletDriver.app")
    static var version: DriverVersion? {
        (Bundle(url: bundle)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String).flatMap(DriverVersion.init)
    }
    static let wacomCenterPath = "/Applications/Wacom Tablet.localized/Wacom Center.app"
    static var wacomCenterInstalled: Bool { FileManager.default.fileExists(atPath: wacomCenterPath) }
}

// MARK: Kurulum modeli

@MainActor
final class DriverSetupModel: NSObject, ObservableObject {
    static let shared = DriverSetupModel()

    enum Step: Equatable {
        case idle, downloading(Double), verifying(String), ready(URL), installerOpened, failed(String)
    }

    @Published private(set) var catalog: DriverCatalog?
    @Published private(set) var catalogError: String?
    @Published private(set) var tablets: [DetectedTablet] = []
    @Published private(set) var scanningBluetooth = false
    @Published private(set) var installed: DriverVersion? = InstalledDriver.version
    @Published private(set) var step: Step = .idle
    @Published private(set) var downloadSize: Int64?
    @Published var checks: [String] = []
    /// Sürücü kurulduktan sonra Wacom Center çöp kutusuna taşınsın mı (Pro Center yerini tutar)
    @Published var removeWacomCenterAfterInstall = UserDefaults.standard.object(forKey: "removeWacomCenterAfterInstall") as? Bool ?? true {
        didSet { UserDefaults.standard.set(removeWacomCenterAfterInstall, forKey: "removeWacomCenterAfterInstall") }
    }
    @Published private(set) var wacomCenterPresent = InstalledDriver.wacomCenterInstalled
    @Published private(set) var removingWacomCenter = false
    @Published private(set) var wacomCenterMessage: String?

    static var downloadDir: URL {
        SettingsStore.defaultURL.deletingLastPathComponent().appendingPathComponent("Drivers", isDirectory: true)
    }

    private var session: URLSession?
    private var expected: DriverCatalog.Driver?
    private var poll: Timer?

    var os: (Int, Int) { let v = ProcessInfo.processInfo.operatingSystemVersion; return (v.majorVersion, v.minorVersion) }

    /// Seçili tablet: önce bağlı olan, yoksa eşleşmiş.
    var tablet: DetectedTablet? { tablets.first { $0.link != .paired } ?? tablets.first }
    var product: DriverCatalog.Product? { tablet.flatMap { catalog?.product(vendorID: $0.vendorID, productID: $0.productID) } }
    var recommended: DriverCatalog.Driver? { catalog?.bestDriver(for: product, major: os.0, minor: os.1) }

    enum Status { case unknown, notInstalled, upToDate, updateAvailable, unsupportedTablet, noDriverForThisMac }
    var status: Status {
        guard let c = catalog else { return installed == nil ? .notInstalled : .unknown }
        if let p = product, let i = installed, !p.accepts(i), recommended == nil { return .unsupportedTablet }
        guard let r = recommended else { return c.drivers.isEmpty ? .unknown : .noDriverForThisMac }
        guard let i = installed else { return .notInstalled }
        if let p = product, !p.accepts(i) { return .updateAvailable }
        return i < r.version ? .updateAvailable : .upToDate
    }

    func refresh() {
        tablets = mergeTablets(TabletDetector.connected(), tablets.filter { $0.link == .paired })
        installed = InstalledDriver.version
        wacomCenterPresent = InstalledDriver.wacomCenterInstalled
        // Kurulum bittiyse (Yükleyici kapalı, sürücü kurulu) "Yükleyici açık" durumunda kalma
        if step == .installerOpened, installed != nil,
           NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.installer").isEmpty { step = .idle }
        if catalog == nil { loadCatalog() }
    }

    func loadCatalog() {
        catalogError = nil
        var req = URLRequest(url: DriverCatalog.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        req.setValue("WacomCompanion", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { data, resp, err in
            let c = data.flatMap(DriverCatalog.parse)
            DispatchQueue.main.async {
                self.catalog = c
                self.catalogError = c == nil ? "Wacom sürücü listesi alınamadı (\(err?.localizedDescription ?? "geçersiz yanıt"))" : nil
                self.fetchSize()
            }
        }.resume()
    }

    func scanBluetooth() {
        scanningBluetooth = true
        Task.detached(priority: .userInitiated) {
            let paired = TabletDetector.pairedBluetooth()
            await MainActor.run {
                self.tablets = self.mergeTablets(TabletDetector.connected(), paired)
                self.scanningBluetooth = false
                self.fetchSize()
            }
        }
    }

    private func mergeTablets(_ connected: [DetectedTablet], _ paired: [DetectedTablet]) -> [DetectedTablet] {
        // Bağlı bir aygıtın eşleşme kaydını (aynı ürün) tekrar gösterme
        connected + paired.filter { p in p.link == .paired || !connected.contains { $0.productID == p.productID } }
    }

    /// İndirmeden önce dosya boyutu (yalnız başlık isteği).
    func fetchSize() {
        guard let url = recommended?.downloadURL else { downloadSize = nil; return }
        var req = URLRequest(url: url); req.httpMethod = "HEAD"
        URLSession.shared.dataTask(with: req) { _, resp, _ in
            let n = (resp as? HTTPURLResponse)?.expectedContentLength
            DispatchQueue.main.async { self.downloadSize = (n ?? -1) > 0 ? n : nil }
        }.resume()
    }

    // MARK: İndir → doğrula → Yükleyici

    func downloadAndInstall() {
        guard let d = recommended, let url = d.downloadURL else { return }
        expected = d
        checks = []
        step = .downloading(0)
        try? FileManager.default.createDirectory(at: Self.downloadDir, withIntermediateDirectories: true)
        let s = URLSession(configuration: .default, delegate: self, delegateQueue: .main)
        session = s
        var req = URLRequest(url: url); req.setValue("WacomCompanion", forHTTPHeaderField: "User-Agent")
        s.downloadTask(with: req).resume()
    }

    func cancel() {
        session?.invalidateAndCancel(); session = nil
        step = .idle
    }

    fileprivate func downloaded(to tmp: URL, response: URLResponse?) {
        guard let d = expected else { return }
        let dest = Self.downloadDir.appendingPathComponent(d.file)
        try? FileManager.default.removeItem(at: dest)
        do { try FileManager.default.moveItem(at: tmp, to: dest) } catch { step = .failed("Dosya kaydedilemedi: \(error.localizedDescription)"); return }
        let md5Header = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-MD5")
        step = .verifying("Sağlamalar denetleniyor…")
        Task.detached(priority: .userInitiated) {
            let r = Self.verifyAndExtract(dmg: dest, driver: d, md5Base64: md5Header)
            await MainActor.run {
                self.checks = r.checks
                if let pkg = r.pkg {
                    self.step = .ready(pkg)
                } else {
                    self.step = .failed(r.error ?? "Doğrulanamadı")
                }
            }
        }
    }

    /// Dosya bütünlüğü (MD5 + Wacom CRC) → disk görüntüsünü bağla → paketi kopyala → Wacom imzası ve Apple onayı.
    nonisolated static func verifyAndExtract(dmg: URL, driver: DriverCatalog.Driver, md5Base64: String?)
        -> (pkg: URL?, checks: [String], error: String?) {
        var checks: [String] = []
        guard let h = try? FileHandle(forReadingFrom: dmg) else { return (nil, checks, "İndirilen dosya açılamadı") }
        var md5 = Insecure.MD5(), crc = CRC32()
        while let chunk = try? h.read(upToCount: 4 << 20), !chunk.isEmpty { md5.update(data: chunk); crc.update(chunk) }
        try? h.close()
        let md5b64 = Data(md5.finalize()).base64EncodedString()
        if let m = md5Base64 {
            guard m == md5b64 else { return (nil, checks, "Dosya bozuk indi (MD5 sunucudakiyle uyuşmuyor)") }
            checks.append("Dosya eksiksiz indi (MD5 sunucuyla aynı)")
        }
        if let c = driver.crc, c != 0 {
            if crc.checksum == c { checks.append("Wacom listesindeki CRC ile aynı (\(c))") }
            else { checks.append("Not: Wacom listesindeki CRC (\(c)) dosyanınkinden (\(crc.checksum)) farklı; imza denetimi belirleyici") }
        }
        // Disk görüntüsünü salt okunur bağla
        let attach = run("/usr/bin/hdiutil", ["attach", dmg.path, "-nobrowse", "-readonly", "-noautoopen", "-plist"])
        guard attach.status == 0, let plist = try? PropertyListSerialization.propertyList(from: attach.out, format: nil) as? [String: Any],
              let mount = (plist["system-entities"] as? [[String: Any]])?.compactMap({ $0["mount-point"] as? String }).first else {
            return (nil, checks, "Disk görüntüsü açılamadı")
        }
        defer { _ = run("/usr/bin/hdiutil", ["detach", mount, "-quiet"]) }
        let items = (try? FileManager.default.contentsOfDirectory(atPath: mount)) ?? []
        guard let pkgName = items.first(where: { $0.hasSuffix(".pkg") && $0.localizedCaseInsensitiveContains("install") }) ?? items.first(where: { $0.hasSuffix(".pkg") }) else {
            return (nil, checks, "Disk görüntüsünde kurulum paketi yok")
        }
        let pkg = dmg.deletingLastPathComponent().appendingPathComponent(pkgName)
        try? FileManager.default.removeItem(at: pkg)
        do { try FileManager.default.copyItem(at: URL(fileURLWithPath: mount).appendingPathComponent(pkgName), to: pkg) }
        catch { return (nil, checks, "Paket kopyalanamadı: \(error.localizedDescription)") }
        // İmza: Wacom'un Developer ID Installer sertifikası ve Apple onayı
        let sig = run("/usr/sbin/pkgutil", ["--check-signature", pkg.path])
        let text = String(decoding: sig.out, as: UTF8.self)
        guard sig.status == 0, text.contains("Developer ID Installer"), text.contains("(EG27766DY7)") else {
            try? FileManager.default.removeItem(at: pkg)
            return (nil, checks, "Paket Wacom imzalı değil; kurulmayacak")
        }
        checks.append("Wacom imzalı (Developer ID Installer, EG27766DY7)")
        if text.localizedCaseInsensitiveContains("notarization: trusted") || text.localizedCaseInsensitiveContains("trusted by the apple notary") {
            checks.append("Apple onaylı (notarized)")
        }
        return (pkg, checks, nil)
    }

    nonisolated static func run(_ tool: String, _ args: [String]) -> (status: Int32, out: Data) {
        let p = Process(); p.executableURL = URL(fileURLWithPath: tool); p.arguments = args
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return (-1, Data()) }
        let d = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, d)
    }

    /// Apple'ın Yükleyici'sini açar; yönetici parolasını kullanıcı orada girer.
    func openInstaller(_ pkg: URL) {
        NSWorkspace.shared.open(pkg)
        step = .installerOpened
        let before = installed
        poll?.invalidate()
        poll = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { t.invalidate(); return }
                let now = InstalledDriver.version
                // Yükleyici kapanana kadar bekle (kurulum sonu betikleri Wacom Center'ı yeniden açabilir)
                let installerOpen = !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.installer").isEmpty
                if now != before, now != nil, !installerOpen {
                    self.installed = now
                    self.tablets = self.mergeTablets(TabletDetector.connected(), [])
                    self.wacomCenterPresent = InstalledDriver.wacomCenterInstalled
                    self.step = .idle
                    t.invalidate()
                    if self.removeWacomCenterAfterInstall, self.wacomCenterPresent { self.removeWacomCenter() }
                }
            }
        }
    }

    var downloadedBytes: Int64 {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: Self.downloadDir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    /// Wacom Center'ı çöp kutusuna taşır (geri alınabilir). Önce simgeleri ve görselleri yerel kopyaya alır,
    /// açıksa kapatır. Klasör root'a ait olduğu için macOS yönetici parolası ister; parolayı kullanıcı girer.
    /// Sürücü (.Tablet klasörü) ve Wacom Tablet Utility'ye dokunulmaz.
    func removeWacomCenter() {
        guard InstalledDriver.wacomCenterInstalled, !removingWacomCenter else { wacomCenterPresent = InstalledDriver.wacomCenterInstalled; return }
        removingWacomCenter = true
        wacomCenterMessage = nil
        WacomCenterIcons.preserveAll()
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let stamp = Int(Date().timeIntervalSince1970)
        let dest = "\(home)/.Trash/Wacom Center \(stamp).app"
        func q(_ p: String) -> String { "'" + p.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let sh = "/bin/mv \(q(InstalledDriver.wacomCenterPath)) \(q(dest)) && /usr/sbin/chown -R \(getuid()) \(q(dest))"
        let script = "do shell script \"\(sh.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\" with administrator privileges"
        Task.detached {
            WacomEditQueue.quitWacomCenter()
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript"); p.arguments = ["-e", script]
            let pipe = Pipe(); p.standardOutput = pipe; p.standardError = pipe
            var r: (status: Int32, out: Data) = (-1, Data())
            if (try? p.run()) != nil { let d = pipe.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit(); r = (p.terminationStatus, d) }
            let result = r
            await MainActor.run {
                self.removingWacomCenter = false
                self.wacomCenterPresent = InstalledDriver.wacomCenterInstalled
                if !self.wacomCenterPresent {
                    self.wacomCenterMessage = "Wacom Center çöp kutusuna taşındı. Tablet ve Pro Center etkilenmez; geri isterseniz çöp kutusundan Uygulamalar › Wacom Tablet klasörüne sürükleyin."
                } else if result.status != 0 {
                    let e = String(data: result.out, encoding: .utf8) ?? ""
                    self.wacomCenterMessage = e.contains("-128") ? "Vazgeçildi; Wacom Center yerinde." : "Wacom Center kaldırılamadı: \(e.trimmingCharacters(in: .whitespacesAndNewlines))"
                }
            }
        }
    }

    func deleteDownloads() {
        try? FileManager.default.removeItem(at: Self.downloadDir)
        if case .ready = step { step = .idle }
        objectWillChange.send()
    }
}

extension DriverSetupModel: URLSessionDownloadDelegate {
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                                totalBytesWritten w: Int64, totalBytesExpectedToWrite t: Int64) {
        MainActor.assumeIsolated { self.step = .downloading(t > 0 ? Double(w) / Double(t) : 0) }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // Geçici dosya bu çağrıdan sonra silinir; hemen taşı
        let keep = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".dmg")
        try? FileManager.default.moveItem(at: location, to: keep)
        let resp = downloadTask.response
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        MainActor.assumeIsolated {
            guard status == 200 else { self.step = .failed("Wacom sunucusu \(status) döndürdü"); return }
            self.downloaded(to: keep, response: resp)
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, (error as NSError).code != NSURLErrorCancelled else { return }
        MainActor.assumeIsolated { self.step = .failed("İndirme başarısız: \(error.localizedDescription)") }
    }
}

// MARK: Sürücü sayfası

struct DriverPage: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var s = DriverSetupModel.shared

    var body: some View {
        ArrowScrollView {
            VStack(alignment: .leading, spacing: 18) {
                PageHeader(title: "Sürücü", subtitle: "Tableti algılar, Wacom'un resmi listesinden bu tablet ve bu Mac için doğru sürücüyü bulur, indirip doğrular ve kurulumu başlatır.")
                    .padding(.horizontal, -28)
                tabletCard
                driverCard
                if s.installed != nil { afterInstallCard }
                wacomCenterCard
            }
            .padding(28)
        }
        .onAppear { s.refresh() }
    }

    // MARK: Tablet

    private var tabletCard: some View {
        card("Tablet") {
            if s.tablets.isEmpty {
                Label("Tablet bulunamadı", systemImage: "questionmark.circle").foregroundStyle(.orange)
                Text("Tableti USB kablosuyla bağlayın ya da Bluetooth ile bağlıysa bir tuşuna basarak uyandırın. Bluetooth ile eşleştirdiğiniz ama şu an bağlı olmayan tabletler için “Bluetooth eşleşmelerini ara”ya basın.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(s.tablets) { t in
                let p = s.catalog?.product(vendorID: t.vendorID, productID: t.productID)
                HStack(spacing: 12) {
                    Image(systemName: t.link == .usb ? "cable.connector" : "dot.radiowaves.left.and.right")
                        .frame(width: 22).foregroundStyle(t.link == .paired ? Color.secondary : Color.green)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(L(p.map { $0.name + ($0.model.map { " (\($0))" } ?? "") } ?? t.name)).font(.headline)
                        Text([t.link.rawValue, t.serial.map { "seri \($0)" }, String(format: L("USB kimliği %04X:%04X"), t.vendorID, t.productID)]
                            .compactMap { $0 }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary)
                        if s.catalog != nil && p == nil && t.productID != 0 {
                            Text("Bu model Wacom'un listesinde yok; en yeni sürücü önerilir.").font(.caption).foregroundStyle(.orange)
                        }
                    }
                    Spacer()
                    if t.id == s.tablet?.id { Text("seçili").font(.caption).foregroundStyle(Color.accentColor) }
                }
            }
            HStack {
                Button("Yeniden ara") { s.refresh() }
                Button { s.scanBluetooth() } label: {
                    if s.scanningBluetooth { ProgressView().controlSize(.small) } else { Text("Bluetooth eşleşmelerini ara") }
                }.disabled(s.scanningBluetooth)
            }
        }
    }

    // MARK: Sürücü

    private var driverCard: some View {
        card("Wacom sürücüsü") {
            row("Kurulu", s.installed?.text ?? "Kurulu değil")
            row("Bu Mac", "macOS \(s.os.0).\(s.os.1)")
            if let r = s.recommended {
                row("Önerilen", r.version.text + (s.downloadSize.map { " · " + ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? ""))
            } else if let e = s.catalogError {
                Text(L(e)).foregroundStyle(.orange)
                Button("Tekrar dene") { s.loadCatalog() }
            } else if s.catalog == nil {
                HStack { ProgressView().controlSize(.small); Text("Wacom'un sürücü listesi alınıyor…") }
            }
            statusLine
            actionArea
            if let r = s.recommended, let n = r.releaseNotes, let u = URL(string: n) {
                Link("Sürüm notları (Wacom)", destination: u).font(.caption)
            }
            Text("Kaynak: Wacom'un kendi güncelleme listesi (link.wacom.com) ve dosya sunucusu (cdn.wacom.com). İndirilen paket kurulmadan önce Wacom imzası ve Apple onayı denetlenir; kurulumu Apple'ın Yükleyici'si yapar ve yönetici parolasını orada siz girersiniz.")
                .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var statusLine: some View {
        switch s.status {
        case .upToDate: Label("Sürücü güncel; bu tablet için uygun.", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
        case .updateAvailable: Label("Yeni sürücü var: \(s.recommended?.version.text ?? "")", systemImage: "arrow.down.circle.fill").foregroundStyle(Color.accentColor)
        case .notInstalled: Label("Tabletin çalışması için Wacom sürücüsü kurulmalı.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        case .unsupportedTablet: Label("Bu tablet, bu macOS için Wacom'un sürücü listesinde desteklenmiyor.", systemImage: "xmark.octagon").foregroundStyle(.red)
        case .noDriverForThisMac: Label("Wacom'un listesinde bu tablet ve macOS \(s.os.0).\(s.os.1) için sürücü yok.", systemImage: "xmark.octagon").foregroundStyle(.red)
        case .unknown: EmptyView()
        }
    }

    @ViewBuilder private var actionArea: some View {
        switch s.step {
        case .idle:
            if s.recommended != nil, s.status == .notInstalled || s.status == .updateAvailable {
                Button(L(s.installed == nil ? "Sürücüyü indir ve kur" : "Güncellemeyi indir ve kur")) { s.downloadAndInstall() }
                    .buttonStyle(.borderedProminent)
            } else if s.recommended != nil {
                Button("Yine de indirip yeniden kur") { s.downloadAndInstall() }
            }
        case .downloading(let f):
            HStack {
                ProgressView(value: f).frame(width: 300)
                Text("%\(Int(f * 100)) indiriliyor").monospacedDigit()
                Button("Vazgeç") { s.cancel() }
            }
        case .verifying(let m):
            HStack { ProgressView().controlSize(.small); Text(L(m)) }
        case .ready(let pkg):
            checkList
            Button("Kurulumu başlat") { s.openInstaller(pkg) }.buttonStyle(.borderedProminent)
            Text("Apple'ın Yükleyici penceresi açılacak: adımları izleyin, yönetici parolanızı girin. Kurulum bitince bu sayfa kendini günceller.")
                .font(.caption).foregroundStyle(.secondary)
        case .installerOpened:
            checkList
            HStack { ProgressView().controlSize(.small); Text("Yükleyici açık; kurulum bitince sürücü burada görünecek.") }
            if s.installed != nil, s.status == .upToDate { Label("Kuruldu: \(s.installed!.text)", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
        case .failed(let e):
            checkList
            Label(L(e), systemImage: "xmark.octagon.fill").foregroundStyle(.red)
            Button("Tekrar dene") { s.downloadAndInstall() }
        }
        if s.downloadedBytes > 0, !isBusy {
            Button("İndirilen dosyaları sil (\(ByteCountFormatter.string(fromByteCount: s.downloadedBytes, countStyle: .file)))") { s.deleteDownloads() }
                .font(.caption)
        }
    }

    private var isBusy: Bool {
        switch s.step { case .downloading, .verifying: return true; default: return false }
    }

    private var checkList: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(s.checks, id: \.self) { Label($0, systemImage: "checkmark.circle").font(.callout).foregroundStyle(.green) }
        }
    }

    // MARK: Kurulumdan sonra

    private var afterInstallCard: some View {
        card("Kurulumdan sonra") {
            let running = model.bridge.isDriverRunning
            Label(L(running ? "Wacom sürücüsü çalışıyor" : "Wacom sürücüsü çalışmıyor"), systemImage: running ? "checkmark.circle.fill" : "xmark.circle")
                .foregroundStyle(running ? .green : .orange)
            Text(L(model.driverStatus)).font(.caption).foregroundStyle(.secondary)
            Text("macOS, Wacom sürücüsünün kalemi ve tuşları kullanabilmesi için izin ister. Kurulumdan sonra kalem çalışmıyorsa aşağıdaki iki bölümde Wacom ile başlayan öğeleri açın (Wacom Tablet Driver, TabletDriver vb.). Gerekirse Mac'i yeniden başlatın.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Erişilebilirlik izinleri") { open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") }
                Button("Giriş izleme izinleri") { open("x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") }
                Button("Sürücü durumunu yenile") { model.refreshDriver(); s.refresh() }
            }
        }
    }

    // MARK: Wacom Center

    private var wacomCenterCard: some View {
        card("Wacom Center") {
            Text("Sürücü paketi Wacom Center'ı da kurar; kurulumda bunu kapatma seçeneği yok. Tablet için gereken yalnız sürücüdür: Pro Center ayarları doğrudan sürücüye yazar, Wacom Center'a ihtiyaç duymaz.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Toggle("Sürücü kurulunca Wacom Center'ı kaldır", isOn: $s.removeWacomCenterAfterInstall)
            if s.wacomCenterPresent {
                HStack {
                    Button { s.removeWacomCenter() } label: {
                        if s.removingWacomCenter { ProgressView().controlSize(.small) } else { Text("Wacom Center'ı şimdi kaldır") }
                    }.disabled(s.removingWacomCenter)
                    Text("Çöp kutusuna taşınır; geri alınabilir. macOS yönetici parolası ister.").font(.caption).foregroundStyle(.secondary)
                }
            } else if s.installed != nil {
                Label("Wacom Center kurulu değil", systemImage: "checkmark.circle").foregroundStyle(.green)
            }
            if let m = s.wacomCenterMessage { Text(L(m)).font(.caption).fixedSize(horizontal: false, vertical: true) }
        }
    }

    private func open(_ s: String) { if let u = URL(string: s) { NSWorkspace.shared.open(u) } }

    private func row(_ k: String, _ v: String) -> some View {
        HStack { Text(L(k)).foregroundStyle(.secondary).frame(width: 110, alignment: .leading); Text(L(v)).textSelection(.enabled) }
    }

    private func card<C: View>(_ title: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L(title)).font(.title3.weight(.semibold))
            c()
        }
        .padding(18)
        .frame(maxWidth: 760, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.05)))
    }
}
