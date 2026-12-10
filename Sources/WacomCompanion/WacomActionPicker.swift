import AppKit
import CompanionCore
import SwiftUI

/// Wacom Center'ın kendi simgeleri: kurulu Wacom Center.app'in Assets.car'ından çalışma anında okunur
/// (pakete kopyalanmaz; Wacom Center yoksa SF Symbol'e düşülür).
@MainActor
enum WacomCenterIcons {
    private static let bundle: Bundle? = {
        let paths = ["/Applications/Wacom Tablet.localized/Wacom Center.app", "/Applications/Wacom Tablet/Wacom Center.app",
                     "/Applications/Wacom Center.app"]
        return paths.lazy.compactMap { Bundle(path: $0) }.first
    }()
    private static var cache: [String: NSImage?] = [:]
    /// Wacom Center kaldırılırsa da simgeler kalsın diye yerel kopya (yalnız bu Mac'te)
    static var copyDir: URL {
        SettingsStore.defaultURL.deletingLastPathComponent().appendingPathComponent("wacom-icons", isDirectory: true)
    }

    static func image(_ name: String) -> NSImage? {
        if let c = cache[name] { return c }
        let file = copyDir.appendingPathComponent(name + ".tiff")
        var img = bundle?.image(forResource: name)
        if let img, !FileManager.default.fileExists(atPath: file.path), let d = img.tiffRepresentation {
            try? FileManager.default.createDirectory(at: copyDir, withIntermediateDirectories: true)
            try? d.write(to: file, options: .atomic)
        }
        if img == nil { img = NSImage(contentsOf: file) }
        cache[name] = img
        return img
    }

    /// Pro Center'ın kullandığı tüm Wacom simgelerini ve tablet/kalem görsellerini yerel kopyaya alır.
    static func preserveAll() {
        var names = Set(WacomFunctions.all.compactMap(\.wacomIcon))
        names.insert("03arrows08-redo")
        for p in WacomPanelList.all() { names.insert(p.iconName) }
        for n in names { _ = image(n) }
        _ = ArtworkSource.load(WacomArtwork.tablet)
        _ = ArtworkSource.load(WacomArtwork.pen)
    }
}

/// Wacom'daki ekran panelleri (radyal menü, ızgara, kalem hareketi). Önbellekte yoksa (eski önbellek) en yeni
/// Wacom yedeğinden okunur ve önbelleğe eklenir; Wacom'un korumalı klasörüne dokunmaz.
@MainActor
enum WacomPanelList {
    static func all() -> [WacomOnScreenPanel] {
        var cache = WacomPrefs.loadCache()
        if cache?.panels == nil, let p = fromBackup() {
            cache?.panels = p
            try? cache?.saveCache()
            return p.filter { $0.kind != .internalPanel }
        }
        return (cache?.panels ?? []).filter { $0.kind != .internalPanel }
    }

