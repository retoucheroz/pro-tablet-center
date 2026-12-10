import AppKit
import CompanionCore
import SwiftUI

/// ExpressKey/kadran atama değişikliklerini biriktirir ve tek seferde Wacom'a yazar.
/// Sıra: dosyayı oku → günlük yedek → sürücüyü kapat → (dosya değiştiyse yeniden uygula) → yaz → sürücüyü başlat → doğrula.
/// macOS, Wacom'un klasörüne yazmak için bir kez "başka uygulamanın verileri" izni sorar.
@MainActor
final class WacomEditQueue: ObservableObject {
    static let shared = WacomEditQueue()
    @Published private(set) var pending: [WacomPrefsEditor.Edit] = []
    @Published private(set) var busy = false
    /// Uygulama sürücüyü yeniden başlatıyor (anında yazılamayan değişiklik var)
    @Published private(set) var restarting = false
    @Published var message: String?
    @Published var failed = false
    /// Son uygulamadan sonra okunan Wacom ayarları (sayfalar kendi kopyalarını bununla yeniler)
    @Published private(set) var lastApplied: WacomPrefs?
    /// Otomatik uygulama için sürücü köprüsü (AppModel açılışta verir)
    var bridge: WacomDriverBridge?
    static let autoApplyKey = "wacomAutoApply"
    /// Değişiklikler kısa bir beklemeden sonra kendiliğinden Wacom'a yazılsın (varsayılan açık)
    var autoApply: Bool { UserDefaults.standard.object(forKey: Self.autoApplyKey) as? Bool ?? true }
    private var autoWork: DispatchWorkItem?
    /// Kaydırıcı sürüklenirken her adımda sürücü yeniden başlamasın: son değişiklikten bu kadar sonra uygulanır
    static let autoDelay: TimeInterval = 1.2

    func add(_ e: WacomPrefsEditor.Edit) {
        defer { scheduleAutoApply() }
        // Henüz yazılmamış bir profil silinirse: ekleme ve o profile ait bekleyen düzenlemeler birlikte düşer
        if case .removeApp(let b) = e, pending.contains(where: { if case .addApp(b, _, _) = $0 { return true }; return false }) {
            pending.removeAll { Self.bundle(of: $0) == b }
            message = nil
            return
        }
        pending.removeAll { Self.target($0) == Self.target(e) }
        if case .removeApp(let b) = e { pending.removeAll { Self.bundle(of: $0) == b } }
        pending.append(e)
        message = nil
    }

    /// Bekleyen bir profil ekleme/silme işlemi.
    func pendingApp(_ bundleID: String) -> WacomPrefsEditor.Edit? {
        pending.first { if case .addApp(bundleID, _, _) = $0 { return true }; if case .removeApp(bundleID) = $0 { return true }; return false }
    }

    nonisolated private static func bundle(of e: WacomPrefsEditor.Edit) -> String? {
        switch e {
        case .button(let b, _, _), .dial(let b, _, _, _), .penButton(let b, _, _), .value(_, let b, _, _, _): return b
        case .addApp(let b, _, _), .removeApp(let b): return b
        case .disableAllExpressKeys: return nil
        }
    }

    func pendingEdit(button name: String, bundleID: String?) -> WacomPrefsEditor.ButtonAssignment? {
        for case .button(let b, let n, let a) in pending where n == name && b == bundleID { return a }
        return nil
    }

    func pendingEdit(dial: String, mode: Int, bundleID: String?) -> WacomPrefsEditor.DialAssignment? {
        for case .dial(let b, let d, let m, let a) in pending where d == dial && m == mode && b == bundleID { return a }
        return nil
    }

    func pendingValue(_ anchor: WacomPrefsEditor.Anchor, _ path: [String], bundleID: String? = nil) -> String? {
        for case .value(let a, let b, let p, let v, _) in pending where a == anchor && p == path && b == bundleID { return v }
        return nil
    }

    func pendingPenButton(_ slot: String, bundleID: String? = nil) -> WacomPrefsEditor.ButtonAssignment? {
        for case .penButton(let b, let s, let a) in pending where s == slot && b == bundleID { return a }
        return nil
    }

