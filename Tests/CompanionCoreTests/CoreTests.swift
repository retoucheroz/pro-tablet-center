import XCTest
@testable import CompanionCore

final class PressureCurveTests: XCTestCase {
    func testLinearIsIdentity() {
        let c = PressureCurve.linear
        XCTAssertTrue(c.isIdentity)
        for p in stride(from: 0.0, through: 1.0, by: 0.1) { XCTAssertEqual(c.apply(p), p, accuracy: 0.01) }
        let lut = PressureLUT(c)
        XCTAssertEqual(lut.map(0.37), 0.37, accuracy: 1e-9)
    }

    func testSoftBoostsLowPressureFirmReduces() {
        XCTAssertGreaterThan(PressureCurve.soft.apply(0.25), 0.4)
        XCTAssertLessThan(PressureCurve.firm.apply(0.25), 0.1)
    }

    func testMonotonicAndBounded() {
        for c in [PressureCurve.soft, .firm, PressureCurve(c1: .init(x: 0.9, y: 0), c2: .init(x: 0.1, y: 1))] {
            var last = -1.0
            for i in 0...200 {
                let y = c.apply(Double(i) / 200)
                XCTAssertGreaterThanOrEqual(y, last - 1e-9); XCTAssertTrue((0...1).contains(y))
                last = y
            }
        }
    }

    func testZeroStaysZeroAndThresholds() {
        let c = PressureCurve(inputMin: 0.1, inputMax: 0.8, outputMin: 0.2, outputMax: 0.9)
        XCTAssertEqual(c.apply(0), 0)
        XCTAssertEqual(c.apply(0.05), 0)                  // eşik altı
        XCTAssertEqual(c.apply(0.8), 0.9, accuracy: 1e-6)  // doygunluk
        XCTAssertEqual(c.apply(1.0), 0.9, accuracy: 1e-6)
        XCTAssertEqual(c.apply(0.1000001), 0.2, accuracy: 1e-3)
    }

    func testLUTMatchesCurve() {
        let c = PressureCurve.soft, lut = PressureLUT(c)
        for i in 1...100 { let p = Double(i) / 100; XCTAssertEqual(lut.map(p), c.apply(p), accuracy: 0.002) }
    }
}

final class SmoothingTests: XCTestCase {
    func testPulledStringHoldsInsideRadius() {
        var s = StrokeSmoother(settings: .init(mode: .pulledString, strength: 0.5)) // r = 21
        _ = s.filter(x: 0, y: 0, t: 0)
        let a = s.filter(x: 10, y: 0, t: 0.01)
        XCTAssertEqual(a.x, 0); XCTAssertEqual(a.y, 0)
        let b = s.filter(x: 100, y: 0, t: 0.02)
        XCTAssertEqual(b.x, 100 - s.settings.radiusPx, accuracy: 1e-9)
    }

    func testOneEuroReducesJitter() {
        var s = StrokeSmoother(settings: .init(mode: .oneEuro, strength: 0.8))
        var rawVar = 0.0, outVar = 0.0
        for i in 0..<400 {
            let noise = (i % 2 == 0 ? 1.0 : -1.0) * 2
            let o = s.filter(x: 500 + noise, y: 300, t: Double(i) / 200)
            if i > 50 { rawVar += noise * noise; outVar += (o.x - 500) * (o.x - 500) }
        }
        XCTAssertLessThan(outVar, rawVar * 0.2)
    }

    func testOneEuroFollowsFastMotion() {
        var s = StrokeSmoother(settings: .init(mode: .oneEuro, strength: 0.4))
        var o = (x: 0.0, y: 0.0)
        for i in 0..<200 { o = s.filter(x: Double(i) * 10, y: 0, t: Double(i) / 200) }
        XCTAssertLessThan(abs(o.x - 1990), 60) // ~2000 px/s hareketinde gecikme küçük
    }

    func testResetStartsFresh() {
        var s = StrokeSmoother(settings: .init(mode: .pulledString, strength: 1))
        _ = s.filter(x: 0, y: 0, t: 0); _ = s.filter(x: 500, y: 0, t: 0.1)
        s.reset()
        let r = s.filter(x: 900, y: 900, t: 0.2)
        XCTAssertEqual(r.x, 900); XCTAssertEqual(r.y, 900)
    }
}

