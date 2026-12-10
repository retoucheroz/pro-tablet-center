import Foundation

/// Uygulama başına kalem kullanımı.
public struct AppUsage: Codable, Hashable, Sendable {
    public var penSeconds: Double = 0
    public var strokes: Int = 0
    /// Kalem uçtayken katedilen yol (ekran pikseli).
    public var distancePx: Double = 0
    public var keyPresses: Int = 0
    public init() {}
}

public struct DayUsage: Codable, Hashable, Sendable {
    public var penSeconds: Double = 0
    public var strokes: Int = 0
    public var keyPresses: Int = 0
    public init() {}
}

/// Yalnız bu Mac'te tutulan kullanım istatistikleri (hiçbir yere gönderilmez).
public struct UsageStats: Codable, Equatable, Sendable {
    public var since: Date
    /// Bundle id → kullanım.
    public var apps: [String: AppUsage] = [:]
    /// Bundle id → görünen ad.
    public var appNames: [String: String] = [:]
    /// "yyyy-MM-dd" → günlük toplam (son 90 gün tutulur).
    public var days: [String: DayUsage] = [:]
    /// Tablet tuşu (ör. "⌘Z", "←") → basış sayısı.
    public var keys: [String: Int] = [:]
    /// Çalıştırılan eylem (ör. "Radyal › Kopyala") → sayı.
    public var actions: [String: Int] = [:]

    public init(since: Date = Date()) { self.since = since }

    public static let unknownApp = "?"

    // MARK: Toplamlar

    public var total: AppUsage {
        apps.values.reduce(into: AppUsage()) {
            $0.penSeconds += $1.penSeconds; $0.strokes += $1.strokes
            $0.distancePx += $1.distancePx; $0.keyPresses += $1.keyPresses
        }
    }

    public func topApps(_ n: Int = 8) -> [(id: String, usage: AppUsage)] {
        apps.sorted { $0.value.penSeconds == $1.value.penSeconds ? $0.key < $1.key : $0.value.penSeconds > $1.value.penSeconds }
            .prefix(n).map { ($0.key, $0.value) }
    }

    public static func top(_ d: [String: Int], _ n: Int = 8) -> [(String, Int)] {
        d.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.prefix(n).map { ($0.key, $0.value) }
    }

    /// Son `n` gün (bugün dahil, eskiden yeniye). Kayıt olmayan günler sıfır.
    public func lastDays(_ n: Int, now: Date = Date(), calendar: Calendar = .current) -> [(day: String, usage: DayUsage)] {
        (0..<n).reversed().map { back in
            let d = calendar.date(byAdding: .day, value: -back, to: now) ?? now
            let k = Self.dayKey(d, calendar: calendar)
            return (k, days[k] ?? DayUsage())
        }
    }

    static func dayKey(_ d: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}

/// Olaylardan istatistik üretir. Saf değer tipi: testlerde zaman ve takvim dışarıdan verilir.
public struct UsageRecorder {
    public private(set) var stats: UsageStats
    public var calendar: Calendar
    /// Tek bir vuruşta sayılacak en uzun süre (uyku/askıda kalma gibi uçları keser).
    public var maxStrokeSeconds: Double = 600

    private var strokeStart: Double?
    private var strokeApp: String?
    private var lastPoint: (x: Double, y: Double)?
    public private(set) var dirty = false

    public init(stats: UsageStats = UsageStats(), calendar: Calendar = .current) {
        self.stats = stats; self.calendar = calendar
    }

    public mutating func markSaved() { dirty = false }

    public mutating func reset(now: Date = Date()) {
        stats = UsageStats(since: now); strokeStart = nil; strokeApp = nil; lastPoint = nil; dirty = true
    }

    /// `t`: olay zamanı (saniye, monoton).
    public mutating func penDown(app: String?, x: Double, y: Double, t: Double) {
        if strokeStart != nil { return }
        strokeStart = t; strokeApp = app ?? UsageStats.unknownApp; lastPoint = (x, y)
    }

    public mutating func penMove(x: Double, y: Double) {
        guard strokeStart != nil, let app = strokeApp, let l = lastPoint else { return }
        let dx = x - l.x, dy = y - l.y
        let d = (dx * dx + dy * dy).squareRoot()
        lastPoint = (x, y)
        guard d.isFinite, d < 5000 else { return }   // ekran değişimi gibi sıçramaları sayma
        stats.apps[app, default: AppUsage()].distancePx += d
        dirty = true
    }

    /// `now`: gün hesabı için duvar saati.
    public mutating func penUp(t: Double, now: Date = Date()) {
        guard let s = strokeStart, let app = strokeApp else { return }
        strokeStart = nil; strokeApp = nil; lastPoint = nil
        let dur = min(max(t - s, 0), maxStrokeSeconds)
        stats.apps[app, default: AppUsage()].penSeconds += dur
        stats.apps[app, default: AppUsage()].strokes += 1
        let k = UsageStats.dayKey(now, calendar: calendar)
        stats.days[k, default: DayUsage()].penSeconds += dur
        stats.days[k, default: DayUsage()].strokes += 1
        pruneDays(now: now)
        dirty = true
    }

    public mutating func key(_ name: String, app: String?, now: Date = Date()) {
        let a = app ?? UsageStats.unknownApp
        stats.keys[name, default: 0] += 1
        stats.apps[a, default: AppUsage()].keyPresses += 1
        stats.days[UsageStats.dayKey(now, calendar: calendar), default: DayUsage()].keyPresses += 1
        dirty = true
    }

    public mutating func action(_ title: String) {
        stats.actions[title, default: 0] += 1
        dirty = true
    }

    public mutating func setName(_ name: String, for app: String) {
        if stats.appNames[app] != name { stats.appNames[app] = name; dirty = true }
    }

    private mutating func pruneDays(now: Date) {
        guard stats.days.count > 90, let cut = calendar.date(byAdding: .day, value: -90, to: now) else { return }
        let ck = UsageStats.dayKey(cut, calendar: calendar)
        stats.days = stats.days.filter { $0.key >= ck }
    }
}

/// `usage.json` deposu (ayar dosyasının yanında).
public final class UsageStore {
    public let url: URL
    public init(url: URL) { self.url = url }

    public static var defaultURL: URL {
        SettingsStore.defaultURL.deletingLastPathComponent().appendingPathComponent("usage.json")
    }

    public func load() -> UsageStats {
        guard let d = try? Data(contentsOf: url) else { return UsageStats() }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode(UsageStats.self, from: d)) ?? UsageStats()
    }

    public func save(_ s: UsageStats) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]; enc.dateEncodingStrategy = .iso8601
        try enc.encode(s).write(to: url, options: .atomic)
    }
}
