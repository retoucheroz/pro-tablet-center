import Foundation

/// Wacom'un resmi sürücü listesi (`https://link.wacom.com/wdc/update.xml`; Wacom'un kendi güncelleme aracı UpgradeHelper'ın kullandığı adres).
/// `mac/files`: sürücü sürümleri (desteklenen macOS sürümleri, dosya adı, CDN adresi, CRC).
/// `mac/products`: tabletler; `sensorid` = (USB üretici kimliği << 16) | ürün kimliği, ör. PTK-670 = 0x056A03F7 = 90833911.
public struct DriverCatalog: Sendable {
    public static let url = URL(string: "https://link.wacom.com/wdc/update.xml")!
    /// Wacom'un USB üretici kimlikleri (0x056A; bazı küçük Intuos modelleri 0x0531).
    public static let vendorIDs: Set<Int> = [0x056A, 0x0531]

    public struct Driver: Sendable, Hashable {
        public var version: DriverVersion
        public var file: String
        public var baseURL: String
        public var crc: UInt32?
        public var osSupported: [String]
        public var releaseNotes: String?
        public var downloadURL: URL? { URL(string: baseURL.hasSuffix("/") ? baseURL + file : baseURL + "/" + file) }

        /// "macOS 15.6" gibi tam eşleşme; yoksa aynı ana sürüm.
        public func supports(major: Int, minor: Int) -> Bool {
            let list = osSupported.compactMap(Self.parseOS)
            return list.contains { $0 == (major, minor) } || list.contains { $0.0 == major }
        }

        static func parseOS(_ s: String) -> (Int, Int)? {
            guard s.hasPrefix("macOS ") || s.hasPrefix("OSX ") else { return nil }
            let n = s.split(separator: " ").last?.split(separator: ".").compactMap { Int($0) } ?? []
            guard let a = n.first else { return nil }
            return (a, n.count > 1 ? n[1] : 0)
        }
    }

    public struct Product: Sendable, Hashable {
        public var name: String
        public var model: String?
        public var sensorID: Int
        public var driverMin: DriverVersion?
        public var driverMax: DriverVersion?
        public var vendorID: Int { sensorID >> 16 }
        public var productID: Int { sensorID & 0xFFFF }
        public func accepts(_ v: DriverVersion) -> Bool {
            (driverMin.map { v >= $0 } ?? true) && (driverMax.map { v <= $0 } ?? true)
        }
    }

    public var drivers: [Driver] = []
    public var products: [Product] = []

    public init(drivers: [Driver] = [], products: [Product] = []) { self.drivers = drivers; self.products = products }

    public static func parse(_ data: Data) -> DriverCatalog? {
        guard let doc = try? XMLDocument(data: data, options: []), let root = doc.rootElement(),
              let mac = root.elements(forName: "mac").first else { return nil }
        func text(_ e: XMLElement, _ n: String) -> String? {
            e.elements(forName: n).first?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        }
        var c = DriverCatalog()
        for f in mac.elements(forName: "files").first?.elements(forName: "ArrayElement") ?? [] {
            guard let v = text(f, "version").flatMap(DriverVersion.init), let file = text(f, "file"), let url = text(f, "url") else { continue }
            let os = f.elements(forName: "ossupported").first?.elements(forName: "ArrayElement").compactMap(\.stringValue) ?? []
            c.drivers.append(Driver(version: v, file: file, baseURL: url, crc: text(f, "crc").flatMap { UInt32($0) },
                                    osSupported: os, releaseNotes: text(f, "releasenotes")))
        }
        for p in mac.elements(forName: "products").first?.elements(forName: "ArrayElement") ?? [] {
            guard let name = text(p, "name"), let sid = text(p, "sensorid").flatMap({ Int($0) }) else { continue }
            c.products.append(Product(name: name, model: text(p, "model"), sensorID: sid,
                                      driverMin: text(p, "drivermin").flatMap(DriverVersion.init),
                                      driverMax: text(p, "drivermax").flatMap(DriverVersion.init)))
        }
        return c.drivers.isEmpty ? nil : c
    }

    public func product(vendorID: Int, productID: Int) -> Product? {
        products.first { $0.sensorID == (vendorID << 16) | productID }
    }

    /// Bu tablet ve macOS için en yeni uygun sürücü. Tablet listede yoksa (ya da verilmezse) en yeni uygun sürücü.
    public func bestDriver(for product: Product?, major: Int, minor: Int) -> Driver? {
        drivers.filter { d in d.supports(major: major, minor: minor) && (product?.accepts(d.version) ?? true) }
            .max { $0.version < $1.version }
    }
}

/// "6.4.15-2" → [6, 4, 15, 2] karşılaştırması.
public struct DriverVersion: Comparable, Hashable, Sendable, CustomStringConvertible {
    public let parts: [Int]
    public let text: String
    /// Metnin içindeki ilk sürüm numarasını alır ("Wacom Tablet 6.4.15-2" → 6.4.15-2).
    public init?(_ s: String) {
        guard let m = s.firstMatch(of: try! Regex("[0-9]+(\\.[0-9]+)+(-[0-9]+)?")) else { return nil }
        let t = String(s[m.range])
        let p = t.split(whereSeparator: { $0 == "." || $0 == "-" }).compactMap { Int($0) }
        guard p.count >= 2 else { return nil }
        parts = p; text = t
    }
    public var description: String { text }
    public static func < (a: DriverVersion, b: DriverVersion) -> Bool {
        for i in 0..<max(a.parts.count, b.parts.count) {
            let x = i < a.parts.count ? a.parts[i] : 0, y = i < b.parts.count ? b.parts[i] : 0
            if x != y { return x < y }
        }
        return false
    }
    public static func == (a: DriverVersion, b: DriverVersion) -> Bool { !(a < b) && !(b < a) }
    public func hash(into h: inout Hasher) { h.combine(parts.reversed().drop { $0 == 0 }.reversed() as [Int]) }
}

/// CRC-32 (IEEE; zlib ile aynı). Wacom listesindeki `crc` değeriyle karşılaştırmak için.
public struct CRC32: Sendable {
    private static let table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }
    public private(set) var value: UInt32 = 0xFFFF_FFFF
    public init() {}
    public mutating func update(_ d: Data) {
        var c = value
        d.withUnsafeBytes { (p: UnsafeRawBufferPointer) in
            for b in p { c = Self.table[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }
        }
        value = c
    }
    public var checksum: UInt32 { value ^ 0xFFFF_FFFF }
    public static func of(_ d: Data) -> UInt32 { var c = CRC32(); c.update(d); return c.checksum }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
