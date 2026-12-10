import AppKit
import CompanionCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: Wacom yedekleri (Wacom Center ile aynı biçim)

/// `~/Library/Application Support/Wacom/Backups/<ad>.wacomprefs/` klasörü:
/// `com.wacom.wacomtablet.prefs`, `com.wacom.wacomtouch.prefs` (ayar dosyalarının birebir kopyası) ve `version.plist`.
/// (Wacom Center 6.4.15-2 ile oluşturulan yedekten ölçüldü, 2026-12-03.)
enum WacomBackups {
    struct Backup: Identifiable, Hashable {
        var url: URL
        var name: String { url.deletingPathExtension().lastPathComponent }
        var date: Date?
        var version: String?
        var id: URL { url }
    }

    static var dir: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Wacom/Backups", isDirectory: true)
    }
    static var prefsDir: URL { WacomPrefs.defaultURL.deletingLastPathComponent() }
    static let files = ["com.wacom.wacomtablet.prefs", "com.wacom.wacomtouch.prefs"]

    static func list() -> [Backup] {
        let fm = FileManager.default
        let items = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.creationDateKey])) ?? []
        return items.filter { $0.pathExtension == "wacomprefs" }.map { u in
            Backup(url: u, date: try? u.resourceValues(forKeys: [.creationDateKey]).creationDate, version: version(of: u))
        }.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }

    static func version(of u: URL) -> String? {
        guard let d = try? Data(contentsOf: u.appendingPathComponent("version.plist")),
              let p = try? PropertyListSerialization.propertyList(from: d, format: nil) as? [String: Int],
              let a = p["VersionKeyMajor"], let b = p["VersionKeyMinor"], let c = p["VersionKeyVariation"] else { return nil }
        return "\(a).\(b).\(c)" + (p["VersionKeyBuild"].map { "-\($0)" } ?? "")
    }

    static func safeName(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        return t.isEmpty ? "Yedek" : t
    }

    /// Şu anki Wacom ayarlarının yedeği. Aynı ad varsa sonuna sayı eklenir.
    @discardableResult
    static func create(_ name: String) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var target = dir.appendingPathComponent(safeName(name) + ".wacomprefs")
        var i = 2
        while fm.fileExists(atPath: target.path) { target = dir.appendingPathComponent("\(safeName(name)) \(i).wacomprefs"); i += 1 }
        try fm.createDirectory(at: target, withIntermediateDirectories: false)
        for f in files {
            let src = prefsDir.appendingPathComponent(f)
            if fm.fileExists(atPath: src.path) { try fm.copyItem(at: src, to: target.appendingPathComponent(f)) }
        }
        guard fm.fileExists(atPath: target.appendingPathComponent(files[0]).path) else {
            try? fm.removeItem(at: target)
            throw CocoaError(.fileReadNoPermission)
        }
        // Wacom'un version.plist'i: 6.4.15-2 → Major 6, Minor 4, Variation 15, Build 2, Release 5 (Wacom'un yazdığı değer)
        let v = InstalledDriver.version?.parts ?? []
        let plist: [String: Int] = ["VersionKeyMajor": v.count > 0 ? v[0] : 0, "VersionKeyMinor": v.count > 1 ? v[1] : 0,
                                    "VersionKeyVariation": v.count > 2 ? v[2] : 0, "VersionKeyBuild": v.count > 3 ? v[3] : 0,
                                    "VersionKeyRelease": 5]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: target.appendingPathComponent("version.plist"))
        return target
    }

    /// Yedekteki dosyaları Wacom'un klasörüne koyar (sürücü kapalıyken çağrılmalı).
    static func restoreFiles(from b: URL) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: b.appendingPathComponent(files[0]).path) else { throw CocoaError(.fileNoSuchFile) }
        for f in files {
            let src = b.appendingPathComponent(f), dst = prefsDir.appendingPathComponent(f)
            guard fm.fileExists(atPath: src.path) else { continue }
            let data = try Data(contentsOf: src)
            try data.write(to: dst, options: .atomic)
        }
    }

    /// Wacom Center'daki "Reset all settings": ayar dosyaları kaldırılır, sürücü varsayılanlarla yeniden oluşturur.
    static func removePrefsFiles() throws {
        for f in files {
            let u = prefsDir.appendingPathComponent(f)
            if FileManager.default.fileExists(atPath: u.path) { try FileManager.default.removeItem(at: u) }
        }
    }

    static func stamp() -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH.mm"; return f.string(from: Date())
    }
}

