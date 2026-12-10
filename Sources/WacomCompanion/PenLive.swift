import AppKit
import CompanionCore
import SceneKit
import SwiftUI

// MARK: Canlı kalem durumu (tap iş parçacığından gelir, ana iş parçacığında 30 Hz yayınlanır)

@MainActor
final class PenLiveState: ObservableObject {
    static let shared = PenLiveState()
    @Published private(set) var frame: PenFrame?
    @Published private(set) var inProximity = false
    nonisolated private let lock = NSLock()
    nonisolated(unsafe) private var latest: PenFrame?
    nonisolated(unsafe) private var lastSeen = Date.distantPast
    private var timer: Timer?

    init() {
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.publish() }
        }
    }

    nonisolated func ingest(_ f: PenFrame) {
        guard !f.synthetic else { return }
        lock.lock(); latest = f; lastSeen = Date(); lock.unlock()
    }

    private func publish() {
        lock.lock(); let f = latest; let seen = lastSeen; latest = nil; lock.unlock()
        if let f { frame = f }
        let near = Date().timeIntervalSince(seen) < 0.6
        if near != inProximity { inProximity = near }
    }
}

// MARK: Eğim eylemleri (Wacom'da yok)

/// Kalem havadayken (ya da isteğe göre çizerken) belirgin biçimde bir yöne eğilip kısa süre tutulunca eylem çalıştırır.
/// Ayrıca isteğe bağlı "eğimle gölgeleme": eğim arttıkça çıkış basıncını artırır (eğim desteklemeyen uygulamalarda kurşun kalem yan yüzü etkisi).
@MainActor
final class TiltActions: ObservableObject {
    static let shared = TiltActions()

    enum Direction: String, Codable, CaseIterable, Identifiable {
        case left, right, away, toward
        var id: String { rawValue }
        var title: String {
            switch self {
            case .left: return "Sola eğ"
            case .right: return "Sağa eğ"
            case .away: return "İleri (tablet üstüne doğru) eğ"
            case .toward: return "Geri (kendine doğru) eğ"
            }
        }
    }

    struct Settings: Codable, Equatable {
        var enabled = false
        /// 0…1 (macOS eğim değeri; 1 ≈ 60°)
        var threshold = 0.55
        var holdSeconds = 0.35
        var onlyHovering = true
        var actions: [String: TabletAction] = [:]
        var shadingBoost = 0.0   // 0 = kapalı, 1 = en güçlü
    }

    @Published var settings: Settings { didSet { save(); applyBoost() } }
    @Published private(set) var lastFired: String?
    var runner: ActionRunner?
    weak var pipeline: EventPipeline?

    private let url = SettingsStore.defaultURL.deletingLastPathComponent().appendingPathComponent("tilt-actions.json")
    nonisolated private let lock = NSLock()
    nonisolated(unsafe) private var cache = Settings()
    nonisolated(unsafe) private var current: Direction?
    nonisolated(unsafe) private var since = 0.0
    nonisolated(unsafe) private var fired = false

    init() {
        let s = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Settings.self, from: $0) } ?? Settings()
        settings = s; cache = s
    }

    private func save() {
        lock.lock(); cache = settings; lock.unlock()
        try? JSONEncoder().encode(settings).write(to: url, options: .atomic)
    }

    func applyBoost() { pipeline?.tiltShadingBoost = settings.enabled ? settings.shadingBoost : 0 }

    nonisolated func ingest(_ f: PenFrame) {
        guard !f.synthetic else { return }
        lock.lock()
        let s = cache
        guard s.enabled, !s.actions.isEmpty, !(s.onlyHovering && f.down) else { current = nil; fired = false; lock.unlock(); return }
        var dir: Direction?
        if abs(f.tiltX) >= abs(f.tiltY) {
            if f.tiltX <= -s.threshold { dir = .left } else if f.tiltX >= s.threshold { dir = .right }
        } else {
            if f.tiltY >= s.threshold { dir = .away } else if f.tiltY <= -s.threshold { dir = .toward }
        }
        var fire: (Direction, TabletAction)?
        if dir != current { current = dir; since = f.time; fired = false }
        else if let d = dir, !fired, f.time - since >= s.holdSeconds, let a = s.actions[d.rawValue] { fired = true; fire = (d, a) }
        lock.unlock()
        if let (d, a) = fire {
            DispatchQueue.main.async {
                self.runner?.run(a, label: "Eğim › \(d.title)")
                self.lastFired = "\(d.title) → \(a.title)"
                NSSound(named: "Tink")?.play()
            }
        }
    }
}

// MARK: 3D modeller

enum Models3D {
    /// Uygulama paketinde (Resources/Models3D) ya da geliştirme klasöründe (Models3D/).
    static func url(_ name: String) -> URL? {
        if let u = Bundle.main.url(forResource: name, withExtension: "usdz", subdirectory: "Models3D") { return u }
        let dev = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Models3D/\(name).usdz")
        return FileManager.default.fileExists(atPath: dev.path) ? dev : nil
    }

    /// Gösterilen tablet ve kalem (DeviceIdentity yazar; ana iş parçacığı)
    nonisolated(unsafe) static var current: (tablet: TabletSpec, pen: PenSpec) = (DeviceCatalog.defaultTablet, DeviceCatalog.defaultPen)

    /// Model yoksa basit yer tutucu (gerçek boyutlara yakın, aynı düğüm adlarıyla).
    static func tablet(_ spec: TabletSpec = current.tablet) -> SCNNode {
        if let u = url(spec.asset), let s = try? SCNScene(url: u) {
            let root = SCNNode()
            for c in s.rootNode.childNodes { root.addChildNode(c) }
            return root
        }
        if spec.asset != "ptk670" {
            // Bu modelin dosyası yok: tanımdaki ölçülerle düz gövde ve etkin alan
            let root = SCNNode(); root.name = "Tablet"
            let mm: CGFloat = 0.001
            let body = SCNNode(geometry: SCNBox(width: spec.size.w * mm, height: spec.size.t * mm, length: spec.size.d * mm, chamferRadius: 0.004))
            body.name = "Body"; body.geometry?.firstMaterial?.diffuse.contents = NSColor(white: 0.08, alpha: 1)
            root.addChildNode(body)
            let area = SCNNode(geometry: SCNBox(width: spec.activeArea.w * mm, height: 0.0005, length: spec.activeArea.h * mm, chamferRadius: 0))
            area.name = "ActiveArea"; area.position = SCNVector3(0, spec.size.t * mm / 2, 0)
            area.geometry?.firstMaterial?.diffuse.contents = NSColor(white: 0.12, alpha: 1)
            root.addChildNode(area)
            return root
        }
        let root = SCNNode(); root.name = "Tablet"
        let body = SCNNode(geometry: SCNBox(width: 0.338, height: 0.008, length: 0.219, chamferRadius: 0.006)); body.name = "Body"
        body.geometry?.firstMaterial?.diffuse.contents = NSColor(white: 0.08, alpha: 1)
        root.addChildNode(body)
        let area = SCNNode(geometry: SCNBox(width: 0.300, height: 0.0005, length: 0.165, chamferRadius: 0)); area.name = "ActiveArea"
        area.position = SCNVector3(0, 0.0042, 0.02); area.geometry?.firstMaterial?.diffuse.contents = NSColor(white: 0.12, alpha: 1)
        root.addChildNode(area)
        let z: CGFloat = -0.083, r: CGFloat = 0.014
        for (name, x) in [("LeftRing", -0.078), ("RightRing", 0.078)] {
            for (part, dx, dz) in [("Top", 0.0, -1.0), ("Right", 1.0, 0.0), ("Bottom", 0.0, 1.0), ("Left", -1.0, 0.0)] {
                let n = SCNNode(geometry: SCNBox(width: 0.008, height: 0.002, length: 0.008, chamferRadius: 0.002))
                n.name = "\(name)_\(part)"; n.position = SCNVector3(CGFloat(x) + CGFloat(dx) * r * 0.7, 0.005, z + CGFloat(dz) * r * 0.7)
                root.addChildNode(n)
            }
            let c = SCNNode(geometry: SCNCylinder(radius: 0.005, height: 0.002)); c.name = "\(name)_Center"
            c.position = SCNVector3(CGFloat(x), 0.005, z); root.addChildNode(c)
        }
        for (name, x) in [("LeftDial", -0.047), ("RightDial", 0.047)] {
            let d = SCNNode(geometry: SCNCylinder(radius: r, height: 0.004)); d.name = name
            d.position = SCNVector3(CGFloat(x), 0.006, z); root.addChildNode(d)
        }
        return root
    }

