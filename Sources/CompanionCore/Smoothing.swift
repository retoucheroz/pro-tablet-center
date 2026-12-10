import Foundation

/// Çizgi sabitleme yöntemleri. İlk üçü Procreate'in StreamLine / Stabilization / Motion Filtering karşılığıdır.
public enum SmoothingMode: String, Codable, CaseIterable, Sendable {
    case off
    /// StreamLine: çıktı kalemi zamana bağlı yumuşak bir gecikmeyle izler; kıvrımlar akıcılaşır.
    case streamLine
    /// Sabitleme: son birkaç milisaniyenin ortalaması; hızlı çizdikçe pencere büyür (hızlı çizgi daha düz).
    case stabilizer
    /// Hareket filtresi: titreşimin sıçrayan uç noktalarını atar; "doğallık" ile elin karakteri geri katılır.
    case motionFilter
    /// İp çekme (lazy brush): imleç, kalemden `radius` px uzaklaşınca ip gerilir ve takip eder.
    case pulledString
    /// Hıza duyarlı 1€ filtresi: yavaşta güçlü, hızlıda az gecikme.
    case oneEuro
}

public struct SmoothingSettings: Codable, Equatable, Sendable {
    public var mode: SmoothingMode
    /// 0…1 kullanıcı ayarı (her yöntem kendi ölçeğine çevirir).
    public var strength: Double
    /// 0…1 basınç yumuşatma (Procreate StreamLine › Pressure): basınç vuruş boyunca daha yumuşak değişir.
    public var pressure: Double
    /// 0…1 doğallık (yalnız hareket filtresi; Procreate › Expression): süzülen titreşimin ne kadarı geri katılsın.
    public var expression: Double
    /// Kısayolla (⌃⌥⌘L) yeniden açılınca kullanılacak yöntem.
    public var lastMode: SmoothingMode

    public init(mode: SmoothingMode = .off, strength: Double = 0.4, pressure: Double = 0, expression: Double = 0.3) {
        self.mode = mode; self.strength = strength; self.pressure = pressure; self.expression = expression
        self.lastMode = mode == .off ? .streamLine : mode
    }

    enum CodingKeys: String, CodingKey { case mode, strength, pressure, expression, lastMode }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        mode = (try? c.decodeIfPresent(SmoothingMode.self, forKey: .mode)) ?? .off
        strength = try c.decodeIfPresent(Double.self, forKey: .strength) ?? 0.4
        pressure = try c.decodeIfPresent(Double.self, forKey: .pressure) ?? 0
        expression = try c.decodeIfPresent(Double.self, forKey: .expression) ?? 0.3
        lastMode = (try? c.decodeIfPresent(SmoothingMode.self, forKey: .lastMode)) ?? (mode == .off ? .streamLine : mode)
    }

    public var radiusPx: Double { 2 + strength * 38 + pow(strength, 4) * 60 }   // 2…100 px (ip)
    public var minCutoff: Double { 4.0 - strength * 3.7 - pow(strength, 4) * 0.2 }   // 4…0.1 Hz (1€)
    /// Üst uçta hıza tepki azalır: en güçlü ayarda hızlı çizgi de yumuşak kalır (orta güçte değişmez)
    public var topDamping: Double { 1 - 0.6 * pow(strength, 4) }
    /// StreamLine iz uzunluğu: 3…200 px (artış en çok sürgünün üst ucunda) (karesel: düşük güçte ince ayar, yüksek güçte Procreate'teki gibi belirgin).
    /// Gecikme süreye değil kat edilen yola bağlıdır; hızlı çizince şekil küçülmez.
    public var streamLength: Double { let q = strength * strength; return 3 + q * 117 + q * q * 80 }
    /// Sabitleme penceresi: güçle karesel 15…300 ms, hızlı çizgide (≥2000 px/sn) en çok 1,5 katı.
    /// Pencere uzadıkça uydurulan doğru daha uzun yolu kapsar: titrek el düz çizgi çizer (Procreate Stabilization).
    public func stabilizerWindow(speed: Double) -> Double {
        let k = min(1, speed / 2000)
        return (0.015 + strength * strength * 0.285) * (1 + 0.5 * k)
    }
    /// Basınç zaman sabiti: 0…60 ms (kalınlık sıçramalarını süzmeye yeter, bastırma gecikmesi küçük kalır)
    public var pressureTau: Double { pressure * 0.06 }
}

