import AppKit
import CompanionCore
import SwiftUI

/// Ekranda tuş haritası: öndeki uygulamada ExpressKey ve kadranların ne yaptığını gösteren küçük, odak almayan pencere.
/// Raptiyeli değilse birkaç saniye sonra kendiliğinden kapanır; raptiyeliyse açık kalır (ikinci ekranda tutmak için).
@MainActor
enum KeyMapPanel {
    static let pinnedKey = "keyMapPinned"
    private static var panel: NSPanel?
    private static var hideWork: DispatchWorkItem?

    static var isVisible: Bool { panel?.isVisible == true }

    static func toggle(model: AppModel) { isVisible ? hide() : show(model: model) }

    static func show(model: AppModel) {
        if panel == nil {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 420),
                            styleMask: [.titled, .closable, .nonactivatingPanel, .utilityWindow, .hudWindow, .resizable],
                            backing: .buffered, defer: false)
            p.title = L("Tuş haritası")
            p.level = .floating
            p.isFloatingPanel = true
            p.becomesKeyOnlyIfNeeded = true
            p.hidesOnDeactivate = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.isReleasedWhenClosed = false
            p.contentView = NSHostingView(rootView: KeyMapView().environmentObject(model))
            if !p.setFrameUsingName("KeyMapPanel") { p.center() }
            p.setFrameAutosaveName("KeyMapPanel")
            panel = p
        }
        panel?.orderFrontRegardless()
        scheduleAutoHide()
    }

    static func hide() { hideWork?.cancel(); panel?.orderOut(nil) }

    /// Raptiyeli değilse 6 sn sonra kapanır; yeni bir tuşa basılınca süre baştan başlar.
    static func scheduleAutoHide() {
        hideWork?.cancel()
        guard !UserDefaults.standard.bool(forKey: pinnedKey) else { return }
        let w = DispatchWorkItem { if !UserDefaults.standard.bool(forKey: pinnedKey) { panel?.orderOut(nil) } }
        hideWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: w)
    }
}

struct KeyMapView: View {
    @EnvironmentObject var model: AppModel
    @AppStorage(KeyMapPanel.pinnedKey) private var pinned = false
    private var prefs: WacomPrefs? { WacomPrefs.loadCache() }
    private var tablet: TabletSpec { Models3D.current.tablet }

    var body: some View {
        let container = prefs?.container(for: model.frontBundleID)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 0) {
                    Text(model.frontAppName).font(.headline).lineLimit(1)
                    Text("Katman \(model.layer)\(model.penOnly ? " · " + L("yalnız kalem") : "")")
                        .font(.caption).foregroundStyle(model.penOnly ? .orange : .secondary)
                }
                Spacer()
                Button { pinned.toggle(); KeyMapPanel.scheduleAutoHide() } label: {
                    Image(systemName: pinned ? "pin.fill" : "pin")
                }.buttonStyle(.plain).help(L(pinned ? "Açık kalsın (raptiyeli)" : "Birkaç saniye sonra kapansın"))
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(KeysPage.items3D.map(\.id), id: \.self) { id in
                        let b = container?.buttons[id]
                        row(title: KeysPage.title(id), wacom: b?.title, extra: b?.chord.flatMap { rule(for: $0) }.flatMap(ruleSummary), chord: b?.chord)
                    }
                    ForEach(tablet.dials, id: \.button) { d in
                        let modes = container?.dials[d.button] ?? (container?.dials.count == 1 ? container?.dials.values.first ?? [] : [])
                        ForEach(Array(modes.enumerated()), id: \.offset) { i, m in
                            row(title: "\(d.title) · \(i + 1)", wacom: m.title,
                                extra: m.increaseChord.flatMap { rule(for: $0) }.map { $0.tap.title }, chord: m.increaseChord)
                        }
                    }
                    if container == nil {
                        Text("Wacom atamaları henüz okunmadı. Pro Center'da ExpressKey sayfasını bir kez açın.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(12)
        .frame(minWidth: 280, minHeight: 200)
        .onChange(of: model.recentKeys.first?.id) { _, _ in KeyMapPanel.scheduleAutoHide() }
    }

    private func row(title: String, wacom: String?, extra: String?, chord: KeyChord?) -> some View {
        let lit = chord != nil && model.recentKeys.first.map { $0.chord == chord && Date().timeIntervalSince($0.time) < 1.5 } == true
        return HStack(alignment: .top, spacing: 8) {
            Text(L(title)).font(.caption).foregroundStyle(.secondary).frame(width: 110, alignment: .leading).lineLimit(1)
            VStack(alignment: .leading, spacing: 0) {
                Text(L(wacom ?? "—")).font(.callout.weight(.medium)).lineLimit(1)
                if let extra { Text(L(extra)).font(.caption).foregroundStyle(Color.accentColor).lineLimit(2) }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6).padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: 5).fill(lit ? Color.accentColor.opacity(0.35) : .clear))
    }

    /// Kural motoruyla aynı öncelik: uygulamaya özel kural, yoksa "tüm uygulamalar"; katmana özel olan önce.
    private func rule(for chord: KeyChord) -> TabletKeyRule? {
        let c = model.settings.tabletRules.filter { $0.trigger == chord && ($0.layer == nil || $0.layer == model.layer) }
            .sorted { ($0.layer != nil ? 0 : 1) < ($1.layer != nil ? 0 : 1) }
        return c.first { $0.appID == model.frontBundleID } ?? c.first { $0.appID == PenProfile.defaultID }
    }
}
