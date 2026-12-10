import Foundation

/// Bağlı tablete ve kaleme göre hangi 3D modelin gösterileceği.
///
/// Her model `Models3D/<asset>.usdz` dosyasıdır (Blender betikleri: `build_ptk670.py`, `build_propen3.py`,
/// diğerleri `build_device.py` + `device_specs.json`). Buradaki tanım uygulamanın bildiği her şeyi taşır:
/// ad, model kodu, USB ürün kimlikleri, gövde ve etkin alan ölçüsü, seçilebilir parçalar (3D düğüm adı ↔ Wacom
/// tuş adı) ve kutudan çıkan kalem. 3D düğüm adları `device_specs.json` ile aynı olmalı (testler denetler).
public struct TabletSpec: Sendable, Hashable, Identifiable {
    public enum Family: String, Sendable { case intuosPro, intuosProGen2, intuos, oneByWacom, cintiq, cintiqPro, movink, wacomOne }

    public struct Control: Sendable, Hashable {
        public enum Kind: String, Sendable { case ringKey, ringCenter, dial, expressKey, touchRing }
        /// 3D düğüm adı (ör. "LeftRing_Top")
        public var node: String
        /// Wacom tercihlerindeki ad (ExpressKey `ButtonName`, kadran/halka `TouchRings` anahtarı)
        public var button: String
        public var kind: Kind
        /// Etiket sütunu: −1 sol, 1 sağ
        public var side: Int
        public var title: String
    }

    public var id: String
    public var name: String
    public var sku: String
    public var family: Family
    /// USB ürün kimlikleri (üretici 0x056A)
    public var productIDs: [Int]
    /// Gövde (en × derinlik × kalınlık) ve etkin alan (en × boy), mm
    public var size: (w: Double, d: Double, t: Double)
    public var activeArea: (w: Double, h: Double)
    public var asset: String
    public var controls: [Control]
    public var pen: PenSpec.ID
    public var isDisplay: Bool { family == .cintiq || family == .cintiqPro || family == .movink || family == .wacomOne }

    public var dials: [Control] { controls.filter { $0.kind == .dial || $0.kind == .touchRing } }
    public var keys: [Control] { controls.filter { $0.kind != .dial && $0.kind != .touchRing } }
    public func control(button: String) -> Control? { controls.first { $0.button == button } }
    public func control(node: String) -> Control? { controls.first { $0.node == node } }

    public static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    public func hash(into h: inout Hasher) { h.combine(id) }
}

public struct PenSpec: Sendable, Hashable, Identifiable {
    public typealias ID = String
    public var id: ID
    public var name: String
    public var sku: String
    public var asset: String
    /// Yan düğmeler (Wacom yuva adı: "Upper", "Lower", "Third"); uç her kalemde "Tip"
    public var buttons: [String]
    public var hasEraser: Bool
    /// Sürücünün yakınlık olayında bildirdiği araç kimlikleri (tam eşleşme)
    public var toolIDs: [Int]
}

public enum DeviceCatalog {
    // MARK: Kalemler

    /// Araç kimlikleri libwacom `wacom.stylus` ve Linux çekirdeğinden (eski çekirdeklerin bildirdiği takma adlar dahil).
    public static let pens: [PenSpec] = [
        PenSpec(id: "propen3", name: "Pro Pen 3", sku: "ACP50000", asset: "propen3", buttons: ["Upper", "Lower", "Third"],
                hasEraser: false, toolIDs: [0x200, 0x4200, 0x8200, 0x202, 0x20A]),   // 0x202/0x20A: Pro Pen 3E (silgili)
        PenSpec(id: "propen2", name: "Pro Pen 2", sku: "KP-504E", asset: "propen2", buttons: ["Upper", "Lower"],
                hasEraser: true, toolIDs: [0x842, 0x84A, 0x802, 0x80A, 0x10802, 0x1080A, 0x14802, 0x1480A, 0x16802, 0x1680A, 0x18802, 0x1880A]),
        PenSpec(id: "propenslim", name: "Pro Pen slim", sku: "KP-301E", asset: "propenslim", buttons: ["Upper", "Lower"],
                hasEraser: true, toolIDs: [0x10842, 0x1084A, 0x100842, 0x10084A]),
        PenSpec(id: "propen3d", name: "Pro Pen 3D", sku: "KP-505", asset: "propen3d", buttons: ["Upper", "Lower", "Third"],
                hasEraser: false, toolIDs: [0x8842, 0x80842]),
        PenSpec(id: "pen4k", name: "Wacom Pen 4K", sku: "LP-1100K", asset: "pen4k", buttons: ["Upper", "Lower"],
                hasEraser: false, toolIDs: [0x862]),
        PenSpec(id: "lp190", name: "One by Wacom Pen", sku: "LP-190K", asset: "lp190", buttons: ["Upper"],
                hasEraser: false, toolIDs: []),
        PenSpec(id: "onepen", name: "Wacom One Pen", sku: "CP-91300", asset: "onepen", buttons: ["Upper", "Lower"],
                hasEraser: false, toolIDs: []),
        PenSpec(id: "artpen", name: "Art Pen", sku: "KP-701E", asset: "artpen", buttons: ["Upper", "Lower"],
                hasEraser: true, toolIDs: [0x804, 0x80C, 0x10804, 0x1080C, 0x204]),   // 0x204: Art Pen 2
        PenSpec(id: "airbrush", name: "Airbrush", sku: "KP-400E", asset: "airbrush", buttons: ["Upper"],
                hasEraser: true, toolIDs: [0x902, 0x90A, 0x10902, 0x1090A, 0x912, 0x913, 0x91A, 0x91B, 0xD12, 0xD1A]),
    ]

