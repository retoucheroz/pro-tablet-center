import AppKit
import CompanionCore
import SwiftUI

/// Wacom'un tablet/kalem ayarları; ilgili sayfalara bölüm bölüm gömülür (Kalem, Kadranlar, Eşleme, Ayarlar).
/// Sürücü üzerinden hemen uygulananlar ile diğerleri sayfanın altındaki “Wacom'a uygula” ile yazılır.
struct WacomSections: View {
    enum Section: Hashable { case penAdvanced, mouse, precision, dials, tablet }
    @EnvironmentObject var model: AppModel
    @Binding var prefs: WacomPrefs?
    let sections: [Section]
    @ObservedObject private var w = WacomSettingsModel.shared
    @ObservedObject private var q = WacomEditQueue.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(sections, id: \.self) { s in
                switch s {
                case .penAdvanced: penAdvancedSection
                case .mouse: mouseSection
                case .precision: precisionSection
                case .dials: dialSection
                case .tablet: tabletSection
                }
            }
        }
        .onAppear { w.load(model.bridge) }
    }

    // MARK: Kalem (gelişmiş)

    private var penAdvancedSection: some View {
        Card(title: "Kalem ucu ve tuşlar") {
            if w.loaded {
                IntSliderRow(title: "Eğim hassasiyeti", value: w.s.tilt, range: 0...1023,
                             hint: "Kalemin eğimini ne kadar hassas algıladığı. Wacom varsayılanı 256.") { v in
                    w.s.tilt = v; w.apply { try $0.setTilt(v) }
                }
                Divider()
            }
            prefToggle("Uç kaldırma desteği", hint: "Kalemi kaldırırken son noktanın kaymasını önler (Wacom: Tip up assist).",
                       anchor: .transducer, path: ["TransducerTipButtonSettings", "TipUpAssistEnabled"], type: "integer", on: "1", off: "0", defaultOn: true)
            Divider()
            let key = ["SideSwitchPressAndTap"]
            let cur = q.pendingValue(.root, key) ?? prefs?.value("root", key) ?? "false"
            HStack {
                Text("Yan tuş modu").frame(minWidth: 96, idealWidth: 160, maxWidth: 220, alignment: .leading)
                Picker("", selection: Binding(get: { cur == "true" }, set: { q.add(.value(anchor: .root, bundleID: nil, path: key, value: $0 ? "true" : "false", type: "bool")) })) {
                    Text("Havada tık").tag(false)
                    Text("Tıkla ve dokun").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(minWidth: 120, maxWidth: 260)
            }
            Text("Havada tık: uç tablete değmeden tuşa basınca tıklar. Tıkla ve dokun: tuşa basılı tutup uçla dokununca tıklar (yanlış tıkları azaltır).")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            pendingMark(q.pendingValue(.root, key) != nil)
        }
    }

    // MARK: Fare modu (Wacom Center › Eşleme › Gelişmiş; ölçüm 2026-12-02)

    private var mouseSection: some View {
        Card(title: "Fare modu") {
            Text("Kalem “Fare” modundayken geçerlidir (Kalem sayfası › Kalem modu). Değerler Wacom'un kendi ölçeğiyle (1–9) aynıdır.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            stepRow("Fare hızı", key: "MouseSpeed", low: "Yavaş", high: "Hızlı")
            let bk = ["Ballistic"]
            let pendB = q.pendingValue(.penScreenAreas, bk)
            let ball = Int(pendB ?? prefs?.value("penScreenAreas", bk) ?? "") ?? 1
            HStack {
                Text("Fare ivmesi").frame(minWidth: 96, idealWidth: 160, maxWidth: 220, alignment: .leading)
                // Wacom dosyasında ters: Kapalı = 3 … Yüksek = 0
                Picker("", selection: Binding(get: { WacomScales.accelerationLevel(ballistic: ball) }, set: { lvl in
                    q.add(.value(anchor: .penScreenAreas, bundleID: nil, path: bk, value: "\(WacomScales.ballistic(level: lvl))", type: "integer"))
                })) {
                    Text("Kapalı").tag(0); Text("Düşük").tag(1); Text("Orta").tag(2); Text("Yüksek").tag(3)
                }.labelsHidden().pickerStyle(.segmented).frame(minWidth: 120, maxWidth: 300)
                if pendB != nil { Image(systemName: "clock").foregroundStyle(Color.accentColor) }
            }
            stepRow("Fare yüksekliği", key: "MouseHeight", low: "Düşük", high: "Yüksek",
                    hint: "İmleci yeniden konumlamak için kalemi ne kadar kaldırmanız gerektiği.")
        }
    }

    private func stepRow(_ title: String, key: String, low: String, high: String, hint: String? = nil) -> some View {
        let path = [key]
        let pend = q.pendingValue(.penScreenAreas, path)
        let cur = Double(pend ?? prefs?.value("penScreenAreas", path) ?? "") ?? 5
        return VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(L(title)).frame(minWidth: 96, idealWidth: 160, maxWidth: 220, alignment: .leading)
                Text(L(low)).font(.caption).foregroundStyle(.secondary)
                Slider(value: Binding(get: { cur }, set: { v in
                    q.add(.value(anchor: .penScreenAreas, bundleID: nil, path: path, value: "\(Int(v.rounded()))", type: "integer"))
                }), in: 1...9, step: 1).frame(minWidth: 120, maxWidth: 220)
                Text(L(high)).font(.caption).foregroundStyle(.secondary)
                Text("\(Int(cur))").monospacedDigit().frame(width: 24)
                if pend != nil { Image(systemName: "clock").foregroundStyle(Color.accentColor) }
            }
            if let hint { Text(L(hint)).font(.caption).foregroundStyle(.secondary) }
        }
    }

    // MARK: Wacom hassas modu (ölçek = 0.5 × 2^((kademe−1)/2); ölçüm: 1→0.5, 5→2.0, 6→2.83, 7→4.0)

    static func precisionScale(step: Double) -> Double { WacomScales.precisionScale(step: step) }
    static func precisionStep(scale: Double) -> Double { WacomScales.precisionStep(scale: scale) }

    private var precisionSection: some View {
        Card(title: "Wacom hassas modu") {
            let path = ["ContextManager", "FinePointOverlay", "FinePointScale"]
            let pend = q.pendingValue(.tablet, path)
            let scale = Double(pend ?? prefs?.value("tablet", path) ?? "") ?? 2
            let step = Self.precisionStep(scale: scale)
            HStack {
                Text("Hassasiyet").frame(minWidth: 96, idealWidth: 160, maxWidth: 220, alignment: .leading)
                Text("İnce").font(.caption).foregroundStyle(.secondary)
                Slider(value: Binding(get: { step }, set: { v in
                    q.add(.value(anchor: .tablet, bundleID: nil, path: path,
                                 value: String(format: "%.6f", Self.precisionScale(step: v.rounded())), type: "double"))
                }), in: 1...7, step: 1).frame(minWidth: 120, maxWidth: 220)
                Text("Çok ince").font(.caption).foregroundStyle(.secondary)
                Text(String(format: "×%.2g", scale)).monospacedDigit().frame(width: 50, alignment: .leading)
                if pend != nil { Image(systemName: "clock").foregroundStyle(Color.accentColor) }
            }
            Text("Bir ExpressKey'e ya da kalem tuşuna “Hassas mod” atanınca geçerli olur: tuşa basılıyken kalem hareketi bu oranda yavaşlar. (Pro Center'ın kendi hassas modu ⌃⌥⌘F ile ayrı çalışır.)")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            prefToggle("Hassas mod göstergesi", hint: "Hassas mod açıkken ekranda çerçeve gösterir.",
                       anchor: .tablet, path: ["ContextManager", "FinePointOverlay", "ShowPrecisionOverlay"], type: "bool", on: "true", off: "false", defaultOn: true)
        }
    }

    // MARK: Kadranlar

    private var dialSection: some View {
        Card(title: "Kadranlar") {
            let con = prefs?.container(for: nil)
            ForEach([("leftdial", "Sol kadran"), ("rightdial", "Sağ kadran")], id: \.0) { dial, title in
                VStack(alignment: .leading, spacing: 6) {
                    Text(L(title)).font(.subheadline.weight(.semibold))
                    ForEach(1...3, id: \.self) { m in
                        let path = ["TouchRings", dial, "TouchStripModes", "mode\(m)", "TouchStripDirection"]
                        let name = con?.dials[dial]?[m - 1].title ?? "Mod \(m)"
                        let cur = q.pendingValue(.container, path) ?? prefs?.value("container", path) ?? "-1"
                        Toggle("Mod \(m) · \(name): yönü ters çevir", isOn: Binding(get: { cur == "1" }, set: {
                            q.add(.value(anchor: .container, bundleID: nil, path: path, value: $0 ? "1" : "-1", type: "integer"))
                        }))
                    }
                }
            }
            Divider()
            Text("Wacom işlevlerinin hızı").font(.subheadline.weight(.semibold))
            scaleRow("Kaydırma hızı", key: "ScrollScale", range: 1...10, def: 3)
            scaleRow("Yakınlaştırma hızı", key: "ZoomScale", range: 0.5...5, def: 1)
            scaleRow("Döndürme hızı", key: "RotateScale", range: 0.5...5, def: 1)
            scaleRow("Kalem tuşuyla kaydırma hızı", key: "PenButtonPanScrollingFactor", range: 1...10, def: 3)
        }
    }

    // MARK: Tablet

    private var tabletSection: some View {
        Card(title: "Tablet") {
            prefToggle("Tuş göstergesi", hint: "ExpressKey'e dokununca veya basınca atanmış görevleri ekranda gösterir.",
                       anchor: .tablet, path: ["ExpressKeysShowButtonHUD"], type: "bool", on: "true", off: "false", defaultOn: true)
            prefToggle("Kablosuz zaman aşımı", hint: "Bluetooth ile bağlıyken 15 dakika kullanılmazsa tablet uyur (pil tasarrufu).",
                       anchor: .tablet, path: ["BluetoothTimeoutEnabled"], type: "bool", on: "true", off: "false", defaultOn: true)
            prefToggle("Pil azaldı uyarısı", hint: "Pil azalınca bildirim gösterir.",
                       anchor: .tablet, path: ["Battery", "BatteryLowWarning"], type: "bool", on: "true", off: "false", defaultOn: true)
            Divider()
            HStack {
                Text("Tablet yönü").frame(minWidth: 96, idealWidth: 160, maxWidth: 220, alignment: .leading)
                OrientationPicker()
            }
            LeftHandedCursorToggle()
        }
    }

    // MARK: Yardımcılar

    private func prefToggle(_ title: String, hint: String, anchor: WacomPrefsEditor.Anchor, path: [String], type: String,
                            on: String, off: String, defaultOn: Bool) -> some View {
        let pend = q.pendingValue(anchor, path)
        let cur = pend ?? prefs?.value(anchor.rawValue, path)
        return VStack(alignment: .leading, spacing: 2) {
            Toggle(L(title), isOn: Binding(get: { cur.map { $0 == on } ?? defaultOn },
                                        set: { q.add(.value(anchor: anchor, bundleID: nil, path: path, value: $0 ? on : off, type: type)) }))
            Text(L(hint)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            pendingMark(pend != nil)
        }
    }

    private func scaleRow(_ title: String, key: String, range: ClosedRange<Double>, def: Double) -> some View {
        let pend = q.pendingValue(.tablet, [key])
        let cur = Double(pend ?? prefs?.value("tablet", [key]) ?? "") ?? def
        return HStack {
            Text(L(title)).frame(minWidth: 96, idealWidth: 160, maxWidth: 220, alignment: .leading)
            Slider(value: Binding(get: { cur }, set: { v in
                let r = (v * 2).rounded() / 2
                q.add(.value(anchor: .tablet, bundleID: nil, path: [key], value: String(format: "%.6f", r), type: "double"))
            }), in: range, step: 0.5).frame(minWidth: 120, maxWidth: 220)
            Text(String(format: "×%.1f", cur)).monospacedDigit().frame(width: 50, alignment: .leading)
            if pend != nil { Image(systemName: "clock").foregroundStyle(Color.accentColor) }
        }
    }

    @ViewBuilder private func pendingMark(_ on: Bool) -> some View {
        if on { Label("Uygulanmayı bekliyor", systemImage: "clock").font(.caption).foregroundStyle(Color.accentColor) }
    }
}

