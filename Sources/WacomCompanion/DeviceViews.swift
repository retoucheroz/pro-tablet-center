import AppKit
import CompanionCore
import SwiftUI

// MARK: Wacom görselleri (kurulu Wacom Center'dan okunur; pakete gömülmez)

@MainActor
final class WacomImages: ObservableObject {
    static let shared = WacomImages()
    @Published private(set) var tablet: NSImage?
    @Published private(set) var pen: NSImage?
    /// "Wacom Center", "kopya" (Companion'ın klasöründe) ya da "çizim"
    @Published private(set) var source = "-"
    private var loaded = false

    func load() {
        guard !loaded else { return }
        loaded = true
        // `--artwork-fallback`: Wacom Center yokmuş gibi Companion'ın çizimini kullan (doğrulama için)
        let drawn = CommandLine.arguments.contains("--artwork-fallback")
        Task.detached(priority: .userInitiated) {
            let t = drawn ? (ArtworkSource.drawTablet(), "çizim") : ArtworkSource.load(WacomArtwork.tablet)
            let p = drawn ? (ArtworkSource.drawPen(), "çizim") : ArtworkSource.load(WacomArtwork.pen)
            await MainActor.run {
                self.tablet = t?.0
                self.pen = p?.0
                self.source = t?.1 ?? "-"
            }
        }
    }
}

// MARK: Pencere

enum DevicePage: String, CaseIterable, Identifiable {
    case home, pen, keys, dials, area, displayToggle, radial, motion, settings, driver, output, usage
    var id: String { rawValue }
    var title: String {
        switch self {
        case .home: return "Genel bakış"
        case .pen: return "Kalem"
        case .keys: return "ExpressKey'ler"
        case .dials: return "Kadranlar"
        case .area: return "Eşleme"
        case .displayToggle: return "Ekran değiştir"
        case .motion: return "Hareket kaydı"
        case .driver: return "Sürücü"
        case .settings: return "Ayarlar"
        case .radial: return "Radyal menü"
        case .output: return "MIDI / OSC"
        case .usage: return "İstatistik"
        }
    }
    var icon: String {
        switch self {
        case .home: return "rectangle.on.rectangle"
        case .pen: return "applepencil"
        case .keys: return "circle.grid.cross"
        case .dials: return "dial.medium"
        case .area: return "rectangle.dashed"
        case .displayToggle: return "display.2"
        case .motion: return "record.circle"
        case .driver: return "arrow.down.circle"
        case .settings: return "gearshape"
        case .radial: return "circle.circle"
        case .output: return "pianokeys"
        case .usage: return "chart.bar"
        }
    }
    /// Tek sayfada sekme olarak gösterilenler.
    static let deviceTabs: [DevicePage] = [.pen, .keys, .dials]
    /// Profil (uygulama) seçimine bağlı sayfalar.
    var perApp: Bool { [.pen, .keys, .dials, .radial].contains(self) }
}

struct DeviceSettingsView: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var images = WacomImages.shared
    /// Bağlı tablet/kalem: değişince 3D sahne o modelle yeniden kurulur
    @ObservedObject private var device = DeviceIdentity.shared
    @State private var page: DevicePage = {
        let a = CommandLine.arguments
        if let i = a.firstIndex(of: "--open-settings"), a.count > i + 1, let p = DevicePage(rawValue: a[i + 1]) { return p }
        return InstalledDriver.version == nil ? .driver : .home   // sürücü yoksa önce kurulum
    }()
    @State private var profileID = CommandLine.arguments.firstIndex(of: "--profile").flatMap {
        $0 + 1 < CommandLine.arguments.count ? CommandLine.arguments[$0 + 1] : nil
    } ?? PenProfile.defaultID
    /// Yalnız Companion'ın kendi kopyası; Wacom dosyası düğmeyle okunur (bkz. WacomKeysNotice).
    @State private var prefs = WacomPrefs.loadCache()
    /// Ana ekrandaki etiketten gelinince: Kalem ve tuşlar hangi parçayla açılsın
    /// Ana ekran ve Kalem ve tuşlar aynı 3D sahnede: seçili parça
    @State private var deskSelection: String? = CommandLine.arguments.firstIndex(of: "--select").flatMap {
        $0 + 1 < CommandLine.arguments.count ? CommandLine.arguments[$0 + 1] : nil
    }
    /// Eşleme / Ekran değiştir ana ekrandan açıldıysa solda 3D tablet kalır, sayfa sağdan gelir
    @State private var fromHome = CommandLine.arguments.contains("--from-home")
    @AppStorage(AdvancedToggle.key) private var showAdvanced = false
    /// Sol menü daraltılabilir (yalnız simgeler); Gelişmiş açıkken tamamen gizlenir, yer sağ panele kalır.
    @AppStorage("sidebarCollapsed") private var collapsed = false

    var body: some View {
        HStack(spacing: 0) {
            if !showAdvanced {
                Group { if collapsed { rail } else { sidebar } }
                    .transition(.move(edge: .leading).combined(with: .opacity))
                Divider()
            }
            VStack(spacing: 0) {
                // Kalem / ExpressKey / Kadran tek sayfada: üçü de açık kalır, geçişte yeniden kurulmaz (3D sahne dahil)
                ZStack {
                    if showsDesk {
                        DeskPage(profileID: profileID, prefs: $prefs, page: $page, selection: $deskSelection, profileSelection: $profileID, keepScene: $fromHome)
                            .id("desk" + profileID + device.key)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .transition(.opacity)
                    } else {
                        content
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .id(page.rawValue + device.key)
                            .transition(.opacity)
                    }
                }
                if page.perApp, !showsDesk {
                    Divider()
                    ProfileBar(selection: $profileID)
                }
            }
        }
        .animation(.easeOut(duration: 0.2), value: showAdvanced)
        .animation(.easeOut(duration: 0.2), value: collapsed)
        .frame(minWidth: 900, minHeight: 640)
        .background(Color(white: 0.13))
        .preferredColorScheme(.dark)
        // Ayarlar penceresi açıkken uygulama Dock'ta ve ⌘⇥'de görünür; kapanınca yalnız menü çubuğunda kalır
        .onChange(of: page) { o, n in if CommandLine.arguments.contains("--trace-nav") { FileHandle.standardError.write("NAV \(o) -> \(n)\n\(Thread.callStackSymbols.prefix(14).joined(separator: "\n"))\n".data(using: .utf8)!) } }
        .onReceive(WacomEditQueue.shared.$lastApplied) { p in if let p { prefs = p } }
        .onAppear { DockPresence.show() }
        .onDisappear { DockPresence.hideIfNoWindows() }
        .onAppear {
            images.load()
            if let f = model.frontBundleID, model.settings.profiles.contains(where: { $0.id == f }) { profileID = f }
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 10) {
                Group {
                    if let t = images.tablet { Image(nsImage: t).resizable().scaledToFit() }
                    else { Image(systemName: "rectangle.fill").resizable().scaledToFit().foregroundStyle(.secondary) }
                }.frame(width: 44, height: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(L(device.forcedTablet ? device.tablet.name : prefs?.tabletName ?? device.tablet.name)).font(.headline)
                    Text(device.tablet.sku).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button { collapsed = true } label: { Image(systemName: "sidebar.left") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help(L("Menüyü daralt"))
            }
            .padding(.horizontal, 12).padding(.vertical, 14)
            ForEach([DevicePage.home, .pen, .area, .displayToggle, .radial, .motion]) { sideRow($0) }
            Text("Gelişmiş").font(.caption).foregroundStyle(.secondary).padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 2)
            ForEach([DevicePage.settings, .driver, .output, .usage]) { sideRow($0) }
            Spacer()
            DeviceStatusStrip()
            HStack(spacing: 6) {
                Circle().fill(model.stats.tapActive ? Color.green : Color.orange).frame(width: 7, height: 7)
                Text(L(model.stats.tapActive ? "Pro Center çalışıyor" : "İzin bekleniyor")).font(.caption).foregroundStyle(.secondary)
            }.padding(14)
        }
        .frame(width: 230)
        .background(Color(white: 0.17))
    }

    /// Daraltılmış menü: yalnız simgeler
    private var rail: some View {
        VStack(spacing: 4) {
            Button { collapsed = false } label: { Image(systemName: "sidebar.left").frame(width: 36, height: 30) }
                .buttonStyle(.plain).foregroundStyle(.secondary).help(L("Menüyü aç")).padding(.vertical, 12)
            ForEach([DevicePage.home, .pen, .area, .displayToggle, .radial, .motion]) { railRow($0) }
            Divider().frame(width: 30).padding(.vertical, 6)
            ForEach([DevicePage.settings, .driver, .output, .usage]) { railRow($0) }
            Spacer()
            Circle().fill(model.stats.tapActive ? Color.green : Color.orange).frame(width: 7, height: 7).padding(14)
        }
        .frame(width: 56)
        .background(Color(white: 0.17))
    }

    private func railRow(_ p: DevicePage) -> some View {
        let grouped = p == .pen
        let on = grouped ? DevicePage.deviceTabs.contains(page) : page == p
        return Button { if !(grouped && on) { navigate(p) } } label: {
            Image(systemName: p.icon).frame(width: 40, height: 32)
                .background(RoundedRectangle(cornerRadius: 7).fill(on ? Color.white.opacity(0.12) : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(on ? Color.primary : Color.secondary)
        .help(L(grouped ? "Kalem ve tuşlar" : p.title))
    }

    private func sideRow(_ p: DevicePage) -> some View {
        let grouped = p == .pen
        let on = grouped ? DevicePage.deviceTabs.contains(page) : page == p
        return Button { if !(grouped && on) { navigate(p) } } label: {
            Label(L(grouped ? "Kalem ve tuşlar" : p.title), systemImage: p.icon)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 7).fill(on ? Color.white.opacity(0.12) : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(on ? Color.primary : Color.secondary)
        .padding(.horizontal, 8)
    }

    /// Ana ekran, Kalem ve tuşlar ve (ana ekrandan açılınca) Eşleme / Ekran değiştir tek, kalıcı 3D sahnede
    private var showsDesk: Bool {
        page == .home || DevicePage.deviceTabs.contains(page) || (fromHome && (page == .area || page == .displayToggle))
    }

    /// Kenar çubuğundan geçiş. Sahne içindeki geçişler (ana ekran ↔ kalem ve tuşlar) kaydırmayla, diğerleri kısa çapraz geçişle.
    private func navigate(_ p: DevicePage) {
        let inDesk = showsDesk && (p == .home || DevicePage.deviceTabs.contains(p))
        fromHome = false
        if inDesk {
            withAnimation(DeskPage.ease) { deskSelection = nil; page = p }
        } else {
            withAnimation(.easeOut(duration: 0.16)) { page = p }
        }
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .home: EmptyView()   // bkz. `body`: DeskPage
        case .pen, .keys, .dials: EmptyView()   // bkz. `body`: tek, kalıcı sayfa
        case .area: AreaPage(prefs: $prefs)
        case .radial: RadialPage(profileID: profileID)
        case .driver: DriverPage()
        case .displayToggle: DisplayTogglePage(go: { navigate($0) })
        case .motion: MotionPage()
        case .settings: WacomSettingsPage(prefs: $prefs, go: { navigate($0) })
        case .output: OutputSettingsView(output: model.settings.output)
        case .usage: UsageView()
        }
    }
}

// MARK: Profil çubuğu (Wacom'daki uygulama seçici gibi)

struct ProfileBar: View {
    @EnvironmentObject var model: AppModel
    @Binding var selection: String
    @State private var confirmRemove: String?

    var body: some View {
        HStack(spacing: 8) {
            Text("Ayarların geçerli olduğu uygulama:").font(.callout).foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(model.settings.profiles) { p in chip(p) }
                    // Wacom'da kendi profili olan ama Pro Center'da listelenmeyen uygulamalar: o uygulamada "Tüm uygulamalar"
                    // ayarları geçmez, bu yüzden görünür olmalı. Tıklayınca listeye alınır ve seçilir.
                    ForEach(wacomOnly) { a in
                        Button { add(a.bundleID, WacomAppProfiles.info(a.bundleID).name) } label: {
                            HStack(spacing: 6) {
                                AppIcon(bundleID: a.bundleID).frame(width: 18, height: 18)
                                Text(L(WacomAppProfiles.info(a.bundleID).name)).lineLimit(1)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Capsule().strokeBorder(Color.white.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .help(L("Wacom'da bu uygulamanın kendi profili var; burada “Tüm uygulamalar” ayarları geçerli olmaz. Düzenlemek için tıklayın."))
                    }
                    addMenu
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(Color(white: 0.16))
        .alert("“\(model.settings.profiles.first { $0.id == confirmRemove }?.displayName ?? "")” profili silinsin mi?",
               isPresented: Binding(get: { confirmRemove != nil }, set: { if !$0 { confirmRemove = nil } })) {
            Button("Sil", role: .destructive) { if let id = confirmRemove { remove(id) }; confirmRemove = nil }
            Button("Vazgeç", role: .cancel) { confirmRemove = nil }
        } message: { Text("Bu uygulamaya özel Pro Center ayarları ve Wacom'daki uygulama profili kaldırılır; uygulama “Tüm uygulamalar” ayarlarını kullanır.") }
    }

    private var wacomOnly: [WacomPrefs.App] {
        let have = Set(model.settings.profiles.map(\.id))
        return (WacomPrefs.loadCache()?.apps ?? []).filter { !have.contains($0.bundleID) && WacomEditQueue.shared.pendingApp($0.bundleID) == nil }
    }

    private func chip(_ p: PenProfile) -> some View {
        let on = selection == p.id
        return HStack(spacing: 6) {
            Button { selection = p.id } label: {
                HStack(spacing: 6) {
                    AppIcon(bundleID: p.id).frame(width: 18, height: 18)
                    Text(L(p.displayName)).lineLimit(1)
                }
            }.buttonStyle(.plain)
            if p.id != PenProfile.defaultID {
                Button { confirmRemove = p.id } label: { Image(systemName: "xmark").font(.caption2.weight(.bold)) }
                    .buttonStyle(.plain).foregroundStyle(on ? .white.opacity(0.85) : .secondary).help("Profili kaldır")
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Capsule().fill(on ? Color.accentColor : Color.white.opacity(0.08)))
        .contextMenu {
            if p.id != PenProfile.defaultID { Button("Profili kaldır…", role: .destructive) { confirmRemove = p.id } }
        }
    }

    /// Uygulama ekleme: öndeki / çalışan uygulamalar, Wacom'da profili olanlar ya da Uygulamalar klasöründen seçim.
    private var addMenu: some View {
        Menu {
            let have = Set(model.settings.profiles.map(\.id))
            if let f = model.frontBundleID, !have.contains(f) {
                Button("Öndeki uygulama: \(model.frontAppName)") { add(f, model.frontAppName) }
                Divider()
            }
            let running = NSWorkspace.shared.runningApplications
                .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil && $0.bundleIdentifier != Bundle.main.bundleIdentifier && !have.contains($0.bundleIdentifier!) }
                .sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
            if !running.isEmpty {
                Section("Açık uygulamalar") {
                    ForEach(running, id: \.processIdentifier) { a in
                        Button(L(a.localizedName ?? a.bundleIdentifier!)) { add(a.bundleIdentifier!, a.localizedName ?? a.bundleIdentifier!) }
                    }
                }
            }
            Divider()
            Button("Uygulama seç…") {
                if let id = WacomAppProfiles.chooseApp() { add(id, WacomAppProfiles.info(id).name) }
            }
        } label: {
            Label("Uygulama ekle", systemImage: "plus")
        }
        .menuStyle(.borderlessButton).fixedSize()
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Capsule().strokeBorder(Color.white.opacity(0.15)))
    }

    private func add(_ id: String, _ name: String) {
        selection = model.addProfile(bundleID: id, name: name)
        // Wacom'da da bu uygulamanın profili (yoksa) oluşturulur; "Wacom'a uygula" ile yazılır
        if !WacomAppProfiles.exists(id, in: WacomPrefs.loadCache()) { WacomAppProfiles.add(id) }
    }

    private func remove(_ id: String) {
        model.removeProfile(id: id)
        if selection == id { selection = PenProfile.defaultID }
        if WacomAppProfiles.exists(id, in: WacomPrefs.loadCache()) { WacomEditQueue.shared.add(.removeApp(bundleID: id)) }
        else { WacomEditQueue.shared.discardApp(id) }
    }
}

struct AppIcon: View {
    let bundleID: String
    var body: some View {
        if bundleID != PenProfile.defaultID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable()
        } else {
            Image(systemName: "square.grid.2x2.fill").resizable().scaledToFit().foregroundStyle(.secondary)
        }
    }
}

// MARK: Kalem / ExpressKey / Kadran

/// Üç sekme tek sayfada. Sekmeler hep oluşturulmuş kalır; seçim yalnız görünürlüğü değiştirir.
/// Böylece geçişte boş kare, yeniden yüklenen 3D sahne ya da kamera sıçraması görünmez.
struct DeviceTabsPage: View {
    @Binding var page: DevicePage
    let profileID: String
    @Binding var prefs: WacomPrefs?

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $page) {
                ForEach(DevicePage.deviceTabs) { Text(L($0.title)).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 420)
            .padding(.top, 16).padding(.bottom, 4)
            ZStack {
                tab(.pen) { PenPage(profileID: profileID, prefs: $prefs).id("pen" + profileID) }
                tab(.keys) { KeysPage(prefs: $prefs, profileID: profileID, go: go).id("keys" + profileID) }
                tab(.dials) { DialsPage(prefs: $prefs, profileID: profileID, go: go).id("dials" + profileID) }
            }
        }
    }

    private func go(_ p: DevicePage, _ item: String?) {
        PageHandoff.shared.send(p, item)
        page = p
    }

    private func tab<V: View>(_ p: DevicePage, @ViewBuilder _ v: () -> V) -> some View {
        v()
            .opacity(page == p ? 1 : 0)
            .allowsHitTesting(page == p)
            .accessibilityHidden(page != p)
    }
}

// MARK: Ortak başlık

struct PageHeader: View {
    let title: String
    let subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !title.isEmpty { Text(L(title)).font(.system(size: 26, weight: .semibold)) }
            Text(L(subtitle)).font(.callout).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 28).padding(.top, 22).padding(.bottom, 8)
    }
}

