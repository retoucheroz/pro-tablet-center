import CompanionCore
import SwiftUI

// MARK: Menü çubuğu paneli

struct MenuPanel: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Pro Tablet Center").font(.headline)
                Spacer()
                Toggle("", isOn: Binding(get: { model.settings.pipelineEnabled }, set: { model.setPipelineEnabled($0) }))
                    .toggleStyle(.switch).labelsHidden().help("Kalem işleme (⌃⌥⌘K)")
            }
            if !model.stats.tapActive { PermissionRows() }
            Toggle("Yalnız kalem (tablet tuşları kilitli)", isOn: Binding(get: { model.penOnly }, set: { model.setPenOnly($0) }))
                .font(.callout)
            Button { KeyMapPanel.toggle(model: model) } label: { Label("Tuş haritası (⌃⌥⌘H)", systemImage: "keyboard") }
                .buttonStyle(.plain).font(.callout)
            DeviceStatusStrip(showOrientation: false).padding(.horizontal, -14)
            if model.wacomNeedsRestart || model.pressureLostWarning {
                VStack(alignment: .leading, spacing: 4) {
                    Label(model.pressureLostWarning ? "Kalem basıncı gelmiyor" : "Wacom bağlantısı kopmuş olabilir", systemImage: "exclamationmark.octagon.fill")
                        .foregroundStyle(.red).font(.callout)
                    Text(model.pressureLostWarning
                         ? "Uç değdiği halde son vuruşlarda basınç 0 geldi (genelde uykudan sonra olur). Sürücüyü yeniden başlatmak düzeltir."
                         : "Wacom_IOManager sürücüden sonra yeniden başladı (genelde bir izin değişikliğinden sonra olur). Kalem hareket etmiyorsa sürücüyü yeniden başlatın.")
                        .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Button(L(model.restartingDriver ? "Yeniden başlatılıyor…" : "Wacom sürücüsünü yeniden başlat")) { model.restartWacomDriver() }
                        .disabled(model.restartingDriver)
                }
            }
            Divider()
            Text("Kalem alanı").font(.caption).foregroundStyle(.secondary)
            ForEach(model.mapTargets) { t in
                Button { model.map(to: t) } label: {
                    HStack {
                        Image(systemName: model.currentMapID == t.id ? "checkmark.circle.fill" : "circle")
                        Text(L(t.title)); Spacer()
                    }
                }.buttonStyle(.plain)
            }
            HStack(spacing: 6) {
                Button { model.mapActiveWindow() } label: {
                    Label("Aktif pencere", systemImage: model.currentMapID == "window" ? "macwindow.badge.plus" : "macwindow")
                }.help("⌃⌥⌘W · \(model.frontAppName) penceresi")
                Button { model.selectMapRegion() } label: {
                    Label("Bölge seç…", systemImage: model.currentMapID == "region" ? "rectangle.dashed.badge.record" : "rectangle.dashed")
                }.help("⌃⌥⌘B · ekranda sürükleyerek alan seçin")
                Button { model.togglePrecision() } label: {
                    Label("Hassas", systemImage: model.precisionSaved != nil ? "scope" : "plus.magnifyingglass")
                }.help("⌃⌥⌘F · imlecin çevresi tüm tablete eşlenir; tekrar basınca önceki alana döner")
            }.controlSize(.small)
            HStack {
                Toggle("Oranı koru", isOn: Binding(get: { model.settings.area.keepAspect }, set: { model.setKeepAspect($0) }))
                    .toggleStyle(.checkbox).font(.caption)
                    .help("Tablet alanı hedefin en-boy oranına kırpılır; çizimler esnemez")
                Spacer()
                if model.settings.area.originalScreen != nil {
                    Button("Wacom alanına dön") { model.restoreWacomArea() }.controlSize(.small)
                }
            }
            if let t = model.currentTabletMap, let f = model.tabletFull, t != f {
                Text("Tablet alanı: \(Int(Double(t.width * 100) / Double(f.width)))% × \(Int(Double(t.height * 100) / Double(f.height)))% (ortalı)")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Divider()
            HStack {
                Button("Ayarlar…") {
                    openWindow(id: "settings"); NSApp.activate(ignoringOtherApps: true)
                }
                Button("Wacom'u yeniden başlat") { model.restartWacomDriver() }
                    .help("Kalem hareket etmezse: Wacom sürücü servisini yeniden başlatır")
                    .disabled(model.restartingDriver)
                Spacer()
                Button("Çık") { model.saveNow(); NSApp.terminate(nil) }
            }
        }
        .padding(14)
        .frame(width: 300)
    }
}

struct PermissionRows: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            row(ok: model.stats.tapActive, okText: "Kalem hattı etkin",
                badText: model.accessibilityGranted ? "Kalem hattı başlatılamadı" : "Erişilebilirlik izni gerekli") {
                model.requestAccessibility()
            }
            if model.stats.reenableCount > 0 {
                Text("Tap \(model.stats.reenableCount) kez yeniden açıldı").font(.caption2).foregroundStyle(.orange)
            }
        }
    }
    private func row(ok: Bool, okText: String, badText: String, fix: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            Image(systemName: ok ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(ok ? .green : .orange)
            Text(L(ok ? okText : badText)).font(.caption)
            Spacer()
            if !ok { Button("İzin ver", action: fix).controlSize(.small) }
        }
    }
}

