import Foundation

/// Kadranın her tıkında öndeki uygulamada sıradaki araca geçiş (ör. Photoshop: fırça → damga → taşıma …).
/// Araçlar uygulamanın kendi kısayollarıyla seçilir; sıra Companion'da tutulur.
public struct ToolCycle: Codable, Hashable, Identifiable, Sendable {
    public struct Tool: Codable, Hashable, Identifiable, Sendable {
        public var id = UUID()
        public var name: String
        public var chord: KeyChord
        public init(name: String, chord: KeyChord) { self.name = name; self.chord = chord }
    }
    public var id = UUID()
    public var name: String
    /// Profil (bundle kimliği) ya da "*"
    public var appID: String
    public var tools: [Tool]
    /// Sona gelince başa dön
    public var wrap = true
    public init(name: String, appID: String, tools: [Tool]) { self.name = name; self.appID = appID; self.tools = tools }

    /// `index`ten `delta` adım: sarmal ya da uçta durur.
    public func step(from index: Int, by delta: Int) -> Int {
        guard !tools.isEmpty else { return 0 }
        let n = index + delta
        if wrap { return ((n % tools.count) + tools.count) % tools.count }
        return min(max(n, 0), tools.count - 1)
    }
}

/// Hazır araç listeleri (uygulamaların varsayılan kısayolları).
public enum ToolPresets {
    static func k(_ code: Int, _ mods: UInt64 = 0) -> KeyChord { KeyChord(keyCode: code, modifiers: mods) }
    static let shift: UInt64 = 0x02_0000, cmd: UInt64 = 0x10_0000

    public struct Preset: Identifiable, Sendable { public let id: String; public let app: String; public let tools: [(String, KeyChord)] }

    public static let all: [Preset] = [
        Preset(id: "com.adobe.Photoshop", app: "Adobe Photoshop", tools: [
            ("Fırça", k(11)), ("Silgi", k(14)), ("Damga (Clone Stamp)", k(1)), ("Taşıma", k(9)), ("Hızlı seçim", k(13)),
            ("Kement", k(37)), ("Dikdörtgen seçim", k(46)), ("Leke düzeltme (Healing)", k(38)), ("Damlalık", k(34)),
            ("Kırp", k(8)), ("Degrade / Kova", k(5)), ("Yaklaştır-uzaklaştır (Dodge)", k(31)), ("Kalem (Pen)", k(35)),
            ("Yazı", k(17)), ("Şekil", k(32)), ("El", k(4)), ("Büyüteç", k(6)), ("Görünümü döndür", k(15)),
            ("Geçmiş fırçası", k(16)), ("Yol seçimi", k(0)),
        ]),
        Preset(id: "com.adobe.illustrator", app: "Adobe Illustrator", tools: [
            ("Seçim", k(9)), ("Doğrudan seçim", k(0)), ("Kalem (Pen)", k(35)), ("Fırça", k(11)), ("Kurşun kalem", k(45)),
            ("Silgi", k(14, shift)), ("Yazı", k(17)), ("Dikdörtgen", k(46)), ("Elips", k(37)), ("Çizgi", k(42)),
            ("Döndür", k(15)), ("Ölçekle", k(1)), ("Şekil oluşturucu", k(46, shift)), ("Degrade", k(5)), ("Damlalık", k(34)),
            ("Sihirli değnek", k(16)), ("Kement", k(12)), ("El", k(4)), ("Büyüteç", k(6)),
        ]),
        Preset(id: "org.krita", app: "Krita", tools: [
            ("Fırça", k(11)), ("Silgi modu", k(14)), ("Taşı", k(17)), ("Dönüştür", k(17, cmd)), ("Doldur", k(3)),
            ("Degrade", k(5)), ("Renk seçici", k(35)), ("Dikdörtgen seçim", k(46, cmd)), ("Büyüteç", k(6)),
        ]),
        Preset(id: "jp.co.celsys.CLIPSTUDIOPAINT", app: "Clip Studio Paint", tools: [
            ("Kalem", k(35)), ("Fırça", k(11)), ("Silgi", k(14)), ("Seçim", k(46)), ("Taşı / dönüştür", k(9)),
            ("Doldur", k(5)), ("Damlalık", k(34)), ("Yazı", k(17)), ("El", k(4)), ("Büyüteç", k(6)),
        ]),
    ]

    public static func preset(for bundleID: String) -> Preset? {
        all.first { bundleID.hasPrefix($0.id) || $0.id.hasPrefix(bundleID) }
    }
}
