import Foundation

/// Wacom sürücüsünün `com.wacom.wacomtablet.prefs` dosyasından ExpressKey ve kadran atamalarını okur (yalnız okuma).
public struct WacomPrefs: Codable, Sendable {
    public struct Button: Codable, Sendable, Hashable {
        /// "LeftButton1"… "RightButton5"
        public var name: String
        public var function: Int
        /// Wacom'un tuş dizgesi (ör. "&command;z", "&up;").
        public var keystroke: String?
        /// Değiştirici tuş işlevi için (ör. "&option;&control;").
        public var modifier: String?
        public var shortcutName: String?
        /// Ekran paneli işlevinde (61) panelin adı (ör. "Radial menu", "Keypad", "Pan/Zoom").
        public var panel: String?

        public init(name: String, function: Int, keystroke: String?, modifier: String?, shortcutName: String?, panel: String? = nil) {
            self.name = name; self.function = function; self.keystroke = keystroke; self.modifier = modifier; self.shortcutName = shortcutName
            self.panel = panel
        }

        /// Companion'ın yakalayabileceği tuş vuruşu (yalnız tuş vuruşu işlevlerinde).
        public var chord: KeyChord? { function == 8 ? keystroke.flatMap(WacomKeystroke.chord) : nil }

        /// Kullanıcıya gösterilecek Türkçe ad.
        public var title: String {
            switch function {
            case 8:
                if let c = chord { return c.displayName }
                return shortcutName ?? keystroke.map(WacomKeystroke.display) ?? "Kısayol"
            case 9: let m = WacomModifierSet(wacom: modifier ?? ""); return m.isEmpty ? "Değiştirici" : "Değiştirici: " + m.display
            case 61 where panel != nil: return WacomOnScreenPanel.title(panel!)
            case 0: return "Kapalı"
            default: return WacomFunctions.name(function) ?? shortcutName ?? "Wacom işlevi (\(function))"
            }
        }
    }

    public struct DialMode: Codable, Sendable, Hashable {
        /// 8 = kısayol; 44 kaydır/yakınlaştır, 51 döndür, 47 atla (Wacom Center metinlerinden çıkarım).
        public var function: Int? = nil
        public var name: String
        public var increase: String
        public var decrease: String
        public var isEmpty: Bool { increase.isEmpty && decrease.isEmpty }
        public var increaseChord: KeyChord? { WacomKeystroke.chord(increase) }
        public var decreaseChord: KeyChord? { WacomKeystroke.chord(decrease) }
        public static var functionNames: [Int: String] { Dictionary(uniqueKeysWithValues: WacomFunctions.dial.map { ($0.code, $0.name) }) }
        public var title: String {
            if !name.isEmpty { return name }
            if let f = function, f != 8 { return WacomFunctions.dialName(f) ?? "Wacom işlevi (\(f))" }
            if isEmpty { return "Boş" }
            return "\(WacomKeystroke.display(decrease)) / \(WacomKeystroke.display(increase))"
        }
    }

    public struct Container: Codable, Sendable {
        /// nil = tüm uygulamalar
        public var bundleID: String?
        public var appName: String?
        public var buttons: [String: Button] = [:]
        /// "leftdial"/"rightdial" → 3 mod
        public var dials: [String: [DialMode]] = [:]
    }

    public var containers: [Container] = []
    public var tabletName: String?
    /// Kalem düğmeleri ("Tüm uygulamalar" kalemi): "Tip", "Upper", "Lower", "Third" → düğme.
    public var penButtons: [String: Button]? = nil
    /// Wacom dosyasından okunduğu an (önbellek için).
    public var readAt: Date?
    /// Wacom'daki uygulamaya özel profiller ("Tüm uygulamalar" hariç).
    public struct App: Codable, Sendable, Hashable, Identifiable {
        public var bundleID: String
        public var name: String
        public var path: String
        public var id: String { bundleID }
        public init(bundleID: String, name: String, path: String) { self.bundleID = bundleID; self.name = name; self.path = path }
    }
    public var apps: [App]? = nil
    /// Wacom'un ekran panelleri (ızgara paneller, kalem hareketleri, radyal menüler): `WindowsInterface/OnScreenInterface/Panels`.
    public var panels: [WacomOnScreenPanel]? = nil

