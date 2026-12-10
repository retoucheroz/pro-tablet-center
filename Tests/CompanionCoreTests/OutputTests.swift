import XCTest
@testable import CompanionCore

final class OSCTests: XCTestCase {
    func testEncodingMatchesSpec() {
        // OSC 1.0 örneği: "/oscillator/4/frequency" ,f 440.0
        let d = OSC.message("/oscillator/4/frequency", [.float(440)])
        let expected: [UInt8] = Array("/oscillator/4/frequency".utf8) + [0] + Array(",f".utf8) + [0, 0] + [0x43, 0xDC, 0x00, 0x00]
        XCTAssertEqual([UInt8](d), expected)
        XCTAssertEqual(d.count % 4, 0)
    }

    func testRoundTrip() {
        let d = OSC.message("/wacom/x", [.float(0.25), .int(-3), .string("abc")])
        guard let (a, args) = OSC.decode(d) else { return XCTFail() }
        XCTAssertEqual(a, "/wacom/x")
        XCTAssertEqual(args, [.float(0.25), .int(-3), .string("abc")])
    }

    func testAddressPrefix() {
        var s = OutputSettings()
        XCTAssertEqual(s.oscAddress("pressure"), "/wacom/pressure")
        s.oscPrefix = "tablet/"; XCTAssertEqual(s.oscAddress("x"), "/tablet/x")
        s.oscPrefix = ""; XCTAssertEqual(s.oscAddress("x"), "/x")
    }
}

final class MIDITests: XCTestCase {
    func testBytesAndClamping() {
        XCTAssertEqual(MIDIBytes.cc(channel: 1, cc: 2, value: 64), [0xB0, 2, 64])
        XCTAssertEqual(MIDIBytes.cc(channel: 16, cc: 200, value: -4), [0xBF, 127, 0])
        XCTAssertEqual(MIDIBytes.noteOn(channel: 3, note: 60, velocity: 0), [0x92, 60, 1])   // hız 0 = note off olurdu
        XCTAssertEqual(MIDIBytes.noteOff(channel: 1, note: 60), [0x80, 60, 0])
        XCTAssertEqual(MIDIBytes.ump([0xB0, 2, 64]), 0x20B0_0240)
    }
}

final class PenOutputEncoderTests: XCTestCase {
    func settings() -> OutputSettings {
        var s = OutputSettings(); s.midiEnabled = true; s.oscEnabled = true; return s
    }

    func testOnlyChangesAreSent() {
        var e = PenOutputEncoder(settings: settings())
        let s = PenSample(pressure: 0.5, tiltX: 0, tiltY: 0, x: 0.5, y: 0.5, down: false)
        let first = e.encode(s)
        XCTAssertEqual(first.midi.count, 5)           // 5 CC (havada da gönderilir)
        XCTAssertEqual(first.osc.count, 6)            // 5 değer + proximity
        XCTAssertTrue(e.encode(s).isEmpty)            // aynı örnek: hiçbir şey
        var s2 = s; s2.x = 0.6
        let b = e.encode(s2)
        XCTAssertEqual(b.midi, [MIDIBytes.cc(channel: 1, cc: 18, value: 76)])
        XCTAssertEqual(b.osc.count, 1)
        XCTAssertEqual(OSC.decode(b.osc[0])?.0, "/wacom/x")
    }

    func testPenDownUpNoteAndPressureReset() {
        var e = PenOutputEncoder(settings: settings())
        _ = e.encode(PenSample(x: 0.1, y: 0.1))
        let down = e.encode(PenSample(pressure: 0.8, x: 0.1, y: 0.1, down: true))
        XCTAssertEqual(down.midi.last, MIDIBytes.noteOn(channel: 1, note: 60, velocity: 102))
        XCTAssertTrue(down.osc.contains { OSC.decode($0)?.0 == "/wacom/pen" })
        let up = e.encode(PenSample(pressure: 0, x: 0.1, y: 0.1, down: false))
        XCTAssertTrue(up.midi.contains(MIDIBytes.noteOff(channel: 1, note: 60)))
        XCTAssertTrue(up.midi.contains(MIDIBytes.cc(channel: 1, cc: 2, value: 0)))
    }

    func testHoverSuppressedAndDisabledCC() {
        var st = settings(); st.sendWhileHovering = false; st.ccTiltX = -1; st.oscEnabled = false
        var e = PenOutputEncoder(settings: st)
        XCTAssertTrue(e.encode(PenSample(x: 0.3, y: 0.3)).isEmpty)
        let b = e.encode(PenSample(pressure: 0.2, tiltX: 0.5, x: 0.3, y: 0.3, down: true))
        XCTAssertFalse(b.midi.contains { $0[1] == 16 })   // eğim X kapalı
        XCTAssertEqual(b.midi.count, 5)                   // basınç, eğimY, x, y + nota
    }

    func testProximityExitClosesNote() {
        var e = PenOutputEncoder(settings: settings())
        _ = e.encode(PenSample(pressure: 0.5, down: true))
        let b = e.encode(PenSample(pressure: 0.5, down: true), inProximity: false)
        XCTAssertTrue(b.midi.contains(MIDIBytes.noteOff(channel: 1, note: 60)))
        XCTAssertTrue(b.osc.contains { OSC.decode($0).map { $0.0 == "/wacom/proximity" && $0.1 == [.int(0)] } ?? false })
    }

    func testOneShotEvents() {
        let e = PenOutputEncoder(settings: settings())
        let n = e.encode(OutputEvent.midiNote(note: 36, velocity: 100))
        XCTAssertEqual(n.midiOn, [0x90, 36, 100]); XCTAssertEqual(n.midiOff, [0x80, 36, 0])
        XCTAssertEqual(OSC.decode(e.encode(OutputEvent.osc(address: "tetik", value: 1)).osc!)?.0, "/wacom/tetik")
        XCTAssertEqual(OSC.decode(e.encode(OutputEvent.osc(address: "/baska/yol", value: 1)).osc!)?.0, "/baska/yol")
    }

    func testSettingsBackwardCompatible() throws {
        // v3 dosyası (output alanı yok) okunabilmeli; v4 ayarları kaydedilip geri okunmalı.
        let old = #"{"version":3,"pipelineEnabled":true}"#
        let s = try JSONDecoder().decode(CompanionSettings.self, from: Data(old.utf8))
        XCTAssertEqual(s.output, OutputSettings())
        var n = CompanionSettings(); n.output.oscPort = 7000; n.output.midiEnabled = true
        let back = try JSONDecoder().decode(CompanionSettings.self, from: JSONEncoder().encode(n))
        XCTAssertEqual(back.output.oscPort, 7000)
        let action = TabletAction.output(.midiCC(cc: 20, value: 127))
        XCTAssertEqual(try JSONDecoder().decode(TabletAction.self, from: JSONEncoder().encode(action)), action)
    }
}

