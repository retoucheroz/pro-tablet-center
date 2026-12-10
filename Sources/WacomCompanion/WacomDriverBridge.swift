import Foundation
import AppKit
import CompanionCore
import CoreGraphics

/// Wacom sürücüsünün belgesiz Apple Event arayüzü (sdef 'Wacm' suite, ham dört harfli kodlar).
/// Bulgu: sdef kayıtlı değil ama sürücü ham kodlara yanıt veriyor; Smap yazımı canlı uygulanıyor.
/// Not: Smap okuma = yazılan değerin right/bottom'u 1 eksik; bu yüzden yazarken +1 eklenir ve geri okunarak doğrulanır.
final class WacomDriverBridge {
    struct MapRect: Equatable, CustomStringConvertible {
        var left: Int, top: Int, right: Int, bottom: Int
        var description: String { "\(left),\(top) → \(right),\(bottom)" }
        init(left: Int, top: Int, right: Int, bottom: Int) { self.left = left; self.top = top; self.right = right; self.bottom = bottom }
        init(_ r: CGRect) { left = Int(r.minX); top = Int(r.minY); right = Int(r.maxX); bottom = Int(r.maxY) }
        init(_ r: IntRect) { left = r.left; top = r.top; right = r.right; bottom = r.bottom }
        var intRect: IntRect { IntRect(left: left, top: top, right: right, bottom: bottom) }
    }

    enum BridgeError: LocalizedError {
        case script(String), unexpected(String), verifyFailed(expected: MapRect, got: MapRect)
        var errorDescription: String? {
            switch self {
            case .script(let m): return "Sürücü yanıt vermedi: \(m)"
            case .unexpected(let m): return "Beklenmeyen yanıt: \(m)"
            case .verifyFailed(let e, let g): return "Doğrulama başarısız: beklenen \(e), okunan \(g)"
            }
        }
    }

    private let queue = DispatchQueue(label: "WacomCompanion.DriverBridge")
    private let target = "tell application id \"com.wacom.wacomtablet\""

