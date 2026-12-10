import Foundation
import CoreGraphics
import CompanionCore
import os

/// Kalem olaylarını uygulamalara ulaşmadan yakalayıp basınç eğrisi ve yumuşatma uygular.
/// Kendi iş parçacığında çalışır; arayüz donsa bile tap zaman aşımına düşmez.
final class EventPipeline {
    struct Stats: Equatable {
        var rawPressure = 0.0, outPressure = 0.0
        /// Zincirin sonundaki dinleyicinin gördüğü (uygulamaların göreceği) basınç.
        var deliveredPressure = 0.0
        var tiltX = 0.0, tiltY = 0.0
        var penEvents = 0, verifiedEvents = 0, mismatchEvents = 0
        var inProximity = false
        var tapActive = false, verifyTapActive = false
        var reenableCount = 0
    }

    private var lock = os_unfair_lock()
    private var _lut = PressureLUT(.linear)
    private var _smoothing = SmoothingSettings()
    private var _enabled = true
    private var _stats = Stats()
    private var smoother = StrokeSmoother(settings: .init())
    private var pressureSmoother = PressureSmoother()
    private var penDown = false
    private var lastOut: CGPoint?
    /// Son ham (sabitleme öncesi) konum: ayrı gelen tablet nokta olaylarına aynı kaydırma uygulanır
    private var lastRaw: CGPoint?
    /// Tablet koordinatı → ekran noktası ölçeği (her eksen; çizerken öğrenilir, eşleme değişince uyum sağlar).
    /// Photoshop gibi uygulamalar konumu ekran noktasından değil tabletin yüksek çözünürlüklü koordinatından okur;
    /// sabitleme bu alana da yansıtılmazsa o uygulamalarda etkisi görünmez.
    private var tabScale: (x: Double?, y: Double?) = (nil, nil)
    private var tabAnchor: (x: (t: Double, s: Double)?, y: (t: Double, s: Double)?) = (nil, nil)
    private var expectedOut = -1.0

    /// Kalem yakınlığa girince sürücünün araç kimliğiyle çağrılır (tap iş parçacığında).
    nonisolated(unsafe) static var onToolProximity: ((Int) -> Void)?

    /// Basınç kaybı (uç değiyor ama basınç hep 0) kesinleşince çağrılır (tap iş parçacığında).
    var onPressureLost: (() -> Void)?
    private var pressureWatch = PressureWatch()

    /// MIDI/OSC çıkışı ve kullanım istatistiği (başlatmadan önce atanır).
    var output: PenOutput?
    var usage: UsageCollector?
    private var strokeOpen = false

