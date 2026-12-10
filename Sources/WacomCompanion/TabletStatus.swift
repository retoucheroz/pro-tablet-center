import AppKit
import IOKit
import SwiftUI

/// Tabletin bağlantısı ve pili (macOS aygıt kaydından; izin gerekmez).
/// Wacom sürücüsü pil yüzdesini dışarıya açmıyor; Bluetooth'ta macOS'un bildirdiği `BatteryPercent` okunur,
/// kabloyla bağlıyken tablet şarj olur ve yüzde gösterilmez.
@MainActor
final class TabletStatus: ObservableObject {
    static let shared = TabletStatus()

    enum Link: Equatable { case usb, bluetooth, none }
    @Published private(set) var link: Link = .none
    @Published private(set) var battery: Int?

    private var timer: Timer?

    func start() {
        guard timer == nil else { return }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func refresh() {
        var usb = false, bt = false
        var pct: Int?
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOHIDDevice"), &it) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(it) }
        while case let s = IOIteratorNext(it), s != 0 {
            defer { IOObjectRelease(s) }
            func prop(_ k: String) -> Any? { IORegistryEntryCreateCFProperty(s, k as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
            let vendor = prop("VendorID") as? Int ?? 0
            let product = prop("Product") as? String ?? ""
            guard vendor == 0x056A || vendor == 0x0531 || product.localizedCaseInsensitiveContains("wacom") || product.localizedCaseInsensitiveContains("intuos") else { continue }
            let transport = (prop("Transport") as? String ?? "").lowercased()
            if transport.contains("usb") { usb = true }
            if transport.contains("bluetooth") || transport == "bt" { bt = true }
            if let b = prop("BatteryPercent") as? Int { pct = b }
        }
        link = usb ? .usb : bt ? .bluetooth : .none
        battery = usb ? nil : pct
    }

    var linkText: String {
        switch link {
        case .usb: return "Kabloyla bağlı · şarj oluyor"
        case .bluetooth: return battery.map { "Bluetooth · pil %\($0)" } ?? "Bluetooth"
        case .none: return "Bağlı değil"
        }
    }

    /// SF Symbol: pil seviyesi (kabloda şarj simgesi)
    var batterySymbol: String {
        if link == .usb { return "battery.100.bolt" }
        guard let b = battery else { return link == .none ? "battery.0" : "battery.50" }
        switch b {
        case ..<13: return "battery.0"
        case ..<38: return "battery.25"
        case ..<63: return "battery.50"
        case ..<88: return "battery.75"
        default: return "battery.100"
        }
    }
}

/// Tablet yönü: Wacom'un dört seçeneği (sürücüye hemen yazılır).
struct OrientationPicker: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var w = WacomSettingsModel.shared
    var vertical = false

    static let options: [(code: String, title: String, icon: String)] = [
        ("Land", "Yatay (tuşlar üstte)", "rectangle.topthird.inset.filled"),
        ("Port", "Dikey (tuşlar solda)", "rectangle.leadingthird.inset.filled"),
        ("Lflp", "Yatay ters (tuşlar altta, solak)", "rectangle.bottomthird.inset.filled"),
        ("Pflp", "Dikey ters (tuşlar sağda)", "rectangle.trailingthird.inset.filled"),
    ]

    var body: some View {
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 6))
        layout {
            ForEach(Self.options, id: \.code) { o in
                let on = w.s.orientation == o.code
                Button {
                    w.s.orientation = o.code; w.apply { try $0.setOrientation(o.code) }
                } label: {
                    Image(systemName: o.icon).font(.system(size: 15))
                        .frame(width: 30, height: 26)
                        .foregroundStyle(on ? Color.accentColor : Color.secondary)
                        .background(RoundedRectangle(cornerRadius: 6).fill(on ? Color.accentColor.opacity(0.18) : Color.clear))
                }
                .buttonStyle(.plain).help(L(o.title))
            }
        }
        .onAppear { w.load(model.bridge) }
    }
}

/// Kenar çubuğunda: pil / bağlantı ve tablet yönü (Wacom Center'ın yan şeridi gibi).
struct DeviceStatusStrip: View {
    @ObservedObject private var st = TabletStatus.shared
    /// Menü çubuğu panelinde yön seçici gösterilmez (ayarlar penceresinde var).
    var showOrientation = true
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: st.batterySymbol).foregroundStyle(st.battery.map { $0 < 15 } == true ? Color.red : Color.green)
                Image(systemName: st.link == .bluetooth ? "dot.radiowaves.left.and.right" : st.link == .usb ? "cable.connector" : "xmark.circle")
                    .foregroundStyle(.secondary)
                Text(L(st.linkText)).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            }
            if showOrientation {
                HStack(spacing: 6) {
                    Text("Yön").font(.caption).foregroundStyle(.secondary)
                    OrientationPicker()
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .onAppear { st.start() }
    }
}