    // MARK: Tabletler

    /// PTK-x70: iki ExpressKey halkası (4 yön + orta) ve iki kadran; adlar Wacom Center'ın çizgilerinden (2026-12-02).
    static let ptkControls: [TabletSpec.Control] = {
        func ring(_ side: String, _ pairs: [(Int, String, String)]) -> [TabletSpec.Control] {
            pairs.map { n, part, pos in
                .init(node: "\(side)Ring_\(part)", button: "\(side)Button\(n)", kind: part == "Center" ? .ringCenter : .ringKey,
                      side: side == "Left" ? -1 : 1, title: "\(side == "Left" ? "Sol" : "Sağ") halka · \(pos) tuş")
            }
        }
        return ring("Left", [(1, "Top", "üst"), (2, "Right", "sağ"), (3, "Left", "sol"), (4, "Bottom", "alt"), (5, "Center", "orta")])
            + ring("Right", [(1, "Top", "üst"), (2, "Right", "sağ"), (3, "Bottom", "alt"), (4, "Left", "sol"), (5, "Center", "orta")])
            + [.init(node: "LeftDial", button: "leftdial", kind: .dial, side: -1, title: "Sol kadran"),
               .init(node: "RightDial", button: "rightdial", kind: .dial, side: 1, title: "Sağ kadran")]
    }()

    /// PTH-x60 / x51: solda dikey ExpressKey sütunu, ortasında Touch Ring ve onun orta tuşu.
    /// Wacom tuş adları sürücüde "LeftButton1…8" olarak geçiyor; bu cihazlarda doğrulanmadı (cihaz yok).
    static func pthControls(keys: Int) -> [TabletSpec.Control] {
        var out: [TabletSpec.Control] = (1...keys).map {
            .init(node: "Key_\($0)", button: "LeftButton\($0)", kind: .expressKey, side: -1, title: "ExpressKey \($0)")
        }
        out.append(.init(node: "TouchRing_Center", button: "TouchRingButton", kind: .ringCenter, side: -1, title: "Touch Ring · orta tuş"))
        out.append(.init(node: "TouchRing", button: "touchring", kind: .touchRing, side: -1, title: "Touch Ring"))
        return out
    }

    /// CTL-x100: üst kenarda dört ExpressKey (sürücüde "TopButton1…"; cihazda doğrulanmadı).
    static let ctlControls: [TabletSpec.Control] = (1...4).map {
        .init(node: "Key_\($0)", button: "TopButton\($0)", kind: .expressKey, side: $0 <= 2 ? -1 : 1, title: "ExpressKey \($0)")
    }

