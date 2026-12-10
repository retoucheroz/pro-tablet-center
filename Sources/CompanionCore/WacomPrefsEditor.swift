import Foundation

/// Wacom'un `com.wacom.wacomtablet.prefs` dosyasında ExpressKey ve kadran atamalarını değiştirir.
/// Gözlem (2026-12-02, sürücü 6.4.15-2): dosya `.nodePreserveAll` ile okunup başlıkla geri yazılınca bayt bayt aynı kalıyor;
/// sürücü kapalıyken yapılan değişiklik yeniden başlatınca yükleniyor (çift tıklama mesafesiyle doğrulandı).
public enum WacomPrefsEditor {
    /// Tuşun Wacom'daki görevi.
    public enum ButtonAssignment: Equatable, Sendable {
        case keystroke(KeyChord, name: String)
        /// Wacom işlevi: 31 ekran değiştir, 40 radyal menü, 61 ayarlar paneli, 104 ayar değiştir, 108 kadran modu, 0 kapalı.
        case function(Int)
        /// Klavye değiştirici (9): basılı kaldıkça tutulan değiştiriciler / tık (Wacom dizgesi, ör. "&shift;&spacem;")
        case modifier(String)
        /// Ekran paneli (61): radyal menü, ızgara panel ya da kalem hareketi
        case panel(name: String, nameID: Int?)

        /// Dosyadaki tuştan
        public init(button b: WacomPrefs.Button) {
            if let c = b.chord { self = .keystroke(c, name: b.shortcutName ?? c.displayName) }
            else if b.function == 9 { self = .modifier(b.modifier ?? "") }
            else if b.function == 61, let p = b.panel { self = .panel(name: p, nameID: nil) }
            else { self = .function(b.function) }
        }

        /// Wacom işlev kodu
        public var code: Int {
            switch self {
            case .keystroke: return 8
            case .function(let f): return f
            case .modifier: return 9
            case .panel: return 61
            }
        }
    }

    /// Kadran modu: kısayol çifti ya da Wacom işlevi (44 kaydır/yakınlaştır, 51 döndür, 47 atla).
    public enum DialAssignment: Equatable, Sendable {
        case keystrokes(decrease: KeyChord, increase: KeyChord, name: String)
        case function(Int)
    }

    public enum Edit: Equatable, Sendable {
        /// `bundleID` nil = tüm uygulamalar
        case button(bundleID: String?, name: String, ButtonAssignment)
        case dial(bundleID: String?, dial: String, mode: Int, DialAssignment)
        /// Kalem tuşu (`slot`: TransducerTipButtonSettings / Upper / Lower / Third).
        case penButton(bundleID: String?, slot: String, ButtonAssignment)
        /// Tek bir değer. `path` bağlanma noktasına göre; son öğe yoksa `type` ile oluşturulur.
        case value(anchor: Anchor, bundleID: String?, path: [String], value: String, type: String)
        /// Uygulamaya özel Wacom profili: "Tüm uygulamalar" ayarlarının kopyasıyla başlar (Wacom Center'daki gibi).
        case addApp(bundleID: String, name: String, path: String)
        /// Uygulama profilini ve ona ait tuş/kalem/radyal menü ayarlarını siler.
        case removeApp(bundleID: String)
        /// Wacom Center'daki "Disable all ExpressKeys" ile aynı (2026-12-03 ölçümü): tüm profillerde tüm ExpressKey'ler
        /// ve kadran modları 0 (kapalı) olur, kısayollar silinir, tuş göstergesi kapanır.
        case disableAllExpressKeys
    }

    /// Uygulama profili olan diziler (ApplicationAssociated ile bağlı).
    static let appArrays = ["TabletControlContainerArray", "TabletPopupMenuArray", "TabletTransducerArray"]

    /// Değerin bulunduğu yer.
    public enum Anchor: String, Equatable, Sendable {
        /// Dosyanın kökü (genel ayarlar)
        case root
        /// Tablet (TabletArray'in ilk öğesi)
        case tablet
        /// Profilin kalem(ler)i (TabletTransducerArray; profildeki tüm kalemlere yazılır)
        case transducer
        /// Profilin tuş/kadran kapsayıcısı (TabletControlContainerArray)
        case container
        /// Profildeki kalemin eşleme alanları (MappingGroupArray › kalemin MappingSet'i › her ScreenArea).
        /// Wacom Center fare hızı/ivmesi/yüksekliğini tam bu alanlara yazar (2026-12-02 ölçümü).
        case penScreenAreas
        /// Tüm profillerdeki kalem kayıtları (ör. kalem adı)
        case allTransducers
    }