// MARK: Genel bakış

/// Ana ekranın altındaki "Pro Center'a özel özellikler" kartları
struct HomeFeatures: View {
    @EnvironmentObject var model: AppModel
    /// Sayfa ve (Kalem ve tuşlar için) açılışta odaklanacak parça
    let go: (DevicePage, String?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Pro Center'a özel özellikler").font(.title3.weight(.semibold))
                .padding(.horizontal, 28).padding(.top, 4).padding(.bottom, 10)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 12)], spacing: 12) {
                feature("Daire daire kalsın", "Tablet ekranlarınıza esnetilmeden eşlenir.",
                        model.settings.area.originalScreen != nil ? "Açık" : "Kurulmadı", .area)
                feature("Titremeyen çizgi", "Eliniz titrese de çizgi düzgün çıkar.",
                        model.settings.profiles.contains { $0.smoothing.mode != .off } ? "Açık" : "Kapalı", .pen, "pen")
                feature("Tek tuşa birkaç görev", "Kısa, iki kez ya da basılı tutunca farklı iş.",
                        "\(model.settings.tabletRules.filter { $0.doubleTap != nil || $0.longPress != nil || !isPass($0.tap) }.count) tuş", .keys)
                feature("Hızlanan kadran", "Hızlı çevirince fırça boyutu büyük adımlarla değişir.",
                        "\(model.settings.tabletRules.filter { $0.acceleration != nil }.count) mod", .dials, "leftdial")
                feature("Kalem ucunda menü", "Kendi komutlarınızla iç içe menü.", "\(model.settings.radialMenus.count) menü", .radial)
                feature("Çizim istatistiği", "Hangi programda ne kadar çizdiğiniz.", UsageView.duration(model.usageStats.total.penSeconds), .usage)
                feature("Kadranla araç değiştir", "Her tıkta sıradaki araç: fırça, damga, taşıma…",
                        "\(model.settings.toolCycles.count) liste", .dials, "leftdial")
                feature("Hareket kaydı", "Çizdiğiniz hareketi kaydedin, ekrana uyarlanarak tekrar oynasın.",
                        "\(MotionRecorder.shared.recordings.count) kayıt", .motion)
                feature("Canlı 3D kalem ve eğim", "Eğimi 3D'de görün; eğerek komut verin, eğimle gölgeleyin.",
                        TiltActions.shared.settings.enabled ? "Açık" : "Kapalı", .pen, "pen")
                feature("Sistem eylemleri", "Tuşla uygulama aç, medya, ekran görüntüsü, Shift kilidi…",
                        "\(model.settings.tabletRules.filter { r in if case .system = r.tap { return true }; return false }.count) tuş", .keys)
            }
            .padding(.horizontal, 28).padding(.bottom, 24)
        }
    }

    private func isPass(_ a: TabletAction) -> Bool { if case .passThrough = a { return true }; return false }

    private func feature(_ t: String, _ d: String, _ status: String, _ p: DevicePage, _ focus: String? = nil) -> some View {
        Button { go(p, focus) } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(L(t)).font(.headline)
                    Spacer()
                    Text(L(status)).font(.caption.weight(.semibold))
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .background(Capsule().fill(Color.accentColor.opacity(0.25)))
                }
                Text(L(d)).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.leading)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 78, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.06)))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

// MARK: Kalem

struct PenPage: View {
    @EnvironmentObject var model: AppModel
    let profileID: String
    @Binding var prefs: WacomPrefs?
    @State private var slots: [PenSlot] = []
    @State private var selected: PenSlot?
    @AppStorage(AdvancedToggle.key) private var showAdvanced = false

