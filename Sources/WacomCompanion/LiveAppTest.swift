import AppKit
import CompanionCore

/// `--live-app-test <dosya>` (geliştirici aracı): TextEdit için Wacom profili ekler (dosya + yeniden başlatma yolu),
/// sonra arayüzün kullandığı kuyruktan siler (anında yol: Destroy komutu). Her adımda süreyi, sürücünün yeniden başlayıp
/// başlamadığını, sürücünün uygulama listesini, tablet profillerini ve dosyayı yazar.
@MainActor
enum LiveAppTest {
    static let bundle = "com.apple.TextEdit"

    static func run(bridge: WacomDriverBridge, output: String) {
        let q = WacomEditQueue.shared
        var log: [String] = []
        func line(_ s: String) { log.append(s); try? log.joined(separator: "\n").write(toFile: output, atomically: true, encoding: .utf8) }
        func pid() -> pid_t? { NSRunningApplication.runningApplications(withBundleIdentifier: "com.wacom.wacomtablet").first?.processIdentifier }
        func driverApps() -> String {
            typealias L = WacomWire.AppList
            guard let n = WacomLiveChannel.send(.get, L.count)?.int else { return "okunamadı" }
            return (0..<n).map { i in
                let b = WacomLiveChannel.send(.get, L.attribute(i, L.bundle))?.string ?? ""
                let id = WacomLiveChannel.send(.get, L.attribute(i, L.appID))?.int ?? 9999
                return "\(id):\(b.isEmpty ? "tümü" : b)"
            }.joined(separator: ", ")
        }
        func containers() -> String {
            (0..<2).map { t in
                "tablet\(t)[" + (0..<6).compactMap { i -> String? in
                    guard let r = WacomLiveChannel.send(.get, [.init(0, 2, UInt32(t)), .init(0, 0x17, UInt32(i)), .init(0, 0x74, 0)]), r.ok else { return nil }
                    return r.int.map(String.init)
                }.joined(separator: ",") + "]"
            }.joined(separator: " ")
        }
        func fileApps() -> String {
            guard let d = try? Data(contentsOf: WacomPrefs.defaultURL), let p = WacomPrefs.parse(d) else { return "okunamadı" }
            let ids = p.containers.map { $0.bundleID ?? "tümü" }
            return "kaplar \(ids) · " + (p.apps ?? []).map(\.bundleID).joined(separator: ", ") + " / TextEdit: \((p.apps ?? []).contains { $0.bundleID == bundle } ? "var" : "yok")"
        }
        func state(_ label: String) {
            line("  \(label) sürücü uygulamaları: \(driverApps())")
            line("  \(label) tablet profilleri (uygulama kimliği): \(containers())")
            line("  \(label) dosya: \(fileApps())")
        }
        func round(_ label: String, _ e: WacomPrefsEditor.Edit, then: @escaping () -> Void) {
            let pid0 = pid(), t0 = Date()
            q.add(e)
            line("\(label): anında yazılabilir: \(WacomLiveMap.canApplyLive(e) ? "evet" : "hayır")")
            q.apply(bridge: bridge) { _ in
                line(String(format: "%@: süre %.2f sn; sürücü yeniden başladı: %@; bekleyen: %d; hata: %@", label,
                            Date().timeIntervalSince(t0), pid0 == pid() ? "hayır" : "EVET", q.pending.count, q.failed ? (q.message ?? "?") : "yok"))
                state(label)
                then()
            }
        }
        state("başlangıç")
        if CommandLine.arguments.contains("--only-state") { line("BİTTİ"); NSApp.terminate(nil); return }
        guard let d = try? Data(contentsOf: WacomPrefs.defaultURL), let p = WacomPrefs.parse(d) else { line("dosya okunamadı"); line("BİTTİ"); NSApp.terminate(nil); return }
        if (p.apps ?? []).contains(where: { $0.bundleID == bundle }) {
            // Önceki yarım kalmış testten kalan profil: yalnız silme
            round("silme", .removeApp(bundleID: bundle)) { line("BİTTİ"); NSApp.terminate(nil) }
            return
        }
        let i = WacomAppProfiles.info(bundle)
        let btn = p.container(for: nil)?.buttons.keys.sorted().first ?? "RightButton1"
        round("ekleme", .addApp(bundleID: bundle, name: i.name, path: i.path)) {
            // Yeni profilde ilk tuş değişikliği: sürücüde tuş kaydı yok, dosya yolundan (yeniden başlatma) gitmeli ve oturmalı
            round("tuş (\(btn) → Geri al)", .button(bundleID: bundle, name: btn, .function(80))) {
                let f = WacomPrefs.parse((try? Data(contentsOf: WacomPrefs.defaultURL)) ?? Data())?.container(for: bundle)?.buttons[btn]?.function
                line("  dosyada TextEdit \(btn): \(f.map(String.init) ?? "yok")")
                round("silme", .removeApp(bundleID: bundle)) { line("BİTTİ"); NSApp.terminate(nil) }
            }
        }
    }
}
