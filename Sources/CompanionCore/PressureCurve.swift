import Foundation

/// Basınç eğrisi: giriş eşiği/doygunluk + kübik Bezier şekil + çıkış aralığı.
/// (0,0)→(1,1) arasında iki kontrol noktası; x monoton olduğu için y(x) tablodan okunur.
public struct PressureCurve: Codable, Equatable, Sendable {
    public var c1: CGPointCodable
    public var c2: CGPointCodable
    /// Bu değerin altındaki ham basınç 0 sayılır (hafif dokunuşları yok say).
    public var inputMin: Double
    /// Ham basınç bu değere ulaşınca tam basınç kabul edilir (az kuvvetle maksimum).
    public var inputMax: Double
    public var outputMin: Double
    public var outputMax: Double

    public init(c1: CGPointCodable = .init(x: 0.33, y: 0.33), c2: CGPointCodable = .init(x: 0.66, y: 0.66),
                inputMin: Double = 0, inputMax: Double = 1, outputMin: Double = 0, outputMax: Double = 1) {
        self.c1 = c1; self.c2 = c2
        self.inputMin = inputMin; self.inputMax = inputMax
        self.outputMin = outputMin; self.outputMax = outputMax
    }

    public static let linear = PressureCurve()
    public static let soft = PressureCurve(c1: .init(x: 0.15, y: 0.55), c2: .init(x: 0.45, y: 0.95))
    public static let firm = PressureCurve(c1: .init(x: 0.55, y: 0.05), c2: .init(x: 0.85, y: 0.45))

    public var isIdentity: Bool {
        inputMin <= 0 && inputMax >= 1 && outputMin <= 0 && outputMax >= 1
            && abs(c1.x - c1.y) < 1e-6 && abs(c2.x - c2.y) < 1e-6
    }

    /// Bezier şekli (aralıklar hariç), x∈[0,1] → y∈[0,1].
    public func shape(_ x: Double) -> Double {
        let x = min(max(x, 0), 1)
        // x(t) monoton: ikiye bölme ile t'yi bul (kontrol noktaları x∈[0,1] ile sınırlı).
        let ax = c1.x.clamped01, bx = c2.x.clamped01
        var lo = 0.0, hi = 1.0, t = x
        for _ in 0..<30 {
            t = (lo + hi) / 2
            let xt = PressureCurve.bez(t, 0, ax, bx, 1)
            if xt < x { lo = t } else { hi = t }
        }
        return min(max(PressureCurve.bez(t, 0, c1.y.clamped01, c2.y.clamped01, 1), 0), 1)
    }

    /// Ham basıncı (0…1) dönüştürür. 0 her zaman 0 kalır (kalem kalkışı bozulmasın).
    public func apply(_ p: Double) -> Double {
        guard p > 0 else { return 0 }
        let span = max(inputMax - inputMin, 1e-4)
        let x = (p - inputMin) / span
        if x <= 0 { return 0 }
        let y = shape(x)
        return min(max(outputMin + y * (outputMax - outputMin), 0), 1)
    }

    static func bez(_ t: Double, _ p0: Double, _ p1: Double, _ p2: Double, _ p3: Double) -> Double {
        let u = 1 - t
        return u*u*u*p0 + 3*u*u*t*p1 + 3*u*t*t*p2 + t*t*t*p3
    }
}

/// Olay kancasında hızlı kullanım için önceden hesaplanmış tablo.
public struct PressureLUT: Sendable {
    private let table: [Double]
    public let identity: Bool
    public init(_ curve: PressureCurve, size: Int = 2048) {
        identity = curve.isIdentity
        table = (0...size).map { curve.apply(Double($0) / Double(size)) }
    }
    @inline(__always) public func map(_ p: Double) -> Double {
        if identity || p <= 0 { return p }
        let f = min(p, 1) * Double(table.count - 1)
        let i = Int(f), frac = f - Double(i)
        if i >= table.count - 1 { return table[table.count - 1] }
        // 0'ın hemen üstü: tablo[0]=0 olsa da gerçek değer apply ile tutarlı olsun
        return table[i] + (table[i + 1] - table[i]) * frac
    }
}

public struct CGPointCodable: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public init(x: Double, y: Double) { self.x = x; self.y = y }
}

extension Double {
    var clamped01: Double { Swift.min(Swift.max(self, 0), 1) }
}
