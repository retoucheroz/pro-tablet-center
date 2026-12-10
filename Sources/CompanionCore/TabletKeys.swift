import Foundation

/// Wacom'un bir tablet kontrolü (ExpressKey, kadran tıkı) için ürettiği tuş vuruşu.
/// Bulgu: Wacom bu vuruşları Wacom_IOManager kaynağıyla, basma/bırakmayı aynı anda göndererek üretir;
/// bu yüzden basılı tutma süresi yoktur, ama zamanlama (çift dokunma, kadran hızı) ölçülebilir.
public struct KeyChord: Codable, Hashable, Sendable {
    public var keyCode: Int
    /// Yalnız ⇧⌃⌥⌘ bitleri (CGEventFlags maskesi 0x1E0000).
    public var modifiers: UInt64

    public static let modifierMask: UInt64 = 0x02_0000 | 0x04_0000 | 0x08_0000 | 0x10_0000

    public init(keyCode: Int, modifiers: UInt64) {
        self.keyCode = keyCode
        self.modifiers = modifiers & KeyChord.modifierMask
    }

    public var displayName: String {
        var s = ""
        if modifiers & 0x04_0000 != 0 { s += "⌃" }
        if modifiers & 0x08_0000 != 0 { s += "⌥" }
        if modifiers & 0x02_0000 != 0 { s += "⇧" }
        if modifiers & 0x10_0000 != 0 { s += "⌘" }
        return s + KeyChord.keyName(keyCode)
    }

    /// Yalnız değiştirici simgeleri (⌃⌥⇧⌘).
    public var modifierSymbols: String { String(displayName.prefix { "⌃⌥⇧⌘".contains($0) }) }

    public static func keyName(_ code: Int) -> String {
        if code < 0 { return "⏱" }
        let names: [Int: String] = [
            0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V", 11: "B", 12: "Q", 13: "W",
            14: "E", 15: "R", 16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9",
            26: "7", 27: "-", 28: "8", 29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P", 36: "↩", 37: "L",
            38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/", 45: "N", 46: "M", 47: ".", 48: "⇥", 49: "Boşluk",
            50: "`", 51: "⌫", 53: "⎋", 96: "F5", 97: "F6", 98: "F7", 99: "F3", 100: "F8", 101: "F9", 103: "F11",
            105: "F13", 106: "F16", 107: "F14", 109: "F10", 111: "F12", 113: "F15", 115: "↖", 116: "⇞", 117: "⌦",
            118: "F4", 119: "↘", 120: "F2", 121: "⇟", 122: "F1", 123: "←", 124: "→", 125: "↓", 126: "↑",
            64: "F17", 79: "F18", 80: "F19", 90: "F20",
        ]
        return names[code] ?? "#\(code)"
    }
}

/// Tuş basılı kaldıkça tutulan değiştiriciler (ve isteğe bağlı bir tuş, ör. boşluk).
/// Retouch: ExpressKey basılıyken ⌥ (örnekleme), boşluk (el aracı) ya da ⌃⌥ (fırça boyutu/sertlik sürükleme).
public struct HeldKeys: Codable, Hashable, Sendable {
    public var modifiers: UInt64
    public var keyCode: Int?
    public init(modifiers: UInt64, keyCode: Int? = nil) { self.modifiers = modifiers; self.keyCode = keyCode }
    public static let option = HeldKeys(modifiers: 0x08_0000)
    public static let space = HeldKeys(modifiers: 0, keyCode: 49)
    public static let controlOption = HeldKeys(modifiers: 0x04_0000 | 0x08_0000)
    public static let command = HeldKeys(modifiers: 0x10_0000)
    public static let shift = HeldKeys(modifiers: 0x02_0000)
    public static let commandSpace = HeldKeys(modifiers: 0x10_0000, keyCode: 49)
    public static let presets: [HeldKeys] = [.option, .space, .controlOption, .command, .shift, .commandSpace]
    public var title: String {
        let m = KeyChord(keyCode: 0, modifiers: modifiers).modifierSymbols
        let k = keyCode.map { $0 == 49 ? "Boşluk" : KeyChord.keyName($0) }
        return [m.isEmpty ? nil : m, k].compactMap { $0 }.joined(separator: " + ")
    }
}

