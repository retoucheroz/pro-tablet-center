import XCTest
@testable import CompanionCore

final class TabletKeyEngineTests: XCTestCase {
    let f4 = KeyChord(keyCode: 118, modifiers: 0)
    let bracket = KeyChord(keyCode: 33, modifiers: 0)
    let undo = KeyChord(keyCode: 6, modifiers: 0x10_0000)

    func testNoRulePassesThrough() {
        var e = TabletKeyEngine()
        XCTAssertEqual(e.handle(f4, at: 0, app: "x"), [.passThrough])
    }

    func testModifierMaskIgnoresNonModifierBits() {
        XCTAssertEqual(KeyChord(keyCode: 25, modifiers: 0x2000_0100), KeyChord(keyCode: 25, modifiers: 0))
        XCTAssertEqual(undo.displayName, "⌘Z")
    }

    func testAppSpecificBeatsGlobalAndOtherAppIgnored() {
        let g = TabletKeyRule(appID: "*", trigger: f4, tap: .shortcut(undo))
        let ps = TabletKeyRule(appID: "com.adobe.Photoshop", trigger: f4, tap: .nothing)
        let other = TabletKeyRule(appID: "com.other", trigger: f4, tap: .command(.cycleMapArea))
        var e = TabletKeyEngine(rules: [g, ps, other])
        XCTAssertEqual(e.handle(f4, at: 0, app: "com.adobe.Photoshop"), [.swallow])
        XCTAssertEqual(e.handle(f4, at: 1, app: "com.apple.finder"), [.perform(.shortcut(undo), times: 1)])
    }

    func testDoubleTapAndDeferredSingle() {
        let r = TabletKeyRule(appID: "*", trigger: f4, tap: .passThrough, doubleTap: .shortcut(undo))
        var e = TabletKeyEngine(rules: [r])
        // tek vuruş: önce yutulur, süre dolunca tetik tuşu yeniden gönderilir
        XCTAssertEqual(e.handle(f4, at: 0, app: nil), [.swallow])
        XCTAssertEqual(e.tick(now: 0.2), [])
        XCTAssertEqual(e.tick(now: 0.31), [.perform(.shortcut(f4), times: 1)])
        // çift vuruş
        XCTAssertEqual(e.handle(f4, at: 1.0, app: nil), [.swallow])
        XCTAssertEqual(e.handle(f4, at: 1.2, app: nil), [.perform(.shortcut(undo), times: 1)])
        XCTAssertEqual(e.tick(now: 2), [])
    }

    func testPendingSingleFlushedByOtherKey() {
        let r = TabletKeyRule(appID: "*", trigger: f4, tap: .shortcut(undo), doubleTap: .nothing)
        var e = TabletKeyEngine(rules: [r])
        _ = e.handle(f4, at: 0, app: nil)
        XCTAssertEqual(e.handle(bracket, at: 0.1, app: nil), [.perform(.shortcut(undo), times: 1), .passThrough])
    }

    func testLayers() {
        let toggle = TabletKeyRule(appID: "*", trigger: f4, tap: .command(.nextLayer))
        let l1 = TabletKeyRule(appID: "*", trigger: bracket, layer: 1, tap: .passThrough)
        let l2 = TabletKeyRule(appID: "*", trigger: bracket, layer: 2, tap: .shortcut(undo))
        var e = TabletKeyEngine(rules: [toggle, l1, l2])
        XCTAssertEqual(e.handle(bracket, at: 0, app: nil), [.passThrough])
        XCTAssertEqual(e.handle(f4, at: 1, app: nil), [.perform(.command(.nextLayer), times: 1)])
        XCTAssertEqual(e.layer, 2)
        XCTAssertEqual(e.handle(bracket, at: 2, app: nil), [.perform(.shortcut(undo), times: 1)])
        _ = e.handle(f4, at: 3, app: nil); _ = e.handle(f4, at: 4, app: nil)
        XCTAssertEqual(e.layer, 1)   // 2 → 3 → 1
    }