    private static func fromBackup() -> [WacomOnScreenPanel]? {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Wacom/Backups")
        let items = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let newest = items.sorted {
            ((try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
                > ((try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
        }
        for b in newest {
            if let d = try? Data(contentsOf: b.appendingPathComponent("com.wacom.wacomtablet.prefs")), let p = WacomPrefs.parse(d)?.panels {
                return p
            }
        }
        return nil
    }
}

/// Seçicide bir satır: Wacom işlevi, hazır kısayol ya da ekran paneli.
enum WacomActionChoice: Hashable {
    case function(Int)
    case preset(KeyChord, String)
    case panel(WacomOnScreenPanel)
}

/// Wacom Center'daki "Actions" bölümleri.
enum WacomActionSection: String, CaseIterable, Identifiable {
    case recommended = "Önerilen", clicks = "Tıklamalar", keyboard = "Klavye", tablet = "Tablet",
         radial = "Radyal menüler", grid = "Izgara paneller", gesture = "Kalem hareketleri",
         navigation = "Gezinme", apps = "Uygulamalar", other = "Diğer"
    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .recommended: return "star"
        case .clicks: return "cursorarrow.click"
        case .keyboard: return "keyboard"
        case .tablet: return "rectangle.and.pencil.and.ellipsis"
        case .radial: return "circle.circle"
        case .grid: return "square.grid.3x3"
        case .gesture: return "scribble"
        case .navigation: return "arrow.left.arrow.right"
        case .apps: return "app"
        case .other: return "ellipsis.circle"
        }
    }

    var wacomIcon: String? {
        switch self {
        case .clicks: return "Actions-Click"
        case .keyboard: return "Actions-Keyboard"
        case .tablet: return "Actions-Tablet"
        case .navigation: return "Actions-Navigation"
        case .apps: return "Actions-Application"
        case .other: return "Actions-Other"
        case .radial: return "OSS-Landing-Radial"
        case .grid: return "OSS-Landing-Grid"
        case .gesture: return "OSS-Landing-Pen-Gesture"
        case .recommended: return nil
        }
    }

    var group: WacomFunctions.Group? {
        switch self {
        case .recommended: return .recommended
        case .clicks: return .clicks
        case .keyboard: return .keyboard
        case .tablet: return .tablet
        case .navigation: return .navigation
        case .apps: return .apps
        case .other: return .other
        default: return nil
        }
    }

    /// Bu bölümdeki satırlar
    func items(forPen: Bool, panels: [WacomOnScreenPanel]) -> [WacomActionChoice] {
        switch self {
        case .radial: return panels.filter { $0.kind == .radial }.map { .panel($0) }
        case .grid: return panels.filter { $0.kind == .grid }.map { .panel($0) }
        case .gesture: return panels.filter { $0.kind == .gesture }.map { .panel($0) }
        default:
            var list: [WacomActionChoice] = WacomFunctions.all
                .filter { $0.group == group && (forPen ? $0.pen : $0.key) && !($0.code == 61 && !panels.isEmpty) }
                .map { .function($0.code) }
            if self == .keyboard { list.append(.preset(WacomActionChoice.redo, "Yinele")) }
            return list
        }
    }
}

extension WacomActionChoice {
    static let redo = KeyChord(keyCode: 6, modifiers: 0x10_0000 | 0x02_0000)   // ⇧⌘Z

    var title: String {
        switch self {
        case .function(let f): return WacomFunctions.name(f) ?? "Wacom işlevi (\(f))"
        case .preset(_, let n): return n
        case .panel(let p): return WacomOnScreenPanel.title(p.name)
        }
    }
    var detail: String? {
        switch self {
        case .preset(let c, _): return c.displayName
        default: return nil
        }
    }
    var symbol: String {
        switch self {
        case .function(let f): return WacomFunctions.function(f)?.icon ?? "questionmark"
        case .preset: return "arrow.uturn.forward"
        case .panel(let p): return p.kind == .radial ? "circle.circle" : p.kind == .gesture ? "scribble" : "square.grid.3x3"
        }
    }
    var wacomIcon: String? {
        switch self {
        case .function(let f): return WacomFunctions.function(f)?.wacomIcon
        case .preset: return "03arrows08-redo"
        case .panel(let p): return p.iconName
        }
    }
}

/// Wacom Center'daki gibi: solda bölümler, sağda ikonlu işlevler; üstte arama.
struct WacomActionBrowser: View {
    let current: WacomPrefsEditor.ButtonAssignment?
    var forPen = false
    let panels: [WacomOnScreenPanel]
    let select: (WacomActionChoice) -> Void
    @State private var section: WacomActionSection = .recommended
    @State private var search = ""

    private var sections: [WacomActionSection] {
        WacomActionSection.allCases.filter { !$0.items(forPen: forPen, panels: panels).isEmpty }
    }

    var body: some View {
        VStack(spacing: 0) {
            TextField(L("İşlev ara"), text: $search).textFieldStyle(.roundedBorder).padding(10)
            Divider()
            HStack(spacing: 0) {
                if search.isEmpty {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(sections) { s in
                                Button { section = s } label: {
                                    HStack(spacing: 8) {
                                        WacomIconImage(name: s.wacomIcon, symbol: s.symbol, size: 16)
                                        Text(L(s.rawValue)).font(.callout).lineLimit(1)
                                        Spacer(minLength: 0)
                                    }
                                    .padding(.horizontal, 8).padding(.vertical, 6)
                                    .background(RoundedRectangle(cornerRadius: 6).fill(section == s ? Color.accentColor.opacity(0.3) : .clear))
                                    .contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            }
                        }.padding(6)
                    }
                    .frame(width: 170)
                    Divider()
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        if search.isEmpty {
                            rows(section.items(forPen: forPen, panels: panels))
                        } else {
                            ForEach(sections) { s in
                                let found = s.items(forPen: forPen, panels: panels).filter { L($0.title).localizedCaseInsensitiveContains(search) }
                                if !found.isEmpty {
                                    Text(L(s.rawValue)).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                        .padding(.horizontal, 10).padding(.top, 8)
                                    rows(found)
                                }
                            }
                        }
                    }.padding(6)
                }
            }
        }
    }

