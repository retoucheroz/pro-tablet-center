import AppKit
import CompanionCore
import SwiftUI

/// Radyal menü durumu (görünüm bunu çizer).
final class RadialState: ObservableObject {
    @Published var stack: [RadialMenu] = []
    @Published var hovered: Int?
    @Published var hoverCenter = false
    var menu: RadialMenu? { stack.last }
}

/// Kalemin/imlecin bulunduğu yerde açılan, ön plandaki uygulamadan odağı almayan menü.
@MainActor
final class RadialMenuController {
    static let outer: CGFloat = 150, inner: CGFloat = 46, size: CGFloat = 400

    private weak var model: AppModel?
    private var panel: NSPanel?
    private let state = RadialState()
    private var monitors: [Any] = []
    private(set) var lastSelection: String?

    init(model: AppModel) { self.model = model }

    var isOpen: Bool { panel?.isVisible == true }

    func toggle(_ menu: RadialMenu) { isOpen ? close() : show(menu) }

    func show(_ menu: RadialMenu, at point: NSPoint = NSEvent.mouseLocation) {
        close()
        state.stack = [menu]; state.hovered = nil
        let p = makePanel()
        let s = Self.size
        var frame = NSRect(x: point.x - s / 2, y: point.y - s / 2, width: s, height: s)
        if let screen = NSScreen.screens.first(where: { NSMouseInRect(point, $0.frame, false) }) ?? NSScreen.main {
            let v = screen.visibleFrame
            frame.origin.x = min(max(frame.origin.x, v.minX), v.maxX - s)
            frame.origin.y = min(max(frame.origin.y, v.minY), v.maxY - s)
        }
        p.setFrame(frame, display: true)
        p.orderFrontRegardless()
        installMonitors()
    }

    func close() {
        panel?.orderOut(nil)
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
        state.stack = []; state.hovered = nil
    }

    // MARK: Seçim

    /// Görünüm koordinatında (merkez orijinli, y aşağı) imleç konumu.
    func pointerMoved(dx: CGFloat, dy: CGFloat) {
        let dist = (dx * dx + dy * dy).squareRoot()
        state.hoverCenter = dist < Self.inner
        if dist > Self.outer * 1.6 { state.hovered = nil; return }
        state.hovered = RadialGeometry.slice(dx: dx, dy: dy, count: state.menu?.items.count ?? 0, deadzone: Self.inner)
    }

    func pointerDown(dx: CGFloat, dy: CGFloat) {
        pointerMoved(dx: dx, dy: dy)
        if let i = state.hovered { select(i); return }
        if state.hoverCenter {
            if state.stack.count > 1 { state.stack.removeLast(); state.hovered = nil } else { close() }
            return
        }
        close()
    }

    func select(_ index: Int) {
        guard let menu = state.menu, menu.items.indices.contains(index) else { return }
        let item = menu.items[index]
        lastSelection = "\(menu.name) › \(item.label)"
        if case .radialMenu(let sub) = item.action, let m = model?.settings.menu(id: sub) {
            guard state.stack.count < 6, !state.stack.contains(where: { $0.id == m.id }) else { return }
            state.stack.append(m); state.hovered = nil
            return
        }
        close()
        // Panel kapandıktan hemen sonra; odak hiç değişmediği için eylem ön plandaki uygulamaya gider.
        let runner = model?.runner, label = "Radyal › \(item.label)"
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { runner?.run(item.action, label: label) }
        model?.flash(item.label)
    }

    // MARK: Pencere

    private func makePanel() -> NSPanel {
        if let panel { return panel }
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: Self.size, height: Self.size),
                        styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        p.isFloatingPanel = true
        p.level = .popUpMenu
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = false
        p.hidesOnDeactivate = false
        p.acceptsMouseMovedEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        let host = RadialContainerView(controller: self, state: state)
        p.contentView = host
        panel = p
        return p
    }

    private func installMonitors() {
        // Dışarı tıklama veya Esc menüyü kapatır (global izleyiciler olayı yutmaz).
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown], handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }) { monitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: { [weak self] e in
            if e.keyCode == 53 { MainActor.assumeIsolated { self?.close() } }
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] e in
            if e.keyCode == 53 { MainActor.assumeIsolated { self?.close() }; return nil }
            return e
        }) { monitors.append(m) }
    }
}

