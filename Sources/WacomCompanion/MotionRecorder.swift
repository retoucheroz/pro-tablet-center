import AppKit
import CompanionCore
import SwiftUI

/// Kalem hareketini kaydeder ve uyarlayarak oynatır.
/// Kayıt: EventPipeline'ın kalem olayları (Companion'ın kendi ürettikleri hariç), referans dikdörtgene göre 0…1.
/// Oynatma: o anki referans (öndeki uygulamanın penceresi / imlecin ekranı / tüm ekranlar) bulunur, noktalar ona ölçeklenir
/// ve basınç + eğim taşıyan tablet olayları olarak gönderilir. Gerçek kalem hareket ederse oynatma durur.
@MainActor
final class MotionRecorder: ObservableObject {
    static let shared = MotionRecorder()

    enum State: Equatable { case idle, countdown(Int), recording(Double), playing(String, Double) }

    @Published private(set) var recordings: [MotionRecording] = []
    @Published private(set) var state: State = .idle
    @Published var reference: MotionRecording.Reference = .window
    @Published var lastMessage: String?

    private let store = MotionStore(url: SettingsStore.defaultURL.deletingLastPathComponent().appendingPathComponent("motions.json"))
    nonisolated private let lock = NSLock()
    nonisolated(unsafe) private var buffer: [(t: Double, x: Double, y: Double, p: Double, tx: Double, ty: Double, down: Bool)] = []
    nonisolated(unsafe) private var capturing = false
    nonisolated(unsafe) private var playing = false
    nonisolated(unsafe) private var abortPlayback = false
    private var refRect: CGRect = .zero
    private var refApp: String?
    private var startTime = Date()
    private var timer: Timer?

    init() { recordings = store.load() }

    /// EventPipeline'dan (tap iş parçacığı) gelir.
    nonisolated func ingest(_ f: PenFrame) {
        lock.lock(); defer { lock.unlock() }
        if playing, !f.synthetic { abortPlayback = true }           // kullanıcı kalemi oynattıysa oynatmayı bırak
        guard capturing, !f.synthetic else { return }
        buffer.append((f.time, Double(f.location.x), Double(f.location.y), f.down ? f.pressure : 0, f.tiltX, f.tiltY, f.down))
    }

    // MARK: Kayıt

    func toggleRecording() {
        switch state {
        case .recording: stopRecording()
        case .idle: startRecording(countdown: 3)
        default: break
        }
    }

