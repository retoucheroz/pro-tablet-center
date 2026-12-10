import AppKit
import CompanionCore
import IOKit
import IOKit.hid

/// Bağlı tablet ve son kullanılan kalem → gösterilecek 3D model.
///
/// Tablet: IORegistry'deki Wacom HID aygıtı (izin gerekmez), takılınca/çıkınca IOKit bildirimiyle yenilenir.
/// Kalem: yakınlık olayındaki sürücü araç kimliği (`EventPipeline.onToolProximity`).
/// Hata ayıklama: `--force-model <tablet>[,<kalem>]`, `--force-pen <kalem>` (bkz. `DeviceCatalog.forced`).
@MainActor
final class DeviceIdentity: ObservableObject {
    static let shared = DeviceIdentity()

    @Published private(set) var tablet: TabletSpec
    @Published private(set) var pen: PenSpec
    /// Modeli bağlı aygıttan değil komut satırından mı aldık (başlıkta Wacom'daki tablet adı yerine model adı)
    let forcedTablet: Bool
    /// Son görülen araç kimliği (tanılama için)
    @Published private(set) var lastToolID: Int?

    /// Sahneyi yeniden kurmak için anahtar: model değişince 3D görünüm baştan oluşur
    var key: String { tablet.id + "+" + pen.id }

    private let forced: (tablet: TabletSpec?, pen: PenSpec?)
    private var port: IONotificationPortRef?
    private var iterators: [io_iterator_t] = []
    private var rescan: DispatchWorkItem?

    private init() {
        forced = DeviceCatalog.forced(CommandLine.arguments)
        forcedTablet = forced.tablet != nil
        let t = forced.tablet ?? Self.detectTablet() ?? DeviceCatalog.defaultTablet
        tablet = t
        pen = forced.pen ?? DeviceCatalog.resolvePen(toolID: nil, tablet: t)
        Models3D.current = (tablet, pen)
        EventPipeline.onToolProximity = { tool in
            DispatchQueue.main.async { DeviceIdentity.shared.toolSeen(tool) }
        }
        watchHotplug()
    }

    /// Bağlı Wacom aygıtlarından tanınan ilk tablet (birden çok varsa bilinen modeli olan).
    static func detectTablet() -> TabletSpec? {
        let catalog = DriverSetupModel.shared.catalog
        let found = TabletDetector.connected()
        // Önce gerçek USB/Bluetooth kimliği tutan aygıt: sürücünün sanal aygıtı (ör. PID 0x8104) yalnız adla eşleşir,
        // adı "Intuos Pro M" olan 2017 tableti yanlışlıkla 2025 modeline çevirmesin.
        for t in found { if let s = DeviceCatalog.resolveTablet(productID: t.productID) { return s } }
        for t in found {
            let p = catalog?.product(vendorID: t.vendorID, productID: t.productID)
            if let s = DeviceCatalog.resolveTablet(productID: t.productID, model: p?.model, name: p?.name ?? t.name) { return s }
        }
        return nil
    }

    private func toolSeen(_ tool: Int) {
        lastToolID = tool
        guard forced.pen == nil else { return }
        let p = DeviceCatalog.resolvePen(toolID: tool, tablet: tablet)
        if p.id != pen.id { pen = p; Models3D.current = (tablet, pen) }
    }

    private func refresh() {
        guard forced.tablet == nil, let t = Self.detectTablet(), t.id != tablet.id else { return }
        tablet = t
        if forced.pen == nil { pen = DeviceCatalog.resolvePen(toolID: lastToolID, tablet: t) }
        Models3D.current = (tablet, pen)
    }

    /// Wacom HID aygıtı eklenince/çıkınca (IOKit bildirimi; izin gerektirmez). Bir tablet birkaç arayüz açar: kısa gecikmeyle tek tarama.
    private func watchHotplug() {
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        self.port = port
        IONotificationPortSetDispatchQueue(port, .main)
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        let cb: IOServiceMatchingCallback = { ctx, it in
            while case let s = IOIteratorNext(it), s != 0 { IOObjectRelease(s) }   // yeniden silahlanması için boşalt
            guard let ctx else { return }
            let me = Unmanaged<DeviceIdentity>.fromOpaque(ctx).takeUnretainedValue()
            MainActor.assumeIsolated { me.scheduleRescan() }
        }
        for type in [kIOFirstMatchNotification, kIOTerminatedNotification] {
            var it: io_iterator_t = 0
            guard IOServiceAddMatchingNotification(port, type, IOServiceMatching(kIOHIDDeviceKey), cb, ctx, &it) == KERN_SUCCESS else { continue }
            while case let s = IOIteratorNext(it), s != 0 { IOObjectRelease(s) }
            iterators.append(it)
        }
    }

    private func scheduleRescan() {
        rescan?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.refresh() }
        rescan = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: w)
    }
}
