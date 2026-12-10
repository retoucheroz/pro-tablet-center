import Foundation

// MARK: Kalem örneği

/// Çıkışa giden kalem durumu. Değerler normalleştirilmiştir.
public struct PenSample: Equatable, Sendable {
    /// 0…1 (basınç eğrisi uygulanmış değer).
    public var pressure: Double
    /// −1…1
    public var tiltX: Double, tiltY: Double
    /// 0…1, tüm ekranların birleşik alanına göre (sol üst = 0,0).
    public var x: Double, y: Double
    /// Kalem ucu tabletteyse true.
    public var down: Bool

    public init(pressure: Double = 0, tiltX: Double = 0, tiltY: Double = 0, x: Double = 0, y: Double = 0, down: Bool = false) {
        self.pressure = pressure; self.tiltX = tiltX; self.tiltY = tiltY; self.x = x; self.y = y; self.down = down
    }
}

public enum PenParam: String, Codable, CaseIterable, Sendable {
    case pressure, tiltX, tiltY, x, y

    public var title: String {
        switch self {
        case .pressure: return "Basınç"
        case .tiltX: return "Eğim X"
        case .tiltY: return "Eğim Y"
        case .x: return "Konum X"
        case .y: return "Konum Y"
        }
    }

    /// 0…1 aralığına getirilmiş değer.
    public func unit(_ s: PenSample) -> Double {
        let v: Double
        switch self {
        case .pressure: v = s.pressure
        case .tiltX: v = (s.tiltX + 1) / 2
        case .tiltY: v = (s.tiltY + 1) / 2
        case .x: v = s.x
        case .y: v = s.y
        }
        return min(max(v.isFinite ? v : 0, 0), 1)
    }
}

// MARK: Ayarlar

public struct OutputSettings: Codable, Hashable, Sendable {
    public var midiEnabled = false
    /// 1…16
    public var midiChannel = 1
    /// CC numarası (0…127), −1 = kapalı.
    public var ccPressure = 2, ccTiltX = 16, ccTiltY = 17, ccX = 18, ccY = 19
    /// Kalem ucu değince çalınan nota, −1 = kapalı. Hız = o anki basınç.
    public var penNote = 60
    /// Kalem havadayken de konum/eğim gönder.
    public var sendWhileHovering = true

    public var oscEnabled = false
    public var oscHost = "127.0.0.1"
    public var oscPort = 9000
    public var oscPrefix = "/wacom"

    /// Saniyedeki en fazla gönderim (her parametre yalnız değiştiğinde gider).
    public var rateHz = 120

    public init() {}

    public var anyEnabled: Bool { midiEnabled || oscEnabled }

    public func cc(for p: PenParam) -> Int {
        switch p {
        case .pressure: return ccPressure
        case .tiltX: return ccTiltX
        case .tiltY: return ccTiltY
        case .x: return ccX
        case .y: return ccY
        }
    }

    public mutating func setCC(_ v: Int, for p: PenParam) {
        let c = min(max(v, -1), 127)
        switch p {
        case .pressure: ccPressure = c
        case .tiltX: ccTiltX = c
        case .tiltY: ccTiltY = c
        case .x: ccX = c
        case .y: ccY = c
        }
    }

    /// `/wacom` → `/wacom/pressure` gibi. Önek boşsa `/` ile başlar.
    public func oscAddress(_ name: String) -> String {
        var p = oscPrefix.trimmingCharacters(in: .whitespaces)
        if !p.hasPrefix("/") { p = "/" + p }
        while p.hasSuffix("/") { p.removeLast() }
        return p + "/" + name
    }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let def = OutputSettings()
        func v<T: Decodable>(_ k: CodingKeys, _ f: T) throws -> T { try c.decodeIfPresent(T.self, forKey: k) ?? f }
        midiEnabled = try v(.midiEnabled, def.midiEnabled)
        midiChannel = try v(.midiChannel, def.midiChannel)
        ccPressure = try v(.ccPressure, def.ccPressure); ccTiltX = try v(.ccTiltX, def.ccTiltX)
        ccTiltY = try v(.ccTiltY, def.ccTiltY); ccX = try v(.ccX, def.ccX); ccY = try v(.ccY, def.ccY)
        penNote = try v(.penNote, def.penNote)
        sendWhileHovering = try v(.sendWhileHovering, def.sendWhileHovering)
        oscEnabled = try v(.oscEnabled, def.oscEnabled)
        oscHost = try v(.oscHost, def.oscHost); oscPort = try v(.oscPort, def.oscPort)
        oscPrefix = try v(.oscPrefix, def.oscPrefix); rateHz = try v(.rateHz, def.rateHz)
    }
}