// MARK: Sürücü denetimi ve tanılama paketi

enum DriverDiagnostics {
    struct Check: Identifiable { let id = UUID(); let ok: Bool; let title: String; let detail: String }

    static func run(bridge: WacomDriverBridge) -> [Check] {
        var out: [Check] = []
        let v = InstalledDriver.version
        out.append(Check(ok: v != nil, title: "Wacom sürücüsü kurulu", detail: v?.text ?? "Kurulu değil (Sürücü sayfasından kurun)"))
        for (b, n) in [("com.wacom.wacomtablet", "Wacom Tablet Driver"), ("com.wacom.TabletDriver", "TabletDriver")] {
            let running = !NSRunningApplication.runningApplications(withBundleIdentifier: b).isEmpty
            out.append(Check(ok: running, title: "\(n) çalışıyor", detail: running ? "Evet" : "Hayır"))
        }
        let io = DriverSetupModel.run("/usr/bin/pgrep", ["-x", "Wacom_IOManager"]).status == 0
        out.append(Check(ok: io, title: "Wacom_IOManager çalışıyor", detail: io ? "Evet" : "Hayır (tablet verisi gelmez)"))
        let info = try? bridge.tabletInfoSync()
        out.append(Check(ok: info != nil, title: "Sürücü yanıt veriyor", detail: info.map { "\($0.name) · model \($0.model)" } ?? "Yanıt yok"))
        out.append(Check(ok: info?.connected == true, title: "Tablet sürücüye bağlı", detail: info?.connected == true ? "Evet" :
                            "Hayır (kabloyu takın ya da Bluetooth'ta bir tuşa basarak uyandırın)"))
        let hw = TabletDetector.connected()
        out.append(Check(ok: !hw.isEmpty, title: "Tablet macOS'ta görünüyor", detail: hw.map { "\($0.name) · \($0.link.rawValue)" }.joined(separator: ", ").nilIfEmptyText ?? "Hayır"))
        let prefs = FileManager.default.isReadableFile(atPath: WacomPrefs.defaultURL.path)
        out.append(Check(ok: prefs, title: "Wacom ayar dosyası okunabiliyor", detail: prefs ? WacomPrefs.defaultURL.lastPathComponent : "İzin yok ya da dosya yok"))
        return out
    }

    /// Wacom'a ya da desteğe gönderilebilecek tanılama paketi (zip): ayar dosyaları, sürüm, aygıt kaydı, son 1 saatin Wacom günlükleri.
    static func makePackage(to zip: URL, bridge: WacomDriverBridge) throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("WacomTanilama-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }
        for f in WacomBackups.files {
            try? fm.copyItem(at: WacomBackups.prefsDir.appendingPathComponent(f), to: tmp.appendingPathComponent(f))
        }
        var summary = "Pro Tablet Center tanılama — \(Date())\n"
        summary += "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)\n"
        for c in run(bridge: bridge) { summary += "\(c.ok ? "[OK]" : "[!!]") \(c.title): \(c.detail)\n" }
        try summary.write(to: tmp.appendingPathComponent("ozet.txt"), atomically: true, encoding: .utf8)
        let ioreg = DriverSetupModel.run("/usr/sbin/ioreg", ["-r", "-c", "IOHIDDevice", "-l", "-w0"]).out
        let wacomOnly = String(decoding: ioreg, as: UTF8.self).components(separatedBy: "\n+-o ")
            .filter { $0.contains("\"VendorID\" = 1386") || $0.contains("\"VendorID\" = 1329") }.joined(separator: "\n+-o ")
        try wacomOnly.write(to: tmp.appendingPathComponent("aygit-kaydi.txt"), atomically: true, encoding: .utf8)
        let log = DriverSetupModel.run("/usr/bin/log", ["show", "--last", "1h", "--style", "compact", "--predicate",
                                                        "process CONTAINS[c] \"wacom\" OR process == \"TabletDriver\""]).out
        try log.write(to: tmp.appendingPathComponent("gunluk-son-1-saat.txt"))
        try? fm.removeItem(at: zip)
        let r = DriverSetupModel.run("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", tmp.path, zip.path])
        guard r.status == 0 else { throw CocoaError(.fileWriteUnknown) }
    }
}