final class UsageTests: XCTestCase {
    var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Istanbul")!; return c }

    func testStrokesTimeDistanceAndKeys() {
        var r = UsageRecorder(calendar: cal)
        let day = cal.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 14))!
        r.penDown(app: "ps", x: 0, y: 0, t: 10)
        r.penMove(x: 3, y: 4); r.penMove(x: 3, y: 14)
        r.penUp(t: 12.5, now: day)
        r.penDown(app: "ps", x: 0, y: 0, t: 20); r.penUp(t: 21, now: day)
        r.key("⌘Z", app: "ps", now: day); r.key("⌘Z", app: nil, now: day)
        r.action("Radyal › Kopyala")
        let s = r.stats
        XCTAssertEqual(s.apps["ps"]?.strokes, 2)
        XCTAssertEqual(s.apps["ps"]!.penSeconds, 3.5, accuracy: 1e-9)
        XCTAssertEqual(s.apps["ps"]!.distancePx, 15, accuracy: 1e-9)
        XCTAssertEqual(s.keys["⌘Z"], 2)
        XCTAssertEqual(s.apps[UsageStats.unknownApp]?.keyPresses, 1)
        XCTAssertEqual(s.days["2026-11-30"]?.strokes, 2)
        XCTAssertEqual(s.days["2026-11-30"]?.keyPresses, 2)
        XCTAssertEqual(s.actions["Radyal › Kopyala"], 1)
        XCTAssertEqual(s.total.strokes, 2)
        XCTAssertTrue(r.dirty)
    }

    func testGuardsAndLastDays() {
        var r = UsageRecorder(calendar: cal)
        let now = cal.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 9))!
        r.penUp(t: 5, now: now)                         // inmeden kalkış: yok sayılır
        r.penMove(x: 100, y: 100)
        r.penDown(app: "a", x: 0, y: 0, t: 0)
        r.penMove(x: 9000, y: 0)                        // sıçrama sayılmaz
        r.penUp(t: 10_000, now: now)                    // 600 sn ile sınırlı
        XCTAssertEqual(r.stats.apps["a"]!.penSeconds, 600)
        XCTAssertEqual(r.stats.apps["a"]!.distancePx, 0)
        let days = r.stats.lastDays(7, now: now, calendar: cal)
        XCTAssertEqual(days.count, 7)
        XCTAssertEqual(days.last?.day, "2026-11-30")
        XCTAssertEqual(days.first?.day, "2026-11-24")
        XCTAssertEqual(days.last?.usage.strokes, 1)
    }

    func testStoreRoundTrip() throws {
        var r = UsageRecorder(calendar: cal)
        r.key("←", app: "x"); r.setName("Uygulama X", for: "x")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "/usage.json")
        let store = UsageStore(url: url)
        try store.save(r.stats)
        let back = store.load()
        XCTAssertEqual(back.keys, r.stats.keys)
        XCTAssertEqual(back.appNames["x"], "Uygulama X")
        XCTAssertEqual(back.since.timeIntervalSince1970, r.stats.since.timeIntervalSince1970, accuracy: 1)
    }
}

final class AreaMathTests: XCTestCase {
    // Intuos Pro M: 52600 × 29600 (16:9)
    func testFitWideTargetCropsTopBottom() {
        let r = AreaMath.fit(tabletWidth: 52600, tabletHeight: 29600, aspect: 4288.0 / 1714.0)
        XCTAssertEqual(r.width, 52600)
        XCTAssertEqual(r.aspect, 4288.0 / 1714.0, accuracy: 0.001)
        XCTAssertEqual(Double(r.top), Double(29600 - r.bottom), accuracy: 1)   // ortalı (tek sayıda ±1)
    }

    func testFitNarrowTargetCropsSides() {
        let r = AreaMath.fit(tabletWidth: 52600, tabletHeight: 29600, aspect: 4.0 / 3.0)
        XCTAssertEqual(r.height, 29600)
        XCTAssertEqual(r.aspect, 4.0 / 3.0, accuracy: 0.001)
        XCTAssertEqual(Double(r.left), Double(52600 - r.right), accuracy: 1)
    }

    func testFitSameAspectIsFullTablet() {
        XCTAssertEqual(AreaMath.fit(tabletWidth: 52600, tabletHeight: 29600, aspect: 2560.0 / 1440.0),
                       IntRect(left: 0, top: 0, right: 52600, bottom: 29600))
    }

    func testPrecisionClampsInsideDisplay() {
        let d = IntRect(left: 1512, top: 0, right: 4072, bottom: 1440)
        let c = AreaMath.precision(around: 2800, 700, in: d, scale: 4)
        XCTAssertEqual(c.width, 640); XCTAssertEqual(c.height, 360)
        XCTAssertEqual(c.left, 2480); XCTAssertEqual(c.top, 520)
        let edge = AreaMath.precision(around: 1520, 5, in: d, scale: 4)
        XCTAssertEqual(edge.left, 1512); XCTAssertEqual(edge.top, 0)
    }

    func testDecodeDriverLRCT() {
        // Sürücüden okunan gerçek değer: «data lrct0000000000000000A073000078CD0000»
        let hex = "0000000000000000A073000078CD0000"
        let d = Data(stride(from: 0, to: hex.count, by: 2).map { i -> UInt8 in
            let a = hex.index(hex.startIndex, offsetBy: i); return UInt8(hex[a...hex.index(after: a)], radix: 16)! })
        XCTAssertEqual(AreaMath.decodeLRCT(d), IntRect(left: 0, top: 0, right: 52600, bottom: 29600))
        XCTAssertNil(AreaMath.decodeLRCT(Data([1, 2])))
    }

