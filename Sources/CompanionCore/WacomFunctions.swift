import Foundation

/// Wacom'un tuş / kalem düğmesi / kadran işlev kodları (ayar dosyasındaki `ButtonFunction`, `TouchStripFunction`).
/// Kaynak (2026-12-03, sürücü 6.4.15-2):
/// - 0…68: Wacom Center'daki `ECommandType` adlarının sırası; Wacom Center'da atanıp dosyadan okunarak 10 noktada doğrulandı
///   (4 çift tık, 8 kısayol, 9 değiştirici, 31 ekran değiştir, 33 kaydır, 40 Ayarlar, 42 hassas mod, 60 Launchpad, 61 ekran paneli, 67/68 yakınlaştır/uzaklaştır)
///   ve kadranlarda 44 kaydır/yakınlaştır, 47 atla, 51 döndür ile örtüşüyor.
/// - 68'in üstü yalnız ölçülenler: 80 geri al, 104 ayar değiştir, 108 kadran değiştir, 109/110 sağa/sola döndür, 114 Workflow menüsü.
public enum WacomFunctions {
    public enum Group: String, CaseIterable, Sendable {
        case recommended = "Önerilen", clicks = "Tıklamalar", keyboard = "Klavye", tablet = "Tablet",
             navigation = "Gezinme", apps = "Uygulamalar", other = "Diğer"
    }

    public struct Function: Identifiable, Hashable, Sendable {
        public let code: Int
        public let name: String
        public let group: Group
        public let icon: String
        /// Kalem düğmesinde, ExpressKey'de, kadranda kullanılabilir mi
        public let pen: Bool, key: Bool, dial: Bool
        /// Yazılırken eklenmesi gereken alan (ör. 61 → Panel "Radial menu")
        public let panel: String?
        /// Wacom Center'daki simge adı (Wacom Center.app/Contents/Resources/Assets.car); yoksa `icon` (SF Symbol)
        public var wacomIcon: String? = nil
        public var id: Int { code }
    }

    static func f(_ code: Int, _ name: String, _ g: Group, _ icon: String, pen: Bool = true, key: Bool = true, dial: Bool = false,
                  panel: String? = nil) -> Function {
        Function(code: code, name: name, group: g, icon: icon, pen: pen, key: key, dial: dial, panel: panel, wacomIcon: wacomIcons[code])
    }

    public static let all: [Function] = [
        // Önerilen
        f(80, "Geri al", .recommended, "arrow.uturn.backward"),
        f(8, "Klavye kısayolu", .recommended, "keyboard"),
        f(31, "Ekran değiştir", .recommended, "display.2"),
        f(108, "Kadran değiştir", .recommended, "dial.medium", pen: false),
        f(33, "Kaydır / sürükle", .recommended, "arrow.up.and.down.and.arrow.left.and.right"),
        f(40, "Ayarlar (Wacom)", .recommended, "flag"),
        f(67, "Yakınlaştır", .recommended, "plus.magnifyingglass"),
        f(68, "Uzaklaştır", .recommended, "minus.magnifyingglass"),
        f(109, "Sağa döndür", .recommended, "rotate.right"),
        f(110, "Sola döndür", .recommended, "rotate.left"),
        f(114, "Workflow menüsü", .recommended, "rectangle.3.group"),
        // Tıklamalar
        f(1, "Tıklama", .clicks, "cursorarrow.click"),
        f(3, "Sağ tık", .clicks, "cursorarrow.click.2"),
        f(2, "Orta tık", .clicks, "computermouse"),
        f(4, "Çift tık", .clicks, "cursorarrow.click.badge.clock"),
        f(7, "Tıklamayı kilitle", .clicks, "lock"),
        f(19, "4. düğme (geri)", .clicks, "4.circle"),
        f(20, "5. düğme (ileri)", .clicks, "5.circle"),
        // Klavye (Yinele, arayüzde ⇧⌘Z kısayolu olarak eklenir: dosyadaki kodu doğrulanmadı)
        f(8, "Klavye kısayolu", .keyboard, "keyboard"),
        f(9, "Klavye değiştirici", .keyboard, "shift"),
        f(80, "Geri al", .keyboard, "arrow.uturn.backward"),
        // Tablet
        f(15, "Silgi", .tablet, "eraser", key: false),
        f(42, "Hassas mod", .tablet, "scope"),
        f(10, "Basıncı sabitle", .tablet, "hand.point.down"),
        f(11, "Kalem / fare modu değiştir", .tablet, "arrow.left.arrow.right"),
        f(61, "Radyal menü (Wacom)", .tablet, "circle.circle", panel: "Radial menu"),
        f(104, "Ayar değiştir", .tablet, "slider.horizontal.3", pen: false),
        // Gezinme
        f(35, "Geri", .navigation, "chevron.backward"),
        f(36, "İleri", .navigation, "chevron.forward"),
        f(65, "Yukarı kaydır", .navigation, "arrow.up"),
        f(66, "Aşağı kaydır", .navigation, "arrow.down"),
        f(39, "Uygulama değiştir", .navigation, "square.on.square"),
        f(38, "Masaüstünü göster", .navigation, "menubar.dock.rectangle"),
        f(50, "Mission Control", .navigation, "rectangle.3.group"),
        f(54, "Uygulamanın pencereleri", .navigation, "macwindow.on.rectangle"),
        f(60, "Launchpad", .navigation, "square.grid.3x3"),
        f(55, "Sonraki tam ekran uygulama", .navigation, "arrow.right.square"),
        f(56, "Önceki tam ekran uygulama", .navigation, "arrow.left.square"),
        // Uygulamalar / diğer
        f(58, "Sözlük", .apps, "character.book.closed"),
        f(62, "Wacom Center'ı aç/kapat", .apps, "app.badge"),
        f(0, "Kapalı", .other, "nosign"),
    ]

