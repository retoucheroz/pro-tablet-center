import AppKit
import CompanionCore
import CoreGraphics
import os

/// Wacom_IOManager'ın gönderdiği tuş vuruşlarını (ExpressKey/kadran atamaları) yakalar ve kural motoruna verir.
/// Gerçek klavye olayları (kaynak PID farklı) hiç değiştirilmez. Kendi gönderdiğimiz olaylar da kaynak PID'den tanınır.
final class TabletKeyInterceptor {
    struct Seen: Identifiable { let id = UUID(); let chord: KeyChord; let app: String?; let result: String; let time: Date; var press = false }

    let runner: ActionRunner
    init(runner: ActionRunner) { self.runner = runner }
    var onLearned: ((KeyChord) -> Void)?
    var onSeen: ((Seen, Int) -> Void)?   // (olay, aktif katman)

    private var lock = os_unfair_lock()
    private var engine = TabletKeyEngine()
    private var enabled = true
    private var learning = false
    private var appID: String?
    private var swallowUps = Set<Int>()
    private var pidCache: [Int64: Bool] = [:]
    private let ownPID = Int64(getpid())

    private var tap: CFMachPort?
    private var runLoop: CFRunLoop?
    private var timer: CFRunLoopTimer?

    var isActive: Bool { tap != nil }

    func update(rules: [TabletKeyRule], enabled: Bool) {
        let toggles = Set(rules.filter { r in
            [r.tap, r.doubleTap, r.longPress].contains { $0 == .command(.togglePenOnly) }
        }.map(\.trigger.keyCode))
        os_unfair_lock_lock(&lock); engine.rules = rules; self.enabled = enabled; penOnlyKeys = toggles; os_unfair_lock_unlock(&lock)
    }