/// Tek bir vuruş boyunca konum filtresi. Kalem kalkınca `reset()` çağrılır.
public struct StrokeSmoother: Sendable {
    public var settings: SmoothingSettings
    private var state: (x: Double, y: Double)?
    private var dx = LowPass(), dy = LowPass()
    private var fx = LowPass(), fy = LowPass()
    private var lastT: Double?
    private var history: [(t: Double, x: Double, y: Double)] = []
    private var raw3: [(x: Double, y: Double)] = []
    private var speed = 0.0

    public init(settings: SmoothingSettings) { self.settings = settings }

    public mutating func reset() {
        state = nil; lastT = nil; speed = 0
        dx = LowPass(); dy = LowPass(); fx = LowPass(); fy = LowPass()
        history.removeAll(keepingCapacity: true); raw3.removeAll(keepingCapacity: true)
    }

    /// Girdi: gerçek kalem konumu (px) ve zaman (sn). Çıktı: uygulamaya gönderilecek konum.
    public mutating func filter(x: Double, y: Double, t: Double) -> (x: Double, y: Double) {
        let dt: Double
        // Aynı anda ya da çok sık gelen olaylarda hız tahmini patlamasın: en az 2 ms
        if let lt = lastT, t > lt { dt = min(max(t - lt, 0.002), 0.05) } else { dt = 1.0 / 200 }
        let first = lastT == nil
        lastT = t
        switch settings.mode {
        case .off:
            return (x, y)

        case .streamLine:
            // Yola bağlı üstel takip (Procreate StreamLine benzeri): her px ilerlemede iz biraz yaklaşır.
            // Kalem dururken iz 0,25 sn'de yavaşça yetişir; yerinde titreme (küçük ds) güçlü bastırılır.
            guard let s = state, !first, let r = raw3.last else { state = (x, y); raw3 = [(x, y)]; return (x, y) }
            let ds = hypot(x - r.x, y - r.y)
            raw3 = [(x, y)]
            // Hıza uyarlı iz: yavaş/titrek harekette tam iz, hızlı ve kararlı çizgide iz kısalır (gecikme ~0)
            // Hız, titrek ham noktalardan değil izin kendi hareketinden ölçülür (titreşim hız sanılmasın)
            // Hızla kısalma ılımlı: güçlü ayarda hızlı çizgide de yumuşatma görünür kalır
            let length = settings.streamLength / (1 + speed / 2500)
            let a = 1 - exp(-ds / length - dt / 0.25)
            let n = (s.x + (x - s.x) * a, s.y + (y - s.y) * a)
            speed += (hypot(n.0 - s.x, n.1 - s.y) / max(dt, 1e-4) - speed) * 0.3
            state = n
            return n

        case .stabilizer:
            if let p = history.last, t > p.t {
                let v = hypot(x - p.x, y - p.y) / (t - p.t)
                speed += (v - speed) * 0.3           // hız da hafifçe süzülür
            }
            history.append((t, x, y))
            let w = settings.stabilizerWindow(speed: speed)
            while let h = history.first, h.t < t - w, history.count > 1 { history.removeFirst() }
            // Penceredeki noktalara doğru uydurulur ve şimdiki ana göre okunur: titreşim ortalanır,
            // düz çizgide ortalamanın yarım pencerelik gecikmesi oluşmaz. Eğim pencerenin tamamından hesaplandığından
            // tek bir sık/eksik olay sıçrama yaratmaz.
            let n = Double(history.count)
            let tm = history.reduce(0) { $0 + $1.t } / n
            let mx = history.reduce(0) { $0 + $1.x } / n, my = history.reduce(0) { $0 + $1.y } / n
            var stt = 0.0, sxt = 0.0, syt = 0.0
            for h in history { let d = h.t - tm; stt += d * d; sxt += d * (h.x - mx); syt += d * (h.y - my) }
            var out = (mx, my)
            if n >= 3, stt > 1e-7 {
                // Güç arttıkça öne çıkış azalır: güçlü ayar dalgayı geri katmaz, çizgi düzleşir
                let lead = (t - tm) * 0.85 * (1 - 0.5 * settings.strength * settings.strength)
                let sx = sxt / stt, sy = syt / stt, sv = hypot(sx, sy)
                if sv > 1e-6 {
                    // Aşma yok: uydurulan yönde öne çıkış, ham kalemin o yöndeki konumunu geçemez.
                    // Köşede eski yön kalemin gerisinde kalır; çizgi dışarı fırlamaz, titreşim de geri katılmaz.
                    let ux = sx / sv, uy = sy / sv
                    let reach = max(0, (x - mx) * ux + (y - my) * uy)
                    let d = min(sv * lead, reach)
                    out = (mx + ux * d, my + uy * d)
                }
                // Çıktı penceredeki gerçek noktaların kutusundan dışarı çıkamaz (köşede taşma olmaz)
                let xs = history.map(\.x), ys = history.map(\.y)
                out = (min(max(out.0, xs.min()!), xs.max()!), min(max(out.1, ys.min()!), ys.max()!))
            }
            state = out
            return out

        case .motionFilter:
            // 1) Sıçrayan tek noktaları at: son 3 ham noktanın ortancası
            raw3.append((x, y)); if raw3.count > 3 { raw3.removeFirst() }
            let mx = Self.median(raw3.map(\.x)), my = Self.median(raw3.map(\.y))
            // 2) Kalan titreşimi hıza duyarlı süz
            let rate = 1 / max(dt, 1e-4)
            let prev = state ?? (mx, my)
            let edx = dx.filter((mx - prev.x) * rate, alpha: LowPass.alpha(rate: rate, cutoff: 1))
            let edy = dy.filter((my - prev.y) * rate, alpha: LowPass.alpha(rate: rate, cutoff: 1))
            let cutoff = (6.0 - settings.strength * 5.5 - pow(settings.strength, 4) * 0.3)
                + 0.015 * settings.topDamping * (edx*edx + edy*edy).squareRoot()   // hızlıyken az gecikme
            let a = LowPass.alpha(rate: rate, cutoff: cutoff)
            let f = (fx.filter(mx, alpha: a), fy.filter(my, alpha: a))
            state = f
            // 3) Doğallık: ortancanın (sıçramasız el hareketi) bir kısmı geri katılır
            let e = settings.expression * 0.6
            return (f.0 + (mx - f.0) * e, f.1 + (my - f.1) * e)

        case .pulledString:
            guard let s = state else { state = (x, y); return (x, y) }
            let r = settings.radiusPx
            let vx = x - s.x, vy = y - s.y
            let d = (vx*vx + vy*vy).squareRoot()
            if d <= r { return s }
            let k = (d - r) / d
            let n = (s.x + vx * k, s.y + vy * k)
            state = n
            return n

        case .oneEuro:
            let rate = 1 / max(dt, 1e-4)
            let prev = state ?? (x, y)
            let edx = dx.filter((x - prev.x) * rate, alpha: LowPass.alpha(rate: rate, cutoff: 1))
            let edy = dy.filter((y - prev.y) * rate, alpha: LowPass.alpha(rate: rate, cutoff: 1))
            let speed = (edx*edx + edy*edy).squareRoot()
            let beta = 0.012 * settings.topDamping   // hız arttıkça kesim frekansı hızla yükselir: hızlı çizgide gecikme küçük
            let cutoff = settings.minCutoff + beta * speed
            let a = LowPass.alpha(rate: rate, cutoff: cutoff)
            let out = (fx.filter(x, alpha: a), fy.filter(y, alpha: a))
            state = out
            return out
        }
    }