    /// Ölçüler Wacom'un ürün sayfalarından, USB kimlikleri libwacom'dan (2026-12-03; ayrıntı README).
    public static let tablets: [TabletSpec] = [
        // Intuos Pro (2025): S'de tek halka + tek kadran (sol yarı), M/L'de ikişer
        TabletSpec(id: "ptk470", name: "Intuos Pro S", sku: "PTK-470", family: .intuosPro, productIDs: [0x3F5, 0x3F6],
                   size: (215, 163, 7), activeArea: (187, 105), asset: "ptk470",
                   controls: ptkControls.filter { $0.node.hasPrefix("Left") }, pen: "propen3"),
        TabletSpec(id: "ptk670", name: "Intuos Pro M", sku: "PTK-670", family: .intuosPro, productIDs: [0x3F7, 0x3F8],
                   size: (291, 206, 7), activeArea: (263, 148), asset: "ptk670", controls: ptkControls, pen: "propen3"),
        TabletSpec(id: "ptk870", name: "Intuos Pro L", sku: "PTK-870", family: .intuosPro, productIDs: [0x3F9, 0x3FA, 0x401],
                   size: (377, 253, 7), activeArea: (349, 195), asset: "ptk870", controls: ptkControls, pen: "propen3"),
        // Intuos Pro (2017; 2013 kuşağı PTH-x51 en yakın model olarak bunları gösterir)
        TabletSpec(id: "pth460", name: "Intuos Pro S", sku: "PTH-460", family: .intuosProGen2, productIDs: [0x392, 0x393, 0x3DC, 0x3DD, 0x314],
                   size: (269, 170, 8.45), activeArea: (160, 100), asset: "pth460", controls: pthControls(keys: 6), pen: "propen2"),
        TabletSpec(id: "pth660", name: "Intuos Pro M", sku: "PTH-660", family: .intuosProGen2, productIDs: [0x357, 0x360, 0x315],
                   size: (338, 219, 8), activeArea: (224, 148), asset: "pth660", controls: pthControls(keys: 8), pen: "propen2"),
        TabletSpec(id: "pth860", name: "Intuos Pro L", sku: "PTH-860", family: .intuosProGen2, productIDs: [0x358, 0x361, 0x317],
                   size: (430, 287, 8), activeArea: (311, 216), asset: "pth860", controls: pthControls(keys: 8), pen: "propen2"),
        // Intuos (2018)
        TabletSpec(id: "ctl4100", name: "Intuos S", sku: "CTL-4100", family: .intuos, productIDs: [0x374, 0x376, 0x377, 0x3C5, 0x3C6],
                   size: (200, 160, 8.8), activeArea: (152, 95), asset: "ctl4100", controls: ctlControls, pen: "pen4k"),
        TabletSpec(id: "ctl6100", name: "Intuos M", sku: "CTL-6100", family: .intuos, productIDs: [0x375, 0x378, 0x379, 0x3C7, 0x3C8],
                   size: (264, 200, 8.8), activeArea: (216, 135), asset: "ctl6100", controls: ctlControls, pen: "pen4k"),
        // One by Wacom (CTL-471/671 öncülleri dahil)
        TabletSpec(id: "ctl472", name: "One by Wacom S", sku: "CTL-472", family: .oneByWacom, productIDs: [0x37A, 0x300],
                   size: (210, 146, 8.7), activeArea: (152, 95), asset: "ctl472", controls: [], pen: "lp190"),
        TabletSpec(id: "ctl672", name: "One by Wacom M", sku: "CTL-672", family: .oneByWacom, productIDs: [0x37B, 0x301],
                   size: (277, 189, 8.7), activeArea: (216, 135), asset: "ctl672", controls: [], pen: "lp190"),
        // Ekranlı tabletler (Cintiq Pro'ların arka tuşları üstten görünmez; modelde yok)
        TabletSpec(id: "dtk1660", name: "Cintiq 16", sku: "DTK-1660", family: .cintiq, productIDs: [0x390, 0x396, 0x3AE, 0x3B0],
                   size: (422, 285, 24.5), activeArea: (344, 194), asset: "dtk1660", controls: [], pen: "propen2"),
        TabletSpec(id: "dtk2260", name: "Cintiq 22", sku: "DTK-2260", family: .cintiq, productIDs: [0x391],
                   size: (570, 359, 40), activeArea: (476, 268), asset: "dtk2260", controls: [], pen: "propen2"),
        TabletSpec(id: "dth167", name: "Cintiq Pro 16", sku: "DTH-167", family: .cintiqPro, productIDs: [0x3B2, 0x3B3],
                   size: (410, 266, 22), activeArea: (344, 194), asset: "dth167", controls: [], pen: "propen2"),
        TabletSpec(id: "dth227", name: "Cintiq Pro 22", sku: "DTH-227", family: .cintiqPro, productIDs: [0x3D0],
                   size: (517, 312, 30), activeArea: (476, 268), asset: "dth227", controls: [], pen: "propen3"),
        TabletSpec(id: "dth135", name: "Movink 13", sku: "DTH-135", family: .movink, productIDs: [0x3F0],
                   size: (319.5, 205.2, 6.6), activeArea: (294, 165), asset: "dth135", controls: [], pen: "propen3"),
        TabletSpec(id: "dtc133", name: "Wacom One 13", sku: "DTC-133", family: .wacomOne, productIDs: [0x3A6, 0x3BD],
                   size: (357, 225, 14.6), activeArea: (294, 166), asset: "dtc133", controls: [], pen: "onepen"),
    ]

