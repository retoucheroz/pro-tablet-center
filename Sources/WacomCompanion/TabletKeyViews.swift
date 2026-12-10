import AppKit
import CompanionCore
import SwiftUI

/// Bir profile (uygulamaya) ait tablet tuşu kuralları.
struct TabletRulesSection: View {
    @EnvironmentObject var model: AppModel
    let appID: String

    var body: some View {
        Section {
            Toggle("Tablet tuşu kuralları etkin", isOn: Binding(get: { model.settings.tabletKeysEnabled },
                                                                set: { model.setTabletKeysEnabled($0) }))
            Text("ExpressKey ve kadranlara atanmış kısayollar burada yakalanır. Kural yoksa tuş Wacom'daki gibi çalışır; klavyeniz hiç etkilenmez.")
                .font(.caption).foregroundStyle(.secondary)
            KeyGuardControls()
            ForEach(model.rules(for: appID)) { r in
                RuleEditor(rule: r).id(r.id)
            }
            HStack {
                if model.learningForApp == appID {
                    ProgressView().controlSize(.small)
                    Text("Tablet tuşuna basın veya kadranı çevirin…").font(.callout)
                    Button("Vazgeç") { model.cancelLearning() }
                } else {
                    Button { model.startLearning(for: appID) } label: { Label("Tablet tuşu öğret", systemImage: "plus.circle") }
                }
            }
        } header: {
            Text("Tablet tuşları ve kadranlar")
        }
    }
}

/// Yanlışlıkla basma koruması ve "yalnız kalem" kilidi.
struct KeyGuardControls: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Yanlışlıkla basma koruması")
                Spacer()
                Picker("", selection: Binding(get: { model.settings.keyGuard }, set: { model.setKeyGuard($0) })) {
                    ForEach(KeyGuardMode.allCases, id: \.self) { Text(L($0.title)).tag($0) }
                }.labelsHidden().frame(width: 200)
            }
            Text("Açıkken kalem tablete değerken (ya da yakınken) ExpressKey ve kadran olayları yok sayılır; avuç içi tuşa değince iş bozulmaz. Basılıyken tut (⌥, boşluk) tuşları önce basıldıysa çalışmaya devam eder.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Toggle("Yalnız kalem (tüm tablet tuşları ve kadranlar kilitli)", isOn: Binding(get: { model.penOnly }, set: { model.setPenOnly($0) }))
            Text("Bir tuşa \"Pro Center komutu → Yalnız kalem\" atarsanız o tuş kilitliyken de çalışır ve kilidi açar.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct RuleEditor: View {
    @EnvironmentObject var model: AppModel
    @State var rule: TabletKeyRule

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L(rule.trigger.displayName)).font(.title3.monospaced()).frame(minWidth: 56, alignment: .leading)
                TextField("Ad", text: $rule.label).textFieldStyle(.roundedBorder)
                Picker("", selection: $rule.layer) {
                    Text("Her katman").tag(Int?.none)
                    ForEach(1...3, id: \.self) { Text("Katman \($0)").tag(Int?.some($0)) }
                }.labelsHidden().frame(width: 120)
                Button(role: .destructive) { model.removeRule(rule.id) } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless)
            }
            ActionPicker(title: "Basınca", action: $rule.tap, trigger: rule.trigger)
            Toggle("Çift dokunmada farklı eylem", isOn: Binding(
                get: { rule.doubleTap != nil },
                set: { rule.doubleTap = $0 ? .nothing : nil; if $0 { rule.acceleration = nil } }))
            if rule.doubleTap != nil {
                ActionPicker(title: "Çift dokununca", action: Binding(get: { rule.doubleTap ?? .nothing }, set: { rule.doubleTap = $0 }),
                             trigger: rule.trigger)
                Text("Tek dokunuş, çift dokunuş olup olmadığı anlaşılana kadar 0,3 sn gecikir.").font(.caption2).foregroundStyle(.secondary)
            }
            Toggle("Basılı tutunca farklı eylem (yalnız ExpressKey)", isOn: Binding(
                get: { rule.longPress != nil },
                set: { rule.longPress = $0 ? .nothing : nil; if $0 { rule.acceleration = nil } }))
            if rule.longPress != nil {
                ActionPicker(title: "Basılı tutunca", action: Binding(get: { rule.longPress ?? .nothing }, set: { rule.longPress = $0 }),
                             trigger: rule.trigger)
                Text("0,45 sn basılı tutunca çalışır; kısa basış bırakınca gönderilir.").font(.caption2).foregroundStyle(.secondary)
            }
            Toggle("Kadran ivmesi (hızlı çevirince adımları katla)", isOn: Binding(
                get: { rule.acceleration != nil },
                set: { rule.acceleration = $0 ? Acceleration() : nil; if $0 { rule.doubleTap = nil; rule.longPress = nil } }))
            if let acc = rule.acceleration {
                HStack {
                    Text("En çok ×\(acc.maxMultiplier)")
                    Slider(value: Binding(get: { Double(acc.maxMultiplier) }, set: { rule.acceleration?.maxMultiplier = Int($0) }), in: 2...12, step: 1)
                    Text("Hassasiyet")
                    Slider(value: Binding(get: { acc.gain }, set: { rule.acceleration?.gain = $0 }), in: 0.04...0.4)
                }.font(.caption)
            }
        }
        .padding(.vertical, 4)
        .onChange(of: rule) { _, new in model.updateRule(new) }
    }
}