    static func pen(_ spec: PenSpec = current.pen) -> SCNNode {
        if let u = url(spec.asset) ?? url("propen3"), let s = try? SCNScene(url: u) {
            let root = SCNNode()
            for c in s.rootNode.childNodes { root.addChildNode(c) }
            return root
        }
        let root = SCNNode(); root.name = "Pen"
        let body = SCNNode(geometry: SCNCylinder(radius: 0.0055, height: 0.15)); body.name = "Pen_Body"
        body.position = SCNVector3(0, 0.087, 0); body.geometry?.firstMaterial?.diffuse.contents = NSColor(white: 0.1, alpha: 1)
        root.addChildNode(body)
        let tip = SCNNode(geometry: SCNCone(topRadius: 0.0055, bottomRadius: 0.0006, height: 0.012)); tip.name = "Pen_Tip"
        tip.position = SCNVector3(0, 0.006, 0); root.addChildNode(tip)
        for (n, y) in [("Pen_Third", 0.045), ("Pen_Lower", 0.055), ("Pen_Upper", 0.065)] {
            let b = SCNNode(geometry: SCNBox(width: 0.002, height: 0.007, length: 0.003, chamferRadius: 0.001)); b.name = n
            b.position = SCNVector3(0.0056, CGFloat(y), 0); root.addChildNode(b)
        }
        return root
    }

    /// Masa: tablet + önünde yatay yatan kalem (yan tuşları yukarıda, ucu sağda).
    /// Hepsi yukarıdan görüldüğü için tablet tuşu da kalem tuşu da aynı kamerayla yakınlaşır.
    static func desk() -> SCNNode {
        let root = SCNNode(); root.name = "Desk"
        let tab = tablet(); root.addChildNode(tab)
        let inner = SCNNode(); inner.addChildNode(pen())
        inner.eulerAngles = SCNVector3(0, 0, CGFloat.pi / 2)      // tuşlar (+X) yukarı, uç (−Y) +X'e
        let outer = SCNNode(); outer.name = "PenOnDesk"; outer.addChildNode(inner)
        root.addChildNode(outer)
        let (ta, tb) = geometryBounds(tab, in: root), (pa, pb) = geometryBounds(outer, in: root)
        // Kalem tabletin önünde (kullanıcı tarafında) yatay durur; ucu sağda, yan tuşlar yukarıda
        let gap = (tb.z - ta.z) * 0.12
        outer.position = SCNVector3((ta.x + tb.x) / 2 - (pa.x + pb.x) / 2, ta.y - pa.y, tb.z + gap - pa.z)
        return root
    }

    /// Yalnız görünen geometrilerin `ref` uzayındaki kutusu (yüklenen modeldeki ışık/kamera düğümleri hariç).
    static func geometryBounds(_ node: SCNNode, in ref: SCNNode) -> (SCNVector3, SCNVector3) {
        var lo = SCNVector3(CGFloat.greatestFiniteMagnitude, .greatestFiniteMagnitude, .greatestFiniteMagnitude)
        var hi = SCNVector3(-CGFloat.greatestFiniteMagnitude, -.greatestFiniteMagnitude, -.greatestFiniteMagnitude)
        node.enumerateHierarchy { n, _ in
            guard n.geometry != nil, !n.isHidden else { return }
            let (a, b) = n.boundingBox
            for x in [a.x, b.x] { for y in [a.y, b.y] { for z in [a.z, b.z] {
                let p = n.convertPosition(SCNVector3(x, y, z), to: ref)
                lo = SCNVector3(min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z))
                hi = SCNVector3(max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z))
            } } }
        }
        return lo.x > hi.x ? node.boundingBox : (lo, hi)
    }

    /// Wacom tuş adı → 3D düğüm adı. Tablet parçaları gösterilen modelin tanımından (PTK-670 halkası: 1 üst, 2 sağ,
    /// 5 orta; sol halkada 3 sol, 4 alt; sağ halkada 3 alt, 4 sol); kalemde yalnız o kalemde olan düğmeler.
    static func node(forButton name: String) -> String? {
        if let c = current.tablet.control(button: name) { return c.node }
        if name == "Tip" || current.pen.buttons.contains(name) { return "Pen_" + name }
        return nil
    }

    /// Stüdyo ışığı: dikey degrade ortam (yansımalar) + yönlü ışıklar. Kalemde arkadan iki kenar ışığı siyah gövdeyi koyu fondan ayırır.
    static func lights(into scene: SCNScene, pen: Bool = false) {
        let env = NSImage(size: NSSize(width: 512, height: 256), flipped: false) { r in
            NSGradient(colors: [NSColor(white: pen ? 0.08 : 0.05, alpha: 1), NSColor(white: pen ? 0.42 : 0.35, alpha: 1),
                                NSColor(white: pen ? 1 : 0.9, alpha: 1)])!.draw(in: r, angle: 90)
            return true
        }
        scene.lightingEnvironment.contents = env
        scene.lightingEnvironment.intensity = pen ? 1.3 : 1.0
        func light(_ i: CGFloat, _ pos: SCNVector3, temp: CGFloat = 6500, shadow: Bool = false) -> SCNNode {
            let l = SCNLight(); l.type = .directional; l.intensity = i; l.temperature = temp
            if shadow { l.castsShadow = true; l.shadowRadius = 4; l.shadowSampleCount = 8; l.shadowMode = .deferred }
            let n = SCNNode(); n.light = l; n.position = pos; n.look(at: SCNVector3Zero); return n
        }
        if pen {
            scene.rootNode.addChildNode(light(750, SCNVector3(1, 0.6, 0.7)))                  // ana (kamera tarafı)
            scene.rootNode.addChildNode(light(900, SCNVector3(-1, 0.3, -0.6), temp: 7000))     // arka kenar
            scene.rootNode.addChildNode(light(700, SCNVector3(0.3, 0.2, -1), temp: 5600))      // arka kenar
            scene.rootNode.addChildNode(light(220, SCNVector3(0, -1, 0.5)))                     // alttan dolgu
        } else {
            scene.rootNode.addChildNode(light(600, SCNVector3(-0.3, 0.6, 0.4), shadow: true))  // ana
            scene.rootNode.addChildNode(light(150, SCNVector3(0.4, 0.3, 0.3), temp: 7500))     // dolgu
            scene.rootNode.addChildNode(light(250, SCNVector3(0, 0.25, -0.5), temp: 5500))     // arka kenar
        }
    }
}