    /// Kadran modları (TouchStripFunction).
    public static let dial: [Function] = [
        Function(code: 8, name: "Klavye kısayolları", group: .keyboard, icon: "keyboard", pen: false, key: false, dial: true, panel: nil),
        Function(code: 44, name: "Kaydır / yakınlaştır (otomatik)", group: .navigation, icon: "arrow.up.and.down.text.horizontal", pen: false, key: false, dial: true, panel: nil),
        Function(code: 45, name: "Kaydır", group: .navigation, icon: "arrow.up.arrow.down", pen: false, key: false, dial: true, panel: nil),
        Function(code: 46, name: "Yakınlaştır", group: .navigation, icon: "plus.magnifyingglass", pen: false, key: false, dial: true, panel: nil),
        Function(code: 51, name: "Döndür", group: .navigation, icon: "rotate.right", pen: false, key: false, dial: true, panel: nil),
        Function(code: 47, name: "Atla (bu modu kullanma)", group: .other, icon: "forward", pen: false, key: false, dial: true, panel: nil),
        Function(code: 0, name: "Kapalı", group: .other, icon: "nosign", pen: false, key: false, dial: true, panel: nil),
    ]

    /// İşlev kodu → Wacom Center simgesi
    static let wacomIcons: [Int: String] = [
        1: "01clicks02-leftClick", 2: "01clicks04-middleClick", 3: "01clicks01-rightClick", 4: "01clicks03-doubleClick",
        7: "01clicks05-clickLock", 19: "01clicks06-4thClick", 20: "01clicks07-5thClick", 10: "01clicks13-pressureHold",
        11: "01clicks12-modeToggle", 33: "01clicks09-panScroll", 65: "01clicks10-scrollUp", 66: "01clicks11-scrollDown",
        8: "02keys01-keyboardShortcut", 9: "02keys02-modifier", 67: "02keys18-zoomIn", 68: "02keys17-zoomOut",
        35: "03arrows01-back", 36: "03arrows02-forward", 80: "03arrows07-undo", 109: "03arrows12-rotate", 110: "03arrows12-rotate",
        15: "04creative02-eraser", 40: "05wacom07-settingsView", 62: "05wacom01-wacomCenter", 42: "05wacom08-precisionMode",
        31: "05wacom09-displayToggle", 104: "05wacom12-changeSettings", 108: "DialWith2Arrows", 114: "05wacom04-expressMenu",
        61: "05wacom03-radialMenu", 39: "06other04-switchApplication", 38: "06other07-showDesktop", 50: "06other01-windows",
        54: "06other01-windows", 55: "06other01-windows", 56: "06other01-windows", 60: "06other06-launchpad",
        58: "06other09-applicationDefined", 0: "06other12-disabled",
    ]

    public static func name(_ code: Int) -> String? { all.first { $0.code == code }?.name }
    public static func dialName(_ code: Int) -> String? { dial.first { $0.code == code }?.name }
    public static func function(_ code: Int) -> Function? { all.first { $0.code == code } }
}
