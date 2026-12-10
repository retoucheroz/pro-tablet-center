import Foundation

/// Bir uygulamaya (veya tümüne) ait kalem ayarları.
public struct PenProfile: Codable, Equatable, Identifiable, Sendable {
    /// `*` = tüm uygulamalar (varsayılan profil); aksi halde bundle id.
    public var id: String
    public var displayName: String
    public var enabled: Bool
    public var pressure: PressureCurve
    public var smoothing: SmoothingSettings
    /// Kalem yan düğmesiyle sürükleyince ⌃⌥ + sol sürükleme (Photoshop: fırça boyutu / sertlik).
    public var brushDrag: BrushDragTrigger = .off
    /// Kalem tablete değmezken yan düğme basılı tutulup oynatılınca sayfa kaydırılır (imleç yerinde kalır).
    public var hoverScroll: BrushDragTrigger = .off
    /// Havada kaydırma yalnız bu kalem düğmesinden ("Upper" / "Lower" / "Third"); nil = o fare düğmesini gönderen her kalem düğmesi.
    public var hoverScrollSlot: String?

    public init(id: String, displayName: String, enabled: Bool = true,
                pressure: PressureCurve = .linear, smoothing: SmoothingSettings = .init(),
                brushDrag: BrushDragTrigger = .off, hoverScroll: BrushDragTrigger = .off) {
        self.id = id; self.displayName = displayName; self.enabled = enabled
        self.pressure = pressure; self.smoothing = smoothing; self.brushDrag = brushDrag; self.hoverScroll = hoverScroll
    }

    enum CodingKeys: String, CodingKey { case id, displayName, enabled, pressure, smoothing, brushDrag, hoverScroll, hoverScrollSlot }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        displayName = try c.decode(String.self, forKey: .displayName)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        pressure = try c.decodeIfPresent(PressureCurve.self, forKey: .pressure) ?? .linear
        smoothing = try c.decodeIfPresent(SmoothingSettings.self, forKey: .smoothing) ?? .init()
        brushDrag = try c.decodeIfPresent(BrushDragTrigger.self, forKey: .brushDrag) ?? .off
        hoverScroll = try c.decodeIfPresent(BrushDragTrigger.self, forKey: .hoverScroll) ?? .off
        hoverScrollSlot = try c.decodeIfPresent(String.self, forKey: .hoverScrollSlot)
    }

    public static let defaultID = "*"
}

/// Hangi kalem düğmesi sürüklenince fırça boyutu/sertlik hareketine dönüşür.
/// Düğme sürüklenmeden bırakılırsa normal tıkı (sağ / orta) korunur.
public enum BrushDragTrigger: String, Codable, CaseIterable, Sendable {
    case off, right, middle
    public var title: String {
        switch self {
        case .off: return "Kapalı"
        case .right: return "Sağ tık düğmesi"
        case .middle: return "Orta tık düğmesi"
        }
    }
    /// CGEvent düğme numarası (sağ 1, orta 2)
    public var button: Int64? { self == .right ? 1 : self == .middle ? 2 : nil }
}

public struct CompanionSettings: Codable, Equatable, Sendable {
    public var version: Int = 7
    public var pipelineEnabled: Bool = true
    public var profiles: [PenProfile] = [PenProfile(id: PenProfile.defaultID, displayName: "Tüm uygulamalar")]
    /// Tablet tuşu kuralları (v2).
    public var tabletRules: [TabletKeyRule] = []
    public var tabletKeysEnabled: Bool = true
    /// Radyal menüler (v3). İlk açılışta "Genel" menüsü hazır gelir.
    public var radialMenus: [RadialMenu] = { let sm = RadialTemplates.smoothing(); return [RadialTemplates.general(smoothingMenu: sm.id), sm] }()
    /// Profil kimliği (`*` veya bundle id) → ⌃⌥⌘R ile açılacak menü.
    public var appMenus: [String: UUID] = [:]
    /// MIDI/OSC çıkışı (v4).
    public var output = OutputSettings()
    /// Kalem alanı (v5).
    public var area = AreaSettings()
    /// Kadranla araç döngüleri (v6).
    public var toolCycles: [ToolCycle] = []
    /// Yanlışlıkla basma koruması
    public var keyGuard: KeyGuardMode = .off