    func testAreaSettingsBackwardCompatible() throws {
        let s = try JSONDecoder().decode(CompanionSettings.self, from: Data(#"{"version":4}"#.utf8))
        XCTAssertTrue(s.area.keepAspect)
        XCTAssertNil(s.area.originalScreen)
    }
}

final class WacomPrefsTests: XCTestCase {
    func testKeystrokeParsing() {
        XCTAssertEqual(WacomKeystroke.chord("&up;"), KeyChord(keyCode: 126, modifiers: 0))
        XCTAssertEqual(WacomKeystroke.chord("&command;z"), KeyChord(keyCode: 6, modifiers: 0x10_0000))
        XCTAssertEqual(WacomKeystroke.chord("&alt;&rsqbracket;"), KeyChord(keyCode: 30, modifiers: 0x08_0000))
        XCTAssertEqual(WacomKeystroke.chord("["), KeyChord(keyCode: 33, modifiers: 0))
        XCTAssertEqual(WacomKeystroke.chord("&command;&shift;x"), KeyChord(keyCode: 7, modifiers: 0x12_0000))
        XCTAssertNil(WacomKeystroke.chord("ab"))          // iki tuş
        XCTAssertNil(WacomKeystroke.chord(""))
        XCTAssertEqual(WacomKeystroke.display("&option;&control;"), "⌥⌃")
    }

    func testParseMinimalPrefs() {
        let xml = """
        <root><InterfaceMgr><ApplicationMap>
          <AppID1><ApplicationName>Adobe Photoshop 2026</ApplicationName><ApplicationSecondaryId>com.adobe.Photoshop</ApplicationSecondaryId></AppID1>
        </ApplicationMap></InterfaceMgr>
        <TabletArray><ArrayElement><TabletName>Intuos Pro M</TabletName><TabletControlContainerArray>
          <ArrayElement><ApplicationAssociated>0</ApplicationAssociated><TabletControlsButtonsArray>
            <ArrayElement><ButtonFunction>8</ButtonFunction><ButtonName>RightButton1</ButtonName><Keystroke>&amp;up;</Keystroke></ArrayElement>
            <ArrayElement><ButtonFunction>31</ButtonFunction><ButtonName>LeftButton1</ButtonName></ArrayElement>
          </TabletControlsButtonsArray><TouchRings><rightdial><TouchStripModes>
            <mode1><TouchStripKeystrokeName>Brush Size</TouchStripKeystrokeName><TouchStripKeystrokeIncrease>[</TouchStripKeystrokeIncrease><TouchStripKeystrokeDecrease>&amp;rsqbracket;</TouchStripKeystrokeDecrease></mode1>
            <mode2/><mode3/></TouchStripModes></rightdial></TouchRings></ArrayElement>
          <ArrayElement><ApplicationAssociated>1</ApplicationAssociated><TabletControlsButtonsArray>
            <ArrayElement><ButtonFunction>9</ButtonFunction><ButtonName>RightButton1</ButtonName><Modifier>&amp;command;&amp;spacem;</Modifier></ArrayElement>
          </TabletControlsButtonsArray></ArrayElement>
        </TabletControlContainerArray></ArrayElement></TabletArray></root>
        """
        guard let p = WacomPrefs.parse(Data(xml.utf8)) else { return XCTFail() }
        XCTAssertEqual(p.tabletName, "Intuos Pro M")
        XCTAssertEqual(p.containers.count, 2)
        let all = p.container(for: "com.apple.Safari")!
        XCTAssertNil(all.bundleID)
        XCTAssertEqual(all.buttons["RightButton1"]?.chord, KeyChord(keyCode: 126, modifiers: 0))
        XCTAssertEqual(all.buttons["LeftButton1"]?.title, "Ekran değiştir")
        XCTAssertNil(all.buttons["LeftButton1"]?.chord)
        XCTAssertEqual(all.dials["rightdial"]?.first?.name, "Brush Size")
        XCTAssertEqual(all.dials["rightdial"]?.first?.increaseChord, KeyChord(keyCode: 33, modifiers: 0))
        // Önbellek gidiş-dönüş
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "/k.json")
        try? p.saveCache(url: url)
        XCTAssertEqual(WacomPrefs.loadCache(url: url)?.container(for: nil)?.buttons["RightButton1"]?.chord, KeyChord(keyCode: 126, modifiers: 0))
        let ps = p.container(for: "com.adobe.Photoshop")!
        XCTAssertEqual(ps.appName, "Adobe Photoshop 2026")
        XCTAssertEqual(ps.buttons["RightButton1"]?.title, "Değiştirici: ⌘ + Boşluk")
    }

    /// Bu Mac'teki gerçek dosyalar (yoksa atlanır).
    func testRealPrefsAndArtworkIfInstalled() throws {
        // Wacom'un ayar dosyası bilerek okunmaz (macOS izin sorar); yalnız Wacom Center görselleri.
        guard FileManager.default.fileExists(atPath: WacomArtwork.resourceDir.path) else { throw XCTSkip("Wacom Center yok") }
        for n in [WacomArtwork.tablet, WacomArtwork.pen] {
            let pdf = try XCTUnwrap(WacomArtwork.loadPDF(n), n)
            XCTAssertEqual(Array(pdf.prefix(5)), Array("%PDF-".utf8))
            XCTAssertNotNil(CGPDFDocument(CGDataProvider(data: pdf as CFData)!)?.page(at: 1), n)
        }
    }
}

final class WacomPrefsEditorTests: XCTestCase {
    let xml = """
    <?xml version="1.0" encoding="UTF-8"?>
    <root type="map">
      <InterfaceMgr type="map">
        <ApplicationMap type="map">
          <AppID1 type="map">
            <ApplicationSecondaryId type="string">com.adobe.Photoshop</ApplicationSecondaryId>
          </AppID1>
        </ApplicationMap>
      </InterfaceMgr>
      <TabletArray type="array">
        <ArrayElement type="map">
          <TabletControlContainerArray type="array">
            <ArrayElement type="map">
              <ApplicationAssociated type="integer">0</ApplicationAssociated>
              <TabletControlsButtonsArray type="array">
                <ArrayElement type="map">
                  <ButtonFunction type="integer">8</ButtonFunction>
                  <ButtonKeystrokeShortcutName type="string">Up</ButtonKeystrokeShortcutName>
                  <ButtonName type="string">RightButton1</ButtonName>
                  <Keystroke type="kestring"><![CDATA[&up;]]></Keystroke>
                </ArrayElement>
                <ArrayElement type="map">
                  <ButtonFunction type="integer">31</ButtonFunction>
                  <ButtonName type="string">LeftButton1</ButtonName>
                </ArrayElement>
              </TabletControlsButtonsArray>
              <TouchRings type="map">
                <leftdial type="map">
                  <TouchStripModes type="map">
                    <mode1 type="map">
                      <TouchStripFunction type="integer">44</TouchStripFunction>
                      <TouchStripKeystrokeDecrease type="kestring"/>
                      <TouchStripKeystrokeIncrease type="kestring"/>
                      <TouchStripKeystrokeName type="string"/>
                    </mode1>
                  </TouchStripModes>
                </leftdial>
              </TouchRings>
            </ArrayElement>
          </TabletControlContainerArray>
        </ArrayElement>
      </TabletArray>
    </root>

    """