    /// Tek değerli ayarlar ("Tüm uygulamalar"): anahtar `WacomPrefs.key(anchor, path)`.
    public var values: [String: String]? = nil

    public static func key(_ anchor: String, _ path: [String]) -> String { anchor + ":" + path.joined(separator: "/") }
    public func value(_ anchor: String, _ path: [String]) -> String? { values?[Self.key(anchor, path)] }

    /// Okunan tek değerli ayarlar (yol, Wacom'un kendi anahtar adlarıyla).
    public static let trackedValues: [(String, [String])] = [
        ("root", ["WCAutoStart"]), ("root", ["ShowSystemTrayIcon"]),
        ("tablet", ["TabletName"]), ("tablet", ["DefaultTabName"]), ("tablet", ["SensorID"]),
        ("transducer", ["TransducerName"]), ("transducer", ["DefaultTransName"]),
        ("root", ["SideSwitchPressAndTap"]), ("root", ["ClickSound"]), ("root", ["LeftHandedMouse"]),
        ("tablet", ["BluetoothTimeoutEnabled"]), ("tablet", ["ExpressKeysShowButtonHUD"]), ("tablet", ["Battery", "BatteryLowWarning"]),
        ("tablet", ["ContextManager", "FinePointOverlay", "ShowPrecisionOverlay"]), ("tablet", ["ContextManager", "FinePointOverlay", "FinePointScale"]),
        ("tablet", ["BacklightBrightness"]),
        ("tablet", ["ScrollScale"]), ("tablet", ["ZoomScale"]), ("tablet", ["RotateScale"]), ("tablet", ["WheelScale"]),
        ("tablet", ["PenButtonPanScrollingFactor"]),
        ("transducer", ["TransducerTipButtonSettings", "TipUpAssistEnabled"]),
        ("transducer", ["TransducerTipButtonSettings", "PressureCurveControlPoint"]),
        ("transducer", ["DoubleClickTime"]),
        ("penScreenAreas", ["MouseSpeed"]), ("penScreenAreas", ["Ballistic"]), ("penScreenAreas", ["MouseHeight"]),
    ] + ["leftdial", "rightdial"].flatMap { d in (1...3).flatMap { m in
        [("container", ["TouchRings", d, "TouchStripModes", "mode\(m)", "TouchStripDirection"]),
         ("container", ["TouchRings", d, "TouchStripModes", "mode\(m)", "TouchStripSpeed2"])] } }

    /// Uygulamanın Wacom kapsayıcısı; yoksa "tüm uygulamalar".
    public func container(for bundleID: String?) -> Container? {
        if let b = bundleID, b != "*", let c = containers.first(where: { $0.bundleID == b }) { return c }
        return containers.first { $0.bundleID == nil }
    }