/// Procreate tarzı sabitleme yöntemleri: titreşimi azaltmalı, hızlı çizgide gecikme sınırlı kalmalı.
final class StabilizationModeTests: XCTestCase {
    /// 200 Hz, dikeyde ±amp px titreşimli yatay çizgi; dönen: (titreşim gücü oranı, son noktadaki gecikme px)
    private func run(_ settings: SmoothingSettings, speed: Double = 400, amp: Double = 3, n: Int = 400,
                     spikeEvery: Int = 0) -> (jitter: Double, lag: Double) {
        var s = StrokeSmoother(settings: settings)
        var rawE = 0.0, outE = 0.0, last = (x: 0.0, y: 0.0), lastX = 0.0
        for i in 0..<n {
            let t = Double(i) / 200
            var noise = (i % 2 == 0 ? 1.0 : -1.0) * amp
            if spikeEvery > 0, i % spikeEvery == 0 { noise = 40 }
            let x = speed * t
            last = s.filter(x: x, y: 300 + noise, t: t); lastX = x
            if i > 60 { rawE += noise * noise; outE += (last.y - 300) * (last.y - 300) }
        }
        return (outE / rawE, lastX - last.x)
    }

    func testStreamLineSmoothsWithBoundedLag() {
        let r = run(.init(mode: .streamLine, strength: 0.5))
        XCTAssertLessThan(r.jitter, 0.05)
        XCTAssertLessThan(r.lag, SmoothingSettings(mode: .streamLine, strength: 0.5).streamLength * 1.2)   // gecikme iz uzunluğuyla sınırlı
    }

    func testStreamLineLagDoesNotGrowWithSpeed() {
        // Yola bağlı: 5 kat hızlı çizgide gecikme (px) neredeyse aynı kalır; şekil küçülmez
        let st = SmoothingSettings(mode: .streamLine, strength: 0.5)
        let slow = run(st, speed: 300, amp: 0), fast = run(st, speed: 1500, amp: 0)
        XCTAssertLessThan(fast.lag, slow.lag * 1.6)
        XCTAssertLessThan(fast.lag, st.streamLength * 1.2)
    }

    func testNoSpikesWithBurstyTimestamps() {
        // Sürücü olayları bazen aynı anda / 0,1 ms arayla gelir: hiçbir yöntem çizgiden sapan sıçrama üretmemeli
        for m in SmoothingMode.allCases where m != .off {
            var sm = StrokeSmoother(settings: .init(mode: m, strength: 0.6))
            var t = 0.0, worst = 0.0
            for i in 0..<600 {
                t += i % 3 == 0 ? 0.0001 : (i % 7 == 0 ? 0.012 : 0.005)
                let x = Double(i) * 2, y = 300 + sin(Double(i) / 20) * 40
                let o = sm.filter(x: x, y: y, t: t)
                if i > 20 { worst = max(worst, abs(o.y - (300 + sin(o.x / 40) * 40))) }
            }
            XCTAssertLessThan(worst, 25, "\(m) sapma \(worst)")
        }
    }

    func testFastStrokeLagIsSmall() {
        // Hızlı (1500 px/sn) düz çizgide orta güçte gecikme (px): hıza uyarlama sayesinde küçük kalmalı
        for m in [SmoothingMode.streamLine, .stabilizer, .motionFilter, .oneEuro] {
            let r = run(.init(mode: m, strength: 0.5), speed: 1500, amp: 1)
            print("LAG", m, String(format: "%.1f px  jitter %.3f", r.lag, r.jitter))
            XCTAssertLessThan(abs(r.lag), 25, "\(m)")   // ≈15 ms
        }
    }

    func testStreamLineStrengthIncreasesSmoothing() {
        let weak = run(.init(mode: .streamLine, strength: 0.1)), strong = run(.init(mode: .streamLine, strength: 0.9))
        XCTAssertLessThan(strong.jitter, weak.jitter)
        XCTAssertGreaterThan(strong.lag, weak.lag)
    }

