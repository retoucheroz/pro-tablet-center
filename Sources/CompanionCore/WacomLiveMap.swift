import Foundation

/// Wacom sürücüsünün yerel mesaj kanalı ("WEPK"): Wacom Center ayarları bu kanaldan sürücü belleğine anında yazar.
/// Kanal: `CFMessagePort` "com.wacom.WacomTabletDriverMessageServer", mesaj kimliği 'WEPK'.
/// Paket (little-endian): "MSTW", u32 sürüm 1, u32 boyut, u16 durum @0x0C, u32 komut @0x0E,
/// 11 anahtar × {u32 kip, u16 kimlik, u32 ref} @0x12, @0x80 {veri boyu, kaynak 6, 0, düzeltme sayısı, 0},
/// düzeltmeler @0x94 (16 bayt: {tür 1, sıra 0, boy, konum}), veri @0xA4.
/// Ölçüm (2026-12-04, sürücü 6.4.15-2, Intuos Pro M): Get/Set ~3 ms, sürücü yeniden başlamaz, değer geri okunur.
public enum WacomWire {
    public static let portName = "com.wacom.WacomTabletDriverMessageServer"
    public static let messageID: Int32 = 0x5745_504B   // 'WEPK'

    /// Komut numaraları Wacom Center'ın `EnumsI8ECommand::GetEnumString` işlevinden okundu (2026-12-09):
    /// 0 DoNothing, 1 Get, 2 Set, 3 Create, 4 Destroy, 5 Flush, 6 GetDefault, 7 Subscribe, 8 Unsubscribe, 9 Request.
    public enum Command: UInt32, Sendable { case get = 1, set = 2, create = 3, destroy = 4 }

    /// Sürücünün uygulama listesi (Wacom Center `CDriverObject::UpdateAppContainerFromDriver` / `DriverDataCommand`):
    /// [0x12] liste; 0x1c uygulama sayısı (u16). Kayıt i: okuma [0x12][0x9,i] (0x74 kimlik, 0x75 ad, 0x76 yol, 0x23e bundle),
    /// silme Destroy [0x12][0x8e,i] ("could not delete app from driver"). 0. kayıt "All applications"; silinmez.
    public enum AppList {
        public static let count = [Key(0, 0x12, 0), Key(0, 0x1c, 0)]
        public static func attribute(_ index: UInt32, _ param: UInt16) -> [Key] { [Key(0, 0x12, 0), Key(0, 0x9, index), Key(0, param, 0)] }
        public static func entry(_ index: UInt32) -> [Key] { [Key(0, 0x12, 0), Key(0, 0x8e, index)] }
        public static let appID: UInt16 = 0x74, name: UInt16 = 0x75, path: UInt16 = 0x76, bundle: UInt16 = 0x23e
        /// Yeni kayıt: Create [0x12][0x8e,0] → yanıt yeni kaydın sırası (Wacom Center `AddApplication`)
        public static let create = [Key(0, 0x12, 0), Key(0, 0x8e, 0)]
    }

    /// Adres öğesi. Kip: 0 sıraya göre, 1 kimliğe göre, 4 niteliğe göre.
    public struct Key: Equatable, Sendable, CustomStringConvertible {
        public var mode: UInt32, id: UInt16, ref: UInt32
        public init(_ mode: UInt32, _ id: UInt16, _ ref: UInt32) { self.mode = mode; self.id = id; self.ref = ref }
        public var description: String { "[\(mode),0x\(String(id, radix: 16)),\(ref)]" }
    }

    public enum Value: Equatable, Sendable {
        case int(UInt32)
        case string(String)
        /// Ham bayt (1 baytlık açık/kapalı, 2 baytlık sayı)
        case raw(Data)

        var bytes: Data {
            switch self {
            case .int(let v): return withUnsafeBytes(of: v.littleEndian) { Data($0) }
            case .string(let s): return Data(s.utf8) + Data([0])
            case .raw(let d): return d
            }
        }
    }

    public struct Reply: Equatable, Sendable {
        public var status: UInt16
        public var data: Data?
        public var ok: Bool { status == 0 }
        public var int: UInt32? {
            guard let d = data else { return nil }
            if d.count == 2 { return UInt32(d.withUnsafeBytes { $0.loadUnaligned(as: UInt16.self) }.littleEndian) }
            guard d.count == 4 else { return nil }
            return d.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.littleEndian
        }
        public var string: String? {
            guard var d = data else { return nil }
            if d.last == 0 { d.removeLast() }
            return String(data: d, encoding: .utf8)
        }
        public func matches(_ v: Value) -> Bool {
            switch v {
            case .int(let i): return int == i
            case .string(let s): return string == s
            case .raw(let d): return data == d
            }
        }
    }