    // MARK: Yanlışlıkla basma koruması
    /// Kalemin durumu (dokunuyor, yakın): AppModel bağlar, tap iş parçacığında çağrılır
    var penState: (() -> (touching: Bool, near: Bool))?
    private var guardMode = KeyGuardMode.off
    private var penOnly = false
    /// "Yalnız kalem" komutuna bağlı tuşlar: kilitliyken de çalışır (yoksa kilit açılamaz)
    private var penOnlyKeys = Set<Int>()
    func setGuard(_ m: KeyGuardMode) { os_unfair_lock_lock(&lock); guardMode = m; os_unfair_lock_unlock(&lock) }
    func setPenOnly(_ on: Bool) { os_unfair_lock_lock(&lock); penOnly = on; os_unfair_lock_unlock(&lock) }
    func setApp(_ id: String?) { os_unfair_lock_lock(&lock); appID = id; os_unfair_lock_unlock(&lock) }
    func setLearning(_ on: Bool) { os_unfair_lock_lock(&lock); learning = on; os_unfair_lock_unlock(&lock) }
    var layer: Int { os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }; return engine.layer }

    @discardableResult
    func start() -> Bool {
        if tap != nil { return true }
        let sem = DispatchSemaphore(value: 0)
        var ok = false
        let t = Thread { [weak self] in
            guard let self else { sem.signal(); return }
            let me = Unmanaged.passUnretained(self).toOpaque()
            let mask: CGEventMask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
            if let tp = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: mask, callback: { _, type, ev, ctx in
                Unmanaged<TabletKeyInterceptor>.fromOpaque(ctx!).takeUnretainedValue().handle(type, ev)
            }, userInfo: me) {
                CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, tp, 0), .commonModes)
                CGEvent.tapEnable(tap: tp, enable: true)
                self.tap = tp; ok = true
            }
            self.runLoop = CFRunLoopGetCurrent()
            sem.signal()
            if ok { CFRunLoopRun() }
        }
        t.name = "WacomCompanion.TabletKeys"; t.qualityOfService = .userInteractive; t.start()
        sem.wait()
        return ok
    }

    // MARK: Tap iş parçacığı

    private func isWacom(_ pid: Int64) -> Bool {
        if pid <= 0 || pid == ownPID { return false }
        if let v = pidCache[pid] { return v }
        var buf = [CChar](repeating: 0, count: 256)
        proc_name(Int32(pid), &buf, 256)
        let v = String(cString: buf).hasPrefix("Wacom_IOManager")
        pidCache[pid] = v
        return v
    }

    private func handle(_ type: CGEventType, _ ev: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(ev)
        }
        guard isWacom(ev.getIntegerValueField(.eventSourceUnixProcessID)) else { return Unmanaged.passUnretained(ev) }
        let code = Int(ev.getIntegerValueField(.keyboardEventKeycode))
        if type == .keyUp {
            let chord = KeyChord(keyCode: code, modifiers: ev.flags.rawValue)
            os_unfair_lock_lock(&lock)
            let s = swallowUps.remove(code) != nil
            let o = engine.handleUp(chord, at: Double(ev.timestamp) / 1e9)
            let deadline = engine.nextDeadline
            let layerNow = engine.layer
            os_unfair_lock_unlock(&lock)
            if !o.isEmpty {
                execute(o, trigger: chord)
                let seen = Seen(chord: chord, app: nil, result: "bırakıldı: " + o.map(Self.describe).joined(separator: ", "), time: Date())
                DispatchQueue.main.async { self.onSeen?(seen, layerNow) }
            }
            scheduleTick(deadline)
            return s ? nil : Unmanaged.passUnretained(ev)
        }
        let chord = KeyChord(keyCode: code, modifiers: ev.flags.rawValue)
        let t = Double(ev.timestamp) / 1e9

        os_unfair_lock_lock(&lock)
        if learning {
            learning = false; swallowUps.insert(code)
            os_unfair_lock_unlock(&lock)
            DispatchQueue.main.async { self.onLearned?(chord) }
            return nil
        }
        guard enabled else { os_unfair_lock_unlock(&lock); return Unmanaged.passUnretained(ev) }
        let repeatKey = ev.getIntegerValueField(.keyboardEventAutorepeat) != 0 || engine.isHolding(code)
        if !repeatKey, !penOnlyKeys.contains(code), penOnly || guardMode != .off {
            let st = guardMode != .off ? penState?() : nil
            let reason: String? = penOnly ? "yalnız kalem açık"
                : (st.map { guardMode.blocks(touching: $0.touching, near: $0.near) } ?? false) ? "kalem tablette" : nil
            if let reason {
                swallowUps.insert(code)
                let layerNow = engine.layer, appNow = appID
                os_unfair_lock_unlock(&lock)
                let seen = Seen(chord: chord, app: appNow, result: "yok sayıldı: " + reason, time: Date())
                DispatchQueue.main.async { self.onSeen?(seen, layerNow) }
                return nil
            }
        }
        let app = appID
        let outputs = engine.handle(chord, at: t, app: app)
        let deadline = engine.nextDeadline
        let layerNow = engine.layer
        let pass = outputs.contains(.passThrough) || outputs.contains { if case .perform(.passThrough, _) = $0 { return true }; return false }
        if !pass { swallowUps.insert(code) }
        os_unfair_lock_unlock(&lock)

        execute(outputs, trigger: chord)
        scheduleTick(deadline)
        let desc = outputs.map(Self.describe).joined(separator: ", ")
        let seen = Seen(chord: chord, app: app, result: desc, time: Date(), press: true)
        DispatchQueue.main.async { self.onSeen?(seen, layerNow) }
        return pass ? Unmanaged.passUnretained(ev) : nil
    }

    private func scheduleTick(_ deadline: Double?) {
        if let timer { CFRunLoopTimerInvalidate(timer); self.timer = nil }
        guard let deadline, let rl = runLoop else { return }
        let nowUp = Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e9
        let fire = CFAbsoluteTimeGetCurrent() + max(0, deadline - nowUp) + 0.005
        let tm = CFRunLoopTimerCreateWithHandler(nil, fire, 0, 0, 0) { [weak self] _ in
            guard let self else { return }
            os_unfair_lock_lock(&self.lock)
            let o = self.engine.tick(now: Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e9 + 0.001)
            let next = self.engine.nextDeadline
            let layerNow = self.engine.layer
            os_unfair_lock_unlock(&self.lock)
            self.execute(o, trigger: nil)
            if !o.isEmpty {
                let seen = Seen(chord: KeyChord(keyCode: -1, modifiers: 0), app: nil,
                                result: "zamanlayıcı: " + o.map(Self.describe).joined(separator: ", "), time: Date())
                DispatchQueue.main.async { self.onSeen?(seen, layerNow) }
            }
            self.scheduleTick(next)
        }
        CFRunLoopAddTimer(rl, tm, .commonModes)
        timer = tm
    }

    // MARK: Eylemler

    private func execute(_ outputs: [TabletKeyEngine.Output], trigger: KeyChord?) {
        for o in outputs {
            switch o {
            case .perform(let action, let times): runner.run(action, times: times, trigger: trigger)
            case .holdBegin(let h): runner.hold(h, down: true)
            case .holdEnd(let h): runner.hold(h, down: false)
            default: break
            }
        }
    }

    static func describe(_ o: TabletKeyEngine.Output) -> String {
        switch o {
        case .swallow: return "bekletildi/yutuldu"
        case .passThrough: return "Wacom tuşu geçti"
        case .perform(let a, let n): return n > 1 ? "\(a.title) ×\(n)" : a.title
        case .holdBegin(let h): return "basılı: \(h.title)"
        case .holdEnd(let h): return "bırakıldı: \(h.title)"
        }
    }
}