    func startRecording(countdown: Int) {
        guard state == .idle else { return }
        state = .countdown(countdown)
        var n = countdown
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { t.invalidate(); return }
                n -= 1
                if n > 0 { self.state = .countdown(n); NSSound(named: "Tink")?.play(); return }
                t.invalidate()
                self.beginCapture()
            }
        }
    }

    private func beginCapture() {
        let r = Self.currentReference(reference)
        refRect = r.rect; refApp = r.app
        lock.lock(); buffer = []; capturing = true; lock.unlock()
        startTime = Date()
        state = .recording(0)
        NSSound(named: "Pop")?.play()
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, case .recording = self.state else { return }
                self.state = .recording(Date().timeIntervalSince(self.startTime))
            }
        }
    }

    func stopRecording() {
        timer?.invalidate()
        lock.lock(); capturing = false; let raw = buffer; buffer = []; lock.unlock()
        state = .idle
        // Sondaki kalemsiz bekleme ve baştaki havadaki hareket kırpılır
        guard let firstDown = raw.firstIndex(where: \.down), let lastDown = raw.lastIndex(where: \.down) else {
            lastMessage = "Kayıt boş: kalemle tablete dokunarak çizin"; return
        }
        let trimmed = Array(raw[max(0, firstDown - 1)...min(raw.count - 1, lastDown + 1)])
        let samples = MotionRecording.normalize(trimmed, in: (Double(refRect.minX), Double(refRect.minY), Double(refRect.width), Double(refRect.height)))
        var rec = MotionRecording(name: "Hareket \(recordings.count + 1)", reference: reference, appBundleID: refApp, samples: samples)
        rec.recordedSize = [Double(refRect.width), Double(refRect.height)]
        recordings.insert(rec, at: 0)
        save()
        NSSound(named: "Glass")?.play()
        lastMessage = "Kaydedildi: \(rec.name) · \(String(format: "%.1f", rec.duration)) sn · \(rec.strokeCount) çizgi"
    }

    // MARK: Oynatma

    func play(_ id: UUID) {
        guard let rec = recordings.first(where: { $0.id == id }) else { lastMessage = "Kayıt bulunamadı"; return }
        guard !playing else { return }
        let target = Self.currentReference(rec.reference, preferApp: rec.appBundleID)
        guard target.rect.width > 10, target.rect.height > 10 else { lastMessage = "Oynatılacak pencere bulunamadı"; return }
        lock.lock(); playing = true; abortPlayback = false; lock.unlock()
        state = .playing(rec.name, 0)
        let rect = (Double(target.rect.minX), Double(target.rect.minY), Double(target.rect.width), Double(target.rect.height))
        // Olaylar ekrandaki en üst pencereye gider: Companion öndeyse çizgi Companion'a düşer.
        // Kaydın uygulamasını öne getir; yoksa Companion penceresini çekip altındakine yer aç.
        var waitBeforePlay = 0.0
        if NSApp.isActive {
            if let b = target.app ?? rec.appBundleID, b != Bundle.main.bundleIdentifier,
               let app = NSRunningApplication.runningApplications(withBundleIdentifier: b).first {
                app.activate()
            } else {
                NSApp.hide(nil)
            }
            waitBeforePlay = 0.6
        }
        Thread.detachNewThread { [weak self] in
            guard let self else { return }
            if waitBeforePlay > 0 { Thread.sleep(forTimeInterval: waitBeforePlay) }
            let done = self.run(rec, in: rect)
            DispatchQueue.main.async {
                self.lock.lock(); self.playing = false; self.lock.unlock()
                self.state = .idle
                self.lastMessage = done ? "Oynatıldı: \(rec.name)" : "Oynatma durduruldu (kalem hareket etti ya da durdur'a basıldı)"
            }
        }
    }

    func stopPlayback() { lock.lock(); abortPlayback = true; lock.unlock() }

    /// Arka planda: zamanlamayı koruyarak tablet olayları gönderir. Durdurulursa false.
    nonisolated private func run(_ rec: MotionRecording, in rect: (Double, Double, Double, Double)) -> Bool {
        let src = CGEventSource(stateID: .privateState)
        let speed = max(rec.speed, 0.05)
        for loop in 0..<max(rec.repeats, 1) {
            var wasDown = false
            let start = Date()
            for (i, s) in rec.samples.enumerated() {
                lock.lock(); let stop = abortPlayback; lock.unlock()
                if stop {
                    if wasDown { post(.leftMouseUp, s, rec, rect, src) }
                    return false
                }
                let due = s.t / speed - Date().timeIntervalSince(start)
                if due > 0 { Thread.sleep(forTimeInterval: min(due, 2)) }
                let type: CGEventType = s.down ? (wasDown ? .leftMouseDragged : .leftMouseDown) : (wasDown ? .leftMouseUp : .mouseMoved)
                post(type, s, rec, rect, src)
                wasDown = s.down
                if i % 20 == 0 {
                    let f = (Double(loop) + s.t / max(rec.duration, 0.001)) / Double(max(rec.repeats, 1))
                    DispatchQueue.main.async { if case .playing(let n, _) = self.state { self.state = .playing(n, f) } }
                }
            }
            if wasDown, let last = rec.samples.last { post(.leftMouseUp, last, rec, rect, src) }
            Thread.sleep(forTimeInterval: 0.15)
        }
        return true
    }

    nonisolated private func post(_ type: CGEventType, _ s: MotionRecording.Sample, _ rec: MotionRecording,
                                  _ rect: (Double, Double, Double, Double), _ src: CGEventSource?) {
        let p = rec.point(s, in: (rect.0, rect.1, rect.2, rect.3))
        guard let e = CGEvent(mouseEventSource: src, mouseType: type, mouseCursorPosition: CGPoint(x: p.x, y: p.y), mouseButton: .left) else { return }
        // Tablet noktası olarak: uygulamalar basınç ve eğimi okur
        e.setIntegerValueField(.mouseEventSubtype, value: 1)
        let pressure = type == .leftMouseUp || type == .mouseMoved ? 0 : max(s.pressure, 0.05)
        e.setDoubleValueField(.mouseEventPressure, value: pressure)
        e.setDoubleValueField(.tabletEventPointPressure, value: pressure)
        e.setDoubleValueField(.tabletEventTiltX, value: s.tiltX)
        e.setDoubleValueField(.tabletEventTiltY, value: s.tiltY)
        e.post(tap: .cghidEventTap)
    }

    // MARK: Referans

    /// Öndeki uygulamanın en öndeki penceresi; imlecin ekranı; ya da tüm ekranlar (CG global).
    static func currentReference(_ r: MotionRecording.Reference, preferApp: String? = nil) -> (rect: CGRect, app: String?) {
        switch r {
        case .desktop:
            return (MapTarget.displays().reduce(CGRect.null) { $0.union(CGDisplayBounds($1.0)) }, nil)
        case .screen:
            let m = NSEvent.mouseLocation, top = NSScreen.screens.first?.frame.maxY ?? 0
            let cg = CGPoint(x: m.x, y: top - m.y)
            let d = MapTarget.displays().map { CGDisplayBounds($0.0) }.first { $0.contains(cg) } ?? CGDisplayBounds(CGMainDisplayID())
            return (d, nil)
        case .window:
            var app = NSWorkspace.shared.frontmostApplication
            if let b = preferApp, let running = NSRunningApplication.runningApplications(withBundleIdentifier: b).first { app = running }
            guard let a = app, a.bundleIdentifier != Bundle.main.bundleIdentifier || preferApp != nil,
                  case .fixed(_, _, let rect)? = MapTarget.activeWindow(pid: a.processIdentifier, appName: a.localizedName ?? "") else {
                return (currentReference(.screen).rect, nil)
            }
            return (rect, a.bundleIdentifier)
        }
    }

    // MARK: Düzenleme

    func update(_ r: MotionRecording) {
        if let i = recordings.firstIndex(where: { $0.id == r.id }) { recordings[i] = r; save() }
    }
    func delete(_ id: UUID) { recordings.removeAll { $0.id == id }; save() }
    private func save() { try? store.save(recordings) }
}