    public static func packet(_ cmd: Command, _ keys: [Key], _ value: Value? = nil) -> Data {
        precondition(keys.count <= 11)
        var b = Data()
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { b.append(contentsOf: $0) } }
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { b.append(contentsOf: $0) } }
        b.append(contentsOf: Array("MSTW".utf8)); u32(1); u32(0); u16(0); u32(cmd.rawValue)
        for i in 0..<11 {
            let k = i < keys.count ? keys[i] : Key(0, 0, 0)
            u32(k.mode); u16(k.id); u32(k.ref)
        }
        let data = value?.bytes
        u32(UInt32(data?.count ?? 0)); u32(6); u32(0); u32(data == nil ? 0 : 1); u32(0)
        if let data {
            u32(1); u32(0); u32(UInt32(data.count)); u32(0xA4)
            b.append(data)
        }
        let size = UInt32(b.count).littleEndian
        withUnsafeBytes(of: size) { b.replaceSubrange(8..<12, with: $0) }
        return b
    }

    public static func parse(_ d: Data) -> Reply? {
        let d = Data(d)   // sıfırdan başlayan indis
        guard d.count >= 0x94, d.prefix(4) == Data("MSTW".utf8) else { return nil }
        func u32(_ o: Int) -> UInt32 { d.subdata(in: o..<o + 4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.littleEndian }
        let status = d.subdata(in: 0x0C..<0x0E).withUnsafeBytes { $0.loadUnaligned(as: UInt16.self) }.littleEndian
        var data: Data?
        if u32(0x8C) > 0, d.count >= 0xA4 {
            let size = Int(u32(0x94 + 8)), off = Int(u32(0x94 + 12))
            if off >= 0, size >= 0, off + size <= d.count { data = d.subdata(in: off..<off + size) }
        }
        return Reply(status: status, data: data)
    }
}

/// Ayar dosyası düzenlemesi → sürücüye anında yazılacak adımlar.
/// Adresler okuma denemeleriyle doğrulandı (2026-12-04): tablet sırası 0 tabanlı (aynı tabletin USB ve Bluetooth kayıtları
/// ayrı sıra), uygulama kimliği = dosyadaki `AppIDn`, ExpressKey denetim no = LeftButton1…5 → 0…4, RightButton1…5 → 5…9,
/// kadran 0 = sol / 1 = sağ, kadran modu 0 tabanlı, kadran kısayolu ref 0 = artır / 1 = azalt.
public enum WacomLiveMap {
    typealias K = WacomWire.Key

    /// Yazmadan önce okunup beklenen değerle karşılaştırılacak adres (değer nil ise yalnız var olması yeter).
    public struct Check: Equatable, Sendable {
        public var keys: [WacomWire.Key]
        public var expect: WacomWire.Value?
    }

    public struct Write: Equatable, Sendable {
        public var keys: [WacomWire.Key]
        public var value: WacomWire.Value
    }

    /// Bir yazma hedefi (bir tablet kaydı, bir kalem kaydı): denetimler geçerse yazılır.
    public struct Target: Equatable, Sendable {
        public var checks: [Check]
        public var writes: [Write]
    }

    // Kimlikler
    static let tablet: UInt16 = 0x2, transducer: UInt16 = 0x4, control: UInt16 = 0xB, tabletControls: UInt16 = 0x17
    static let name: UInt16 = 0x1D, function: UInt16 = 0x29, modifier: UInt16 = 0x68, applicationID: UInt16 = 0x74
    static let dialKeystroke: UInt16 = 0x99, dialName: UInt16 = 0xD3, keystroke: UInt16 = 0xEE, shortcutName: UInt16 = 0x1D9
    static let panelName: UInt16 = 0x282

    /// Sürücüdeki tablet ve kalem kayıtları için denenecek sıra sayısı.
    public static let maxTablets = 4, maxTransducers = 4

    /// ExpressKey adı → sürücüdeki denetim no (Intuos Pro M düzeni; ad ayrıca sürücüden okunup doğrulanır).
    public static func controlID(button: String) -> Int? {
        for (prefix, base) in [("LeftButton", 0), ("RightButton", 5)] where button.hasPrefix(prefix) {
            guard let n = Int(button.dropFirst(prefix.count)), (1...5).contains(n) else { return nil }
            return base + n - 1
        }
        return nil
    }