    /// Her kalem olayı (tap iş parçacığında çağrılır; hızlı dönmeli). Kayıt, 3D eğim görünümü, test alanı, eğim eylemleri.
    var onFrame: ((PenFrame) -> Void)?
    /// Değiştirici kilidi: kalem olaylarına eklenen ⇧⌃⌥⌘ bitleri.
    var stickyFlags: UInt64 {
        get { os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }; return _sticky }
        set { os_unfair_lock_lock(&lock); _sticky = newValue; os_unfair_lock_unlock(&lock) }
    }
    private var _sticky: UInt64 = 0
    /// Basılı tutulan tablet tuşunun değiştiricileri (ör. ExpressKey basılıyken ⌥)
    var heldFlags: UInt64 {
        get { os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }; return _held }
        set { os_unfair_lock_lock(&lock); _held = newValue; os_unfair_lock_unlock(&lock) }
    }
    private var _held: UInt64 = 0
    /// Eğimle gölgeleme: 0…1; eğim büyüdükçe çıkış basıncı artar.
    var tiltShadingBoost: Double {
        get { os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }; return _boost }
        set { os_unfair_lock_lock(&lock); _boost = newValue; os_unfair_lock_unlock(&lock) }
    }
    private var _boost = 0.0

    // MARK: Yan düğmeyle fırça boyutu / sertlik
    /// Sürüklenince ⌃⌥ + sol sürüklemeye dönüşecek kalem düğmesi (1 sağ, 2 orta); nil = kapalı.
    private var _bdButton: Int64?
    /// Basılı düğme: başlangıç noktası, sürükleme başladı mı, düğme numarası (yalnız tap iş parçacığı)
    private var bd: (start: CGPoint, dragging: Bool, button: Int64)?
    private var _hsButton: Int64?
    /// Havada kaydırmanın bağlı olduğu fiziksel kalem düğmesinin tablet düğme maskesi. Pro Pen 3'te ölçüldü (2026-12-10):
    /// uca en yakın "Third" 2, ortadaki "Lower" 4 gönderiyor; "Upper" (silgi tarafı) 8 varsayıldı, ölçülmedi.
    /// Aynı fare düğmesini gönderen öteki kalem düğmesi böylece kaydırmaz. nil = hepsi.
    private var _hsMask: Int64?
    static func penMask(slot: String?) -> Int64? {
        switch slot { case "Third": return 2; case "Lower": return 4; case "Upper": return 8; default: return nil }
    }
    /// Havada kaydırma: başlangıç (imleç burada kalır), son nokta, kaydırma başladı mı, düğme
    private struct HoverState {
        var start: CGPoint, last: CGPoint, lastTab: (x: Double, y: Double)?, moving = false, button: Int64, travel: CGFloat = 0
    }
    private var hs: HoverState?
    /// Kaydırması bitmiş ama bırakılmamış düğme (bırakılana kadar olayları yutulur)
    private var hsOrphan: Int64?
    /// Havada kaydırma çıkışı: kalem Bluetooth'ta hareketi ~30 ms'de bir 4'lü paketle yollar; doğrudan basılırsa
    /// kaydırma kesik kesik olur. Biriken mesafe 120 Hz'de yumuşakça boşaltılır.
    private var hsPending = CGVector.zero, hsFrac = CGVector.zero, hsActive = false, hsAt = CGPoint.zero
    private var hsTimer: DispatchSourceTimer?
    /// Fırlatma (momentum): son ~100 ms'nin hareket örnekleri ve bırakınca sönümlenerek süren hız (nokta/sn). Yalnız hsQueue'da.
    private var hsSamples: [(t: UInt64, d: CGVector)] = []
    private var hsVel = CGVector.zero
    private let hsQueue = DispatchQueue(label: "hover-scroll", qos: .userInteractive)
    /// Kendi ürettiğimiz olayları tanımak için olay kaynağı kullanıcı verisi
    static let syntheticMarker: Int64 = 0x5743_4244
    private let bdSource = CGEventSource(stateID: .privateState)
    private static let ctrlOpt = CGEventFlags.maskControl.rawValue | CGEventFlags.maskAlternate.rawValue

    private var tap: CFMachPort?
    private var verifyTap: CFMachPort?
    private var thread: Thread?
    private var runLoop: CFRunLoop?

    /// Öz-test için (zaman damgası ns, ham, çıkış) örnekleri; yalnız --selftest modunda açılır.
    var recordSamples = false
    private var samples: [(UInt64, Double, Double)] = []
    func recordedSamples() -> [(UInt64, Double, Double)] {
        os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }; return samples
    }

    var stats: Stats { os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }; return _stats }

    func apply(profile: PenProfile, enabled: Bool) {
        let lut = PressureLUT(profile.enabled ? profile.pressure : .linear)
        os_unfair_lock_lock(&lock)
        _lut = lut
        _smoothing = profile.enabled ? profile.smoothing : SmoothingSettings()
        _enabled = enabled
        _bdButton = enabled && profile.enabled ? profile.brushDrag.button : nil
        _hsButton = enabled && profile.enabled ? profile.hoverScroll.button : nil
        _hsMask = Self.penMask(slot: profile.hoverScrollSlot)
        os_unfair_lock_unlock(&lock)
    }

    // MARK: Yaşam döngüsü

    @discardableResult
    func start() -> Bool {
        if tap != nil { return true }
        let sem = DispatchSemaphore(value: 0)
        var ok = false
        let t = Thread { [weak self] in
            guard let self else { sem.signal(); return }
            ok = self.installTaps()
            self.runLoop = CFRunLoopGetCurrent()
            sem.signal()
            if ok { CFRunLoopRun() }
        }
        t.name = "WacomCompanion.EventPipeline"
        t.qualityOfService = .userInteractive
        t.start()
        thread = t
        sem.wait()
        return ok
    }

    func stop() {
        CursorHider.show()   // havada kaydırma sürerken durdurulursa imleç gizli kalmasın
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let verifyTap { CGEvent.tapEnable(tap: verifyTap, enable: false); CFMachPortInvalidate(verifyTap) }
        tap = nil; verifyTap = nil
        if let rl = runLoop { CFRunLoopStop(rl) }
        runLoop = nil
        mutateStats { $0.tapActive = false; $0.verifyTapActive = false }
    }

    private static let mask: CGEventMask = {
        let types: [CGEventType] = [.tabletPointer, .tabletProximity, .mouseMoved,
                                    .leftMouseDown, .leftMouseUp, .leftMouseDragged,
                                    .rightMouseDown, .rightMouseUp, .rightMouseDragged,
                                    .otherMouseDown, .otherMouseUp, .otherMouseDragged]
        return types.reduce(0) { $0 | (1 << $1.rawValue) }
    }()

    private func installTaps() -> Bool {
        let me = Unmanaged.passUnretained(self).toOpaque()
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: Self.mask, callback: { _, type, ev, ctx in
            let p = Unmanaged<EventPipeline>.fromOpaque(ctx!).takeUnretainedValue()
            return p.handle(type: type, event: ev)
        }, userInfo: me) else { return false }
        CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, t, 0), .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
        tap = t

        // Doğrulama dinleyicisi: zincirin sonunda, uygulamaların alacağı değeri ölçer.
        if let v = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
                                     eventsOfInterest: Self.mask, callback: { _, type, ev, ctx in
            let p = Unmanaged<EventPipeline>.fromOpaque(ctx!).takeUnretainedValue()
            p.verify(type: type, event: ev)
            return Unmanaged.passUnretained(ev)
        }, userInfo: me) {
            CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, v, 0), .commonModes)
            CGEvent.tapEnable(tap: v, enable: true)
            verifyTap = v
        }
        mutateStats { $0.tapActive = true; $0.verifyTapActive = self.verifyTap != nil }
        return true
    }

    // MARK: Olay işleme (tap iş parçacığı)

    private func handle(type: CGEventType, event ev: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            mutateStats { $0.reenableCount += 1 }
            return Unmanaged.passUnretained(ev)
        }
        if ev.getIntegerValueField(.eventSourceUserData) == Self.syntheticMarker { return Unmanaged.passUnretained(ev) }
        let subtype = ev.getIntegerValueField(.mouseEventSubtype)
        os_unfair_lock_lock(&lock); let bdOn = _bdButton != nil, hsOn = _hsButton != nil; os_unfair_lock_unlock(&lock)
        // Yeni bir basış (uç, yan düğme, fare) süren fırlatmayı trackpad'e dokunur gibi durdurur
        if type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown { stopGlide() }
        if hs != nil || hsOn, hoverScroll(type: type, ev: ev, pen: subtype == 1 || stats.inProximity) { return nil }
        if bd != nil || bdOn, brushDrag(type: type, ev: ev, pen: subtype == 1 || stats.inProximity) { return nil }
        if type == .tabletProximity || subtype == 2 {
            let entering = ev.getIntegerValueField(.tabletProximityEventEnterProximity) != 0
            mutateStats { $0.inProximity = entering }
            output?.proximity(entering)
            // Hangi kalem: sürücünün araç kimliği (3D model seçimi; bkz. DeviceIdentity)
            if entering, let cb = Self.onToolProximity {
                let tool = Int(ev.getIntegerValueField(.tabletProximityEventVendorPointerType))
                if tool != 0 { cb(tool) }
            }
            if !entering {
                os_unfair_lock_lock(&lock); _touching = false; os_unfair_lock_unlock(&lock)
                endBrushDrag(at: ev.location)
                endHover()
                hsOrphan = nil
                resetStroke()
                if strokeOpen { strokeOpen = false; usage?.penUp(t: Double(ev.timestamp) / 1e9) }
            }
            return Unmanaged.passUnretained(ev)
        }
        guard type == .tabletPointer || subtype == 1 else { return Unmanaged.passUnretained(ev) }

        os_unfair_lock_lock(&lock)
        let enabled = _enabled, lut = _lut, smoothing = _smoothing
        os_unfair_lock_unlock(&lock)

        let raw = ev.getDoubleValueField(.tabletEventPointPressure)
        if let phase: PressureWatch.Phase = type == .leftMouseDown ? .down : type == .leftMouseDragged ? .drag : type == .leftMouseUp ? .up : nil,
           ev.getIntegerValueField(.eventSourceUnixProcessID) != Int64(getpid()) {
            let p = ev.location
            if pressureWatch.feed(phase, pressure: raw, t: Double(ev.timestamp) / 1e9, x: p.x, y: p.y) { onPressureLost?() }
        }
        var out = raw
        os_unfair_lock_lock(&lock); let boost = _boost; os_unfair_lock_unlock(&lock)
        if boost > 0, raw > 0 {
            let tx = ev.getDoubleValueField(.tabletEventTiltX), ty = ev.getDoubleValueField(.tabletEventTiltY)
            let m = min(1, (tx * tx + ty * ty).squareRoot())
            out = min(1, raw * (1 + boost * 1.5 * m))
            ev.setDoubleValueField(.tabletEventPointPressure, value: out)
            ev.setDoubleValueField(.mouseEventPressure, value: out)
        }
        if enabled {
            out = lut.map(out)
            if smoothing.pressure > 0 {
                out = pressureSmoother.filter(out, t: Double(ev.timestamp) / 1e9, tau: smoothing.pressureTau)
            }
            if out != raw {
                ev.setDoubleValueField(.tabletEventPointPressure, value: out)
                ev.setDoubleValueField(.mouseEventPressure, value: out)
            }
            let before = ev.location
            PenTrace.record("in", type, ev, note: "\(smoothing.mode)/\(smoothing.strength)/pd=\(penDown)")
            calibrateTablet(ev, screen: before)
            smooth(type: type, ev: ev, settings: smoothing)
            let after = ev.location
            if after != before { shiftTablet(ev, dx: after.x - before.x, dy: after.y - before.y) }
            if smoothing.mode != .off { RawTrail.record(ev.timestamp, raw: before, out: after) }
            PenTrace.record("out", type, ev)
        }
        let tx = ev.getDoubleValueField(.tabletEventTiltX), ty = ev.getDoubleValueField(.tabletEventTiltY)
        os_unfair_lock_lock(&lock); let sticky = _sticky | _held; os_unfair_lock_unlock(&lock)
        if sticky != 0, type != .tabletPointer {
            ev.flags = CGEventFlags(rawValue: ev.flags.rawValue | sticky)
        }
        observe(type: type, ev: ev, pressure: out, tiltX: tx, tiltY: ty)
        if let onFrame {
            let own = ev.getIntegerValueField(.eventSourceUnixProcessID) == Int64(getpid())
            let down = type == .leftMouseDown || type == .leftMouseDragged || (type == .tabletPointer && out > 0)
            onFrame(PenFrame(time: Double(ev.timestamp) / 1e9, location: ev.location, pressure: out, rawPressure: raw,
                             tiltX: tx, tiltY: ty, rotation: ev.getDoubleValueField(.tabletEventRotation),
                             down: down, kind: type, synthetic: own))
        }
        mutateStats {
            $0.rawPressure = raw; $0.outPressure = out; $0.tiltX = tx; $0.tiltY = ty; $0.penEvents += 1
        }
        if recordSamples, raw > 0 {
            os_unfair_lock_lock(&lock)
            if samples.count < 20000 { samples.append((ev.timestamp, raw, out)) }
            os_unfair_lock_unlock(&lock)
        }
        os_unfair_lock_lock(&lock); expectedOut = out; os_unfair_lock_unlock(&lock)
        return Unmanaged.passUnretained(ev)
    }

    /// Kalem yan düğmesi: basılınca bekler; 4 pt'den fazla sürüklenirse ⌃⌥ basılı sol sürüklemeye çevrilir
    /// (Photoshop'ta yatay = fırça boyutu, dikey = sertlik). Sürüklemeden bırakılırsa normal tık gönderilir.
    /// true dönerse olay yutulur.
    private func brushDrag(type: CGEventType, ev: CGEvent, pen: Bool) -> Bool {
        let isDown = type == .rightMouseDown || type == .otherMouseDown
        let isDrag = type == .rightMouseDragged || type == .otherMouseDragged
        let isUp = type == .rightMouseUp || type == .otherMouseUp
        guard isDown || isDrag || isUp else { return false }
        let btn = ev.getIntegerValueField(.mouseEventButtonNumber)
        if isDown {
            os_unfair_lock_lock(&lock); let want = _bdButton; os_unfair_lock_unlock(&lock)
            guard pen, let want, btn == want else { return false }
            bd = (ev.location, false, btn)
            return true
        }
        guard let s = bd, btn == s.button else { return false }
        let p = ev.location
        if isDrag {
            if !s.dragging {
                guard hypot(p.x - s.start.x, p.y - s.start.y) >= 4 else { return true }
                bd?.dragging = true
                postModifiers(down: true)
                postMouse(.leftMouseDown, at: s.start, flags: Self.ctrlOpt, button: 0)
            }
            postMouse(.leftMouseDragged, at: p, flags: Self.ctrlOpt, button: 0)
            return true
        }
        if s.dragging { endBrushDrag(at: p) } else {
            bd = nil
            let (d, u): (CGEventType, CGEventType) = s.button == 1 ? (.rightMouseDown, .rightMouseUp) : (.otherMouseDown, .otherMouseUp)
            postMouse(d, at: s.start, flags: 0, button: s.button)
            postMouse(u, at: s.start, flags: 0, button: s.button)
        }
        return true
    }

    /// Havada kaydırma: uç tablete değmezken seçilen yan düğme basılıyken kalem hareketi kaydırmaya çevrilir.
    /// Kalemi aşağı çekmek sayfayı aşağı çeker (Wacom'un kaydır/kaydır işlevi gibi, tutup sürükleme hissi); imleç yerinde kalır.
    /// Hareket etmeden bırakılırsa düğmenin normal tıkı gönderilir. true dönerse olay yutulur.
    private func hoverScroll(type: CGEventType, ev: CGEvent, pen: Bool) -> Bool {
        let isDown = type == .rightMouseDown || type == .otherMouseDown
        let isDrag = type == .rightMouseDragged || type == .otherMouseDragged
        let isUp = type == .rightMouseUp || type == .otherMouseUp
        // Sürücü havada düğme basılıyken hareketi "sürükleme" yerine "imleç hareketi" olarak da gönderebilir
        let isMove = type == .mouseMoved
        let isLeft = type == .leftMouseDown || type == .leftMouseDragged || type == .leftMouseUp
        guard isDown || isDrag || isUp || (isMove && hs != nil) || (isLeft && hs != nil) || (hsOrphan != nil && (isDrag || isUp)) else { return false }
        let btn = ev.getIntegerValueField(.mouseEventButtonNumber)
        HoverTrace.record(type, ev, note: hs == nil ? (hsOrphan != nil ? "artık" : "boş") : (hs!.moving ? "kayıyor" : "basılı"))
        // Kaydırma bitmiş ama düğme hâlâ basılı: kalan hareketler uygulamaya orta-sürükleme olarak gitmesin
        if hs == nil, let o = hsOrphan, btn == o {
            if isUp { hsOrphan = nil }
            return true
        }
        if isLeft, let st = hs {
            if st.moving {
                // Kaydırırken uç tablete bir an değebilir: kaydırma sürer, dokunuş çizime dönüşmez
                if type == .leftMouseDragged { var s2 = st; let d = hoverDelta(ev, &s2); hs = s2; queueScroll(dx: -d.dx, dy: -d.dy) }
                return true
            }
            // Henüz kaymadan uç değdi: kullanıcı çizmek istiyor; düğmenin kalan olayları yutulur
            hsOrphan = st.button
            hs = nil
            return false
        }
        if isDown {
            os_unfair_lock_lock(&lock); let want = _hsButton, mask = _hsMask, touching = _touching; os_unfair_lock_unlock(&lock)
            guard pen, let want, btn == want, !touching else { return false }
            // Maske bildirilmiyorsa (0) eski davranış: bu fare düğmesini gönderen her kalem düğmesi kaydırır
            let pressed = ev.getIntegerValueField(.tabletEventPointButtons)
            if let mask, pressed != 0, pressed & mask == 0 { return false }
            hs = HoverState(start: ev.location, last: ev.location, lastTab: tabPoint(ev), button: btn)
            return true
        }
        guard var st = hs, isMove || btn == st.button else { return false }
        if isDrag || isMove {
            let d = hoverDelta(ev, &st)
            st.travel += hypot(d.dx, d.dy)
            if !st.moving {
                guard st.travel >= 3 else { hs = st; return true }
                st.moving = true
                // Kaydırma boyunca imleç gizlenir (kalem onu taşımaya devam eder); bırakınca başlangıç noktasında görünür.
                // İmleci kalemden ayırmak (CGAssociate…) tablette ikinci bir hayalet imleç bırakıyordu.
                CursorHider.hide()
                startHoverOutput(at: st.start)
            }
            hs = st
            queueScroll(dx: -d.dx, dy: -d.dy)   // yön kullanıcıyla doğrulandı (2026-12-09)
            return true
        }
        endHover()
        if !st.moving {
            let (dn, up): (CGEventType, CGEventType) = st.button == 1 ? (.rightMouseDown, .rightMouseUp) : (.otherMouseDown, .otherMouseUp)
            postMouse(dn, at: st.start, flags: 0, button: st.button)
            postMouse(up, at: st.start, flags: 0, button: st.button)
        }
        return true
    }

    private func tabPoint(_ ev: CGEvent) -> (x: Double, y: Double)? {
        let x = Double(ev.getIntegerValueField(.tabletEventPointX)), y = Double(ev.getIntegerValueField(.tabletEventPointY))
        return x != 0 || y != 0 ? (x, y) : nil
    }

    /// Kalemin bir önceki olaydan bu yana ekran noktası cinsinden hareketi. İmleç sabitlenince olay konumu donabilir;
    /// bu yüzden önce tablet koordinatı (öğrenilmiş ölçekle), sonra konum, en son olayın kendi delta alanı kullanılır.
    private func hoverDelta(_ ev: CGEvent, _ st: inout HoverState) -> CGVector {
        let p = ev.location
        defer { st.last = p }
        if let t = tabPoint(ev) {
            defer { st.lastTab = t }
            if let a = st.lastTab, let kx = tabScale.x, let ky = tabScale.y {
                return CGVector(dx: (t.x - a.x) * kx, dy: (t.y - a.y) * ky)
            }
        }
        let dx = p.x - st.last.x, dy = p.y - st.last.y
        if dx != 0 || dy != 0 { return CGVector(dx: dx, dy: dy) }
        return CGVector(dx: Double(ev.getIntegerValueField(.mouseEventDeltaX)), dy: Double(ev.getIntegerValueField(.mouseEventDeltaY)))
    }

    /// Kaydırmayı bitirir; imleç bağını her durumda geri verir.
    private func endHover() {
        guard let st = hs else { return }
        hs = nil
        guard st.moving else { return }
        CGWarpMouseCursorPosition(st.start)
        CursorHider.show()
        hsQueue.async { [weak self] in
            guard let self else { return }
            self.hsActive = false
            self.hsVel = self.releaseVelocity()
            self.hsSamples.removeAll()
        }
    }

    private func queueScroll(dx: CGFloat, dy: CGFloat) {
        let t = DispatchTime.now().uptimeNanoseconds
        hsQueue.async { [weak self] in
            guard let self else { return }
            self.hsPending.dx += dx; self.hsPending.dy += dy
            self.hsSamples.append((t, CGVector(dx: dx, dy: dy)))
            self.hsSamples.removeAll { t &- $0.t > Self.flingWindow }
        }
    }

    private static let flingWindow: UInt64 = 100_000_000   // hız penceresi: 100 ms
    private static let flingMinSpeed: CGFloat = 400         // bunun altında bırakış = durma (nokta/sn)
    private static let flingMaxSpeed: CGFloat = 9000
    private static let flingDecay: CGFloat = 0.975          // 8 ms'lik karede (~macOS tekerlek ivmesine yakın süzülme)
    private static let flingStop: CGFloat = 25

    /// hsQueue'da: bırakma anındaki hız. Kalem bırakmadan önce durdurulduysa (son 50 ms hareket yok) süzülme yok.
    private func releaseVelocity() -> CGVector {
        let now = DispatchTime.now().uptimeNanoseconds
        let recent = hsSamples.filter { now &- $0.t <= Self.flingWindow }
        guard let first = recent.first, let last = recent.last, recent.count >= 2, now &- last.t <= 50_000_000 else { return .zero }
        let span = max(Double(now &- first.t) / 1e9, 0.03)
        var v = CGVector(dx: recent.reduce(0) { $0 + $1.d.dx } / span, dy: recent.reduce(0) { $0 + $1.d.dy } / span)
        let speed = hypot(v.dx, v.dy)
        guard speed >= Self.flingMinSpeed else { return .zero }
        if speed > Self.flingMaxSpeed { v.dx *= Self.flingMaxSpeed / speed; v.dy *= Self.flingMaxSpeed / speed }
        return v
    }

    /// Süren fırlatmayı keser (yeni basış ya da yeni kaydırma).
    private func stopGlide() {
        hsQueue.async { [weak self] in
            guard let self, !self.hsActive, self.hsVel != .zero else { return }
            self.hsVel = .zero; self.hsPending = .zero; self.hsFrac = .zero
        }
    }

    private func startHoverOutput(at p: CGPoint) {
        hsQueue.async { [weak self] in
            guard let self else { return }
            self.hsActive = true; self.hsAt = p
            self.hsVel = .zero; self.hsPending = .zero; self.hsFrac = .zero; self.hsSamples.removeAll()
            guard self.hsTimer == nil else { return }
            let t = DispatchSource.makeTimerSource(queue: self.hsQueue)
            t.schedule(deadline: .now(), repeating: .milliseconds(8), leeway: .milliseconds(1))
            t.setEventHandler { [weak self] in self?.drainScroll() }
            self.hsTimer = t
            t.resume()
        }
    }

    /// hsQueue'da: biriken mesafenin bir kısmını gönderir (kritik sönümlü yaklaşım; ~30 ms'lik paketler arasını doldurur).
    private func drainScroll() {
        if !hsActive, hsVel != .zero {
            hsPending.dx += hsVel.dx * 0.008; hsPending.dy += hsVel.dy * 0.008
            hsVel.dx *= Self.flingDecay; hsVel.dy *= Self.flingDecay
            if hypot(hsVel.dx, hsVel.dy) < Self.flingStop { hsVel = .zero }
        }
        let p = hsPending
        let small = abs(p.dx) < 0.6 && abs(p.dy) < 0.6
        let step = small ? p : CGVector(dx: p.dx * 0.3, dy: p.dy * 0.3)
        hsPending.dx -= step.dx; hsPending.dy -= step.dy
        hsFrac.dx += step.dx; hsFrac.dy += step.dy
        let ix = hsFrac.dx.rounded(.towardZero), iy = hsFrac.dy.rounded(.towardZero)
        hsFrac.dx -= ix; hsFrac.dy -= iy
        if ix != 0 || iy != 0 { postScroll(dx: ix, dy: iy, at: hsAt) }
        if !hsActive, small, hsVel == .zero {
            hsTimer?.cancel(); hsTimer = nil
            hsPending = .zero; hsFrac = .zero
        }
    }

    private func postScroll(dx: CGFloat, dy: CGFloat, at p: CGPoint) {
        let v = Int32(dy.rounded()), h = Int32(dx.rounded())
        guard v != 0 || h != 0,
              let e = CGEvent(scrollWheelEvent2Source: bdSource, units: .pixel, wheelCount: 2, wheel1: v, wheel2: h, wheel3: 0) else { return }
        e.location = p
        e.setIntegerValueField(.eventSourceUserData, value: Self.syntheticMarker)
        e.post(tap: .cgSessionEventTap)
    }

    /// Süren sürüklemeyi kapatır (düğme bırakıldı ya da kalem yakınlıktan çıktı).
    private func endBrushDrag(at p: CGPoint) {
        guard let s = bd else { return }
        bd = nil
        guard s.dragging else { return }
        postMouse(.leftMouseUp, at: p, flags: Self.ctrlOpt, button: 0)
        postModifiers(down: false)
    }

    private func postMouse(_ type: CGEventType, at p: CGPoint, flags: UInt64, button: Int64) {
        guard let e = CGEvent(mouseEventSource: bdSource, mouseType: type, mouseCursorPosition: p,
                              mouseButton: CGMouseButton(rawValue: UInt32(button)) ?? .left) else { return }
        e.flags = CGEventFlags(rawValue: flags)
        e.setIntegerValueField(.mouseEventButtonNumber, value: button)
        e.setIntegerValueField(.eventSourceUserData, value: Self.syntheticMarker)
        e.post(tap: .cgSessionEventTap)
    }

    /// Photoshop değiştiricileri tıktan önce görmeli: ⌃ ve ⌥ tuş olayları da gönderilir.
    private func postModifiers(down: Bool) {
        let ctrl = CGEventFlags.maskControl.rawValue
        let control: CGKeyCode = 59, option: CGKeyCode = 58
        let seq: [(CGKeyCode, UInt64)] = down ? [(control, ctrl), (option, Self.ctrlOpt)] : [(option, ctrl), (control, UInt64(0))]
        for (key, flags) in seq {
            guard let e = CGEvent(keyboardEventSource: bdSource, virtualKey: key, keyDown: down) else { continue }
            e.type = .flagsChanged
            e.flags = CGEventFlags(rawValue: flags)
            e.setIntegerValueField(.eventSourceUserData, value: Self.syntheticMarker)
            e.post(tap: .cgSessionEventTap)
        }
    }

    private func smooth(type: CGEventType, ev: CGEvent, settings: SmoothingSettings) {
        guard settings.mode != .off else { if penDown { resetStroke() }; return }
        if smoother.settings != settings { smoother.settings = settings; smoother.reset() }
        let loc = ev.location
        let t = Double(ev.timestamp) / 1e9
        switch type {
        case .leftMouseDown:
            smoother.reset(); penDown = true
            let o = smoother.filter(x: loc.x, y: loc.y, t: t)
            lastOut = CGPoint(x: o.x, y: o.y); lastRaw = loc
        case .leftMouseDragged:
            if !penDown { smoother.reset(); penDown = true }
            let o = smoother.filter(x: loc.x, y: loc.y, t: t)
            let p = CGPoint(x: o.x, y: o.y)
            if let last = lastOut {
                ev.setIntegerValueField(.mouseEventDeltaX, value: Int64((p.x - last.x).rounded()))
                ev.setIntegerValueField(.mouseEventDeltaY, value: Int64((p.y - last.y).rounded()))
            }
            ev.location = p
            lastOut = p; lastRaw = loc
        case .leftMouseUp:
            // Vuruş kalemin gerçek kalktığı noktada biter (iz geride kalmaz; Procreate'teki gibi uç yetişir)
            resetStroke()
        case .tabletPointer:
            // Ayrı tablet nokta olayı: vuruş sürerken son sabitleme kaydırması aynen uygulanır
            if penDown, let o = lastOut, let r = lastRaw { ev.location = CGPoint(x: loc.x + o.x - r.x, y: loc.y + o.y - r.y) }
        default:
            break
        }
    }

    /// Çıkış ve istatistik için: konum yumuşatılmış, basınç eğriden geçmiş değerdir.
    /// Kalem ucu tablete değiyor mu (yanlışlıkla basma koruması; her iş parçacığından okunur)
    var penTouching: Bool { os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }; return _touching }
    private var _touching = false

    private func observe(type: CGEventType, ev: CGEvent, pressure: Double, tiltX: Double, tiltY: Double) {
        let loc = ev.location
        let down: Bool
        switch type {
        case .leftMouseDown, .leftMouseDragged: down = true
        case .leftMouseUp, .mouseMoved: down = false
        default: down = pressure > 0
        }
        if type != .tabletPointer { os_unfair_lock_lock(&lock); _touching = down; os_unfair_lock_unlock(&lock) }
        output?.ingest(pressure: down ? pressure : 0, tiltX: tiltX, tiltY: tiltY, location: loc, down: down)
        guard let usage else { return }
        let t = Double(ev.timestamp) / 1e9
        if down {
            if !strokeOpen { strokeOpen = true; usage.penDown(loc, t: t) } else { usage.penMove(loc) }
        } else if strokeOpen {
            strokeOpen = false; usage.penUp(t: t)
        }
    }

    private func resetStroke() { penDown = false; lastOut = nil; lastRaw = nil; smoother.reset(); pressureSmoother.reset() }

    /// Ham ekran konumu ile tablet koordinatı çiftlerinden eksen başına ölçek öğrenir (ekran pt / tablet birimi).
    private func calibrateTablet(_ ev: CGEvent, screen: CGPoint) {
        let tx = Double(ev.getIntegerValueField(.tabletEventPointX)), ty = Double(ev.getIntegerValueField(.tabletEventPointY))
        guard tx != 0 || ty != 0 else { return }
        func learn(_ t: Double, _ s: Double, _ anchor: inout (t: Double, s: Double)?, _ scale: inout Double?) {
            guard let a = anchor else { anchor = (t, s); return }
            let dt = t - a.t, ds = s - a.s
            guard abs(dt) > 1500, abs(ds) > 15 else { return }
            let k = ds / dt
            scale = scale.map { abs(($0 - k) / $0) > 0.25 ? k : $0 * 0.7 + k * 0.3 } ?? k   // eşleme değişince hemen uyar
            anchor = (t, s)
        }
        learn(tx, Double(screen.x), &tabAnchor.x, &tabScale.x)
        learn(ty, Double(screen.y), &tabAnchor.y, &tabScale.y)
    }

    /// Ekrandaki kaydırmayı tablet koordinatına da yansıtır.
    private func shiftTablet(_ ev: CGEvent, dx: CGFloat, dy: CGFloat) {
        guard let kx = tabScale.x, let ky = tabScale.y, kx != 0, ky != 0 else { return }
        let tx = Double(ev.getIntegerValueField(.tabletEventPointX)), ty = Double(ev.getIntegerValueField(.tabletEventPointY))
        guard tx != 0 || ty != 0 else { return }
        ev.setIntegerValueField(.tabletEventPointX, value: Int64((tx + Double(dx) / kx).rounded()))
        ev.setIntegerValueField(.tabletEventPointY, value: Int64((ty + Double(dy) / ky).rounded()))
    }

    private func verify(type: CGEventType, event ev: CGEvent) {
        let subtype = ev.getIntegerValueField(.mouseEventSubtype)
        PenTrace.record("final", type, ev)
        guard type == .tabletPointer || subtype == 1 else { return }
        let delivered = ev.getDoubleValueField(.tabletEventPointPressure)
        os_unfair_lock_lock(&lock)
        let expected = expectedOut
        _stats.deliveredPressure = delivered
        if expected >= 0 {
            if abs(delivered - expected) < 0.002 { _stats.verifiedEvents += 1 } else { _stats.mismatchEvents += 1 }
        }
        os_unfair_lock_unlock(&lock)
    }

    private func mutateStats(_ f: (inout Stats) -> Void) {
        os_unfair_lock_lock(&lock); f(&_stats); os_unfair_lock_unlock(&lock)
    }
}

