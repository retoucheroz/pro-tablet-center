import CompanionCore
import SwiftUI

/// Kalem, ExpressKey'ler ve kadranlar tek sayfada: solda tablet ve kalem aynı 3D sahnede,
/// sağda sabit genişlikte ayar paneli. Bir parçaya tıklayınca kamera ona yakınlaşır ve panel
/// o parçanın ayarına geçer; boş yere tıklayınca genel görünüme döner. Sayfa hiç değişmez.
struct DeskPage: View {
    @EnvironmentObject var model: AppModel
    let profileID: String
    @Binding var prefs: WacomPrefs?
    /// Ana ekran (`.home`) ile Kalem ve tuşlar aynı sahnedir: 3D hiç yeniden kurulmaz, yalnız paneller kayar ve kamera akar.
    @Binding var page: DevicePage
    @Binding var selection: String?
    @Binding var profileSelection: String
    /// Eşleme / Ekran değiştir sahne içinde (panelde) açıldı: 3D sahne kalmalı. Sayfa değişmeden önce yazılır.
    @Binding var keepScene: Bool
    @State private var slots: [PenSlot] = []
    @AppStorage(AdvancedToggle.key) private var showAdvanced = false
    @AppStorage("penPanelTab") private var penTab: PenTab = .basics
    @State private var featuresHeight: CGFloat = 230

    /// Sağ panel pencerenin yarısı kadar (520…820); 3D alanı pencereyle birlikte büyüyüp küçülür.
    static func panelWidth(_ total: CGFloat) -> CGFloat { min(max(total * 0.52, 520), 820) }
    /// Panel kayması ve kamera hareketi aynı eğri ve süreyle: birlikte akar
    static let ease = Animation.timingCurve(0.3, 0, 0.2, 1, duration: 0.5)
    static let headerHeight: CGFloat = 150

    private var home: Bool { page == .home }
    /// Gösterilen model (bağlı tablet ya da --force-model)
    private var tablet: TabletSpec { Models3D.current.tablet }
    private var pen: PenSpec { Models3D.current.pen }
    private func isDial(_ id: String) -> Bool {
        tablet.control(button: id).map { $0.kind == .dial || $0.kind == .touchRing } ?? id.hasSuffix("dial")
    }
    private func dialTitle(_ id: String) -> String { tablet.control(button: id)?.title ?? (id == "leftdial" ? "Sol kadran" : "Sağ kadran") }
    /// Touch Ring'in Wacom'daki anahtarı bilinmiyorsa tek kayıtlı halka
    private func dialModes(_ id: String) -> [WacomPrefs.DialMode] {
        container?.dials[id] ?? (container?.dials.count == 1 ? container?.dials.values.first ?? [] : [])
    }
    private var container: WacomPrefs.Container? { prefs?.container(for: profileID) }
    private var wacomBundle: String? { WacomAppProfiles.target(profileID, prefs: prefs) }

    private var items: [Tablet3DItem] {
        var out = KeysPage.items3D
        for d in tablet.dials { out.append(Tablet3DItem(id: d.button, node: d.node, side: d.side)) }
        for s in slots {
            if let n = Models3D.node(forButton: s.position.prefsName) { out.append(Tablet3DItem(id: s.position.prefsName, node: n, side: 1)) }
        }
        out.append(Tablet3DItem(id: "pen", node: "PenOnDesk", side: 0))   // kalemin gövdesi (etiketsiz)
        return out
    }

    /// Ana ekrandan bir parçaya geçiş: panel sağdan gelir, kamera parçaya akar
    private func pick(_ id: String?, page p: DevicePage = .pen) {
        keepScene = p == .area || p == .displayToggle
        withAnimation(Self.ease) { selection = id; page = p }
    }

    var body: some View {
        HStack(spacing: 0) {
            desk
            // Gelişmiş: sağda ayrı panel (seçili parçaya göre)
            if showAdvanced {
                AdvancedInspector {
                    if page == .area { AreaAdvancedSections(prefs: $prefs) } else { advancedBlock }
                }
                .transition(.move(edge: .trailing))
            }
        }
        .animation(.easeOut(duration: 0.2), value: showAdvanced)
        .onAppear { loadSlots(); WacomSettingsModel.shared.load(model.bridge) }
    }