    public enum EditError: LocalizedError {
        case parse, containerMissing(String), elementMissing(String), unencodable(String), appExists(String)
        public var errorDescription: String? {
            switch self {
            case .parse: return "Wacom ayar dosyası okunamadı"
            case .containerMissing(let b): return "Wacom'da \(b) için ayrı profil yok; önce Wacom profilini oluşturun"
            case .appExists(let b): return "Wacom'da \(b) için zaten profil var"
            case .elementMissing(let e): return "Wacom ayarlarında \(e) bulunamadı"
            case .unencodable(let k): return "\(k) kısayolu Wacom biçimine çevrilemedi"
            }
        }
    }

    /// `repair`: anında eklenmiş uygulamaların bundle kimlikleri; tuş kaydı yoksa "Tüm uygulamalar"dan kopyalanır.
    public static func apply(_ edits: [Edit], to data: Data, repair: Set<String> = []) throws -> Data {
        let doc: XMLDocument
        do { doc = try XMLDocument(data: data, options: .nodePreserveAll) } catch { throw EditError.parse }
        guard let root = doc.rootElement() else { throw EditError.parse }
        if !edits.isEmpty, !repair.isEmpty { repairAppContainers(root, bundles: repair) }
        for e in edits {
            switch e {
            // Aynı tablet USB ve Bluetooth ile ayrı kayıtlarda tutulur (ör. PTK-670 = 03F7 ve 03F8): değişiklik, öğeye sahip
            // tüm tablet kayıtlarına yazılır; hiçbirinde yoksa hata.
            case .button(let b, let name, let a):
                let btns = try containers(root, bundleID: b).compactMap { c in
                    (c.elements(forName: "TabletControlsButtonsArray").first?.elements(forName: "ArrayElement") ?? [])
                        .first(where: { $0.elements(forName: "ButtonName").first?.stringValue == name })
                }
                guard !btns.isEmpty else { throw EditError.elementMissing(name) }
                for btn in btns { try setButton(btn, a) }
            case .dial(let b, let dial, let mode, let a):
                let ms = try containers(root, bundleID: b).compactMap { c in
                    c.elements(forName: "TouchRings").first?.elements(forName: dial).first?
                        .elements(forName: "TouchStripModes").first?.elements(forName: "mode\(mode)").first
                }
                guard !ms.isEmpty else { throw EditError.elementMissing("\(dial) mod \(mode)") }
                for m in ms { try setDial(m, a) }
            case .penButton(let b, let slot, let a):
                let btns = try transducers(root, bundleID: b).compactMap { $0.elements(forName: slot).first }
                guard !btns.isEmpty else { throw EditError.elementMissing(slot) }
                for btn in btns { try setButton(btn, a) }
            case .value(let anchor, let b, let path, let value, let type):
                let bases: [XMLElement]
                switch anchor {
                case .root: bases = [root]
                case .tablet:
                    bases = tablets(root)
                    guard !bases.isEmpty else { throw EditError.elementMissing("TabletArray") }
                case .transducer: bases = try transducers(root, bundleID: b)
                case .container: bases = try containers(root, bundleID: b)
                case .penScreenAreas: bases = try penScreenAreas(root, bundleID: b)
                case .allTransducers:
                    bases = tablets(root).flatMap { $0.elements(forName: "TabletTransducerArray").first?.elements(forName: "ArrayElement") ?? [] }
                    guard !bases.isEmpty else { throw EditError.elementMissing("TabletTransducerArray") }
                }
                guard let leaf = path.last else { throw EditError.elementMissing("(boş yol)") }
                var written = 0
                for base in bases {
                    var e: XMLElement? = base
                    for name in path.dropLast() { e = e?.elements(forName: name).first }
                    guard let parent = e else { continue }   // bu tablet kaydında yok (ör. Bluetooth kaydında kalem ayarı)
                    set(child(parent, leaf, type: type), text: value); written += 1
                }
                guard written > 0 else { throw EditError.elementMissing(path.joined(separator: "/")) }
            case .addApp(let bundle, let name, let path):
                try addApp(root, bundleID: bundle, name: name, path: path)
            case .removeApp(let bundle):
                try removeApp(root, bundleID: bundle)
            case .disableAllExpressKeys:
                guard !tablets(root).isEmpty else { throw EditError.elementMissing("TabletArray") }
                for tablet in tablets(root) {
                for c in tablet.elements(forName: "TabletControlContainerArray").first?.elements(forName: "ArrayElement") ?? [] {
                    for b in c.elements(forName: "TabletControlsButtonsArray").first?.elements(forName: "ArrayElement") ?? [] {
                        try setButton(b, .function(0)); remove(b, "Panel")
                    }
                    for dial in c.elements(forName: "TouchRings").first?.children?.compactMap({ $0 as? XMLElement }) ?? [] {
                        for m in dial.elements(forName: "TouchStripModes").first?.children?.compactMap({ $0 as? XMLElement }) ?? [] {
                            try setDial(m, .function(0))
                        }
                    }
                }
                set(child(tablet, "ExpressKeysShowButtonHUD", type: "bool"), text: "false")
                }
            }
        }
        let out = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n" + root.xmlString(options: .nodePreserveAll) + "\n"
        return Data(out.utf8)
    }