    var body: some View {
        if let p = model.settings.profiles.first(where: { $0.id == profileID }) {
            VStack(spacing: 0) {
                HStack(alignment: .top, spacing: 0) {
                    // 3D kalem: genel görünüm; düğmeye tıklayınca o düğmeye yakınlaşır
                    ZStack(alignment: .bottomLeading) {
                        Device3DView(kind: .pen, focus: selected.flatMap { Models3D.node(forButton: $0.position.prefsName) }, onPick: { node in
                            if let b = Models3D.button(forNode: node), let n = slots.first(where: { $0.position.prefsName == b }) { selected = n }
                        }, onBackground: { selected = nil })
                        VStack(alignment: .leading, spacing: 6) {
                            if selected != nil {
                                Button { selected = nil } label: { Label("Tüm kalem", systemImage: "chevron.backward") }
                            }
                            ForEach(slots) { s in
                                Button { selected = s } label: {
                                    VStack(alignment: .leading, spacing: 0) {
                                        Text(L(s.position.title)).font(.caption).foregroundStyle(.secondary)
                                        Text(L(s.button.title)).font(.callout.weight(.medium))
                                    }
                                    .padding(.horizontal, 10).padding(.vertical, 5)
                                    .frame(width: 170, alignment: .leading)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(selected?.id == s.id ? Color.accentColor.opacity(0.35) : Color.black.opacity(0.35)))
                                }.buttonStyle(.plain)
                            }
                        }
                        .padding(14)
                    }
                    .frame(width: 340)
                    Divider()
                    // Dikey test alanı (Wacom Center'daki gibi) ve altında temel ayarlar
                    VStack(alignment: .leading, spacing: 14) {
                        PenTestArea().frame(height: 330)
                        PenBasicSettings(profile: model.profileBinding(p.id)).id("basic" + p.id)
                        Spacer(minLength: 0)
                    }
                    .frame(width: 290).padding(14)
                    Divider()
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            HStack { Spacer(); AdvancedToggle() }.frame(maxWidth: 760)
                            if showAdvanced {
                                AdvancedHeader()
                                PenDoubleClickCard()
                                WacomSections(prefs: $prefs, sections: [.penAdvanced])
                                Button { model.showPenViewer() } label: { Label("Canlı kalem (3D) ve eğim eylemleri…", systemImage: "cube.transparent") }
                            }
                            if let s = selected {
                                KeyEditor(button: s.button, title: s.title, profileID: profileID, penDriverIndex: s.driverIndex, penSlot: s.position.prefsName) { selected = nil }
                                    .id("pen" + s.id + profileID)
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                                    .frame(maxWidth: 760, alignment: .leading)
                            }
                            PenPressureCard(profile: model.profileBinding(p.id)).id("press" + p.id)
                            StabilizationCard(profile: model.profileBinding(p.id)).id("stab" + p.id)
                        }
                        .padding(18)
                    }
                }
                WacomPendingBar(prefs: $prefs)
            }
            .onAppear { load(); WacomSettingsModel.shared.load(model.bridge) }
            .onReceive(WacomEditQueue.shared.$pending) { _ in DispatchQueue.main.async { load() } }
            .onReceive(WacomEditQueue.shared.$busy) { b in if !b { DispatchQueue.main.async { load() } } }
        }
    }

    /// Önce saklanan Wacom atamaları (dört yuva da var); yoksa sürücü (Pro Pen 3'ün üçüncü düğmesini bildirmez).
    private func load() {
        if PenSlot.load(profileID: profileID, done: { slots = $0 }) { return }
        let br = model.bridge
        br.async({ try br.penButtons() }) { r in
            guard case .success(let list) = r else { return }
            slots = list.compactMap { PenSlot(driver: $0) }
        }
    }
}

/// Kalem düğmesi yuvası. Konumlar Wacom Center'ın Pro Pen 3 çiziminden (görsel satırı / 1024):
/// üst (Upper) 633, orta (Lower) 709, alt (Third) 784, uç 972.
struct PenSlot: Identifiable, Equatable {
    enum Position: CaseIterable {
        case upper, lower, third, tip
        var prefsName: String { switch self { case .upper: return "Upper"; case .lower: return "Lower"; case .third: return "Third"; case .tip: return "Tip" } }
        var row: Double { switch self { case .upper: return 633; case .lower: return 709; case .third: return 784; case .tip: return 972 } }
        var title: String { switch self { case .upper: return "Üst yan düğme"; case .lower: return "Orta yan düğme"; case .third: return "Alt yan düğme"; case .tip: return "Kalem ucu" } }
    }
    let position: Position
    let button: WacomPrefs.Button
    var id: String { position.prefsName }
    /// Sürücüde yazılabilir sıra (Pro Pen 3'ün alt yan düğmesi sürücüde yok).
    var driverIndex: Int? { switch position { case .tip: return 1; case .lower: return 2; case .upper: return 3; case .third: return nil } }

    static let functionNames: [(String, String)] = [
        ("Clic", "Tıklama"), ("Rclk", "Sağ tık"), ("Mclk", "Orta tık"), ("Dclk", "Çift tık"), ("Clok", "Tıklama kilidi"),
        ("bPan", "Kaydır / sürükle"), ("Eras", "Silgi"), ("Back", "Geri"), ("Fwrd", "İleri"),
        ("RPM ", "Radyal menü"), ("bFPM", "Hassas mod"), ("Ignr", "Kapalı"),
    ]
    static func name(_ code: String) -> String {
        functionNames.first { $0.0.trimmingCharacters(in: .whitespaces) == code.trimmingCharacters(in: .whitespaces) }?.1 ?? "Wacom işlevi (\(code))"
    }
    var title: String { position.title }

    init(position: Position, button: WacomPrefs.Button) { self.position = position; self.button = button }

    /// Saklanan Wacom atamaları + henüz uygulanmamış (bekleyen) kalem düğmesi değişiklikleri.
    /// Etiketler bundan kurulur; böylece seçim anında görünür ve “Wacom'a uygula”dan sonra güncel kalır.
    @MainActor static func fromCache() -> [PenSlot]? {
        guard let pen = WacomPrefs.loadCache()?.penButtons, !pen.isEmpty else { return nil }
        let q = WacomEditQueue.shared
        return Position.allCases.compactMap { pos in
            guard var b = pen[pos.prefsName] else { return nil }
            if let p = q.pendingPenButton("Transducer\(pos.prefsName)ButtonSettings") { b = b.applying(p) }
            return PenSlot(position: pos, button: b)
        }
    }

    /// Seçili profilin gerçekte geçerli kalem atamaları: uygulamanın kendi Wacom kalem kaydı varsa o, yoksa “Tüm uygulamalar”;
    /// üstüne o profilin bekleyen değişiklikleri. Düğme paneli (PenButtonPrefRow) ile aynı kaynak, böylece etiket ve panel ayrışmaz.
    /// Önbellek yoksa false döner (çağıran sürücüye düşer).
    @MainActor static func load(profileID: String, done: @escaping ([PenSlot]) -> Void) -> Bool {
        let prefs = WacomPrefs.loadCache()
        guard let all = prefs?.penButtons, !all.isEmpty else { return false }
        let bundle = WacomAppProfiles.target(profileID, prefs: prefs)
        @MainActor func build(_ own: [String: WacomPrefs.Button]) -> [PenSlot] {
            let q = WacomEditQueue.shared
            return Position.allCases.compactMap { pos in
                let key = "Transducer\(pos.prefsName)ButtonSettings"
                guard var b = own[pos.prefsName] ?? all[pos.prefsName] else { return nil }
                let pending = bundle == nil ? q.pendingPenButton(key)
                    : q.pendingPenButton(key, bundleID: bundle) ?? (own[pos.prefsName] == nil ? q.pendingPenButton(key) : nil)
                if let p = pending { b = b.applying(p) }
                return PenSlot(position: pos, button: b)
            }
        }
        guard let bundle else { done(build([:])); return true }
        let data = try? Data(contentsOf: WacomPrefs.defaultURL)
        DispatchQueue.global(qos: .userInitiated).async {
            var own: [String: WacomPrefs.Button] = [:]
            if let data, let id = WacomPrefsEditor.appID(bundleID: bundle, in: data) {
                for pos in Position.allCases {
                    if let b = WacomLiveChannel.penButton(appID: id, slot: "Transducer\(pos.prefsName)ButtonSettings") { own[pos.prefsName] = b }
                }
            }
            DispatchQueue.main.async { done(build(own)) }
        }
        return true
    }

    /// Sürücü adları: "tip"; "barrel3" = üst (Eras); "barrel2" = orta (Pan). Üçüncü düğme sürücüde boş döner.
    init?(driver b: WacomDriverBridge.PenButton) {
        let pos: Position
        switch b.name {
        case "tip": pos = .tip
        case "barrel3": pos = .upper
        case "barrel2": pos = .lower
        default: pos = .third
        }
        let names = ["Clic": "Tıklama", "bPan": "Kaydır / sürükle", "Eras": "Silgi", "RClk": "Sağ tık", "MClk": "Orta tık", "DClk": "Çift tık"]
        let label = b.code.isEmpty ? "Okunamadı (Wacom atamalarını okuyun)" : names[b.code] ?? "Wacom işlevi (\(b.code))"
        self.init(position: pos, button: WacomPrefs.Button(name: b.name, function: b.keystroke.isEmpty ? -1 : 8,
                                                           keystroke: b.keystroke.isEmpty ? nil : b.keystroke, modifier: nil, shortcutName: label))
    }
}

struct PenCallouts: View {
    @ObservedObject private var images = WacomImages.shared
    @ObservedObject private var ws = WacomSettingsModel.shared
    let slots: [PenSlot]
    @Binding var selected: PenSlot?

    var body: some View {
        GeometryReader { g in
            let h = min(g.size.height - 80, 520.0), w = h * 250 / 1024
            let ox: CGFloat = 40, oy: CGFloat = 40
            ZStack(alignment: .topLeading) {
                if let img = images.pen {
                    Image(nsImage: img).resizable().frame(width: w, height: h).position(x: ox + w / 2, y: oy + h / 2)
                }
                ForEach(slots) { sl in
                    let ay = oy + h * sl.position.row / 1024
                    let ax = ox + w * 0.5
                    let lx = ox + w + 30
                    Path { p in p.move(to: CGPoint(x: ax, y: ay)); p.addLine(to: CGPoint(x: lx, y: ay)) }
                        .stroke(Color.accentColor.opacity(0.8), lineWidth: 1.2)
                    Circle().stroke(Color.accentColor, lineWidth: 1.5).frame(width: 12, height: 12).position(x: ax, y: ay)
                    Button { selected = sl } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(L(sl.title)).font(.caption).foregroundStyle(.secondary)
                            Text(L(sl.driverIndex.flatMap { ws.s.buttons[$0] }.flatMap { $0.isEmpty ? nil : PenSlot.name($0) } ?? sl.button.title))
                                .font(.callout.weight(.medium))
                        }
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 6).fill(selected == sl ? Color.white.opacity(0.14) : .clear))
                    }
                    .buttonStyle(.plain)
                    .frame(width: 180, alignment: .leading)
                    .position(x: lx + 94, y: ay)
                }
                Text("Pro Pen 3").font(.headline).position(x: ox + w / 2, y: oy + h + 24)
            }
        }
    }
}

/// Kalem sayfası, test alanının altı: en sık değişen ayarlar.
struct PenBasicSettings: View {
    @EnvironmentObject var model: AppModel
    @Binding var profile: PenProfile
    @ObservedObject private var w = WacomSettingsModel.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Temel").font(.headline)
            if w.loaded { TipFeelRow() }
            if w.loaded {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Kalem modu").font(.callout)
                    Picker("", selection: Binding(get: { w.s.mode }, set: { c in w.s.mode = c; w.apply { try $0.setPenMode(c) } })) {
                        Text("Kalem").tag("Absl"); Text("Fare").tag("Rela")
                    }.labelsHidden().pickerStyle(.segmented)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Yan düğmeyle fırça boyutu").font(.callout)
                Picker("", selection: $profile.brushDrag) {
                    ForEach(BrushDragTrigger.allCases, id: \.self) { Text(LocalizedStringKey($0.title)).tag($0) }
                }.labelsHidden().frame(maxWidth: 220)
                Text("Düğmeyi basılı tutup sürükleyin: ⌃⌥ ile sürükleme gönderilir. Photoshop'ta yatay boyut, dikey sertlik. Sürüklemeden basarsanız normal tık çalışır. Düğme Wacom'da sağ ya da orta tık olmalı.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Yan düğmeyle havada kaydırma").font(.callout)
                Picker("", selection: Binding(get: { profile.hoverScroll }, set: { model.setHoverScroll($0) })) {
                    ForEach(BrushDragTrigger.allCases, id: \.self) { Text(LocalizedStringKey($0.title)).tag($0) }
                }.labelsHidden().frame(maxWidth: 220)
                Text("Kalem tablete değmezken düğmeyi basılı tutup oynatın: sayfa kayar, imleç yerinde kalır. Wacom'un kendi kaydırma işlevi ucun tablete değmesini ister; bu, havada çalışır. Düğme Wacom'da sağ ya da orta tık olmalı.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if profile.id != PenProfile.defaultID {
                Toggle("Bu uygulamaya özel ayarları kullan", isOn: $profile.enabled)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.05)))
    }

    private var smoothingLevel: Binding<Int> {
        Binding(get: {
            switch profile.smoothing.mode {
            case .off: return 0
            default: return profile.smoothing.strength < 0.34 ? 1 : profile.smoothing.strength < 0.67 ? 2 : 3
            }
        }, set: { v in
            if v == 0 { var sm = profile.smoothing; sm.lastMode = sm.mode == .off ? sm.lastMode : sm.mode; sm.mode = .off; profile.smoothing = sm; return }
            var sm = profile.smoothing
            if sm.mode == .off { sm.mode = sm.lastMode == .off ? .streamLine : sm.lastMode }
            sm.strength = [0, 0.2, 0.5, 0.85][v]
            profile.smoothing = sm
        })
    }
}