/// Bir sonraki tuş kombinasyonunu kaydeden düğme.
struct ShortcutRecorder: View {
    let chord: KeyChord
    /// Kısayol yokken (keyCode < 0) görünen yazı
    var placeholder: String? = nil
    let onChange: (KeyChord) -> Void
    @State private var recording = false
    @State private var monitor: Any?
    @State private var composing = false

    var body: some View {
        HStack(spacing: 4) {
            Button(L(recording ? "Tuşlara basın…" : chord.keyCode < 0 ? (placeholder ?? "—") : chord.displayName)) { recording ? stop() : record() }
                .font(.body.monospaced())
            // Sistemin yakaladığı kombinasyonlar (⌘Boşluk, ⌃↑…) kaydedilemez: elle seçim
            Button { stop(); composing = true } label: { Image(systemName: "keyboard.badge.ellipsis") }
                .help(L("Kombinasyonu elle seç (⌘Boşluk gibi)"))
                .popover(isPresented: $composing) {
                    ShortcutComposer(initial: chord) { c in composing = false; if let c { onChange(c) } }
                }
        }
        .onDisappear { stop() }
    }
    private func record() {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            let mods = UInt64(e.modifierFlags.intersection([.shift, .control, .option, .command]).rawValue)
            onChange(KeyChord(keyCode: Int(e.keyCode), modifiers: mods))
            stop()
            return nil
        }
    }
    private func stop() {
        recording = false
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
    }
}

/// Eylem seçici: kısayol, komut, kestirme, makro, radyal menü.
struct ActionPicker: View {
    @EnvironmentObject var model: AppModel
    let title: String
    @Binding var action: TabletAction
    let trigger: KeyChord
    /// Radyal menü öğelerinde "Wacom'daki gibi" anlamsız olduğundan gizlenir.
    var allowPass = true

    enum Kind: String, CaseIterable { case pass, nothing, shortcut, command, runShortcut, macro, radial, output, app, url, media, mouse, screen, script, sticky, motion, penMode, cycle, hold, value }

