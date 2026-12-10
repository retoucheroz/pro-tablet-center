import XCTest
@testable import CompanionCore

final class RadialTests: XCTestCase {
    func testSliceGeometry() {
        // 8 dilim: tepe 0, sağ 2, alt 4, sol 6 (y aşağı doğru artar)
        XCTAssertEqual(RadialGeometry.slice(dx: 0, dy: -100, count: 8, deadzone: 30), 0)
        XCTAssertEqual(RadialGeometry.slice(dx: 100, dy: 0, count: 8, deadzone: 30), 2)
        XCTAssertEqual(RadialGeometry.slice(dx: 0, dy: 100, count: 8, deadzone: 30), 4)
        XCTAssertEqual(RadialGeometry.slice(dx: -100, dy: 0, count: 8, deadzone: 30), 6)
        XCTAssertEqual(RadialGeometry.slice(dx: -10, dy: -100, count: 8, deadzone: 30), 0) // tepe sınırının solu
        XCTAssertEqual(RadialGeometry.slice(dx: 70, dy: -70, count: 8, deadzone: 30), 1)
        XCTAssertNil(RadialGeometry.slice(dx: 5, dy: 5, count: 8, deadzone: 30))
        XCTAssertNil(RadialGeometry.slice(dx: 100, dy: 0, count: 0, deadzone: 30))
        XCTAssertEqual(RadialGeometry.slice(dx: 100, dy: 1, count: 3, deadzone: 0), 1)   // 3 dilim: sağ = 120° merkezli dilim
    }

    func testMenuLookupFallsBackToDefault() {
        var s = CompanionSettings()
        let general = s.radialMenus[0]
        XCTAssertEqual(s.menu(for: "com.x")?.id, general.id)
        let ps = RadialTemplates.photoshop()
        s.radialMenus += [ps.main, ps.tools]
        s.appMenus["com.adobe.Photoshop"] = ps.main.id
        XCTAssertEqual(s.menu(for: "com.adobe.Photoshop")?.name, "Photoshop")
        XCTAssertEqual(s.menu(for: nil)?.name, "Genel")
        // alt menü bağlantısı geçerli
        guard case .radialMenu(let sub) = ps.main.items.last!.action else { return XCTFail() }
        XCTAssertEqual(s.menu(id: sub)?.name, "Photoshop araçları")
        XCTAssertLessThanOrEqual(ps.main.items.count, RadialMenu.maxItems)
    }

    func testMacroAndMenuActionsRoundTrip() throws {
        var s = CompanionSettings()
        s.tabletRules = [TabletKeyRule(appID: "*", trigger: KeyChord(keyCode: 118, modifiers: 0),
                                       tap: .macro([.shortcut(KeyChord(keyCode: 6, modifiers: 0x10_0000)), .delay(0.2), .text("Merhaba ğüşİ"), .command(.nextLayer), .runShortcut("K")]),
                                       longPress: .radialMenu(s.radialMenus[0].id))]
        let back = try JSONDecoder().decode(CompanionSettings.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back, s)
    }

    func testV2FileGetsDefaultMenu() throws {
        let v2 = #"{"version":2,"pipelineEnabled":true,"profiles":[],"tabletRules":[],"tabletKeysEnabled":true}"#
        let s = try JSONDecoder().decode(CompanionSettings.self, from: Data(v2.utf8))
        XCTAssertEqual(s.radialMenus.map(\.name), ["Genel", "Sabitleme"])
        XCTAssertEqual(s.menu(for: "any")?.name, "Genel")
    }

    func testEngineRadialAction() {
        let id = UUID()
        var e = TabletKeyEngine(rules: [TabletKeyRule(appID: "*", trigger: KeyChord(keyCode: 118, modifiers: 0), tap: .radialMenu(id))])
        XCTAssertEqual(e.handle(KeyChord(keyCode: 118, modifiers: 0), at: 0, app: nil), [.perform(.radialMenu(id), times: 1)])
    }
}