    func testNoEditIsByteIdentical() throws {
        let d = Data(xml.utf8)
        XCTAssertEqual(try WacomPrefsEditor.apply([], to: d), d)
    }

    func testEncodeKeystrokes() {
        XCTAssertEqual(WacomKeystroke.encode(KeyChord(keyCode: 126, modifiers: 0)), "&up;")
        XCTAssertEqual(WacomKeystroke.encode(KeyChord(keyCode: 7, modifiers: 0x12_0000)), "&command;&shift;x")
        XCTAssertEqual(WacomKeystroke.encode(KeyChord(keyCode: 30, modifiers: 0x08_0000)), "&alt;&rsqbracket;")
        XCTAssertEqual(WacomKeystroke.encode(KeyChord(keyCode: 33, modifiers: 0)), "[")
        XCTAssertEqual(WacomKeystroke.encode(KeyChord(keyCode: 118, modifiers: 0)), "&f4;")
        for c in [KeyChord(keyCode: 6, modifiers: 0x10_0000), KeyChord(keyCode: 49, modifiers: 0), KeyChord(keyCode: 30, modifiers: 0x08_0000)] {
            XCTAssertEqual(WacomKeystroke.chord(WacomKeystroke.encode(c)!), c)
        }
    }

    func testEditButtonsAndDial() throws {
        let out = try WacomPrefsEditor.apply([
            .button(bundleID: nil, name: "RightButton1", .keystroke(KeyChord(keyCode: 6, modifiers: 0x10_0000), name: "Geri al")),
            .button(bundleID: nil, name: "LeftButton1", .keystroke(KeyChord(keyCode: 11, modifiers: 0), name: "Fırça")),
            .dial(bundleID: nil, dial: "leftdial", mode: 1, .keystrokes(decrease: KeyChord(keyCode: 30, modifiers: 0), increase: KeyChord(keyCode: 33, modifiers: 0), name: "Fırça boyutu")),
        ], to: Data(xml.utf8))
        let s = String(decoding: out, as: UTF8.self)
        XCTAssertTrue(s.contains("<![CDATA[&command;z]]>"))
        XCTAssertTrue(s.contains("<![CDATA[&rsqbracket;]]>"))
        let p = try XCTUnwrap(WacomPrefs.parse(out))
        let c = try XCTUnwrap(p.container(for: nil))
        XCTAssertEqual(c.buttons["RightButton1"]?.chord, KeyChord(keyCode: 6, modifiers: 0x10_0000))
        XCTAssertEqual(c.buttons["LeftButton1"]?.chord, KeyChord(keyCode: 11, modifiers: 0))
        XCTAssertEqual(c.buttons["LeftButton1"]?.function, 8)
        XCTAssertEqual(c.dials["leftdial"]?.first?.increaseChord, KeyChord(keyCode: 33, modifiers: 0))
        XCTAssertEqual(c.dials["leftdial"]?.first?.function, 8)
        // Alfabetik sıra: ButtonKeystrokeShortcutName, ButtonName'den önce; Keystroke sonra
        let lb = s.range(of: "<ButtonName type=\"string\">LeftButton1")!.lowerBound
        XCTAssertLessThan(s.range(of: "Fırça</ButtonKeystrokeShortcutName>")!.lowerBound, lb)

        // Geri: işleve dön → kısayol alanları silinir
        let back = try WacomPrefsEditor.apply([.button(bundleID: nil, name: "LeftButton1", .function(31)),
                                               .dial(bundleID: nil, dial: "leftdial", mode: 1, .function(44))], to: out)
        let pc = try XCTUnwrap(WacomPrefs.parse(back)?.container(for: nil))
        XCTAssertEqual(pc.buttons["LeftButton1"]?.function, 31)
        XCTAssertNil(pc.buttons["LeftButton1"]?.keystroke)
        XCTAssertEqual(pc.dials["leftdial"]?.first?.title, "Kaydır / yakınlaştır (otomatik)")
        XCTAssertTrue(String(decoding: back, as: UTF8.self).contains("<TouchStripKeystrokeName type=\"string\"/>"))
    }