    // MARK: Kapsayıcı

    /// Dosyadaki tüm tablet kayıtları (aynı cihazın USB ve Bluetooth kayıtları dahil).
    static func tablets(_ root: XMLElement) -> [XMLElement] {
        root.elements(forName: "TabletArray").first?.elements(forName: "ArrayElement") ?? []
    }

    /// Profilin tuş/kadran kapsayıcıları (her tablet kaydında bir tane olabilir).
    static func containers(_ root: XMLElement, bundleID: String?) throws -> [XMLElement] {
        let index = try appIndex(root, bundleID: bundleID)
        let all = tablets(root).flatMap { $0.elements(forName: "TabletControlContainerArray").first?.elements(forName: "ArrayElement") ?? [] }
            .filter { Int($0.elements(forName: "ApplicationAssociated").first?.stringValue ?? "") == index }
        guard !all.isEmpty else { throw EditError.containerMissing(bundleID ?? "tüm uygulamalar") }
        return all
    }

    // MARK: Uygulama profilleri

    static func applicationMap(_ root: XMLElement) throws -> XMLElement {
        guard let m = root.elements(forName: "OSInterface").first?.elements(forName: "ApplicationMap").first
            ?? (try? root.nodes(forXPath: ".//ApplicationMap"))?.first as? XMLElement else { throw EditError.elementMissing("ApplicationMap") }
        return m
    }

    static func appEntries(_ map: XMLElement) -> [(index: Int, element: XMLElement)] {
        (map.children ?? []).compactMap { $0 as? XMLElement }.compactMap { e in
            guard let n = e.name, n.hasPrefix("AppID"), let i = Int(n.dropFirst(5)) else { return nil }
            return (i, e)
        }
    }

    /// Kopyalanmış bir kardeşi `e`'nin son öğe çocuğundan sonra ekler.
    /// `.nodePreserveAll` kopyası kendi önündeki girintiyi taşıdığı için ayrıca girinti eklenmez.
    static func append(_ c: XMLElement, to e: XMLElement) {
        let last = (e.children ?? []).compactMap { $0 as? XMLElement }.last
        e.insertChild(c, at: last.map { $0.index + 1 } ?? e.childCount)
    }

    static func removeAll(named name: String, in e: XMLElement) {
        for c in (e.children ?? []).compactMap({ $0 as? XMLElement }) {
            if c.name == name { e.removeChild(at: c.index) } else { removeAll(named: name, in: c) }
        }
    }