/// Başlıklı koyu kart.
struct Card<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L(title)).font(.title3.weight(.semibold))
            content
        }
        .padding(18)
        .frame(maxWidth: 760, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.05)))
    }
}

/// Bırakınca yazan tamsayı kaydırıcısı.
struct IntSliderRow: View {
    let title: String
    let value: Int
    let range: ClosedRange<Int>
    var step = 1
    var unit = ""
    let hint: String
    let commit: (Int) -> Void
    @State private var local: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(L(title)).frame(minWidth: 96, idealWidth: 160, maxWidth: 220, alignment: .leading)
                Slider(value: Binding(get: { local ?? Double(value) }, set: { local = $0 }),
                       in: Double(range.lowerBound)...Double(range.upperBound), step: Double(step)) { editing in
                    if !editing, let l = local { commit(Int(l)); local = nil }
                }.frame(minWidth: 120, maxWidth: 260)
                Text("\(Int(local ?? Double(value)))\(unit.isEmpty ? "" : " " + unit)").monospacedDigit().frame(width: 70, alignment: .leading)
            }
            Text(L(hint)).font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Tık eşiği ve en yüksek basınç (sürücü üzerinden, hemen).
struct PressureRangeEditor: View {
    @ObservedObject private var w = WacomSettingsModel.shared
    @State private var click: Double?
    @State private var maxP: Double?