/// Basınç: uygulamaya göre eğri (Companion) + tık eşiği / en yüksek basınç (sürücü).
struct PenPressureCard: View {
    @EnvironmentObject var model: AppModel
    @Binding var profile: PenProfile
    @ObservedObject private var w = WacomSettingsModel.shared

    var body: some View {
        Card(title: "Basınç") {
            HStack(alignment: .top, spacing: 20) {
                LiveCurveEditor(curve: $profile.pressure, active: model.activeProfile.id == profile.id)
                    .frame(width: 220, height: 220)
                VStack(alignment: .leading, spacing: 10) {
                    Picker("Hazır", selection: Binding(get: {
                        profile.pressure == .soft ? 1 : profile.pressure == .firm ? 2 : profile.pressure == .linear ? 0 : -1
                    }, set: { profile.pressure = [PressureCurve.linear, .soft, .firm][$0] })) {
                        Text("Normal").tag(0); Text("Yumuşak").tag(1); Text("Sert").tag(2)
                        if !(profile.pressure == .linear || profile.pressure == .soft || profile.pressure == .firm) { Text("Özel").tag(-1) }
                    }.pickerStyle(.segmented).frame(width: 280)
                    Text("Ne kadar bastırınca ne kadar kalın/koyu çizileceği. Noktaları sürükleyerek özel eğri yapın. Yeşil nokta şu anki baskınız.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Text(L(profile.id == PenProfile.defaultID ? "Tüm uygulamalar için." : "Yalnız \(profile.displayName) için."))
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Text("Uygulamaya giden").font(.caption)
                        LiveDeliveredBar().frame(width: 120)
                    }
                }
            }
            if w.loaded {
                Divider()
                PressureRangeEditor()
            }
        }
        
    }
}