    static func addApp(_ root: XMLElement, bundleID: String, name: String, path: String) throws {
        let map = try applicationMap(root)
        // Anında silinen profilin sürücünün dosyaya geri yazdığı sahipsiz kayıtları, yeni profil aynı numarayı almadan önce temizlenir
        removeOrphans(root, map: map)
        let entries = appEntries(map)
        if let hit = entries.first(where: { $0.element.elements(forName: "ApplicationSecondaryId").first?.stringValue == bundleID }) {
            guard hit.element.elements(forName: "ApplicationRemoved").first?.stringValue == "true" else { throw EditError.appExists(name) }
            set(child(hit.element, "ApplicationRemoved", type: "bool"), text: "false")
            return
        }
        guard let all = entries.first(where: { $0.index == 0 })?.element, !tablets(root).isEmpty else {
            throw EditError.elementMissing("Tüm uygulamalar profili")
        }
        // Sürücü yeni uygulamaya en küçük boş numarayı veriyor (2026-12-09 ölçümü): anında eklenen profille dosya aynı numarayı kullansın
        let used = Set(entries.map(\.index))
        let n = (1...).first { !used.contains($0) }!
        // Uygulama kaydı: AppID0'ın kopyası, alanları değiştirilmiş
        let entry = all.copy() as! XMLElement
        entry.name = "AppID\(n)"
        set(child(entry, "ApplicationLongName", type: "string"), text: path)
        set(child(entry, "ApplicationName", type: "string"), text: name)
        set(child(entry, "ApplicationRemoved", type: "bool"), text: "false")
        set(child(entry, "ApplicationSecondaryId", type: "string"), text: bundleID)
        set(child(entry, "ApplicationSeen", type: "bool"), text: "false")
        // Her dizide "Tüm uygulamalar" öğesinin kopyası
        // (Bir tablet kaydında bir dizi ya da "Tüm uygulamalar" öğesi yoksa o kayıtta atlanır; ör. Bluetooth kaydında kalem yok.)
        var clones: [(XMLElement, XMLElement)] = []
        for tablet in tablets(root) {
            for arrName in appArrays {
                guard let arr = tablet.elements(forName: arrName).first,
                      let base = arr.elements(forName: "ArrayElement").first(where: { $0.elements(forName: "ApplicationAssociated").first?.stringValue == "0" }) else { continue }
                let c = base.copy() as! XMLElement
                set(child(c, "ApplicationAssociated", type: "integer"), text: "\(n)")
                removeAll(named: "Usage", in: c)   // kullanım sayaçları yeni profile taşınmaz
                clones.append((c, arr))
            }
        }
        guard clones.contains(where: { $0.1.name == "TabletControlContainerArray" }) else { throw EditError.elementMissing("TabletControlContainerArray") }
        append(entry, to: map)
        for (c, arr) in clones { append(c, to: arr) }
    }

    static func removeApp(_ root: XMLElement, bundleID: String) throws {
        let map = try applicationMap(root)
        let hit = appEntries(map).first(where: { $0.element.elements(forName: "ApplicationSecondaryId").first?.stringValue == bundleID })
        if let hit, hit.index == 0 { throw EditError.containerMissing(bundleID) }
        if let hit { map.removeChild(at: hit.element.index) }
        // Uygulamaya bağlı kayıtlar + listede karşılığı kalmayan sahipsiz kayıtlar silinir. Neden: sürücü, anında silmeden
        // (Destroy) hemen sonra belleğini dosyaya yazıyor; uygulama listeden çıkmış ama tablet kayıtları kalmış olabiliyor
        // (2026-12-09 ölçümü). Bu kayıtlar sonradan aynı numarayı alan yeni bir profile bağlanırdı.
        // Zaten yoksa hata değil (sürücü kendi belleğini önce yazmış olabilir): silme tekrarlanabilir
        removeOrphans(root, map: map)
    }

    /// Listede olup hiçbir tablette tuş kaydı olmayan uygulamalara "Tüm uygulamalar" kayıtlarının kopyası eklenir.
    /// Neden: profil anında eklenince (Create) sürücü yalnız uygulama kaydını tutuyor; belleğini dosyaya yazarsa
    /// uygulama profilsiz kalır ve o uygulamanın tuşları düzenlenemez (2026-12-09 ölçümü).
    static func repairAppContainers(_ root: XMLElement, bundles: Set<String>) {
        guard let map = try? applicationMap(root) else { return }
        let ts = tablets(root)
        for (index, e) in appEntries(map) where index != 0 && e.elements(forName: "ApplicationRemoved").first?.stringValue != "true"
            && bundles.contains(e.elements(forName: "ApplicationSecondaryId").first?.stringValue ?? "") {
            let has = ts.contains { t in
                (t.elements(forName: "TabletControlContainerArray").first?.elements(forName: "ArrayElement") ?? [])
                    .contains { $0.elements(forName: "ApplicationAssociated").first?.stringValue == "\(index)" }
            }
            guard !has else { continue }
            for t in ts {
                for arrName in appArrays {
                    guard let arr = t.elements(forName: arrName).first,
                          let base = arr.elements(forName: "ArrayElement").first(where: { $0.elements(forName: "ApplicationAssociated").first?.stringValue == "0" }) else { continue }
                    let c = base.copy() as! XMLElement
                    set(child(c, "ApplicationAssociated", type: "integer"), text: "\(index)")
                    removeAll(named: "Usage", in: c)
                    append(c, to: arr)
                }
            }
        }
    }