    var isDriverRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: "com.wacom.wacomtablet").isEmpty
    }

    private func run(_ body: String) throws -> NSAppleEventDescriptor {
        var err: NSDictionary?
        guard let script = NSAppleScript(source: "\(target) to \(body)") else { throw BridgeError.script("derlenemedi") }
        let res = script.executeAndReturnError(&err)
        if let err { throw BridgeError.script((err[NSAppleScript.errorMessage] as? String) ?? "\(err)") }
        return res
    }

    /// Kendi ekran alanı olan (uygulama profili, kalem) çiftleri; 1 tabanlı.
    /// Gözlem: uygulamaya özel profiller (ör. Photoshop) alanı "Tüm uygulamalar"dan miras alır ve Smap okuması boş döner;
    /// bunlar atlanır. Hiç hedef bulunamazsa hata verilir.
    func penTargets() throws -> [(tcap: Int, tran: Int)] {
        let caps = try run("count every «class Tcap» of «class Tblt» 1").int32Value
        var out: [(Int, Int)] = []
        for c in 1...max(Int(caps), 1) {
            let n = (try? run("count every «class Tran» of «class Tcap» \(c) of «class Tblt» 1").int32Value) ?? 0
            for t in stride(from: 1, through: Int(n), by: 1) where (try? readScreenMap(tcap: c, tran: t)) != nil {
                out.append((c, t))
            }
        }
        if out.isEmpty { throw BridgeError.unexpected("ekran alanı yazılabilir kalem bulunamadı") }
        return out
    }

    func tabletInfo() throws -> (model: Int, connected: Bool, name: String) {
        let model = Int(try run("get «property Taml» of «class Tblt» 1").int32Value)
        let conn = try run("get «property Cnct» of «class Tblt» 1").booleanValue
        let name = try run("get «property pnam» of «class Tblt» 1").stringValue ?? "?"
        return (model, conn, name.trimmingCharacters(in: .whitespaces))
    }

    func readScreenMap(tcap: Int = 1, tran: Int = 1) throws -> MapRect {
        let d = try run("get «property Smap» of «class Tran» \(tran) of «class Tcap» \(tcap) of «class Tblt» 1")
        guard d.numberOfItems == 4 else { throw BridgeError.unexpected(d.description) }
        let v = (1...4).map { Int(d.atIndex($0)?.int32Value ?? 0) }
        return MapRect(left: v[0], top: v[1], right: v[2], bottom: v[3])
    }

    /// "map display" (MpTp): 0 = tüm ekranlar / serbest alan, N = N. monitöre kilitli.
    /// Kilitliyken (Wacom Center'da tek monitör seçilince) sürücü Smap yazımlarını o monitörün alanıyla ezer.
    func readMapDisplay(tcap: Int, tran: Int) throws -> Int {
        Int(try run("get «property MpTp» of «class Tran» \(tran) of «class Tcap» \(tcap) of «class Tblt» 1").int32Value)
    }

    func writeScreenMap(_ r: MapRect, tcap: Int, tran: Int) throws {
        if (try? readMapDisplay(tcap: tcap, tran: tran)) != 0 {
            _ = try run("set «property MpTp» of «class Tran» \(tran) of «class Tcap» \(tcap) of «class Tblt» 1 to 0")
        }
        func set(_ x: MapRect) throws {
            _ = try run("set «property Smap» of «class Tran» \(tran) of «class Tcap» \(tcap) of «class Tblt» 1 to {\(x.left), \(x.top), \(x.right), \(x.bottom)}")
        }
        // Gözlenen davranış: yazılan right/bottom, okunurken 1 eksik. Önce +1 ile yaz, doğrula; olmazsa düz değeri dene.
        try set(MapRect(left: r.left, top: r.top, right: r.right + 1, bottom: r.bottom + 1))
        var got = try readScreenMap(tcap: tcap, tran: tran)
        if got == r { return }
        try set(r)
        got = try readScreenMap(tcap: tcap, tran: tran)
        if got != r { throw BridgeError.verifyFailed(expected: r, got: got) }
    }

    // MARK: Kalem düğmeleri (yalnız okuma; izin gerektirmez, Otomasyon izni yeterli)

    struct PenButton: Identifiable, Hashable {
        let index: Int
        /// Sürücünün adı: "tip", "barrel2", "barrel3", "" …
        let name: String
        /// Dört harfli işlev kodu (ör. "Clic", "bPan", "Eras"); boşsa atanmamış.
        let code: String
        /// Tuş vuruşu işlevinde atanmış kısayol (Wacom dizgesi).
        let keystroke: String
        var id: Int { index }
    }

    /// "Tüm uygulamalar" profilindeki kalemin düğmeleri.
    func penButtons() throws -> [PenButton] {
        let tran = "«class Tran» 1 of «class Tcap» 1 of «class Tblt» 1"
        let n = Int(try run("count every «class Butn» of \(tran)").int32Value)
        guard n > 0 else { return [] }
        return (1...n).map { i in
            let d = try? run("get {«property pnam», «property Bfcn», «property Bkey»} of «class Butn» \(i) of \(tran)")
            let fc = d?.atIndex(2)?.enumCodeValue ?? 0
            let code = fc == 0 ? "" : String(bytes: [24, 16, 8, 0].map { UInt8((fc >> $0) & 0xFF) }, encoding: .macOSRoman) ?? ""
            return PenButton(index: i, name: d?.atIndex(1)?.stringValue ?? "", code: code.trimmingCharacters(in: .whitespaces),
                             keystroke: d?.atIndex(3)?.stringValue ?? "")
        }
    }

    // MARK: Eşzamanlı yardımcılar (arka plan iş parçacığından; köprü kuyruğunda sırayla)

    /// Sürücüyü kapatır. Yanıt vermezse en çok 6 sn bekler (AppleScript varsayılanı 2 dakikaydı; bir denemede takıldı).
    func quitDriverSync() {
        queue.sync {
            let src = "with timeout of 6 seconds\n\(target) to quit\nend timeout"
            var err: NSDictionary?
            _ = NSAppleScript(source: src)?.executeAndReturnError(&err)
        }
    }
    func tabletInfoSync() throws -> (model: Int, connected: Bool, name: String) { try queue.sync { try tabletInfo() } }

    // MARK: Wacom kalem ve tablet ayarları ("Tüm uygulamalar"; yalnız Otomasyon izni)

    struct WacomSettings: Equatable {
        /// Uç hissi: Pc00 (en yumuşak) … Pc08 (en sert)
        var tipFeel = "Pc04"
        var doubleClickAssist = true
        var assistDistance = 14
        /// Absl = kalem, Rela = fare
        var mode = "Absl"
        /// Land = yatay, Lflp = yatay ters (solak)
        var orientation = "Land"
        /// Sürücü düğme sırası → işlev kodu (1 uç, 2 orta yan "barrel2", 3 üst yan "barrel3")
        var buttons: [Int: String] = [:]
        /// Eğim hassasiyeti (sürücü değeri; varsayılan 256)
        var tilt = 256
        /// Çift tıklama süresi (ms)
        var assistTime = 500
        /// Ucun tık sayılması için gereken basınç ve en yüksek basınç (0…basınç düzeyi; ör. 8191)
        var clickPressure = 2
        var maxPressure = 8191
        var pressureLevels = 8191
    }

    private static let tran = "«class Tran» 1 of «class Tcap» 1 of «class Tblt» 1"

    private func fourCC(_ d: NSAppleEventDescriptor?) -> String {
        let fc = d?.enumCodeValue ?? 0
        guard fc != 0 else { return "" }
        return String(bytes: [24, 16, 8, 0].map { UInt8((fc >> $0) & 0xFF) }, encoding: .macOSRoman) ?? ""
    }

    func readWacomSettings() throws -> WacomSettings {
        let t = Self.tran
        var w = WacomSettings()
        w.tipFeel = fourCC(try run("get «property Psen» of «class Butn» 1 of \(t)"))
        w.doubleClickAssist = try run("get «property Cass» of \(t)").booleanValue
        w.assistDistance = Int(try run("get «property Dcad» of \(t)").int32Value)
        w.mode = fourCC(try run("get «property Pmde» of \(t)"))
        w.orientation = fourCC(try run("get «property Oren» of «class Tblt» 1"))
        for i in 1...3 { w.buttons[i] = fourCC(try? run("get «property Bfcn» of «class Butn» \(i) of \(t)")) }
        if let v = try? run("get «property Tsen» of \(t)").int32Value { w.tilt = Int(v) }
        if let v = try? run("get «property Dctm» of \(t)").int32Value { w.assistTime = Int(v) }
        if let v = try? run("get «property Cprs» of «class Butn» 1 of \(t)").int32Value { w.clickPressure = Int(v) }
        if let v = try? run("get «property Frng» of «class Butn» 1 of \(t)").int32Value, v > 0 { w.maxPressure = Int(v) }
        if let v = try? run("get «property Fmax» of «class Butn» 1 of \(t)").int32Value, v > 0 { w.pressureLevels = Int(v) }
        return w
    }

    /// Tek bir Wacom ayarını yazar ve geri okuyarak doğrular. `value`: AppleScript sabiti (ör. «constant ****Pc05», true, 20).
    func writeWacom(_ property: String, of target: String, value: String) throws {
        _ = try run("set «property \(property)» of \(target) to \(value)")
    }

    func setTipFeel(_ code: String) throws { try writeWacom("Psen", of: "«class Butn» 1 of \(Self.tran)", value: "«constant ****\(code)»") }
    func setPenMode(_ code: String) throws { try writeWacom("Pmde", of: Self.tran, value: "«constant ****\(code)»") }
    func setDoubleClickAssist(_ on: Bool, distance: Int) throws {
        try writeWacom("Cass", of: Self.tran, value: on ? "true" : "false")
        try writeWacom("Dcad", of: Self.tran, value: "\(max(0, min(distance, 60)))")
    }
    func setTilt(_ v: Int) throws { try writeWacom("Tsen", of: Self.tran, value: "\(max(0, v))") }
    func setAssistTime(_ ms: Int) throws { try writeWacom("Dctm", of: Self.tran, value: "\(max(100, min(ms, 2000)))") }
    /// Tık eşiği ve en yüksek basınç (ucun basınç aralığı). Sürücü 2'nin altını 3'e yuvarlıyor (ölçüldü).
    func setPressureRange(click: Int, max mx: Int) throws {
        try writeWacom("Cprs", of: "«class Butn» 1 of \(Self.tran)", value: "\(click)")
        try writeWacom("Frng", of: "«class Butn» 1 of \(Self.tran)", value: "\(mx)")
    }
    /// Yalnız tablet alanını (ekran eşlemesine dokunmadan) tüm profil/kalem çiftlerine yazar.
    func setTabletArea(_ r: MapRect) throws {
        for t in try penTargets() { try writeTabletMap(r, tcap: t.tcap, tran: t.tran) }
    }
    func setOrientation(_ code: String) throws { try writeWacom("Oren", of: "«class Tblt» 1", value: "«constant ****\(code)»") }
    func setPenButton(_ index: Int, function code: String) throws {
        try writeWacom("Bfcn", of: "«class Butn» \(index) of \(Self.tran)", value: "«constant ****\(code)»")
        let got = fourCC(try run("get «property Bfcn» of «class Butn» \(index) of \(Self.tran)"))
        if got != code { throw BridgeError.unexpected("düğme işlevi \(code) yazılamadı (okunan \(got))") }
    }

    // MARK: Tablet alanı (Tmap)

    /// Tablet yüzeyinin sayım birimindeki boyutu (Xdim/Ydim + 1; ör. 52600 × 29600).
    func tabletSize() throws -> (width: Int, height: Int) {
        let w = Int(try run("get «property Xdim» of «class Tblt» 1").int32Value)
        let h = Int(try run("get «property Ydim» of «class Tblt» 1").int32Value)
        guard w > 0, h > 0 else { throw BridgeError.unexpected("tablet boyutu \(w)×\(h)") }
        return (w + 1, h + 1)
    }

    /// Tmap ham `lrct` verisi olarak döner (üst, sol, alt, sağ; küçük-uçlu Int32).
    func readTabletMap(tcap: Int = 1, tran: Int = 1) throws -> MapRect {
        let d = try run("get «property Tmap» of «class Tran» \(tran) of «class Tcap» \(tcap) of «class Tblt» 1")
        if let r = AreaMath.decodeLRCT(d.data) { return MapRect(r) }
        if d.numberOfItems == 4 {
            let v = (1...4).map { Int(d.atIndex($0)?.int32Value ?? 0) }
            return MapRect(left: v[0], top: v[1], right: v[2], bottom: v[3])
        }
        throw BridgeError.unexpected("Tmap: \(d.description)")
    }

    /// Liste biçimi {sol, üst, sağ, alt} (Smap ile aynı); geri okunarak doğrulanır. Tmap'te 1 piksellik kayma yok.
    func writeTabletMap(_ r: MapRect, tcap: Int, tran: Int) throws {
        _ = try run("set «property Tmap» of «class Tran» \(tran) of «class Tcap» \(tcap) of «class Tblt» 1 to {\(r.left), \(r.top), \(r.right), \(r.bottom)}")
        let got = try readTabletMap(tcap: tcap, tran: tran)
        if got != r { throw BridgeError.verifyFailed(expected: r, got: got) }
    }

    /// Ekran ve (verilirse) tablet alanını tüm profil/kalem çiftlerine yazar. Sonuç ana kuyruğa döner.
    func applyMap(screen: MapRect, tablet: MapRect?, completion: @escaping (Result<Int, Error>) -> Void) {
        queue.async {
            do {
                let targets = try self.penTargets()
                for t in targets {
                    try self.writeScreenMap(screen, tcap: t.tcap, tran: t.tran)
                    if let tablet { try self.writeTabletMap(tablet, tcap: t.tcap, tran: t.tran) }
                }
                DispatchQueue.main.async { completion(.success(targets.count)) }
            } catch { DispatchQueue.main.async { completion(.failure(error)) } }
        }
    }

    /// Tüm profil/kalem çiftlerine aynı ekran alanını yazar. Sonuç ana kuyruğa döner.
    func applyScreenMap(_ r: MapRect, completion: @escaping (Result<Int, Error>) -> Void) {
        queue.async {
            do {
                let targets = try self.penTargets()
                for t in targets { try self.writeScreenMap(r, tcap: t.tcap, tran: t.tran) }
                DispatchQueue.main.async { completion(.success(targets.count)) }
            } catch { DispatchQueue.main.async { completion(.failure(error)) } }
        }
    }

    func async<T>(_ work: @escaping () throws -> T, completion: @escaping (Result<T, Error>) -> Void) {
        queue.async {
            let r = Result { try work() }
            DispatchQueue.main.async { completion(r) }
        }
    }
}