    /// Kalem yuvası → sürücüdeki düğme no ve adı.
    public static func penButton(slot: String) -> (index: Int, name: String)? {
        switch slot {
        case "TransducerTipButtonSettings": return (1, "tip")
        case "TransducerLowerButtonSettings": return (2, "barrel2")
        case "TransducerUpperButtonSettings": return (3, "barrel3")
        // Ölçüm (2026-12-09, --map-wepk): Third dosyadan değiştirilince sürücüde 5. düğme değişti; sürücü adını "barrel3" veriyor
        case "TransducerThirdButtonSettings": return (5, "barrel3")
        default: return nil
        }
    }

    /// Bir uygulama profilindeki kalem düğmesini okumak için adres adayları (tablet × kalem kaydı).
    /// `check`: kalem kaydının uygulama kimliği (beklenen `appID`); `fields`: işlev, tuş dizgesi, kısayol adı, panel adı.
    public static func penButtonReads(appID: Int, slot: String) -> [(check: [WacomWire.Key], function: [WacomWire.Key], keystroke: [WacomWire.Key], name: [WacomWire.Key], panel: [WacomWire.Key])] {
        guard let b = penButton(slot: slot) else { return [] }
        return (0..<maxTablets).flatMap { t in (0..<maxTransducers).map { tr in
            let pen = [K(0, tablet, UInt32(t)), K(4, transducer, UInt32(appID)), K(0, transducer, UInt32(tr))]
            let btn = pen + [K(0, control, UInt32(b.index))]
            return (pen + [K(0, applicationID, 0)], btn + [K(0, function, 0)], btn + [K(0, keystroke, 0)],
                    btn + [K(0, shortcutName, 0)], btn + [K(0, panelName, 0)])
        } }
    }

    /// Tuş ataması için yazılacak (özellik, değer) çiftleri; bu yoldan yazılamıyorsa nil.
    static func buttonValues(_ a: WacomPrefsEditor.ButtonAssignment) -> [(UInt16, WacomWire.Value)]? {
        switch a {
        case .keystroke(let c, let n):
            guard let ks = WacomKeystroke.encode(c) else { return nil }
            return [(keystroke, .string(ks)), (shortcutName, .string(n)), (modifier, .string("")), (function, .int(8))]
        case .function(let f):
            guard f >= 0, f != 8, f != 9 else { return nil }
            // Panel isteyen işlevlerde (radyal menü) varsayılan panel adı da yazılır (dosyadaki gibi)
            let panel = WacomFunctions.function(f)?.panel
            if f == 61, panel == nil { return nil }
            return [(panelName, .string(panel ?? "")), (function, .int(UInt32(f))), (keystroke, .string("")),
                    (shortcutName, .string("")), (modifier, .string(""))]
        case .modifier(let m):
            guard !m.isEmpty else { return nil }
            return [(function, .int(9)), (modifier, .string(m)), (keystroke, .string("")), (shortcutName, .string("")), (panelName, .string(""))]
        case .panel(let name, _):
            // Ölçüm (2026-12-09): 0x282'ye yazılan ad 0x2f1'e ve tuşun ayar sözlüğüne (0x2e5) de geçiyor
            guard !name.isEmpty else { return nil }
            return [(panelName, .string(name)), (function, .int(61)), (keystroke, .string("")), (shortcutName, .string("")),
                    (modifier, .string(""))]
        }
    }

    static func dialValues(_ a: WacomPrefsEditor.DialAssignment) -> [([UInt16: UInt32], UInt16, WacomWire.Value)]? {
        switch a {
        case .keystrokes(let dec, let inc, let n):
            guard let d = WacomKeystroke.encode(dec), let i = WacomKeystroke.encode(inc) else { return nil }
            return [([:], dialKeystroke, .string(i)), ([dialKeystroke: 1], dialKeystroke, .string(d)),
                    ([:], dialName, .string(n)), ([:], function, .int(8))]
        case .function(let f):
            guard f >= 0, f != 8 else { return nil }
            return [([:], function, .int(UInt32(f))), ([:], dialKeystroke, .string("")), ([dialKeystroke: 1], dialKeystroke, .string("")),
                    ([:], dialName, .string(""))]
        }
    }

    /// Düzenleme bu yoldan yazılabilir mi (uygulama kimliği yazma anında dosyadan çözülür).
    public static func canApplyLive(_ e: WacomPrefsEditor.Edit) -> Bool {
        if case .removeApp = e { return true }   // WacomLiveChannel.removeApp (Destroy komutu)
        if case .addApp = e { return true }      // WacomLiveChannel.addApp (Create komutu)
        return targets(e, appID: 0) != nil
    }

