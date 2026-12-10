import AppKit
import CompanionCore

/// Wacom Center olmadan görseller: önce Wacom Center, sonra Companion'ın kendi kopyası, en son Companion'ın çizimi.
/// Çizimler TabletGeometry / PenSlot ölçüleriyle aynı koordinatları kullanır, böylece etiketler ve alanlar aynı yere düşer.
enum ArtworkSource {
    static var cacheDir: URL {
        SettingsStore.defaultURL.deletingLastPathComponent().appendingPathComponent("artwork", isDirectory: true)
    }

    /// Görsel ve nereden geldiği.
    static func load(_ name: String) -> (NSImage, String)? {
        let cached = cacheDir.appendingPathComponent(name + ".pdf")
        if let d = WacomArtwork.loadPDF(name), let img = NSImage(data: d) {
            // Wacom Center kaldırılırsa da kullanılabilsin diye yerel kopya (yalnız bu Mac'te)
            try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
            if (try? Data(contentsOf: cached)) != d { try? d.write(to: cached, options: .atomic) }
            return (img, "Wacom Center")
        }
        if let d = try? Data(contentsOf: cached), let img = NSImage(data: d) { return (img, "kopya") }
        switch name {
        case WacomArtwork.tablet: return (drawTablet(), "çizim")
        case WacomArtwork.pen: return (drawPen(), "çizim")
        default: return nil
        }
    }

    // MARK: Çizimler

    /// Intuos Pro M (1500 × 1500 tabanlı, üst-sol orijin).
    static func drawTablet() -> NSImage {
        NSImage(size: NSSize(width: 1500, height: 1500), flipped: true) { _ in
            let body = NSBezierPath(roundedRect: NSRect(x: 30, y: 245, width: 1440, height: 1030), xRadius: 34, yRadius: 34)
            NSColor(white: 0.10, alpha: 1).setFill(); body.fill()
            NSColor(white: 0.30, alpha: 1).setStroke(); body.lineWidth = 3; body.stroke()
            // Üst şerit (tuşlar ve kadranlar)
            let strip = NSBezierPath(roundedRect: NSRect(x: 30, y: 245, width: 1440, height: 150), xRadius: 34, yRadius: 34)
            NSColor(white: 0.14, alpha: 1).setFill(); strip.fill()
            let r = TabletGeometry.radius * 1500
            for p in [TabletGeometry.leftRing, TabletGeometry.rightRing] {
                let c = NSPoint(x: p.x * 1500, y: p.y * 1500)
                let ring = NSBezierPath(ovalIn: NSRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
                NSColor(white: 0.20, alpha: 1).setFill(); ring.fill()
                NSColor(white: 0.42, alpha: 1).setStroke(); ring.lineWidth = 3; ring.stroke()
                let inner = NSBezierPath(ovalIn: NSRect(x: c.x - r * 0.45, y: c.y - r * 0.45, width: r * 0.9, height: r * 0.9))
                NSColor(white: 0.30, alpha: 1).setStroke(); inner.lineWidth = 2; inner.stroke()
                for a in stride(from: 0.0, to: 360.0, by: 90.0) {   // dört yön tuşunun ayrımları
                    let t = (a + 45) * .pi / 180
                    let l = NSBezierPath()
                    l.move(to: NSPoint(x: c.x + cos(t) * r * 0.5, y: c.y + sin(t) * r * 0.5))
                    l.line(to: NSPoint(x: c.x + cos(t) * r * 0.95, y: c.y + sin(t) * r * 0.95))
                    l.lineWidth = 2; l.stroke()
                }
            }
            for p in [TabletGeometry.leftDial, TabletGeometry.rightDial] {
                let c = NSPoint(x: p.x * 1500, y: p.y * 1500)
                let d = NSBezierPath(ovalIn: NSRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
                NSGradient(starting: NSColor(white: 0.32, alpha: 1), ending: NSColor(white: 0.16, alpha: 1))?.draw(in: d, angle: -90)
                NSColor(white: 0.45, alpha: 1).setStroke(); d.lineWidth = 3; d.stroke()
            }
            // Çizim yüzeyi
            let s = TabletGeometry.surface
            let surf = NSRect(x: s.minX * 1500, y: s.minY * 1500, width: s.width * 1500, height: s.height * 1500)
            NSColor(white: 0.13, alpha: 1).setFill(); NSBezierPath(rect: surf).fill()
            NSColor(white: 0.40, alpha: 1).setStroke()
            for (x, y, dx, dy) in [(surf.minX, surf.minY, 1.0, 1.0), (surf.maxX, surf.minY, -1.0, 1.0),
                                   (surf.minX, surf.maxY, 1.0, -1.0), (surf.maxX, surf.maxY, -1.0, -1.0)] {
                let m = NSBezierPath()   // köşe işaretleri
                m.move(to: NSPoint(x: x + dx * 40, y: y)); m.line(to: NSPoint(x: x, y: y)); m.line(to: NSPoint(x: x, y: y + dy * 40))
                m.lineWidth = 4; m.stroke()
            }
            return true
        }
    }

    /// Pro Pen 3 (250 × 1024 tabanlı; düğme satırları 633 / 709 / 784, uç 972).
    static func drawPen() -> NSImage {
        NSImage(size: NSSize(width: 250, height: 1024), flipped: true) { _ in
            let cx = 125.0, w = 46.0
            let barrel = NSBezierPath(roundedRect: NSRect(x: cx - w / 2, y: 40, width: w, height: 880), xRadius: 22, yRadius: 22)
            NSGradient(colors: [NSColor(white: 0.08, alpha: 1), NSColor(white: 0.26, alpha: 1), NSColor(white: 0.08, alpha: 1)])?
                .draw(in: barrel, angle: 0)
            let grip = NSBezierPath(roundedRect: NSRect(x: cx - w / 2 - 1, y: 560, width: w + 2, height: 300), xRadius: 20, yRadius: 20)
            NSColor(white: 0.17, alpha: 1).setFill(); grip.fill()
            let cone = NSBezierPath()
            cone.move(to: NSPoint(x: cx - w / 2 + 4, y: 905)); cone.line(to: NSPoint(x: cx + w / 2 - 4, y: 905))
            cone.line(to: NSPoint(x: cx + 4, y: 962)); cone.line(to: NSPoint(x: cx - 4, y: 962)); cone.close()
            NSColor(white: 0.12, alpha: 1).setFill(); cone.fill()
            let nib = NSBezierPath(rect: NSRect(x: cx - 1.5, y: 962, width: 3, height: 16))
            NSColor(white: 0.55, alpha: 1).setFill(); nib.fill()
            for row in [633.0, 709.0, 784.0] {
                let b = NSBezierPath(roundedRect: NSRect(x: cx + w / 2 - 12, y: row - 26, width: 10, height: 52), xRadius: 5, yRadius: 5)
                NSColor(white: 0.34, alpha: 1).setFill(); b.fill()
            }
            return true
        }
    }
}