private extension String { var nilIfEmptyText: String? { isEmpty ? nil : self } }

// MARK: Ayarlar sayfası (Wacom Center › Settings)

struct WacomSettingsPage: View {
    @EnvironmentObject var model: AppModel
    @Binding var prefs: WacomPrefs?
    let go: (DevicePage) -> Void
    @State private var tab: Int = {
        let a = CommandLine.arguments   // doğrulama için: --settings-tab <0|1|2>
        if let i = a.firstIndex(of: "--settings-tab"), a.count > i + 1, let t = Int(a[i + 1]) { return t }
        return 0
    }()

    var body: some View {
        VStack(spacing: 0) {
            if prefs?.values == nil { WacomKeysNotice(prefs: $prefs) }
            Picker("", selection: $tab) {
                Text("Genel ayarlar").tag(0); Text("Cihaz yöneticisi").tag(1); Text("Yedekleme ve geri yükleme").tag(2)
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 520).padding(.top, 18)
            ArrowScrollView {
                Group {
                    switch tab {
                    case 0: GeneralSettingsTab(prefs: $prefs, go: go)
                    case 1: DevicesTab(prefs: prefs)
                    default: BackupTab(prefs: $prefs)
                    }
                }
                .padding(28)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            WacomPendingBar(prefs: $prefs)
        }
    }
}

struct SettingsCard<C: View>: View {
    let title: String
    @ViewBuilder let content: C
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L(title)).font(.title3.weight(.semibold))
            content
        }
        .padding(18)
        .frame(maxWidth: 760, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.05)))
    }
}

// MARK: Genel

private struct GeneralSettingsTab: View {
    @EnvironmentObject var model: AppModel
    @Binding var prefs: WacomPrefs?
    let go: (DevicePage) -> Void
    @ObservedObject private var q = WacomEditQueue.shared
    @ObservedObject private var drv = DriverSetupModel.shared
    @State private var checks: [DriverDiagnostics.Check] = []
    @AppStorage(AppModel.autoFixPressureKey) private var autoFixPressure = true
    @AppStorage(WacomEditQueue.autoApplyKey) private var autoApply = true
    @State private var checking = false
    @State private var confirmDisable = false
    @State private var confirmReset = false
    @State private var note: String?
    @State private var width: CGFloat = 0