/// Çift tıklama yardımı (sürücü üzerinden, hemen).
struct PenDoubleClickCard: View {
    @ObservedObject private var w = WacomSettingsModel.shared
    var body: some View {
        Card(title: "Çift tıklama") {
            if w.loaded {
                Toggle("Çift tıklamayı kolaylaştır", isOn: Binding(get: { w.s.doubleClickAssist },
                                                                    set: { on in w.s.doubleClickAssist = on; let d = w.s.assistDistance; w.apply { try $0.setDoubleClickAssist(on, distance: d) } }))
                if w.s.doubleClickAssist {
                    IntSliderRow(title: "Tolerans", value: w.s.assistDistance, range: 0...60, step: 2, unit: "px",
                                 hint: "İki dokunuş arasında bu kadar kayma olsa da çift tık sayılır.") { d in
                        w.s.assistDistance = d; w.apply { try $0.setDoubleClickAssist(true, distance: d) }
                    }
                }
                IntSliderRow(title: "Çift tıklama süresi", value: w.s.assistTime, range: 100...1500, step: 50, unit: "ms",
                             hint: "İki dokunuşun çift tık sayılacağı en uzun süre.") { v in
                    w.s.assistTime = v; w.apply { try $0.setAssistTime(v) }
                }
            } else {
                Text(L(w.error ?? "Wacom ayarları okunuyor…")).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: Tablet görseli üzerinde konumlar (Orochi_M görseli, 1500×1500 tabanında ölçüldü)

enum TabletGeometry {
    static let leftRing = CGPoint(x: 400.0 / 1500, y: 333.0 / 1500)
    static let leftDial = CGPoint(x: 555.0 / 1500, y: 333.0 / 1500)
    static let rightDial = CGPoint(x: 955.0 / 1500, y: 333.0 / 1500)
    static let rightRing = CGPoint(x: 1105.0 / 1500, y: 333.0 / 1500)
    static let radius = 63.0 / 1500
    /// Çizim yüzeyi (alan önizlemesi için)
    static let surface = CGRect(x: 70.0 / 1500, y: 410.0 / 1500, width: 1368.0 / 1500, height: 820.0 / 1500)
}

/// Görsel + çizgili etiketler. Etiketler görselin sol ve sağ kenarına dizilir.
struct CalloutTablet<Label: View>: View {
    @ObservedObject private var images = WacomImages.shared
    /// `anchor`: çizginin bittiği nokta; `labelY`: etiketin yüksekliği (ikisi de görsel boyutuna göre 0…1).
    /// `viaX`: verilirse çizgi önce bu x'e gider, halkanın üstünden çapraz iner (orta tuş için, Wacom Center gibi).
    struct Item: Identifiable {
        let id: String; let anchor: CGPoint; let side: Int; let labelY: Double; var viaX: Double? = nil
    }
    let items: [Item]
    let label: (Item) -> Label

    var body: some View {
        GeometryReader { g in
            let labelW: CGFloat = 210
            let s = min(g.size.width - 2 * labelW - 40, g.size.height * 1.25)
            let ox = (g.size.width - s) / 2
            let oy: CGFloat = -s * 0.12 + 40
            let pt = { (p: CGPoint) in CGPoint(x: ox + p.x * s, y: oy + p.y * s) }
            ZStack(alignment: .topLeading) {
                if let t = images.tablet {
                    Image(nsImage: t).resizable().frame(width: s, height: s).position(x: ox + s / 2, y: oy + s / 2)
                } else {
                    RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.08))
                        .frame(width: s * 0.92, height: s * 0.65).position(x: ox + s / 2, y: oy + s / 2)
                }
                ForEach(items) { it in
                    let a = pt(it.anchor)
                    let y = oy + CGFloat(it.labelY) * s
                    let lx = it.side < 0 ? ox - 8 : ox + s + 8
                    Path { p in
                        p.move(to: CGPoint(x: lx, y: y))
                        if let vx = it.viaX {
                            let bx = ox + CGFloat(vx) * s
                            p.addLine(to: CGPoint(x: bx, y: y))
                            p.addLine(to: CGPoint(x: bx, y: a.y - CGFloat(TabletGeometry.radius) * s * 1.15))
                        } else {
                            p.addLine(to: CGPoint(x: a.x, y: y))
                        }
                        p.addLine(to: a)
                    }.stroke(Color.accentColor.opacity(0.8), lineWidth: 1.2)
                    Circle().fill(Color.accentColor).frame(width: 6, height: 6).position(a)
                    label(it)
                        .frame(width: labelW, alignment: it.side < 0 ? .trailing : .leading)
                        .position(x: it.side < 0 ? lx - labelW / 2 - 4 : lx + labelW / 2 + 4, y: y)
                }
            }
        }
    }
}

// MARK: ExpressKey'ler

struct KeysPage: View {
    @EnvironmentObject var model: AppModel
    @Binding var prefs: WacomPrefs?
    let profileID: String
    var go: (DevicePage, String?) -> Void = { _, _ in }
    @State private var selected: String? = CommandLine.arguments.firstIndex(of: "--select").map { CommandLine.arguments[$0 + 1] }

    enum Sector { case top, right, bottom, left, center }

    /// Wacom Center'ın çizgilerinden okundu (2026-12-02): iki halkada 1 üst, 2 sağ, 5 orta;
    /// sol halkada 3 sol, 4 alt; sağ halkada 3 alt, 4 sol.
    static let sectors: [String: Sector] = [
        "LeftButton1": .top, "LeftButton2": .right, "LeftButton3": .left, "LeftButton4": .bottom, "LeftButton5": .center,
        "RightButton1": .top, "RightButton2": .right, "RightButton3": .bottom, "RightButton4": .left, "RightButton5": .center,
    ]

    /// Etiketler çizgiler kesişmeyecek sırada dizilir (Wacom Center ile aynı): orta, üst, sonra halkanın dışından içine.
    static func items() -> [CalloutTablet<AnyView>.Item] {
        var out: [CalloutTablet<AnyView>.Item] = []
        let r = TabletGeometry.radius
        for (prefix, side, ring) in [("Left", -1, TabletGeometry.leftRing), ("Right", 1, TabletGeometry.rightRing)] {
            let outer: Sector = side < 0 ? .left : .right, inner: Sector = side < 0 ? .right : .left
            let order: [Sector] = [.center, .top, outer, .bottom, inner]
            for (i, sec) in order.enumerated() {
                guard let name = sectors.first(where: { $0.key.hasPrefix(prefix) && $0.value == sec })?.key else { continue }
                let d = r * 0.62
                let a: CGPoint
                switch sec {
                case .center: a = ring
                case .top: a = CGPoint(x: ring.x, y: ring.y - d)
                case .bottom: a = CGPoint(x: ring.x, y: ring.y + d)
                case .left: a = CGPoint(x: ring.x - d, y: ring.y)
                case .right: a = CGPoint(x: ring.x + d, y: ring.y)
                }
                let y: Double = sec == .center ? ring.y - 0.085 : sec == .top ? a.y : ring.y + 0.07 + Double(i - 2) * 0.042
                out.append(.init(id: name, anchor: a, side: side, labelY: y, viaX: sec == .center ? ring.x - Double(side) * r * 1.35 : nil))
            }
        }
        return out
    }

    private var container: WacomPrefs.Container? { prefs?.container(for: profileID) }
    /// Wacom'da bu profilin ayrı kapsayıcısı varsa onun kimliği, yoksa nil (tüm uygulamalar).
    private var wacomBundle: String? {
        WacomAppProfiles.target(profileID, prefs: prefs)
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "",
                       subtitle: "Bir tuşa tıklayın ve ona ek görev verin. Tablette bir tuşa bastığınızda etiketi burada yanar.")
            Color.clear.frame(width: 0, height: 0)
                .onReceive(PageHandoff.shared.$request) { r in if let r, r.page == .keys { selected = r.item } }
            HStack(alignment: .top, spacing: 0) {
                ZStack(alignment: .topLeading) {
                    // 3D tablet: tam karşıdan genel görünüm + etiketler; tuş seçilince kamera o tuşa yakınlaşır
                    Tablet3DCallouts(items: Self.items3D, focus: selected, labelWidth: 200, onPick: { selected = $0 }, onBackground: { selected = nil },
                                     onOther: { node in if node.hasSuffix("Dial") { go(.dials, node == "LeftDial" ? "leftdial" : "rightdial") } }) { it in
                        keyLabel(it.id)
                    }
                    if selected != nil {
                        Button { selected = nil } label: { Label("Tüm tuşlar", systemImage: "chevron.backward") }.padding(12)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                if let sel = selected, let b = container?.buttons[sel] {
                    Divider()
                    KeyEditor(button: b, title: Self.title(sel), profileID: profileID, wacomBundleID: .some(wacomBundle)) { selected = nil }
                        .frame(width: 330).id(sel + profileID)
                }
            }
            WacomProfileBanner(profileID: profileID, prefs: prefs)
            WacomPendingBar(prefs: $prefs)
            WacomKeysNotice(prefs: $prefs)
        }
    }

    /// Gösterilen tabletin ExpressKey'leri (Wacom adına göre sıralı; PTK-670'te LeftButton1…RightButton5)
    static var items3D: [Tablet3DItem] {
        Models3D.current.tablet.keys.sorted { $0.button.localizedStandardCompare($1.button) == .orderedAscending }
            .map { .init(id: $0.button, node: $0.node, side: $0.side) }
    }

    static func title(_ n: String) -> String {
        if sectors[n] == nil || Models3D.current.tablet.family != .intuosPro, let c = Models3D.current.tablet.control(button: n) { return c.title }
        let side = n.hasPrefix("Left") ? "Sol" : "Sağ"
        let pos: String
        switch sectors[n] {
        case .top: pos = "üst"
        case .right: pos = "sağ"
        case .bottom: pos = "alt"
        case .left: pos = "sol"
        default: pos = "orta"
        }
        return "\(side) halka · \(pos) tuş"
    }

    private func keyLabel(_ n: String) -> some View {
        let b = container?.buttons[n]
        let chord = b?.chord
        let rule = chord.flatMap { c in model.settings.tabletRules.first { $0.appID == profileID && $0.trigger == c && $0.layer == nil } }
        let lit = chord != nil && model.recentKeys.first.map { $0.chord == chord && Date().timeIntervalSince($0.time) < 1.5 } == true
        return Button { selected = n } label: {
            VStack(alignment: n.hasPrefix("Left") ? .trailing : .leading, spacing: 1) {
                Text(L(b?.title ?? (prefs == nil ? "Atama okunmadı" : "—"))).font(.callout.weight(.medium)).lineLimit(1)
                    .foregroundStyle(b == nil ? .secondary : .primary)
                if let r = rule, let s = ruleSummary(r) {
                    Text(L(s)).font(.caption).foregroundStyle(Color.accentColor).lineLimit(1)
                } else if b == nil {
                    EmptyView()
                } else if chord == nil {
                    Text("Wacom işlevi").font(.caption2).foregroundStyle(.tertiary)
                } else {
                    Text("Kısayol · tıklayıp ek görev verin").font(.caption2).foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 6).fill(lit ? Color.accentColor.opacity(0.45) : selected == n ? Color.white.opacity(0.14) : .clear))
        }.buttonStyle(.plain)
    }
}

func ruleSummary(_ r: TabletKeyRule) -> String? {
    var parts: [String] = []
    if case .passThrough = r.tap {} else { parts.append("Kısa: " + r.tap.title) }
    if let d = r.doubleTap { parts.append("İki kez: " + d.title) }
    if let l = r.longPress { parts.append("Basılı: " + l.title) }
    if r.acceleration != nil { parts.append("Hızlanma açık") }
    return parts.isEmpty ? nil : parts.joined(separator: " · ")
}

/// Bir ExpressKey'in ek görevleri: kısa basış, iki kez basış, basılı tutma.
struct KeyEditor: View {
    @EnvironmentObject var model: AppModel
    let button: WacomPrefs.Button
    let title: String
    let profileID: String
    var penDriverIndex: Int? = nil
    /// Kalem yan tuşu ise "Upper" / "Lower" / "Third": üçü de aynı tam Wacom işlev listesiyle (dosya üzerinden) düzenlenir.
    var penSlot: String? = nil
    /// ExpressKey ise: Wacom'da yazılacak profil (nil = tüm uygulamalar). Kalem düğmelerinde kullanılmaz.
    var wacomBundleID: String?? = nil
    let close: () -> Void
    @State private var rule: TabletKeyRule?
    @ObservedObject private var w = WacomSettingsModel.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(L(title)).font(.title3.weight(.semibold))
                Spacer()
                Button { close() } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(.secondary)
            }
            if let slot = penSlot {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Wacom'daki görevi").font(.caption).foregroundStyle(.secondary)
                    PenButtonPrefRow(slot: slot, title: "Görevi", current: WacomPrefs.loadCache()?.penButtons?[slot] ?? button,
                                     bundleID: WacomAppProfiles.target(profileID, prefs: WacomPrefs.loadCache()))
                }
                penCommandMenu(slot)
                if slot != "Tip" { hoverScrollToggle(slot) }
                Divider()
            } else if let i = penDriverIndex, i != 1 {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Wacom'daki görevi").font(.caption).foregroundStyle(.secondary)
                    Picker("", selection: Binding(get: { (w.s.buttons[i] ?? "").trimmingCharacters(in: .whitespaces) },
                                                  set: { c in let code = c == "RPM" ? "RPM " : c; w.apply { try $0.setPenButton(i, function: code) } })) {
                        ForEach(PenSlot.functionNames, id: \.0) { Text(L($0.1)).tag($0.0.trimmingCharacters(in: .whitespaces)) }
                    }.labelsHidden()
                    Text("Bu değişiklik doğrudan Wacom sürücüsüne yazılır, hemen geçerli olur.").font(.caption).foregroundStyle(.secondary)
                }
            } else if let wb = wacomBundleID {
                WacomButtonAssignmentPicker(button: button, bundleID: wb)
                companionCommandMenu(wb)
                if wb == nil && profileID != PenProfile.defaultID {
                    Text("Wacom'da bu uygulamaya özel profil yok; Wacom'daki görev “Tüm uygulamalar”a yazılır.")
                        .font(.caption).foregroundStyle(.orange)
                }
                Divider()
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Wacom'daki görevi").font(.caption).foregroundStyle(.secondary)
                    Text(L(button.title)).font(.headline)
                    if penDriverIndex == nil, button.name == "Third" {
                        PenButtonPrefRow(slot: "Third", title: "Görevi", current: button)
                        Text("Sürücü bu düğmeyi doğrudan açmadığı için Wacom'un ayar dosyasına yazılır (alttaki “Wacom'a uygula”).")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if let chord = button.chord {
                let r = rule ?? TabletKeyRule(appID: profileID, trigger: chord, label: title)
                row("Kısa basınca", r.tap, pass: true) { a in save { $0.tap = a } }
                optionalRow("İki kez basınca", r.doubleTap, defaultAction: .command(.nextLayer)) { a in save { $0.doubleTap = a } }
                optionalRow("Basılı tutunca", r.longPress, defaultAction: .radialMenu(model.settings.radialMenus.first?.id ?? UUID())) { a in save { $0.longPress = a } }
                Text("İki kez basma eklenirse tek basış 0,3 sn gecikir. Basılı tutma 0,45 sn'den uzun basışta çalışır.")
                    .font(.caption).foregroundStyle(.secondary)
                if rule != nil {
                    Button("Ek görevleri kaldır", role: .destructive) {
                        if let r = rule { model.removeRule(r.id) }; rule = nil
                    }
                }
            } else if penSlot == nil {
                Text("Pro Center'ın ek görevleri (kısa / iki kez / basılı tutma) klavye kısayolu atanmış tuşlarda çalışır. Yukarıdan bir kısayol ya da “Pro Center komutu ata”yı seçin.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
        }
        .padding(18)
        .background(Color(white: 0.16))
        .onAppear {
            if let c = button.chord {
                rule = model.settings.tabletRules.first { $0.appID == profileID && $0.trigger == c && $0.layer == nil }
            }
        }
    }

    /// ExpressKey'e tek adımda Companion komutu: tuşa kullanılmayan bir kısayol atanır (Wacom'a uygulanınca geçerli)
    /// ve kısa basış o komuta bağlanır.
    private func companionCommandMenu(_ wb: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Menu {
                ForEach(CompanionCommand.allCases, id: \.self) { cmd in
                    Button(L(cmd.title)) { assign(cmd, bundleID: wb) }
                }
            } label: { Label("Pro Center komutu ata", systemImage: "wand.and.stars") }
            .fixedSize()
            if case .command(let c)? = rule?.tap {
                Text(verbatim: L("Kısa basınca: \(L(c.title))")).font(.caption).foregroundStyle(Color.accentColor)
            }
        }
    }

    /// Kalem düğmesine tek adımda Pro Center komutu: düğmeye kullanılmayan bir kısayol yazılır (anında) ve o kısayol komuta bağlanır.
    private func penCommandMenu(_ slot: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Menu {
                ForEach(CompanionCommand.allCases, id: \.self) { cmd in
                    Button(L(cmd.title)) { assignPen(cmd, slot: slot) }
                }
            } label: { Label("Pro Center komutu ata", systemImage: "wand.and.stars") }
            .fixedSize()
            if case .command(let c)? = rule?.tap {
                Text(verbatim: L("Kısa basınca: \(L(c.title))")).font(.caption).foregroundStyle(Color.accentColor)
            }
        }
    }

    /// Havada kaydırma: düğmeye Wacom'da orta tık atanır (anında) ve Pro Center basılıyken kalem hareketini kaydırmaya çevirir.
    private func hoverScrollToggle(_ slot: String) -> some View {
        let q = WacomEditQueue.shared
        let settings = "Transducer\(slot)ButtonSettings"
        let code = q.pendingPenButton(settings)?.code ?? (WacomPrefs.loadCache()?.penButtons?[slot] ?? button).function
        let prof = model.settings.profile(for: nil)
        // Her kalem düğmesi kendi kutusunu taşır: yalnız kaydırmaya bağlı düğmede işaretli görünür
        let on = prof.hoverScroll == .middle && code == 2 && (prof.hoverScrollSlot ?? slot) == slot
        return VStack(alignment: .leading, spacing: 2) {
            Toggle("Havada basılı tutup kaydır", isOn: Binding(get: { on }, set: { v in
                if v {
                    // Havada kaydırma her uygulamada çalışsın: kendi Wacom profili olan uygulamalarda da bu düğme orta tık olur
                    q.add(.penButton(bundleID: nil, slot: settings, .function(2)))
                    for a in WacomPrefs.loadCache()?.apps ?? [] { q.add(.penButton(bundleID: a.bundleID, slot: settings, .function(2))) }
                    model.setHoverScroll(.middle, slot: slot)
                } else {
                    model.setHoverScroll(.off)
                }
            }))
            Text("Kalem tablete değmezken bu düğmeyi basılı tutup kalemi aşağı-yukarı (ya da sağa-sola) oynatın: imleç yerinde kalır, sayfa kayar. Oynatmadan basarsanız orta tık olur.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func assignPen(_ cmd: CompanionCommand, slot: String) {
        let q = WacomEditQueue.shared
        let settings = "Transducer\(slot)ButtonSettings"
        var chord = button.chord
        let wb = WacomAppProfiles.target(profileID, prefs: WacomPrefs.loadCache())
        if case .keystroke(let c, _)? = q.pendingPenButton(settings, bundleID: wb) { chord = c }
        if chord == nil { chord = Self.freeChord(model: model) }
        guard let c = chord else { return }
        q.add(.penButton(bundleID: wb, slot: settings, .keystroke(c, name: cmd.title)))
        var r = rule ?? TabletKeyRule(appID: profileID, trigger: c, label: title)
        r.trigger = c
        r.tap = .command(cmd)
        model.updateRule(r); rule = r
    }

    private func assign(_ cmd: CompanionCommand, bundleID wb: String?) {
        let q = WacomEditQueue.shared
        var chord = button.chord
        if chord == nil, case .keystroke(let c, _)? = q.pendingEdit(button: button.name, bundleID: wb) { chord = c }
        if chord == nil {
            chord = Self.freeChord(model: model)
            q.add(.button(bundleID: wb, name: button.name, .keystroke(chord!, name: cmd.title)))
        }
        guard let c = chord else { return }
        var r = rule ?? TabletKeyRule(appID: profileID, trigger: c, label: title)
        r.trigger = c
        r.tap = .command(cmd)
        model.updateRule(r); rule = r
    }

    /// Başka tuşta ya da kuralda kullanılmayan bir kısayol: ⌃⌥⌘ veya ⌃⌥⇧⌘ + F13…F19.
    static func freeChord(model: AppModel) -> KeyChord {
        var used = Set(model.settings.tabletRules.map(\.trigger))
        for c in WacomPrefs.loadCache()?.containers ?? [] { for b in c.buttons.values { if let k = b.chord { used.insert(k) } } }
        for b in WacomPrefs.loadCache()?.penButtons?.values.map({ $0 }) ?? [] { if let k = b.chord { used.insert(k) } }
        for k in WacomEditQueue.shared.pending {
            if case .button(_, _, .keystroke(let ch, _)) = k { used.insert(ch) }
            if case .penButton(_, _, .keystroke(let ch, _)) = k { used.insert(ch) }
        }
        let keys = [105, 107, 113, 106, 64, 79, 80]          // F13…F19
        let mods: [UInt64] = [0x04_0000 | 0x08_0000 | 0x10_0000, 0x02_0000 | 0x04_0000 | 0x08_0000 | 0x10_0000]
        for m in mods { for k in keys { let c = KeyChord(keyCode: k, modifiers: m); if !used.contains(c) { return c } } }
        return KeyChord(keyCode: 105, modifiers: mods[0])
    }

    private func save(_ f: (inout TabletKeyRule) -> Void) {
        guard let c = button.chord else { return }
        var r = rule ?? TabletKeyRule(appID: profileID, trigger: c, label: title)
        f(&r)
        if case .passThrough = r.tap, r.doubleTap == nil, r.longPress == nil, r.acceleration == nil {
            if rule != nil { model.removeRule(r.id) }
            rule = nil
        } else {
            model.updateRule(r); rule = r
        }
    }

    private func row(_ t: String, _ a: TabletAction, pass: Bool, set: @escaping (TabletAction) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L(t)).font(.callout.weight(.medium))
            ActionPicker(title: "", action: Binding(get: { a }, set: set), trigger: button.chord ?? KeyChord(keyCode: 0, modifiers: 0), allowPass: pass)
        }
    }

    private func optionalRow(_ t: String, _ a: TabletAction?, defaultAction: TabletAction, set: @escaping (TabletAction?) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(L(t), isOn: Binding(get: { a != nil }, set: { set($0 ? defaultAction : nil) })).font(.callout.weight(.medium))
            if let a {
                ActionPicker(title: "", action: Binding(get: { a }, set: { set($0) }), trigger: button.chord ?? KeyChord(keyCode: 0, modifiers: 0), allowPass: false)
            }
        }
    }
}