    private func rows(_ items: [WacomActionChoice]) -> some View {
        ForEach(items, id: \.self) { c in
            let on = isCurrent(c)
            Button { select(c) } label: {
                HStack(spacing: 10) {
                    WacomActionIcon(symbol: c.symbol, on: on, wacom: c.wacomIcon)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(L(c.title)).font(.callout)
                        if let d = c.detail { Text(d).font(.caption.monospaced()).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    if on { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                }
                .padding(.horizontal, 8).padding(.vertical, 3)
                .contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
    }

    private func isCurrent(_ c: WacomActionChoice) -> Bool {
        guard let cur = current else { return false }
        switch (c, cur) {
        case (.function(let f), _): return f == cur.code && !(f == 8 && cur == .keystroke(WacomActionChoice.redo, name: "Yinele"))
        case (.preset(let pc, _), .keystroke(let k, _)): return pc == k
        case (.panel(let p), .panel(let n, _)): return p.name == n
        default: return false
        }
    }
}

/// Bir tuşun / kalem düğmesinin Wacom'daki görevi: ikonlu kart + Wacom tarzı seçici,
/// kısayol ise kaydedici ve elle oluşturucu, değiştirici ise "Klavye değiştiricileri" penceresi.
struct WacomAssignmentEditor: View {
    let current: WacomPrefsEditor.ButtonAssignment?
    var forPen = false
    var pending = false
    let set: (WacomPrefsEditor.ButtonAssignment) -> Void
    @State private var showList = false
    @State private var editModifier: WacomModifierSet?

    private var panels: [WacomOnScreenPanel] { WacomPanelList.all() }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { showList.toggle() } label: {
                HStack(spacing: 12) {
                    WacomActionIcon(symbol: info.symbol, on: true, wacom: info.wacom)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L(info.title)).font(.headline)
                        if let d = info.detail { Text(L(d)).font(.callout.monospaced()).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    Text("Değiştir").font(.callout).foregroundStyle(Color.accentColor)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.06)))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showList, arrowEdge: .bottom) {
                WacomActionBrowser(current: current, forPen: forPen, panels: panels) { c in
                    showList = false
                    choose(c)
                }
                .frame(width: 520, height: 460)
            }

            switch current {
            case .keystroke(let c, _)?:
                VStack(alignment: .leading, spacing: 6) {
                    Text("Tuş kombinasyonu: kutuya tıklayıp basın; ⌘Boşluk gibi sistemin yakaladığı kombinasyonlar için ⌨︎… ile elle seçin.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    ShortcutRecorder(chord: c) { n in set(.keystroke(n, name: n.displayName)) }
                }
            case .modifier(let m)?:
                HStack {
                    Text(WacomModifierSet(wacom: m).isEmpty ? L("Değiştirici seçilmedi") : WacomModifierSet(wacom: m).display)
                        .font(.callout.monospaced())
                    Spacer()
                    Button("Düzenle…") { editModifier = WacomModifierSet(wacom: m) }
                }
            default: EmptyView()
            }

            if pending {
                Label("Uygulanmayı bekliyor (alttaki “Wacom'a uygula”)", systemImage: "clock").font(.caption).foregroundStyle(Color.accentColor)
            }
        }
        .sheet(item: Binding(get: { editModifier.map { ModifierBox(set: $0) } }, set: { editModifier = $0?.set })) { box in
            WacomModifierSheet(initial: box.set) { result in
                editModifier = nil
                if let r = result, !r.isEmpty { set(.modifier(r.wacomString)) }
            }
        }
    }

    private func choose(_ c: WacomActionChoice) {
        switch c {
        case .function(8):
            if case .keystroke? = current { return }
            let k = KeyChord(keyCode: 6, modifiers: 0x10_0000)   // ⌘Z ile başlar; hemen altta değiştirilir
            set(.keystroke(k, name: k.displayName))
        case .function(9):
            if case .modifier(let m)? = current { editModifier = WacomModifierSet(wacom: m) } else { editModifier = WacomModifierSet() }
        case .function(let f): set(.function(f))
        case .preset(let k, let n): set(.keystroke(k, name: n))
        case .panel(let p): set(.panel(name: p.name, nameID: p.nameID))
        }
    }

    private var info: (title: String, detail: String?, symbol: String, wacom: String?) {
        switch current {
        case nil: return ("Okunmadı", nil, "questionmark", nil)
        case .keystroke(let c, let n)?:
            if c == WacomActionChoice.redo && n == "Yinele" { return ("Yinele", c.displayName, "arrow.uturn.forward", "03arrows08-redo") }
            return ("Klavye kısayolu", c.displayName, "keyboard", "02keys01-keyboardShortcut")
        case .modifier(let m)?:
            let s = WacomModifierSet(wacom: m)
            return ("Klavye değiştirici", s.isEmpty ? nil : s.display, "shift", "02keys02-modifier")
        case .panel(let n, _)?:
            let p = panels.first { $0.name == n } ?? WacomOnScreenPanel(name: n, layout: 6, nameID: nil)
            return (WacomOnScreenPanel.title(n), p.kind == .radial ? "Radyal menü" : p.kind == .gesture ? "Kalem hareketi" : "Izgara panel",
                    WacomActionChoice.panel(p).symbol, p.iconName)
        case .function(let f)?:
            let fn = WacomFunctions.function(f)
            return (fn?.name ?? "Wacom işlevi (\(f))", nil, fn?.icon ?? "questionmark", fn?.wacomIcon)
        }
    }
}

private struct ModifierBox: Identifiable {
    let set: WacomModifierSet
    var id: String { "mod" }
}

/// Wacom Center'daki "Klavye değiştiricileri" penceresi: tuşlar + tıklamalar, Uygula / Vazgeç.
struct WacomModifierSheet: View {
    let initial: WacomModifierSet
    let done: (WacomModifierSet?) -> Void
    @State private var set = WacomModifierSet()