    /// Bir düzenleme için tüm aday hedefler (tablet × kalem kayıtları). Yazılamayan düzenlemede nil.
    /// Var olmayan kayıtlar denetimde elenir; en az bir hedef yazılmalıdır.
    public static func targets(_ e: WacomPrefsEditor.Edit, appID: Int) -> [Target]? {
        let app = UInt32(appID)
        switch e {
        case .button(_, let n, let a):
            guard let cid = controlID(button: n), let vals = buttonValues(a) else { return nil }
            return (0..<maxTablets).map { t in
                let base = [K(0, tablet, UInt32(t)), K(1, tabletControls, app)]
                let ctl = base + [K(1, control, 0), K(0, control, UInt32(cid))]
                return Target(checks: [Check(keys: base + [K(0, applicationID, 0)], expect: .int(app)),
                                       Check(keys: ctl + [K(0, name, 0)], expect: .string(n))],
                              writes: vals.map { Write(keys: ctl + [K(0, $0.0, 0)], value: $0.1) })
            }
        case .dial(_, let dial, let mode, let a):
            let d: UInt32
            switch dial { case "leftdial": d = 0; case "rightdial": d = 1; default: return nil }
            guard (1...4).contains(mode), let vals = dialValues(a) else { return nil }
            return (0..<maxTablets).map { t in
                let base = [K(0, tablet, UInt32(t)), K(1, tabletControls, app)]
                let dk = base + [K(1, control, 6), K(0, control, d)]
                let mk = dk + [K(0, control, UInt32(mode - 1))]
                return Target(checks: [Check(keys: base + [K(0, applicationID, 0)], expect: .int(app)),
                                       Check(keys: dk + [K(0, name, 0)], expect: .string(dial)),
                                       Check(keys: mk + [K(0, function, 0)], expect: nil)],
                              writes: vals.map { Write(keys: mk + [K(0, $0.1, $0.0[$0.1] ?? 0)], value: $0.2) })
            }
        case .penButton(_, let slot, let a):
            guard let b = penButton(slot: slot), let vals = buttonValues(a) else { return nil }
            return (0..<maxTablets).flatMap { t in (0..<maxTransducers).map { tr in
                // Uyarı: kalemde uygulama "niteliğe göre" seçilir ve olmayan uygulamada "Tüm uygulamalar"a düşer;
                // bu yüzden kalem kaydının uygulama kimliği okunup doğrulanır.
                let pen = [K(0, tablet, UInt32(t)), K(4, transducer, app), K(0, transducer, UInt32(tr))]
                let btn = pen + [K(0, control, UInt32(b.index))]
                return Target(checks: [Check(keys: pen + [K(0, applicationID, 0)], expect: .int(app)),
                                       Check(keys: btn + [K(0, name, 0)], expect: .string(b.name))],
                              writes: vals.filter { $0.0 != modifier || a.code == 9 }
                                  .map { Write(keys: btn + [K(0, $0.0, 0)], value: $0.1) })
            } }
        case .value(let anchor, _, let path, let value, _):
            guard let spec = valueSpec(anchor, path), let v = spec.encode(value) else { return nil }
            let objects: [[K]]
            switch spec.object {
            case .driver:
                objects = [[K(0, 1, 0)]]
            case .tablet:
                objects = (0..<maxTablets).map { [K(0, tablet, UInt32($0))] }
            case .contextManager:
                objects = (0..<maxTablets).map { [K(0, tablet, UInt32($0)), K(0, 0xC, 0)] }
            case .penTip:
                objects = (0..<maxTablets).flatMap { t in (0..<maxTransducers).map { tr in
                    [K(0, tablet, UInt32(t)), K(4, transducer, app), K(0, transducer, UInt32(tr)), K(0, control, 1)] } }
            case .dialMode(let d, let m):
                objects = (0..<maxTablets).map { t in
                    [K(0, tablet, UInt32(t)), K(1, tabletControls, app), K(1, control, 6), K(0, control, UInt32(d)), K(0, control, UInt32(m - 1))] }
            }
            return objects.map { o in
                var checks = [Check(keys: o + [K(0, spec.id, 0)], expect: nil)]
                switch spec.object {
                case .penTip:
                    checks.insert(Check(keys: Array(o.dropLast()) + [K(0, applicationID, 0)], expect: .int(app)), at: 0)
                    checks.append(Check(keys: o + [K(0, name, 0)], expect: .string("tip")))
                case .dialMode(let d, _):
                    checks.insert(Check(keys: Array(o.prefix(2)) + [K(0, applicationID, 0)], expect: .int(app)), at: 0)
                    checks.append(Check(keys: Array(o.dropLast()) + [K(0, name, 0)], expect: .string(d == 0 ? "leftdial" : "rightdial")))
                default: break
                }
                return Target(checks: checks, writes: [Write(keys: o + [K(0, spec.id, 0)], value: v)])
            }
        case .addApp, .removeApp, .disableAllExpressKeys:
            return nil
        }
    }