// MARK: Tuş/menü eylemi olarak tek seferlik çıkış

public enum OutputEvent: Codable, Hashable, Sendable {
    /// Nota çal (on + 0,1 sn sonra off).
    case midiNote(note: Int, velocity: Int)
    case midiCC(cc: Int, value: Int)
    /// Adres öneke eklenir (ör. "tetik" → /wacom/tetik). `/` ile başlıyorsa olduğu gibi kullanılır.
    case osc(address: String, value: Double)

    public var title: String {
        switch self {
        case .midiNote(let n, let v): return "MIDI nota \(n) (hız \(v))"
        case .midiCC(let c, let v): return "MIDI CC\(c) = \(v)"
        case .osc(let a, let v): return "OSC \(a) \(String(format: "%g", v))"
        }
    }
}

// MARK: MIDI 1.0 bayt kodlama

public enum MIDIBytes {
    static func ch(_ c: Int) -> UInt8 { UInt8(min(max(c, 1), 16) - 1) }
    static func d(_ v: Int) -> UInt8 { UInt8(min(max(v, 0), 127)) }

    public static func cc(channel: Int, cc: Int, value: Int) -> [UInt8] { [0xB0 | ch(channel), d(cc), d(value)] }
    public static func noteOn(channel: Int, note: Int, velocity: Int) -> [UInt8] { [0x90 | ch(channel), d(note), UInt8(min(max(velocity, 1), 127))] }
    public static func noteOff(channel: Int, note: Int) -> [UInt8] { [0x80 | ch(channel), d(note), 0] }

    /// Universal MIDI Packet (MIDI 1.0 kanal mesajı, tip 2, grup 0) — CoreMIDI MIDIEventList için.
    public static func ump(_ b: [UInt8]) -> UInt32 {
        precondition(b.count == 3)
        return (0x2 << 28) | (UInt32(b[0]) << 16) | (UInt32(b[1]) << 8) | UInt32(b[2])
    }
}

// MARK: OSC 1.0 kodlama

public enum OSCArg: Equatable, Sendable {
    case float(Float), int(Int32), string(String)
}

public enum OSC {
    public static func message(_ address: String, _ args: [OSCArg]) -> Data {
        var d = Data()
        d.append(padded(address))
        d.append(padded("," + args.map { a -> String in
            switch a { case .float: return "f"; case .int: return "i"; case .string: return "s" }
        }.joined()))
        for a in args {
            switch a {
            case .float(let f): append(&d, f.bitPattern.bigEndian)
            case .int(let i): append(&d, UInt32(bitPattern: i).bigEndian)
            case .string(let s): d.append(padded(s))
            }
        }
        return d
    }

    /// Sıfırla biten ve 4 baytın katına tamamlanan dize.
    static func padded(_ s: String) -> Data {
        var d = Data(s.utf8)
        d.append(0)
        while d.count % 4 != 0 { d.append(0) }
        return d
    }

    static func append(_ d: inout Data, _ v: UInt32) {
        withUnsafeBytes(of: v) { d.append(contentsOf: $0) }
    }

    /// Test ve hata ayıklama için çözücü: (adres, argümanlar).
    public static func decode(_ data: Data) -> (String, [OSCArg])? {
        let b = [UInt8](data)
        var i = 0
        func str() -> String? {
            guard let z = b[i...].firstIndex(of: 0) else { return nil }
            let s = String(decoding: b[i..<z], as: UTF8.self)
            i = (z + 4) & ~3
            return s
        }
        func u32() -> UInt32? {
            guard i + 4 <= b.count else { return nil }
            defer { i += 4 }
            return b[i..<i + 4].reduce(0) { $0 << 8 | UInt32($1) }
        }
        guard let addr = str(), let tags = str(), tags.hasPrefix(",") else { return nil }
        var args: [OSCArg] = []
        for t in tags.dropFirst() {
            switch t {
            case "f": guard let u = u32() else { return nil }; args.append(.float(Float(bitPattern: u)))
            case "i": guard let u = u32() else { return nil }; args.append(.int(Int32(bitPattern: u)))
            case "s": guard let s = str() else { return nil }; args.append(.string(s))
            default: return nil
            }
        }
        return (addr, args)
    }
}

