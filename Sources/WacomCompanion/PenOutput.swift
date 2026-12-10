import CompanionCore
import CoreGraphics
import CoreMIDI
import Foundation
import Network
import os

/// Kalem verisini sanal MIDI kaynağına ("Pro Tablet Center") ve OSC (UDP) hedefine gönderir.
/// Tap iş parçacığı yalnız son örneği kilit altında bırakır; gönderim kendi kuyruğunda, sabit hızda yapılır.
final class PenOutput {
    struct Status: Equatable {
        var midiActive = false, oscActive = false
        var midiMessages = 0, oscMessages = 0
        var error: String?
    }

    static let sourceName = "Pro Tablet Center"

    private let q = DispatchQueue(label: "WacomCompanion.PenOutput", qos: .userInteractive)
    private var lock = os_unfair_lock()

    // Kilit altında (tap iş parçacığı ↔ çıkış kuyruğu)
    private var enabled = false
    private var latest: (PenSample, Bool)?
    private var transitions: [(PenSample, Bool)] = []
    private var lastDown = false, lastProx = false
    private var lastSample = PenSample()
    private var bounds = CGRect(x: 0, y: 0, width: 1, height: 1)
    private var _status = Status()

    // Yalnız çıkış kuyruğunda
    private var settings = OutputSettings()
    private var encoder = PenOutputEncoder(settings: OutputSettings())
    private var timer: DispatchSourceTimer?
    private var midiClient = MIDIClientRef()
    private var midiSource = MIDIEndpointRef()
    private var connection: NWConnection?
    private var connectionKey = ""
    private var boundsAge = 0

    var status: Status { os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }; return _status }

    func configure(_ s: OutputSettings) {
        if s.anyEnabled { refreshBounds() }   // ilk örnek doğru alana göre normalleşsin
        os_unfair_lock_lock(&lock); enabled = s.anyEnabled; os_unfair_lock_unlock(&lock)
        q.async { self.apply(s) }
    }

    // MARK: Tap iş parçacığından

    /// `location`: genel ekran koordinatı (sol üst orijin).
    func ingest(pressure: Double, tiltX: Double, tiltY: Double, location: CGPoint, down: Bool) {
        os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }
        guard enabled else { return }
        let b = bounds
        let s = PenSample(pressure: pressure, tiltX: tiltX, tiltY: tiltY,
                          x: (location.x - b.minX) / b.width, y: (location.y - b.minY) / b.height, down: down)
        if down != lastDown || !lastProx { transitions.append((s, true)) }
        lastDown = down; lastProx = true; lastSample = s
        latest = (s, true)
    }

    func proximity(_ inside: Bool) {
        os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }
        guard enabled, inside != lastProx else { return }
        lastProx = inside
        if !inside { lastDown = false; var s = lastSample; s.down = false; s.pressure = 0; transitions.append((s, false)); latest = nil }
    }

    // MARK: Eylem olarak tek seferlik gönderim

    func send(_ e: OutputEvent) {
        q.async {
            let m = self.encoder.encode(e)
            if let on = m.midiOn { self.sendMIDI([on]) }
            if let off = m.midiOff {
                self.q.asyncAfter(deadline: .now() + 0.1) { self.sendMIDI([off]) }
            }
            if let o = m.osc { self.sendOSC([o]) }
            if self.midiSource == 0, m.midiOn != nil { self.setError("MIDI kapalı: Ayarlar › Çıkış'tan açın") }
            if self.connection == nil, m.osc != nil { self.setError("OSC kapalı: Ayarlar › Çıkış'tan açın") }
        }
    }

    // MARK: Çıkış kuyruğu

    private func apply(_ s: OutputSettings) {
        settings = s
        encoder.settings = s
        encoder.reset()
        setError(nil)

        if s.midiEnabled { openMIDI() } else { closeMIDI() }

        let key = "\(s.oscHost):\(s.oscPort)"
        if s.oscEnabled {
            if connection == nil || key != connectionKey { openOSC(host: s.oscHost, port: s.oscPort); connectionKey = key }
        } else {
            connection?.cancel(); connection = nil; connectionKey = ""
        }
        updateStatus { $0.midiActive = self.midiSource != 0; $0.oscActive = self.connection != nil }

        timer?.cancel(); timer = nil
        guard s.anyEnabled else { return }
        refreshBounds()
        let t = DispatchSource.makeTimerSource(queue: q)
        let hz = min(max(s.rateHz, 10), 500)
        t.schedule(deadline: .now(), repeating: 1.0 / Double(hz), leeway: .milliseconds(1))
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t
    }

    private func tick() {
        boundsAge += 1
        if boundsAge > settings.rateHz * 2 { boundsAge = 0; refreshBounds() }
        os_unfair_lock_lock(&lock)
        let tr = transitions, l = latest
        transitions = []; latest = nil
        os_unfair_lock_unlock(&lock)
        for (s, prox) in tr { flush(encoder.encode(s, inProximity: prox)) }
        if let (s, prox) = l { flush(encoder.encode(s, inProximity: prox)) }
    }

    private func flush(_ b: PenOutputEncoder.Batch) {
        if !b.midi.isEmpty { sendMIDI(b.midi) }
        if !b.osc.isEmpty { sendOSC(b.osc) }
    }

    private func refreshBounds() {
        var n: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &n)
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(n))
        CGGetActiveDisplayList(n, &ids, &n)
        let u = ids.map { CGDisplayBounds($0) }.reduce(CGRect.null) { $0.union($1) }
        guard !u.isNull, u.width > 0, u.height > 0 else { return }
        os_unfair_lock_lock(&lock); bounds = u; os_unfair_lock_unlock(&lock)
    }

    // MARK: MIDI

    private func openMIDI() {
        guard midiSource == 0 else { return }
        if midiClient == 0 {
            let st = MIDIClientCreateWithBlock(Self.sourceName as CFString, &midiClient, nil)
            guard st == noErr else { setError("MIDI istemcisi açılamadı (\(st))"); return }
        }
        let st = MIDISourceCreateWithProtocol(midiClient, Self.sourceName as CFString, ._1_0, &midiSource)
        guard st == noErr else { midiSource = 0; setError("MIDI kaynağı açılamadı (\(st))"); return }
        // Sabit kimlik: DAW'lar kaynağı yeniden açılışta tanır.
        MIDIObjectSetIntegerProperty(midiSource, kMIDIPropertyUniqueID, 0x5743_4D31)
        MIDIObjectSetStringProperty(midiSource, kMIDIPropertyManufacturer, "Pro Tablet Center" as CFString)
    }

    private func closeMIDI() {
        guard midiSource != 0 else { return }
        MIDIEndpointDispose(midiSource); midiSource = 0
    }

    private func sendMIDI(_ msgs: [[UInt8]]) {
        guard midiSource != 0 else { return }
        for m in msgs where m.count == 3 {
            var list = MIDIEventList()
            let pkt = MIDIEventListInit(&list, ._1_0)
            var w = MIDIBytes.ump(m)
            _ = MIDIEventListAdd(&list, MemoryLayout<MIDIEventList>.size, pkt, 0, 1, &w)
            MIDIReceivedEventList(midiSource, &list)
        }
        updateStatus { $0.midiMessages += msgs.count }
    }

    // MARK: OSC

    private func openOSC(host: String, port: Int) {
        connection?.cancel(); connection = nil
        guard !host.isEmpty, let p = NWEndpoint.Port(rawValue: UInt16(clamping: max(1, min(port, 65535)))) else {
            setError("OSC hedefi geçersiz"); return
        }
        let c = NWConnection(host: NWEndpoint.Host(host), port: p, using: .udp)
        c.stateUpdateHandler = { [weak self] st in
            if case .failed(let e) = st { self?.setError("OSC bağlantısı: \(e.localizedDescription)") }
        }
        c.start(queue: q)
        connection = c
    }

    private func sendOSC(_ msgs: [Data]) {
        guard let c = connection else { return }
        for m in msgs { c.send(content: m, completion: .idempotent) }
        updateStatus { $0.oscMessages += msgs.count }
    }

    // MARK: Durum

    private func setError(_ e: String?) { updateStatus { $0.error = e } }
    private func updateStatus(_ f: (inout Status) -> Void) { os_unfair_lock_lock(&lock); f(&_status); os_unfair_lock_unlock(&lock) }
}