    // MARK: Tek değerler

    enum ValueObject: Equatable { case driver, tablet, contextManager, penTip, dialMode(Int, Int) }
    enum Encoding { case bool, int01, fixed16, direction, u16 }

    struct ValueSpec {
        let object: ValueObject
        let id: UInt16
        let encoding: Encoding
        func encode(_ s: String) -> WacomWire.Value? {
            switch encoding {
            case .bool:
                switch s { case "true": return .raw(Data([1])); case "false": return .raw(Data([0])); default: return nil }
            case .int01:
                switch s { case "1": return .raw(Data([1])); case "0": return .raw(Data([0])); default: return nil }
            case .direction:
                // Dosyada 1 = ters; sürücüde 1 bayt, 1 = ters (ölçüm: −1 → 00, 1 → 01)
                switch s { case "1": return .raw(Data([1])); case "-1": return .raw(Data([0])); default: return nil }
            case .fixed16:
                // 16.16 sabit noktalı (ölçüm: 1.0 → 0x10000, 2.5 → 0x28000, 2.828427 → 0x2D413)
                guard let d = Double(s), d >= 0, d < 30000 else { return nil }
                return .int(UInt32((d * 65536).rounded(.towardZero)))   // sürücü kesiyor (2.828427 → 0x2D413)
            case .u16:
                guard let n = UInt16(s) else { return nil }
                return .raw(withUnsafeBytes(of: n.littleEndian) { Data($0) })
            }
        }
    }

    /// Dosyadaki ayar → sürücü parametresi. `--map-wepk` ile ölçüldü (2026-12-09): her ayar dosyadan değiştirilip
    /// sürücü yeniden başlatıldı, değişen parametre bulundu; sonra anında yazılıp geri okundu.
    /// Eşlenemeyenler (kaydırma/yakınlaştırma hızı, pil uyarısı, fare modu, tablet/kalem adı) dosya yolunda kalır.
    static func valueSpec(_ anchor: WacomPrefsEditor.Anchor, _ path: [String]) -> ValueSpec? {
        switch (anchor, path) {
        case (.root, ["SideSwitchPressAndTap"]): return ValueSpec(object: .driver, id: 0x0DF, encoding: .bool)
        case (.root, ["ShowSystemTrayIcon"]): return ValueSpec(object: .driver, id: 0x1D0, encoding: .bool)
        case (.root, ["WCAutoStart"]): return ValueSpec(object: .driver, id: 0x25A, encoding: .bool)
        case (.tablet, ["ExpressKeysShowButtonHUD"]): return ValueSpec(object: .tablet, id: 0x346, encoding: .bool)
        case (.tablet, ["BluetoothTimeoutEnabled"]): return ValueSpec(object: .tablet, id: 0x34F, encoding: .bool)
        case (.tablet, ["PenButtonPanScrollingFactor"]): return ValueSpec(object: .tablet, id: 0x289, encoding: .fixed16)
        case (.tablet, ["RotateScale"]): return ValueSpec(object: .tablet, id: 0x285, encoding: .fixed16)
        case (.tablet, ["ContextManager", "FinePointOverlay", "FinePointScale"]):
            return ValueSpec(object: .contextManager, id: 0x11A, encoding: .fixed16)
        case (.tablet, ["ContextManager", "FinePointOverlay", "ShowPrecisionOverlay"]):
            return ValueSpec(object: .contextManager, id: 0x36F, encoding: .bool)
        case (.transducer, ["TransducerTipButtonSettings", "TipUpAssistEnabled"]):
            return ValueSpec(object: .penTip, id: 0x2A7, encoding: .int01)
        case (.container, let p) where p.count == 5 && p[0] == "TouchRings" && p[2] == "TouchStripModes":
            let d: Int
            switch p[1] { case "leftdial": d = 0; case "rightdial": d = 1; default: return nil }
            guard p[3].hasPrefix("mode"), let m = Int(p[3].dropFirst(4)), (1...4).contains(m) else { return nil }
            switch p[4] {
            case "TouchStripDirection": return ValueSpec(object: .dialMode(d, m), id: 0x32E, encoding: .direction)
            case "TouchStripSpeed2": return ValueSpec(object: .dialMode(d, m), id: 0x06C, encoding: .u16)
            default: return nil
            }
        default: return nil
        }
    }
}