/// Photoshop fırça değeri: rakam tuşları opaklığı, ⇧+rakam akışı (flow) ayarlar.
/// Değer Photoshop'tan okunamaz; Pro Center son gönderdiği değeri tutar (varsayılan %100).
public enum BrushValue: String, Codable, CaseIterable, Sendable {
    case opacity, flow
    public var title: String { self == .opacity ? "Opaklık" : "Akış" }
    /// Kadran tıkı başına adım (%)
    public static let step = 5

    /// `percent` değerini Photoshop'a yazan tuşlar: %100 → "0", %5 → "0","5", %45 → "4","5".
    /// Akışta her rakam ⇧ ile gönderilir. İki rakam hızlı arka arkaya gelince Photoshop tam değeri alır.
    public func keys(for percent: Int) -> [KeyChord] {
        let v = min(100, max(1, percent))
        let digitCodes = [29, 18, 19, 20, 21, 23, 22, 26, 28, 25]   // 0…9
        let mods: UInt64 = self == .flow ? 0x02_0000 : 0
        let digits: [Int] = v == 100 ? [0] : [v / 10, v % 10]
        return digits.map { KeyChord(keyCode: digitCodes[$0], modifiers: mods) }
    }

    /// Adımdan sonraki değer: 5'in katlarına oturur, 1…100 arasında kalır (en alt adım %1 değil %5).
    public static func stepped(_ v: Int, by d: Int) -> Int {
        let base = d > 0 ? (v / step) * step : ((v + step - 1) / step) * step
        return min(100, max(step, base + d * step))
    }
}

/// Yanlışlıkla basma koruması: kalem tablete değerken (ya da yakınken) tablet tuşları ve kadran yok sayılır.
/// Avuç içi ExpressKey'e ya da kadrana değince iş bozulmaz.
public enum KeyGuardMode: String, Codable, CaseIterable, Sendable {
    case off, whileTouching, whileNear
    public var title: String {
        switch self {
        case .off: return "Kapalı"
        case .whileTouching: return "Kalem değerken"
        case .whileNear: return "Kalem tablete yakınken"
        }
    }
    /// Bu durumda tuş engellenir mi
    public func blocks(touching: Bool, near: Bool) -> Bool {
        switch self {
        case .off: return false
        case .whileTouching: return touching
        case .whileNear: return near || touching
        }
    }
}

/// Bir tetiğin yapacağı iş.
public enum TabletAction: Codable, Hashable, Sendable {
    /// Orijinal Wacom tuş vuruşunu değiştirmeden geçir.
    case passThrough
    /// Hiçbir şey yapma (tuşu yut).
    case nothing
    /// Tek kısayol gönder.
    case shortcut(KeyChord)
    /// Sıralı kısayollar (aralarında kısa bekleme).
    case sequence([KeyChord])
    /// Companion komutu.
    case command(CompanionCommand)
    /// Kestirmeler (Shortcuts.app) kestirmesini adıyla çalıştır.
    case runShortcut(String)
    /// Adım adım makro (kısayol, metin, bekleme, komut, kestirme).
    case macro([MacroStep])
    /// Radyal menüyü (kimliğiyle) imlecin bulunduğu yerde aç.
    case radialMenu(UUID)
    /// MIDI notası/CC'si veya OSC mesajı gönder.
    case output(OutputEvent)
    /// Uygulama/adres açma, medya tuşları, fare, ekran, AppleScript, değiştirici kilidi, hareket oynatma…
    case system(SystemAction)
    /// Araç döngüsünde `delta` adım (kadran tıkı başına bir araç).
    case cycleStep(UUID, Int)
    /// Tuş basılı kaldıkça değiştirici/tuş tut; bırakınca bırak.
    case hold(HeldKeys)
    /// Photoshop opaklık/akış değerini adım adım değiştir (kadran tıkı başına %5).
    case valueStep(BrushValue, Int)
    /// Photoshop opaklık/akış değerini doğrudan ayarla (%).
    case valueSet(BrushValue, Int)