/// Olayları alan kap: SwiftUI çizimi altta, fare/kalem olayları burada (etkin olmayan pencerede de çalışır).
final class RadialContainerView: NSView {
    private weak var controller: RadialMenuController?

    init(controller: RadialMenuController, state: RadialState) {
        self.controller = controller
        super.init(frame: NSRect(x: 0, y: 0, width: RadialMenuController.size, height: RadialMenuController.size))
        let host = NSHostingView(rootView: RadialMenuView(state: state))
        host.frame = bounds
        host.autoresizingMask = [.width, .height]
        addSubview(host)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect, .mouseEnteredAndExited],
                                       owner: self, userInfo: nil))
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func delta(_ e: NSEvent) -> (CGFloat, CGFloat) {
        let p = convert(e.locationInWindow, from: nil)
        return (p.x - bounds.midX, p.y - bounds.midY)
    }
    override func mouseMoved(with e: NSEvent) { let d = delta(e); MainActor.assumeIsolated { controller?.pointerMoved(dx: d.0, dy: d.1) } }
    override func mouseDragged(with e: NSEvent) { mouseMoved(with: e) }
    override func mouseDown(with e: NSEvent) { let d = delta(e); MainActor.assumeIsolated { controller?.pointerDown(dx: d.0, dy: d.1) } }
    override func rightMouseDown(with e: NSEvent) { MainActor.assumeIsolated { controller?.close() } }
}

struct RadialMenuView: View {
    @ObservedObject var state: RadialState
    private let outer = RadialMenuController.outer, inner = RadialMenuController.inner

    var body: some View {
        GeometryReader { g in
            let c = CGPoint(x: g.size.width / 2, y: g.size.height / 2)
            let items = state.menu?.items ?? []
            ZStack {
                ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                    let a = RadialGeometry.centerAngle(index: i, count: items.count)
                    let w = 2 * Double.pi / Double(items.count)
                    let on = state.hovered == i
                    SectorShape(center: c, inner: inner + 3, outer: on ? outer + 10 : outer, start: a - w / 2 + 0.015, end: a + w / 2 - 0.015)
                        .fill(on ? Color.accentColor : Color(nsColor: .windowBackgroundColor).opacity(0.92))
                        .overlay(SectorShape(center: c, inner: inner + 3, outer: on ? outer + 10 : outer, start: a - w / 2 + 0.015, end: a + w / 2 - 0.015)
                            .stroke(Color.primary.opacity(0.12), lineWidth: 1))
                    let r = (inner + outer) / 2 + 6
                    VStack(spacing: 3) {
                        Image(systemName: item.symbol).font(.system(size: 20, weight: .medium))
                        Text(L(item.label)).font(.system(size: 11, weight: .semibold)).lineLimit(2).multilineTextAlignment(.center)
                            .frame(width: 84)
                        if case .radialMenu = item.action { Image(systemName: "chevron.right.circle").font(.system(size: 9)) }
                    }
                    .foregroundStyle(on ? Color.white : Color.primary)
                    .position(x: c.x + r * sin(a), y: c.y - r * cos(a))
                }
                Circle().fill(state.hoverCenter ? Color.accentColor.opacity(0.25) : Color(nsColor: .windowBackgroundColor))
                    .overlay(Circle().stroke(Color.primary.opacity(0.15)))
                    .frame(width: inner * 2 - 4, height: inner * 2 - 4).position(c)
                VStack(spacing: 2) {
                    Image(systemName: state.stack.count > 1 ? "chevron.backward" : "xmark").font(.system(size: 14, weight: .bold))
                    Text(L(state.menu?.name ?? "")).font(.system(size: 9)).lineLimit(1).frame(width: inner * 1.6)
                }.position(c).foregroundStyle(.secondary)
            }
            .shadow(color: .black.opacity(0.25), radius: 12)
        }
    }
}

struct SectorShape: Shape {
    let center: CGPoint, inner: CGFloat, outer: CGFloat, start: Double, end: Double
    func path(in rect: CGRect) -> Path {
        // Açı: tepeden saat yönünde. SwiftUI açısı: +x ekseninden saat yönünde (y aşağı) → a − 90°.
        let s = Angle(radians: start - .pi / 2), e = Angle(radians: end - .pi / 2)
        var p = Path()
        p.addArc(center: center, radius: outer, startAngle: s, endAngle: e, clockwise: false)
        p.addArc(center: center, radius: inner, startAngle: e, endAngle: s, clockwise: true)
        p.closeSubpath()
        return p
    }
}