// MARK: Yakınlaştırmalı 3D görünüm (tuş/kadran/kalem düğmesi seçilince oraya kamera uçar)

struct Device3DView: NSViewRepresentable {
    enum Kind { case tablet, pen, desk }
    let kind: Kind
    /// Odaklanılacak düğüm (nil = genel görünüm)
    var focus: String?
    var onPick: ((String) -> Void)?
    /// Genel görünümde seçilebilir parçaların ekran konumları (SwiftUI koordinatı, sol üst orijin)
    var onProject: (([String: CGPoint]) -> Void)?
    /// Genel görünümde yanlara bırakılacak boşluk (nokta; etiket sütunları için)
    var sideInset: CGFloat = 0
    /// Genel görünümde kamera hafif eğik (false: tam yukarıdan)
    var interactive = true
    /// Yakınlaşmışken parçalar dışında bir yere (boşluğa) tıklanınca: genel görünüme dönmek için
    var onBackground: (() -> Void)?
    /// Kamera hareket ederken true, durunca false (etiketler hareket boyunca gizlenir)
    var onMotion: ((Bool) -> Void)?
    /// Görünümün üstüne binen paneller (nokta). Görünüm boyutu değişmez; kamera nesneyi açık kalan alanın ortasına
    /// alır. Panel kayarken yalnız kamera yumuşakça hareket eder (yeniden boyutlanma ve sıçrama olmaz).
    var insets = EdgeInsets()
    /// Odak/panel geçişinin süresi (sn)
    var motionDuration: CGFloat = 0.9

    /// Boyutu değişince kamerayı yeniden sığdırmak için
    final class LayoutSCNView: SCNView {
        var onLayout: (() -> Void)?
        override func layout() { super.layout(); onLayout?() }
        /// Gizli sekmedeyken (saydamlık 0) tıklama almaz; görünen sekmenin altındaki gizli 3D'ye tık gitmesin
        var effectivelyVisible: Bool {
            var c: NSView? = self
            while let n = c { if n.isHidden || n.alphaValue < 0.01 || (n.layer?.opacity ?? 1) < 0.01 { return false }; c = n.superview }
            return true
        }
        override func hitTest(_ point: NSPoint) -> NSView? { effectivelyVisible ? super.hitTest(point) : nil }
    }

    final class Coordinator: NSObject {
        var parent: Device3DView
        var scene = SCNScene()
        var camera = SCNNode()
        var model = SCNNode()
        var overview = (pos: SCNVector3Zero, look: SCNVector3Zero)
        var currentFocus: String??
        var bounds = (min: SCNVector3Zero, max: SCNVector3Zero)
        weak var view: SCNView?
        var lastSize = CGSize.zero
        /// Odak geçişi sürerken boyut değişirse kamera anında atlanmaz; geçiş bitince yumuşakça yeni kadraja oturur.
        var animating = false
        var layoutPending = false
        /// Her kamera hareketinde artar; eski hareketin bitişi yenisini bozmasın (erken etiket, erken `animating = false`)
        var motionID = 0
        var currentInsets = EdgeInsets()
        init(_ p: Device3DView) { parent = p }

        /// Açık alanın (paneller dışı) boyutu ve görünüm merkezine göre kayması
        var visible: (w: CGFloat, h: CGFloat, ox: CGFloat, oy: CGFloat) {
            let b = view?.bounds.size ?? CGSize(width: 800, height: 500), i = currentInsets
            return (max(b.width - i.leading - i.trailing, 50), max(b.height - i.top - i.bottom, 50),
                    (i.leading - i.trailing) / 2, (i.top - i.bottom) / 2)
        }

        /// Kamerayı kendi düzleminde kaydırır: hedef, açık alanın ortasında görünür (perspektif bozulmaz).
        func shift(toward target: SCNVector3) {
            guard let v = view, v.bounds.height > 10 else { return }
            let vis = visible
            guard vis.ox != 0 || vis.oy != 0 else { return }
            let p = camera.position
            let d = sqrt((p.x - target.x) * (p.x - target.x) + (p.y - target.y) * (p.y - target.y) + (p.z - target.z) * (p.z - target.z))
            let perPt = 2 * d * tan(15 * CGFloat.pi / 180) / v.bounds.height
            let m = camera.transform
            let right = SCNVector3(m.m11, m.m12, m.m13), up = SCNVector3(m.m21, m.m22, m.m23)
            let sx = -vis.ox * perPt, sy = vis.oy * perPt
            camera.position = SCNVector3(p.x + right.x * sx + up.x * sy, p.y + right.y * sx + up.y * sy, p.z + right.z * sx + up.z * sy)
        }

        /// Genel görünüm: açık alana sığacak uzaklık (görünüm boyutu değil açık alan oranı)
        func refitOverview() {
            guard let v = view, v.bounds.height > 10 else { return }
            let vis = visible
            computeOverview(aspect: max(vis.w - parent.sideInset * 2, 50) / vis.h, scale: v.bounds.height / vis.h)
        }

        /// Seçili parçaya bakan kamera konumu (açık alana ortalanır). Boyut değişince de yeniden çağrılır.
        func placeFocus(_ name: String, _ n: SCNNode) {
            let (a, b) = n.boundingBox
            let wc = n.convertPosition(SCNVector3((a.x + b.x) / 2, (a.y + b.y) / 2, (a.z + b.z) / 2), to: nil)
            let span = max(b.x - a.x, b.y - a.y, b.z - a.z)
            let d = max(span * 5, parent.kind == .desk ? 0.1 : parent.kind != .pen ? 0.06 : 0.05)
            if parent.kind == .desk, name == "PenOnDesk" {
                // Tüm kalem: ekranda dikey, tamamı kadrajda
                let (lo, hi) = Models3D.geometryBounds(n, in: scene.rootNode)
                let mid = SCNVector3((lo.x + hi.x) / 2, (lo.y + hi.y) / 2, (lo.z + hi.z) / 2)
                let pd = (hi.x - lo.x) * 2.1
                camera.position = SCNVector3(mid.x + pd * 0.45, mid.y + pd * 0.9, mid.z)
                aim(at: mid, up: SCNVector3(-1, 0, 0))
                shift(toward: mid)
            } else if parent.kind == .desk, name.hasPrefix("Pen_") {
                // Masada yatay duran kalem, düğmesine yakınlaşınca ekranda dikey döner (uç aşağıda)
                let pd: CGFloat = 0.14
                camera.position = SCNVector3(wc.x + pd * 0.55, wc.y + pd * 0.9, wc.z)
                aim(at: wc, up: SCNVector3(-1, 0, 0))
                shift(toward: wc)
            } else if parent.kind != .pen {
                camera.position = SCNVector3(wc.x, wc.y + d * 0.9, wc.z + d * 0.75)
                aim(at: wc)
                shift(toward: wc)
            } else {
                camera.position = SCNVector3(wc.x + 0.13 * 0.9, wc.y + 0.13 * 0.15, wc.z + 0.13 * 0.45)
                aim(at: wc)
            }
        }

