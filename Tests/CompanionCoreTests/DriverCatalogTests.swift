import XCTest
@testable import CompanionCore

final class DriverCatalogTests: XCTestCase {
    let xml = """
    <root type="map">
      <win type="map"><files type="array"><ArrayElement type="map"><version type="string">9.9.9-9</version><file type="string">x.exe</file><url type="string">https://x/</url></ArrayElement></files></win>
      <mac type="map">
        <files type="array">
          <ArrayElement type="map"><version type="string">6.4.15-2</version>
            <ossupported type="array"><ArrayElement type="string">macOS 14.0</ArrayElement><ArrayElement type="string">macOS 15.6</ArrayElement></ossupported>
            <file type="string">WacomTablet_6.4.15-2.dmg</file><url type="string">https://cdn.wacom.com/u/productsupport/drivers/mac/professional/</url><crc type="integer">1227817956</crc></ArrayElement>
          <ArrayElement type="map"><version type="string">6.4.10-3</version>
            <ossupported type="array"><ArrayElement type="string">macOS 13.0</ArrayElement><ArrayElement type="string">macOS 15.0</ArrayElement></ossupported>
            <file type="string">WacomTablet_6.4.10-3.dmg</file><url type="string">https://cdn.wacom.com/u/productsupport/drivers/mac/professional</url><crc type="integer">1</crc></ArrayElement>
          <ArrayElement type="map"><version type="string">6.3.15-3</version>
            <ossupported type="array"><ArrayElement type="string">macOS 11.0</ArrayElement></ossupported>
            <file type="string">WacomTablet_6.3.15-3.dmg</file><url type="string">https://cdn.wacom.com/x/</url><crc type="integer">2</crc></ArrayElement>
        </files>
        <products type="array">
          <ArrayElement type="map"><name type="string">Wacom Intuos Pro M</name><sensorid type="integer">90833911</sensorid><model type="string">PTK670</model><drivermin type="string">6.4.9-2</drivermin></ArrayElement>
          <ArrayElement type="map"><name type="string">Intuos Pro M</name><sensorid type="integer">90833685</sensorid><drivermin type="string">6.3.8-2</drivermin><drivermax type="string">6.4.10-3</drivermax></ArrayElement>
          <ArrayElement type="map"><name type="string">Intuos3 4x5</name><sensorid type="integer">90833072</sensorid><drivermin type="string">6.3.8-2</drivermin><drivermax type="string">6.3.15-3</drivermax></ArrayElement>
        </products>
      </mac>
    </root>
    """

    func testParseAndSelect() throws {
        let c = try XCTUnwrap(DriverCatalog.parse(Data(xml.utf8)))
        XCTAssertEqual(c.drivers.count, 3)   // yalnız mac
        let ptk = try XCTUnwrap(c.product(vendorID: 0x056A, productID: 0x03F7))
        XCTAssertEqual(ptk.model, "PTK670")
        XCTAssertEqual(ptk.sensorID, 90833911)
        let best = try XCTUnwrap(c.bestDriver(for: ptk, major: 15, minor: 6))
        XCTAssertEqual(best.version.text, "6.4.15-2")
        XCTAssertEqual(best.crc, 1227817956)
        XCTAssertEqual(best.downloadURL?.absoluteString, "https://cdn.wacom.com/u/productsupport/drivers/mac/professional/WacomTablet_6.4.15-2.dmg")
        // Üst sınırlı eski tablet: en yeni sürücüyü değil, sınır içindekini seçer
        let old = try XCTUnwrap(c.product(vendorID: 0x056A, productID: 0x0315))
        XCTAssertEqual(c.bestDriver(for: old, major: 15, minor: 0)?.version.text, "6.4.10-3")
        XCTAssertEqual(c.bestDriver(for: old, major: 15, minor: 0)?.downloadURL?.absoluteString,
                       "https://cdn.wacom.com/u/productsupport/drivers/mac/professional/WacomTablet_6.4.10-3.dmg")
        // Bu macOS'u destekleyen sürücüsü olmayan tablet
        let ancient = try XCTUnwrap(c.products.first { $0.name == "Intuos3 4x5" })
        XCTAssertNil(c.bestDriver(for: ancient, major: 15, minor: 6))
        // Bilinmeyen tablet: en yeni uygun sürücü
        XCTAssertEqual(c.bestDriver(for: nil, major: 14, minor: 2)?.version.text, "6.4.15-2")
        XCTAssertNil(c.bestDriver(for: nil, major: 12, minor: 0))
    }