    func testOldSettingsGetSmoothingRadialMenu() throws {
        // v5 dosyası: "Yumuşatma" dilimi aç/kapat komutundaydı; v7 bunu Sabitleme alt menüsüne bağlar
        var old = CompanionSettings()
        old.radialMenus = [RadialTemplates.general()]
        old.version = 5
        let data = try JSONEncoder().encode(old)
        let s = try JSONDecoder().decode(CompanionSettings.self, from: data)
        XCTAssertEqual(s.version, 7)
        let sm = try XCTUnwrap(s.radialMenus.first { $0.name == "Sabitleme" })
        XCTAssertTrue(sm.items.contains { $0.action == .command(.smoothStreamLine) })
        XCTAssertTrue(s.radialMenus[0].items.contains { $0.action == .radialMenu(sm.id) })
        // Bir kez eklenir: yeniden okununca çoğalmaz
        let again = try JSONDecoder().decode(CompanionSettings.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(again.radialMenus.filter { $0.name == "Sabitleme" }.count, 1)
        XCTAssertLessThanOrEqual(sm.items.count, RadialMenu.maxItems)
    }

    func testNoOvershootAtSharpCorner() {
        // 1500 px/sn sağa, sonra 90° aşağı: çıktı köşeden dışarı (x > 300) fırlamamalı
        for m in [SmoothingMode.stabilizer, .streamLine, .oneEuro, .motionFilter] {
            var f = StrokeSmoother(settings: .init(mode: m, strength: 1))
            var maxX = 0.0
            for i in 0...400 {
                let t = Double(i) / 200, d = t * 1500
                let p = d <= 300 ? (d, 0.0) : (300.0, d - 300)
                let o = f.filter(x: p.0, y: p.1, t: t)
                maxX = max(maxX, o.x)
            }
            XCTAssertLessThan(maxX, 301, "\(m)")
        }
    }

    func testFullStrengthStreamLineIsVisible() {
        // En güçlü StreamLine, 1000 px/sn çizgide bile belirgin iz bırakmalı (Photoshop'ta fark görünsün)
        var f = StrokeSmoother(settings: .init(mode: .streamLine, strength: 1))
        var o = (x: 0.0, y: 0.0)
        for i in 0...200 { let t = Double(i) / 200; o = f.filter(x: t * 1000, y: 0, t: t) }
        XCTAssertGreaterThan(1000 - o.x, 40)
    }

    func testFullStrengthStabilizerDrawsStraightLine() {
        // Titrek el: 400 px/sn yatay, ±8 px dalga (80 px aralıkla) ve rastgele titreşim. En güçlü sabitleme düz çizmeli.
        var f = StrokeSmoother(settings: .init(mode: .stabilizer, strength: 1))
        var seed: UInt64 = 7
        func r() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 33) / Double(1 << 31) - 0.5 }
        var inDev = 0.0, outDev = 0.0
        for i in 0...600 {
            let t = Double(i) / 200, x = t * 400
            let y = 8 * sin(x / 80 * 2 * .pi) + r() * 4
            let o = f.filter(x: x, y: y, t: t)
            if i > 100 { inDev = max(inDev, abs(y)); outDev = max(outDev, abs(o.y)) }
        }
        print("STAB in ±\(inDev) out ±\(outDev)")
        XCTAssertLessThan(outDev, inDev * 0.25)
    }

    func testStabilizerWindowGrowsWithSpeed() {
        let st = SmoothingSettings(mode: .stabilizer, strength: 0.5)
        XCTAssertGreaterThan(st.stabilizerWindow(speed: 2000), st.stabilizerWindow(speed: 0) * 1.4)
        let slow = run(st, speed: 50), fast = run(st, speed: 2000)
        XCTAssertLessThan(fast.jitter, 0.05)
        XCTAssertLessThan(slow.jitter, 0.2)
    }

    func testMotionFilterRejectsSpikes() {
        // Her 10 noktada bir 40 px'lik sıçrama: ortanca filtresi bunları atmalı
        let mf = run(.init(mode: .motionFilter, strength: 0.5, expression: 0), amp: 0.5, spikeEvery: 10)
        let se = run(.init(mode: .streamLine, strength: 0.2), amp: 0.5, spikeEvery: 10)
        XCTAssertLessThan(mf.jitter, 0.02)
        XCTAssertLessThan(mf.jitter, se.jitter)
    }

    func testMotionFilterExpressionKeepsMoreHandCharacter() {
        let low = run(.init(mode: .motionFilter, strength: 0.5, expression: 0))
        let high = run(.init(mode: .motionFilter, strength: 0.5, expression: 1))
        XCTAssertGreaterThan(high.jitter, low.jitter)
    }

    func testPressureSmootherFollowsAndResets() {
        var p = PressureSmoother()
        XCTAssertEqual(p.filter(0.2, t: 0, tau: 0.06), 0.2)      // ilk değer gecikmesiz
        var v = 0.0
        for i in 1...4 { v = p.filter(1.0, t: Double(i) / 200, tau: 0.06) }
        XCTAssertGreaterThan(v, 0.2); XCTAssertLessThan(v, 0.6)     // ani sıçrama yumuşar
        for i in 5...200 { v = p.filter(1.0, t: Double(i) / 200, tau: 0.06) }
        XCTAssertEqual(v, 1.0, accuracy: 0.01)                      // sonunda yetişir
        XCTAssertEqual(p.filter(0, t: 1.01, tau: 0.06), 0)          // kalkınca kuyruk yok
        XCTAssertEqual(p.filter(0.7, t: 1.02, tau: 0.06), 0.7)      // yeni vuruş temiz başlar
        XCTAssertEqual(p.filter(0.3, t: 1.03, tau: 0), 0.3)         // kapalıyken dokunmaz
    }

    func testOldSettingsDecode() throws {
        let old = #"{"mode":"pulledString","strength":0.5}"#.data(using: .utf8)!
        let s = try JSONDecoder().decode(SmoothingSettings.self, from: old)
        XCTAssertEqual(s.mode, .pulledString); XCTAssertEqual(s.pressure, 0); XCTAssertEqual(s.lastMode, .pulledString)
        let off = try JSONDecoder().decode(SmoothingSettings.self, from: #"{"mode":"off","strength":0.4}"#.data(using: .utf8)!)
        XCTAssertEqual(off.lastMode, .streamLine)
        let rt = try JSONDecoder().decode(SmoothingSettings.self, from: JSONEncoder().encode(SmoothingSettings(mode: .motionFilter, strength: 0.7, pressure: 0.4, expression: 0.8)))
        XCTAssertEqual(rt, SmoothingSettings(mode: .motionFilter, strength: 0.7, pressure: 0.4, expression: 0.8))
    }
}