        func placeOverview() { camera.position = overview.pos; aim(at: overview.look); shift(toward: overview.look) }

        /// Kamerayı hedefe çevirir; tablet için ekranın üstü her zaman tabletin uzak kenarıdır (dönme/yuvarlanma olmaz).
        func aim(at target: SCNVector3, up: SCNVector3 = SCNVector3(0, 0, -1)) {
            if parent.kind != .pen {
                camera.look(at: target, up: up, localFront: SCNVector3(0, 0, -1))
            } else {
                camera.look(at: target)
            }
        }

        /// Süre 0 ise kamera doğrudan konumlanır (etiket noktaları hemen doğru hesaplansın diye işlem/animasyon yok).
        func goOverview(duration: CGFloat, completion: (() -> Void)? = nil) {
            guard duration > 0 else {
                placeOverview()
                completion?(); return
            }
            animating = true
            motionID += 1; let id = motionID
            let motion = parent.onMotion
            DispatchQueue.main.async { motion?(true) }
            SCNTransaction.begin()
            SCNTransaction.animationDuration = duration
            SCNTransaction.animationTimingFunction = CAMediaTimingFunction(controlPoints: 0.3, 0, 0.2, 1)   // panellerle aynı eğri
            SCNTransaction.completionBlock = { [weak self] in
                guard let self, self.motionID == id else { return }
                self.animating = false; completion?(); motion?(false)
            }
            placeOverview()
            SCNTransaction.commit()
        }

        /// Tablet: tam karşıdan (yukarıdan, hafif eğik); görünüm oranına göre tamamı sığar. Kalem: dikey kadraj.
        func computeOverview(aspect: CGFloat, scale: CGFloat = 1) {
            let (minB, maxB) = bounds
            let center = SCNVector3((minB.x + maxB.x) / 2, (minB.y + maxB.y) / 2, (minB.z + maxB.z) / 2)
            let t = tan(15 * CGFloat.pi / 180)
            if parent.kind != .pen {
                let w = maxB.x - minB.x, depth = maxB.z - minB.z
                let d = max(depth / 2 / t, w / 2 / (t * max(aspect, 0.3))) * 1.08 * scale
                overview = (SCNVector3(center.x, center.y + d, center.z + d * 0.16), center)
            } else {
                let h = maxB.y - minB.y, d = h / 2 / t * 1.12 * scale
                overview = (SCNVector3(center.x + d * 0.94, center.y, center.z + d * 0.34), center)
            }
        }