    /// Bekleyen profil silmesini geri alır.
    func discardApp(_ bundleID: String) {
        pending.removeAll { if case .removeApp(bundleID) = $0 { return true }; return false }
    }

    func discard() { autoWork?.cancel(); pending = []; message = nil }

    private func scheduleAutoApply() {
        autoWork?.cancel()
        guard autoApply, !pending.isEmpty, let bridge else { return }
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if self.busy { self.scheduleAutoApply(); return }
            self.apply(bridge: bridge) { _ in }
        }
        autoWork = w
        // Hepsi anında yazılabiliyorsa beklemeye gerek yok (sürücü yeniden başlamaz)
        let delay = pending.allSatisfy(WacomLiveMap.canApplyLive) ? 0.05 : Self.autoDelay
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }

    private static func target(_ e: WacomPrefsEditor.Edit) -> String {
        switch e {
        case .button(let b, let n, _): return "b|\(b ?? "*")|\(n)"
        case .dial(let b, let d, let m, _): return "d|\(b ?? "*")|\(d)|\(m)"
        case .penButton(let b, let slot, _): return "p|\(b ?? "*")|\(slot)"
        case .value(let a, let b, let path, _, _): return "v|\(a.rawValue)|\(b ?? "*")|\(path.joined(separator: "/"))"
        case .addApp(let b, _, _), .removeApp(let b): return "app|\(b)"
        case .disableAllExpressKeys: return "disableAll"
        }
    }

    func apply(bridge: WacomDriverBridge, done: @escaping (WacomPrefs?) -> Void) {
        guard !pending.isEmpty, !busy else { return }
        autoWork?.cancel()
        let edits = pending
        let live = edits.filter(WacomLiveMap.canApplyLive)
        busy = true; failed = false
        restarting = live.count < edits.count
        message = restarting ? "Wacom sürücüsü yeniden başlatılıyor…" : nil
        DispatchQueue.global(qos: .userInitiated).async {
            // 1) Anında yol: Wacom Center'ın mesaj kanalıyla sürücü belleğine (sürücü yeniden başlamaz)
            let prefs = try? Data(contentsOf: WacomPrefs.defaultURL)
            var liveDone: [WacomPrefsEditor.Edit] = []
            for e in live where Self.applyLive(e, prefs: prefs) { liveDone.append(e) }
            // 2) Kalanlar (ve anında yazılamayanlar) dosya yoluyla. Dosyaya hepsi birlikte yazılır: sürücü yeniden
            //    başlarken dosyayı yükler, anında yazılanlar da orada olmalı.
            let rest = edits.filter { !liveDone.contains($0) }
            let r: Result<WacomPrefs?, Error>
            if rest.isEmpty { r = .success(Self.persistLive(liveDone)) }
            else {
                DispatchQueue.main.async { if !self.restarting { self.restarting = true; self.message = "Wacom sürücüsü yeniden başlatılıyor…" } }
                r = Result { try Self.write(edits, bridge: bridge) }
            }
            DispatchQueue.main.async {
                self.busy = false; self.restarting = false
                switch r {
                case .success(let p):
                    // Uygularken eklenenler kalsın, yazılanlar düşsün
                    self.pending.removeAll { edits.contains($0) }
                    self.message = rest.isEmpty ? nil : "Wacom'a yazıldı (\(edits.count) değişiklik); sürücü yeniden başladı."
                    if let p { self.lastApplied = p }
                    done(p)
                    self.scheduleAutoApply()
                case .failure(let e):
                    self.pending.removeAll { liveDone.contains($0) }
                    if !liveDone.isEmpty, let p = Self.persistLive(liveDone) { self.lastApplied = p }
                    self.failed = true
                    self.message = "Uygulanamadı: \(e.localizedDescription)"
                    done(nil)
                }
            }
        }
    }

    /// Tek düzenlemeyi sürücüye anında yazar; olmazsa false (o düzenleme dosya yoluna kalır).
    nonisolated private static func applyLive(_ e: WacomPrefsEditor.Edit, prefs: Data?) -> Bool {
        if case .addApp(let b, let name, let path) = e {
            guard WacomLiveChannel.addApp(bundleID: b, name: name, path: path) else { return false }
            LiveAddedApps.insert(b); return true
        }
        if case .removeApp(let b) = e {
            LiveAddedApps.remove(b)
            return WacomLiveChannel.removeApp(bundleID: b, appID: prefs.flatMap { WacomPrefsEditor.appID(bundleID: b, in: $0) })
        }
        // Uygulama profilinin sürücüdeki kimliği dosyadan; profil dosyada yoksa (ör. henüz eklenmemiş) dosya yolu
        guard let prefs, let app = WacomPrefsEditor.appID(bundleID: bundle(of: e), in: prefs),
              let targets = WacomLiveMap.targets(e, appID: app) else { return false }
        return WacomLiveChannel.apply(targets)
    }

    /// Anında yazılan değişiklikleri dosyaya da işler (sürücü durdurulmadan).
    /// Neden: sürücü kapanırken belleğini her zaman dosyaya yazmıyor (2026-12-04 ölçümü: art arda yeniden başlatmalarda dosya
    /// hiç yazılmadı ve anında yazılan değer kayboldu). Sürücünün belleğinde de aynı değer olduğu için, sonradan kendisi
    /// kaydederse de dosya tutarlı kalır.
    nonisolated static func persistLive(_ edits: [WacomPrefsEditor.Edit]) -> WacomPrefs? {
        guard !edits.isEmpty, let d = try? Data(contentsOf: WacomPrefs.defaultURL) else { return nil }
        // Tek tek: sürücü kendi belleğini dosyaya yazmışsa (ör. eklenen uygulama zaten var) o düzenleme atlanır, diğerleri kalır
        var edited = d
        for e in edits { if let x = try? WacomPrefsEditor.apply([e], to: edited, repair: LiveAddedApps.all) { edited = x } }
        guard var p = WacomPrefs.parse(edited) else { return nil }
        if edited != d { try? edited.write(to: WacomPrefs.defaultURL, options: .atomic) }
        p.readAt = Date()
        try? p.saveCache()
        return p
    }

    enum WriteError: LocalizedError {
        case read, driverDidNotStop, driverDidNotStart
        var errorDescription: String? {
            switch self {
            case .read: return "Wacom ayar dosyası okunamadı (izin verilmedi mi? Sistem Ayarları › Gizlilik ve Güvenlik)"
            case .driverDidNotStop: return "Wacom sürücüsü kapanmadı; hiçbir şey yazılmadı"
            case .driverDidNotStart: return "Dosya yazıldı ama Wacom sürücüsü yanıt vermiyor; menüden “Wacom'u yeniden başlat”ı deneyin"
            }
        }
    }

    /// Wacom Center açıksa kapatır: kapanırken kendi bildiği ayarları dosyaya yazar; bu yüzden dosyayı ondan SONRA okumalıyız.
    nonisolated static func quitWacomCenter() {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.wacom.WacomCenter")
        guard !apps.isEmpty else { return }
        apps.forEach { $0.terminate() }
        let until = Date().addingTimeInterval(8)
        while Date() < until, !NSRunningApplication.runningApplications(withBundleIdentifier: "com.wacom.WacomCenter").isEmpty {
            Thread.sleep(forTimeInterval: 0.2)
        }
        Thread.sleep(forTimeInterval: 0.5)
    }

    nonisolated private static func write(_ edits: [WacomPrefsEditor.Edit], bridge: WacomDriverBridge) throws -> WacomPrefs? {
        quitWacomCenter()
        let url = WacomPrefs.defaultURL
        guard let original = try? Data(contentsOf: url) else { throw WriteError.read }
        _ = try WacomPrefsEditor.apply(edits, to: original, repair: LiveAddedApps.all)   // önce kuru deneme: hata varsa sürücüye dokunma

        // Günlük yedek (Wacom klasöründe ve Companion klasöründe)
        let day = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withFullDate])
        let backup = url.deletingLastPathComponent().appendingPathComponent("com.wacom.wacomtablet.prefs.yedek-companion-\(day)")
        if !FileManager.default.fileExists(atPath: backup.path) { try? original.write(to: backup) }
        let own = WacomPrefs.cacheURL.deletingLastPathComponent().appendingPathComponent("wacom-prefs-yedek-\(day).xml")
        if !FileManager.default.fileExists(atPath: own.path) { try? original.write(to: own) }

        let body = {
            // Kapanırken sürücü kendi bildiğini yazar: en güncel dosyanın üzerine uygula
            let current = (try? Data(contentsOf: url)) ?? original
            let edited = try WacomPrefsEditor.apply(edits, to: current, repair: LiveAddedApps.all)
            guard WacomPrefs.parse(edited) != nil else { throw WacomPrefsEditor.EditError.parse }
            try edited.write(to: url, options: .atomic)
        }
        // Değişiklik dosyada mı? (düzenlemeleri yeniden uygulamak dosyayı değiştirmiyorsa evet)
        // Uygulama ekleme yeniden uygulanınca "zaten var" hatası verir: o düzenleme uygulama dosyada varsa yerinde sayılır
        // (önceden bu hata ikinci bir yeniden başlatmaya ve "Uygulanamadı" mesajına yol açıyordu; ~12 sn bekleme).
        let landed = { () -> Bool in
            guard let d = try? Data(contentsOf: url), let p = WacomPrefs.parse(d) else { return false }
            let have = Set((p.apps ?? []).map(\.bundleID))
            var rest: [WacomPrefsEditor.Edit] = []
            for e in edits {
                if case .addApp(let b, _, _) = e { if !have.contains(b) { return false } } else { rest.append(e) }
            }
            guard let again = try? WacomPrefsEditor.apply(rest, to: d, repair: LiveAddedApps.all) else { return false }
            return again == d
        }
        let p = try withDriverStopped(bridge: bridge, body)
        if landed() { return p }
        // Yeniden açılan sürücü eski dosyayı okuyup üstüne yazdıysa bir kez daha (bu sefer sürücü yeniden açılmadan önce kesin yazılır)
        return try withDriverStopped(bridge: bridge, body)
    }

    /// Sürücüyü kapatır, `body`'yi çalıştırır (dosya işlemleri) ve sürücünün yeniden yanıt vermesini bekler.
    /// Ölçüm (2026-12-04): WacomTabletDriver kapanınca TabletDriver onu ~1 sn içinde kendisi yeniden açıyor, ~3 sn'de yanıt veriyor.
    /// Bu yüzden eski sürecin kapanmasını bekleyip dosyayı hemen yazarız; yeniden açılmazsa launchctl ile başlatırız.
    /// `body` hata verirse sürücü yine başlatılır.
    nonisolated static func withDriverStopped(bridge: WacomDriverBridge, _ body: () throws -> Void) throws -> WacomPrefs? {
        let id = "com.wacom.wacomtablet"
        let old = NSRunningApplication.runningApplications(withBundleIdentifier: id)
        let oldPIDs = Set(old.map(\.processIdentifier))
        bridge.quitDriverSync()
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline, old.contains(where: { !$0.isTerminated }) {
            Thread.sleep(forTimeInterval: 0.02)
        }
        guard !old.contains(where: { !$0.isTerminated }) else { restartDriver(); throw WriteError.driverDidNotStop }
        do { try body() } catch { ensureRelaunched(id, oldPIDs); throw error }
        ensureRelaunched(id, oldPIDs)
        // Sürücü yanıt verene kadar bekle (sık yokla: genelde ~3 sn)
        let until = Date().addingTimeInterval(15)
        while Date() < until {
            if (try? bridge.tabletInfoSync()) != nil { break }
            Thread.sleep(forTimeInterval: 0.15)
        }
        guard (try? bridge.tabletInfoSync()) != nil else { throw WriteError.driverDidNotStart }
        var p = (try? Data(contentsOf: WacomPrefs.defaultURL)).flatMap(WacomPrefs.parse)
        p?.readAt = Date()
        try? p?.saveCache()
        return p
    }

    /// Sürücü kendiliğinden yeniden açılmadıysa (eski kurulumlar) launchctl ile başlatır.
    nonisolated private static func ensureRelaunched(_ id: String, _ oldPIDs: Set<pid_t>) {
        let until = Date().addingTimeInterval(2.5)
        while Date() < until {
            if NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { !oldPIDs.contains($0.processIdentifier) }) { return }
            Thread.sleep(forTimeInterval: 0.05)
        }
        restartDriver()
    }

    /// Dosya işlemini (yedekten geri yükleme, sıfırlama) sürücü kapalıyken çalıştırır.
    func runFileOperation(_ label: String, bridge: WacomDriverBridge, _ op: @escaping @Sendable () throws -> Void,
                          done: @escaping (WacomPrefs?) -> Void) {
        guard !busy else { return }
        busy = true; failed = false
        message = "\(label)… Wacom sürücüsü yeniden başlatılıyor"
        DispatchQueue.global(qos: .userInitiated).async {
            Self.quitWacomCenter()
            let r = Result { try Self.withDriverStopped(bridge: bridge, op) }
            DispatchQueue.main.async {
                self.busy = false
                switch r {
                case .success(let p): self.pending = []; self.message = "\(label): tamam; sürücü yeniden başladı."; done(p)
                case .failure(let e): self.failed = true; self.message = "\(label) yapılamadı: \(e.localizedDescription)"; done(nil)
                }
            }
        }
    }

    /// Yalnız sürücüyü yeniden başlatır (Wacom Center'daki "Restart Driver").
    nonisolated static func restartDriverNow() { restartDriver() }

    nonisolated private static func restartDriver() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = ["kickstart", "-k", "gui/\(getuid())/com.wacom.wacomtablet"]
        try? p.run(); p.waitUntilExit()
    }
}