final class ProfileTests: XCTestCase {
    func testProfileSelectionAndPersistence() throws {
        var s = CompanionSettings()
        s.upsert(PenProfile(id: "com.adobe.Photoshop", displayName: "Photoshop", pressure: .soft))
        XCTAssertEqual(s.profile(for: "com.adobe.Photoshop").pressure, .soft)
        XCTAssertEqual(s.profile(for: "com.apple.Safari").id, "*")
        var ps = s.profiles[1]; ps.enabled = false; s.upsert(ps)
        XCTAssertEqual(s.profile(for: "com.adobe.Photoshop").id, "*")

        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "/s.json")
        let store = SettingsStore(url: url)
        try store.save(s)
        XCTAssertEqual(store.load(), s)
        try Data("bozuk".utf8).write(to: url)
        let fresh = store.load()
        XCTAssertEqual(fresh.profiles, CompanionSettings().profiles)
        XCTAssertEqual(fresh.radialMenus.map(\.name), ["Genel", "Sabitleme"])
    }
}

final class PenProfileCodingTests: XCTestCase {
    func testOldProfileWithoutBrushDragDecodes() throws {
        let json = #"{"id":"com.adobe.Photoshop","displayName":"Photoshop","enabled":true,"pressure":{"x1":0.25,"y1":0.25,"x2":0.75,"y2":0.75},"smoothing":{}}"#
        let p = try? JSONDecoder().decode(PenProfile.self, from: Data(json.utf8))
        // eğri biçimi farklıysa en azından alan eksikliği çözümlemeyi bozmamalı
        if let p { XCTAssertEqual(p.brushDrag, .off) }
        var q = PenProfile(id: "x", displayName: "X")
        q.brushDrag = .right
        let back = try JSONDecoder().decode(PenProfile.self, from: JSONEncoder().encode(q))
        XCTAssertEqual(back, q)
        XCTAssertEqual(BrushDragTrigger.right.button, 1)
        XCTAssertEqual(BrushDragTrigger.middle.button, 2)
        XCTAssertNil(BrushDragTrigger.off.button)
        // brushDrag alanı olmayan, kodlanmış eski profil
        var obj = try JSONSerialization.jsonObject(with: JSONEncoder().encode(PenProfile(id: "y", displayName: "Y"))) as! [String: Any]
        obj.removeValue(forKey: "brushDrag")
        let old = try JSONDecoder().decode(PenProfile.self, from: JSONSerialization.data(withJSONObject: obj))
        XCTAssertEqual(old.brushDrag, .off)
    }
}

final class PressureWatchTests: XCTestCase {
    private func stroke(_ w: inout PressureWatch, pressure: Double, t0: Double, n: Int = 20) -> Bool {
        _ = w.feed(.down, pressure: pressure, t: t0, x: 0, y: 0)
        for i in 1...n { _ = w.feed(.drag, pressure: pressure, t: t0 + Double(i) * 0.03, x: Double(i) * 3, y: 0) }
        return w.feed(.up, pressure: 0, t: t0 + Double(n) * 0.03 + 0.01, x: Double(n) * 3, y: 0)
    }
    func testTwoZeroStrokesFlagLoss() {
        var w = PressureWatch()
        XCTAssertFalse(stroke(&w, pressure: 0, t0: 0))
        XCTAssertTrue(stroke(&w, pressure: 0, t0: 2))
        // bildirimden sonra sayaç baştan
        XCTAssertFalse(stroke(&w, pressure: 0, t0: 4))
    }
    func testNormalStrokeResets() {
        var w = PressureWatch()
        XCTAssertFalse(stroke(&w, pressure: 0, t0: 0))
        XCTAssertFalse(stroke(&w, pressure: 0.4, t0: 2))
        XCTAssertFalse(stroke(&w, pressure: 0, t0: 4))
    }
    func testShortTapsIgnored() {
        var w = PressureWatch()
        for i in 0..<5 { XCTAssertFalse(stroke(&w, pressure: 0, t0: Double(i), n: 3)) }
    }
}