    /// Geniş pencerede iki sütun (kaydırma azalır), dar pencerede tek sütun
    var body: some View {
        Group {
            if width >= 1000 {
                HStack(alignment: .top, spacing: 18) {
                    VStack(alignment: .leading, spacing: 18) { leftColumn }.frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .leading, spacing: 18) { rightColumn }.frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                VStack(alignment: .leading, spacing: 18) { leftColumn; rightColumn }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(GeometryReader { g in Color.clear.onAppear { width = g.size.width }.onChange(of: g.size.width) { _, w in width = w } })
        .onAppear { drv.refresh() }
        .alert("Tüm ExpressKey'ler kapatılsın mı?", isPresented: $confirmDisable) {
            Button("Yedekle ve kapat", role: .destructive) { disableAll() }
            Button("Vazgeç", role: .cancel) {}
        } message: { Text("Bütün profillerde tuş ve kadran görevleri silinir. Önce “ExpressKey'ler kapatılmadan önce” adlı bir yedek alınır.") }
        .alert("Tüm Wacom ayarları sıfırlansın mı?", isPresented: $confirmReset) {
            Button("Yedekle ve sıfırla", role: .destructive) { reset() }
            Button("Vazgeç", role: .cancel) {}
        } message: { Text("Wacom'un bütün ayarları varsayılana döner; sürücü yeniden başlar. Önce “Sıfırlamadan önce” adlı bir yedek alınır.") }
    }

    @ViewBuilder private var leftColumn: some View {
            SettingsCard(title: "Dil") { LanguagePicker() }
            SettingsCard(title: "Wacom'a uygulama") {
                Toggle("Değişiklikleri Wacom'a hemen uygula", isOn: $autoApply)
                Text("Açıkken tuş, kalem ve kadran değişiklikleri 1 sn sonra kendiliğinden yazılır (sürücü ~3 sn yeniden başlar). Kapalıyken alttaki “Wacom'a uygula” ile birlikte yazılır.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            SettingsCard(title: "Yazılım güncellemeleri") {
                HStack {
                    switch drv.status {
                    case .upToDate: Label("Wacom sürücüsü güncel (\(drv.installed?.text ?? ""))", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                    case .updateAvailable: Label("Yeni sürücü var: \(drv.recommended?.version.text ?? "")", systemImage: "arrow.down.circle.fill").foregroundStyle(Color.accentColor)
                    case .notInstalled: Label("Wacom sürücüsü kurulu değil", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    default: Label("Sürücü durumu: \(drv.installed?.text ?? "bilinmiyor")", systemImage: "info.circle")
                    }
                    Spacer()
                    Button("Sürücü sayfası") { go(.driver) }
                }
            }
            SettingsCard(title: "Genel ayarlar") {
                Text("Bu ayarlar tüm tabletler, kalemler ve uygulamalar için geçerlidir.").font(.caption).foregroundStyle(.secondary)
                if InstalledDriver.wacomCenterInstalled {
                    toggle("Wacom Center da açılsın", key: "WCAutoStart", hint: "Kapalıyken (önerilen) Wacom Center hiç açılmaz; tablet ve kalem yalnız Wacom sürücüsü ve Pro Center ile çalışır.")
                }
                toggle("Kablosuz tabletin pil durumunu menü çubuğunda göster", key: "ShowSystemTrayIcon", hint: "Wacom'un menü çubuğu simgesi.")
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Wacom Experience Program")
                        Spacer()
                        Button("Wacom'un onay penceresini aç") {
                            NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications/Wacom Tablet.localized/.Tablet/Wacom Experience Program.app"))
                        }
                    }
                    Text("Wacom'a anonim kullanım verisi gönderme onayı. Veri paylaşımı olduğu için Pro Center bunu sizin yerinize açıp kapatmaz; Wacom'un kendi penceresinde karar verirsiniz.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Divider()
                Button("Tüm ExpressKey'leri kapat…") { confirmDisable = true }
                Text("Tüm profillerde bütün tuşlar ve kadran modları kapanır, kısayollar silinir. Önce otomatik yedek alınır; geri dönmek için Yedekleme sekmesinden geri yükleyin.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let n = note { Text(L(n)).foregroundStyle(Color.accentColor) }
    }

    @ViewBuilder private var rightColumn: some View {
        WacomSections(prefs: $prefs, sections: [.tablet])
        PhotoshopBridgeCard()
            SettingsCard(title: "Sorun giderme") {
                HStack {
                    Button { runCheck() } label: { checking ? AnyView(ProgressView().controlSize(.small)) : AnyView(Text("Sürücü denetimi")) }
                    Button("Sürücüyü yeniden başlat") { restart() }.disabled(q.busy)
                    Button("Tanılama paketi oluştur…") { makePackage() }
                    Link("Wacom desteği", destination: URL(string: "https://support.wacom.com/hc/")!)
                }
                ForEach(checks) { c in
                    HStack(alignment: .top) {
                        Image(systemName: c.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").foregroundStyle(c.ok ? .green : .orange)
                        VStack(alignment: .leading, spacing: 0) { Text(L(c.title)); Text(L(c.detail)).font(.caption).foregroundStyle(.secondary) }
                    }
                }
                Toggle("Basınç kaybolursa sürücüyü kendiliğinden yeniden başlat", isOn: $autoFixPressure)
                Text("Kalem ucu değdiği halde art arda iki vuruşta hiç basınç gelmezse (genelde uykudan sonra olur) Pro Center bunu fark eder ve Wacom sürücüsünü yeniden başlatır; en fazla 5 dakikada bir. Kapalıyken yalnız uyarı gösterir.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Divider()
                Text("Tanılama paketi; Wacom ayar dosyalarını, sürüm bilgisini, aygıt kaydını ve son bir saatin Wacom günlüklerini tek bir zip dosyasına koyar. Sürücü günlüğünü açıp kapatmak Wacom'un iç iletişim kanalıyla yapılır; dosyada tutulmadığı için Pro Center'dan değiştirilemez.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Divider()
                Button("Tüm ayarları sıfırla…", role: .destructive) { confirmReset = true }
                Text("Wacom'un tüm ayarları (uygulama profilleri, tuşlar, kalem, eşleme) fabrika ayarlarına döner. Önce otomatik yedek alınır.")
                    .font(.caption).foregroundStyle(.secondary)
            }
    }

    private func toggle(_ title: String, key: String, hint: String) -> some View {
        let pend = q.pendingValue(.root, [key])
        let cur = pend ?? prefs?.value("root", [key])
        return VStack(alignment: .leading, spacing: 2) {
            Toggle(L(title), isOn: Binding(get: { (cur ?? "true") == "true" },
                                        set: { q.add(.value(anchor: .root, bundleID: nil, path: [key], value: $0 ? "true" : "false", type: "bool")) }))
            Text(L(hint)).font(.caption).foregroundStyle(.secondary)
            if pend != nil { Label("Uygulanmayı bekliyor", systemImage: "clock").font(.caption).foregroundStyle(Color.accentColor) }
        }
    }

    private func runCheck() {
        checking = true
        let b = model.bridge
        DispatchQueue.global(qos: .userInitiated).async {
            let r = DriverDiagnostics.run(bridge: b)
            DispatchQueue.main.async { checks = r; checking = false }
        }
    }

    private func restart() {
        note = "Wacom sürücüsü yeniden başlatılıyor…"
        DispatchQueue.global(qos: .userInitiated).async {
            WacomEditQueue.restartDriverNow()
            Thread.sleep(forTimeInterval: 3)
            DispatchQueue.main.async { note = "Wacom sürücüsü yeniden başlatıldı."; model.refreshDriver(); runCheck() }
        }
    }

    private func makePackage() {
        let p = NSSavePanel()
        p.nameFieldStringValue = "Wacom tanılama \(WacomBackups.stamp()).zip"
        p.allowedContentTypes = [.zip]
        guard p.runModal() == .OK, let url = p.url else { return }
        note = "Tanılama paketi hazırlanıyor…"
        let b = model.bridge
        DispatchQueue.global(qos: .userInitiated).async {
            let r = Result { try DriverDiagnostics.makePackage(to: url, bridge: b) }
            DispatchQueue.main.async {
                switch r {
                case .success: note = "Tanılama paketi kaydedildi: \(url.lastPathComponent)"; NSWorkspace.shared.activateFileViewerSelecting([url])
                case .failure(let e): note = "Paket oluşturulamadı: \(e.localizedDescription)"
                }
            }
        }
    }

    private func disableAll() {
        do { try WacomBackups.create("ExpressKey'ler kapatılmadan önce \(WacomBackups.stamp())") }
        catch { note = "Yedek alınamadı; işlem yapılmadı (\(error.localizedDescription))"; return }
        q.add(.disableAllExpressKeys)
        q.apply(bridge: model.bridge) { p in if let p { prefs = p } }
    }

    private func reset() {
        do { try WacomBackups.create("Sıfırlamadan önce \(WacomBackups.stamp())") }
        catch { note = "Yedek alınamadı; sıfırlanmadı (\(error.localizedDescription))"; return }
        q.runFileOperation("Wacom ayarları sıfırlandı", bridge: model.bridge, { try WacomBackups.removePrefsFiles() }) { p in
            prefs = p; model.refreshDriver()
        }
    }
}

// MARK: Cihaz yöneticisi

private struct DevicesTab: View {
    let prefs: WacomPrefs?
    @ObservedObject private var q = WacomEditQueue.shared
    @ObservedObject private var drv = DriverSetupModel.shared
    @State private var tabletName = ""
    @State private var penName = ""

    private var defaultPen: String { "Pro Pen 3" }
    private var currentTablet: String { q.pendingValue(.tablet, ["TabletName"]) ?? prefs?.value("tablet", ["TabletName"]) ?? "" }
    private var currentPen: String {
        let v = q.pendingValue(.allTransducers, ["TransducerName"]) ?? prefs?.value("transducer", ["TransducerName"]) ?? ""
        return v.hasPrefix("\\~") || v.isEmpty ? defaultPen : v   // "\~115:0" = Wacom'un varsayılan adı
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsCard(title: "Bağlı cihazlar") {
                Text("Cihaza ve kaleme kendi adınızı verebilirsiniz; ad Wacom sürücüsünde görünür.").font(.caption).foregroundStyle(.secondary)
                deviceRow(icon: "rectangle.on.rectangle", title: "Tablet", detail: tabletDetail, name: $tabletName, current: currentTablet,
                          defaultName: prefs?.value("tablet", ["DefaultTabName"]) ?? "Intuos Pro M") { n in
                    q.add(.value(anchor: .tablet, bundleID: nil, path: ["TabletName"], value: n, type: "string"))
                }
                Divider()
                deviceRow(icon: "applepencil", title: "Kalem", detail: "Pro Pen 3", name: $penName, current: currentPen, defaultName: defaultPen) { n in
                    // Varsayılan ad Wacom'un kaynak göstergesiyle yazılır
                    let v = n == defaultPen ? (prefs?.value("transducer", ["DefaultTransName"]) ?? "\\~115:0") : n
                    q.add(.value(anchor: .allTransducers, bundleID: nil, path: ["TransducerName"], value: v, type: "string"))
                }
                Text("“Cihazı unut” ve “Kalemi unut” Pro Center'da yok: bağlı cihaz Wacom'da da unutulamaz; kalemin ayarlarını sıfırlamak için Genel › Tüm ayarları sıfırla ya da yedekten geri yükleme kullanılabilir.")
                    .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            SettingsCard(title: "Cihaz kaydı") {
                Text("Wacom hesabınızda cihazı kaydederek garanti ve yazılım tekliflerini görebilirsiniz.").font(.caption).foregroundStyle(.secondary)
                Link("Wacom hesabında kaydet", destination: URL(string: "https://account.wacom.com/")!)
            }
        }
        .onAppear { tabletName = currentTablet; penName = currentPen; drv.refresh() }
    }

    private var tabletDetail: String {
        let t = drv.tablet
        let model = drv.product?.model ?? "PTK670"
        return [model, t?.link.rawValue, t?.serial.map { "seri \($0)" }].compactMap { $0 }.joined(separator: " · ")
    }

    private func deviceRow(icon: String, title: String, detail: String, name: Binding<String>, current: String, defaultName: String,
                           save: @escaping (String) -> Void) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.title2).frame(width: 30)
            VStack(alignment: .leading, spacing: 6) {
                Text(L(title)).font(.caption).foregroundStyle(.secondary)
                Text(L(current.isEmpty ? defaultName : current)).font(.headline)
                Text(L(detail)).font(.caption).foregroundStyle(.secondary)
                HStack {
                    TextField("Ad", text: name).textFieldStyle(.roundedBorder).frame(width: 260)
                    Button("Uygula") { save(name.wrappedValue.trimmingCharacters(in: .whitespaces).isEmpty ? defaultName : name.wrappedValue) }
                        .disabled(name.wrappedValue == current)
                    Button("Varsayılan") { name.wrappedValue = defaultName; save(defaultName) }
                }
            }
        }
    }
}

// MARK: Yedekleme ve geri yükleme

private struct BackupTab: View {
    @EnvironmentObject var model: AppModel
    @Binding var prefs: WacomPrefs?
    @ObservedObject private var q = WacomEditQueue.shared
    @State private var backups = WacomBackups.list()
    @State private var newName = ""
    @State private var renaming: URL?
    @State private var renameText = ""
    @State private var restoreTarget: WacomBackups.Backup?
    @State private var note: String?
    @AppStorage(AutoBackup.enabledKey) private var autoBackup = true

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsCard(title: "Yedekler") {
                Text("Şu anki Wacom ayarlarını yedekleyin ya da önceki bir yedeği geri yükleyin. Yedekler Wacom'un yedek klasöründe ve biçiminde tutulur.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    TextField("Yeni yedeğin adı", text: $newName).textFieldStyle(.roundedBorder).frame(width: 280)
                    Button("Yeni yedek") { create() }.buttonStyle(.borderedProminent)
                }
                if backups.isEmpty { Text("Henüz yedek yok.").foregroundStyle(.secondary) }
                ForEach(backups) { b in
                    HStack(spacing: 10) {
                        Image(systemName: "externaldrive").foregroundStyle(.secondary)
                        if renaming == b.url {
                            TextField("", text: $renameText).textFieldStyle(.roundedBorder).frame(width: 260).onSubmit { rename(b) }
                            Button("Kaydet") { rename(b) }
                            Button("Vazgeç") { renaming = nil }
                        } else {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(L(b.name))
                                Text([b.date.map { $0.formatted(date: .abbreviated, time: .shortened) }, b.version.map { "sürücü \($0)" }]
                                    .compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Button("Geri yükle") { restoreTarget = b }.disabled(q.busy)
                        Button { renaming = b.url; renameText = b.name } label: { Image(systemName: "pencil") }.help("Yeniden adlandır")
                        Button { trash(b) } label: { Image(systemName: "trash") }.help("Çöp sepetine taşı")
                    }
                }
            }
            SettingsCard(title: "Otomatik yedek") {
                Toggle("Wacom ayarları değişince otomatik yedek al", isOn: $autoBackup)
                Text("Açılışta ve 6 saatte bir bakılır; Wacom ayarları, sürücü ya da macOS sürümü değiştiyse \"Otomatik …\" adlı bir yedek alınır. En yeni 10 otomatik yedek tutulur, eskileri çöp sepetine gider. Pro Center'ın kendi ayarları da aynı adla ayrı klasöre kopyalanır.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Şimdi kontrol et") {
                        AutoBackup.run(reason: "elle", force: false) { u in
                            note = u.map { "Yedek alındı: \($0.deletingPathExtension().lastPathComponent)" } ?? "Son yedekten beri değişiklik yok."
                            backups = WacomBackups.list()
                        }
                    }
                    Button("Pro Center ayar kopyalarını göster") {
                        try? FileManager.default.createDirectory(at: AutoBackup.companionDir, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(AutoBackup.companionDir)
                    }
                }
            }
            SettingsCard(title: "Wacom Center'dan aktar") {
                Text("Daha önce Wacom Center ile yaptığınız ayarları Pro Center'a almak için. Wacom Center gerekmez; yalnız aktarırken kullanılır.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Button("Bu Mac'teki Wacom ayarlarını oku") {
                            if let p = WacomPrefs.readFromWacom() { try? p.saveCache(); prefs = p; note = "Wacom ayarları okundu: tuşlar, kadranlar, kalem ve uygulama profilleri Pro Center'da." }
                            else { note = "Okunamadı (Wacom sürücüsü kurulu mu? İzin istenirse “İzin Ver” deyin)." }
                        }
                        Text("tuşlar, kadranlar, kalem, uygulama profilleri").font(.caption).foregroundStyle(.secondary)
                    }
                    HStack {
                        Button("Wacom Center yedeğini içe aktar…") { importBackup() }
                        Text("başka bir Mac'ten ya da eski bir sürücüden .wacomprefs; sonra listeden “Geri yükle”").font(.caption).foregroundStyle(.secondary)
                    }
                    Button("Yedek klasörünü aç") {
                        try? FileManager.default.createDirectory(at: WacomBackups.dir, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(WacomBackups.dir)
                    }
                }
            }
            if let n = note { Text(L(n)).foregroundStyle(Color.accentColor) }
        }
        .onAppear { backups = WacomBackups.list() }
        .alert("“\(restoreTarget?.name ?? "")” geri yüklensin mi?", isPresented: Binding(get: { restoreTarget != nil }, set: { if !$0 { restoreTarget = nil } })) {
            Button("Geri yükle", role: .destructive) { if let b = restoreTarget { restore(b) } }
            Button("Vazgeç", role: .cancel) {}
        } message: { Text("Şu anki Wacom ayarlarının yerine bu yedek geçer; sürücü yeniden başlar. Önce şu anki ayarların yedeği alınır.") }
    }

    private func create() {
        do {
            let u = try WacomBackups.create(newName.isEmpty ? "Yedek \(WacomBackups.stamp())" : newName)
            newName = ""; note = "Yedek alındı: \(u.deletingPathExtension().lastPathComponent)"
        } catch { note = "Yedek alınamadı: \(error.localizedDescription)" }
        backups = WacomBackups.list()
    }

    private func rename(_ b: WacomBackups.Backup) {
        let dst = WacomBackups.dir.appendingPathComponent(WacomBackups.safeName(renameText) + ".wacomprefs")
        if dst != b.url {
            do { try FileManager.default.moveItem(at: b.url, to: dst) } catch { note = "Ad değiştirilemedi: \(error.localizedDescription)" }
        }
        renaming = nil; backups = WacomBackups.list()
    }

    private func trash(_ b: WacomBackups.Backup) {
        do { try FileManager.default.trashItem(at: b.url, resultingItemURL: nil); note = "“\(b.name)” çöp sepetine taşındı." }
        catch { note = "Silinemedi: \(error.localizedDescription)" }
        backups = WacomBackups.list()
    }

    private func restore(_ b: WacomBackups.Backup) {
        do { try WacomBackups.create("Geri yüklemeden önce \(WacomBackups.stamp())") }
        catch { note = "Şu anki ayarlar yedeklenemedi; geri yükleme yapılmadı (\(error.localizedDescription))"; return }
        let src = b.url
        q.runFileOperation("“\(b.name)” geri yüklendi", bridge: model.bridge, { try WacomBackups.restoreFiles(from: src) }) { p in
            prefs = p; backups = WacomBackups.list(); model.refreshDriver()
        }
    }

    private func importBackup() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.allowsMultipleSelection = false
        p.message = "Bir .wacomprefs yedeği seçin"
        guard p.runModal() == .OK, let u = p.url else { return }
        guard FileManager.default.fileExists(atPath: u.appendingPathComponent(WacomBackups.files[0]).path) else {
            note = "Bu klasör bir Wacom yedeği değil (com.wacom.wacomtablet.prefs yok)"; return
        }
        let dst = WacomBackups.dir.appendingPathComponent(WacomBackups.safeName(u.deletingPathExtension().lastPathComponent) + ".wacomprefs")
        do {
            try FileManager.default.createDirectory(at: WacomBackups.dir, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: dst.path) { note = "Aynı adda yedek zaten var"; return }
            try FileManager.default.copyItem(at: u, to: dst); note = "İçe aktarıldı: \(dst.deletingPathExtension().lastPathComponent)"
        } catch { note = "İçe aktarılamadı: \(error.localizedDescription)" }
        backups = WacomBackups.list()
    }
}


/// Uygulama dili: Sistem / Türkçe / English. Değişiklik yeniden açılışta geçerli olur.
struct LanguagePicker: View {
    @State private var lang = AppLanguage.current
    @State private var changed = false
    var body: some View {
        HStack(spacing: 12) {
            Picker("Uygulama dili", selection: $lang) {
                ForEach(AppLanguage.allCases) { Text(verbatim: $0.title).tag($0) }
            }
            .frame(width: 300)
            .onChange(of: lang) { _, v in AppLanguage.set(v); changed = true }
            if changed {
                Button("Şimdi yeniden başlat") { AppLanguage.relaunch() }.buttonStyle(.borderedProminent)
            }
            Spacer()
        }
        if changed {
            Text("Dil, Pro Center yeniden açılınca değişir. Uygulanmamış Wacom değişiklikleri varsa önce uygulayın.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