    /// Uygulama listesinde karşılığı olmayan (sahipsiz) profil kayıtlarını siler; silinen sayı.
    @discardableResult
    static func removeOrphans(_ root: XMLElement, map: XMLElement) -> Int {
        let live = Set(appEntries(map).map(\.index))
        var n = 0
        for tablet in tablets(root) {
            for arrName in appArrays {
                guard let arr = tablet.elements(forName: arrName).first else { continue }
                for e in arr.elements(forName: "ArrayElement").reversed() {
                    guard let a = Int(e.elements(forName: "ApplicationAssociated").first?.stringValue ?? ""), a != 0, !live.contains(a) else { continue }
                    arr.removeChild(at: e.index); n += 1
                }
            }
        }
        return n
    }

    /// Kalemin (TransducerID Type + TypeIndicator eşleşen) MappingSet'lerindeki tüm ScreenArea öğeleri.
    static func penScreenAreas(_ root: XMLElement, bundleID: String?) throws -> [XMLElement] {
        let index = try appIndex(root, bundleID: bundleID)
        let pens = try transducers(root, bundleID: bundleID)
        func ids(_ e: XMLElement?) -> (String?, String?) {
            let t = e?.elements(forName: "TransducerID").first
            return (t?.elements(forName: "Type").first?.stringValue, t?.elements(forName: "TypeIndicator").first?.stringValue)
        }
        let penIDs = pens.map { ids($0) }.filter { $0.0 != nil }
        let groups = tablets(root).flatMap { $0.elements(forName: "ContextManager").first?.elements(forName: "MappingGroupArray").first?
            .elements(forName: "ArrayElement") ?? [] }
            .filter { Int($0.elements(forName: "ApplicationID").first?.stringValue ?? "") == index }
        guard !groups.isEmpty else { throw EditError.elementMissing("eşleme grubu") }
        let sets = groups.flatMap { $0.elements(forName: "MappingSetArray").first?.elements(forName: "ArrayElement") ?? [] }.filter { s in
            let i = ids(s); return penIDs.contains { $0.0 == i.0 && $0.1 == i.1 }
        }
        let areas = sets.flatMap { ($0.elements(forName: "InputScreenAreaArray").first?.elements(forName: "ArrayElement") ?? [])
            .compactMap { $0.elements(forName: "ScreenArea").first } }
        guard !areas.isEmpty else { throw EditError.elementMissing("kalemin eşleme alanı") }
        return areas
    }

    /// Profilin sürücüdeki uygulama kimliği (dosyadaki `AppIDn`; nil = tüm uygulamalar = 0). Profil yoksa nil.
    public static func appID(bundleID: String?, in data: Data) -> Int? {
        guard bundleID != nil else { return 0 }
        guard let root = (try? XMLDocument(data: data, options: []))?.rootElement() else { return nil }
        return try? appIndex(root, bundleID: bundleID)
    }

    static func appIndex(_ root: XMLElement, bundleID: String?) throws -> Int {
        guard let b = bundleID, b != "*" else { return 0 }
        let map = (try? root.nodes(forXPath: ".//ApplicationMap"))?.first as? XMLElement
        let hit = map?.children?.compactMap { $0 as? XMLElement }.first { $0.elements(forName: "ApplicationSecondaryId").first?.stringValue == b }
        guard let n = hit?.name, n.hasPrefix("AppID"), let i = Int(n.dropFirst(5)) else { throw EditError.containerMissing(b) }
        return i
    }