/// Tek bir kalem olayı (CG global koordinat: sol üst köşe orijin).
struct PenFrame {
    var time: Double
    var location: CGPoint
    /// Eğriden geçmiş basınç (uygulamaların aldığı) ve ham basınç, 0…1
    var pressure: Double
    var rawPressure: Double
    /// −1…1 (macOS tablet eğim alanları)
    var tiltX: Double, tiltY: Double
    /// Derece (destekleyen kalemlerde; Pro Pen 3 için genelde 0)
    var rotation: Double
    var down: Bool
    var kind: CGEventType
    /// Companion'ın kendi ürettiği olay (oynatma) mı
    var synthetic: Bool
}



/// Sabitlemenin etkisini görmek için: son kalem olaylarının ham (elin çizdiği) ve çıkan (uygulamaya giden) konumu.
/// Test alanı, NSEvent zaman damgasıyla eşleştirip ham çizgiyi gri, çıkanı renkli çizer.
enum RawTrail {
    private static var lock = os_unfair_lock()
    nonisolated(unsafe) private static var ring: [(ts: UInt64, raw: CGPoint, out: CGPoint)] = []
    static func record(_ ts: UInt64, raw: CGPoint, out: CGPoint) {
        os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }
        ring.append((ts, raw, out)); if ring.count > 256 { ring.removeFirst(ring.count - 256) }
    }
    /// Ham konum − çıkan konum (CG koordinatı; y aşağı)
    static func offset(for ts: UInt64) -> CGVector? {
        os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }
        guard let r = ring.last(where: { $0.ts == ts }) else { return nil }
        return CGVector(dx: r.raw.x - r.out.x, dy: r.raw.y - r.out.y)
    }
}


