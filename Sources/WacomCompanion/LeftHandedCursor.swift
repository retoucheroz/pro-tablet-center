import AppKit
import SwiftUI

/// Solak kullanıcılar için aynalanmış (sağa bakan) sistem oku.
/// macOS'ta herkese açık bir API yok; WindowServer'ın özel `CGSRegisterCursorWithImages` çağrısıyla
/// sistemin "Arrow" imleci değiştirilir. Çıkışta (logout) macOS kendi okuna döner; Companion açılışta yeniden uygular.
/// Kaldırma API'si güvenilir çalışmadığı için kapatırken saklanan orijinal ok yeniden kaydedilir.
@MainActor
enum LeftHandedCursor {
    static let key = "leftHandedCursor"

    private typealias MainConn = @convention(c) () -> Int32
    private typealias Register = @convention(c) (Int32, UnsafePointer<CChar>, Bool, Bool, CGSize, CGPoint, Int, CGFloat, CFArray, UnsafeMutablePointer<Int32>) -> Int32

    /// Sistemin orijinal (sola bakan) oku: açılışta okunur; ok zaten aynalıysa geri çevrilerek elde edilir.
    private static var pristine: (images: [CGImage], size: CGSize, hot: CGPoint)?
    private(set) static var mirrored = false

    static var enabled: Bool { UserDefaults.standard.bool(forKey: key) }

    /// Açılışta çağrılır: ayar açıksa uygular; kapalıysa ama ok aynalı kaldıysa (önceki oturum) düzeltir.
    static func applyAtLaunch() {
        capture()
        set(enabled, force: true)
        // Companion kapanınca sistem oku normale döner (ayar saklı kalır, açılışta yeniden uygulanır).
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { restoreWithoutSaving() }
        }
    }

    private static func restoreWithoutSaving() {
        guard mirrored, let p = pristine else { return }
        if register(images: p.images, size: p.size, hot: p.hot) { mirrored = false }
    }

    static func set(_ on: Bool, force: Bool = false) {
        UserDefaults.standard.set(on, forKey: key)
        guard force || on != mirrored, let p = pristine else { return }
        let images = on ? p.images.compactMap(flip) : p.images
        let hot = on ? CGPoint(x: p.size.width - p.hot.x, y: p.hot.y) : p.hot
        if register(images: images, size: p.size, hot: hot) { mirrored = on }
    }

    private static func capture() {
        guard pristine == nil else { return }
        let a = NSCursor.arrow
        let size = a.image.size
        guard size.width > 0 else { return }
        let reps = [1, 2].compactMap { scale -> CGImage? in
            var r = NSRect(x: 0, y: 0, width: size.width * CGFloat(scale), height: size.height * CGFloat(scale))
            return a.image.cgImage(forProposedRect: &r, context: nil, hints: [.ctm: AffineTransform(scale: CGFloat(scale))])
        }
        let best = reps.max { $0.width < $1.width }.map { [$0] } ?? []
        guard !best.isEmpty else { return }
        // Normal ok sol tarafı gösterir (sıcak nokta solda). Sağdaysa önceki oturumdan aynalı kalmıştır.
        if a.hotSpot.x > size.width / 2 {
            pristine = (best.compactMap(flip), size, CGPoint(x: size.width - a.hotSpot.x, y: a.hotSpot.y))
            mirrored = true
        } else {
            pristine = (best, size, a.hotSpot)
        }
    }

    private static func flip(_ img: CGImage) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: CGFloat(img.width), y: 0); ctx.scaleBy(x: -1, y: 1)
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        return ctx.makeImage()
    }

    private static func register(images: [CGImage], size: CGSize, hot: CGPoint) -> Bool {
        let h = dlopen(nil, RTLD_NOW)
        guard let c = dlsym(h, "CGSMainConnectionID"), let r = dlsym(h, "CGSRegisterCursorWithImages") else { return false }
        let conn = unsafeBitCast(c, to: MainConn.self)()
        let reg = unsafeBitCast(r, to: Register.self)
        var seed: Int32 = 0
        let err = reg(conn, "com.apple.coregraphics.Arrow", true, true, size, hot, 1, 0, images as CFArray, &seed)
        if err == 0 { NSCursor.arrow.set() }
        return err == 0
    }
}

/// Ayar satırı: "Solak imleci" (sağa bakan ok).
struct LeftHandedCursorToggle: View {
    @AppStorage(LeftHandedCursor.key) private var on = false
    var body: some View {
        Toggle(isOn: Binding(get: { on }, set: { on = $0; LeftHandedCursor.set($0) })) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Solak imleci")
                Text("Fare oku sola değil sağa bakar. Tüm uygulamalarda geçerlidir; kapatınca normal oka döner.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .toggleStyle(.switch)
    }
}