    static func transducers(_ root: XMLElement, bundleID: String?) throws -> [XMLElement] {
        let index = try appIndex(root, bundleID: bundleID)
        let all = tablets(root).flatMap { $0.elements(forName: "TabletTransducerArray").first?.elements(forName: "ArrayElement") ?? [] }
            .filter { Int($0.elements(forName: "ApplicationAssociated").first?.stringValue ?? "") == index }
        guard !all.isEmpty else { throw EditError.containerMissing(bundleID ?? "tüm uygulamalar") }
        return all
    }

    // MARK: Alan yazma (Wacom'un kendi biçimiyle: anahtar sırası alfabetik, kısayollar CDATA, boş değer <x/>)

    static func child(_ e: XMLElement, _ name: String, type: String) -> XMLElement {
        if let c = e.elements(forName: name).first { return c }
        // Ayrıştırılmış parça: .nodePreserveAll çıktısında Wacom'un çift tırnak biçimini korur
        guard let c = (try? XMLDocument(xmlString: "<\(name) type=\"\(type)\"/>", options: .nodePreserveAll))?.rootElement() else {
            let c = XMLElement(name: name); e.addChild(c); return c
        }
        c.detach()
        // Girinti: Wacom her düzeyde 2 boşluk kullanır (kök öğe düzey 1)
        let indent = XMLNode.text(withStringValue: "\n" + String(repeating: "  ", count: e.level)) as! XMLNode
        // Alfabetik konuma ekle (Wacom'un yazdığı sıra)
        let kids = e.children?.compactMap { $0 as? XMLElement } ?? []
        if let after = kids.first(where: { ($0.name ?? "") > name }) {
            let at = after.index
            e.insertChild(c, at: at)
            e.insertChild(indent, at: at)
        } else {
            e.addChild(indent); e.addChild(c)
        }
        return c
    }

    static func set(_ e: XMLElement, text: String) {
        e.setChildren(text.isEmpty ? nil : [XMLNode.text(withStringValue: text) as! XMLNode])
    }

    static func set(_ e: XMLElement, cdata: String) {
        guard !cdata.isEmpty else { e.setChildren(nil); return }
        let n = XMLNode(kind: .text, options: .nodeIsCDATA)
        n.stringValue = cdata
        e.setChildren([n])
    }

    static func remove(_ e: XMLElement, _ name: String) {
        for c in e.elements(forName: name) { e.removeChild(at: c.index) }
    }

    static func setButton(_ b: XMLElement, _ a: ButtonAssignment) throws {
        switch a {
        case .keystroke(let chord, let name):
            guard let ks = WacomKeystroke.encode(chord) else { throw EditError.unencodable(chord.displayName) }
            set(child(b, "ButtonFunction", type: "integer"), text: "8")
            set(child(b, "ButtonKeystrokeShortcutName", type: "string"), text: name)
            set(child(b, "Keystroke", type: "kestring"), cdata: ks)
            remove(b, "Modifier")
        case .function(let f):
            set(child(b, "ButtonFunction", type: "integer"), text: "\(f)")
            remove(b, "Keystroke"); remove(b, "ButtonKeystrokeShortcutName"); remove(b, "Modifier"); remove(b, "PSGKeystrokeNameID")
            remove(b, "Panel"); remove(b, "PSGPanelNameID")
            if let panel = WacomFunctions.function(f)?.panel { set(child(b, "Panel", type: "string"), text: panel) }
        case .modifier(let m):
            set(child(b, "ButtonFunction", type: "integer"), text: "9")
            remove(b, "Keystroke"); remove(b, "ButtonKeystrokeShortcutName"); remove(b, "PSGKeystrokeNameID")
            remove(b, "Panel"); remove(b, "PSGPanelNameID")
            set(child(b, "Modifier", type: "kestring"), cdata: m)
        case .panel(let name, let nameID):
            set(child(b, "ButtonFunction", type: "integer"), text: "61")
            remove(b, "Keystroke"); remove(b, "ButtonKeystrokeShortcutName"); remove(b, "Modifier"); remove(b, "PSGKeystrokeNameID")
            set(child(b, "Panel", type: "string"), text: name)
            remove(b, "PSGPanelNameID")
            if let id = nameID, id > 0 { set(child(b, "PSGPanelNameID", type: "integer"), text: "\(id)") }
        }
    }