/// Ekran haritalama hedefleri (CG global koordinatları: sol-üst köşe orijin, Wacom Smap ile aynı uzay).
enum MapTarget: Equatable, Identifiable {
    case allDisplays
    case display(CGDirectDisplayID, String)
    /// Belirli bir anda yakalanmış dikdörtgen (aktif pencere, seçili bölge, hassas mod).
    case fixed(id: String, title: String, CGRect)

    var id: String {
        switch self { case .allDisplays: return "all"; case .display(let d, _): return "d\(d)"; case .fixed(let i, _, _): return i }
    }
    var title: String {
        switch self { case .allDisplays: return "Tüm ekranlar"; case .display(_, let n): return n; case .fixed(_, let t, _): return t }
    }
    var rect: CGRect {
        switch self {
        case .fixed(_, _, let r):
            return r
        case .allDisplays:
            return MapTarget.displays().reduce(CGRect.null) { $0.union(CGDisplayBounds($1.0)) }
        case .display(let d, _):
            return CGDisplayBounds(d)
        }
    }

    static func displays() -> [(CGDirectDisplayID, String)] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16); var n: UInt32 = 0
        CGGetActiveDisplayList(16, &ids, &n)
        return ids.prefix(Int(n)).map { id in
            let name = NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id }?.localizedName ?? "Ekran \(id)"
            return (id, name)
        }
    }

    /// Ön plandaki uygulamanın en öndeki normal penceresi (CG global koordinatı). Ekran kaydı izni gerektirmez.
    static func activeWindow(pid: pid_t, appName: String) -> MapTarget? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        for w in list {
            guard (w[kCGWindowOwnerPID as String] as? Int).map(pid_t.init) == pid,
                  (w[kCGWindowLayer as String] as? Int) == 0,
                  let b = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: b), r.width >= 100, r.height >= 100 else { continue }
            return .fixed(id: "window", title: "\(appName) penceresi", r.integral)
        }
        return nil
    }

    static func all() -> [MapTarget] {
        let d = displays()
        return [.allDisplays] + d.map { .display($0.0, $0.1) }
    }
}
