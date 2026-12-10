// Test penceresi: uygulamanın gerçekten aldığı NSEvent basıncını kaydeder.
// Kullanım: PressureCheck.app --log <dosya> --seconds <n>
// Her satır: "<olay zaman damgası (sn, açılıştan beri)> <basınç>". Companion örnekleriyle zaman damgasından eşleştirilir.
import AppKit

final class Canvas: NSView {
    var points: [(NSPoint, Double)] = []
    var log: [String] = []
    var last = 0.0
    override var acceptsFirstResponder: Bool { true }
    override func mouseDown(with e: NSEvent) { record(e) }
    override func mouseDragged(with e: NSEvent) { record(e) }
    override func mouseUp(with e: NSEvent) { points.append((.zero, -1)); needsDisplay = true }
    var keys = 0
    override func keyDown(with e: NSEvent) {
        keys += 1
        log.append(String(format: "K %.9f %d %d %@", e.timestamp, e.keyCode, e.isARepeat ? 1 : 0, e.characters ?? ""))
        needsDisplay = true
    }
    private func record(_ e: NSEvent) {
        guard e.subtype == .tabletPoint else { return }
        last = Double(e.pressure)
        log.append(String(format: "%.9f %.6f", e.timestamp, e.pressure))
        points.append((convert(e.locationInWindow, from: nil), last))
        needsDisplay = true
    }
    override func draw(_ r: NSRect) {
        NSColor.textBackgroundColor.setFill(); r.fill()
        var prev: NSPoint?
        for (p, pr) in points {
            if pr < 0 { prev = nil; continue }
            if let a = prev {
                let path = NSBezierPath(); path.move(to: a); path.line(to: p)
                path.lineWidth = 1 + pr * 14; path.lineCapStyle = .round
                NSColor.labelColor.setStroke(); path.stroke()
            }
            prev = p
        }
        let s = String(format: "Burada çizin — basınç: %.3f   · alınan tuş: %d", last, keys)
        s.draw(at: NSPoint(x: 16, y: bounds.height - 30), withAttributes: [.font: NSFont.systemFont(ofSize: 15), .foregroundColor: NSColor.labelColor])
    }
}

let args = CommandLine.arguments
let logPath = args.firstIndex(of: "--log").map { args[$0 + 1] } ?? NSTemporaryDirectory() + "pressurecheck.txt"
let seconds = args.firstIndex(of: "--seconds").flatMap { Double(args[$0 + 1]) } ?? 30

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 560), styleMask: [.titled, .closable], backing: .buffered, defer: false)
win.title = "Wacom Companion — Basınç Testi"
let canvas = Canvas(frame: win.contentView!.bounds)
canvas.autoresizingMask = [.width, .height]
win.contentView = canvas
win.center(); win.makeKeyAndOrderFront(nil); win.makeFirstResponder(canvas)
app.activate(ignoringOtherApps: true)
DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
    try? canvas.log.joined(separator: "\n").write(toFile: logPath, atomically: true, encoding: .utf8)
    app.terminate(nil)
}
app.run()
