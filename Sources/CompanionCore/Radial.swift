import Foundation

/// Makro adımı.
public enum MacroStep: Codable, Hashable, Sendable {
    case shortcut(KeyChord)
    case text(String)
    /// Saniye.
    case delay(Double)
    case command(CompanionCommand)
    case runShortcut(String)

    public var title: String {
        switch self {
        case .shortcut(let c): return c.displayName
        case .text(let t): return "“\(t.prefix(24))”"
        case .delay(let d): return String(format: "%.2f sn bekle", d)
        case .command(let c): return c.title
        case .runShortcut(let n): return "Kestirme: \(n)"
        }
    }
}

public struct RadialItem: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var label: String
    /// SF Symbol adı.
    public var symbol: String
    public var action: TabletAction

    public init(id: UUID = UUID(), label: String, symbol: String = "circle", action: TabletAction) {
        self.id = id; self.label = label; self.symbol = symbol; self.action = action
    }
}

public struct RadialMenu: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var items: [RadialItem]

    public init(id: UUID = UUID(), name: String, items: [RadialItem]) {
        self.id = id; self.name = name; self.items = items
    }

    public static let maxItems = 8
}

/// Dilim geometrisi: ilk dilim tepede (saat 12), saat yönünde artar.
public enum RadialGeometry {
    /// `dx`, `dy`: merkezden uzaklık (ekran koordinatı: y aşağı doğru artar).
    /// Ölü bölge içinde veya `count == 0` ise nil.
    public static func slice(dx: Double, dy: Double, count: Int, deadzone: Double) -> Int? {
        guard count > 0, (dx * dx + dy * dy).squareRoot() >= deadzone else { return nil }
        // Tepeden saat yönünde açı: atan2(dx, -dy) → [−π, π]
        var a = atan2(dx, -dy)
        if a < 0 { a += 2 * .pi }
        let w = 2 * Double.pi / Double(count)
        return Int(((a + w / 2) / w).rounded(.down)) % count
    }

    /// Dilim merkezinin açısı (radyan, tepeden saat yönünde).
    public static func centerAngle(index: Int, count: Int) -> Double {
        2 * Double.pi / Double(count) * Double(index)
    }
}

public enum RadialTemplates {
    /// Sabitleme yöntemleri ve güç: kalemi kaldırmadan hızlı geçiş.
    public static func smoothing() -> RadialMenu {
        RadialMenu(name: "Sabitleme", items: [
            RadialItem(label: "StreamLine", symbol: "scribble.variable", action: .command(.smoothStreamLine)),
            RadialItem(label: "Sabitleme", symbol: "line.diagonal", action: .command(.smoothStabilizer)),
            RadialItem(label: "Hareket filtresi", symbol: "waveform.path", action: .command(.smoothMotionFilter)),
            RadialItem(label: "Güç +", symbol: "plus.circle", action: .command(.smoothStronger)),
            RadialItem(label: "Kapalı", symbol: "nosign", action: .command(.smoothOff)),
            RadialItem(label: "Güç −", symbol: "minus.circle", action: .command(.smoothWeaker)),
            RadialItem(label: "İp çekme", symbol: "point.topleft.down.to.point.bottomright.curvepath", action: .command(.smoothPulledString)),
            RadialItem(label: "Hıza duyarlı", symbol: "speedometer", action: .command(.smoothOneEuro)),
        ])
    }

    public static func general(smoothingMenu: UUID? = nil) -> RadialMenu {
        RadialMenu(name: "Genel", items: [
            RadialItem(label: "Geri al", symbol: "arrow.uturn.backward", action: .shortcut(KeyChord(keyCode: 6, modifiers: 0x10_0000))),
            RadialItem(label: "Yinele", symbol: "arrow.uturn.forward", action: .shortcut(KeyChord(keyCode: 6, modifiers: 0x12_0000))),
            RadialItem(label: "Kopyala", symbol: "doc.on.doc", action: .shortcut(KeyChord(keyCode: 8, modifiers: 0x10_0000))),
            RadialItem(label: "Yapıştır", symbol: "doc.on.clipboard", action: .shortcut(KeyChord(keyCode: 9, modifiers: 0x10_0000))),
            RadialItem(label: "Kaydet", symbol: "square.and.arrow.down", action: .shortcut(KeyChord(keyCode: 1, modifiers: 0x10_0000))),
            RadialItem(label: "Kalem alanı", symbol: "rectangle.on.rectangle", action: .command(.cycleMapArea)),
            RadialItem(label: "Sabitleme", symbol: "scribble.variable", action: smoothingMenu.map { .radialMenu($0) } ?? .command(.toggleSmoothing)),
            RadialItem(label: "Katman", symbol: "square.3.layers.3d", action: .command(.nextLayer)),
        ])
    }