/// Kalem/tuş olaylarından kullanım istatistiği toplar; dakikada bir diske yazar.
final class UsageCollector {
    private var lock = os_unfair_lock()
    private var recorder: UsageRecorder
    private var app: String?
    private let store: UsageStore
    private let saveQueue = DispatchQueue(label: "WacomCompanion.Usage", qos: .utility)

    init(store: UsageStore = UsageStore(url: UsageStore.defaultURL)) {
        self.store = store
        recorder = UsageRecorder(stats: store.load())
    }

    var stats: UsageStats { with { $0.stats } }

    func setApp(_ id: String?, name: String?) {
        with { r in
            app = id
            if let id, let name { r.setName(name, for: id) }
        }
    }

    // Tap iş parçacığından
    func penDown(_ p: CGPoint, t: Double) { with { $0.penDown(app: app, x: p.x, y: p.y, t: t) } }
    func penMove(_ p: CGPoint) { with { $0.penMove(x: p.x, y: p.y) } }
    func penUp(t: Double) { with { $0.penUp(t: t) } }

    func key(_ name: String, app a: String?) { with { $0.key(name, app: a ?? app) } }
    func action(_ title: String) { with { $0.action(title) } }
    func reset() { with { $0.reset() }; saveIfNeeded() }

    func saveIfNeeded() {
        let snapshot: UsageStats? = with { r in
            guard r.dirty else { return nil }
            r.markSaved(); return r.stats
        }
        guard let s = snapshot else { return }
        let st = store
        saveQueue.async { do { try st.save(s) } catch { NSLog("WacomCompanion istatistik kayıt hatası: \(error)") } }
    }

    /// Çıkışta: kuyruğu bekleyerek yazar.
    func saveSync() { saveIfNeeded(); saveQueue.sync {} }

    private func with<T>(_ f: (inout UsageRecorder) -> T) -> T {
        os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }
        return f(&recorder)
    }
}