    private var desk: some View {
        VStack(spacing: 0) {
            GeometryReader { g in
                let pw = Self.panelWidth(g.size.width)
                ZStack(alignment: .topLeading) {
                    Tablet3DCallouts(items: items, focus: home ? nil : selection, labelWidth: 190, onPick: { pick($0) },
                                     onBackground: { withAnimation(Self.ease) { selection = nil } }, onOther: { node in
                                         // Kalem ucu gibi listede olmayan parçalar
                                         if let b = Models3D.button(forNode: node), slots.contains(where: { $0.position.prefsName == b }) { pick(b) }
                                     }, kind: .desk, labelsOnFocus: true,
                                     insets: EdgeInsets(top: home ? Self.headerHeight : 0, leading: 0,
                                                        bottom: home ? featuresHeight : 0, trailing: home ? 0 : pw),
                                     motionDuration: 0.5) { it in
                        label(it.id)
                    }
                    .frame(width: g.size.width, height: g.size.height)

                    // Ana ekran: başlık ve kısayol etiketleri üstte
                    homeHeader
                        .opacity(home ? 1 : 0).offset(y: home ? 0 : -24)
                        .allowsHitTesting(home)

                    if !home {
                        Button { withAnimation(Self.ease) { if selection == nil { page = .home } else { selection = nil } } } label: {
                            Label(L(selection == nil ? "Genel bakış" : "Tüm cihaz"), systemImage: "chevron.backward")
                        }
                        .padding(12)
                        .transition(.opacity)
                    }

                    // Ana ekran: özellikler en altta (3D'nin üstüne biner; kamera açık alana ortalar)
                    VStack { Spacer(minLength: 0); features }
                        .frame(width: g.size.width, height: g.size.height)
                        .offset(y: home ? 0 : featuresHeight + 40)
                        .opacity(home ? 1 : 0)
                        .allowsHitTesting(home)

                    // Ayar paneli sağdan kayar
                    HStack(spacing: 0) {
                        Divider()
                        VStack(spacing: 0) {
                            HStack { Spacer(); AdvancedToggle() }
                                .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 2)
                            panel
                            Divider()
                            ProfileBar(selection: $profileSelection)
                        }
                    }
                    .frame(width: pw, height: g.size.height)
                    .background(Color(white: 0.13))
                    .offset(x: g.size.width - (home ? 0 : pw))
                    .allowsHitTesting(!home)
                }
                .animation(Self.ease, value: home)
                .clipped()
            }
            WacomProfileBanner(profileID: profileID, prefs: prefs)
            WacomPendingBar(prefs: $prefs)
            WacomKeysNotice(prefs: $prefs)
        }
        // Seçim kuyruğa girince ve “Wacom'a uygula” bitince etiketler yenilensin (eskiden açılıştaki değer kalıyordu)
        .onReceive(WacomEditQueue.shared.$pending) { _ in DispatchQueue.main.async { loadSlots() } }
        .onReceive(WacomEditQueue.shared.$busy) { b in if !b { DispatchQueue.main.async { loadSlots() } } }
    }

    // MARK: Ana ekran katmanları

    private var homeHeader: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L(DeviceIdentity.shared.forcedTablet ? tablet.name : prefs?.tabletName ?? tablet.name)).font(.system(size: 28, weight: .semibold))
                Text(L(model.driverStatus.contains("bağlı değil") ? "\(tablet.sku) · bağlı değil" : model.driverStatus.contains("bağlı") ? "\(tablet.sku) · bağlı" : "\(tablet.sku) · \(model.driverStatus)"))
                    .font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            HStack(spacing: 8) {
                if !tablet.keys.isEmpty { chip("ExpressKey'ler", "circle.grid.cross") { pick(KeysPage.items3D.first?.id) } }
                if let d = tablet.dials.first { chip(d.kind == .touchRing ? "Touch Ring" : "Kadranlar", "dial.medium") { pick(d.button) } }
                chip(pen.name, "applepencil") { pick("pen") }
                chip("Eşleme", "rectangle.dashed") { pick(nil, page: .area) }
                chip("Ekran değiştir", "display.2") { pick(nil, page: .displayToggle) }
            }
        }
        .padding(.horizontal, 28).padding(.top, 24)
    }

    private func chip(_ t: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(L(t), systemImage: icon).font(.callout)
                .padding(.horizontal, 14).padding(.vertical, 6)
                .background(Capsule().fill(Color.white.opacity(0.12)))
                .contentShape(Capsule())
        }.buttonStyle(.plain)
    }

    private var features: some View {
        HomeFeatures(go: { p, focus in
            if DevicePage.deviceTabs.contains(p) || p == .area || p == .displayToggle { pick(focus, page: p == .area || p == .displayToggle ? p : .pen) }
            else { withAnimation(.easeOut(duration: 0.16)) { page = p } }
        })
        .background(GeometryReader { fg in
            Color.clear
                .onAppear { featuresHeight = fg.size.height }
                .onChange(of: fg.size.height) { _, h in featuresHeight = h }
        })
        .background(LinearGradient(colors: [Color(white: 0.13).opacity(0), Color(white: 0.13)], startPoint: .top, endPoint: .init(x: 0.5, y: 0.18)))
    }

    // MARK: Sağ panel

    @ViewBuilder private var panel: some View {
        GeometryReader { pg in
        ArrowScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if page == .area {
                    AreaPage(prefs: $prefs, embedded: true)
                } else if page == .displayToggle {
                    DisplayTogglePage(go: { p in withAnimation(Self.ease) { page = p } })
                } else if selection == nil || selection == "pen" {
                    // Genel bakış ve kalem aynı dal: kaleme geçerken panel yeniden kurulmaz (geçiş takılmaz)
                    if selection == "pen" { penHeader }
                    overview
                } else if let sel = selection {
                    if let s = slots.first(where: { $0.position.prefsName == sel }) {
                        KeyEditor(button: s.button, title: s.title, profileID: profileID, penDriverIndex: s.driverIndex, penSlot: s.position.prefsName) { selection = nil }
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    } else if isDial(sel) {
                        dialPanel(sel)
                    } else if let b = container?.buttons[sel] {
                        KeyEditor(button: b, title: KeysPage.title(sel), profileID: profileID, wacomBundleID: .some(wacomBundle)) { selection = nil }
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    } else {
                        Text(prefs == nil ? "Wacom atamaları okunmadı." : "Bu parçanın ayarı yok.").foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: max(pg.size.width - 32, 300), alignment: .leading)
            .padding(16)
            .id((selection == nil || selection == "pen" ? "overview" : selection!) + profileID + (page == .area || page == .displayToggle ? page.rawValue : "desk"))
            // İçerik anında değişir; ama kaydırma alanının kendisi panelle birlikte kayar
            // (animasyonu tüm panelde kapatmak AppKit kaydırma alanını son yerine atlatıyordu: içerik 3D'nin üstünde saydam görünüyordu)
            .transaction { $0.animation = nil }
        }
        }
    }

    /// Seçili parçaya göre gelişmiş Wacom ayarları
    @ViewBuilder private var advancedBlock: some View {
        VStack(alignment: .leading, spacing: 14) {
            if page == .displayToggle {
                WacomSections(prefs: $prefs, sections: [.mouse, .precision])
            } else if let sel = selection, sel != "pen", isDial(sel) {
                KeyGuardControls().padding(14).background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.05)))
                WacomSections(prefs: $prefs, sections: [.dials])
            } else if let sel = selection, sel != "pen", !slots.contains(where: { $0.position.prefsName == sel }) {
                // ExpressKey: koruma + tablet geneli (tuş göstergesi, yön, kablosuz…)
                KeyGuardControls().padding(14).background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.05)))
                WacomSections(prefs: $prefs, sections: [.tablet])
            } else {
                PenDoubleClickCard()
                WacomSections(prefs: $prefs, sections: [.penAdvanced])
            }
        }
    }

    @ViewBuilder private var overview: some View {
        if let p = model.settings.profiles.first(where: { $0.id == profileID }) {
            Text("Bir tuşa, kadrana ya da kalem düğmesine tıklayın; ayarı burada açılır.")
                .font(.callout).foregroundStyle(.secondary)
            PenTestArea()
            // Eğim ve canlı 3D kalem: sık kullanılan, görünür yerde
            Button { model.showPenViewer() } label: {
                HStack(spacing: 12) {
                    WacomActionIcon(symbol: "cube.transparent", on: true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Canlı kalem ve eğim (3D)").font(.headline)
                        Text("Kalemin eğimini 3D'de canlı görün; eğerek komut verme ve eğimle gölgeleme buradan ayarlanır.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Text("Aç").font(.callout).foregroundStyle(Color.accentColor)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.06)))
                .contentShape(Rectangle())
            }.buttonStyle(.plain)
            // Kartlar alt alta uzun bir sütun oluşturuyordu; sekmeyle tek tek gösterilir (kaydırma gerekmez)
            Picker("", selection: $penTab) {
                ForEach(PenTab.allCases) { t in Text(L(t.title)).tag(t) }
            }
            .pickerStyle(.segmented).labelsHidden()
            switch penTab {
            case .basics: PenBasicSettings(profile: model.profileBinding(p.id))
            case .pressure: PenPressureCard(profile: model.profileBinding(p.id))
            case .stabilization: StabilizationCard(profile: model.profileBinding(p.id))
            }
        }
    }

    enum PenTab: String, CaseIterable, Identifiable {
        case basics, pressure, stabilization
        var id: String { rawValue }
        var title: String {
            switch self {
            case .basics: return "Temel"
            case .pressure: return "Basınç"
            case .stabilization: return "Sabitleme"
            }
        }
    }

    /// Tüm kalem seçiliyken genel bakışın üstüne eklenen başlık ve düğme listesi
    @ViewBuilder private var penHeader: some View {
        HStack {
            Text(pen.name).font(.title3.weight(.semibold))
            Spacer()
            Button { selection = nil } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(.secondary)
        }
        VStack(spacing: 6) {
            ForEach(slots) { s in
                Button { selection = s.position.prefsName } label: {
                    HStack(spacing: 10) {
                        WacomActionIcon(symbol: s.position == .tip ? "pencil.tip" : "capsule.portrait")
                        VStack(alignment: .leading, spacing: 1) {
                            Text(L(s.position.title)).font(.caption).foregroundStyle(.secondary)
                            Text(L(s.button.title)).font(.callout.weight(.medium))
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(.secondary)
                    }
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.05)))
                    .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }

    private func dialPanel(_ id: String) -> some View {
        let modes = dialModes(id)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L(dialTitle(id))).font(.title3.weight(.semibold))
                Spacer()
                Button { selection = nil } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(.secondary)
            }
            Text("Her kadranın 3 modu var (Wacom'da orta tuşla değişir). Bir modda “hızlanma”yı açınca kadranı hızlı çevirdiğinizde değer büyük adımlarla değişir.")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(Array(modes.enumerated()), id: \.offset) { i, m in
                DialModeRow(index: i + 1, mode: m, profileID: profileID, alignTrailing: false, dial: id, wacomBundle: wacomBundle)
            }
            if modes.isEmpty { Text("Atama okunamadı").foregroundStyle(.secondary) }
        }
    }

    // MARK: 3D etiketleri

    @ViewBuilder private func label(_ id: String) -> some View {
        if let s = slots.first(where: { $0.position.prefsName == id }) {
            labelBox(id, title: s.position.title, value: s.button.title, trailing: false, lit: false)
        } else if isDial(id) {
            let modes = dialModes(id)
            labelBox(id, title: dialTitle(id),
                     value: modes.isEmpty ? (prefs == nil ? "Atama okunmadı" : "—") : modes.map(\.title).joined(separator: " · "),
                     trailing: (tablet.control(button: id)?.side ?? (id == "leftdial" ? -1 : 1)) < 0, lit: false)
        } else {
            let b = container?.buttons[id]
            let chord = b?.chord
            let rule = chord.flatMap { c in model.settings.tabletRules.first { $0.appID == profileID && $0.trigger == c && $0.layer == nil } }
            let lit = chord != nil && model.recentKeys.first.map { $0.chord == chord && Date().timeIntervalSince($0.time) < 1.5 } == true
            labelBox(id, title: b?.title ?? (prefs == nil ? "Atama okunmadı" : "—"),
                     value: rule.flatMap(ruleSummary), trailing: id.hasPrefix("Left"), lit: lit, primaryFirst: true)
        }
    }

    /// `primaryFirst`: ExpressKey'de önce görev adı, altta ek görev özeti.
    private func labelBox(_ id: String, title: String, value: String?, trailing: Bool, lit: Bool, primaryFirst: Bool = false) -> some View {
        Button { selection = id } label: {
            VStack(alignment: trailing ? .trailing : .leading, spacing: 1) {
                if primaryFirst {
                    Text(L(title)).font(.callout.weight(.medium)).lineLimit(1)
                    if let v = value { Text(L(v)).font(.caption).foregroundStyle(Color.accentColor).lineLimit(1) }
                } else {
                    Text(L(title)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    if let v = value { Text(L(v)).font(.callout.weight(.medium)).lineLimit(1) }
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 6).fill(lit ? Color.accentColor.opacity(0.45) : selection == id ? Color.accentColor.opacity(0.25) : Color.black.opacity(0.45)))
        }.buttonStyle(.plain)
    }

    /// Önce saklanan Wacom atamaları (dört yuva da var); yoksa sürücü.
    private func loadSlots() {
        if PenSlot.load(profileID: profileID, done: { slots = $0 }) { return }
        let br = model.bridge
        br.async({ try br.penButtons() }) { r in
            guard case .success(let list) = r else { return }
            slots = list.compactMap { PenSlot(driver: $0) }
        }
    }
}
