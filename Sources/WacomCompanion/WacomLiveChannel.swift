import CompanionCore
import Foundation

/// Wacom sürücüsüne anında yazma (Wacom Center'ın kullandığı yerel mesaj kanalı; ayrıntı: `WacomWire`).
/// Sürücü yeniden başlamaz; değişiklik sürücünün belleğine işlenir. Kalıcılık için aynı düzenleme dosyaya da yazılır.
enum WacomLiveChannel {
    /// Tek istek; sürücü yoksa ya da yanıt gelmezse nil.
    static func send(_ cmd: WacomWire.Command, _ keys: [WacomWire.Key], _ value: WacomWire.Value? = nil) -> WacomWire.Reply? {
        guard let port = CFMessagePortCreateRemote(nil, WacomWire.portName as CFString) else { return nil }
        defer { CFMessagePortInvalidate(port) }
        var reply: Unmanaged<CFData>?
        let r = CFMessagePortSendRequest(port, WacomWire.messageID, WacomWire.packet(cmd, keys, value) as CFData,
                                         2, 2, CFRunLoopMode.defaultMode.rawValue, &reply)
        guard r == kCFMessagePortSuccess, let d = reply?.takeRetainedValue() as Data? else { return nil }
        return WacomWire.parse(d)
    }

    /// Denetimleri geçen her hedefe yazar ve işlev kodunu geri okur. En az bir hedef eksiksiz yazıldıysa true.
    /// Bir yazma başarısız olursa false döner; çağıran düzenlemeyi dosya + yeniden başlatma yoluna bırakır
    /// (sürücü dosyayı yeniden yüklediği için yarım kalan bellek değişikliği de düzelir).
    static func apply(_ targets: [WacomLiveMap.Target]) -> Bool {
        var wrote = 0
        for t in targets {
            let pass = t.checks.allSatisfy { c in
                guard let r = send(.get, c.keys), r.ok else { return false }
                return c.expect.map(r.matches) ?? true
            }
            guard pass else { continue }
            for w in t.writes {
                let r = send(.set, w.keys, w.value)
                // Bazı parametreler (ör. yan tuş modu) yazılsa da 0x210 döndürüyor: geri okuma tutarsa kabul edilir
                if let r, r.ok { continue }
                if let back = send(.get, w.keys), back.ok, back.matches(w.value) { continue }
                NSLog("Wacom anında yazma reddedildi %@ → durum %d", w.keys.description, Int(r?.status ?? 0xFFFF))
                return false
            }
            for w in t.writes {
                if case .string = w.value { continue }
                guard let r = send(.get, w.keys), r.ok, r.matches(w.value) else {
                    NSLog("Wacom anında yazma doğrulanamadı %@", w.keys.description)
                    return false
                }
            }
            wrote += 1
        }
        return wrote > 0
    }

    /// Uygulama profilini sürücüden siler (Wacom Center'ın "uygulamayı kaldır"ı gibi; sürücü yeniden başlamaz).
    /// Kayıt bundle kimliğiyle (ve biliniyorsa uygulama kimliğiyle) bulunur; silmeden önce ve sonra sayı denetlenir.
    static func removeApp(bundleID: String, appID: Int?) -> Bool {
        typealias L = WacomWire.AppList
        guard let n = send(.get, L.count)?.int, n > 0 else { return false }
        var found: [UInt32] = []
        for i in 1..<n {
            guard send(.get, L.attribute(i, L.bundle))?.string == bundleID else { continue }
            if let appID, let id = send(.get, L.attribute(i, L.appID))?.int, Int(id) != appID { continue }
            found.append(i)
        }
        if found.isEmpty { return true }   // sürücüde zaten yok (ör. dosyada kalmış kayıt): yalnız dosyadan silinir
        guard found.count == 1, let i = found.first else { return false }   // belirsizse dokunma: dosya yolu
        guard let r = send(.destroy, L.entry(i)), r.ok else {
            NSLog("Wacom uygulama silme reddedildi %@ → durum %d", bundleID, Int(send(.get, L.count)?.status ?? 0xFFFF))
            return false
        }
        guard send(.get, L.count)?.int == n - 1 else { NSLog("Wacom uygulama silme doğrulanamadı %@", bundleID); return false }
        for j in 1..<(n - 1) where send(.get, L.attribute(j, L.bundle))?.string == bundleID { return false }
        return true
    }

    /// Uygulama profilini sürücüye ekler (Wacom Center'ın "uygulama ekle"si gibi; sürücü yeniden başlamaz).
    /// Sürücü yalnız uygulama kaydını oluşturur; tuş kayıtları dosyaya yazılır (sürücü onları sonraki yüklemede okur,
    /// o zamana kadar uygulama "Tüm uygulamalar" ayarlarıyla çalışır; yeni profil zaten onun kopyası).
    static func addApp(bundleID: String, name: String, path: String) -> Bool {
        typealias L = WacomWire.AppList
        guard let n = send(.get, L.count)?.int else { return false }
        for i in 0..<n where send(.get, L.attribute(i, L.bundle))?.string == bundleID { return true }   // zaten var
        guard let r = send(.create, L.create), r.ok, let i = r.int, i == n else {
            NSLog("Wacom uygulama ekleme reddedildi %@", bundleID); return false
        }
        let writes: [(UInt16, String)] = [(L.bundle, bundleID), (L.path, path), (L.name, name)]
        for (p, v) in writes where !v.isEmpty {
            guard let w = send(.set, L.attribute(i, p), .string(v)), w.ok else {
                _ = send(.destroy, L.entry(i))   // yarım kayıt kalmasın
                NSLog("Wacom uygulama ekleme yazılamadı %@", bundleID); return false
            }
        }
        guard send(.get, L.attribute(i, L.bundle))?.string == bundleID else { _ = send(.destroy, L.entry(i)); return false }
        return true
    }

    /// Bir uygulama profilindeki kalem düğmesinin sürücüdeki görevi (yoksa nil). Kalem kaydı olmayan uygulamada sürücü
    /// "Tüm uygulamalar"a düştüğü için kaydın uygulama kimliği denetlenir.
    static func penButton(appID: Int, slot: String) -> WacomPrefs.Button? {
        for r in WacomLiveMap.penButtonReads(appID: appID, slot: slot) {
            guard let c = send(.get, r.check), c.ok, c.int == UInt32(appID),
                  let f = send(.get, r.function)?.int else { continue }
            func str(_ k: [WacomWire.Key]) -> String? { send(.get, k)?.string.flatMap { $0.isEmpty ? nil : $0 } }
            let name = slot.replacingOccurrences(of: "Transducer", with: "").replacingOccurrences(of: "ButtonSettings", with: "")
            return WacomPrefs.Button(name: name, function: Int(f), keystroke: str(r.keystroke), modifier: nil,
                                     shortcutName: str(r.name), panel: str(r.panel))
        }
        return nil
    }
}