        /// Pencere boyutu değişirken etiketler gizlenir; boyut durulunca (ve SceneKit yeni boyutla çizince) yeniden yerleşir.
        private var resizeWork: DispatchWorkItem?
        func settleAfterResize() {
            let motion = parent.onMotion
            if resizeWork == nil { DispatchQueue.main.async { motion?(true) } }
            resizeWork?.cancel()
            let w = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.resizeWork = nil
                if self.animating { return }
                self.project()
                motion?(false)
            }
            resizeWork = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: w)
        }

        func project() {
            guard let v = view, currentFocus != nil, parent.onProject != nil else { return }
            var out: [String: CGPoint] = [:]
            for name in Models3D.selectable {
                guard let n = model.childNode(withName: name, recursively: true) else { continue }
                let (a, b) = n.boundingBox
                // Kalem düğmelerinde yerel y kalemin boyu: üst yüz yerine kutunun merkezi
                let wc = n.convertPosition(SCNVector3((a.x + b.x) / 2, name.hasPrefix("Pen_") ? (a.y + b.y) / 2 : b.y, (a.z + b.z) / 2), to: nil)
                let p = v.projectPoint(wc)
                out[name] = CGPoint(x: p.x, y: v.bounds.height - p.y)
            }
            let cb = parent.onProject
            if CommandLine.arguments.contains("--snapshot") {
                try? "\(out.count) parça: \(out.sorted { $0.key < $1.key }.map { "\($0.key)=(\(Int($0.value.x)),\(Int($0.value.y)))" }.joined(separator: " "))"
                    .write(toFile: NSTemporaryDirectory() + "companion-anchors.txt", atomically: true, encoding: .utf8)
            }
            DispatchQueue.main.async { cb?(out) }
        }

        @objc func click(_ g: NSClickGestureRecognizer) {
            guard let v = g.view as? SCNView, (v as? LayoutSCNView)?.effectivelyVisible ?? true else { return }
            let hits = v.hitTest(g.location(in: v), options: [.searchMode: SCNHitTestSearchMode.closest.rawValue])
            var n = hits.first?.node
            while let x = n {
                if let name = x.name, Models3D.selectable.contains(name) { parent.onPick?(name); return }
                if x.name == "PenOnDesk" { parent.onPick?("PenOnDesk"); return }   // kalemin gövdesi: tüm kaleme yakınlaş
                n = x.parent
            }
            if currentFocus != .some(nil) { parent.onBackground?() }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> SCNView {
        let c = context.coordinator
        let v = LayoutSCNView()
        c.view = v
        v.scene = c.scene
        v.backgroundColor = NSColor(white: 0.13, alpha: 1)
        v.antialiasingMode = .multisampling4X
        v.allowsCameraControl = false
        c.model = kind == .tablet ? Models3D.tablet() : kind == .pen ? Models3D.pen() : Models3D.desk()
        c.scene.rootNode.addChildNode(c.model)
        Models3D.lights(into: c.scene, pen: kind == .pen)
        let cam = SCNCamera(); cam.fieldOfView = 30; cam.zNear = 0.001; cam.zFar = 10
        cam.wantsDepthOfField = false; cam.wantsHDR = false
        c.camera.camera = cam
        c.scene.rootNode.addChildNode(c.camera)
        c.bounds = kind == .desk ? Models3D.geometryBounds(c.model, in: c.scene.rootNode) : c.model.boundingBox
        c.currentInsets = insets
        c.computeOverview(aspect: 1.6)
        c.camera.position = c.overview.pos; c.aim(at: c.overview.look)
        v.onLayout = { [weak c, weak v] in
            guard let c, let v, v.bounds.size != c.lastSize, v.bounds.height > 10 else { return }
            c.lastSize = v.bounds.size
            c.refitOverview()
            if case .some(.some(let name)) = c.currentFocus {
                // Yakınken: kamera yeni açık alana yeniden ortalanır (yoksa parça panelin altında kalıyordu), etiketler yeni boyuta göre
                if c.animating { c.layoutPending = true; return }
                if let n = c.model.childNode(withName: name, recursively: true) { c.placeFocus(name, n) }
                c.settleAfterResize()
                return
            }
            if c.animating { c.layoutPending = true; return }
            c.goOverview(duration: 0)
            c.settleAfterResize()
        }
        v.pointOfView = c.camera
        v.addGestureRecognizer(NSClickGestureRecognizer(target: c, action: #selector(Coordinator.click(_:))))
        return v
    }

    func updateNSView(_ v: SCNView, context: Context) {
        let c = context.coordinator
        c.parent = self
        let insetsChanged = c.currentInsets != insets
        guard c.currentFocus != .some(focus) || insetsChanged else { return }
        c.currentFocus = .some(focus)
        c.currentInsets = insets
        if insetsChanged { c.refitOverview() }
        // Önceki vurguyu kaldır
        c.model.enumerateHierarchy { n, _ in n.geometry?.materials.forEach { $0.emission.contents = NSColor.black } }
        SCNTransaction.begin()
        SCNTransaction.animationDuration = motionDuration
        SCNTransaction.animationTimingFunction = CAMediaTimingFunction(controlPoints: 0.3, 0, 0.2, 1)   // panellerle aynı eğri
        if let name = focus, let n = c.model.childNode(withName: name, recursively: true) {
            c.placeFocus(name, n)
            Models3D.highlightMaterials(of: n).forEach { $0.emission.contents = NSColor.systemBlue.withAlphaComponent(0.55) }
        } else {
            c.placeOverview()
        }
        c.animating = true
        c.motionID += 1; let id = c.motionID
        let motion = onMotion
        DispatchQueue.main.async { motion?(true) }
        SCNTransaction.completionBlock = { [weak c] in
            guard let c, c.motionID == id else { return }   // arada yeni hareket başladıysa o bitirsin
            c.animating = false
            defer { if !c.animating { motion?(false) } }
            if c.layoutPending, c.currentFocus == .some(nil) {
                c.layoutPending = false
                c.goOverview(duration: 0.35) { [weak c] in c?.project() }
                return
            }
            if c.layoutPending, case .some(.some(let name)) = c.currentFocus, let n = c.model.childNode(withName: name, recursively: true) {
                // Hareket sürerken boyut değiştiyse: bitişte yeni kadraja yumuşakça otur
                c.layoutPending = false
                SCNTransaction.begin(); SCNTransaction.animationDuration = 0.3
                c.placeFocus(name, n)
                SCNTransaction.completionBlock = { [weak c] in c?.project() }
                SCNTransaction.commit()
                return
            }
            c.layoutPending = false
            c.project()
        }
        SCNTransaction.commit()
    }
}

extension Models3D {
    /// Gösterilen tablet ve kalemde tıklanabilir parçalar
    static var selectable: Set<String> {
        Set(current.tablet.controls.map(\.node) + (["Tip"] + current.pen.buttons).map { "Pen_" + $0 })
    }
    /// Vurgulanacak malzemeler. Kalem ucunda yalnız uç (nib) yanar, koni gövdenin parçası gibi kalır.
    static func highlightMaterials(of n: SCNNode) -> [SCNMaterial] {
        guard n.name == "Pen_Tip" else { return n.geometry?.firstMaterial.map { [$0] } ?? [] }
        var all: [SCNMaterial] = []
        n.enumerateHierarchy { c, _ in all += c.geometry?.materials ?? [] }
        let nib = all.filter { ($0.name ?? "").lowercased().contains("nib") }
        if !nib.isEmpty { return nib }
        return all.count > 1 ? [all.last!] : all
    }

    static func button(forNode node: String) -> String? {
        if let c = current.tablet.control(node: node) { return c.button }
        guard node.hasPrefix("Pen_") else { return nil }
        let b = String(node.dropFirst(4))
        return b == "Tip" || current.pen.buttons.contains(b) ? b : nil
    }
}

// MARK: Canlı kalem (3D): eğim, konum ve basınç

struct PenLiveView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var live = PenLiveState.shared
    @ObservedObject private var tilt = TiltActions.shared

    var body: some View {
        HStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                LivePen3D(frame: live.frame, mapping: mapping)
                VStack(alignment: .leading, spacing: 4) {
                    Label(L(live.inProximity ? "Kalem tablette" : "Kalemi tablete yaklaştırın"),
                          systemImage: live.inProximity ? "dot.radiowaves.left.and.right" : "pencil.slash")
                        .foregroundStyle(live.inProximity ? .green : .secondary)
                    if let f = live.frame {
                        Text(String(format: L("Eğim  X %+.0f°  Y %+.0f°   ·   açı %.0f°"), f.tiltX * 60, f.tiltY * 60, tiltAngle(f)))
                        Text(String(format: L("Basınç %%%.0f (ham %%%.0f)"), f.pressure * 100, f.rawPressure * 100))
                    }
                }
                .font(.callout.monospacedDigit()).padding(14)
            }
            .frame(minWidth: 560, maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            TiltActionsPanel().frame(width: TiltActionsPanel.width)
        }
        .frame(minWidth: 920, minHeight: 560)
        .background(Color(white: 0.11))
        .preferredColorScheme(.dark)
    }

    private func tiltAngle(_ f: PenFrame) -> Double {
        let m = min(1, (f.tiltX * f.tiltX + f.tiltY * f.tiltY).squareRoot())
        return 90 - m * 60   // dik = 90°
    }

    /// Ekran noktası → tablet etkin alanında 0…1 (Wacom'daki ekran/tablet eşlemesine göre)
    private var mapping: (CGPoint) -> CGPoint? {
        let s = model.currentScreenMap, t = model.currentTabletMap, full = model.tabletFull
        return { p in
            guard let s, s.isValid else { return nil }
            let u = (Double(p.x) - Double(s.left)) / Double(s.width), v = (Double(p.y) - Double(s.top)) / Double(s.height)
            guard let t, let full, full.isValid else { return CGPoint(x: u, y: v) }
            return CGPoint(x: (Double(t.left) + u * Double(t.width)) / Double(full.width),
                           y: (Double(t.top) + v * Double(t.height)) / Double(full.height))
        }
    }
}

/// Tablet + kalem sahnesi; kalem, eğim ve konuma göre canlı hareket eder.
struct LivePen3D: NSViewRepresentable {
    let frame: PenFrame?
    let mapping: (CGPoint) -> CGPoint?