    var body: some View {
        let levels = Double(max(w.s.pressureLevels, 1))
        let c = click ?? Double(w.s.clickPressure), m = maxP ?? Double(w.s.maxPressure)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Tık eşiği").frame(minWidth: 96, idealWidth: 160, maxWidth: 220, alignment: .leading)
                Slider(value: Binding(get: { c }, set: { click = min($0, m - levels * 0.1) }), in: 2...(levels * 0.6)) { e in if !e { commit() } }
                    .frame(minWidth: 120, maxWidth: 260)
                Text(String(format: "%%%.1f", c / levels * 100)).monospacedDigit().frame(width: 70, alignment: .leading)
            }
            Text("Ucun tık/çizim sayılması için gereken en az baskı. Düşük = hafif dokunuş yeter.").font(.caption).foregroundStyle(.secondary)
            HStack {
                Text("En yüksek basınç").frame(minWidth: 96, idealWidth: 160, maxWidth: 220, alignment: .leading)
                Slider(value: Binding(get: { m }, set: { maxP = max($0, c + levels * 0.1) }), in: (levels * 0.3)...levels) { e in if !e { commit() } }
                    .frame(minWidth: 120, maxWidth: 260)
                Text(String(format: "%%%.0f", m / levels * 100)).monospacedDigit().frame(width: 70, alignment: .leading)
            }
            Text("Bu baskıya ulaşınca tam basınç verilir. Düşük = daha az bastırarak tam kalınlık.").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func commit() {
        let c = Int(click ?? Double(w.s.clickPressure)), m = Int(maxP ?? Double(w.s.maxPressure))
        w.s.clickPressure = c; w.s.maxPressure = m; click = nil; maxP = nil
        w.apply { try $0.setPressureRange(click: c, max: m) }
    }
}