struct PressureMeter: View {
    let stats: EventPipeline.Stats
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            bar("Ham", stats.rawPressure, .gray)
            bar("Çıkış", stats.outPressure, .blue)
            bar("Uygulamaya", stats.deliveredPressure, .green)
            Text(String(format: L("Eğim %.2f / %.2f · doğrulanan %d · uyumsuz %d"),
                        stats.tiltX, stats.tiltY, stats.verifiedEvents, stats.mismatchEvents))
                .font(.caption2).foregroundStyle(.secondary)
        }
    }
    private func bar(_ label: String, _ v: Double, _ c: Color) -> some View {
        HStack(spacing: 6) {
            Text(L(label)).font(.caption2).frame(width: 62, alignment: .leading)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule().fill(c).frame(width: max(0, min(1, v)) * g.size.width)
                }
            }.frame(height: 6)
            Text(String(format: "%.2f", v)).font(.caption2.monospacedDigit()).frame(width: 30)
        }
    }
}

// MARK: Ayarlar penceresi

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @State private var selection: String? = PenProfile.defaultID

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section("Profiller") {
                    ForEach(model.settings.profiles) { p in
                        Label(L(p.displayName), systemImage: p.id == PenProfile.defaultID ? "square.grid.2x2" : "app")
                            .tag(Optional(p.id))
                    }
                }
                Section("Radyal menüler") {
                    ForEach(model.settings.radialMenus) { m in
                        Label(L(m.name), systemImage: "circle.grid.cross").tag(Optional("menu:" + m.id.uuidString))
                    }
                }
                Section("Diğer") {
                    Label("MIDI / OSC çıkışı", systemImage: "pianokeys").tag(Optional("output"))
                    Label("Kullanım istatistikleri", systemImage: "chart.bar").tag(Optional("usage"))
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(alignment: .leading, spacing: 6) {
                    Button {
                        if let id = model.addProfileForFrontApp() { selection = id }
                    } label: { Label("“\(model.frontAppName)” için profil ekle", systemImage: "plus") }
                    .disabled(model.frontBundleID == nil)
                    Button {
                        let m = RadialMenu(name: "Yeni menü", items: [RadialItem(label: "Geri al", symbol: "arrow.uturn.backward", action: .shortcut(KeyChord(keyCode: 6, modifiers: 0x10_0000)))])
                        model.updateMenu(m); selection = "menu:" + m.id.uuidString
                    } label: { Label("Yeni radyal menü", systemImage: "plus.circle") }
                    Button { selection = "menu:" + model.addPhotoshopTemplate().uuidString } label: {
                        Label("Photoshop menü şablonu ekle", systemImage: "wand.and.stars")
                    }
                    Button { selection = "menu:" + model.addSmoothingTemplate().uuidString } label: {
                        Label("Sabitleme menü şablonu ekle", systemImage: "scribble.variable")
                    }
                    Button { selection = "menu:" + model.addDodgeBurnTemplate().uuidString } label: {
                        Label("Dodge & Burn menü şablonu ekle", systemImage: "circle.lefthalf.filled")
                    }
                    if let s = selection, s != PenProfile.defaultID, !s.hasPrefix("menu:"), s != "output", s != "usage" {
                        Button(role: .destructive) { model.removeProfile(id: s); selection = PenProfile.defaultID } label: {
                            Label("Profili sil", systemImage: "trash")
                        }
                    }
                }.padding(10).buttonStyle(.borderless)
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 220)
        } detail: {
            if selection == "output" {
                OutputSettingsView(output: model.settings.output)
            } else if selection == "usage" {
                UsageView()
            } else if let sel = selection, sel.hasPrefix("menu:"), let m = model.settings.radialMenus.first(where: { "menu:" + $0.id.uuidString == sel }) {
                RadialMenuEditor(menu: m) { model.removeMenu(m.id); selection = PenProfile.defaultID }.id(m.id)
            } else if let id = selection, let p = model.settings.profiles.first(where: { $0.id == id }) {
                ProfileEditor(profile: p).id(p.id)
            } else {
                Text("Bir profil seçin").foregroundStyle(.secondary)
            }
        }
        .frame(minWidth: 760, minHeight: 560)
    }
}

struct ProfileEditor: View {
    @EnvironmentObject var model: AppModel
    @State var profile: PenProfile