    public static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Group Containers/EG27766DY7.com.wacom.WacomTabletDriver/Library/Preferences/com.wacom.wacomtablet.prefs")
    }

    /// DİKKAT: Wacom'un Group Container'ını okur; macOS 15 bunun için "başka uygulamaların verileri" izni sorar.
    /// Yalnız kullanıcı düğmeye bastığında çağrılmalı; sonuç `cache` ile Companion'ın kendi klasörüne saklanır.
    public static func readFromWacom(url: URL = defaultURL) -> WacomPrefs? {
        guard let d = try? Data(contentsOf: url) else { return nil }
        var p = parse(d)
        p?.readAt = Date()
        return p
    }

    /// Companion'ın kendi klasöründeki kopya (izin gerektirmez).
    public static var cacheURL: URL {
        SettingsStore.defaultURL.deletingLastPathComponent().appendingPathComponent("wacom-keys.json")
    }

    public static func loadCache(url: URL = cacheURL) -> WacomPrefs? {
        guard let d = try? Data(contentsOf: url) else { return nil }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(WacomPrefs.self, from: d)
    }

    public func saveCache(url: URL = cacheURL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(self).write(to: url, options: .atomic)
    }

    public static func parse(_ data: Data) -> WacomPrefs? {
        guard let doc = try? XMLDocument(data: data, options: []) , let root = doc.rootElement() else { return nil }
        func child(_ e: XMLElement?, _ n: String) -> XMLElement? { e?.elements(forName: n).first }
        func text(_ e: XMLElement?, _ n: String) -> String? { child(e, n)?.stringValue }

        // AppIDn → (bundle id, ad)
        var apps: [Int: (String?, String?)] = [:]
        var appList: [App] = []
        if let map = (try? root.nodes(forXPath: ".//ApplicationMap"))?.first as? XMLElement {
            for case let e as XMLElement in map.children ?? [] {
                guard let name = e.name, name.hasPrefix("AppID"), let i = Int(name.dropFirst(5)) else { continue }
                apps[i] = (text(e, "ApplicationSecondaryId"), text(e, "ApplicationName"))
                if i > 0, text(e, "ApplicationRemoved") != "true", let b = text(e, "ApplicationSecondaryId"), !b.isEmpty {
                    appList.append(App(bundleID: b, name: text(e, "ApplicationName") ?? b, path: text(e, "ApplicationLongName") ?? ""))
                }
            }
        }

        var out = WacomPrefs()
        out.apps = appList
        out.panels = child(child(child(root, "WindowsInterface"), "OnScreenInterface"), "Panels")?.elements(forName: "ArrayElement").compactMap { e in
            guard let n = text(e, "PanelName"), let l = Int(text(e, "PanelLayout") ?? "") else { return nil }
            return WacomOnScreenPanel(name: n, layout: l, nameID: Int(text(e, "PanelNameDispStrID") ?? ""))
        }
        guard let tablet = child(child(root, "TabletArray"), "ArrayElement") else { return out }
        out.tabletName = text(tablet, "TabletName")
        let allTransducer = child(tablet, "TabletTransducerArray")?.elements(forName: "ArrayElement")
            .first { text($0, "ApplicationAssociated") == "0" }
        let allContainer = child(tablet, "TabletControlContainerArray")?.elements(forName: "ArrayElement")
            .first { text($0, "ApplicationAssociated") == "0" }
        var vals: [String: String] = [:]
        let penArea = (try? WacomPrefsEditor.penScreenAreas(root, bundleID: nil))?.first
        for (anchor, path) in trackedValues {
            var e: XMLElement? = anchor == "root" ? root : anchor == "tablet" ? tablet : anchor == "transducer" ? allTransducer
                : anchor == "penScreenAreas" ? penArea : allContainer
            for n in path { e = child(e, n) }
            if let v = e?.stringValue { vals[key(anchor, path)] = v }
        }
        out.values = vals
        if let tr = child(child(tablet, "TabletTransducerArray"), "ArrayElement") {
            var pen: [String: Button] = [:]
            for slot in ["Tip", "Upper", "Lower", "Third"] {
                guard let e = child(tr, "Transducer\(slot)ButtonSettings") else { continue }
                pen[slot] = Button(name: slot, function: Int(text(e, "ButtonFunction") ?? "0") ?? 0,
                                   keystroke: text(e, "Keystroke"), modifier: text(e, "Modifier"),
                                   shortcutName: text(e, "ButtonKeystrokeShortcutName"), panel: text(e, "Panel"))
            }
            out.penButtons = pen
        }
        for c in child(tablet, "TabletControlContainerArray")?.elements(forName: "ArrayElement") ?? [] {
            let appIndex = Int(text(c, "ApplicationAssociated") ?? "0") ?? 0
            var con = Container()
            if appIndex != 0 { con.bundleID = apps[appIndex]?.0 ?? "app\(appIndex)"; con.appName = apps[appIndex]?.1 }
            for b in child(c, "TabletControlsButtonsArray")?.elements(forName: "ArrayElement") ?? [] {
                guard let name = text(b, "ButtonName") else { continue }
                con.buttons[name] = Button(name: name, function: Int(text(b, "ButtonFunction") ?? "0") ?? 0,
                                           keystroke: text(b, "Keystroke"), modifier: text(b, "Modifier"),
                                           shortcutName: text(b, "ButtonKeystrokeShortcutName"), panel: text(b, "Panel"))
            }
            for dial in child(c, "TouchRings")?.children ?? [] {
                guard let dial = dial as? XMLElement, let dn = dial.name, let modes = child(dial, "TouchStripModes") else { continue }
                con.dials[dn] = (1...3).map { i in
                    let m = child(modes, "mode\(i)")
                    return DialMode(function: Int(text(m, "TouchStripFunction") ?? ""),
                                    name: text(m, "TouchStripKeystrokeName") ?? "",
                                    increase: text(m, "TouchStripKeystrokeIncrease") ?? "",
                                    decrease: text(m, "TouchStripKeystrokeDecrease") ?? "")
                }
            }
            out.containers.append(con)
        }
        return out
    }
}

