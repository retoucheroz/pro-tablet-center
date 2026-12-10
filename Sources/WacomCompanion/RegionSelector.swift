import AppKit

/// Ekranda sürükleyerek dikdörtgen seçtirir (kalem veya fare). Esc ya da sağ tık iptal eder.
/// Sonuç CG global koordinatındadır (sol üst orijin), Wacom Smap ile aynı uzay.
@MainActor
final class RegionSelector {
    private var windows: [NSWindow] = []
    private var completion: ((CGRect?) -> Void)?
    private var keyMonitor: Any?

    var isActive: Bool { !windows.isEmpty }

    func begin(completion: @escaping (CGRect?) -> Void) {
        finish(nil)
        self.completion = completion
        for screen in NSScreen.screens {
            let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.level = .screenSaver
            w.isOpaque = false
            w.backgroundColor = .clear
            w.ignoresMouseEvents = false
            w.acceptsMouseMovedEvents = true
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            let v = RegionView(frame: NSRect(origin: .zero, size: screen.frame.size))
            v.onDone = { [weak self, weak v] rect in
                guard let self, let v, let win = v.window else { return }
                guard let rect else { self.finish(nil); return }
                // Pencere koordinatı → AppKit genel → CG genel (y aşağı, ana ekranın üstü 0).
                let g = win.convertToScreen(rect)
                let primaryTop = NSScreen.screens.first?.frame.maxY ?? g.maxY
                self.finish(CGRect(x: g.minX, y: primaryTop - g.maxY, width: g.width, height: g.height).integral)
            }
            w.contentView = v
            w.setFrame(screen.frame, display: true)
            w.makeKeyAndOrderFront(nil)
            windows.append(w)
        }
        NSApp.activate(ignoringOtherApps: true)
        NSCursor.crosshair.push()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            if e.keyCode == 53 { MainActor.assumeIsolated { self?.finish(nil) }; return nil }
            return e
        }
    }

    private func finish(_ r: CGRect?) {
        guard !windows.isEmpty || completion != nil else { return }
        windows.forEach { $0.orderOut(nil) }
        if !windows.isEmpty { NSCursor.pop() }
        windows = []
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        let c = completion; completion = nil
        c?(r)
    }
}

private final class RegionView: NSView {
    var onDone: ((NSRect?) -> Void)?
    private var start: NSPoint?
    private var current: NSPoint?

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    private var selection: NSRect? {
        guard let s = start, let c = current else { return nil }
        return NSRect(x: min(s.x, c.x), y: min(s.y, c.y), width: abs(s.x - c.x), height: abs(s.y - c.y))
    }

    override func mouseDown(with e: NSEvent) { start = convert(e.locationInWindow, from: nil); current = start; needsDisplay = true }
    override func mouseDragged(with e: NSEvent) { current = convert(e.locationInWindow, from: nil); needsDisplay = true }
    override func mouseUp(with e: NSEvent) {
        current = convert(e.locationInWindow, from: nil)
        let r = selection
        start = nil; current = nil; needsDisplay = true
        guard let r, r.width >= 80, r.height >= 80 else { return }   // çok küçük: yok say, yeniden seçilebilir
        onDone?(r)
    }
    override func rightMouseDown(with e: NSEvent) { onDone?(nil) }

    override func draw(_ dirty: NSRect) {
        NSColor.black.withAlphaComponent(0.35).setFill()
        bounds.fill()
        let hint = "Kalem alanı için bir bölge sürükleyin · Esc veya sağ tık: iptal" as NSString
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 15, weight: .semibold), .foregroundColor: NSColor.white]
        let sz = hint.size(withAttributes: attrs)
        hint.draw(at: NSPoint(x: bounds.midX - sz.width / 2, y: bounds.maxY - 80), withAttributes: attrs)
        guard let r = selection else { return }
        NSGraphicsContext.current?.compositingOperation = .copy
        NSColor.clear.setFill(); r.fill()
        NSGraphicsContext.current?.compositingOperation = .sourceOver
        NSColor.controlAccentColor.setStroke()
        let p = NSBezierPath(rect: r.insetBy(dx: 1, dy: 1)); p.lineWidth = 2; p.stroke()
        let label = "\(Int(r.width)) × \(Int(r.height))" as NSString
        label.draw(at: NSPoint(x: r.minX + 6, y: r.maxY + 6), withAttributes: attrs)
    }
}