// MARK: Kadranlar

struct DialsPage: View {
    @EnvironmentObject var model: AppModel
    @Binding var prefs: WacomPrefs?
    let profileID: String
    var go: (DevicePage, String?) -> Void = { _, _ in }
    @State private var focusDial: String? = CommandLine.arguments.firstIndex(of: "--select").map { CommandLine.arguments[$0 + 1] }.flatMap { $0.hasSuffix("dial") ? $0 : nil }
    @AppStorage(AdvancedToggle.key) private var showExtras = false

    private var container: WacomPrefs.Container? { prefs?.container(for: profileID) }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "",
                       subtitle: "Her kadranın 3 modu var (Wacom'da orta tuşla değişir). Bir modda “hızlanma”yı açınca kadranı hızlı çevirdiğinizde değer büyük adımlarla değişir.")
            Color.clear.frame(width: 0, height: 0)
                .onReceive(PageHandoff.shared.$request) { r in if let r, r.page == .dials { focusDial = r.item } }
            HStack(spacing: 0) {
                ZStack(alignment: .topLeading) {
                    Tablet3DCallouts(items: Models3D.current.tablet.dials.map { Tablet3DItem(id: $0.button, node: $0.node, side: $0.side) },
                                     focus: focusDial, labelWidth: 320, onPick: { focusDial = $0 }, onBackground: { focusDial = nil },
                                     onOther: { node in if let b = Models3D.button(forNode: node) { go(.keys, b) } }) { it in
                        dialBox(it.id)
                    }
                    if focusDial != nil {
                        Button { focusDial = nil } label: { Label("İki kadran", systemImage: "chevron.backward") }.padding(12)
                    }
                }
                if let d = focusDial {
                    Divider()
                    ArrowScrollView { dialBox(d).padding(16) }.frame(width: 380)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if showExtras {
                ArrowScrollView { WacomSections(prefs: $prefs, sections: [.dials]).padding(.vertical, 8) }.frame(maxHeight: 300)
                    .padding(.horizontal, 20).padding(.vertical, 6)
            }
            WacomProfileBanner(profileID: profileID, prefs: prefs)
            WacomPendingBar(prefs: $prefs)
            WacomKeysNotice(prefs: $prefs)
        }
    }

    private var wacomBundle: String? {
        WacomAppProfiles.target(profileID, prefs: prefs)
    }

    private func dialBox(_ id: String) -> some View {
        let modes = container?.dials[id] ?? []
        return VStack(alignment: id == "leftdial" ? .trailing : .leading, spacing: 8) {
            Button { focusDial = id } label: {
                Label(L(id == "leftdial" ? "Sol kadran" : "Sağ kadran"), systemImage: "cube.transparent").font(.headline)
            }.buttonStyle(.plain).help("3D'de yakınlaştır")
            ForEach(Array(modes.enumerated()), id: \.offset) { i, m in
                DialModeRow(index: i + 1, mode: m, profileID: profileID, alignTrailing: id == "leftdial", dial: id, wacomBundle: wacomBundle)
            }
            if modes.isEmpty { Text("Atama okunamadı").foregroundStyle(.secondary) }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.35)))
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct DialModeRow: View {
    @EnvironmentObject var model: AppModel
    let index: Int
    let mode: WacomPrefs.DialMode
    let profileID: String
    let alignTrailing: Bool
    var dial = ""
    var wacomBundle: String?
    @State private var editing = false
    @ObservedObject private var q = WacomEditQueue.shared

    private var chords: [KeyChord] { [mode.increaseChord, mode.decreaseChord].compactMap { $0 } }
    private var accelerated: Bool {
        !chords.isEmpty && chords.allSatisfy { c in model.settings.tabletRules.contains { $0.appID == profileID && $0.trigger == c && $0.layer == nil && $0.acceleration != nil } }
    }

    var body: some View {
        VStack(alignment: alignTrailing ? .trailing : .leading, spacing: 2) {
            WacomDialAssignmentEditor(dial: dial, index: index, mode: mode, bundleID: wacomBundle, alignTrailing: alignTrailing)
                .frame(maxWidth: 360)
            DialCycleControl(dial: dial, mode: index, profileID: profileID, wacomBundle: wacomBundle, current: mode)
            if chords.isEmpty {
                Text("Hızlanma yalnız kısayol modlarında").font(.caption2).foregroundStyle(.tertiary)
            } else if !isCycle {
                Toggle("Hızlı çevirince hızlan", isOn: Binding(get: { accelerated }, set: setAcceleration))
                    .toggleStyle(.switch).controlSize(.mini).font(.caption)
            }
        }
    }

    private var isCycle: Bool {
        let k = DialCycleKeys.chords(dial: dial, mode: index)
        return model.settings.tabletRules.contains { r in
            guard r.appID == profileID, r.trigger == k.inc, case .cycleStep = r.tap else { return false }; return true
        }
    }

    private func setAcceleration(_ on: Bool) {
        for c in chords {
            var r = model.settings.tabletRules.first { $0.appID == profileID && $0.trigger == c && $0.layer == nil }
                ?? TabletKeyRule(appID: profileID, trigger: c, label: "Kadran mod \(index)")
            r.acceleration = on ? Acceleration() : nil
            if case .passThrough = r.tap, r.doubleTap == nil, r.longPress == nil, r.acceleration == nil {
                model.removeRule(r.id)
            } else { model.updateRule(r) }
        }
    }
}

// MARK: Kalem alanı

struct AreaPage: View {
    @EnvironmentObject var model: AppModel
    @Binding var prefs: WacomPrefs?
    /// Masa sahnesinin panelinde: Gelişmiş düğmesi panelin üst şeridinde
    var embedded = false
    @AppStorage(AreaAdvancedSections.customKey) private var customArea = false
    @AppStorage(AdvancedToggle.key) private var showAdvanced = false

    var body: some View {
        HStack(spacing: 0) {
            content
            if showAdvanced && !embedded {
                AdvancedInspector { AreaAdvancedSections(prefs: $prefs) }
                    .transition(.move(edge: .trailing))
            }
        }
        .animation(.easeOut(duration: 0.2), value: showAdvanced)
    }

    private var content: some View {
        ArrowScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top) {
                    PageHeader(title: "Eşleme", subtitle: "Kalemin hangi ekranı kontrol edeceğini seçin: bir monitöre tıklayın. Mavi çerçeve kalemin alanı, tabletteki mavi bölge kullanılan yüzeydir.")
                        .padding(.horizontal, -28)
                    if !embedded { AdvancedToggle().padding(.top, 22) }
                }
                HStack(alignment: .top, spacing: 24) {
                    MappingCanvas(customArea: customArea).frame(minWidth: 460, maxWidth: .infinity).frame(height: 540)
                    controls.frame(width: 260)
                }
            }
            .padding(28)
        }
        .safeAreaInset(edge: .bottom) { WacomPendingBar(prefs: $prefs) }
        .onAppear { customArea = false; model.refreshDriver() }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Ekran").font(.headline)
            ForEach(model.mapTargets) { t in
                radio(title(t), on: model.currentMapID == t.id) { model.map(to: t) }
            }
            Divider().padding(.vertical, 6)
            Toggle("Oranları koru", isOn: Binding(get: { model.settings.area.keepAspect }, set: { model.setKeepAspect($0) }))
                .toggleStyle(.switch)
            Text("Çizdiğiniz daire ekranda da daire kalır; tabletin kenarından bir şerit kullanılmaz.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func title(_ t: MapTarget) -> String {
        guard case .display(let id, let n) = t else { return t.title }
        return "\(n) · \(DisplayInfo.make(id: id, name: n).resolution)"
    }

    private var tabletAreaText: String {
        guard let a = model.currentTabletMap, let f = model.tabletFull, f.isValid else { return "Okunuyor…" }
        if a == f { return "Tüm yüzey kullanılıyor" }
        let pct = Int((Double(a.width * a.height) / Double(f.width * f.height) * 100).rounded())
        return "Yüzeyin %\(pct)'i kullanılıyor (\(a.width)×\(a.height) / \(f.width)×\(f.height))"
    }

    private func radio(_ text: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: on ? "largecircle.fill.circle" : "circle").foregroundStyle(on ? Color.accentColor : .secondary)
                Text(L(text)).lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

/// Eşlemenin gelişmiş ayarları (sağdaki Gelişmiş panelinde).
struct AreaAdvancedSections: View {
    static let customKey = "mapCustomAreaEditing"
    @EnvironmentObject var model: AppModel
    @Binding var prefs: WacomPrefs?
    @AppStorage(customKey) private var customArea = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Card(title: "Diğer eşleme türleri") {
                radio("Öndeki pencere (\(model.frontAppName))", on: model.currentMapID == "window") { model.mapActiveWindow() }
                radio("Ekranda bölge seç…", on: model.currentMapID == "region") { model.selectMapRegion() }
                radio(model.precisionSaved != nil ? "Hassas modu kapat" : "Hassas mod (imlecin çevresi)", on: model.precisionSaved != nil) { model.togglePrecision() }
            }
            Card(title: "Tablet yüzeyi") {
                radio("Tüm yüzey", on: !customArea && model.currentTabletMap == model.tabletFull) { customArea = false; model.setTabletArea(nil) }
                radio("Özel alan (tablet resminde sürükleyerek çizin)", on: customArea || (model.currentTabletMap != nil && model.currentTabletMap != model.tabletFull)) { customArea = true }
                Text(L(tabletAreaText)).font(.callout).foregroundStyle(.secondary)
                if model.settings.area.originalScreen != nil {
                    Button("Wacom'daki eski ayara dön") { model.restoreWacomArea() }
                }
            }
            WacomSections(prefs: $prefs, sections: [.mouse, .precision])
        }
    }

    private var tabletAreaText: String {
        guard let a = model.currentTabletMap, let f = model.tabletFull, f.isValid else { return "Okunuyor…" }
        if a == f { return "Tüm yüzey kullanılıyor" }
        let pct = Int((Double(a.width * a.height) / Double(f.width * f.height) * 100).rounded())
        return "Yüzeyin %\(pct)'i kullanılıyor (\(a.width)×\(a.height) / \(f.width)×\(f.height))"
    }

    private func radio(_ text: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: on ? "largecircle.fill.circle" : "circle").foregroundStyle(on ? Color.accentColor : .secondary)
                Text(L(text)).lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