    public init() { appMenus[PenProfile.defaultID] = radialMenus[0].id }

    enum CodingKeys: String, CodingKey { case version, pipelineEnabled, profiles, tabletRules, tabletKeysEnabled, radialMenus, appMenus, output, area, toolCycles, keyGuard }

    /// Profile atanmış menü; yoksa varsayılan profilin menüsü.
    public func menu(for appID: String?) -> RadialMenu? {
        let id = appID.flatMap { appMenus[$0] } ?? appMenus[PenProfile.defaultID]
        return radialMenus.first { $0.id == id }
    }
    public func menu(id: UUID) -> RadialMenu? { radialMenus.first { $0.id == id } }

    /// Eski sürüm dosyaları eksik alanlarla da okunur (alan yoksa varsayılan).
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let def = CompanionSettings()
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        pipelineEnabled = try c.decodeIfPresent(Bool.self, forKey: .pipelineEnabled) ?? def.pipelineEnabled
        profiles = try c.decodeIfPresent([PenProfile].self, forKey: .profiles) ?? def.profiles
        tabletRules = try c.decodeIfPresent([TabletKeyRule].self, forKey: .tabletRules) ?? []
        tabletKeysEnabled = try c.decodeIfPresent(Bool.self, forKey: .tabletKeysEnabled) ?? true
        if let m = try c.decodeIfPresent([RadialMenu].self, forKey: .radialMenus) {
            radialMenus = m
            appMenus = try c.decodeIfPresent([String: UUID].self, forKey: .appMenus) ?? [:]
        } else {
            radialMenus = def.radialMenus; appMenus = def.appMenus
        }
        output = try c.decodeIfPresent(OutputSettings.self, forKey: .output) ?? OutputSettings()
        area = try c.decodeIfPresent(AreaSettings.self, forKey: .area) ?? AreaSettings()
        toolCycles = try c.decodeIfPresent([ToolCycle].self, forKey: .toolCycles) ?? []
        keyGuard = try c.decodeIfPresent(KeyGuardMode.self, forKey: .keyGuard) ?? .off
        if version < 7 { addSmoothingMenu(); version = 7 }
    }

    /// v7: sabitleme yöntemleri radyal menüye bir kez eklenir; "yumuşatmayı aç/kapat" dilimleri bu alt menüyü açar.
    mutating func addSmoothingMenu() {
        let existing = radialMenus.first { $0.items.contains { $0.action == .command(.smoothStreamLine) } }
        let sm = existing ?? RadialTemplates.smoothing()
        if existing == nil { radialMenus.append(sm) }
        for i in radialMenus.indices {
            for j in radialMenus[i].items.indices where radialMenus[i].items[j].action == .command(.toggleSmoothing) {
                radialMenus[i].items[j].action = .radialMenu(sm.id)
                if radialMenus[i].items[j].label == "Yumuşatma" { radialMenus[i].items[j].label = "Sabitleme" }
            }
        }
    }

    /// Ön plandaki uygulama için geçerli profil: özel profil etkinse o, değilse varsayılan.
    public func profile(for bundleID: String?) -> PenProfile {
        if let b = bundleID, let p = profiles.first(where: { $0.id == b && $0.enabled }) { return p }
        return profiles.first(where: { $0.id == PenProfile.defaultID }) ?? PenProfile(id: "*", displayName: "Tüm uygulamalar")
    }

    public mutating func upsert(_ p: PenProfile) {
        if let i = profiles.firstIndex(where: { $0.id == p.id }) { profiles[i] = p } else { profiles.append(p) }
    }
}

/// JSON dosyasına atomik kayıt; bozuk dosyada varsayılana döner ve bozuk dosyayı saklar.
public final class SettingsStore {
    public let url: URL
    public init(url: URL) { self.url = url }

    public static var defaultURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("WacomCompanion/settings.json")
    }

    public func load() -> CompanionSettings {
        guard let data = try? Data(contentsOf: url) else { return CompanionSettings() }
        do { return try JSONDecoder().decode(CompanionSettings.self, from: data) }
        catch {
            let bad = url.deletingPathExtension().appendingPathExtension("bozuk-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: url, to: bad)
            return CompanionSettings()
        }
    }

    public func save(_ s: CompanionSettings) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(s).write(to: url, options: .atomic)
    }
}