    private static func median(_ v: [Double]) -> Double {
        let s = v.sorted(); return s[s.count / 2]
    }
}

/// Vuruş boyunca basınç yumuşatma (zaman sabitli üstel ortalama). Basınç 0'a inince sıfırlanır,
/// böylece kalem kalkınca çizgi kuyruk bırakmaz; vuruş başında ilk değer gecikmesiz geçer.
public struct PressureSmoother: Sendable {
    private var value: Double?
    private var lastT: Double?
    public init() {}
    public mutating func reset() { value = nil; lastT = nil }
    public mutating func filter(_ p: Double, t: Double, tau: Double) -> Double {
        guard tau > 0.001, p > 0 else { reset(); return p }
        guard let v = value, let lt = lastT, t > lt else { value = p; lastT = t; return p }
        let a = 1 - exp(-min(t - lt, 0.05) / tau)
        let n = v + (p - v) * a
        value = n; lastT = t
        return n
    }
}

struct LowPass: Sendable {
    private var y: Double?
    mutating func filter(_ v: Double, alpha: Double) -> Double {
        guard let p = y else { y = v; return v }
        let n = alpha * v + (1 - alpha) * p
        y = n
        return n
    }
    static func alpha(rate: Double, cutoff: Double) -> Double {
        let tau = 1 / (2 * Double.pi * cutoff)
        let te = 1 / rate
        return 1 / (1 + tau / te)
    }
}
