import Foundation

/// Kaydedilmiş kalem hareketi. Noktalar kayıt anındaki referans dikdörtgene göre 0…1 tutulur;
/// oynatırken o anki referansa (pencere, ekran ya da tüm masaüstü) yeniden ölçeklenir. Böylece
/// çözünürlük, pencere boyutu ya da konumu değişse de hareket aynı yere ve orana düşer.
public struct MotionRecording: Codable, Identifiable, Hashable, Sendable {
    public enum Reference: String, Codable, CaseIterable, Sendable {
        /// Öndeki uygulamanın penceresi (aynı uygulamanın penceresine uyarlanır)
        case window
        /// İmlecin bulunduğu ekran
        case screen
        /// Tüm ekranların birleşik alanı
        case desktop
        public var title: String {
            switch self {
            case .window: return "Öndeki pencereye göre"
            case .screen: return "İmlecin ekranına göre"
            case .desktop: return "Tüm ekranlara göre"
            }
        }
    }

    public struct Sample: Codable, Hashable, Sendable {
        /// Kayıt başından saniye
        public var t: Double
        /// Referansa göre 0…1
        public var x: Double, y: Double
        public var pressure: Double
        public var tiltX: Double, tiltY: Double
        public var down: Bool
        public init(t: Double, x: Double, y: Double, pressure: Double, tiltX: Double, tiltY: Double, down: Bool) {
            self.t = t; self.x = x; self.y = y; self.pressure = pressure; self.tiltX = tiltX; self.tiltY = tiltY; self.down = down
        }
    }

    public var id = UUID()
    public var name: String
    public var created = Date()
    public var reference: Reference
    /// Pencere referansında kaydın yapıldığı uygulama
    public var appBundleID: String?
    /// Kayıt anındaki referansın boyutu (bilgi için; oynatma her zaman o anki boyutu kullanır)
    public var recordedSize: [Double] = []
    public var samples: [Sample]
    /// Oynatma ayarları
    public var speed: Double = 1
    public var repeats: Int = 1
    /// Pencere referansında en-boy oranını koru (false: pencereye esneyerek uyar)
    public var keepAspect = false

    public var duration: Double { samples.last?.t ?? 0 }
    public var strokeCount: Int {
        zip(samples, samples.dropFirst()).filter { !$0.down && $1.down }.count + (samples.first?.down == true ? 1 : 0)
    }

    public init(name: String, reference: Reference, appBundleID: String? = nil, samples: [Sample]) {
        self.name = name; self.reference = reference; self.appBundleID = appBundleID; self.samples = samples
    }

    /// Ham noktaları (CG global) referansa göre normalleştirir; zamanı ilk örnekten başlatır; birbirine çok yakın tekrarları atar.
    public static func normalize(_ raw: [(t: Double, x: Double, y: Double, p: Double, tx: Double, ty: Double, down: Bool)],
                                 in rect: (x: Double, y: Double, w: Double, h: Double)) -> [Sample] {
        guard let t0 = raw.first?.t, rect.w > 0, rect.h > 0 else { return [] }
        var out: [Sample] = []
        for r in raw {
            let s = Sample(t: r.t - t0, x: (r.x - rect.x) / rect.w, y: (r.y - rect.y) / rect.h,
                           pressure: r.p, tiltX: r.tx, tiltY: r.ty, down: r.down)
            if let last = out.last, last.down == s.down, abs(last.x - s.x) < 1e-5, abs(last.y - s.y) < 1e-5,
               abs(last.pressure - s.pressure) < 0.002, s.t - last.t < 0.05 { continue }
            out.append(s)
        }
        return out
    }

    /// 0…1 noktayı hedef dikdörtgende konuma çevirir. `keepAspect`: kayıttaki oranla, hedefin ortasına sığdırır.
    public func point(_ s: Sample, in rect: (x: Double, y: Double, w: Double, h: Double)) -> (x: Double, y: Double) {
        guard keepAspect, recordedSize.count == 2, recordedSize[0] > 0, recordedSize[1] > 0 else {
            return (rect.x + s.x * rect.w, rect.y + s.y * rect.h)
        }
        let a = recordedSize[0] / recordedSize[1]
        var w = rect.w, h = rect.h
        if w / h > a { w = h * a } else { h = w / a }
        let ox = rect.x + (rect.w - w) / 2, oy = rect.y + (rect.h - h) / 2
        return (ox + s.x * w, oy + s.y * h)
    }
}

/// Kayıtların kalıcı deposu (Companion'ın klasöründe JSON).
public struct MotionStore {
    public let url: URL
    public init(url: URL) { self.url = url }
    public func load() -> [MotionRecording] {
        guard let d = try? Data(contentsOf: url) else { return [] }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode([MotionRecording].self, from: d)) ?? []
    }
    public func save(_ r: [MotionRecording]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        try enc.encode(r).write(to: url, options: .atomic)
    }
}
