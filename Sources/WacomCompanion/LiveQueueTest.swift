import AppKit
import CompanionCore

/// `--live-queue-test <dosya>` (geliştirici aracı): arayüzün kullandığı kuyruktan kalem düğmesi, ExpressKey, kadran ve
/// Photoshop profili değişikliklerini birlikte uygular; süreyi, sürücünün yeniden başlayıp başlamadığını, sürücü belleğini
/// (mesaj kanalından okuyarak) ve dosyayı denetler, sonra hepsini eski hâline getirip aynı denetimi yineler.
@MainActor
enum LiveQueueTest {
    static func run(bridge: WacomDriverBridge, output: String) {
        let q = WacomEditQueue.shared
        var log: [String] = []
        func line(_ s: String) { log.append(s); try? log.joined(separator: "\n").write(toFile: output, atomically: true, encoding: .utf8) }
        guard let d = try? Data(contentsOf: WacomPrefs.defaultURL), let p0 = WacomPrefs.parse(d),
              let all = p0.container(for: nil), let upper = p0.penButtons?["Upper"],
              let rb1 = all.buttons["RightButton1"], let dialMode = all.dials["rightdial"]?.first else {
            line("HATA: Wacom ayar dosyası okunamadı"); NSApp.terminate(nil); return
        }
        let ps = p0.apps?.first?.bundleID
        let psLB5 = ps.flatMap { p0.container(for: $0)?.buttons["LeftButton5"] }
        let shiftZ = KeyChord(keyCode: 6, modifiers: 0x10_0000 | 0x02_0000)
        let plus = KeyChord(keyCode: 24, modifiers: 0x10_0000), minus = KeyChord(keyCode: 27, modifiers: 0x10_0000)

        var change: [WacomPrefsEditor.Edit] = [
            .penButton(bundleID: nil, slot: "TransducerUpperButtonSettings", .keystroke(shiftZ, name: "⌘⇧Z")),
            .button(bundleID: nil, name: "RightButton1", .keystroke(shiftZ, name: "Test ⌘⇧Z")),
            .dial(bundleID: nil, dial: "rightdial", mode: 1, .keystrokes(decrease: minus, increase: plus, name: "Test yakınlaştır")),
        ]
        var revert: [WacomPrefsEditor.Edit] = [
            .penButton(bundleID: nil, slot: "TransducerUpperButtonSettings", .init(button: upper)),
            .button(bundleID: nil, name: "RightButton1", .init(button: rb1)),
            .dial(bundleID: nil, dial: "rightdial", mode: 1, dialAssignment(dialMode)),
        ]
        // Panel, üçüncü yan düğme ve tek değerler (2026-12-09)
        if let lb4 = all.buttons["LeftButton4"] {
            change.append(.button(bundleID: nil, name: "LeftButton4", .panel(name: "Pan/Zoom", nameID: 110)))
            revert.append(.button(bundleID: nil, name: "LeftButton4", .init(button: lb4)))
        }
        if let third = p0.penButtons?["Third"] {
            change.append(.penButton(bundleID: nil, slot: "TransducerThirdButtonSettings", .function(third.function == 2 ? 3 : 2)))
            revert.append(.penButton(bundleID: nil, slot: "TransducerThirdButtonSettings", .init(button: third)))
        }
        func flip(_ a: WacomPrefsEditor.Anchor, _ path: [String], _ type: String, _ on: String, _ off: String, def: String) {
            let cur = p0.value(a.rawValue, path) ?? def
            change.append(.value(anchor: a, bundleID: nil, path: path, value: cur == on ? off : on, type: type))
            revert.append(.value(anchor: a, bundleID: nil, path: path, value: cur, type: type))
        }
        flip(.tablet, ["ExpressKeysShowButtonHUD"], "bool", "true", "false", def: "true")
        flip(.transducer, ["TransducerTipButtonSettings", "TipUpAssistEnabled"], "integer", "1", "0", def: "1")
        flip(.container, ["TouchRings", "leftdial", "TouchStripModes", "mode1", "TouchStripDirection"], "integer", "1", "-1", def: "-1")
        flip(.tablet, ["ContextManager", "FinePointOverlay", "FinePointScale"], "double", "2.828427", "2.000000", def: "2.000000")
        if let ps, let b = psLB5 {
            change.append(.button(bundleID: ps, name: "LeftButton5", .function(3)))
            revert.append(.button(bundleID: ps, name: "LeftButton5", .init(button: b)))
        }

        func pid() -> pid_t? { NSRunningApplication.runningApplications(withBundleIdentifier: "com.wacom.wacomtablet").first?.processIdentifier }
        /// Sürücü belleği: her düzenlemenin ilk geçerli hedefindeki işlev kodu
        func driverFunctions(_ edits: [WacomPrefsEditor.Edit]) -> [String] {
            let data = try? Data(contentsOf: WacomPrefs.defaultURL)
            return edits.map { e in
                guard let data, let app = WacomPrefsEditor.appID(bundleID: bundle(e), in: data),
                      let ts = WacomLiveMap.targets(e, appID: app) else { return "?" }
                for t in ts where t.checks.allSatisfy({ c in WacomLiveChannel.send(.get, c.keys).map { $0.ok && (c.expect.map($0.matches) ?? true) } ?? false }) {
                    return t.writes.map { w in
                        let r = WacomLiveChannel.send(.get, w.keys)
                        if r?.data?.count == 1 { return "b\(r!.data![0])" }
                        return r?.int.map(String.init) ?? r?.string ?? "–"
                    }.joined(separator: "|")
                }
                return "hedef yok"
            }
        }
        func round(_ label: String, _ edits: [WacomPrefsEditor.Edit], then: @escaping () -> Void) {
            let pid0 = pid(), t0 = Date()
            edits.forEach(q.add)
            line("\(label): anında yazılabilir \(edits.filter(WacomLiveMap.canApplyLive).count)/\(edits.count)")
            q.apply(bridge: bridge) { p in
                line(String(format: "%@: süre %.2f sn; sürücü yeniden başladı: %@; bekleyen: %d; hata: %@", label,
                            Date().timeIntervalSince(t0), pid0 == pid() ? "hayır" : "EVET", q.pending.count, q.failed ? (q.message ?? "?") : "yok"))
                line("  sürücü belleği: \(driverFunctions(edits).joined(separator: "  ·  "))")
                if let p {
                    let c = p.container(for: nil), pc = ps.flatMap { p.container(for: $0) }
                    line("  dosya (ek): LB4 \(c?.buttons["LeftButton4"]?.function ?? -1) \(c?.buttons["LeftButton4"]?.panel ?? "")  Third \(p.penButtons?["Third"]?.function ?? -1)  HUD \(p.value("tablet", ["ExpressKeysShowButtonHUD"]) ?? "?")  TipUp \(p.value("transducer", ["TransducerTipButtonSettings", "TipUpAssistEnabled"]) ?? "?")  FP \(p.value("tablet", ["ContextManager", "FinePointOverlay", "FinePointScale"]) ?? "?")")
                    line("  dosya: Upper \(p.penButtons?["Upper"]?.keystroke ?? "?")  RB1 \(c?.buttons["RightButton1"]?.keystroke ?? "?") (\(c?.buttons["RightButton1"]?.shortcutName ?? ""))  sağ kadran m1 \(c?.dials["rightdial"]?.first?.increase ?? "?")/\(c?.dials["rightdial"]?.first?.decrease ?? "?")  PS LB5 \(pc?.buttons["LeftButton5"]?.function ?? -1)")
                } else { line("  dosya okunamadı") }
                then()
            }
        }
        round("değişiklik", change) {
            round("geri alma", revert) { line("BİTTİ"); NSApp.terminate(nil) }
        }
    }

    static func dialAssignment(_ m: WacomPrefs.DialMode) -> WacomPrefsEditor.DialAssignment {
        if m.function == 8 || m.function == nil, let i = m.increaseChord, let d = m.decreaseChord {
            return .keystrokes(decrease: d, increase: i, name: m.name)
        }
        return .function(m.function ?? 0)
    }

    static func bundle(_ e: WacomPrefsEditor.Edit) -> String? {
        switch e {
        case .button(let b, _, _), .dial(let b, _, _, _), .penButton(let b, _, _), .value(_, let b, _, _, _): return b
        default: return nil
        }
    }
}