// MARK: Değişiklik tabanlı kodlayıcı

/// Kalem örneklerini MIDI/OSC mesajlarına çevirir; yalnız değişen değerleri üretir.
public struct PenOutputEncoder {
    public var settings: OutputSettings
    private var lastMIDI: [PenParam: UInt8] = [:]
    private var lastOSC: [PenParam: Float] = [:]
    private var lastDown = false
    private var lastHover: Bool?

    public init(settings: OutputSettings) { self.settings = settings }

    public mutating func reset() { lastMIDI = [:]; lastOSC = [:]; lastDown = false; lastHover = nil }

    public struct Batch: Equatable {
        public var midi: [[UInt8]] = []
        public var osc: [Data] = []
        public var isEmpty: Bool { midi.isEmpty && osc.isEmpty }
    }

    /// `inProximity == false` ise kalem tabletten uzaklaştı demektir (açık nota kapatılır).
    public mutating func encode(_ s: PenSample, inProximity: Bool = true) -> Batch {
        var out = Batch()
        let st = settings
        let down = s.down && inProximity
        let params: [PenParam] = (down || st.sendWhileHovering) && inProximity ? PenParam.allCases : []

        // Önce sürekli değerler (CC), sonra nota: nota çaldığında alıcı güncel basıncı zaten bilir.
        for p in params {
            if st.midiEnabled, st.cc(for: p) >= 0 {
                let v = UInt8((p.unit(s) * 127).rounded())
                if lastMIDI[p] != v {
                    lastMIDI[p] = v
                    out.midi.append(MIDIBytes.cc(channel: st.midiChannel, cc: st.cc(for: p), value: Int(v)))
                }
            }
            if st.oscEnabled {
                let f = Float(p == .tiltX ? s.tiltX : p == .tiltY ? s.tiltY : p.unit(s))
                if let l = lastOSC[p], abs(l - f) < 0.0005 { continue }
                lastOSC[p] = f
                out.osc.append(OSC.message(st.oscAddress(p.rawValue), [.float(f)]))
            }
        }
        if down != lastDown {
            lastDown = down
            if st.midiEnabled, st.penNote >= 0 {
                out.midi.append(down
                    ? MIDIBytes.noteOn(channel: st.midiChannel, note: st.penNote, velocity: max(1, Int((s.pressure * 127).rounded())))
                    : MIDIBytes.noteOff(channel: st.midiChannel, note: st.penNote))
            }
            if st.oscEnabled { out.osc.append(OSC.message(st.oscAddress("pen"), [.int(down ? 1 : 0)])) }
            if !down, st.midiEnabled, st.ccPressure >= 0, lastMIDI[.pressure] != 0 {
                lastMIDI[.pressure] = 0
                out.midi.append(MIDIBytes.cc(channel: st.midiChannel, cc: st.ccPressure, value: 0))
            }
        }
        if lastHover != inProximity {
            lastHover = inProximity
            if st.oscEnabled { out.osc.append(OSC.message(st.oscAddress("proximity"), [.int(inProximity ? 1 : 0)])) }
        }
        return out
    }

    /// Tek seferlik eylemin mesajları.
    public func encode(_ e: OutputEvent) -> (midiOn: [UInt8]?, midiOff: [UInt8]?, osc: Data?) {
        switch e {
        case .midiNote(let n, let v):
            return (MIDIBytes.noteOn(channel: settings.midiChannel, note: n, velocity: v), MIDIBytes.noteOff(channel: settings.midiChannel, note: n), nil)
        case .midiCC(let c, let v):
            return (MIDIBytes.cc(channel: settings.midiChannel, cc: c, value: v), nil, nil)
        case .osc(let a, let v):
            let addr = a.hasPrefix("/") ? a : settings.oscAddress(a)
            return (nil, nil, OSC.message(addr, [.float(Float(v))]))
        }
    }
}