/// Wacom tuş dizgesi ("&command;&shift;x", "&up;", "[", "&rsqbracket;") ↔ KeyChord (ABD klavye düzeni tuş kodları).
public enum WacomKeystroke {
    static let modifierBits: [String: UInt64] = [
        "command": 0x10_0000, "shift": 0x02_0000, "alt": 0x08_0000, "option": 0x08_0000, "control": 0x04_0000,
    ]
    static let named: [String: Int] = [
        "up": 126, "down": 125, "left": 123, "right": 124, "space": 49, "return": 36, "enter": 76, "tab": 48,
        "esc": 53, "escape": 53, "delete": 51, "backspace": 51, "fwddelete": 117, "home": 115, "end": 119,
        "pageup": 116, "pagedown": 121, "rsqbracket": 30, "lsqbracket": 33, "amp": -2,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100, "f9": 101,
        "f10": 109, "f11": 103, "f12": 111, "f13": 105, "f14": 107, "f15": 113,
    ]
    static let chars: [Character: Int] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12,
        "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23,
        "=": 24, "9": 25, "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34,
        "p": 35, "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46,
        ".": 47, "`": 50,
    ]

    /// Tokenlara ayırır: "&command;" → ("command", true), "x" → ("x", false).
    static func tokens(_ s: String) -> [(String, Bool)] {
        var out: [(String, Bool)] = []
        var i = s.startIndex
        while i < s.endIndex {
            if s[i] == "&", let semi = s[i...].firstIndex(of: ";"), s.distance(from: i, to: semi) < 40 {
                out.append((String(s[s.index(after: i)..<semi]).lowercased(), true)); i = s.index(after: semi)
            } else { out.append((String(s[i]), false)); i = s.index(after: i) }
        }
        return out
    }

    /// Tek tuşlu dizgeyi KeyChord'a çevirir; birden fazla tuş veya bilinmeyen tuş varsa nil.
    public static func chord(_ s: String) -> KeyChord? {
        var mods: UInt64 = 0, key: Int?
        for (t, isEntity) in tokens(s) {
            if isEntity, let m = modifierBits[t] { mods |= m; continue }
            let code: Int?
            if isEntity, let vk = virtualKey(t) { code = vk }
            else if isEntity { code = named[t] } else { code = t.lowercased().first.flatMap { chars[$0] } }
            guard let c = code, c >= 0, key == nil else { return nil }
            if !isEntity, t != t.lowercased() { mods |= 0x02_0000 }   // büyük harf = ⇧
            key = c
        }
        guard let k = key else { return nil }
        return KeyChord(keyCode: k, modifiers: mods)
    }

    /// Sürücünün kendi yazdığı biçim (AppleScript ya da Wacom Center kısayol kaydı): "vk=6:cc=7a:kb=0" → tuş kodu 6.
    static func virtualKey(_ entity: String) -> Int? {
        guard entity.hasPrefix("vk=") else { return nil }
        return Int(entity.dropFirst(3).prefix { $0.isNumber })
    }

    /// Okunabilir gösterim (ör. "⌥[").
    public static func display(_ s: String) -> String {
        if let c = chord(s) { return c.displayName }
        let sym: [String: String] = ["command": "⌘", "shift": "⇧", "alt": "⌥", "option": "⌥", "control": "⌃", "spacem": "Boşluk",
                                     "up": "↑", "down": "↓", "left": "←", "right": "→", "rsqbracket": "]", "lsqbracket": "["]
        return tokens(s).map { t, e in e ? (sym[t] ?? t) : t.uppercased() }.joined()
    }
}

/// Wacom'un ekran paneli (Wacom Center → On-Screen Controls). Tuşa işlev 61 + `Panel` = ad ile atanır.
/// `PanelLayout` (2026-12-03, Wacom yedeklerinden ölçüldü): 0, 1, 2, 7 ızgara panel; 6 radyal menü; 8, 9 kalem hareketi;
/// 10 ve üstü Wacom'un iç panelleri (kadran / ExpressKey / kalem / Workflow ekranları) — tuşa atanmaz.
public struct WacomOnScreenPanel: Codable, Sendable, Hashable, Identifiable {
    public enum Kind: Sendable { case grid, radial, gesture, internalPanel }
    public var name: String
    public var layout: Int
    /// Wacom'un yerelleştirme kimliği (tuşa `PSGPanelNameID` olarak yazılır; kullanıcı panelinde 0)
    public var nameID: Int?
    public var id: String { name }
    public init(name: String, layout: Int, nameID: Int?) { self.name = name; self.layout = layout; self.nameID = nameID }