/// Sağdaki Gelişmiş paneli: başlık + kapatma, kaydırılabilir içerik.
struct AdvancedInspector<C: View>: View {
    static var width: CGFloat { 430 }
    @AppStorage(AdvancedToggle.key) private var showAdvanced = false
    @ViewBuilder let content: () -> C

    var body: some View {
        // Başlık kaydırma alanının üst kenarına bağlı: genişliği her zaman panelin genişliği olur
        ArrowScrollView { VStack(alignment: .leading, spacing: 14) { content() }.frame(maxWidth: .infinity, alignment: .leading).padding(16) }
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Image(systemName: "slider.horizontal.3").foregroundStyle(Color.accentColor)
                        Text(L("Gelişmiş")).font(.title3.weight(.semibold))
                        Spacer(minLength: 8)
                        Button { showAdvanced = false } label: {
                            HStack(spacing: 4) { Image(systemName: "xmark"); Text(L("Kapat")) }
                                .font(.callout).padding(.horizontal, 10).padding(.vertical, 4)
                                .background(Capsule().fill(Color.white.opacity(0.12)))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain).help(L("Gelişmiş ayarları gizle"))
                    }
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    Divider()
                }
                .background(Color(white: 0.15))
            }
            .frame(width: AdvancedInspector<C>.width)
            .background(Color(white: 0.15))
            .overlay(alignment: .leading) { Divider() }
    }
}

/// Bir monitörün çizim için gereken bilgisi (CG global koordinatlar; Wacom'un ekran alanıyla aynı uzay).
struct DisplayInfo: Identifiable {
    let id: CGDirectDisplayID
    let name: String
    let frame: CGRect
    let pixels: CGSize
    let inches: Double?
    let isMain: Bool

    var resolution: String { "\(Int(pixels.width))×\(Int(pixels.height))" }
    var detail: String { inches.map { "\(resolution) · \(Int($0.rounded()))″" } ?? resolution }

    static func make(id: CGDirectDisplayID, name: String) -> DisplayInfo {
        let mode = CGDisplayCopyDisplayMode(id)
        let mm = CGDisplayScreenSize(id)
        let inch: Double? = mm.width > 0 && mm.height > 0 ? Double((mm.width * mm.width + mm.height * mm.height).squareRoot() / 25.4) : nil
        return DisplayInfo(id: id, name: name, frame: CGDisplayBounds(id),
                           pixels: CGSize(width: mode?.pixelWidth ?? Int(CGDisplayPixelsWide(id)), height: mode?.pixelHeight ?? Int(CGDisplayPixelsHigh(id))),
                           inches: inch, isMain: CGDisplayIsMain(id) != 0)
    }

    static func all() -> [DisplayInfo] { MapTarget.displays().map { make(id: $0.0, name: $0.1) } }
}

/// Masaüstü resimleri (izin istemeyen klasörlerden; Masaüstü/Belgeler gibi korunan klasörlerdekiler okunmaz).
@MainActor
final class WallpaperCache: ObservableObject {
    static let shared = WallpaperCache()
    @Published private(set) var images: [CGDirectDisplayID: NSImage] = [:]
    private var loading: Set<String> = []
    private var paths: [CGDirectDisplayID: String] = [:]

    func image(for id: CGDirectDisplayID) -> NSImage? {
        guard let screen = NSScreen.screens.first(where: { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id }),
              let url = NSWorkspace.shared.desktopImageURL(for: screen),
              Self.readableWithoutPrompt(url.path) else { return nil }
        if paths[id] == url.path, let img = images[id] { return img }
        let key = "\(id)|\(url.path)"
        if !loading.contains(key) {
            loading.insert(key)
            Task.detached(priority: .utility) {
                let img = Self.thumbnail(url)
                await MainActor.run { self.paths[id] = url.path; if let img { self.images[id] = img } }
            }
        }
        return images[id]
    }

    /// macOS'un izin sorduğu klasörler (Masaüstü, Belgeler, İndirilenler, iCloud, başka uygulamaların kapları, harici diskler) okunmaz.
    static func readableWithoutPrompt(_ path: String) -> Bool {
        let home = NSHomeDirectory()
        if path.hasPrefix("/System/") || path.hasPrefix("/Library/") { return true }
        guard path.hasPrefix(home + "/") else { return false }
        let protected = ["Desktop", "Documents", "Downloads", "Library/Mobile Documents", "Library/Containers", "Library/Group Containers", "Library/CloudStorage"]
        return !protected.contains { path.hasPrefix(home + "/" + $0 + "/") }
    }

    nonisolated static func thumbnail(_ url: URL) -> NSImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                    kCGImageSourceThumbnailMaxPixelSize: 900,
                                                                    kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }
}

/// Wacom Center'daki gibi: üstte monitörler (gerçek boy ve diziliş), altta tablet; eşli alanlar çizgilerle bağlanır.
struct MappingCanvas: View {
    @EnvironmentObject var model: AppModel
    var customArea = false
    @State private var dragRect: CGRect?
    @ObservedObject private var images = WacomImages.shared
    @ObservedObject private var walls = WallpaperCache.shared
    @State private var hover: CGDirectDisplayID?

    var body: some View {
        GeometryReader { g in
            let W = g.size.width, H = g.size.height
            let displays = DisplayInfo.all()
            let screens = displays.reduce(CGRect.null) { $0.union($1.frame) }
            // Eşleme bağlı ekranların dışına taşıyorsa (çıkarılmış monitör) çizim de onu kapsasın; taşmasın
            let mapRect = model.currentScreenMap.map { CGRect(x: $0.left, y: $0.top, width: $0.width, height: $0.height) }
            let union = mapRect.map { screens.isNull ? $0 : screens.union($0) } ?? screens
            // Monitör kutusu (üst %50)
            let box = CGRect(x: 8, y: 8, width: W - 16, height: H * 0.5 - 16)
            let k = union.isNull ? 1 : min(box.width / union.width, box.height / union.height)
            let ox = box.minX + (box.width - union.width * k) / 2 - union.minX * k
            let oy = box.minY + (box.height - union.height * k) / 2 - union.minY * k
            let toView = { (r: CGRect) -> CGRect in CGRect(x: ox + r.minX * k, y: oy + r.minY * k, width: r.width * k, height: r.height * k) }
            // Tablet (alt bölüm)
            let s = min(W * 0.62, (H * 0.48) / 0.72)
            let ix = (W - s) / 2, iy = H - 0.86 * s
            let surf = TabletGeometry.surface
            let surface = CGRect(x: ix + surf.minX * s, y: iy + surf.minY * s, width: surf.width * s, height: surf.height * s)
            let active = dragRect ?? activeTabletRect(in: surface)
            let mapped = model.currentScreenMap.map { toView(CGRect(x: $0.left, y: $0.top, width: $0.width, height: $0.height)) }

            ZStack(alignment: .topLeading) {
                if let m = mapRect, !screens.isNull, !screens.contains(m.insetBy(dx: 2, dy: 2)) {
                    let v = toView(m)
                    Text("Bağlı olmayan ekran").font(.caption).foregroundStyle(.orange)
                        .padding(4).offset(x: v.maxX - 130, y: v.minY + 4).allowsHitTesting(false)
                }
                ForEach(displays) { d in
                    let r = toView(d.frame)
                    monitor(d, size: r.size)
                        .frame(width: r.width, height: r.height)
                        .offset(x: r.minX, y: r.minY)
                        .onHover { hover = $0 ? d.id : (hover == d.id ? nil : hover) }
                        .onTapGesture { model.map(to: .display(d.id, d.name)) }
                        .help("\(d.name) · \(d.detail) — tıklayınca kalem bu ekrana eşlenir")
                }
                if let t = images.tablet {
                    Image(nsImage: t).resizable().frame(width: s, height: s).offset(x: ix, y: iy).allowsHitTesting(false)
                } else {
                    RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.08))
                        .frame(width: surface.width + 40, height: surface.height + 90).offset(x: surface.minX - 20, y: surface.minY - 70)
                }
                Rectangle().fill(Color.accentColor.opacity(0.18)).overlay(Rectangle().stroke(Color.accentColor, lineWidth: 2))
                    .frame(width: active.width, height: active.height).offset(x: active.minX, y: active.minY).allowsHitTesting(false)
                if customArea {
                    Rectangle().fill(Color.white.opacity(0.001))
                        .frame(width: surface.width, height: surface.height).offset(x: surface.minX, y: surface.minY)
                        .overlay(alignment: .topLeading) {
                            Rectangle().stroke(style: StrokeStyle(lineWidth: 1, dash: [5, 4])).foregroundStyle(Color.white.opacity(0.6))
                                .frame(width: surface.width, height: surface.height).offset(x: surface.minX, y: surface.minY)
                        }
                        .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named("map")).onChanged { v in
                            dragRect = constrained(from: v.startLocation, to: v.location, in: surface)
                        }.onEnded { _ in
                            if let r = dragRect, let f = model.tabletFull {
                                let sx = Double(f.width) / surface.width, sy = Double(f.height) / surface.height
                                model.setTabletArea(IntRect(left: Int((r.minX - surface.minX) * sx), top: Int((r.minY - surface.minY) * sy),
                                                            right: Int((r.maxX - surface.minX) * sx), bottom: Int((r.maxY - surface.minY) * sy)))
                            }
                            dragRect = nil
                        })
                }
                if let m = mapped {
                    Rectangle().stroke(Color.accentColor, lineWidth: 2.5)
                        .frame(width: max(m.width, 2), height: max(m.height, 2)).offset(x: m.minX, y: m.minY).allowsHitTesting(false)
                    Path { p in
                        for (a, b) in [(CGPoint(x: m.minX, y: m.minY), CGPoint(x: active.minX, y: active.minY)),
                                       (CGPoint(x: m.maxX, y: m.minY), CGPoint(x: active.maxX, y: active.minY)),
                                       (CGPoint(x: m.minX, y: m.maxY), CGPoint(x: active.minX, y: active.maxY)),
                                       (CGPoint(x: m.maxX, y: m.maxY), CGPoint(x: active.maxX, y: active.maxY))] {
                            p.move(to: a); p.addLine(to: b)
                        }
                    }.stroke(Color.accentColor.opacity(0.75), lineWidth: 1.2).allowsHitTesting(false)
                }
            }
        }
        .clipped()
        .coordinateSpace(name: "map")
    }

    /// Sürükleme dikdörtgeni; yüzeye sığdırılır, oran koru açıksa ekran alanının oranına uydurulur.
    private func constrained(from a: CGPoint, to b: CGPoint, in surface: CGRect) -> CGRect {
        let p = CGPoint(x: min(max(b.x, surface.minX), surface.maxX), y: min(max(b.y, surface.minY), surface.maxY))
        var w = p.x - a.x, h = p.y - a.y
        if model.settings.area.keepAspect, let m = model.currentScreenMap, m.isValid, let f = model.tabletFull, f.isValid {
            // Ekran oranı → yüzey (görünüm) oranı
            let aspect = CGFloat(m.aspect * (Double(surface.width) / Double(f.width)) / (Double(surface.height) / Double(f.height)))
            let sw: CGFloat = w < 0 ? -1 : 1, sh: CGFloat = h < 0 ? -1 : 1
            if abs(w) / max(abs(h), 1) > aspect { w = sw * abs(h) * aspect } else { h = sh * abs(w) / aspect }
        }
        return CGRect(x: min(a.x, a.x + w), y: min(a.y, a.y + h), width: abs(w), height: abs(h)).intersection(surface)
    }

    private func activeTabletRect(in surface: CGRect) -> CGRect {
        guard let a = model.currentTabletMap, let f = model.tabletFull, f.isValid, a.isValid else { return surface }
        return CGRect(x: surface.minX + surface.width * Double(a.left) / Double(f.width),
                      y: surface.minY + surface.height * Double(a.top) / Double(f.height),
                      width: surface.width * Double(a.width) / Double(f.width),
                      height: surface.height * Double(a.height) / Double(f.height))
    }

    private func monitor(_ d: DisplayInfo, size: CGSize) -> some View {
        ZStack {
            if let img = walls.image(for: d.id) {
                Image(nsImage: img).resizable().aspectRatio(contentMode: .fill).frame(width: size.width, height: size.height).clipped()
            } else {
                LinearGradient(colors: [Color(white: 0.24), Color(white: 0.13)], startPoint: .top, endPoint: .bottom)
            }
            Color.black.opacity(hover == d.id ? 0.05 : 0.25)
            VStack(spacing: 2) {
                Text(L(d.name)).font(.system(size: min(15, max(9, size.width / 14)), weight: .semibold))
                Text(L(d.detail)).font(.system(size: min(12, max(8, size.width / 18))))
                if d.isMain { Text("ana ekran").font(.system(size: 9)).opacity(0.8) }
            }
            .foregroundStyle(.white).shadow(color: .black.opacity(0.8), radius: 2)
            .padding(4).minimumScaleFactor(0.5)
        }
        .overlay(Rectangle().stroke(Color.white.opacity(hover == d.id ? 0.9 : 0.35), lineWidth: 1))
        .contentShape(Rectangle())
    }
}

