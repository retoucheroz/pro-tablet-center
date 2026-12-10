import XCTest
@testable import CompanionCore

final class ToolCycleTests: XCTestCase {
    func testStepWrapsAndClamps() {
        var c = ToolCycle(name: "t", appID: "*", tools: (0..<4).map { .init(name: "\($0)", chord: KeyChord(keyCode: $0, modifiers: 0)) })
        XCTAssertEqual(c.step(from: 3, by: 1), 0)
        XCTAssertEqual(c.step(from: 0, by: -1), 3)
        XCTAssertEqual(c.step(from: 1, by: 6), 3)
        c.wrap = false
        XCTAssertEqual(c.step(from: 3, by: 1), 3)
        XCTAssertEqual(c.step(from: 0, by: -2), 0)
    }

    func testPhotoshopPresetAndSettingsRoundTrip() throws {
        let p = try XCTUnwrap(ToolPresets.preset(for: "com.adobe.Photoshop"))
        XCTAssertEqual(p.tools.first?.0, "Fırça")
        XCTAssertEqual(p.tools.first?.1, KeyChord(keyCode: 11, modifiers: 0))   // B
        var s = CompanionSettings()
        s.toolCycles = [ToolCycle(name: "PS", appID: "com.adobe.Photoshop", tools: p.tools.prefix(10).map { .init(name: $0.0, chord: $0.1) })]
        let d = try JSONEncoder().encode(s)
        XCTAssertEqual(try JSONDecoder().decode(CompanionSettings.self, from: d).toolCycles.first?.tools.count, 10)
        // Eski ayar dosyası (toolCycles yok) okunur
        XCTAssertEqual(try JSONDecoder().decode(CompanionSettings.self, from: Data("{}".utf8)).toolCycles.count, 0)
    }

    /// Kadran modlarının kısayolları Wacom biçimine çevrilebilir ve birbirinden farklı (uygulama hedefinde ayrı test edilir)
    func testCycleChordsEncodable() {
        let mods: [UInt64] = [0x1C_0000, 0x0E_0000, 0x16_0000, 0x1A_0000, 0x1E_0000, 0x06_0000]
        var seen = Set<String>()
        for m in mods {
            for code in [105, 107] {
                let e = WacomKeystroke.encode(KeyChord(keyCode: code, modifiers: m))
                XCTAssertNotNil(e)
                XCTAssertTrue(seen.insert(e!).inserted)
                XCTAssertEqual(WacomKeystroke.chord(e!), KeyChord(keyCode: code, modifiers: m))
            }
        }
    }

    func testSystemActionAndCycleCodable() throws {
        let actions: [TabletAction] = [.system(.media(.playPause)), .system(.stickyModifier(0x02_0000)), .cycleStep(UUID(), -1),
                                       .system(.screen(.screenshotRegion)), .system(.openApp("com.apple.finder"))]
        for a in actions {
            let d = try JSONEncoder().encode(a)
            XCTAssertEqual(try JSONDecoder().decode(TabletAction.self, from: d), a)
        }
    }

    func testMotionNormalizeAndScale() {
        let raw = [(t: 10.0, x: 110.0, y: 220.0, p: 0.5, tx: 0.1, ty: 0.0, down: true),
                   (t: 10.5, x: 310.0, y: 420.0, p: 0.8, tx: 0.2, ty: 0.1, down: true)]
        let s = MotionRecording.normalize(raw, in: (x: 100, y: 200, w: 400, h: 400))
        XCTAssertEqual(s.count, 2)
        XCTAssertEqual(s[0].x, 0.025, accuracy: 1e-9); XCTAssertEqual(s[1].t, 0.5, accuracy: 1e-9)
        var r = MotionRecording(name: "m", reference: .window, samples: s)
        r.recordedSize = [400, 400]
        // Farklı boyuttaki pencereye esneyerek uyar
        let p = r.point(s[1], in: (x: 0, y: 0, w: 800, h: 400))
        XCTAssertEqual(p.x, 420, accuracy: 1e-9); XCTAssertEqual(p.y, 220, accuracy: 1e-9)
        // Oran korunursa ortalanır
        r.keepAspect = true
        let q = r.point(s[1], in: (x: 0, y: 0, w: 800, h: 400))
        XCTAssertEqual(q.x, 200 + 0.525 * 400, accuracy: 1e-9)
    }

    func testFunctionCatalogMeasuredCodes() {
        XCTAssertEqual(WacomFunctions.name(40), "Ayarlar (Wacom)")
        XCTAssertEqual(WacomFunctions.function(61)?.panel, "Radial menu")
        XCTAssertEqual(WacomFunctions.name(42), "Hassas mod")
        XCTAssertEqual(WacomFunctions.dialName(51), "Döndür")
        // Wacom Center'daki gibi bir işlev birden çok grupta olabilir (Önerilen + Klavye); grup içinde tekrar yok
        for g in WacomFunctions.Group.allCases {
            let codes = WacomFunctions.all.filter { $0.group == g }.map(\.code)
            XCTAssertEqual(Set(codes).count, codes.count, g.rawValue)
        }
        XCTAssertEqual(WacomFunctions.function(9)?.wacomIcon, "02keys02-modifier")
    }
}
