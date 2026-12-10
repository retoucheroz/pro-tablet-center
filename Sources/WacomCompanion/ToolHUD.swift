import AppKit
import SwiftUI

/// İmlecin yanında kısa süre görünen gösterge (ör. kadranla seçilen araç). Tıklamaları geçirir, odak almaz.
@MainActor
enum ToolHUD {
    private static var panel: NSPanel?
    private static var hide: DispatchWorkItem?

    static func show(_ title: String, detail: String? = nil) {
        let p = panel ?? make()
        panel = p
        let host = NSHostingView(rootView: HUDView(title: title, detail: detail))
        host.frame.size = host.fittingSize
        p.contentView = host
        p.setContentSize(host.fittingSize)
        let m = NSEvent.mouseLocation
        p.setFrameOrigin(NSPoint(x: m.x + 18, y: m.y - host.fittingSize.height - 18))
        p.alphaValue = 1
        p.orderFrontRegardless()
        hide?.cancel()
        let w = DispatchWorkItem { NSAnimationContext.runAnimationGroup { $0.duration = 0.25; p.animator().alphaValue = 0 } }
        hide = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9, execute: w)
    }

    private static func make() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        p.level = .statusBar; p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true
        p.ignoresMouseEvents = true; p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        return p
    }

    private struct HUDView: View {
        let title: String
        let detail: String?
        var body: some View {
            VStack(alignment: .leading, spacing: 1) {
                Text(L(title)).font(.system(size: 15, weight: .semibold))
                if let d = detail { Text(L(d)).font(.system(size: 11)).foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 9))
            .environment(\.colorScheme, .dark)
        }
    }
}