    func testVersionsAndCRC() {
        XCTAssertLessThan(DriverVersion("6.4.9-2")!, DriverVersion("6.4.15-2")!)
        XCTAssertLessThan(DriverVersion("6.4.15-1")!, DriverVersion("6.4.15-2")!)
        XCTAssertEqual(DriverVersion("6.4.15")!, DriverVersion("6.4.15-0")!)
        XCTAssertEqual(DriverVersion("Wacom Tablet 6.4.15-2")?.text, "6.4.15-2")   // sürücünün Info.plist biçimi
        XCTAssertEqual(DriverVersion("Wacom Tablet 6.4.15-2")!, DriverVersion("6.4.15-2")!)
        XCTAssertNil(DriverVersion("Wacom Tablet"))
        XCTAssertEqual(CRC32.of(Data("123456789".utf8)), 0xCBF4_3926)   // standart test vektörü
        var c = CRC32(); c.update(Data("1234".utf8)); c.update(Data("56789".utf8))
        XCTAssertEqual(c.checksum, 0xCBF4_3926)
    }

    /// Gerçek Wacom listesi (indirilmiş kopya varsa).
    func testRealCatalogIfPresent() throws {
        let p = ProcessInfo.processInfo.environment["WACOM_UPDATE_XML"] ?? ""
        guard let d = FileManager.default.contents(atPath: p) else { throw XCTSkip("WACOM_UPDATE_XML yok") }
        let c = try XCTUnwrap(DriverCatalog.parse(d))
        let ptk = try XCTUnwrap(c.product(vendorID: 0x056A, productID: 0x03F7))
        let bt = try XCTUnwrap(c.product(vendorID: 0x056A, productID: 0x03F8))
        XCTAssertEqual(bt.model, "PTK670BT")
        let best = try XCTUnwrap(c.bestDriver(for: ptk, major: 15, minor: 6))
        print("REALBEST", best.version, best.file, best.crc ?? 0, c.drivers.count, c.products.count)
    }
}

final class WacomSettingsEditTests: XCTestCase {
    /// Gerçek dosyanın kopyası üzerinde (WACOM_PREFS_COPY verilirse): Wacom Center'ın "Disable all ExpressKeys" sonucuyla aynı alanlar.
    func testDisableAllExpressKeysOnRealCopy() throws {
        let path = ProcessInfo.processInfo.environment["WACOM_PREFS_COPY"] ?? ""
        guard let d = FileManager.default.contents(atPath: path) else { throw XCTSkip("WACOM_PREFS_COPY yok") }
        let out = try WacomPrefsEditor.apply([.disableAllExpressKeys,
                                              .value(anchor: .allTransducers, bundleID: nil, path: ["TransducerName"], value: "Kalemim", type: "string"),
                                              .value(anchor: .tablet, bundleID: nil, path: ["TabletName"], value: "Tabletim", type: "string")], to: d)
        let p = try XCTUnwrap(WacomPrefs.parse(out))
        for c in p.containers {
            XCTAssertFalse(c.buttons.isEmpty)
            for b in c.buttons.values { XCTAssertEqual(b.function, 0, b.name); XCTAssertNil(b.keystroke) }
            for modes in c.dials.values { for m in modes { XCTAssertEqual(m.function, 0) } }
        }
        XCTAssertEqual(p.value("tablet", ["ExpressKeysShowButtonHUD"]), "false")
        XCTAssertEqual(p.value("transducer", ["TransducerName"]), "Kalemim")
        XCTAssertEqual(p.value("tablet", ["TabletName"]), "Tabletim")
        let s = String(decoding: out, as: UTF8.self)
        XCTAssertEqual(s.components(separatedBy: "<TransducerName type=\"string\">Kalemim</TransducerName>").count - 1, 2)   // her profil
        // Tuş kayıtlarında panel kalmaz (hazır ön ayar koleksiyonlarındakiler tuşa bağlı değildir)
        let doc = try XMLDocument(data: out, options: [])
        XCTAssertEqual(try doc.nodes(forXPath: "//TabletControlsButtonsArray//Panel").count, 0)
        // Aynı cihazın USB ve Bluetooth kayıtlarının ikisine de yazılır
        let tabletCount = try doc.nodes(forXPath: "/root/TabletArray/ArrayElement").count
        XCTAssertEqual(try doc.nodes(forXPath: "/root/TabletArray/ArrayElement/ExpressKeysShowButtonHUD[text()='false']").count, tabletCount)
        XCTAssertEqual(try doc.nodes(forXPath: "/root/TabletArray/ArrayElement/TabletName[text()='Tabletim']").count, tabletCount)
        let one = try WacomPrefsEditor.apply([.button(bundleID: nil, name: "RightButton1", .function(40))], to: d)
        let d1 = try XMLDocument(data: one, options: [])
        XCTAssertEqual(try d1.nodes(forXPath: "/root/TabletArray/ArrayElement/TabletControlContainerArray/ArrayElement[ApplicationAssociated='0']/TabletControlsButtonsArray/ArrayElement[ButtonName='RightButton1']/ButtonFunction[text()='40']").count, tabletCount)
        print("DISABLEALL ok containers=\(p.containers.count) tablets=\(tabletCount)")
    }
}