/// Kalem tuşunun Wacom'daki görevi (anında; olmazsa dosya üzerinden; 3. tuş dahil).
/// `bundleID`: seçili uygulamanın Wacom profili (nil = tüm uygulamalar). Kendi Wacom profili olan uygulamalar
/// "Tüm uygulamalar"daki kalem ayarını kullanmaz; fark varsa altta gösterilir ve tek tıkla eşitlenir.
struct PenButtonPrefRow: View {
    let slot: String
    let title: String
    let current: WacomPrefs.Button?
    var bundleID: String? = nil
    @ObservedObject private var q = WacomEditQueue.shared
    @State private var appValue: WacomPrefs.Button?
    @State private var others: [(bundle: String, name: String, button: WacomPrefs.Button)] = []
    private var settingsName: String { "Transducer\(slot)ButtonSettings" }

    private var assignment: WacomPrefsEditor.ButtonAssignment? {
        if let p = q.pendingPenButton(settingsName, bundleID: bundleID) { return p }
        if bundleID != nil { return appValue.map { WacomPrefsEditor.ButtonAssignment(button: $0) } }
        return current.map { WacomPrefsEditor.ButtonAssignment(button: $0) }
    }

    /// Fark gösterilecek uygulamalar: bekleyen düzenlemesi varsa o, yoksa sürücüdeki değer
    private var differing: [(bundle: String, name: String, title: String)] {
        guard bundleID == nil, let mine = assignment else { return [] }
        return others.compactMap { o in
            let theirs = q.pendingPenButton(settingsName, bundleID: o.bundle) ?? WacomPrefsEditor.ButtonAssignment(button: o.button)
            return theirs == mine ? nil : (o.bundle, o.name, PenButtonPrefRow.describe(theirs))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            WacomAssignmentEditor(current: assignment, forPen: true, pending: q.pendingPenButton(settingsName, bundleID: bundleID) != nil) { a in
                q.add(.penButton(bundleID: bundleID, slot: settingsName, a))
            }
            if !differing.isEmpty, let mine = assignment {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: L("Bu ayar şu uygulamalarda geçerli değil; kendi Wacom profilleri var:"))
                        .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    ForEach(differing, id: \.bundle) { d in
                        HStack(spacing: 6) {
                            Text(verbatim: "• \(d.name): \(L(d.title))").font(.caption).foregroundStyle(.secondary)
                            Spacer(minLength: 4)
                            Button(L("Burada da aynı olsun")) { q.add(.penButton(bundleID: d.bundle, slot: settingsName, mine)) }
                                .controlSize(.mini)
                        }
                    }
                    if differing.count > 1 {
                        Button(L("Hepsinde aynı olsun")) {
                            for d in differing { q.add(.penButton(bundleID: d.bundle, slot: settingsName, mine)) }
                        }.controlSize(.small)
                    }
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.08)))
            }
        }
        .task(id: "\(bundleID ?? "*")|\(slot)|\(q.busy)") { load() }
    }

    private func load() {
        let data = try? Data(contentsOf: WacomPrefs.defaultURL)
        let s = settingsName
        let apps = WacomPrefs.loadCache()?.apps ?? []
        let own = bundleID
        DispatchQueue.global(qos: .userInitiated).async {
            var mine: WacomPrefs.Button?
            var list: [(bundle: String, name: String, button: WacomPrefs.Button)] = []
            if let data {
                if let own, let id = WacomPrefsEditor.appID(bundleID: own, in: data) {
                    mine = WacomLiveChannel.penButton(appID: id, slot: s)
                } else if own == nil {
                    for a in apps {
                        guard let id = WacomPrefsEditor.appID(bundleID: a.bundleID, in: data),
                              let b = WacomLiveChannel.penButton(appID: id, slot: s) else { continue }
                        list.append((a.bundleID, a.name, b))
                    }
                }
            }
            DispatchQueue.main.async { appValue = mine; others = list }
        }
    }

    static func describe(_ a: WacomPrefsEditor.ButtonAssignment) -> String {
        switch a {
        case .keystroke(let c, let n): return n.isEmpty ? c.displayName : "\(n) (\(c.displayName))"
        case .function(let f): return WacomFunctions.function(f)?.name ?? "Wacom işlevi (\(f))"
        case .modifier: return "Klavye değiştirici"
        case .panel(let n, _): return WacomOnScreenPanel.title(n)
        }
    }
}