    private var kind: Kind {
        switch action {
        case .passThrough: return .pass
        case .nothing: return .nothing
        case .shortcut, .sequence: return .shortcut
        case .command: return .command
        case .runShortcut: return .runShortcut
        case .macro: return .macro
        case .radialMenu: return .radial
        case .output: return .output
        case .system(let x):
            switch x {
            case .openApp: return .app
            case .openURL: return .url
            case .media: return .media
            case .mouse: return .mouse
            case .screen: return .screen
            case .appleScript: return .script
            case .stickyModifier: return .sticky
            case .playRecording: return .motion
            case .togglePenMode: return .penMode
            }
        case .cycleStep: return .cycle
        case .hold: return .hold
        case .valueStep, .valueSet: return .value
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Yer varsa tek satır; dar panelde (ör. eğim eylemleri) ayrıntı alt satıra iner, taşmaz
            ViewThatFits(in: .horizontal) {
                HStack {
                    if !title.isEmpty { Text(L(title)).frame(width: 100, alignment: .leading) }
                    kindPicker
                    detail
                    Spacer(minLength: 0)
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        if !title.isEmpty { Text(L(title)).frame(width: 100, alignment: .leading) }
                        kindPicker
                        Spacer(minLength: 0)
                    }
                    HStack { detail; Spacer(minLength: 0) }
                        .padding(.leading, title.isEmpty ? 0 : 104)
                }
            }
            if case .macro(let steps) = action {
                MacroEditor(steps: Binding(get: { steps }, set: { action = .macro($0) }))
                    .padding(.leading, title.isEmpty ? 0 : 104)
            }
        }
    }

    private var kindPicker: some View {
        Picker("", selection: Binding(get: { kind }, set: { k in
            switch k {
            case .pass: action = .passThrough
            case .nothing: action = .nothing
            // Ek görevlerde (iki kez / basılı tutma) tetikleyen kısayolu yeniden göndermek anlamsız: ⌘Z ile başlar
            case .shortcut: action = .shortcut(allowPass && trigger.keyCode != 0 ? trigger : KeyChord(keyCode: 6, modifiers: 0x10_0000))
            case .command: action = .command(.nextLayer)
            case .runShortcut: action = .runShortcut("")
            case .macro: action = .macro([])
            case .radial: if let m = model.settings.radialMenus.first { action = .radialMenu(m.id) }
            case .output: action = .output(.midiNote(note: 36, velocity: 100))
            case .app: action = .system(.openApp(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "com.apple.finder"))
            case .url: action = .system(.openURL("https://"))
            case .media: action = .system(.media(.playPause))
            case .mouse: action = .system(.mouse(.rightClick))
            case .screen: action = .system(.screen(.screenshotRegion))
            case .script: action = .system(.appleScript("display notification \"Merhaba\""))
            case .sticky: action = .system(.stickyModifier(0x02_0000))
            case .motion: if let r = MotionRecorder.shared.recordings.first { action = .system(.playRecording(r.id)) }
            case .penMode: action = .system(.togglePenMode)
            case .cycle: if let c = model.settings.toolCycles.first { action = .cycleStep(c.id, 1) }
            case .hold: action = .hold(.option)
            case .value: action = .valueStep(.flow, 1)
            }
        })) {
            if allowPass { Text("Wacom'daki gibi").tag(Kind.pass) }
            Text("Klavye kısayolu").tag(Kind.shortcut)
            Text("Hiçbir şey").tag(Kind.nothing)
            Text("Basılıyken tut (⌥, boşluk…)").tag(Kind.hold)
            Text("Makro").tag(Kind.macro)
            Text("Radyal menü aç").tag(Kind.radial)
            Text("Pro Center komutu").tag(Kind.command)
            Text("Kestirme çalıştır").tag(Kind.runShortcut)
            Text("MIDI / OSC gönder").tag(Kind.output)
            Divider()
            Text("Uygulama aç").tag(Kind.app)
            Text("Adres / dosya aç").tag(Kind.url)
            Text("Medya tuşu").tag(Kind.media)
            Text("Fare (tık / kaydırma)").tag(Kind.mouse)
            Text("Ekran ve sistem").tag(Kind.screen)
            Text("AppleScript").tag(Kind.script)
            Text("Değiştirici kilidi").tag(Kind.sticky)
            Text("Hareketi oynat").tag(Kind.motion)
            Text("Kalem / fare modu").tag(Kind.penMode)
            Text("Araç döngüsü adımı").tag(Kind.cycle)
            Text("Photoshop opaklık / akış").tag(Kind.value)
        }.labelsHidden().frame(width: 170)
    }

    @ViewBuilder private var detail: some View {
        switch action {
        case .shortcut(let c):
            ShortcutRecorder(chord: c) { action = .shortcut($0) }
            Menu {
                ForEach(ShortcutPresets.common, id: \.name) { p in
                    Button("\(L(p.name))  \(p.chord.displayName)") { action = .shortcut(p.chord) }
                }
            } label: { Text("Hazır") }.fixedSize().controlSize(.small)
        case .command(let c):
            Picker("", selection: Binding(get: { c }, set: { action = .command($0) })) {
                ForEach(CompanionCommand.allCases, id: \.self) { Text(L($0.title)).tag($0) }
            }.labelsHidden().frame(width: 200)
        case .runShortcut(let n):
            TextField("Kestirme adı", text: Binding(get: { n }, set: { action = .runShortcut($0) }))
                .textFieldStyle(.roundedBorder).frame(width: 200)
        case .radialMenu(let id):
            Picker("", selection: Binding(get: { id }, set: { action = .radialMenu($0) })) {
                ForEach(model.settings.radialMenus) { Text(L($0.name)).tag($0.id) }
            }.labelsHidden().frame(width: 200)
        case .output(let e):
            OutputEventEditor(event: Binding(get: { e }, set: { action = .output($0) }))
        case .system(let x):
            SystemActionEditor(action: x) { action = .system($0) }
        case .cycleStep(let id, let d):
            Picker("", selection: Binding(get: { id }, set: { action = .cycleStep($0, d) })) {
                ForEach(model.settings.toolCycles) { Text(L($0.name)).tag($0.id) }
            }.labelsHidden().frame(width: 160)
            Picker("", selection: Binding(get: { d }, set: { action = .cycleStep(id, $0) })) {
                Text("Sonraki").tag(1); Text("Önceki").tag(-1)
            }.labelsHidden().pickerStyle(.segmented).frame(width: 140)
        case .hold(let h):
            Picker("", selection: Binding(get: { h }, set: { action = .hold($0) })) {
                Text("⌥ Option (örnekleme, damga)").tag(HeldKeys.option)
                Text("Boşluk (el aracı)").tag(HeldKeys.space)
                Text("⌃⌥ (fırça boyutu / sertlik sürükle)").tag(HeldKeys.controlOption)
                Text("⌘ Command").tag(HeldKeys.command)
                Text("⇧ Shift").tag(HeldKeys.shift)
                Text("⌘ + Boşluk (yakınlaştır)").tag(HeldKeys.commandSpace)
                if !HeldKeys.presets.contains(h) { Text(h.title).tag(h) }
            }.labelsHidden().frame(width: 250)
        case .valueStep(let v, let d):
            valueKindPicker(v) { action = .valueStep($0, d) }
            Picker("", selection: Binding(get: { d > 0 ? 1 : -1 }, set: { action = .valueStep(v, $0) })) {
                Text("+%5").tag(1); Text("−%5").tag(-1)
            }.labelsHidden().pickerStyle(.segmented).frame(width: 110)
            Button("Sabit değer") { action = .valueSet(v, 50) }.controlSize(.small)
        case .valueSet(let v, let p):
            valueKindPicker(v) { action = .valueSet($0, p) }
            Stepper("%\(p)", value: Binding(get: { p }, set: { action = .valueSet(v, $0) }), in: 1...100, step: 5)
                .frame(width: 90)
            Button("Adım") { action = .valueStep(v, 1) }.controlSize(.small)
        default:
            EmptyView()
        }
    }

    private func valueKindPicker(_ v: BrushValue, set: @escaping (BrushValue) -> Void) -> some View {
        Picker("", selection: Binding(get: { v }, set: set)) {
            ForEach(BrushValue.allCases, id: \.self) { Text(L($0.title)).tag($0) }
        }.labelsHidden().frame(width: 100)
    }
}