/// Arka plandaki uygulamadan imleci gizleyip gösterir. macOS bunu normalde yalnız öndeki uygulamaya izin verir;
/// "SetsCursorInBackground" bağlantı özelliği (CoreGraphics'in özel işlevi, çalışma anında aranır) bunu açar.
/// Gizleme sayacı dengeli tutulur: show() fazladan çağrılırsa bir şey yapmaz.
enum CursorHider {
    private static var hidden = false
    private static let enableBackground: Void = {
        typealias ConnFn = @convention(c) () -> Int32
        typealias SetFn = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32
        guard let h = dlopen(nil, RTLD_LAZY),
              let c = dlsym(h, "_CGSDefaultConnection") ?? dlsym(h, "CGSMainConnectionID"),
              let f = dlsym(h, "CGSSetConnectionProperty") else { return }
        let cid = unsafeBitCast(c, to: ConnFn.self)()
        _ = unsafeBitCast(f, to: SetFn.self)(cid, cid, "SetsCursorInBackground" as CFString, kCFBooleanTrue)
    }()
    static func hide() {
        DispatchQueue.main.async {
            _ = enableBackground
            guard !hidden else { return }
            hidden = true
            CGDisplayHideCursor(CGMainDisplayID())
        }
    }
    static func show() {
        DispatchQueue.main.async {
            guard hidden else { return }
            hidden = false
            CGDisplayShowCursor(CGMainDisplayID())
        }
    }
}