    private static let keys: [(String, String)] = [("shift", "Shift ⇧"), ("control", "Control ⌃"), ("option", "Option ⌥"),
                                                   ("command", "Command ⌘"), ("spacem", "Boşluk")]
    private static let clicks: [(String, String)] = [("click", "Sol tık"), ("mclick", "Orta tık"), ("rclick", "Sağ tık"), ("wheel", "Fare tekerleği")]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Klavye değiştiricileri").font(.title3.weight(.semibold))
            Text("Düğme basılı kaldıkça seçilen tuşlar basılı tutulur (ör. ⇧ + Boşluk). İsterseniz bir tıklama da eklenir.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 40) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Tuş").font(.callout.weight(.semibold))
                    ForEach(Self.keys, id: \.0) { k in Toggle(L(k.1), isOn: bind(k.0)) }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Tıklamalar").font(.callout.weight(.semibold))
                    ForEach(Self.clicks, id: \.0) { k in Toggle(L(k.1), isOn: bind(k.0)) }
                }
            }
            .toggleStyle(.checkbox)
            Text(set.isEmpty ? L("Seçim yok") : set.display).font(.callout.monospaced()).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Vazgeç") { done(nil) }.keyboardShortcut(.cancelAction)
                Button("Uygula") { done(set) }.keyboardShortcut(.defaultAction).disabled(set.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420)
        .onAppear { set = initial }
    }

    private func bind(_ t: String) -> Binding<Bool> {
        Binding(get: { set.tokens.contains(t) }, set: { on in if on { set.tokens.insert(t) } else { set.tokens.remove(t) } })
    }
}