/// Bekleyen değişiklikler çubuğu (tuş ve kadran sayfalarının altında).
struct WacomPendingBar: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var q = WacomEditQueue.shared
    @Binding var prefs: WacomPrefs?

    var body: some View {
        // Başarı mesajları gösterilmez; yalnız bekleyen değişiklik ya da hata varsa çubuk çıkar.
        // Yalnız anında yazılan değişiklikler (kalem düğmeleri) için çubuk çıkmaz: ~0,1 sn'de biter
        let onlyLive = !q.restarting && q.pending.allSatisfy(WacomLiveMap.canApplyLive) && (q.autoApply || q.busy)
        if !onlyLive && (!q.pending.isEmpty || (q.failed && q.message != nil) || q.busy) || (q.failed && q.message != nil) {
            HStack(spacing: 12) {
                if q.restarting { ProgressView().controlSize(.small) }
                VStack(alignment: .leading, spacing: 2) {
                    if q.restarting {
                        Text("Wacom'a uygulanıyor…")
                        Text("Sürücü yeniden başlıyor; kalem yaklaşık 3 sn tepki vermez.").font(.caption).foregroundStyle(.secondary)
                    } else if !q.pending.isEmpty {
                        Text(q.autoApply ? "Birazdan Wacom'a uygulanacak" : "\(q.pending.count) değişiklik Wacom'a yazılmayı bekliyor")
                        Text(q.autoApply ? "Başka değişiklik yapmazsanız 1 sn içinde uygulanır (sürücü ~3 sn yeniden başlar)."
                                         : "Uygulayınca Wacom sürücüsü ~3 sn yeniden başlar; kalem bu sırada tepki vermez. Önce yedek alınır.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if q.failed, let m = q.message { Text(L(m)).font(.caption).foregroundStyle(Color.orange) }
                }
                Spacer()
                if !q.pending.isEmpty {
                    Button("Vazgeç") { q.discard() }.disabled(q.busy)
                    Button("Wacom'a uygula") {
                        q.apply(bridge: model.bridge) { p in if let p { prefs = p } }
                    }
                    .buttonStyle(.borderedProminent).disabled(q.busy)
                }
            }
            .font(.callout)
            .padding(.horizontal, 20).padding(.vertical, 10)
            .background(Color.accentColor.opacity(0.12))
        }
    }
}

/// ExpressKey'in Wacom'daki görevi (Wacom Center'daki gibi): ikonlu işlev listesi ve ayrı, açık bir tuş kombinasyonu kartı.
struct WacomButtonAssignmentPicker: View {
    @ObservedObject private var q = WacomEditQueue.shared
    let button: WacomPrefs.Button
    let bundleID: String?

    var body: some View {
        let pending = q.pendingEdit(button: button.name, bundleID: bundleID)
        VStack(alignment: .leading, spacing: 6) {
            Text("Wacom'daki görevi").font(.caption).foregroundStyle(.secondary)
            WacomAssignmentEditor(current: pending ?? .init(button: button), forPen: false, pending: pending != nil) { a in
                q.add(.button(bundleID: bundleID, name: button.name, a))
            }
        }
    }
}

/// İşlev simgesi: yuvarlak köşeli kare içinde SF Symbol.
struct WacomActionIcon: View {
    let symbol: String
    var on = false
    /// Wacom Center simgesi (varsa SF Symbol yerine)
    var wacom: String? = nil
    var body: some View {
        WacomIconImage(name: wacom, symbol: symbol, size: 20)
            .frame(width: 32, height: 32)
            .foregroundStyle(on ? Color.accentColor : Color.primary)
            .background(RoundedRectangle(cornerRadius: 8).fill(on ? Color.accentColor.opacity(0.2) : Color.white.opacity(0.07)))
    }
}

/// Kadran modunun Wacom'daki görevi.
/// Kadran modunun hazır kısayol çiftleri. Yön Wacom'un tanımıdır (önceki varsayılan fırça boyutuyla aynı düzen:
/// "sola çevirince" büyüten/ileri giden tuş). Ters gelirse kartta "Yönü çevir".
enum DialPresets {
    struct Pair: Identifiable, Hashable {
        let name: String, symbol: String, decrease: KeyChord, increase: KeyChord
        var id: String { name }
    }
    private static let cmd: UInt64 = 0x10_0000, shift: UInt64 = 0x02_0000, opt: UInt64 = 0x08_0000
    static let all: [Pair] = [
        Pair(name: "Fırça boyutu", symbol: "circle.dotted", decrease: KeyChord(keyCode: 30, modifiers: 0), increase: KeyChord(keyCode: 33, modifiers: 0)),
        Pair(name: "Fırça sertliği", symbol: "circle.lefthalf.filled", decrease: KeyChord(keyCode: 30, modifiers: shift), increase: KeyChord(keyCode: 33, modifiers: shift)),
        Pair(name: "Yakınlaştır / uzaklaştır", symbol: "plus.magnifyingglass", decrease: KeyChord(keyCode: 24, modifiers: cmd), increase: KeyChord(keyCode: 27, modifiers: cmd)),
        Pair(name: "Geri al / yinele", symbol: "arrow.uturn.backward", decrease: KeyChord(keyCode: 6, modifiers: cmd | shift), increase: KeyChord(keyCode: 6, modifiers: cmd)),
        Pair(name: "Katman yukarı / aşağı", symbol: "square.3.layers.3d", decrease: KeyChord(keyCode: 30, modifiers: opt), increase: KeyChord(keyCode: 33, modifiers: opt)),
        Pair(name: "Sonraki / önceki kare", symbol: "film", decrease: KeyChord(keyCode: 124, modifiers: 0), increase: KeyChord(keyCode: 123, modifiers: 0)),
        Pair(name: "Yukarı / aşağı ok", symbol: "arrow.up.arrow.down", decrease: KeyChord(keyCode: 126, modifiers: 0), increase: KeyChord(keyCode: 125, modifiers: 0)),
    ]
}

/// Kadran modunun Wacom'daki görevi: kalem düğmesindeki gibi ikonlu kart + seçici (Wacom işlevleri ve hazır kısayol çiftleri).
struct WacomDialAssignmentEditor: View {
    @ObservedObject private var q = WacomEditQueue.shared
    let dial: String
    let index: Int
    let mode: WacomPrefs.DialMode
    let bundleID: String?
    var alignTrailing = false
    @State private var showList = false
    @State private var name = ""

    private var current: WacomPrefsEditor.DialAssignment {
        if let p = q.pendingEdit(dial: dial, mode: index, bundleID: bundleID) { return p }
        if let d = mode.decreaseChord, let i = mode.increaseChord { return .keystrokes(decrease: d, increase: i, name: mode.name) }
        return .function(mode.function ?? 47)
    }
    private func set(_ a: WacomPrefsEditor.DialAssignment) { q.add(.dial(bundleID: bundleID, dial: dial, mode: index, a)) }

    private var info: (title: String, detail: String?, symbol: String, wacom: String?) {
        switch current {
        case .keystrokes(let d, let i, let n):
            let preset = DialPresets.all.first { $0.decrease == d && $0.increase == i }
            return (n.isEmpty ? preset?.name ?? "Klavye kısayolları" : n, "\(d.displayName) / \(i.displayName)",
                    preset?.symbol ?? "keyboard", preset == nil ? "02keys01-keyboardShortcut" : nil)
        case .function(let f):
            let fn = WacomFunctions.dial.first { $0.code == f }
            return (fn?.name ?? "Wacom işlevi (\(f))", nil, fn?.icon ?? "questionmark", nil)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { showList.toggle() } label: {
                HStack(spacing: 10) {
                    WacomActionIcon(symbol: info.symbol, on: true, wacom: info.wacom)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: "Mod \(index) · \(L(info.title))").font(.callout.weight(.semibold)).lineLimit(1)
                        if let d = info.detail { Text(d).font(.caption.monospaced()).foregroundStyle(.secondary) }
                    }
                    Spacer(minLength: 4)
                    Text("Değiştir").font(.caption).foregroundStyle(Color.accentColor)
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.06)))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showList, arrowEdge: .bottom) { chooser.frame(width: 340) }
            if q.pendingEdit(dial: dial, mode: index, bundleID: bundleID) != nil {
                Label("Uygulanmayı bekliyor", systemImage: "clock").font(.caption2).foregroundStyle(Color.accentColor)
            }
        }
    }

    private var chooser: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                header("Wacom işlevleri")
                ForEach(WacomFunctions.dial.filter { $0.code != 8 }) { f in
                    row(L(f.name), nil, f.icon, on: { if case .function(f.code) = current { return true }; return false }()) {
                        set(.function(f.code)); showList = false
                    }
                }
                header("Kısayol çiftleri")
                ForEach(DialPresets.all) { p in
                    row(L(p.name), "\(p.decrease.displayName) / \(p.increase.displayName)", p.symbol,
                        on: { if case .keystrokes(p.decrease, p.increase, _) = current { return true }; return false }()) {
                        set(.keystrokes(decrease: p.decrease, increase: p.increase, name: p.name)); showList = false
                    }
                }
                row(L("Kendi kısayol çiftim…"), nil, "keyboard", on: false) {
                    if case .keystrokes = current {} else {
                        set(.keystrokes(decrease: KeyChord(keyCode: 30, modifiers: 0), increase: KeyChord(keyCode: 33, modifiers: 0), name: ""))
                    }
                }
                if case .keystrokes(let d, let i, let n) = current {
                    Divider().padding(.vertical, 4)
                    HStack { Text("Sola çevirince").frame(width: 110, alignment: .leading)
                        ShortcutRecorder(chord: d) { x in set(.keystrokes(decrease: x, increase: i, name: n)) } }
                    HStack { Text("Sağa çevirince").frame(width: 110, alignment: .leading)
                        ShortcutRecorder(chord: i) { x in set(.keystrokes(decrease: d, increase: x, name: n)) } }
                    HStack { Text("Ad").frame(width: 110, alignment: .leading)
                        TextField("ör. Fırça boyutu", text: $name).textFieldStyle(.roundedBorder).frame(width: 160)
                            .onSubmit { set(.keystrokes(decrease: d, increase: i, name: name)) }
                    }
                    Button("Yönü çevir") { set(.keystrokes(decrease: i, increase: d, name: n)) }.controlSize(.small)
                }
                Text("Ters yöne çalışırsa “Yönü çevir”. Araç döngüsü ve opaklık/akış için kartın altındaki Pro Center seçeneğini kullanın.")
                    .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 4)
            }
            .padding(10)
        }
        .frame(maxHeight: 520)
        .onAppear { if case .keystrokes(_, _, let n) = current { name = n } }
    }

    private func header(_ t: String) -> some View {
        Text(L(t)).font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 6).padding(.top, 6)
    }

    private func row(_ title: String, _ detail: String?, _ symbol: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                WacomActionIcon(symbol: symbol, on: on, wacom: nil)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.callout)
                    if let detail { Text(detail).font(.caption.monospaced()).foregroundStyle(.secondary) }
                }
                Spacer()
                if on { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
            }
            .padding(.horizontal, 6).padding(.vertical, 3).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

