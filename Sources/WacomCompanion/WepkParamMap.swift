import AppKit
import CompanionCore

/// `--map-wepk <dosya>` (geliştirici aracı): dosyadaki ayar adlarını sürücünün mesaj kanalındaki parametre numaralarıyla eşler.
/// Yöntem: her ayara 1…31 arası bir kod verilir; 5 turda, kodunun r. biti 1 olan ayarlar dosya yoluyla (sürücü yeniden
/// başlatılarak) değiştirilir ve her turdan sonra sürücü salt okunur taranır. Bir parametrenin hangi turlarda değiştiği,
/// hangi ayara ait olduğunu verir. Sonunda tüm ayarlar ilk değerlerine döner.
enum WepkParamMap {
    typealias K = WacomWire.Key
    typealias Edit = WacomPrefsEditor.Edit

    struct Item { let code: Int; let name: String; let orig: Edit; let alt: Edit }

    static let paths: [(String, [K])] = {
        var p: [(String, [K])] = [("driver", [K(0, 1, 0)])]
        for t: UInt32 in [0, 1] {
            let tab = [K(0, 2, t)]
            p.append(("tab\(t)", tab))
            p.append(("tab\(t).ctxmgr", tab + [K(0, 0xC, 0)]))
            p.append(("tab\(t).context", tab + [K(0, 0x5, 0)]))
            p.append(("tab\(t).mapset", tab + [K(0, 0xC, 0), K(0, 0x13, 0)]))
            p.append(("tab\(t).mapset.in", tab + [K(0, 0xC, 0), K(0, 0x13, 0), K(0, 0x14, 0)]))
            p.append(("tab\(t).mapset.out", tab + [K(0, 0xC, 0), K(0, 0x13, 0), K(0, 0x15, 0)]))
            p.append(("tab\(t).ctr", tab + [K(1, 0x17, 0)]))
            p.append(("tab\(t).dialR.m1", tab + [K(1, 0x17, 0), K(1, 0xB, 6), K(0, 0xB, 1), K(0, 0xB, 0)]))
        }
        let pen = [K(0, 2, 0), K(4, 4, 0), K(0, 4, 0)]
        p.append(("pen", pen))
        for b: UInt32 in [1, 2, 3, 4, 5, 6] { p.append(("pen.btn\(b)", pen + [K(0, 0xB, b)])) }
        return p
    }()

    static func scan() -> [String: String] {
        var out: [String: String] = [:]
        for (label, keys) in paths {
            for id in 0...0x370 {
                guard let r = WacomLiveChannel.send(.get, keys + [K(0, UInt16(id), 0)]), r.ok, let d = r.data, !d.isEmpty else { continue }
                out[String(format: "%@ 0x%03x", label, id)] = d.map { String(format: "%02x", $0) }.joined()
            }
        }
        return out
    }

    static func items(_ p: WacomPrefs) -> [Item] {
        var list: [Item] = []
        var code = 1
        func add(_ name: String, _ orig: Edit, _ alt: Edit) { list.append(Item(code: code, name: name, orig: orig, alt: alt)); code += 1 }
        func v(_ a: WacomPrefsEditor.Anchor, _ path: [String], _ type: String, _ altValue: (String) -> String, def: String) {
            let cur = p.value(a.rawValue, path) ?? def
            add("\(a.rawValue):\(path.joined(separator: "/"))",
                .value(anchor: a, bundleID: nil, path: path, value: cur, type: type),
                .value(anchor: a, bundleID: nil, path: path, value: altValue(cur), type: type))
        }
        let flipB: (String) -> String = { $0 == "true" ? "false" : "true" }
        func dbl(_ alt: Double) -> (String) -> String { { cur in String(format: "%.6f", abs((Double(cur) ?? 0) - alt) < 0.01 ? alt + 1 : alt) } }
        func int(_ alt: Int) -> (String) -> String { { cur in "\(Int(cur) == alt ? alt + 1 : alt)" } }
        v(.root, ["SideSwitchPressAndTap"], "bool", flipB, def: "false")
        v(.root, ["LeftHandedMouse"], "bool", flipB, def: "false")
        v(.root, ["ShowSystemTrayIcon"], "bool", flipB, def: "true")
        v(.root, ["WCAutoStart"], "bool", flipB, def: "true")
        v(.tablet, ["ExpressKeysShowButtonHUD"], "bool", flipB, def: "true")
        v(.tablet, ["BluetoothTimeoutEnabled"], "bool", flipB, def: "true")
        v(.tablet, ["Battery", "BatteryLowWarning"], "bool", flipB, def: "true")
        v(.tablet, ["ContextManager", "FinePointOverlay", "FinePointScale"], "double", dbl(2.828427), def: "2.000000")
        v(.tablet, ["ContextManager", "FinePointOverlay", "ShowPrecisionOverlay"], "bool", flipB, def: "true")
        v(.tablet, ["ScrollScale"], "double", dbl(4.5), def: "3.000000")
        v(.tablet, ["ZoomScale"], "double", dbl(1.5), def: "1.000000")
        v(.tablet, ["RotateScale"], "double", dbl(2.5), def: "1.000000")
        v(.tablet, ["PenButtonPanScrollingFactor"], "double", dbl(5.5), def: "3.000000")
        v(.transducer, ["TransducerTipButtonSettings", "TipUpAssistEnabled"], "integer", { $0 == "1" ? "0" : "1" }, def: "1")
        v(.container, ["TouchRings", "rightdial", "TouchStripModes", "mode1", "TouchStripDirection"], "integer", { $0 == "1" ? "-1" : "1" }, def: "-1")
        v(.penScreenAreas, ["MouseSpeed"], "integer", int(7), def: "5")
        v(.penScreenAreas, ["Ballistic"], "integer", int(2), def: "1")
        v(.penScreenAreas, ["MouseHeight"], "integer", int(6), def: "5")
        v(.container, ["TouchRings", "rightdial", "TouchStripModes", "mode1", "TouchStripSpeed2"], "integer", int(2), def: "0")
        v(.tablet, ["TabletName"], "string", { $0 + " X" }, def: "Intuos Pro M")
        v(.tablet, ["BacklightBrightness"], "integer", int(60), def: "100")
        if let third = p.penButtons?["Third"] {
            let o = WacomPrefsEditor.ButtonAssignment(button: third)
            add("pen:Third", .penButton(bundleID: nil, slot: "TransducerThirdButtonSettings", o),
                .penButton(bundleID: nil, slot: "TransducerThirdButtonSettings", .function(third.function == 2 ? 3 : 2)))
        }
        return list
    }

