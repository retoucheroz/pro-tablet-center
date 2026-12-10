import XCTest
@testable import CompanionCore

final class DeviceModelTests: XCTestCase {
    func testTabletByUSBProductID() {
        XCTAssertEqual(DeviceCatalog.resolveTablet(productID: 0x3F7)?.id, "ptk670")
        XCTAssertEqual(DeviceCatalog.resolveTablet(productID: 0x3F8)?.id, "ptk670")   // Bluetooth
        XCTAssertEqual(DeviceCatalog.resolveTablet(productID: 0x3F5)?.id, "ptk470")
        XCTAssertEqual(DeviceCatalog.resolveTablet(productID: 0x401)?.id, "ptk870")
        XCTAssertEqual(DeviceCatalog.resolveTablet(productID: 0x357)?.id, "pth660")
        XCTAssertEqual(DeviceCatalog.resolveTablet(productID: 0x315)?.id, "pth660")   // PTH-651 → en yakın
        XCTAssertEqual(DeviceCatalog.resolveTablet(productID: 0x374)?.id, "ctl4100")
        XCTAssertEqual(DeviceCatalog.resolveTablet(productID: 0x379)?.id, "ctl6100")
        XCTAssertEqual(DeviceCatalog.resolveTablet(productID: 0x37B)?.id, "ctl672")
        XCTAssertEqual(DeviceCatalog.resolveTablet(productID: 0x390)?.id, "dtk1660")
        XCTAssertEqual(DeviceCatalog.resolveTablet(productID: 0x3F0)?.id, "dth135")
    }

    func testTabletByModelCodeAndName() {
        XCTAssertEqual(DeviceCatalog.resolveTablet(model: "PTK-870")?.id, "ptk870")
        XCTAssertEqual(DeviceCatalog.resolveTablet(model: "PTH660")?.id, "pth660")
        XCTAssertEqual(DeviceCatalog.resolveTablet(productID: 0x9999, model: "CTL-4100WL")?.id, "ctl4100")
        XCTAssertEqual(DeviceCatalog.resolveTablet(name: "Wacom Intuos Pro L")?.id, "ptk870")
        XCTAssertEqual(DeviceCatalog.resolveTablet(name: "Intuos S")?.id, "ctl4100")
        XCTAssertEqual(DeviceCatalog.resolveTablet(name: "Intuos M")?.id, "ctl6100")
        XCTAssertEqual(DeviceCatalog.resolveTablet(name: "One by Wacom M")?.id, "ctl672")
        XCTAssertEqual(DeviceCatalog.resolveTablet(name: "Wacom Cintiq Pro 22")?.id, "dth227")
        XCTAssertEqual(DeviceCatalog.resolveTablet(name: "Wacom Cintiq 16")?.id, "dtk1660")
        XCTAssertEqual(DeviceCatalog.resolveTablet(name: "Wacom One 13")?.id, "dtc133")
        XCTAssertNil(DeviceCatalog.resolveTablet(productID: 0x1234, name: "Some Mouse"))
        XCTAssertNil(DeviceCatalog.resolveTablet())
    }

    func testPenByToolID() {
        let ptk = DeviceCatalog.tablet(id: "ptk670")
        XCTAssertEqual(DeviceCatalog.resolvePen(toolID: 0x200, tablet: ptk).id, "propen3")
        XCTAssertEqual(DeviceCatalog.resolvePen(toolID: 0x842, tablet: ptk).id, "propen2")
        XCTAssertEqual(DeviceCatalog.resolvePen(toolID: 0x84A, tablet: ptk).id, "propen2")    // silgi ucu
        XCTAssertEqual(DeviceCatalog.resolvePen(toolID: 0x10842, tablet: ptk).id, "propenslim")
        XCTAssertEqual(DeviceCatalog.resolvePen(toolID: 0x8842, tablet: ptk).id, "propen3d")
        XCTAssertEqual(DeviceCatalog.resolvePen(toolID: 0x862, tablet: ptk).id, "pen4k")
        XCTAssertEqual(DeviceCatalog.resolvePen(toolID: 0x10804, tablet: ptk).id, "artpen")
        XCTAssertEqual(DeviceCatalog.resolvePen(toolID: 0x902, tablet: ptk).id, "airbrush")
        // Bilinmeyen kimlik ama aynı aile (alt 12 bit) → o kalem
        XCTAssertEqual(DeviceCatalog.resolvePen(toolID: 0x20804, tablet: ptk).id, "artpen")
        // 0x842 ailesi belirsiz (slim / 3D / Pro Pen 2): tam eşleşme yoksa tabletin kalemi
        XCTAssertEqual(DeviceCatalog.resolvePen(toolID: 0x40842, tablet: ptk).id, "propen3")
        // Kimlik yok → tabletle gelen kalem
        XCTAssertEqual(DeviceCatalog.resolvePen(toolID: nil, tablet: DeviceCatalog.tablet(id: "ctl4100")).id, "pen4k")
        XCTAssertEqual(DeviceCatalog.resolvePen(toolID: 0, tablet: DeviceCatalog.tablet(id: "pth860")).id, "propen2")
        XCTAssertEqual(DeviceCatalog.resolvePen(toolID: nil, tablet: nil).id, "propen3")
    }