/// Tuş kombinasyonunu elle kur: değiştiriciler + tuş listesi. Sistemin yakaladığı kombinasyonlar (⌘Boşluk, ⌃↑…) kaydedilemediği için.
struct ShortcutComposer: View {
    let initial: KeyChord
    let done: (KeyChord?) -> Void
    @State private var mods: UInt64 = 0
    @State private var key: Int = 49

    static let modBits: [(UInt64, String)] = [(0x04_0000, "⌃ Control"), (0x08_0000, "⌥ Option"), (0x02_0000, "⇧ Shift"), (0x10_0000, "⌘ Command")]
    static let keys: [(Int, String)] = {
        var k: [(Int, String)] = [(49, "Boşluk"), (36, "Return"), (48, "Tab"), (53, "Esc"), (51, "Sil (⌫)"), (117, "İleri sil (⌦)"),
                                  (123, "←"), (124, "→"), (126, "↑"), (125, "↓"), (115, "Home"), (119, "End"), (116, "Page Up"), (121, "Page Down")]
        let letters: [(String, Int)] = [("A", 0), ("B", 11), ("C", 8), ("D", 2), ("E", 14), ("F", 3), ("G", 5), ("H", 4), ("I", 34), ("J", 38),
                                        ("K", 40), ("L", 37), ("M", 46), ("N", 45), ("O", 31), ("P", 35), ("Q", 12), ("R", 15), ("S", 1), ("T", 17),
                                        ("U", 32), ("V", 9), ("W", 13), ("X", 7), ("Y", 16), ("Z", 6)]
        k += letters.map { ($0.1, $0.0) }
        let digits: [(String, Int)] = [("0", 29), ("1", 18), ("2", 19), ("3", 20), ("4", 21), ("5", 23), ("6", 22), ("7", 26), ("8", 28), ("9", 25)]
        k += digits.map { ($0.1, $0.0) }
        k += [(27, "-"), (24, "="), (33, "["), (30, "]"), (41, ";"), (39, "'"), (43, ","), (47, "."), (44, "/"), (42, "\\"), (50, "`")]
        let f: [Int] = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111]
        k += f.enumerated().map { (f[$0.offset], "F\($0.offset + 1)") }
        return k
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Kombinasyonu elle seç").font(.headline)
            HStack {
                ForEach(Self.modBits, id: \.0) { b in
                    Toggle(b.1, isOn: Binding(get: { mods & b.0 != 0 }, set: { on in if on { mods |= b.0 } else { mods &= ~b.0 } }))
                        .toggleStyle(.button)
                }
            }
            Picker("Tuş", selection: $key) {
                ForEach(Self.keys, id: \.0) { k in Text(L(k.1)).tag(k.0) }
            }
            .frame(width: 220)
            let chord = KeyChord(keyCode: key, modifiers: mods)
            HStack {
                Text(chord.displayName).font(.title3.monospaced())
                if WacomKeystroke.encode(chord) == nil { Text("Wacom bu tuşu yazamıyor").font(.caption).foregroundStyle(.orange) }
                Spacer()
                Button("Vazgeç") { done(nil) }
                Button("Tamam") { done(chord) }.buttonStyle(.borderedProminent).disabled(WacomKeystroke.encode(chord) == nil)
            }
        }
        .padding(16)
        .frame(width: 440)
        .onAppear {
            mods = initial.modifiers & (0x04_0000 | 0x08_0000 | 0x02_0000 | 0x10_0000)
            if initial.keyCode >= 0 { key = initial.keyCode }
        }
    }
}

/// Wacom simgesi; yoksa SF Symbol.
struct WacomIconImage: View {
    let name: String?
    let symbol: String
    var size: CGFloat = 18

    var body: some View {
        if let n = name, let img = WacomCenterIcons.image(n) {
            Image(nsImage: img).renderingMode(.template).resizable().interpolation(.high).scaledToFit().frame(width: size, height: size)
        } else {
            Image(systemName: symbol).font(.system(size: size * 0.8, weight: .medium)).frame(width: size, height: size)
        }
    }
}