    public static let defaultTablet = tablets.first { $0.id == "ptk670" }!
    public static let defaultPen = pens.first { $0.id == "propen3" }!

    public static func tablet(id: String) -> TabletSpec? { tablets.first { $0.id == id.lowercased() } }
    public static func pen(id: String) -> PenSpec? { pens.first { $0.id == id.lowercased() } }

    // MARK: Eşleme

    /// Tablet seçimi: önce USB ürün kimliği, sonra model kodu (ör. "PTK-670", "PTH660"), sonra ürün adı
    /// ("Intuos Pro M", "Wacom One by Wacom S" …). Hiçbiri tutmazsa en yakın aile, o da yoksa nil.
    public static func resolveTablet(productID: Int? = nil, model: String? = nil, name: String? = nil) -> TabletSpec? {
        if let p = productID, p != 0, let t = tablets.first(where: { $0.productIDs.contains(p) }) { return t }
        for s in [model, name].compactMap({ $0 }) {
            let key = s.uppercased().filter { $0.isLetter || $0.isNumber }
            if let t = tablets.first(where: { key.contains($0.sku.uppercased().filter { $0.isLetter || $0.isNumber }) }) { return t }
        }
        guard let n = name?.lowercased(), !n.isEmpty else { return nil }
        let size: Character? = {
            let words = n.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            for w in words.reversed() where w.count == 1 { return w.first }
            return nil
        }()
        func pick(_ ids: [Character: String], _ fallback: String) -> TabletSpec? {
            tablet(id: size.flatMap { ids[$0] } ?? fallback)
        }
        let big = n.contains("22") || n.contains("24") || n.contains("27") || n.contains("32")
        if n.contains("movink") { return tablet(id: "dth135") }
        if n.contains("cintiq pro") { return tablet(id: big ? "dth227" : "dth167") }
        if n.contains("cintiq") { return tablet(id: big ? "dtk2260" : "dtk1660") }
        if n.contains("wacom one") && !n.contains("by") { return tablet(id: "dtc133") }
        if n.contains("one by wacom") || n.contains("one by") { return pick(["s": "ctl472", "m": "ctl672"], "ctl472") }
        if n.contains("intuos pro") || n.contains("intuos4") || n.contains("intuos5") {
            return pick(["s": "ptk470", "m": "ptk670", "l": "ptk870"], "ptk670")
        }
        if n.contains("intuos") { return pick(["s": "ctl4100", "m": "ctl6100"], "ctl4100") }
        return nil
    }

    /// Kalem seçimi: sürücünün araç kimliği (tam, sonra alt 12 bit), yoksa tabletin kutudan çıkan kalemi.
    public static func resolvePen(toolID: Int?, tablet: TabletSpec?) -> PenSpec {
        if let id = toolID, id != 0 {
            if let p = pens.first(where: { $0.toolIDs.contains(id) }) { return p }
            let low = id & 0xFFF
            // Alt 12 bit aynı ailedir (ör. 0x10802 → 0x802); 0x842 hem slim hem 3D'de geçer, tam kimlik gerekir
            if low != 0x842, let p = pens.first(where: { $0.toolIDs.contains { $0 & 0xFFF == low } }) { return p }
        }
        return tablet.flatMap { pen(id: $0.pen) } ?? defaultPen
    }

    /// Hata ayıklama: `--force-model ptk870` ya da `--force-model pth660,propen2`
    public static func forced(_ args: [String]) -> (tablet: TabletSpec?, pen: PenSpec?) {
        var tab: TabletSpec?, pn: PenSpec?
        for flag in ["--force-model", "--force-pen"] {
            guard let i = args.firstIndex(of: flag), i + 1 < args.count else { continue }
            for part in args[i + 1].split(separator: ",").map(String.init) {
                if let t = tablet(id: part) { tab = t } else if let p = pen(id: part) { pn = p }
            }
        }
        return (tab, pn)
    }
}