    public var kind: Kind {
        switch layout {
        case 6: return .radial
        case 8, 9: return .gesture
        case 0...7: return .grid
        default: return .internalPanel
        }
    }

    /// Wacom'un hazır panellerinin Türkçe adı; kullanıcının panelinde kendi adı.
    public static func title(_ name: String) -> String {
        let tr: [String: String] = [
            "Radial menu": "Radyal menü", "Express menu": "Express menü", "App shortcuts": "Uygulama kısayolları",
            "Brush tools": "Fırça araçları", "Keypad": "Tuş takımı", "Pen display modifiers": "Ekranlı tablet değiştiricileri",
            "Photoshop Colorist": "Photoshop renk", "Photoshop drawing": "Photoshop çizim", "Wacom screen keys": "Wacom ekran tuşları",
            "Pan/Scroll": "Kaydır / sürükle", "Pan/Scroll (Legacy)": "Kaydır / sürükle (eski)", "Pan/Zoom": "Kaydır / yakınlaştır",
            "Scroll": "Kaydır", "Wheel": "Tekerlek", "Zoom": "Yakınlaştır",
        ]
        return tr[name] ?? name
    }

    /// Wacom Center'daki simge adı (Assets.car)
    public var iconName: String {
        switch name {
        case "Express menu": return "05wacom04-expressMenu"
        case "Keypad": return "05wacom05-keypad"
        case "Brush tools": return "04creative05-brushPanel"
        case "App shortcuts": return "03arrows10-appShortcuts"
        case "Pan/Zoom": return "02keys15-panZoom"
        case "Zoom": return "02keys16-zoom"
        case "Scroll", "Wheel": return "01clicks08-scroll"
        case "Pan/Scroll", "Pan/Scroll (Legacy)": return "01clicks09-panScroll"
        default:
            switch kind {
            case .radial: return "05wacom03-radialMenu"
            case .gesture: return "05wacom06-generalGesture"
            default: return "OSS-Grid-Keypad"
            }
        }
    }
}

/// Wacom'un "Klavye değiştirici" işlevi (9): basılı kaldıkça tutulan değiştiriciler ve isteğe bağlı tık.
/// Dosyada `<Modifier type="kestring">&shift;&spacem;</Modifier>` (Wacom yedeklerinden ölçüldü; boşluk = `&spacem;`).
/// Tık belirteçleri Wacom Center'ın dizgelerinden: `&click;` sol, `&mclick;` orta, `&rclick;` sağ, `&wheel;` tekerlek.
public struct WacomModifierSet: Hashable, Sendable {
    public static let keyTokens = ["shift", "control", "option", "command", "spacem"]
    public static let clickTokens = ["click", "mclick", "rclick", "wheel"]
    public var tokens: Set<String>

    public init(_ tokens: Set<String> = []) { self.tokens = tokens }

    public init(wacom s: String) {
        var t = Set<String>()
        for (tok, isEntity) in WacomKeystroke.tokens(s) where isEntity {
            t.insert(tok == "alt" ? "option" : tok == "space" ? "spacem" : tok)
        }
        tokens = t
    }

    /// Wacom dizgesi (sabit sıra)
    public var wacomString: String {
        (Self.keyTokens + Self.clickTokens).filter { tokens.contains($0) }.map { "&\($0);" }.joined()
    }

    public var isEmpty: Bool { tokens.isEmpty }

    public var display: String {
        let sym: [String: String] = ["shift": "⇧", "control": "⌃", "option": "⌥", "command": "⌘", "spacem": "Boşluk",
                                     "click": "Sol tık", "mclick": "Orta tık", "rclick": "Sağ tık", "wheel": "Tekerlek"]
        let keys = Self.keyTokens.filter { tokens.contains($0) }.map { sym[$0]! }
        let clicks = Self.clickTokens.filter { tokens.contains($0) }.map { sym[$0]! }
        return (keys + clicks).joined(separator: " + ")
    }
}