    var body: some View {
        Form {
            Section {
                if profile.id != PenProfile.defaultID {
                    Toggle("Bu profil etkin", isOn: $profile.enabled)
                }
                Text(L(profile.id == PenProfile.defaultID ? "Özel profili olmayan tüm uygulamalarda geçerli." : "Paket kimliği: \(profile.id)"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Basınç eğrisi") {
                HStack(alignment: .top, spacing: 18) {
                    LiveCurveEditor(curve: $profile.pressure, active: model.activeProfile.id == profile.id)
                        .frame(width: 240, height: 240)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Button("Doğrusal") { profile.pressure = .linear }
                            Button("Yumuşak") { profile.pressure = .soft }
                            Button("Sert") { profile.pressure = .firm }
                        }
                        slider("Giriş eşiği", $profile.pressure.inputMin, 0...0.5, "Bu basıncın altı yok sayılır")
                        slider("Tam basınç", $profile.pressure.inputMax, 0.3...1, "Bu basınçta çıkış maksimuma ulaşır")
                        slider("En az çıkış", $profile.pressure.outputMin, 0...0.6, "Hafif dokunuşta bile verilecek basınç")
                        slider("En çok çıkış", $profile.pressure.outputMax, 0.3...1, "Basıncın üst sınırı")
                    }
                }
                Text("Noktaları sürükleyerek eğriyi şekillendirin. Bu profil etkinken kalemle çizdiğinizde canlı nokta görünür.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Çizgi sabitleme") {
                Picker("Yöntem", selection: $profile.smoothing.mode) {
                    ForEach(SmoothingMode.allCases, id: \.self) { Text(L(StabilizationCard.title($0))).tag($0) }
                }
                slider("Güç", $profile.smoothing.strength, 0...1, nil)
                    .disabled(profile.smoothing.mode == .off)
                slider("Basınç yumuşatma", $profile.smoothing.pressure, 0...1, nil)
                Text("Ayrıntılı ayarlar: Ayarlar penceresi › Kalem › Çizgi sabitleme. Kısayol: ⌃⌥⌘L.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ProfileMenuPicker(appID: profile.id)
            TabletRulesSection(appID: profile.id)
            Section("Kısayollar") {
                ForEach(model.hotkeys.bindings, id: \.id) { b in Text(L(b.label)).font(.callout.monospaced()) }
                ForEach(model.hotKeyFailures, id: \.self) { f in
                    Text("Kaydedilemedi (başka uygulama kullanıyor): \(f)").font(.caption).foregroundStyle(.orange)
                }
            }
        }
        .formStyle(.grouped)
        .onChange(of: profile) { _, new in model.update(new) }
    }

    private func slider(_ title: String, _ v: Binding<Double>, _ r: ClosedRange<Double>, _ help: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack { Text(L(title)); Spacer(); Text(String(format: "%.2f", v.wrappedValue)).monospacedDigit().foregroundStyle(.secondary) }
            Slider(value: v, in: r)
            if let help { Text(L(help)).font(.caption2).foregroundStyle(.secondary) }
        }.frame(width: 300)
    }
}

/// Sürüklenebilir iki kontrol noktalı Bezier eğri düzenleyici.
struct CurveEditor: View {
    @Binding var curve: PressureCurve
    let live: (Double, Double)?

    var body: some View {
        GeometryReader { g in
            let s = g.size
            let pt = { (x: Double, y: Double) in CGPoint(x: x * s.width, y: (1 - y) * s.height) }
            ZStack {
                RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor))
                Path { p in
                    for i in 1..<4 {
                        let f = Double(i) / 4
                        p.move(to: pt(f, 0)); p.addLine(to: pt(f, 1))
                        p.move(to: pt(0, f)); p.addLine(to: pt(1, f))
                    }
                }.stroke(.quaternary, lineWidth: 1)
                Path { p in p.move(to: pt(0, 0)); p.addLine(to: pt(1, 1)) }
                    .stroke(.tertiary, style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                Path { p in
                    p.move(to: pt(0, 0))
                    for i in 1...120 { let x = Double(i) / 120; p.addLine(to: pt(x, curve.apply(x))) }
                }.stroke(Color.accentColor, lineWidth: 2.5)
                Path { p in
                    p.move(to: pt(0, 0)); p.addLine(to: pt(curve.c1.x, curve.c1.y))
                    p.move(to: pt(1, 1)); p.addLine(to: pt(curve.c2.x, curve.c2.y))
                }.stroke(.secondary, lineWidth: 1)
                handle($curve.c1, size: s)
                handle($curve.c2, size: s)
                if let (raw, out) = live, raw > 0 {
                    Circle().fill(.green).frame(width: 9, height: 9).position(pt(raw, out))
                }
            }
        }
    }

    private func handle(_ c: Binding<CGPointCodable>, size s: CGSize) -> some View {
        Circle().fill(Color.accentColor).overlay(Circle().stroke(.white, lineWidth: 2))
            .frame(width: 14, height: 14)
            .position(x: c.wrappedValue.x * Double(s.width), y: (1 - c.wrappedValue.y) * Double(s.height))
            .gesture(DragGesture().onChanged { v in
                let nx = Double(v.location.x / s.width), ny = 1.0 - Double(v.location.y / s.height)
                c.wrappedValue = CGPointCodable(x: min(max(nx, 0), 1), y: min(max(ny, 0), 1))
            })
    }
}