    func testDialAcceleration() {
        let acc = Acceleration(startSpeed: 8, gain: 0.12, maxMultiplier: 6)
        XCTAssertEqual(acc.multiplier(dt: nil), 1)
        XCTAssertEqual(acc.multiplier(dt: 0.5), 1)      // 2 tık/sn
        XCTAssertEqual(acc.multiplier(dt: 0.04), 3)     // 25 tık/sn → 1 + 2
        XCTAssertEqual(acc.multiplier(dt: 0.005), 6)    // tavan
        let r = TabletKeyRule(appID: "*", trigger: bracket, tap: .passThrough, acceleration: acc)
        var e = TabletKeyEngine(rules: [r])
        XCTAssertEqual(e.handle(bracket, at: 0, app: nil), [.passThrough])
        XCTAssertEqual(e.handle(bracket, at: 0.04, app: nil), [.perform(.passThrough, times: 3)])
    }

    func testOldSettingsFileDecodes() throws {
        let old = #"{"version":1,"pipelineEnabled":false,"profiles":[{"id":"*","displayName":"Tüm","enabled":true,"pressure":{"c1":{"x":0.33,"y":0.33},"c2":{"x":0.66,"y":0.66},"inputMin":0,"inputMax":1,"outputMin":0,"outputMax":1},"smoothing":{"mode":"off","strength":0.4}}]}"#
        let s = try JSONDecoder().decode(CompanionSettings.self, from: Data(old.utf8))
        XCTAssertFalse(s.pipelineEnabled)
        XCTAssertEqual(s.tabletRules, [])
        XCTAssertTrue(s.tabletKeysEnabled)
        // kurallar gidip gelir
        var n = s; n.tabletRules = [TabletKeyRule(appID: "*", trigger: f4, tap: .sequence([undo, f4]), doubleTap: .runShortcut("X"))]
        let back = try JSONDecoder().decode(CompanionSettings.self, from: JSONEncoder().encode(n))
        XCTAssertEqual(back, n)
    }

    func testLongPressAndShortPress() {
        let r = TabletKeyRule(appID: "*", trigger: f4, tap: .passThrough, longPress: .command(.nextLayer))
        var e = TabletKeyEngine(rules: [r])
        // kısa bas: bırakınca tetik tuşu yeniden gönderilir
        XCTAssertEqual(e.handle(f4, at: 0, app: nil), [.swallow])
        XCTAssertEqual(e.nextDeadline, 0.45)
        XCTAssertEqual(e.handleUp(f4, at: 0.13), [.perform(.shortcut(f4), times: 1)])
        XCTAssertEqual(e.tick(now: 1), [])
        // uzun bas: eşikte uzun eylem, bırakınca hiçbir şey
        XCTAssertEqual(e.handle(f4, at: 2, app: nil), [.swallow])
        XCTAssertEqual(e.tick(now: 2.3), [])
        XCTAssertEqual(e.tick(now: 2.46), [.perform(.command(.nextLayer), times: 1)])
        XCTAssertEqual(e.layer, 2)
        XCTAssertEqual(e.tick(now: 2.6), [])
        XCTAssertEqual(e.handleUp(f4, at: 3), [])
        XCTAssertNil(e.nextDeadline)
    }

    func testHoldKeepsModifierUntilRelease() {
        let r = TabletKeyRule(appID: "*", trigger: f4, tap: .hold(.option))
        var e = TabletKeyEngine(rules: [r])
        XCTAssertEqual(e.handle(f4, at: 0, app: nil), [.holdBegin(.option)])
        // Wacom'un tekrar olayları yutulur, ikinci kez başlamaz
        XCTAssertEqual(e.handle(f4, at: 0.5, app: nil), [.swallow])
        // bırakma: değiştiriciler farklı gelse de tuş kodundan eşleşir
        XCTAssertEqual(e.handleUp(KeyChord(keyCode: f4.keyCode, modifiers: 0), at: 1), [.holdEnd(.option)])
        XCTAssertEqual(e.handleUp(f4, at: 1.1), [])
        XCTAssertEqual(HeldKeys.controlOption.title, "⌃⌥")
        XCTAssertEqual(HeldKeys.space.title, "Boşluk")
    }

