import AppKit
import CompanionCore
import CryptoKit
import Foundation

/// Otomatik yedek: Wacom ayarları değiştiyse (ya da sürücü / macOS sürümü değiştiyse) açılışta ve 6 saatte bir
/// Wacom'un yedek klasörüne "Otomatik …" adlı bir yedek alınır. En yeni 10 otomatik yedek tutulur, eskiler çöp sepetine gider.
/// Pro Center'ın kendi ayar dosyası da (settings.json) aynı adla `WacomCompanion/Backups` klasörüne kopyalanır.
enum AutoBackup {
    static let enabledKey = "autoBackupEnabled"
    static let fingerprintKey = "autoBackupFingerprint"
    static let prefix = "Otomatik "
    static let keep = 10

    static var isEnabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }

    /// Wacom'un ayar klasörü macOS'ta "başka uygulamaların verileri" iznine tabi. Kullanıcı Wacom ayarlarını
    /// Pro Center'a bir kez okutmadıysa (önbellek yok) otomatik kontrol izin penceresi açmasın diye hiç bakılmaz.
    static var hasWacomAccess: Bool { FileManager.default.fileExists(atPath: WacomPrefs.cacheURL.path) }

    static var companionDir: URL {
        SettingsStore.defaultURL.deletingLastPathComponent().appendingPathComponent("Backups", isDirectory: true)
    }

    private static var timer: Timer?
    private static let queue = DispatchQueue(label: "WacomCompanion.AutoBackup", qos: .utility)

    /// Açılışta bir kez çağrılır: hemen bir kontrol, sonra 6 saatte bir.
    @MainActor static func start() {
        run(reason: "açılış")
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { _ in run(reason: "zamanlı") }
    }

    /// Wacom ayar dosyalarının, sürücü ve macOS sürümünün parmak izi; okunamazsa nil.
    static func fingerprint() -> String? {
        var h = SHA256()
        var any = false
        for f in WacomBackups.files {
            if let d = try? Data(contentsOf: WacomBackups.prefsDir.appendingPathComponent(f)) { h.update(data: d); any = true }
        }
        guard any else { return nil }
        h.update(data: Data((InstalledDriver.version?.text ?? "-").utf8))
        h.update(data: Data(ProcessInfo.processInfo.operatingSystemVersionString.utf8))
        return h.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Değişiklik varsa yedek alır. `force`: değişiklik olmasa da al (ör. elle).
    static func run(reason: String, force: Bool = false, completion: ((URL?) -> Void)? = nil) {
        guard (isEnabled && hasWacomAccess) || force || reason == "elle" else { completion?(nil); return }
        queue.async {
            var made: URL?
            defer { if let completion { DispatchQueue.main.async { completion(made) } } }
            guard let fp = fingerprint() else { return }
            if !force, UserDefaults.standard.string(forKey: fingerprintKey) == fp { return }
            guard let u = try? WacomBackups.create(prefix + WacomBackups.stamp()) else { return }
            made = u
            UserDefaults.standard.set(fp, forKey: fingerprintKey)
            copyCompanionSettings(named: u.deletingPathExtension().lastPathComponent)
            prune()
        }
    }

    private static func copyCompanionSettings(named name: String) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: SettingsStore.defaultURL.path) else { return }
        try? fm.createDirectory(at: companionDir, withIntermediateDirectories: true)
        let dst = companionDir.appendingPathComponent(name + ".json")
        try? fm.removeItem(at: dst)
        try? fm.copyItem(at: SettingsStore.defaultURL, to: dst)
    }

    /// En yeni `keep` otomatik yedek kalır; fazlası (ve eşi olan Pro Center kopyası) çöp sepetine taşınır.
    static func prune() {
        let fm = FileManager.default
        let autos = WacomBackups.list().filter { $0.name.hasPrefix(prefix) }
        for b in autos.dropFirst(keep) {
            try? fm.trashItem(at: b.url, resultingItemURL: nil)
            let json = companionDir.appendingPathComponent(b.name + ".json")
            if fm.fileExists(atPath: json.path) { try? fm.trashItem(at: json, resultingItemURL: nil) }
        }
    }
}