    final class Coordinator { var pen = SCNNode(); var area = (min: SCNVector3Zero, max: SCNVector3Zero); var tablet = SCNNode() }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> SCNView {
        let c = context.coordinator
        let scene = SCNScene()
        c.tablet = Models3D.tablet()
        scene.rootNode.addChildNode(c.tablet)
        let pen = Models3D.pen()
        c.pen = SCNNode(); c.pen.addChildNode(pen)
        scene.rootNode.addChildNode(c.pen)
        if let a = c.tablet.childNode(withName: "ActiveArea", recursively: true) {
            // Etkin alan (ör. PTK-670 263 × 148 mm), ActiveArea düğümünün ortasında; yüzeyin üstü
            let (mn, mx) = a.boundingBox
            let ctr = a.convertPosition(SCNVector3((mn.x + mx.x) / 2, mx.y, (mn.z + mx.z) / 2), to: nil)
            let hw = Models3D.current.tablet.activeArea.w / 2000, hh = Models3D.current.tablet.activeArea.h / 2000
            c.area = (SCNVector3(ctr.x - hw, ctr.y, ctr.z - hh), SCNVector3(ctr.x + hw, ctr.y, ctr.z + hh))
        } else { c.area = (SCNVector3(-0.15, 0.004, -0.06), SCNVector3(0.15, 0.004, 0.1)) }
        c.pen.position = SCNVector3((c.area.min.x + c.area.max.x) / 2, c.area.max.y, (c.area.min.z + c.area.max.z) / 2)
        Models3D.lights(into: scene)
        let cam = SCNCamera(); cam.fieldOfView = 34; cam.zNear = 0.001; cam.wantsHDR = false
        let camNode = SCNNode(); camNode.camera = cam
        camNode.position = SCNVector3(0.0, 0.30, 0.38); camNode.look(at: SCNVector3(0, 0.03, 0))
        scene.rootNode.addChildNode(camNode)
        let v = SCNView(); v.scene = scene; v.pointOfView = camNode; v.backgroundColor = NSColor(white: 0.11, alpha: 1)
        v.antialiasingMode = .multisampling4X; v.allowsCameraControl = true; v.rendersContinuously = false
        return v
    }

    func updateNSView(_ v: SCNView, context: Context) {
        guard let f = frame else { return }
        let c = context.coordinator
        let uv = mapping(f.location) ?? CGPoint(x: 0.5, y: 0.5)
        let x = c.area.min.x + (c.area.max.x - c.area.min.x) * CGFloat(min(max(uv.x, 0), 1))
        let z = c.area.min.z + (c.area.max.z - c.area.min.z) * CGFloat(min(max(uv.y, 0), 1))
        let lift: CGFloat = f.down ? 0 : 0.006
        SCNTransaction.begin(); SCNTransaction.animationDuration = 0.05
        c.pen.position = SCNVector3(x, c.area.max.y + lift, z)
        // Eğim: tiltX > 0 kalemin üstü sağa (+X); tiltY > 0 kalemin üstü kullanıcıdan uzağa (−Z) (kullanıcı testiyle doğrulandı); 1 ≈ 60°
        c.pen.eulerAngles = SCNVector3(-CGFloat(f.tiltY) * .pi / 3, 0, -CGFloat(f.tiltX) * .pi / 3)
        c.pen.childNodes.first?.childNode(withName: "Pen_Tip", recursively: true)?.geometry?.firstMaterial?.emission.contents =
            NSColor.systemBlue.withAlphaComponent(CGFloat(f.pressure))
        SCNTransaction.commit()
    }
}

struct TiltActionsPanel: View {
    static let width: CGFloat = 360
    @EnvironmentObject var model: AppModel
    @ObservedObject private var t = TiltActions.shared

    var body: some View {
        ArrowScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Eğim eylemleri").font(.title3.weight(.semibold))
                Text("Wacom'da olmayan özellikler. Kalemi bir yöne belirgin eğip kısa süre tutunca seçtiğiniz eylem çalışır (ör. sola eğ = geri al). Gölgeleme, eğim desteklemeyen uygulamalarda kalemi yatırınca daha koyu çizer.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Toggle("Eğim eylemlerini aç", isOn: $t.settings.enabled)
                Toggle("Yalnız kalem havadayken", isOn: $t.settings.onlyHovering)
                HStack { Text("Eşik"); Slider(value: $t.settings.threshold, in: 0.3...0.9); Text("\(Int(t.settings.threshold * 60))°").monospacedDigit() }
                HStack { Text("Tutma"); Slider(value: $t.settings.holdSeconds, in: 0.1...1.0); Text(String(format: "%.2f sn", t.settings.holdSeconds)).monospacedDigit() }
                Divider()
                ForEach(TiltActions.Direction.allCases) { d in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L(d.title)).font(.callout.weight(.medium))
                        ActionPicker(title: "", action: Binding(get: { t.settings.actions[d.rawValue] ?? .nothing },
                                                                set: { a in
                                                                    if case .nothing = a { t.settings.actions[d.rawValue] = nil }
                                                                    else { t.settings.actions[d.rawValue] = a }
                                                                }),
                                     trigger: KeyChord(keyCode: 6, modifiers: 0x10_0000), allowPass: false)
                    }
                }
                Divider()
                Text("Eğimle gölgeleme").font(.callout.weight(.medium))
                HStack { Slider(value: $t.settings.shadingBoost, in: 0...1); Text(L(t.settings.shadingBoost == 0 ? "Kapalı" : "%\(Int(t.settings.shadingBoost * 100))")).monospacedDigit() }
                Text("Ayrıca eğim MIDI/OSC çıkışında CC 17/18 olarak gönderilir (MIDI / OSC sayfası).").font(.caption2).foregroundStyle(.secondary)
                if let f = t.lastFired { Label(L(f), systemImage: "checkmark.circle").font(.caption).foregroundStyle(.green) }
            }
            // İçerik panel genişliğine sabitlenir: uzun seçici satırları alta iner, 3D alanın üstüne taşmaz
            .frame(width: Self.width - 32, alignment: .leading)
            .padding(16)
        }
        .clipped()
        .onAppear { t.runner = model.runner; t.pipeline = model.pipeline; t.applyBoost() }
    }
}

// MARK: Kalem test alanı (basınç ve eğimle çizim)

struct PenTestArea: View {
    @ObservedObject private var live = PenLiveState.shared
    @ObservedObject private var w = WacomSettingsModel.shared
    @EnvironmentObject var model: AppModel
    @State private var strokes: [[TestPoint]] = []
    @State private var current: [TestPoint] = []
    @State private var peak = 0.0

    /// `raw`: sabitlemeden önce elin çizdiği nokta (sabitleme kapalıysa nil)
    struct TestPoint { var p: CGPoint; var pressure: Double; var tilt: Double; var raw: CGPoint? }