    func testValueAndPenButtonEdits() throws {
        let x = """
        <?xml version="1.0" encoding="UTF-8"?>
        <root type="map">
          <SideSwitchPressAndTap type="bool">false</SideSwitchPressAndTap>
          <TabletArray type="array">
            <ArrayElement type="map">
              <Battery type="map">
                <BatteryLowWarning type="bool">true</BatteryLowWarning>
              </Battery>
              <BluetoothTimeoutEnabled type="bool">true</BluetoothTimeoutEnabled>
              <ScrollScale type="double">3.000000</ScrollScale>
              <TabletControlContainerArray type="array">
                <ArrayElement type="map">
                  <ApplicationAssociated type="integer">0</ApplicationAssociated>
                  <TouchRings type="map">
                    <leftdial type="map">
                      <TouchStripModes type="map">
                        <mode1 type="map">
                          <TouchStripDirection type="integer">-1</TouchStripDirection>
                        </mode1>
                      </TouchStripModes>
                    </leftdial>
                  </TouchRings>
                </ArrayElement>
              </TabletControlContainerArray>
              <TabletTransducerArray type="array">
                <ArrayElement type="map">
                  <ApplicationAssociated type="integer">0</ApplicationAssociated>
                  <TransducerThirdButtonSettings type="map">
                    <ButtonFunction type="integer">3</ButtonFunction>
                    <ButtonName type="string">barrel3</ButtonName>
                  </TransducerThirdButtonSettings>
                  <TransducerTipButtonSettings type="map">
                    <PressureCurveControlPoint type="string">0 0 4095 4095 8191 8191</PressureCurveControlPoint>
                    <TipUpAssistEnabled type="integer">1</TipUpAssistEnabled>
                  </TransducerTipButtonSettings>
                </ArrayElement>
              </TabletTransducerArray>
            </ArrayElement>
          </TabletArray>
        </root>

        """
        let d = Data(x.utf8)
        let p0 = try XCTUnwrap(WacomPrefs.parse(d))
        XCTAssertEqual(p0.value("root", ["SideSwitchPressAndTap"]), "false")
        XCTAssertEqual(p0.value("tablet", ["Battery", "BatteryLowWarning"]), "true")
        XCTAssertEqual(p0.value("container", ["TouchRings", "leftdial", "TouchStripModes", "mode1", "TouchStripDirection"]), "-1")
        XCTAssertEqual(p0.value("transducer", ["TransducerTipButtonSettings", "TipUpAssistEnabled"]), "1")
        let out = try WacomPrefsEditor.apply([
            .value(anchor: .root, bundleID: nil, path: ["SideSwitchPressAndTap"], value: "true", type: "bool"),
            .value(anchor: .tablet, bundleID: nil, path: ["Battery", "BatteryLowWarning"], value: "false", type: "bool"),
            .value(anchor: .tablet, bundleID: nil, path: ["ExpressKeysShowButtonHUD"], value: "false", type: "bool"),   // yoksa eklenir
            .value(anchor: .tablet, bundleID: nil, path: ["ScrollScale"], value: "5.000000", type: "double"),
            .value(anchor: .container, bundleID: nil, path: ["TouchRings", "leftdial", "TouchStripModes", "mode1", "TouchStripDirection"], value: "1", type: "integer"),
            .value(anchor: .transducer, bundleID: nil, path: ["TransducerTipButtonSettings", "PressureCurveControlPoint"], value: "0 0 3000 5000 8191 8191", type: "string"),
            .penButton(bundleID: nil, slot: "TransducerThirdButtonSettings", .keystroke(KeyChord(keyCode: 6, modifiers: 0x10_0000), name: "Geri al")),
        ], to: d)
        let p = try XCTUnwrap(WacomPrefs.parse(out))
        XCTAssertEqual(p.value("root", ["SideSwitchPressAndTap"]), "true")
        XCTAssertEqual(p.value("tablet", ["Battery", "BatteryLowWarning"]), "false")
        XCTAssertEqual(p.value("tablet", ["ExpressKeysShowButtonHUD"]), "false")
        XCTAssertEqual(p.value("tablet", ["ScrollScale"]), "5.000000")
        XCTAssertEqual(p.value("container", ["TouchRings", "leftdial", "TouchStripModes", "mode1", "TouchStripDirection"]), "1")
        XCTAssertEqual(p.value("transducer", ["TransducerTipButtonSettings", "PressureCurveControlPoint"]), "0 0 3000 5000 8191 8191")
        XCTAssertEqual(p.penButtons?["Third"]?.chord, KeyChord(keyCode: 6, modifiers: 0x10_0000))
        let s = String(decoding: out, as: UTF8.self)
        // Yeni anahtar alfabetik yerde ve doğru türde
        XCTAssertLessThan(s.range(of: "<BluetoothTimeoutEnabled")!.lowerBound, s.range(of: "<ExpressKeysShowButtonHUD type=\"bool\">false")!.lowerBound)
        XCTAssertLessThan(s.range(of: "<ExpressKeysShowButtonHUD")!.lowerBound, s.range(of: "<ScrollScale")!.lowerBound)
        // Geri: işleve dön
        let back = try WacomPrefsEditor.apply([.penButton(bundleID: nil, slot: "TransducerThirdButtonSettings", .function(3))], to: out)
        XCTAssertEqual(WacomPrefs.parse(back)?.penButtons?["Third"]?.function, 3)
        XCTAssertNil(WacomPrefs.parse(back)?.penButtons?["Third"]?.keystroke)
        XCTAssertThrowsError(try WacomPrefsEditor.apply([.value(anchor: .tablet, bundleID: nil, path: ["Yok", "X"], value: "1", type: "bool")], to: d))
    }

    func testWacomScalesMatchMeasurements() {
        for (step, scale) in [(1.0, 0.5), (5.0, 2.0), (6.0, 2.828), (7.0, 4.0)] {
            XCTAssertEqual(WacomScales.precisionScale(step: step), scale, accuracy: 0.001)
            XCTAssertEqual(WacomScales.precisionStep(scale: scale), step, accuracy: 0.001)
        }
        XCTAssertEqual(WacomScales.ballistic(level: 0), 3)
        XCTAssertEqual(WacomScales.ballistic(level: 3), 0)
        XCTAssertEqual(WacomScales.accelerationLevel(ballistic: 1), 2)
    }

    func testPenScreenAreasOnlyTouchPenSets() throws {
        func area(_ speed: Int) -> String {
            "<ArrayElement type=\"map\"><ScreenArea type=\"map\"><Ballistic type=\"integer\">1</Ballistic><MouseSpeed type=\"integer\">\(speed)</MouseSpeed></ScreenArea></ArrayElement>"
        }
        let x = """
        <?xml version="1.0" encoding="UTF-8"?>
        <root type="map"><TabletArray type="array"><ArrayElement type="map">
        <ContextManager type="map"><MappingGroupArray type="array"><ArrayElement type="map"><ApplicationID type="integer">0</ApplicationID>
        <MappingSetArray type="array">
        <ArrayElement type="map"><InputScreenAreaArray type="array">\(area(1))</InputScreenAreaArray><TransducerID type="map"><TypeIndicator type="integer">0</TypeIndicator></TransducerID></ArrayElement>
        <ArrayElement type="map"><InputScreenAreaArray type="array">\(area(1))\(area(1))</InputScreenAreaArray><TransducerID type="map"><Type type="integer">512</Type><TypeIndicator type="integer">16384</TypeIndicator></TransducerID></ArrayElement>
        </MappingSetArray></ArrayElement></MappingGroupArray></ContextManager>
        <TabletTransducerArray type="array"><ArrayElement type="map"><ApplicationAssociated type="integer">0</ApplicationAssociated>
        <TransducerID type="map"><Type type="integer">512</Type><TypeIndicator type="integer">16384</TypeIndicator></TransducerID></ArrayElement></TabletTransducerArray>
        </ArrayElement></TabletArray></root>

        """
        XCTAssertEqual(WacomPrefs.parse(Data(x.utf8))?.value("penScreenAreas", ["MouseSpeed"]), "1")
        let out = try WacomPrefsEditor.apply([.value(anchor: .penScreenAreas, bundleID: nil, path: ["MouseSpeed"], value: "7", type: "integer"),
                                              .value(anchor: .penScreenAreas, bundleID: nil, path: ["Ballistic"], value: "3", type: "integer")], to: Data(x.utf8))
        let s = String(decoding: out, as: UTF8.self)
        XCTAssertEqual(s.components(separatedBy: "<MouseSpeed type=\"integer\">7</MouseSpeed>").count - 1, 2)   // yalnız kalemin 2 alanı
        XCTAssertEqual(s.components(separatedBy: "<MouseSpeed type=\"integer\">1</MouseSpeed>").count - 1, 1)   // diğer küme dokunulmadı
        XCTAssertEqual(WacomPrefs.parse(out)?.value("penScreenAreas", ["Ballistic"]), "3")
    }