    func testForcedFlags() {
        let f = DeviceCatalog.forced(["app", "--force-model", "pth660,artpen"])
        XCTAssertEqual(f.tablet?.id, "pth660"); XCTAssertEqual(f.pen?.id, "artpen")
        XCTAssertEqual(DeviceCatalog.forced(["--force-pen", "airbrush"]).pen?.id, "airbrush")
        XCTAssertNil(DeviceCatalog.forced(["--force-model"]).tablet)
        XCTAssertNil(DeviceCatalog.forced(["--force-model", "nope"]).tablet)
    }

    /// PTK-670'in parça adları ve Wacom tuş adları önceki sabit tabloyla birebir aynı (görünüm değişmesin).
    func testPTK670ControlsUnchanged() {
        let t = DeviceCatalog.tablet(id: "ptk670")!
        let map = Dictionary(uniqueKeysWithValues: t.controls.map { ($0.button, $0.node) })
        XCTAssertEqual(map, [
            "LeftButton1": "LeftRing_Top", "LeftButton2": "LeftRing_Right", "LeftButton3": "LeftRing_Left",
            "LeftButton4": "LeftRing_Bottom", "LeftButton5": "LeftRing_Center",
            "RightButton1": "RightRing_Top", "RightButton2": "RightRing_Right", "RightButton3": "RightRing_Bottom",
            "RightButton4": "RightRing_Left", "RightButton5": "RightRing_Center",
            "leftdial": "LeftDial", "rightdial": "RightDial",
        ])
        XCTAssertEqual(t.dials.map(\.button), ["leftdial", "rightdial"])
    }

    func testCatalogIsConsistent() {
        XCTAssertEqual(Set(DeviceCatalog.tablets.map(\.id)).count, DeviceCatalog.tablets.count)
        var pids = Set<Int>()
        for t in DeviceCatalog.tablets {
            XCTAssertNotNil(DeviceCatalog.pen(id: t.pen), t.id)
            XCTAssertGreaterThan(t.size.w, t.activeArea.w, t.id); XCTAssertGreaterThan(t.size.d, t.activeArea.h, t.id)
            for p in t.productIDs { XCTAssertTrue(pids.insert(p).inserted, "PID \(String(p, radix: 16)) iki kez") }
            XCTAssertEqual(Set(t.controls.map(\.node)).count, t.controls.count, t.id)
            XCTAssertEqual(Set(t.controls.map(\.button)).count, t.controls.count, t.id)
        }
        var tools = Set<Int>()
        for p in DeviceCatalog.pens { for id in p.toolIDs { XCTAssertTrue(tools.insert(id).inserted, "araç \(String(id, radix: 16)) iki kez") } }
    }

    /// Her modelin USDZ'si var ve tanımdaki parça düğümleri Blender'ın ürettiği düğümlerle aynı.
    func testAssetsAndNodeNamesMatchModels() throws {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Models3D")
        let built = try JSONSerialization.jsonObject(with: Data(contentsOf: dir.appendingPathComponent("check/built_nodes.json"))) as? [String: [String]] ?? [:]
        for t in DeviceCatalog.tablets {
            XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent(t.asset + ".usdz").path), t.asset)
            guard t.asset != "ptk670" else { continue }   // el yapımı betik; düğümleri testPTK670ControlsUnchanged
            let nodes = Set(try XCTUnwrap(built[t.asset], t.asset))
            XCTAssertEqual(Set(t.controls.map(\.node)), nodes, t.id)
        }
        for p in DeviceCatalog.pens {
            XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent(p.asset + ".usdz").path), p.asset)
            guard p.asset != "propen3" else { continue }
            let nodes = Set(try XCTUnwrap(built[p.asset], p.asset))
            for b in ["Tip"] + p.buttons { XCTAssertTrue(nodes.contains("Pen_" + b), "\(p.id) Pen_\(b)") }
        }
    }
}

final class HoverScrollSlotTests: XCTestCase {
    func testSlotRoundTripAndLegacyDecode() throws {
        var p = PenProfile(id: "*", displayName: "Tüm")
        p.hoverScroll = .middle; p.hoverScrollSlot = "Third"
        let back = try JSONDecoder().decode(PenProfile.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(back.hoverScrollSlot, "Third")
        let legacy = #"{"id":"*","displayName":"Tüm","hoverScroll":"middle"}"#.data(using: .utf8)!
        let old = try JSONDecoder().decode(PenProfile.self, from: legacy)
        XCTAssertEqual(old.hoverScroll, .middle); XCTAssertNil(old.hoverScrollSlot)
    }
}