    @MainActor
    static func run(bridge: WacomDriverBridge, output: String) {
        var log: [String] = []
        func line(_ s: String) { log.append(s); try? log.joined(separator: "\n").write(toFile: output, atomically: true, encoding: .utf8) }
        guard let d = try? Data(contentsOf: WacomPrefs.defaultURL), let p = WacomPrefs.parse(d) else { line("HATA: dosya okunamadı"); NSApp.terminate(nil); return }
        let list = items(p)
        line("ayar sayısı \(list.count)")
        let q = WacomEditQueue.shared
        let rounds = 5
        var state = Array(repeating: false, count: list.count)   // true = alt değerde

        func apply(_ edits: [Edit], then: @escaping () -> Void) {
            edits.forEach(q.add)
            q.apply(bridge: bridge) { _ in
                if q.failed { line("UYGULAMA HATASI: \(q.message ?? "?")") }
                // Sürücü açılıp tableti bağlasın
                DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: then)
            }
        }

        DispatchQueue.global().async {
            var prev = scan()
            line("ilk tarama: \(prev.count) parametre")
            var changedIn: [String: [Int]] = [:]
            var values: [String: [String]] = [:]
            for r in 0..<rounds {
                let sem = DispatchSemaphore(value: 0)
                DispatchQueue.main.async {
                    var edits: [Edit] = []
                    for (i, it) in list.enumerated() where it.code >> r & 1 == 1 {
                        state[i].toggle(); edits.append(state[i] ? it.alt : it.orig)
                    }
                    apply(edits) { sem.signal() }
                }
                sem.wait()
                let now = scan()
                for k in Set(prev.keys).union(now.keys) where prev[k] != now[k] {
                    changedIn[k, default: []].append(r)
                    values[k, default: [prev[k] ?? "–"]].append(now[k] ?? "–")
                }
                line("tur \(r): \(now.count) parametre")
                prev = now
            }
            // Eşle
            line("\n== EŞLEME (parametre → ayar)")
            for k in changedIn.keys.sorted() {
                let code = changedIn[k]!.reduce(0) { $0 | 1 << $1 }
                let name = list.first { $0.code == code }?.name ?? "? (kod \(code))"
                line("\(k)  →  \(name)   değerler: \(values[k]!.map { String($0.prefix(40)) }.joined(separator: " → "))")
            }
            // Geri al
            let sem = DispatchSemaphore(value: 0)
            DispatchQueue.main.async {
                let edits = list.indices.filter { state[$0] }.map { list[$0].orig }
                line("\ngeri alınan ayar: \(edits.count)")
                apply(edits) { sem.signal() }
            }
            sem.wait()
            let final = scan()
            let diff = Set(final.keys).union(prev.keys).filter { k in
                // ilk tarama ile karşılaştırmak için yeniden: değişen kalan
                changedIn[k] != nil && final[k] != values[k]?.first
            }
            line("geri almadan sonra ilk hâline dönmeyen eşlenmiş parametre: \(diff.count) \(diff.sorted().prefix(20))")
            line("BİTTİ")
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }
}