    /// Kullanıcının Wacom'daki Photoshop atamalarından (F4, F2, ⇧⌘X, ⇧⌘A) + yaygın araçlardan.
    public static func photoshop() -> (main: RadialMenu, tools: RadialMenu) {
        let cmd: UInt64 = 0x10_0000, sh: UInt64 = 0x02_0000
        let tools = RadialMenu(name: "Photoshop araçları", items: [
            RadialItem(label: "Fırça", symbol: "paintbrush.pointed", action: .shortcut(KeyChord(keyCode: 11, modifiers: 0))),
            RadialItem(label: "Silgi", symbol: "eraser", action: .shortcut(KeyChord(keyCode: 14, modifiers: 0))),
            RadialItem(label: "Kement", symbol: "lasso", action: .shortcut(KeyChord(keyCode: 37, modifiers: 0))),
            RadialItem(label: "Taşı", symbol: "arrow.up.and.down.and.arrow.left.and.right", action: .shortcut(KeyChord(keyCode: 9, modifiers: 0))),
            RadialItem(label: "Damga", symbol: "seal", action: .shortcut(KeyChord(keyCode: 1, modifiers: 0))),
            RadialItem(label: "Yama/Onarım", symbol: "bandage", action: .shortcut(KeyChord(keyCode: 38, modifiers: 0))),
        ])
        let main = RadialMenu(name: "Photoshop", items: [
            RadialItem(label: "Frekans Ayırma", symbol: "waveform.path", action: .shortcut(KeyChord(keyCode: 118, modifiers: 0))),
            RadialItem(label: "Highpass/Noise", symbol: "camera.filters", action: .shortcut(KeyChord(keyCode: 120, modifiers: 0))),
            RadialItem(label: "Liquify", symbol: "drop", action: .shortcut(KeyChord(keyCode: 7, modifiers: cmd | sh))),
            RadialItem(label: "Camera Raw", symbol: "camera.aperture", action: .shortcut(KeyChord(keyCode: 0, modifiers: cmd | sh))),
            RadialItem(label: "Katman kopyala", symbol: "square.on.square", action: .shortcut(KeyChord(keyCode: 38, modifiers: cmd))),
            RadialItem(label: "Yeni katman", symbol: "plus.square.on.square", action: .shortcut(KeyChord(keyCode: 45, modifiers: cmd | sh))),
            RadialItem(label: "Dönüştür", symbol: "skew", action: .shortcut(KeyChord(keyCode: 17, modifiers: cmd))),
            RadialItem(label: "Araçlar", symbol: "hammer", action: .radialMenu(tools.id)),
        ])
        return (main, tools)
    }

    /// Dodge & burn (Photoshop): fırça, renkleri sıfırla/değiştir, D&B katmanları arası geçiş, düşük akış ayarları.
    /// Kadranı akış/opaklığa bağlamak için Kadranlar sayfasındaki "Photoshop akış ±%5" seçilir.
    public static func dodgeBurn() -> RadialMenu {
        let alt: UInt64 = 0x08_0000
        return RadialMenu(name: "Dodge & Burn", items: [
            RadialItem(label: "Fırça", symbol: "paintbrush.pointed", action: .shortcut(KeyChord(keyCode: 11, modifiers: 0))),
            RadialItem(label: "Renk değiştir", symbol: "arrow.left.arrow.right", action: .shortcut(KeyChord(keyCode: 7, modifiers: 0))),
            RadialItem(label: "Siyah / beyaz", symbol: "circle.lefthalf.filled", action: .shortcut(KeyChord(keyCode: 2, modifiers: 0))),
            RadialItem(label: "Üst katman", symbol: "arrow.up.square", action: .shortcut(KeyChord(keyCode: 30, modifiers: alt))),
            RadialItem(label: "Akış %5", symbol: "drop", action: .valueSet(.flow, 5)),
            RadialItem(label: "Akış %10", symbol: "drop.halffull", action: .valueSet(.flow, 10)),
            RadialItem(label: "Opaklık %100", symbol: "circle.fill", action: .valueSet(.opacity, 100)),
            RadialItem(label: "Alt katman", symbol: "arrow.down.square", action: .shortcut(KeyChord(keyCode: 33, modifiers: alt))),
        ])
    }
}
