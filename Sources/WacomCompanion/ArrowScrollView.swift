import AppKit
import SwiftUI

/// Kalemle kullanım için kaydırma alanı.
/// macOS'un ince, kaybolan çubuğu kalemle zor yakalanıyor; onun yerine sağ kenarda her zaman görünen
/// kendi çubuğumuz var: üstte ve altta ok düğmeleri (tık: bir sayfa, basılı tut: sürekli),
/// arada kalemle sürüklenebilen geniş bir tutamak (izde bir yere tıklamak oraya atlar).
/// İçerik sığıyorsa çubuk hiç görünmez.
struct ArrowScrollView<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @StateObject private var handle = ScrollHandle()

    var body: some View {
        ScrollView {
            content()
                .background(ScrollFinder(handle: handle))
        }
        .scrollIndicators(.never)
        .overlay(alignment: .trailing) {
            if handle.overflows { bar }
        }
    }

    private var bar: some View {
        VStack(spacing: 3) {
            arrow("chevron.up", -1, enabled: handle.canUp)
            PenScrollTrack(handle: handle)
            arrow("chevron.down", 1, enabled: handle.canDown)
        }
        .frame(width: ScrollHandle.barWidth)
        .padding(.vertical, 4)
        .padding(.trailing, 2)
    }

    private func arrow(_ symbol: String, _ dir: CGFloat, enabled: Bool) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 9, weight: .heavy))
            .frame(width: ScrollHandle.barWidth, height: ScrollHandle.barWidth)
            .background(RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(enabled ? 0.22 : 0.07)))
            .foregroundStyle(enabled ? Color.white : Color.white.opacity(0.3))
            .contentShape(Rectangle())
            .onTapGesture { handle.page(dir) }
            .onLongPressGesture(minimumDuration: 0.35, pressing: { p in p ? handle.startRepeat(dir) : handle.stopRepeat() }, perform: {})
            .help(L(dir < 0 ? "Yukarı kaydır" : "Aşağı kaydır"))
            .accessibilityLabel(L(dir < 0 ? "Yukarı kaydır" : "Aşağı kaydır"))
            .accessibilityAddTraits(.isButton)
    }
}

/// Ok düğmeleri arasındaki iz ve tutamak.
private struct PenScrollTrack: View {
    @ObservedObject var handle: ScrollHandle
    @State private var grab: CGFloat?   // sürükleme başında imlecin tutamak içindeki yeri

    var body: some View {
        GeometryReader { g in
            let h = g.size.height
            let knob = max(28, h * handle.visibleFraction)
            let travel = max(1, h - knob)
            let y = travel * handle.position
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.06))
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.white.opacity(grab == nil ? 0.32 : 0.5))
                    .frame(height: knob)
                    .offset(y: y)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    if grab == nil {
                        let start = v.startLocation.y
                        // Tutamağın üstüne basıldıysa tuttuğu yerden sürükle; boş ize basıldıysa tutamağı ortala
                        grab = (start >= y && start <= y + knob) ? start - y : knob / 2
                    }
                    handle.scroll(to: (v.location.y - (grab ?? 0)) / travel)
                }
                .onEnded { _ in grab = nil })
        }
    }
}

@MainActor
final class ScrollHandle: ObservableObject {
    static let barWidth: CGFloat = 14
    @Published private(set) var canUp = false
    @Published private(set) var canDown = false
    @Published private(set) var overflows = false
    /// Görünen yükseklik / toplam yükseklik (0…1)
    @Published private(set) var visibleFraction: CGFloat = 1
    /// Kaydırma konumu (0 üst … 1 alt)
    @Published private(set) var position: CGFloat = 0
    private weak var scroll: NSScrollView?
    private var observers: [NSObjectProtocol] = []
    private var timer: Timer?