/// Havada kaydırma tanısı: açıkken son 400 düğme/hareket olayı ~/Library/Logs/WacomCompanion/hover-trace.csv dosyasına yazılır.
enum HoverTrace {
    private static var lock = os_unfair_lock()
    nonisolated(unsafe) private static var lines: [String] = []
    nonisolated(unsafe) private static var lastSave = 0.0
    static let url: URL = {
        let d = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/WacomCompanion")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d.appendingPathComponent("hover-trace.csv")
    }()
    static func record(_ type: CGEventType, _ ev: CGEvent, note: String) {
        let l = ev.location
        let line = String(format: "%.3f,%d,%lld,%lld,%.1f,%.1f,%lld,%lld,%lld,%lld,%.3f,%lld,%@,%lld", Double(ev.timestamp) / 1e9, Int(type.rawValue),
                          ev.getIntegerValueField(.mouseEventSubtype), ev.getIntegerValueField(.mouseEventButtonNumber), l.x, l.y,
                          ev.getIntegerValueField(.tabletEventPointX), ev.getIntegerValueField(.tabletEventPointY),
                          ev.getIntegerValueField(.mouseEventDeltaX), ev.getIntegerValueField(.mouseEventDeltaY),
                          ev.getDoubleValueField(.tabletEventPointPressure),
                          ev.getIntegerValueField(.eventSourceUnixProcessID), note,
                          ev.getIntegerValueField(.tabletEventPointButtons))
        os_unfair_lock_lock(&lock)
        lines.append(line); if lines.count > 400 { lines.removeFirst(lines.count - 400) }
        let now = Date().timeIntervalSince1970
        let save = now - lastSave > 1
        if save { lastSave = now }
        let copy = save ? lines : []
        os_unfair_lock_unlock(&lock)
        if save { try? ("t,type,subtype,button,x,y,tabX,tabY,dX,dY,tabletPressure,srcPID,state,penButtons\n" + copy.joined(separator: "\n")).write(to: url, atomically: true, encoding: .utf8) }
    }
}