    func testAddAndRemoveAppProfile() throws {
        let x = """
        <?xml version="1.0" encoding="UTF-8"?>
        <root type="map">
          <OSInterface type="map">
            <ApplicationMap type="map">
              <AppID0 type="map">
                <ApplicationLongName type="string"/>
                <ApplicationName type="string">All applications</ApplicationName>
                <ApplicationRemoved type="bool">false</ApplicationRemoved>
                <ApplicationSecondaryId type="string"/>
                <ApplicationSeen type="bool">false</ApplicationSeen>
              </AppID0>
            </ApplicationMap>
          </OSInterface>
          <TabletArray type="array">
            <ArrayElement type="map">
              <TabletControlContainerArray type="array">
                <ArrayElement type="map">
                  <ApplicationAssociated type="integer">0</ApplicationAssociated>
                  <TabletControlsButtonsArray type="array">
                    <ArrayElement type="map">
                      <ButtonFunction type="integer">31</ButtonFunction>
                      <ButtonName type="string">LeftButton1</ButtonName>
                      <Usage type="map">
                        <Count type="integer">5</Count>
                      </Usage>
                    </ArrayElement>
                  </TabletControlsButtonsArray>
                </ArrayElement>
              </TabletControlContainerArray>
              <TabletPopupMenuArray type="array">
                <ArrayElement type="map">
                  <ApplicationAssociated type="integer">0</ApplicationAssociated>
                </ArrayElement>
              </TabletPopupMenuArray>
              <TabletTransducerArray type="array">
                <ArrayElement type="map">
                  <ApplicationAssociated type="integer">0</ApplicationAssociated>
                  <TransducerThirdButtonSettings type="map">
                    <ButtonFunction type="integer">3</ButtonFunction>
                  </TransducerThirdButtonSettings>
                </ArrayElement>
              </TabletTransducerArray>
            </ArrayElement>
          </TabletArray>
        </root>

        """
        let d = Data(x.utf8)
        let out = try WacomPrefsEditor.apply([
            .addApp(bundleID: "com.apple.TextEdit", name: "TextEdit", path: "/System/Applications/TextEdit.app"),
            .button(bundleID: "com.apple.TextEdit", name: "LeftButton1", .function(40)),          // aynı yazımda yeni profile atama
            .penButton(bundleID: "com.apple.TextEdit", slot: "TransducerThirdButtonSettings", .function(15)),
        ], to: d)
        let s = String(decoding: out, as: UTF8.self)
        let p = try XCTUnwrap(WacomPrefs.parse(out))
        XCTAssertEqual(p.apps, [WacomPrefs.App(bundleID: "com.apple.TextEdit", name: "TextEdit", path: "/System/Applications/TextEdit.app")])
        XCTAssertEqual(p.container(for: "com.apple.TextEdit")?.bundleID, "com.apple.TextEdit")
        XCTAssertEqual(p.container(for: "com.apple.TextEdit")?.buttons["LeftButton1"]?.function, 40)
        XCTAssertEqual(p.container(for: nil)?.buttons["LeftButton1"]?.function, 31)          // tüm uygulamalar değişmedi
        XCTAssertEqual(s.components(separatedBy: "<Usage").count - 1, 1)                      // sayaç kopyalanmadı
        XCTAssertTrue(s.contains("\n      <AppID1 type=\"map\">"))                            // Wacom girintisi
        XCTAssertTrue(s.contains("</ArrayElement>\n        <ArrayElement type=\"map\">\n                  <ApplicationAssociated type=\"integer\">1<") ||
                      s.contains("<ApplicationAssociated type=\"integer\">1</ApplicationAssociated>"))
        XCTAssertThrowsError(try WacomPrefsEditor.apply([.addApp(bundleID: "com.apple.TextEdit", name: "TextEdit", path: "")], to: out))
        // Sil: profil ve ona ait öğeler gider, dosya eski haline döner
        let back = try WacomPrefsEditor.apply([.removeApp(bundleID: "com.apple.TextEdit")], to: out)
        XCTAssertEqual(WacomPrefs.parse(back)?.apps, [])
        XCTAssertEqual(WacomPrefs.parse(back)?.containers.count, 1)
        XCTAssertEqual(String(decoding: back, as: UTF8.self), x)
        // Sürücü anında silmeden sonra listeyi kendisi yazmışsa: yalnız sahipsiz kayıtlar kalır; silme ve yeni ekleme bunları temizler
        let orphan = Data(String(decoding: out, as: UTF8.self).replacingOccurrences(of: "AppID1 type=", with: "AppIDX type=")
            .replacingOccurrences(of: "</AppID1>", with: "</AppIDX>").utf8)
        XCTAssertEqual(WacomPrefs.parse(try WacomPrefsEditor.apply([.removeApp(bundleID: "com.apple.TextEdit")], to: orphan))?.containers.count, 1)
        let readd = try WacomPrefsEditor.apply([.addApp(bundleID: "com.apple.Notes", name: "Notes", path: "/System/Applications/Notes.app")], to: orphan)
        XCTAssertEqual(WacomPrefs.parse(readd)?.containers.count, 2)
        try? s.write(toFile: NSTemporaryDirectory() + "addapp.txt", atomically: true, encoding: .utf8)
        try? String(decoding: back, as: UTF8.self).write(toFile: NSTemporaryDirectory() + "rmapp.txt", atomically: true, encoding: .utf8)
    }

    func testMissingContainerThrows() {
        XCTAssertThrowsError(try WacomPrefsEditor.apply([.button(bundleID: "com.apple.Safari", name: "RightButton1", .function(0))], to: Data(xml.utf8)))
        XCTAssertThrowsError(try WacomPrefsEditor.apply([.button(bundleID: "com.adobe.Photoshop", name: "RightButton1", .function(0))], to: Data(xml.utf8)))
    }
}

final class WacomAssignmentWriteTests: XCTestCase {
    private func button() throws -> XMLElement {
        try XMLElement(xmlString: "<ArrayElement><ButtonFunction type=\"integer\">8</ButtonFunction><Keystroke type=\"kestring\"><![CDATA[&command;z]]></Keystroke><ButtonKeystrokeShortcutName type=\"string\">⌘Z</ButtonKeystrokeShortcutName></ArrayElement>")
    }