    func attach(_ sv: NSScrollView?) {
        guard let sv, sv !== scroll else { return }
        scroll = sv
        sv.hasVerticalScroller = false
        sv.contentView.postsBoundsChangedNotifications = true
        sv.documentView?.postsFrameChangedNotifications = true
        observers.forEach(NotificationCenter.default.removeObserver)
        let nc = NotificationCenter.default
        observers = [
            nc.addObserver(forName: NSView.boundsDidChangeNotification, object: sv.contentView, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.update() }
            },
            nc.addObserver(forName: NSView.frameDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.update() }
            },
        ]
        update()
    }

    private struct Geo { let clip: NSClipView; let minY: CGFloat; let maxY: CGFloat; let flipped: Bool }

    /// Kaydırılabilir aralık; SwiftUI üst/alt boşluk (contentInsets) koyabildiği için onu da hesaba katar.
    private func geo() -> Geo? {
        guard let sv = scroll, let doc = sv.documentView else { return nil }
        let clip = sv.contentView
        let ins = sv.contentInsets
        let minY = -ins.top
        let maxY = max(minY, doc.frame.height + ins.bottom - clip.bounds.height)
        return Geo(clip: clip, minY: minY, maxY: maxY, flipped: doc.isFlipped)
    }

    private func currentY(_ g: Geo) -> CGFloat {
        g.flipped ? g.clip.bounds.minY : (g.maxY + g.minY) - g.clip.bounds.minY
    }

    func update() {
        guard let g = geo(), let sv = scroll, let doc = sv.documentView else { return }
        let range = g.maxY - g.minY
        let pos = range > 1 ? min(max((currentY(g) - g.minY) / range, 0), 1) : 0
        let total = doc.frame.height + sv.contentInsets.top + sv.contentInsets.bottom
        let frac = total > 0 ? min(1, g.clip.bounds.height / total) : 1
        let o = range > 1, u = o && pos > 0.002, d = o && pos < 0.998
        if o != overflows { overflows = o }
        if u != canUp { canUp = u }
        if d != canDown { canDown = d }
        if abs(frac - visibleFraction) > 0.001 { visibleFraction = frac }
        if abs(pos - position) > 0.001 { position = pos }
    }

    private func set(_ y: CGFloat, _ g: Geo, animated: Bool) {
        guard let sv = scroll else { return }
        let y = min(max(y, g.minY), g.maxY)
        var o = g.clip.bounds.origin
        o.y = g.flipped ? y : (g.maxY + g.minY) - y
        if animated {
            NSAnimationContext.runAnimationGroup { c in
                c.duration = 0.22
                g.clip.animator().setBoundsOrigin(o)
            } completionHandler: { MainActor.assumeIsolated { sv.reflectScrolledClipView(g.clip); self.update() } }
        } else {
            g.clip.setBoundsOrigin(o); sv.reflectScrolledClipView(g.clip); update()
        }
    }

    /// dir: -1 yukarı, +1 aşağı
    func page(_ dir: CGFloat, fraction: CGFloat = 0.8, animated: Bool = true) {
        guard let g = geo() else { return }
        set(currentY(g) + g.clip.bounds.height * fraction * dir, g, animated: animated)
    }

    /// p: 0 üst … 1 alt
    func scroll(to p: CGFloat) {
        guard let g = geo() else { return }
        set(g.minY + (g.maxY - g.minY) * min(max(p, 0), 1), g, animated: false)
    }

    func startRepeat(_ dir: CGFloat) {
        stopRepeat()
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.page(dir, fraction: 0.06, animated: false) }
        }
    }

    func stopRepeat() { timer?.invalidate(); timer = nil }
}

/// İçeriğin arkasına konan görünmez görünüm: çevreleyen NSScrollView'u bulur.
private struct ScrollFinder: NSViewRepresentable {
    let handle: ScrollHandle
    func makeNSView(context: Context) -> NSView { Probe() }
    func updateNSView(_ v: NSView, context: Context) {
        DispatchQueue.main.async { MainActor.assumeIsolated { handle.attach(v.enclosingScrollView); handle.update() } }
    }
    private final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            postsFrameChangedNotifications = true
        }
    }
}