    public var title: String {
        switch self {
        case .passThrough: return "Wacom'un tuşu (değiştirme)"
        case .nothing: return "Hiçbir şey"
        case .shortcut(let c): return "Kısayol \(c.displayName)"
        case .sequence(let cs): return "Sıra: " + cs.map(\.displayName).joined(separator: " → ")
        case .command(let c): return c.title
        case .runShortcut(let n): return "Kestirme: \(n)"
        case .macro(let steps): return "Makro (\(steps.count) adım)"
        case .radialMenu: return "Radyal menü"
        case .output(let e): return e.title
        case .system(let a): return a.title
        case .cycleStep(_, let d): return d > 0 ? "Sonraki araç" : "Önceki araç"
        case .hold(let h): return "Basılıyken: \(h.title)"
        case .valueStep(let v, let d): return "\(v.title) \(d > 0 ? "artır" : "azalt")"
        case .valueSet(let v, let p): return "\(v.title) %\(p)"
        }
    }
}

public enum CompanionCommand: String, Codable, CaseIterable, Sendable {
    case nextLayer, layer1, layer2, layer3
    case cycleMapArea, togglePipeline, toggleSmoothing
    case mapActiveWindow, selectMapRegion, togglePrecision, restoreWacomArea
    case toggleRecording, stopPlayback, clearStickyModifiers, showTiltViewer
    /// Sabitleme yöntemini doğrudan seç (radyal menüden hızlı geçiş) ve gücünü değiştir
    case smoothOff, smoothStreamLine, smoothStabilizer, smoothMotionFilter, smoothPulledString, smoothOneEuro
    case smoothStronger, smoothWeaker
    /// Yalnız kalem: tablet tuşları ve kadranlar (bu komutu tetikleyen tuş hariç) yok sayılır
    case togglePenOnly
    /// Ekranda tuş haritası (öndeki uygulamada tuşların görevleri)
    case toggleKeyMap

    /// Komutun seçtiği sabitleme yöntemi (yalnız yöntem komutlarında).
    public var smoothingMode: SmoothingMode? {
        switch self {
        case .smoothOff: return .off
        case .smoothStreamLine: return .streamLine
        case .smoothStabilizer: return .stabilizer
        case .smoothMotionFilter: return .motionFilter
        case .smoothPulledString: return .pulledString
        case .smoothOneEuro: return .oneEuro
        default: return nil
        }
    }

    public var title: String {
        switch self {
        case .nextLayer: return "Sonraki katman"
        case .layer1: return "Katman 1'e dön"
        case .layer2: return "Katman 2"
        case .layer3: return "Katman 3"
        case .cycleMapArea: return "Kalem alanını değiştir"
        case .togglePipeline: return "Kalem işlemeyi aç/kapat"
        case .toggleSmoothing: return "Yumuşatmayı aç/kapat"
        case .mapActiveWindow: return "Kalem alanı: aktif pencere"
        case .selectMapRegion: return "Kalem alanı: bölge seç"
        case .togglePrecision: return "Hassas mod aç/kapat"
        case .restoreWacomArea: return "Kalem alanı: Wacom ayarına dön"
        case .toggleRecording: return "Hareket kaydını başlat/durdur"
        case .stopPlayback: return "Hareket oynatmayı durdur"
        case .clearStickyModifiers: return "Değiştirici kilidini kaldır"
        case .showTiltViewer: return "Canlı kalem (3D) penceresi"
        case .smoothOff: return "Sabitleme: kapalı"
        case .smoothStreamLine: return "Sabitleme: StreamLine"
        case .smoothStabilizer: return "Sabitleme: Sabitleme"
        case .smoothMotionFilter: return "Sabitleme: Hareket filtresi"
        case .smoothPulledString: return "Sabitleme: İp çekme"
        case .smoothOneEuro: return "Sabitleme: Hıza duyarlı"
        case .smoothStronger: return "Sabitleme gücünü artır"
        case .smoothWeaker: return "Sabitleme gücünü azalt"
        case .togglePenOnly: return "Yalnız kalem (tuşları kilitle) aç/kapat"
        case .toggleKeyMap: return "Tuş haritasını göster/gizle"
        }
    }
}