// MARK: Sayfa

struct MotionPage: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var m = MotionRecorder.shared

    var body: some View {
        ArrowScrollView {
            VStack(alignment: .leading, spacing: 18) {
                PageHeader(title: "Hareket kaydı",
                           subtitle: "Kalemle yaptığınız bir hareketi (basınç ve eğimiyle) kaydedip istediğiniz an tekrar oynatın. Kayıt pencereye ya da ekrana göre tutulur; oynatırken o anki pencere boyutuna, ekrana ve çözünürlüğe kendiliğinden uyarlanır.")
                    .padding(.horizontal, -28)
                recordCard
                listCard
                if let msg = m.lastMessage { Text(L(msg)).foregroundStyle(Color.accentColor) }
            }
            .padding(28)
        }
    }

    private var recordCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Yeni kayıt").font(.title3.weight(.semibold))
            Picker("Uyarlama", selection: $m.reference) {
                ForEach(MotionRecording.Reference.allCases, id: \.self) { Text(L($0.title)).tag($0) }
            }.pickerStyle(.segmented).frame(width: 520)
            Text(L(referenceHint)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 14) {
                switch m.state {
                case .idle:
                    Button { m.startRecording(countdown: 3) } label: { Label("Kaydı başlat", systemImage: "record.circle") }
                        .buttonStyle(.borderedProminent).tint(.red)
                    Text("3 saniye sonra başlar; o sürede çizeceğiniz uygulamaya geçin.").font(.caption).foregroundStyle(.secondary)
                case .countdown(let n):
                    Text("\(n)").font(.system(size: 34, weight: .bold)).monospacedDigit()
                    Text("Kayıt birazdan başlıyor…")
                case .recording(let t):
                    Image(systemName: "record.circle.fill").foregroundStyle(.red).symbolEffect(.pulse)
                    Text(String(format: "Kaydediliyor · %.1f sn", t)).monospacedDigit()
                    Button("Durdur ve kaydet") { m.stopRecording() }.buttonStyle(.borderedProminent)
                case .playing(let n, let f):
                    ProgressView(value: f).frame(width: 220)
                    Text("Oynatılıyor: \(n)")
                    Button("Durdur") { m.stopPlayback() }
                }
            }
            Text("Kısayol: Kalem ve tuşlar sayfasında bir ExpressKey'e tıklayın, sağdaki “Pro Center komutu ata” menüsünden “Hareket kaydını başlat/durdur”u seçin. Oynatırken Pro Center kendini geri çeker ve kaydın uygulamasını öne getirir; kalemi oynatırsanız oynatma durur.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(18).frame(maxWidth: 820, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.05)))
    }

    private var referenceHint: String {
        switch m.reference {
        case .window: return "Hareket, kaydın yapıldığı uygulamanın penceresine göre tutulur. Oynatırken o uygulamanın penceresi nerede ve ne boyuttaysa oraya ölçeklenir (uygulama açık değilse öndeki pencere kullanılır)."
        case .screen: return "Hareket, imlecin bulunduğu ekrana göre tutulur; başka çözünürlükte bir ekranda da aynı orana düşer."
        case .desktop: return "Hareket tüm ekranların birleşik alanına göre tutulur (ekran düzeni değişirse ona uyar)."
        }
    }

    private var listCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Kayıtlar").font(.title3.weight(.semibold))
            if m.recordings.isEmpty { Text("Henüz kayıt yok.").foregroundStyle(.secondary) }
            ForEach(m.recordings) { r in RecordingRow(rec: r) }
        }
        .padding(18).frame(maxWidth: 820, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.05)))
    }
}