    static func setDial(_ m: XMLElement, _ a: DialAssignment) throws {
        switch a {
        case .keystrokes(let dec, let inc, let name):
            guard let d = WacomKeystroke.encode(dec) else { throw EditError.unencodable(dec.displayName) }
            guard let i = WacomKeystroke.encode(inc) else { throw EditError.unencodable(inc.displayName) }
            set(child(m, "TouchStripFunction", type: "integer"), text: "8")
            set(child(m, "TouchStripKeystrokeDecrease", type: "kestring"), cdata: d)
            set(child(m, "TouchStripKeystrokeIncrease", type: "kestring"), cdata: i)
            set(child(m, "TouchStripKeystrokeName", type: "string"), text: name)
        case .function(let f):
            set(child(m, "TouchStripFunction", type: "integer"), text: "\(f)")
            set(child(m, "TouchStripKeystrokeDecrease", type: "kestring"), cdata: "")
            set(child(m, "TouchStripKeystrokeIncrease", type: "kestring"), cdata: "")
            set(child(m, "TouchStripKeystrokeName", type: "string"), text: "")
        }
    }
}

/// Wacom Center kaydırıcıları ↔ dosya değerleri (Wacom Center'da kaydırıp dosyayı okuyarak ölçüldü, 2026-12-02).
public enum WacomScales {
    /// Hassas mod: kademe 1 (İnce) … 7 (Çok ince) → FinePointScale. Ölçüm: 1→0.5, 5→2.0, 6→2.828, 7→4.0.
    public static func precisionScale(step: Double) -> Double { 0.5 * pow(2, (step - 1) / 2) }
    public static func precisionStep(scale: Double) -> Double { min(max(1 + 2 * log2(max(scale, 0.01) / 0.5), 1), 7) }
    /// Fare ivmesi: 0 Kapalı … 3 Yüksek → Ballistic (ters: 3 … 0). Ölçüm: Kapalı→3, Yüksek→0, (3. kademe)→1.
    public static func ballistic(level: Int) -> Int { 3 - min(max(level, 0), 3) }
    public static func accelerationLevel(ballistic: Int) -> Int { 3 - min(max(ballistic, 0), 3) }
    // Fare hızı ve yüksekliği: kaydırıcı değeri (1…9) aynen yazılır.
}

extension WacomKeystroke {
    /// KeyChord → Wacom dizgesi (ör. ⌘⇧X → "&command;&shift;x"). Bilinmeyen tuşta nil.
    public static func encode(_ c: KeyChord) -> String? {
        var s = ""
        let order: [(String, UInt64)] = [("command", 0x10_0000), ("shift", 0x02_0000), ("alt", 0x08_0000), ("control", 0x04_0000)]
        for (n, bit) in order where c.modifiers & bit != 0 { s += "&\(n);" }
        if let ch = chars.first(where: { $0.value == c.keyCode })?.key {
            if ch == "]" { s += "&rsqbracket;" } else { s.append(ch) }
            return s
        }
        let preferred = ["up", "down", "left", "right", "space", "return", "tab", "esc", "delete", "fwddelete", "home", "end", "pageup", "pagedown", "enter"]
        if let n = (preferred + named.keys.sorted()).first(where: { named[$0] == c.keyCode }) { return s + "&\(n);" }
        return nil
    }
}

extension WacomPrefs.Button {
    /// Bekleyen bir atama uygulanmış hali (etiket göstermek için; dosyaya yazmaz).
    public func applying(_ a: WacomPrefsEditor.ButtonAssignment) -> WacomPrefs.Button {
        switch a {
        case .keystroke(let c, let n):
            return .init(name: name, function: 8, keystroke: WacomKeystroke.encode(c), modifier: nil, shortcutName: n)
        case .function(let f):
            return .init(name: name, function: f, keystroke: nil, modifier: nil, shortcutName: nil, panel: WacomFunctions.function(f)?.panel)
        case .modifier(let m):
            return .init(name: name, function: 9, keystroke: nil, modifier: m, shortcutName: nil)
        case .panel(let p, _):
            return .init(name: name, function: 61, keystroke: nil, modifier: nil, shortcutName: nil, panel: p)
        }
    }
}