/// Kadran hızlanması: tıklar hızlı geldikçe her tık birden çok kez uygulanır.
public struct Acceleration: Codable, Hashable, Sendable {
    /// Bu hızın (tık/sn) altında hızlanma yok.
    public var startSpeed: Double
    /// Tık/sn başına eklenen çarpan.
    public var gain: Double
    public var maxMultiplier: Int

    public init(startSpeed: Double = 8, gain: Double = 0.12, maxMultiplier: Int = 6) {
        self.startSpeed = startSpeed; self.gain = gain; self.maxMultiplier = maxMultiplier
    }

    /// `dt`: aynı tetiğin önceki tıkından bu yana geçen süre (sn).
    public func multiplier(dt: Double?) -> Int {
        guard let dt, dt > 0 else { return 1 }
        let speed = 1 / dt
        guard speed > startSpeed else { return 1 }
        return min(maxMultiplier, 1 + Int(((speed - startSpeed) * gain).rounded(.down)))
    }
}

public struct TabletKeyRule: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    /// `*` = tüm uygulamalar; aksi halde bundle id (profil kimliğiyle aynı).
    public var appID: String
    public var trigger: KeyChord
    /// Kuralın geçerli olduğu katman (1…3). nil = her katmanda.
    public var layer: Int?
    public var label: String
    public var tap: TabletAction
    /// Doluysa: iki vuruş `doubleTapWindow` içinde gelirse bu çalışır; tek vuruş bu süre kadar gecikir.
    public var doubleTap: TabletAction?
    public var acceleration: Acceleration?
    /// Doluysa: tuş `longPressThreshold` kadar basılı tutulunca bu çalışır (yalnız ExpressKey'ler; kadran tıkları anlıktır).
    public var longPress: TabletAction?

    public init(id: UUID = UUID(), appID: String, trigger: KeyChord, layer: Int? = nil, label: String = "",
                tap: TabletAction = .passThrough, doubleTap: TabletAction? = nil, acceleration: Acceleration? = nil,
                longPress: TabletAction? = nil) {
        self.id = id; self.appID = appID; self.trigger = trigger; self.layer = layer; self.label = label
        self.tap = tap; self.doubleTap = doubleTap; self.acceleration = acceleration; self.longPress = longPress
    }
}

/// Kural motoru: saf mantık, saat dışarıdan verilir (test edilebilir).
/// `handle` → hemen yapılacaklar; çift dokunma bekleyen tek vuruşlar `tick` ile zamanı gelince çıkar.
public struct TabletKeyEngine: Sendable {
    public enum Output: Equatable, Sendable {
        case swallow          // orijinal vuruşu yut, hiçbir şey yapma
        case passThrough      // orijinal vuruşu geçir
        case perform(TabletAction, times: Int)
        /// Basılı tutma eylemi başladı / bitti (tuş bırakıldı)
        case holdBegin(HeldKeys)
        case holdEnd(HeldKeys)
    }

    public var rules: [TabletKeyRule]
    public var layer: Int = 1
    public var doubleTapWindow: Double = 0.30
    public var longPressThreshold: Double = 0.45

    private var lastTime: [KeyChord: Double] = [:]
    private var pending: (rule: TabletKeyRule, deadline: Double)?
    private var holding: (rule: TabletKeyRule, deadline: Double, consumed: Bool)?
    /// Basılı tutulan "hold" kuralları (tuş kodu → tutulanlar)
    private var held: [Int: HeldKeys] = [:]
    /// Tuş "basılıyken tut" eylemiyle basılı mı (koruma tekrar olaylarını engellemesin)
    public func isHolding(_ keyCode: Int) -> Bool { held[keyCode] != nil }

    public init(rules: [TabletKeyRule] = []) { self.rules = rules }

    /// Ön plandaki uygulamaya ve katmana göre eşleşen kural: önce uygulamaya özel, sonra `*`; önce katmana özel, sonra katmansız.
    public func rule(for chord: KeyChord, app: String?) -> TabletKeyRule? {
        let cands = rules.filter { $0.trigger == chord && ($0.layer == nil || $0.layer == layer) }
        func score(_ r: TabletKeyRule) -> Int {
            (r.appID == app ? 2 : (r.appID == "*" ? 0 : -100)) + (r.layer != nil ? 1 : 0)
        }
        return cands.filter { score($0) >= 0 }.max { score($0) < score($1) }
    }