/// Makro adımları: sırala, sil, ekle.
struct MacroEditor: View {
    @Binding var steps: [MacroStep]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
                HStack(spacing: 6) {
                    Text("\(i + 1).").foregroundStyle(.secondary).frame(width: 22, alignment: .trailing)
                    stepEditor(i, step)
                    Spacer()
                    Button { if i > 0 { steps.swapAt(i, i - 1) } } label: { Image(systemName: "arrow.up") }.disabled(i == 0)
                    Button { steps.remove(at: i) } label: { Image(systemName: "minus.circle") }
                }.buttonStyle(.borderless)
            }
            HStack {
                Text("Adım ekle:").font(.caption).foregroundStyle(.secondary)
                Button("Kısayol") { steps.append(.shortcut(KeyChord(keyCode: 6, modifiers: 0x10_0000))) }
                Button("Metin") { steps.append(.text("")) }
                Button("Bekle") { steps.append(.delay(0.2)) }
                Button("Komut") { steps.append(.command(.cycleMapArea)) }
                Button("Kestirme") { steps.append(.runShortcut("")) }
            }.controlSize(.small)
        }
    }

    @ViewBuilder
    private func stepEditor(_ i: Int, _ step: MacroStep) -> some View {
        switch step {
        case .shortcut(let c):
            ShortcutRecorder(chord: c) { steps[i] = .shortcut($0) }
        case .text(let t):
            TextField("Yazılacak metin", text: Binding(get: { t }, set: { steps[i] = .text($0) })).textFieldStyle(.roundedBorder).frame(width: 220)
        case .delay(let d):
            Stepper(String(format: "%.2f sn bekle", d), value: Binding(get: { d }, set: { steps[i] = .delay($0) }), in: 0.05...5, step: 0.05)
        case .command(let c):
            Picker("", selection: Binding(get: { c }, set: { steps[i] = .command($0) })) {
                ForEach(CompanionCommand.allCases, id: \.self) { Text(L($0.title)).tag($0) }
            }.labelsHidden().frame(width: 200)
        case .runShortcut(let n):
            TextField("Kestirme adı", text: Binding(get: { n }, set: { steps[i] = .runShortcut($0) })).textFieldStyle(.roundedBorder).frame(width: 200)
        }
    }
}

