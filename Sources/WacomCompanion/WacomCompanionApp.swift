import AppKit
import SceneKit
import SwiftUI

@main
struct WacomCompanionApp: App {
    @StateObject private var model = AppModel()

    init() {
        // Kaydırma çubukları uygulamada hep görünsün: kalemde tekerlek yok, kaybolan çubuk yakalanamıyor
        UserDefaults.standard.register(defaults: ["AppleShowScrollBars": "Always"])
    }

    var body: some Scene {
        MenuBarExtra {
            MenuPanel().environmentObject(model)
        } label: {
            MenuBarIcon().environmentObject(model)
        }
        .menuBarExtraStyle(.window)

        Window("Pro Tablet Center Ayarları", id: "settings") {
            DeviceSettingsView().environmentObject(model)
        }
        .windowResizability(.contentMinSize)
    }
}

/// Menü çubuğu simgesi. Uygulama açılışında her zaman oluşturulduğu için `--open-settings` burada işlenir.
struct MenuBarIcon: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @ObservedObject private var status = TabletStatus.shared
    var body: some View {
        Image(nsImage: Self.icon(pen: model.settings.pipelineEnabled && model.stats.tapActive ? "pencil.tip.crop.circle.fill" : "pencil.tip.crop.circle",
                                 battery: status.link == .none ? nil : status.batterySymbol))
            .task {
                TabletStatus.shared.start()
                LeftHandedCursor.applyAtLaunch()
                // Menü çubuğu simgesine çift tıklayınca ana pencereyi aç (tek tıklama hızlı paneli açar).
                StatusItemDoubleClick.install { openWindow(id: "settings"); NSApp.activate(ignoringOtherApps: true) }
                if CommandLine.arguments.contains("--pen-viewer") { model.showPenViewer() }
                if CommandLine.arguments.contains("--open-settings") {
                    openWindow(id: "settings"); NSApp.activate(ignoringOtherApps: true)
                }
                // Görsel kontrol için: pencereyi PNG'ye yazar ve çıkar (ekran kaydı izni gerekmez).
                let a = CommandLine.arguments
                if let i = a.firstIndex(of: "--snapshot"), a.count > i + 1 {
                    try? await Task.sleep(for: .seconds(4))
                    if let w = (CommandLine.arguments.contains("--pen-viewer") ? NSApp.windows.first(where: { $0.title == "Canlı kalem (3D)" }) : nil)
                        ?? NSApp.windows.first(where: { $0.isVisible && $0.frame.width > 600 }), let v = w.contentView,
                       let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                        v.cacheDisplay(in: v.bounds, to: rep)
                        // SceneKit görünümleri cacheDisplay'de boş kalır; kendi anlık görüntüleri üstüne çizilir
                        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
                            NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = ctx
                            func walk(_ x: NSView) {
                                // Gizli sekmelerin (saydamlığı 0) 3D görünümleri çizilmez
                                func visible(_ v: NSView) -> Bool {
                                    var c: NSView? = v
                                    while let n = c { if n.isHidden || n.alphaValue < 0.01 || (n.layer?.opacity ?? 1) < 0.01 { return false }; c = n.superview }
                                    return true
                                }
                                if let sv = x as? SCNView, !CommandLine.arguments.contains("--no3d"), visible(sv) {
                                    let f = sv.convert(sv.bounds, to: v)
                                    let r = v.isFlipped ? NSRect(x: f.minX, y: v.bounds.height - f.maxY, width: f.width, height: f.height) : f
                                    // Saydam arka planla çizilir ki 3D'nin yanındaki SwiftUI etiketleri görünür kalsın
                                    let bg = sv.backgroundColor; sv.backgroundColor = .clear
                                    sv.snapshot().draw(in: r, from: .zero, operation: .sourceOver, fraction: 1)
                                    sv.backgroundColor = bg
                                }
                                x.subviews.forEach(walk)
                            }
                            walk(v)
                            NSGraphicsContext.restoreGraphicsState()
                        }
                        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: a[i + 1]))
                    }
                    NSApp.terminate(nil)
                }
            }
    }
}

extension MenuBarIcon {
    /// Kalem simgesi + pil seviyesi tek bir şablon görüntüde (menü çubuğu yalnız bir görüntü gösterir).
    static func icon(pen: String, battery: String?) -> NSImage {
        let cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
        let p = NSImage(systemSymbolName: pen, accessibilityDescription: "Pro Tablet Center")?.withSymbolConfiguration(cfg)
        let b = battery.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: "Tablet pili")?.withSymbolConfiguration(cfg) }
        let ps = p?.size ?? NSSize(width: 16, height: 16)
        // Pil dikey çizilir (ucu yukarıda): yatay simge 90° döndürülür, genişlik/yükseklik yer değiştirir
        let raw = b?.size ?? .zero
        let k = raw.width > 0 ? min(1, (ps.height + 1) / raw.width) : 1      // menü çubuğuna sığsın
        let bs0 = NSSize(width: raw.width * k, height: raw.height * k)
        let bs = NSSize(width: bs0.height, height: bs0.width)
        let h = max(ps.height, bs.height), w = ps.width + (b == nil ? 0 : bs.width + 2)
        let img = NSImage(size: NSSize(width: w, height: h), flipped: false) { _ in
            p?.draw(in: NSRect(x: 0, y: (h - ps.height) / 2, width: ps.width, height: ps.height))
            if let b {
                let cx = ps.width + 2 + bs.width / 2, cy = h / 2
                let t = NSAffineTransform()
                t.translateX(by: cx, yBy: cy); t.rotate(byDegrees: 90); t.concat()
                b.draw(in: NSRect(x: -bs0.width / 2, y: -bs0.height / 2, width: bs0.width, height: bs0.height))
            }
            return true
        }
        img.isTemplate = true
        return img
    }
}

@MainActor
enum StatusItemDoubleClick {
    private static var monitor: Any?
    static func install(_ open: @escaping () -> Void) {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { e in
            if e.clickCount == 2, let w = e.window, String(describing: type(of: w)).contains("StatusBar") {
                // Hızlı paneli kapat, ana pencereyi aç
                for p in NSApp.windows where p.isVisible && String(describing: type(of: p)).contains("MenuBarExtra") { p.orderOut(nil) }
                DispatchQueue.main.async { open() }
                return nil
            }
            return e
        }
    }
}