/// Tanı: `--pen-trace` ile açılınca, Companion dışındaki bir uygulamaya giden ilk 3000 kalem/fare olayını
/// üç noktada (bizden önce, bizden sonra, zincirin sonunda) CSV olarak yazar: NSTemporaryDirectory()/companion-pentrace.csv
enum PenTrace {
    static let enabled = CommandLine.arguments.contains("--pen-trace")
    private static var lock = os_unfair_lock()
    nonisolated(unsafe) private static var lines: [String] = []
    nonisolated(unsafe) private static var written = false
    static func record(_ stage: String, _ type: CGEventType, _ ev: CGEvent, note: String = "") {
        // Havada gezinme (mouseMoved) kaydedilmez: dosya yalnız gerçek vuruşlarla dolsun
        guard enabled, type != .mouseMoved else { return }
        let target = ev.getIntegerValueField(.eventTargetUnixProcessID)
        guard target != Int64(getpid()) else { return }
        let l = ev.location
        let line = [stage, "\(type.rawValue)", "\(ev.getIntegerValueField(.mouseEventSubtype))", "\(ev.timestamp)",
                    String(format: "%.2f", l.x), String(format: "%.2f", l.y),
                    "\(ev.getIntegerValueField(.tabletEventPointX))", "\(ev.getIntegerValueField(.tabletEventPointY))",
                    String(format: "%.3f", ev.getDoubleValueField(.tabletEventPointPressure)),
                    "\(ev.getIntegerValueField(.mouseEventDeltaX))", "\(ev.getIntegerValueField(.mouseEventDeltaY))",
                    "\(ev.getIntegerValueField(.eventSourceUnixProcessID))", "\(target)", note].joined(separator: ",")
        os_unfair_lock_lock(&lock)
        if lines.count < 9000 { lines.append(line) }
        // Her 600 satırda bir de yazılır (az çizilse de dosya oluşsun); 9000'de durur
        let flush = !written && (lines.count >= 9000 || lines.count % 600 == 0)
        if lines.count >= 9000 { written = true }
        let copy = flush ? lines : []
        os_unfair_lock_unlock(&lock)
        if flush { save(copy) }
    }
    static func flushNow() {
        os_unfair_lock_lock(&lock); let copy = lines; os_unfair_lock_unlock(&lock)
        save(copy)
    }
    private static func save(_ l: [String]) {
        let head = "stage,type,subtype,ts,x,y,tabX,tabY,pressure,dX,dY,srcPID,targetPID,note\n"
        try? (head + l.joined(separator: "\n")).write(toFile: NSTemporaryDirectory() + "companion-pentrace.csv", atomically: true, encoding: .utf8)
    }
}