/// Menü panelindeki küçük canlı görünüm.
struct TabletKeysStatus: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text("Tablet tuşları").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text("Katman \(model.layer)").font(.caption.bold())
            }
            if model.recentKeys.isEmpty {
                Text("Henüz tablet tuşu gelmedi").font(.caption2).foregroundStyle(.secondary)
            }
            ForEach(model.recentKeys.prefix(3)) { k in
                Text("\(k.chord.displayName) → \(k.result)").font(.caption2.monospaced()).lineLimit(1)
            }
        }
    }
}


/// Sistem eyleminin ayrıntısı.
struct SystemActionEditor: View {
    let action: SystemAction
    let set: (SystemAction) -> Void
    @ObservedObject private var motions = MotionRecorder.shared

    var body: some View {
        switch action {
        case .openApp(let b):
            Menu(WacomAppProfiles.info(b).name) {
                ForEach(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }, id: \.processIdentifier) { a in
                    if let id = a.bundleIdentifier { Button(L(a.localizedName ?? id)) { set(.openApp(id)) } }
                }
                Divider()
                Button("Başka uygulama seç…") { if let id = WacomAppProfiles.chooseApp() { set(.openApp(id)) } }
            }.frame(width: 220)
        case .openURL(let u):
            TextField("https://… ya da /dosya/yolu", text: Binding(get: { u }, set: { set(.openURL($0)) }))
                .textFieldStyle(.roundedBorder).frame(width: 240)
        case .media(let m):
            Picker("", selection: Binding(get: { m }, set: { set(.media($0)) })) {
                ForEach(MediaKey.allCases, id: \.self) { Text(L($0.title)).tag($0) }
            }.labelsHidden().frame(width: 200)
        case .mouse(let m):
            Picker("", selection: Binding(get: { m }, set: { set(.mouse($0)) })) {
                ForEach(MouseAction.allCases, id: \.self) { Text(L($0.title)).tag($0) }
            }.labelsHidden().frame(width: 200)
        case .screen(let x):
            Picker("", selection: Binding(get: { x }, set: { set(.screen($0)) })) {
                ForEach(ScreenAction.allCases, id: \.self) { Text(L($0.title)).tag($0) }
            }.labelsHidden().frame(width: 240)
        case .appleScript(let src):
            TextField("AppleScript", text: Binding(get: { src }, set: { set(.appleScript($0)) }), axis: .vertical)
                .textFieldStyle(.roundedBorder).lineLimit(1...4).frame(width: 260)
        case .stickyModifier(let f):
            HStack(spacing: 4) {
                ForEach([(UInt64(0x04_0000), "⌃"), (UInt64(0x08_0000), "⌥"), (UInt64(0x02_0000), "⇧"), (UInt64(0x10_0000), "⌘")], id: \.0) { bit, sym in
                    Toggle(L(sym), isOn: Binding(get: { f & bit != 0 }, set: { on in set(.stickyModifier(on ? f | bit : f & ~bit)) }))
                        .toggleStyle(.button)
                }
                Text("basınca açılır, tekrar basınca kapanır").font(.caption).foregroundStyle(.secondary)
            }
        case .playRecording(let id):
            if motions.recordings.isEmpty {
                Text("Önce Hareket kaydı sayfasından kayıt yapın").font(.caption).foregroundStyle(.orange)
            } else {
                Picker("", selection: Binding(get: { id }, set: { set(.playRecording($0)) })) {
                    ForEach(motions.recordings) { Text(L($0.name)).tag($0.id) }
                }.labelsHidden().frame(width: 200)
            }
        case .togglePenMode:
            Text("Her basışta kalem ↔ fare modu").font(.caption).foregroundStyle(.secondary)
        }
    }
}