// MARK: Radyal menü

struct RadialPage: View {
    @EnvironmentObject var model: AppModel
    let profileID: String
    @State private var menuID: UUID?

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                PageHeader(title: "Radyal menü", subtitle: "Kalemin ucunda açılan menü (⌃⌥⌘R).").padding(.horizontal, -12)
                Picker("Bu uygulamada açılacak", selection: Binding(get: { model.settings.appMenus[profileID] },
                                                                  set: { model.assignMenu($0, to: profileID) })) {
                    Text(L(profileID == PenProfile.defaultID ? "Yok" : "Tüm uygulamalardaki")).tag(UUID?.none)
                    ForEach(model.settings.radialMenus) { Text(L($0.name)).tag(UUID?.some($0.id)) }
                }
                Divider().padding(.vertical, 6)
                Text("Menüler").font(.headline)
                ForEach(model.settings.radialMenus) { m in
                    Button { menuID = m.id } label: {
                        Label(L(m.name), systemImage: "circle.circle").frame(maxWidth: .infinity, alignment: .leading)
                            .padding(6).background(RoundedRectangle(cornerRadius: 6).fill(menuID == m.id ? Color.white.opacity(0.12) : .clear))
                    }.buttonStyle(.plain)
                }
                Button { let m = RadialMenu(name: "Yeni menü", items: []); model.updateMenu(m); menuID = m.id } label: {
                    Label("Yeni menü", systemImage: "plus")
                }
                Button { menuID = model.addPhotoshopTemplate() } label: { Label("Photoshop şablonu ekle", systemImage: "wand.and.stars") }
                Button { menuID = model.addSmoothingTemplate() } label: { Label("Sabitleme şablonu ekle", systemImage: "scribble.variable") }
                Button { menuID = model.addDodgeBurnTemplate() } label: { Label("Dodge & Burn şablonu ekle", systemImage: "circle.lefthalf.filled") }
                Spacer()
            }
            .padding(12).frame(width: 280)
            Divider()
            if let id = menuID, let m = model.settings.menu(id: id) {
                RadialMenuEditor(menu: m) { model.removeMenu(id); menuID = nil }.id(id)
                    .scrollContentBackground(.hidden)
            } else {
                Text("Düzenlemek için soldan bir menü seçin").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear { menuID = menuID ?? model.settings.radialMenus.first?.id }
    }
}


/// Wacom'daki tuş atamalarını okuma düğmesi. macOS, Wacom'un klasörünü okumak için bir kez izin sorar;
/// bu yüzden okuma yalnız kullanıcı isteyince yapılır ve sonuç Companion'ın kendi klasöründe saklanır.
struct WacomKeysNotice: View {
    @Binding var prefs: WacomPrefs?
    @State private var failed = false

    var body: some View {
        // Atamalar okunduysa bilgi şeridi gösterilmez (Companion'ın kendi yazdıkları zaten anında yansır).
        if prefs == nil || failed { bar }
    }

    private var bar: some View {
        HStack(spacing: 12) {
            Image(systemName: prefs == nil ? "info.circle" : "checkmark.circle").foregroundStyle(prefs == nil ? Color.orange : Color.green)
            VStack(alignment: .leading, spacing: 2) {
                if let p = prefs {
                    Text("Wacom atamaları \(p.readAt.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "") tarihinde okundu.")
                    Text("Wacom ayarları Pro Center dışında değişirse “Yenile”ye basın.").font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Tuşların Wacom'daki görevlerini göstermek için Wacom ayarlarını bir kez okumam gerekiyor.")
                    Text("macOS bir kez “başka uygulamanın verilerine erişim” izni soracak; “İzin Ver” deyin. Bir daha sorulmaz.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if failed {
                    Text("Okunamadı. İzni reddettiyseniz: Sistem Ayarları › Gizlilik ve Güvenlik › Uygulama Yönetimi / Dosyalar bölümünden Pro Tablet Center'a izin verin.")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
            Spacer()
            Button(L(prefs == nil ? "Wacom atamalarını oku" : "Yenile")) {
                if let p = WacomPrefs.readFromWacom() {
                    try? p.saveCache(); prefs = p; failed = false
                } else { failed = true }
            }
            .buttonStyle(.borderedProminent)
        }
        .font(.callout)
        .padding(.horizontal, 20).padding(.vertical, 10)
        .background(Color.white.opacity(0.05))
    }
}


// MARK: Wacom'un kendi ayarları (sürücü üzerinden; izin sormaz)

@MainActor
final class WacomSettingsModel: ObservableObject {
    static let shared = WacomSettingsModel()
    @Published var s = WacomDriverBridge.WacomSettings()
    @Published var loaded = false
    @Published var error: String?
    private var bridge: WacomDriverBridge?

    func load(_ b: WacomDriverBridge) {
        bridge = b
        b.async({ try b.readWacomSettings() }) { [weak self] r in
            switch r {
            case .success(let v): self?.s = v; self?.loaded = true; self?.error = nil
            case .failure(let e): self?.error = e.localizedDescription
            }
        }
    }

    func apply(_ work: @escaping (WacomDriverBridge) throws -> Void) {
        guard let b = bridge else { return }
        b.async({ try work(b); return try b.readWacomSettings() }) { [weak self] r in
            switch r {
            case .success(let v): self?.s = v; self?.error = nil
            case .failure(let e): self?.error = "Wacom ayarı yazılamadı: \(e.localizedDescription)"
            }
        }
    }
}

enum WacomPenSection {
    static let feels: [(String, String)] = [("Pc00", "En yumuşak"), ("Pc02", "Daha yumuşak"), ("Pc03", "Yumuşak"), ("Pc04", "Normal"),
                                            ("Pc05", "Sert"), ("Pc06", "Daha sert"), ("Pc08", "En sert")]
}



/// Wacom'un uç hissi (7 hazır basınç eğrisi; sürücüye hemen uygulanır).
struct TipFeelRow: View {
    @ObservedObject private var w = WacomSettingsModel.shared
    var body: some View {
        let feels = WacomPenSection.feels
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Uç hissi")
                Spacer()
                Text(L(feels.first { $0.0 == w.s.tipFeel }?.1 ?? w.s.tipFeel)).foregroundStyle(.secondary)
            }
            Slider(value: Binding(get: { Double(feels.firstIndex { $0.0 == w.s.tipFeel } ?? 3) },
                                  set: { v in let c = feels[Int(v.rounded())].0; if c != w.s.tipFeel { w.s.tipFeel = c; w.apply { try $0.setTipFeel(c) } } }),
                   in: 0...6, step: 1) {
                EmptyView()
            } minimumValueLabel: { Text("Yumuşak").font(.caption) } maximumValueLabel: { Text("Sert").font(.caption) }
            Text("Wacom'un temel basınç ayarı (tüm uygulamalar).")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}


/// Sayfalar arası geçişte seçilecek parça (ör. kadran sayfasında bir ExpressKey'e tıklanınca o tuş açılır).
@MainActor final class PageHandoff: ObservableObject {
    static let shared = PageHandoff()
    struct Request: Equatable { let page: DevicePage; let item: String; let nonce = UUID() }
    /// Sayfalar artık hep açık kaldığı için seçim isteği yayınlanır; hedef sayfa `onReceive` ile alır.
    @Published var request: Request?
    func send(_ page: DevicePage, _ item: String?) { if let item { request = Request(page: page, item: item) } }
}


@MainActor
enum DockPresence {
    static func show() {
        guard NSApp.activationPolicy() != .regular else { return }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    static func hideIfNoWindows() {
        // Pencere kapanma animasyonu bitince; başka normal pencere (ör. Canlı kalem) açıksa Dock'ta kalır
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            let open = NSApp.windows.contains { $0.isVisible && $0.styleMask.contains(.titled) && !String(describing: type(of: $0)).contains("MenuBarExtra") }
            if !open { NSApp.setActivationPolicy(.accessory) }
        }
    }
}


/// Eğri düzenleyici + canlı basınç noktası; yalnız bu görünüm 20 Hz'de yenilenir.
struct LiveCurveEditor: View {
    @Binding var curve: PressureCurve
    let active: Bool
    @ObservedObject private var live = LiveStats.shared
    var body: some View {
        CurveEditor(curve: $curve, live: active ? (live.stats.rawPressure, live.stats.outPressure) : nil)
    }
}

struct LiveDeliveredBar: View {
    @ObservedObject private var live = LiveStats.shared
    var body: some View { ProgressView(value: live.stats.deliveredPressure) }
}


/// Sağ üstteki "Gelişmiş" anahtarı: tüm sayfalardaki gelişmiş ayarları birlikte gösterir/gizler (ayar kalıcı).
struct AdvancedToggle: View {
    static let key = "showAdvancedSettings"
    @AppStorage(AdvancedToggle.key) private var on = false
    var body: some View {
        Button { on.toggle() } label: {
            Label(L("Gelişmiş"), systemImage: "slider.horizontal.3")
                .font(.callout.weight(.medium))
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Capsule().fill(on ? Color.accentColor.opacity(0.45) : Color.white.opacity(0.1)))
                .overlay(Capsule().strokeBorder(on ? Color.accentColor : Color.white.opacity(0.15)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(L(on ? "Gelişmiş ayarları gizle" : "Gelişmiş ayarları göster"))
    }
}

/// Gelişmiş bölümün başlığı
struct AdvancedHeader: View {
    var body: some View {
        Label(L("Gelişmiş"), systemImage: "slider.horizontal.3").font(.title3.weight(.semibold)).padding(.top, 6)
    }
}
