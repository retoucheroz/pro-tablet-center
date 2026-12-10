import Foundation

/// Tamsayı dikdörtgen (sol, üst, sağ, alt; sağ/alt hariç). Hem ekran (Smap) hem tablet (Tmap) alanı için.
public struct IntRect: Codable, Hashable, Sendable, CustomStringConvertible {
    public var left: Int, top: Int, right: Int, bottom: Int
    public init(left: Int, top: Int, right: Int, bottom: Int) {
        self.left = left; self.top = top; self.right = right; self.bottom = bottom
    }
    public var width: Int { right - left }
    public var height: Int { bottom - top }
    public var aspect: Double { height > 0 ? Double(width) / Double(height) : 1 }
    public var isValid: Bool { width > 0 && height > 0 }
    public var description: String { "\(left),\(top) → \(right),\(bottom)" }
}

/// Kalem alanı hesapları (saf; sürücüye dokunmaz).
public enum AreaMath {
    /// Tablet yüzeyinin ortasından, `aspect` (genişlik/yükseklik) oranına uyan en büyük alan.
    /// Hedef tabletten genişse üst-alt, darsa sağ-sol kırpılır.
    public static func fit(tabletWidth w: Int, tabletHeight h: Int, aspect: Double) -> IntRect {
        guard w > 0, h > 0, aspect.isFinite, aspect > 0 else { return IntRect(left: 0, top: 0, right: max(w, 0), bottom: max(h, 0)) }
        let tabletAspect = Double(w) / Double(h)
        if abs(tabletAspect - aspect) < 0.001 { return IntRect(left: 0, top: 0, right: w, bottom: h) }
        if aspect > tabletAspect {
            let nh = Int((Double(w) / aspect).rounded())
            let top = (h - nh) / 2
            return IntRect(left: 0, top: top, right: w, bottom: top + nh)
        } else {
            let nw = Int((Double(h) * aspect).rounded())
            let left = (w - nw) / 2
            return IntRect(left: left, top: 0, right: left + nw, bottom: h)
        }
    }

    /// Hassas mod: `bounds` (bir ekran) boyutunun 1/`scale`'i kadar, `point` merkezli ve ekran içine sığdırılmış alan.
    public static func precision(around x: Double, _ y: Double, in bounds: IntRect, scale: Double) -> IntRect {
        let s = max(scale, 1)
        let w = max(Int((Double(bounds.width) / s).rounded()), 1), h = max(Int((Double(bounds.height) / s).rounded()), 1)
        var l = Int((x - Double(w) / 2).rounded()), t = Int((y - Double(h) / 2).rounded())
        l = min(max(l, bounds.left), bounds.right - w)
        t = min(max(t, bounds.top), bounds.bottom - h)
        return IntRect(left: l, top: t, right: l + w, bottom: t + h)
    }

    /// Sürücünün `lrct` verisi: QuickDraw sırası (üst, sol, alt, sağ), her biri küçük-uçlu Int32.
    public static func decodeLRCT(_ d: Data) -> IntRect? {
        guard d.count == 16 else { return nil }
        let v = (0..<4).map { i in d[d.startIndex + i * 4 ..< d.startIndex + i * 4 + 4].enumerated().reduce(UInt32(0)) { $0 | UInt32($1.element) << (8 * UInt32($1.offset)) } }
        let s = v.map { Int(Int32(bitPattern: $0)) }
        return IntRect(left: s[1], top: s[0], right: s[3], bottom: s[2])
    }
}

/// Kalem alanı ayarları.
public struct AreaSettings: Codable, Hashable, Sendable {
    /// Companion alanı değiştirdiğinde tablet alanını hedefin en-boy oranına kırp.
    public var keepAspect = true
    /// Hassas mod: ekranın 1/scale'i tüm tablete eşlenir.
    public var precisionScale = 3.0
    /// Companion ilk değişiklikten önce Wacom'daki alanı saklar ("Wacom alanına dön" bunu geri yazar).
    public var originalScreen: IntRect?
    public var originalTablet: IntRect?
    /// Ekran değiştirme döngüsündeki hedefler (MapTarget kimlikleri: "all", "d<ekran>", "window"); nil = hepsi.
    public var cycleIDs: [String]?

    public init() {}

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        keepAspect = try c.decodeIfPresent(Bool.self, forKey: .keepAspect) ?? true
        precisionScale = try c.decodeIfPresent(Double.self, forKey: .precisionScale) ?? 3
        originalScreen = try c.decodeIfPresent(IntRect.self, forKey: .originalScreen)
        originalTablet = try c.decodeIfPresent(IntRect.self, forKey: .originalTablet)
        cycleIDs = try c.decodeIfPresent([String].self, forKey: .cycleIDs)
    }
}