/// Sık kullanılan kısayollar (ek görevlerde hızlı seçim).
enum ShortcutPresets {
    static let cmd: UInt64 = 0x10_0000, shift: UInt64 = 0x02_0000, opt: UInt64 = 0x08_0000
    static let common: [(name: String, chord: KeyChord)] = [
        ("Geri al", KeyChord(keyCode: 6, modifiers: cmd)),
        ("Yinele", KeyChord(keyCode: 6, modifiers: cmd | shift)),
        ("Yakınlaştır", KeyChord(keyCode: 24, modifiers: cmd)),
        ("Uzaklaştır", KeyChord(keyCode: 27, modifiers: cmd)),
        ("Ekrana sığdır", KeyChord(keyCode: 29, modifiers: cmd)),
        ("Fırçayı büyüt", KeyChord(keyCode: 30, modifiers: 0)),
        ("Fırçayı küçült", KeyChord(keyCode: 33, modifiers: 0)),
        ("Kaydet", KeyChord(keyCode: 1, modifiers: cmd)),
        ("Kopyala", KeyChord(keyCode: 8, modifiers: cmd)),
        ("Yapıştır", KeyChord(keyCode: 9, modifiers: cmd)),
        ("Seçimi kaldır", KeyChord(keyCode: 2, modifiers: cmd)),
        ("Yeni katman", KeyChord(keyCode: 45, modifiers: cmd | shift | opt)),
    ]
}