    func testModifierWritesWacomFormat() throws {
        let b = try button()
        try WacomPrefsEditor.setButton(b, .modifier(WacomModifierSet(["spacem", "shift"]).wacomString))
        XCTAssertEqual(b.elements(forName: "ButtonFunction").first?.stringValue, "9")
        XCTAssertEqual(b.elements(forName: "Modifier").first?.stringValue, "&shift;&spacem;")
        XCTAssertTrue(b.elements(forName: "Keystroke").isEmpty)
        XCTAssertTrue(b.elements(forName: "ButtonKeystrokeShortcutName").isEmpty)
    }

    func testPanelWritesNameAndID() throws {
        let b = try button()
        try WacomPrefsEditor.setButton(b, .panel(name: "Express menu", nameID: 116))
        XCTAssertEqual(b.elements(forName: "ButtonFunction").first?.stringValue, "61")
        XCTAssertEqual(b.elements(forName: "Panel").first?.stringValue, "Express menu")
        XCTAssertEqual(b.elements(forName: "PSGPanelNameID").first?.stringValue, "116")
        try WacomPrefsEditor.setButton(b, .panel(name: "Retouch", nameID: 0))
        XCTAssertTrue(b.elements(forName: "PSGPanelNameID").isEmpty)
    }

    func testAssignmentRoundTripFromButton() {
        let m = WacomPrefs.Button(name: "B", function: 9, keystroke: nil, modifier: "&option;", shortcutName: nil)
        XCTAssertEqual(WacomPrefsEditor.ButtonAssignment(button: m), .modifier("&option;"))
        XCTAssertEqual(WacomModifierSet(wacom: "&alt;&spacem;").wacomString, "&option;&spacem;")
        let p = WacomPrefs.Button(name: "B", function: 61, keystroke: nil, modifier: nil, shortcutName: nil, panel: "Keypad")
        XCTAssertEqual(WacomPrefsEditor.ButtonAssignment(button: p), .panel(name: "Keypad", nameID: nil))
        XCTAssertEqual(p.applying(.modifier("&shift;")).title, "Değiştirici: ⇧")
    }
}

final class SystemComboEncodeTests: XCTestCase {
    func testCommandSpaceAndControlArrowEncode() {
        XCTAssertEqual(WacomKeystroke.encode(KeyChord(keyCode: 49, modifiers: 0x10_0000)), "&command;&space;")
        XCTAssertNotNil(WacomKeystroke.encode(KeyChord(keyCode: 126, modifiers: 0x04_0000)))
        XCTAssertEqual(WacomKeystroke.chord("&command;&space;"), KeyChord(keyCode: 49, modifiers: 0x10_0000))
    }
}

/// Uygulamadan sonra "değişiklik dosyada mı" denetimi, düzenlemeleri ikinci kez uygulamanın baytları değiştirmemesine dayanır.
final class EditIdempotenceTests: XCTestCase {
    func testReapplyingEditsLeavesFileUnchanged() throws {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Wacom/Backups")
        guard let b = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil))?.sorted(by: { $0.path > $1.path }).first,
              let d = try? Data(contentsOf: b.appendingPathComponent("com.wacom.wacomtablet.prefs")) else {
            throw XCTSkip("Wacom yedeği yok")
        }
        let k = KeyChord(keyCode: 49, modifiers: 0x10_0000)
        let edits: [WacomPrefsEditor.Edit] = [
            .button(bundleID: nil, name: "RightButton1", .keystroke(k, name: k.displayName)),
            .button(bundleID: nil, name: "LeftButton1", .modifier("&shift;&spacem;")),
            .penButton(bundleID: nil, slot: "TransducerLowerButtonSettings", .function(2)),
        ]
        let once = try WacomPrefsEditor.apply(edits, to: d)
        XCTAssertNotEqual(once, d)
        XCTAssertEqual(try WacomPrefsEditor.apply(edits, to: once), once)
    }
}

final class WacomLiveMapTests: XCTestCase {
    typealias K = WacomWire.Key

    func testPacketLayout() {
        // Ölçülen Get paketi: 148 bayt, boyut @0x08, komut @0x0E, ilk anahtar @0x12
        let g = WacomWire.packet(.get, [K(0, 2, 0), K(0, 0xEE, 0)])
        XCTAssertEqual(g.count, 0x94)
        XCTAssertEqual(Array(g.prefix(4)), Array("MSTW".utf8))
        XCTAssertEqual(g[8], 0x94); XCTAssertEqual(g[0x0E], 1); XCTAssertEqual(g[0x16], 2)
        XCTAssertEqual(g[0x84], 6)   // kaynak
        let s = WacomWire.packet(.set, [K(0, 2, 0)], .string("&up;"))
        XCTAssertEqual(s.count, 0xA4 + 5)
        XCTAssertEqual(s[0x0E], 2); XCTAssertEqual(s[0x80], 5); XCTAssertEqual(s[0x8C], 1); XCTAssertEqual(s[0xA0], 0xA4)
        XCTAssertEqual(s.suffix(5), Data("&up;".utf8) + Data([0]))
    }

    func testReplyParse() throws {
        var r = WacomWire.packet(.set, [K(0, 2, 0)], .int(31))
        r[0x0C] = 0
        let p = try XCTUnwrap(WacomWire.parse(r))
        XCTAssertTrue(p.ok); XCTAssertEqual(p.int, 31); XCTAssertTrue(p.matches(.int(31)))
        var e = WacomWire.packet(.get, [K(0, 2, 0)]); e[0x0C] = 0x00; e[0x0D] = 0x02
        XCTAssertEqual(WacomWire.parse(e)?.status, 0x200)
        let t = try XCTUnwrap(WacomWire.parse(WacomWire.packet(.set, [], .string("tip"))))
        XCTAssertEqual(t.string, "tip")
    }

    func testAddresses() {
        XCTAssertEqual(WacomLiveMap.controlID(button: "LeftButton1"), 0)
        XCTAssertEqual(WacomLiveMap.controlID(button: "LeftButton5"), 4)
        XCTAssertEqual(WacomLiveMap.controlID(button: "RightButton1"), 5)
        XCTAssertEqual(WacomLiveMap.controlID(button: "RightButton5"), 9)
        XCTAssertNil(WacomLiveMap.controlID(button: "RightButton6"))
        XCTAssertNil(WacomLiveMap.controlID(button: "Button1"))
        XCTAssertEqual(WacomLiveMap.penButton(slot: "TransducerUpperButtonSettings")?.index, 3)
        XCTAssertEqual(WacomLiveMap.penButton(slot: "TransducerThirdButtonSettings")?.index, 5)
    }