// MARK: Uygulama profilleri

/// Wacom uygulama profili yardımcıları (Wacom Center gerekmez; profil Wacom'un ayar dosyasına yazılır).
@MainActor
enum WacomAppProfiles {
    /// Uygulamanın adı ve yolu (yüklü değilse bundle kimliği).
    static func info(_ bundleID: String) -> (name: String, path: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return (bundleID, "") }
        let b = Bundle(url: url)
        let name = (b?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (b?.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? url.deletingPathExtension().lastPathComponent
        return (name, url.path)
    }

    static func exists(_ bundleID: String, in prefs: WacomPrefs?) -> Bool {
        prefs?.containers.contains { $0.bundleID == bundleID } == true
    }

    /// Wacom düzenlemelerinin yazılacağı profil: profil varsa ya da oluşturulmayı bekliyorsa o, yoksa nil (tüm uygulamalar).
    static func target(_ profileID: String, prefs: WacomPrefs?) -> String? {
        guard profileID != PenProfile.defaultID else { return nil }
        if case .removeApp? = WacomEditQueue.shared.pendingApp(profileID) { return nil }
        if exists(profileID, in: prefs) { return profileID }
        if case .addApp? = WacomEditQueue.shared.pendingApp(profileID) { return profileID }
        return nil
    }

    static func add(_ bundleID: String) {
        let i = info(bundleID)
        WacomEditQueue.shared.add(.addApp(bundleID: bundleID, name: i.name, path: i.path))
    }

    /// Kullanıcının seçtiği .app paketinin kimliği.
    static func chooseApp() -> String? {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.application]
        p.directoryURL = URL(fileURLWithPath: "/Applications")
        p.message = "Wacom profili oluşturulacak uygulamayı seçin"
        guard p.runModal() == .OK, let url = p.url else { return nil }
        return Bundle(url: url)?.bundleIdentifier
    }
}