    func testLongPressWithDoubleTap() {
        let r = TabletKeyRule(appID: "*", trigger: f4, tap: .shortcut(undo), doubleTap: .command(.layer3), longPress: .command(.layer2))
        var e = TabletKeyEngine(rules: [r])
        _ = e.handle(f4, at: 0, app: nil)
        XCTAssertEqual(e.handleUp(f4, at: 0.1), [.swallow])          // tek mi çift mi bekleniyor
        _ = e.handle(f4, at: 0.25, app: nil)
        XCTAssertEqual(e.handleUp(f4, at: 0.3), [.perform(.command(.layer3), times: 1)])
        XCTAssertEqual(e.layer, 3)
        _ = e.handle(f4, at: 1, app: nil)
        XCTAssertEqual(e.handleUp(f4, at: 1.1), [.swallow])
        XCTAssertEqual(e.tick(now: 1.41), [.perform(.shortcut(undo), times: 1)])
    }

    func testUpWithoutHoldIsIgnored() {
        var e = TabletKeyEngine(rules: [TabletKeyRule(appID: "*", trigger: f4, tap: .shortcut(undo))])
        XCTAssertEqual(e.handleUp(f4, at: 0), [])
    }
}

final class BrushValueTests: XCTestCase {
    func testKeysForPercent() {
        XCTAssertEqual(BrushValue.opacity.keys(for: 100).map(\.keyCode), [29])          // "0"
        XCTAssertEqual(BrushValue.opacity.keys(for: 45).map(\.keyCode), [21, 23])       // "4","5"
        XCTAssertEqual(BrushValue.opacity.keys(for: 5).map(\.keyCode), [29, 23])        // "0","5"
        XCTAssertTrue(BrushValue.flow.keys(for: 10).allSatisfy { $0.modifiers == 0x02_0000 })
        XCTAssertTrue(BrushValue.opacity.keys(for: 10).allSatisfy { $0.modifiers == 0 })
    }
    func testSteppingSnapsAndClamps() {
        XCTAssertEqual(BrushValue.stepped(100, by: 1), 100)
        XCTAssertEqual(BrushValue.stepped(100, by: -1), 95)
        XCTAssertEqual(BrushValue.stepped(7, by: 1), 10)
        XCTAssertEqual(BrushValue.stepped(7, by: -1), 5)
        XCTAssertEqual(BrushValue.stepped(5, by: -1), 5)
    }
    func testDodgeBurnTemplateCodable() throws {
        let m = RadialTemplates.dodgeBurn()
        let back = try JSONDecoder().decode(RadialMenu.self, from: JSONEncoder().encode(m))
        XCTAssertEqual(back, m)
        XCTAssertTrue(m.items.contains { $0.action == .valueSet(.flow, 5) })
    }
}

final class KeyGuardTests: XCTestCase {
    func testModes() {
        XCTAssertFalse(KeyGuardMode.off.blocks(touching: true, near: true))
        XCTAssertTrue(KeyGuardMode.whileTouching.blocks(touching: true, near: true))
        XCTAssertFalse(KeyGuardMode.whileTouching.blocks(touching: false, near: true))
        XCTAssertTrue(KeyGuardMode.whileNear.blocks(touching: false, near: true))
        XCTAssertFalse(KeyGuardMode.whileNear.blocks(touching: false, near: false))
    }
    func testSettingsDecodeWithoutKeyGuard() throws {
        var obj = try JSONSerialization.jsonObject(with: JSONEncoder().encode(CompanionSettings())) as! [String: Any]
        obj.removeValue(forKey: "keyGuard")
        let s = try JSONDecoder().decode(CompanionSettings.self, from: JSONSerialization.data(withJSONObject: obj))
        XCTAssertEqual(s.keyGuard, .off)
    }
}