    func testTargets() throws {
        let cmdZ = KeyChord(keyCode: 6, modifiers: 0x10_0000)
        let b = try XCTUnwrap(WacomLiveMap.targets(.button(bundleID: "x", name: "RightButton1", .keystroke(cmdZ, name: "Geri al")), appID: 1))
        XCTAssertEqual(b.count, WacomLiveMap.maxTablets)
        XCTAssertEqual(b[0].checks.map(\.expect), [.int(1), .string("RightButton1")])
        XCTAssertEqual(b[0].writes.map(\.value), [.string("&command;z"), .string("Geri al"), .string(""), .int(8)])
        XCTAssertEqual(b[0].writes[0].keys, [K(0, 2, 0), K(1, 0x17, 1), K(1, 0xB, 0), K(0, 0xB, 5), K(0, 0xEE, 0)])
        let d = try XCTUnwrap(WacomLiveMap.targets(.dial(bundleID: nil, dial: "leftdial", mode: 2,
                                                         .keystrokes(decrease: cmdZ, increase: cmdZ, name: "n")), appID: 0))
        XCTAssertEqual(d[1].writes[1].keys, [K(0, 2, 1), K(1, 0x17, 0), K(1, 0xB, 6), K(0, 0xB, 0), K(0, 0xB, 1), K(0, 0x99, 1)])
        let p = try XCTUnwrap(WacomLiveMap.targets(.penButton(bundleID: nil, slot: "TransducerTipButtonSettings", .function(1)), appID: 0))
        XCTAssertEqual(p.count, WacomLiveMap.maxTablets * WacomLiveMap.maxTransducers)
        XCTAssertEqual(p[0].checks[1].expect, .string("tip"))
        XCTAssertFalse(p[0].writes.contains { $0.keys.last?.id == 0x68 })   // kalemde değiştirici yalnız değiştirici atamasında
        XCTAssertTrue(WacomLiveMap.canApplyLive(.button(bundleID: nil, name: "LeftButton2", .modifier("&shift;"))))
        let panel = try XCTUnwrap(WacomLiveMap.targets(.button(bundleID: nil, name: "LeftButton4", .panel(name: "Pan/Zoom", nameID: 110)), appID: 0))
        XCTAssertEqual(panel[0].writes.first?.keys.last?.id, 0x282)
        XCTAssertEqual(panel[0].writes.first?.value, .string("Pan/Zoom"))
        XCTAssertTrue(WacomLiveMap.canApplyLive(.penButton(bundleID: nil, slot: "TransducerThirdButtonSettings", .function(3))))
        XCTAssertTrue(WacomLiveMap.canApplyLive(.penButton(bundleID: nil, slot: "TransducerTipButtonSettings", .panel(name: "Wheel", nameID: 157))))
        XCTAssertFalse(WacomLiveMap.canApplyLive(.value(anchor: .root, bundleID: nil, path: ["x"], value: "1", type: "integer")))
        XCTAssertFalse(WacomLiveMap.canApplyLive(.value(anchor: .tablet, bundleID: nil, path: ["ScrollScale"], value: "3.0", type: "double")))
    }

    func testValueTargets() throws {
        func w(_ e: WacomPrefsEditor.Edit, app: Int = 0) throws -> WacomLiveMap.Write { try XCTUnwrap(WacomLiveMap.targets(e, appID: app)?.first?.writes.first) }
        let hud = try w(.value(anchor: .tablet, bundleID: nil, path: ["ExpressKeysShowButtonHUD"], value: "false", type: "bool"))
        XCTAssertEqual(hud.keys, [K(0, 2, 0), K(0, 0x346, 0)]); XCTAssertEqual(hud.value, .raw(Data([0])))
        let fp = try w(.value(anchor: .tablet, bundleID: nil, path: ["ContextManager", "FinePointOverlay", "FinePointScale"], value: "2.828427", type: "double"))
        XCTAssertEqual(fp.keys, [K(0, 2, 0), K(0, 0xC, 0), K(0, 0x11A, 0)]); XCTAssertEqual(fp.value, .int(0x2D413))
        let rot = try w(.value(anchor: .tablet, bundleID: nil, path: ["RotateScale"], value: "2.500000", type: "double"))
        XCTAssertEqual(rot.value, .int(0x28000))
        let dir = try w(.value(anchor: .container, bundleID: "x", path: ["TouchRings", "rightdial", "TouchStripModes", "mode2", "TouchStripDirection"], value: "1", type: "integer"), app: 1)
        XCTAssertEqual(dir.keys, [K(0, 2, 0), K(1, 0x17, 1), K(1, 0xB, 6), K(0, 0xB, 1), K(0, 0xB, 1), K(0, 0x32E, 0)])
        XCTAssertEqual(dir.value, .raw(Data([1])))
        let tip = try w(.value(anchor: .transducer, bundleID: nil, path: ["TransducerTipButtonSettings", "TipUpAssistEnabled"], value: "0", type: "integer"))
        XCTAssertEqual(tip.keys.last, K(0, 0x2A7, 0)); XCTAssertEqual(tip.value, .raw(Data([0])))
        XCTAssertNil(WacomLiveMap.targets(.value(anchor: .tablet, bundleID: nil, path: ["ExpressKeysShowButtonHUD"], value: "maybe", type: "bool"), appID: 0))
    }

    func testAppID() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?><root><OSInterface><ApplicationMap>
        <AppID0><ApplicationSecondaryId type="string"></ApplicationSecondaryId></AppID0>
        <AppID3><ApplicationSecondaryId type="string">com.adobe.Photoshop</ApplicationSecondaryId></AppID3>
        </ApplicationMap></OSInterface></root>
        """
        let d = Data(xml.utf8)
        XCTAssertEqual(WacomPrefsEditor.appID(bundleID: nil, in: d), 0)
        XCTAssertEqual(WacomPrefsEditor.appID(bundleID: "com.adobe.Photoshop", in: d), 3)
        XCTAssertNil(WacomPrefsEditor.appID(bundleID: "com.other", in: d))
    }

    func testDriverKeystrokeFormat() {
        // Sürücü AppleScript ile yazılan kısayolu dosyaya bu biçimde kaydediyor (ölçüldü)
        let c = WacomKeystroke.chord("&command;&shift;&vk=6:cc=7a:kb=0;")
        XCTAssertEqual(c, KeyChord(keyCode: 6, modifiers: 0x10_0000 | 0x02_0000))
        XCTAssertEqual(WacomKeystroke.display("&command;&vk=6:cc=7a:kb=0;"), "⌘Z")
    }
}