private struct RecordingRow: View {
    @ObservedObject private var m = MotionRecorder.shared
    let rec: MotionRecording
    @State private var name = ""

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            MotionPreview(rec: rec).frame(width: 96, height: 64)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.35)))
            VStack(alignment: .leading, spacing: 4) {
                TextField("Ad", text: $name).textFieldStyle(.plain).font(.headline)
                    .onSubmit { var r = rec; r.name = name; m.update(r) }
                Text("\(String(format: "%.1f", rec.duration)) sn · \(rec.strokeCount) çizgi · \(rec.reference.title)\(rec.appBundleID.map { " · \(WacomAppProfiles.info($0).name)" } ?? "")")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Text("Hız").font(.caption)
                    Picker("", selection: Binding(get: { rec.speed }, set: { var r = rec; r.speed = $0; m.update(r) })) {
                        ForEach([0.5, 1, 1.5, 2, 4], id: \.self) { Text("×\(String(format: "%g", $0))").tag($0) }
                    }.labelsHidden().frame(width: 70)
                    Text("Tekrar").font(.caption)
                    Stepper("\(rec.repeats)", value: Binding(get: { rec.repeats }, set: { var r = rec; r.repeats = $0; m.update(r) }), in: 1...50)
                        .frame(width: 80)
                    Toggle("Oranı koru", isOn: Binding(get: { rec.keepAspect }, set: { var r = rec; r.keepAspect = $0; m.update(r) }))
                        .toggleStyle(.checkbox).font(.caption)
                }
            }
            Spacer()
            Button { m.play(rec.id) } label: { Label("Oynat", systemImage: "play.fill") }.disabled(m.state != .idle)
            Button(role: .destructive) { m.delete(rec.id) } label: { Image(systemName: "trash") }
        }
        .onAppear { name = rec.name }
    }
}

/// Kaydın küçük önizlemesi (basınca göre kalınlık).
struct MotionPreview: View {
    let rec: MotionRecording
    var body: some View {
        Canvas { ctx, size in
            var prev: MotionRecording.Sample?
            for s in rec.samples {
                if let p = prev, p.down, s.down {
                    var path = Path()
                    path.move(to: CGPoint(x: p.x * size.width, y: p.y * size.height))
                    path.addLine(to: CGPoint(x: s.x * size.width, y: s.y * size.height))
                    ctx.stroke(path, with: .color(.accentColor), lineWidth: 0.6 + s.pressure * 2.4)
                }
                prev = s
            }
        }
    }
}