    public mutating func handle(_ chord: KeyChord, at t: Double, app: String?) -> [Output] {
        // Basılı tutulan tuşun tekrar olayları yutulur
        if held[chord.keyCode] != nil { return [.swallow] }
        var out = flushPending(now: t, except: chord)
        let dt = lastTime[chord].map { t - $0 }
        lastTime[chord] = t
        guard let r = rule(for: chord, app: app) else {
            out.append(.passThrough); return out
        }
        if case .hold(let h) = r.tap {
            held[chord.keyCode] = h
            out.append(.holdBegin(h))
            return out
        }
        if r.longPress != nil {
            // Karar bırakmada (kısa) ya da eşikte (uzun) verilir.
            holding = (r, t + longPressThreshold, false)
            out.append(.swallow)
            return out
        }
        return out + tapDecision(r, at: t, dt: dt)
    }

    /// Wacom'un bırakma olayı. Yalnız uzun basma kuralı basılıyken bir şey üretir.
    public mutating func handleUp(_ chord: KeyChord, at t: Double) -> [Output] {
        if let h = held.removeValue(forKey: chord.keyCode) { return [.holdEnd(h)] }
        guard let h = holding, h.rule.trigger == chord else { return [] }
        holding = nil
        if h.consumed { return [] }
        if h.rule.doubleTap != nil {
            // Basma çoktan yutuldu: "geçir" sonucu tetik tuşunu yeniden göndermek demektir.
            return tapDecision(h.rule, at: t, dt: nil).map { $0 == .passThrough ? .perform(.shortcut(chord), times: 1) : $0 }
        }
        return [deferred(h.rule)]
    }

    private mutating func tapDecision(_ r: TabletKeyRule, at t: Double, dt: Double?) -> [Output] {
        var out: [Output] = []
        if let dbl = r.doubleTap {
            if let p = pending, p.rule.id == r.id, t <= p.deadline {
                pending = nil
                out.append(perform(dbl, times: 1))
            } else {
                pending = (r, t + doubleTapWindow)
                out.append(.swallow)
            }
            return out
        }
        let n = r.acceleration?.multiplier(dt: dt) ?? 1
        out.append(perform(r.tap, times: n))
        return out
    }

    /// Süresi dolan bekleyen tek vuruşu / uzun basmayı çalıştırır.
    public mutating func tick(now t: Double) -> [Output] {
        var out: [Output] = []
        if let h = holding, !h.consumed, t > h.deadline, let lp = h.rule.longPress {
            holding?.consumed = true
            out.append(perform(lp, times: 1))
        }
        if let p = pending, t > p.deadline {
            pending = nil
            out.append(deferred(p.rule))
        }
        return out
    }

    /// Bekletilmiş tek vuruş: orijinal olay çoktan yutulduğu için "geçir" yerine tetik tuşu yeniden gönderilir.
    private mutating func deferred(_ r: TabletKeyRule) -> Output {
        if case .passThrough = r.tap { return .perform(.shortcut(r.trigger), times: 1) }
        return perform(r.tap, times: 1)
    }

    public var nextDeadline: Double? {
        let h = (holding?.consumed == false) ? holding?.deadline : nil
        return [pending?.deadline, h].compactMap { $0 }.min()
    }

    private mutating func flushPending(now t: Double, except chord: KeyChord) -> [Output] {
        guard let p = pending else { return [] }
        if p.rule.trigger == chord && t <= p.deadline { return [] }   // çift dokunma adayı, handle karar verir
        pending = nil
        return [deferred(p.rule)]
    }

    private mutating func perform(_ a: TabletAction, times: Int) -> Output {
        switch a {
        case .passThrough: return times == 1 ? .passThrough : .perform(.passThrough, times: times)
        case .nothing: return .swallow
        case .command(let c):
            switch c {
            case .nextLayer: layer = layer % 3 + 1
            case .layer1: layer = 1
            case .layer2: layer = 2
            case .layer3: layer = 3
            default: break
            }
            return .perform(a, times: 1)
        case .radialMenu: return .perform(a, times: 1)
        default: return .perform(a, times: times)
        }
    }
}