    private var smoothing: SmoothingSettings? {
        model.activeProfile.smoothing
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Test alanı").font(.headline)
                Spacer()
                Button("Temizle") { strokes = []; current = []; peak = 0 }
            }
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.045))
                // Biten çizgiler ayrı görünümde: yalnız vuruş bitince yeniden çizilir; her kalem noktasında yalnız güncel vuruş çizilir
                TestStrokesCanvas(strokes: strokes, version: strokes.count).equatable()
                TestStrokesCanvas(strokes: [current], version: current.count)
                TabletCaptureView { e in handle(e) }
                if strokes.isEmpty && current.isEmpty {
                    Text("Kalemle burada çizin: kalınlık basıncı, renk eğimi gösterir").foregroundStyle(.secondary)
                }
            }
            .frame(height: 150)
            if let sm = smoothing, sm.mode != .off {
                HStack(spacing: 14) {
                    Label { Text("Elinizin çizdiği") } icon: { Capsule().fill(Color.white.opacity(0.6)).frame(width: 18, height: 2) }
                    Label { Text(verbatim: L("Uygulamaya giden · \(L(StabilizationCard.title(sm.mode)))")) } icon: {
                        Capsule().fill(Color.accentColor).frame(width: 18, height: 4)
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            pressureBar
        }
    }

    private var pressureBar: some View {
        let levels = Double(max(w.s.pressureLevels, 1))
        let click = Double(w.s.clickPressure) / levels, maxP = Double(w.s.maxPressure) / levels
        let now = live.inProximity ? (live.frame?.pressure ?? 0) : 0
        return VStack(alignment: .leading, spacing: 4) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.08))
                    Capsule().fill(LinearGradient(colors: [.blue, .purple, .orange], startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(6, g.size.width * now))
                    Rectangle().fill(Color.white.opacity(0.5)).frame(width: 2).offset(x: g.size.width * peak - 1)
                    Rectangle().fill(Color.green).frame(width: 2, height: 18).offset(x: g.size.width * click)
                    Rectangle().fill(Color.red).frame(width: 2, height: 18).offset(x: g.size.width * maxP - 2)
                }
            }
            .frame(height: 14)
            HStack {
                Label("Tık eşiği", systemImage: "circle.fill").foregroundStyle(.green)
                Spacer()
                Text(String(format: L("Şu an %%%.0f · en yüksek %%%.0f"), now * 100, peak * 100)).monospacedDigit()
                Spacer()
                Label("En yüksek basınç", systemImage: "circle.fill").foregroundStyle(.red)
            }.font(.caption)
        }
        .onChange(of: now) { _, v in peak = max(peak, v) }
    }

    private func handle(_ e: NSEvent) {
        let tilt = min(1, (Double(e.tilt.x * e.tilt.x + e.tilt.y * e.tilt.y)).squareRoot())
        var raw: CGPoint?
        if let ts = e.cgEvent?.timestamp, let d = RawTrail.offset(for: ts) {
            raw = CGPoint(x: e.locationInView.x + d.dx, y: e.locationInView.y + d.dy)   // görünüm de y aşağı
        }
        let pt = TestPoint(p: e.locationInView, pressure: Double(e.pressure), tilt: tilt, raw: raw)
        switch e.type {
        case .leftMouseDown: current = [pt]
        case .leftMouseDragged: current.append(pt)
        case .leftMouseUp: if current.count > 1 { strokes.append(current) }; current = []
        default: break
        }
    }
}

/// Test alanı çizimi: ham yol (ince gri) ve uygulamaya giden yol (eğri, opak, basınca göre kalın).
struct TestStrokesCanvas: View, Equatable {
    let strokes: [[PenTestArea.TestPoint]]
    let version: Int
    static func == (a: Self, b: Self) -> Bool { a.version == b.version }

    var body: some View {
        Canvas { ctx, _ in
            for s in strokes where s.count > 1 {
                let pts = s.compactMap(\.raw)
                guard pts.count > 1 else { continue }
                var path = Path(); path.addLines(pts)
                ctx.stroke(path, with: .color(.white.opacity(0.45)), style: StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round))
            }
            for s in strokes where s.count > 1 {
                func mid(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }
                var start = s[0].p
                for i in 1..<s.count {
                    let b = s[i]
                    let end = i == s.count - 1 ? b.p : mid(b.p, s[i + 1].p)
                    var path = Path(); path.move(to: start); path.addQuadCurve(to: end, control: b.p)
                    let hue = 0.58 - min(b.tilt, 1) * 0.5   // dik: mavi, yatık: turuncu
                    ctx.stroke(path, with: .color(Color(hue: hue, saturation: 0.7, brightness: 0.55 + b.pressure * 0.4)),
                               style: StrokeStyle(lineWidth: 0.8 + b.pressure * 9, lineCap: .round, lineJoin: .round))
                    start = end
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// Fare/kalem olaylarını yakalayan saydam görünüm (yerel koordinat, sol üst orijin).
struct TabletCaptureView: NSViewRepresentable {
    let onEvent: (NSEvent) -> Void
    final class V: NSView {
        var cb: ((NSEvent) -> Void)?
        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        /// macOS sürükleme olaylarını birleştirir (kalemin ~200 Hz noktalarının çoğu düşer, çizgi köşeli olur).
        /// Çizim süresince birleştirme kapatılır; kalem kalkınca eski hâline döner.
        private var savedCoalescing: Bool?
        override func mouseDown(with e: NSEvent) {
            savedCoalescing = NSEvent.isMouseCoalescingEnabled
            NSEvent.isMouseCoalescingEnabled = false
            send(e)
        }
        override func mouseDragged(with e: NSEvent) { send(e) }
        override func mouseUp(with e: NSEvent) {
            send(e)
            if let c = savedCoalescing { NSEvent.isMouseCoalescingEnabled = c; savedCoalescing = nil }
        }
        private func send(_ e: NSEvent) { e.locationInViewCache = convert(e.locationInWindow, from: nil); cb?(e) }
    }
    func makeNSView(context: Context) -> V { let v = V(); v.cb = onEvent; return v }
    func updateNSView(_ v: V, context: Context) { v.cb = onEvent }
}

private var locationKey = 0
extension NSEvent {
    /// TabletCaptureView'in yerel koordinatı
    var locationInView: CGPoint { (objc_getAssociatedObject(self, &locationKey) as? NSValue)?.pointValue ?? .zero }
    fileprivate var locationInViewCache: CGPoint {
        get { locationInView }
        set { objc_setAssociatedObject(self, &locationKey, NSValue(point: newValue), .OBJC_ASSOCIATION_RETAIN) }
    }
}

// MARK: Canlı kalem penceresi

@MainActor
enum PenViewerWindow {
    private static var window: NSWindow?
    static func show(model: AppModel) {
        _ = DeviceIdentity.shared   // gösterilecek tablet/kalem modeli
        if let w = window { w.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true); return }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 620), styleMask: [.titled, .closable, .resizable, .miniaturizable],
                         backing: .buffered, defer: false)
        w.title = "Canlı kalem (3D)"
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: PenLiveView().environmentObject(model))
        w.center(); w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window = w
    }
}


// MARK: 3D tablet + etiketler (genel görünüm tam karşıdan; seçilince yakınlaşır)

struct Tablet3DItem: Identifiable { let id: String; let node: String; let side: Int }