/// Tuş/kadran sayfalarında: seçili uygulamanın Wacom profili yoksa oluşturma çubuğu.
struct WacomProfileBanner: View {
    let profileID: String
    let prefs: WacomPrefs?
    @ObservedObject private var q = WacomEditQueue.shared

    var body: some View {
        if profileID != PenProfile.defaultID, prefs != nil, !WacomAppProfiles.exists(profileID, in: prefs) {
            let name = WacomAppProfiles.info(profileID).name
            HStack(spacing: 10) {
                Image(systemName: "app.badge").foregroundStyle(Color.accentColor)
                if case .addApp? = q.pendingApp(profileID) {
                    Text("\(name) için Wacom profili oluşturulacak (alttaki “Wacom'a uygula”). Buradaki Wacom değişiklikleri bu profile yazılır.")
                } else {
                    Text("Wacom'da \(name) için ayrı profil yok; buradaki Wacom değişiklikleri “Tüm uygulamalar”a yazılır.")
                    Spacer()
                    Button("Wacom profili oluştur") { WacomAppProfiles.add(profileID) }
                }
            }
            .font(.callout)
            .padding(.horizontal, 20).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.accentColor.opacity(0.08))
        }
    }
}





/// Anında (Create) eklenen uygulamalar: sürücü yalnız uygulama kaydını tutar; belleğini dosyaya yazarsa tuş kayıtları
/// kaybolabilir. Dosyaya yazılırken bu uygulamaların eksik tuş kayıtları "Tüm uygulamalar"dan yeniden kopyalanır.
enum LiveAddedApps {
    private static let key = "liveAddedApps"
    static var all: Set<String> { Set(UserDefaults.standard.stringArray(forKey: key) ?? []) }
    static func insert(_ b: String) { UserDefaults.standard.set(Array(all.union([b])), forKey: key) }
    static func remove(_ b: String) { UserDefaults.standard.set(Array(all.subtracting([b])), forKey: key) }
}