struct Tablet3DCallouts<Label: View>: View {
    typealias Item = Tablet3DItem
    let items: [Item]
    var focus: String?
    var labelWidth: CGFloat = 190
    let onPick: (String) -> Void
    var onBackground: (() -> Void)? = nil
    /// Bu sayfanın listesinde olmayan bir parçaya tıklanınca (ör. kadran sayfasında bir ExpressKey)
    var onOther: ((String) -> Void)? = nil
    var kind: Device3DView.Kind = .tablet
    /// true: genel görünümde etiket yok; bir parçaya yakınlaşınca ekranda görünen parçaların etiketleri çıkar
    var labelsOnFocus = false
    /// Üstüne binen paneller: kamera nesneyi açık alana ortalar, rozetler yalnız açık alanda çıkar
    var insets = EdgeInsets()
    var motionDuration: CGFloat = 0.9
    @ViewBuilder let label: (Item) -> Label
    @State private var anchors: [String: CGPoint] = [:]
    /// Kamera hareketteyken etiket ve çizgiler gizli (statik çizgiler hareket eden modelle uyuşmaz)
    @State private var moving = false
    @State private var heights: [String: CGFloat] = [:]
    /// `anchors` hangi odak için hesaplandı (nil?: hiç)
    @State private var anchorsFocus: String?? = nil

    /// Yakın görünümde: seçilen grubun kadrajdaki parçaları, rozet konumu parçanın üstü (kenarlardan içeride tutulur)
    private func badges(in size: CGSize) -> [(Item, CGPoint)] {
        func group(_ n: String) -> Substring { n.hasPrefix("Pen") ? "Pen" : n.split(separator: "_").first ?? Substring(n) }
        guard let fn = items.first(where: { $0.id == focus })?.node else { return [] }
        return items.compactMap { it in
            guard it.side != 0, group(it.node) == group(fn), let a = anchors[it.node],
                  a.x > insets.leading + 8, a.x < size.width - insets.trailing - 8,
                  a.y > insets.top + 8, a.y < size.height - insets.bottom - 8 else { return nil }
            // Kalemde rozet gövdenin sağında (düğmeyi kapatmasın); diğerlerinde parçanın üstünde
            let x = group(fn) == "Pen" ? a.x + 60 + labelWidth / 2 : a.x
            return (it, CGPoint(x: min(max(x, insets.leading + labelWidth / 2 + 8), size.width - insets.trailing - labelWidth / 2 - 8), y: a.y))
        }
    }

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .topLeading) {
                Color.clear.frame(width: 0, height: 0)
                    .onChange(of: focus) { _, _ in moving = true }   // animasyonsuz: hareket başlar başlamaz gizli
                // Etiketler yalnız kamera durup *bu odak için* yeni konumlar gelince görünür (eski konumla bir kare bile çizilmez).
                Device3DView(kind: kind, focus: focus.flatMap { f in items.first { $0.id == f }?.node }, onPick: { node in
                    if let it = items.first(where: { $0.node == node }) { onPick(it.id) } else { onOther?(node) }
                }, onProject: { a in
                    anchors = a; anchorsFocus = .some(focus)
                    withAnimation(.easeOut(duration: 0.2)) { moving = false }
                }, sideInset: labelsOnFocus ? 24 : labelWidth + 40, onBackground: { onBackground?() },
                   onMotion: { m in if m { var t = Transaction(); t.disablesAnimations = true; withTransaction(t) { moving = true } } },
                   insets: insets, motionDuration: motionDuration)
                if labelsOnFocus, focus != nil, !moving, anchorsFocus == .some(focus), !anchors.isEmpty {
                    // Yakın görünüm: çizgi yok; her etiket kendi tuşunun üstünde küçük bir rozet
                    ForEach(badges(in: g.size), id: \.0.id) { it, p in
                        label(it).fixedSize()
                            .transition(.opacity)
                            .position(p)
                    }
                }
                if !labelsOnFocus, focus == nil, !moving, !anchors.isEmpty {
                    let placed = layout(in: g.size)
                    Canvas { ctx, _ in
                        for (it, y, side) in placed {
                            guard let a = anchors[it.node] else { continue }
                            let x0: CGFloat = side < 0 ? 16 + labelWidth : g.size.width - 16 - labelWidth
                            var p = Path()
                            p.move(to: CGPoint(x: x0, y: y)); p.addLine(to: CGPoint(x: x0 + CGFloat(side < 0 ? 16 : -16), y: y))
                            p.addLine(to: a)
                            ctx.stroke(p, with: .color(.accentColor.opacity(0.85)), lineWidth: 1.2)
                            ctx.fill(Path(ellipseIn: CGRect(x: a.x - 3, y: a.y - 3, width: 6, height: 6)), with: .color(.accentColor))
                        }
                    }
                    .allowsHitTesting(false)
                    ForEach(placed, id: \.0.id) { it, y, side in
                        label(it)
                            .transition(.opacity)
                            .frame(width: labelWidth, alignment: side < 0 ? .trailing : .leading)
                            .background(GeometryReader { lg in Color.clear.onAppear { heights[it.id] = lg.size.height } })
                            .position(x: side < 0 ? 16 + labelWidth / 2 : g.size.width - 16 - labelWidth / 2, y: y)
                    }
                }
            }
        }
    }

    /// Etiketler kendi tarafında, bağlandığı parçanın yüksekliğine göre sıralanır ve üst üste binmeyecek şekilde aralanır.
    private func layout(in size: CGSize) -> [(Item, CGFloat, Int)] {
        var out: [(Item, CGFloat, Int)] = []
        /// Yakınken etiket, parçanın ekranda bulunduğu tarafa gider (çizgiler kesişmez)
        func sideOf(_ it: Item) -> Int {
            guard labelsOnFocus, let a = anchors[it.node] else { return it.side }
            return a.x < size.width / 2 - 4 ? -1 : 1
        }
        for side in [-1, 1] {
            let its = items.filter { it in
                guard sideOf(it) == side else { return false }
                guard labelsOnFocus else { return true }
                // Yakınken yalnız seçilen grubun (aynı halka / kadran / kalem) kadrajda kalan parçaları
                guard it.side != 0 else { return false }
                func group(_ n: String) -> Substring { n.hasPrefix("Pen") ? "Pen" : n.split(separator: "_").first ?? Substring(n) }
                guard let fn = items.first(where: { $0.id == focus })?.node, group(fn) == group(it.node) else { return false }
                guard let a = anchors[it.node] else { return false }
                return a.x > 8 && a.x < size.width - 8 && a.y > 8 && a.y < size.height - 8
            }.sorted {
                let a = anchors[$0.node]?.y ?? 0, b = anchors[$1.node]?.y ?? 0
                return a == b ? (anchors[$0.node]?.x ?? 0) < (anchors[$1.node]?.x ?? 0) : a < b
            }
            var last: CGFloat = -1000
            for it in its {
                let h = heights[it.id] ?? 36
                var y = max(anchors[it.node]?.y ?? 0, last + h / 2 + 6)
                y = min(max(y, h / 2 + 8), size.height - h / 2 - 8)
                out.append((it, y, side)); last = y + h / 2
            }
        }
        return out
    }
}
