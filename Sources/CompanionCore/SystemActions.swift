import Foundation

/// Wacom'da olmayan ek eylemler (Companion çalıştırır).
public enum SystemAction: Codable, Hashable, Sendable {
    case openApp(String)              // bundle kimliği
    case openURL(String)              // adres ya da dosya yolu
    case media(MediaKey)
    case mouse(MouseAction)
    case screen(ScreenAction)
    case appleScript(String)
    /// Değiştirici kilidi: açıkken kalem olayları bu değiştiricilerle gider (ör. Shift ile düz çizgi). İkinci basış kapatır.
    case stickyModifier(UInt64)
    /// Kayıtlı kalem/fare hareketini oynat (ekrana ve çözünürlüğe göre ölçeklenir).
    case playRecording(UUID)
    case togglePenMode

    public var title: String {
        switch self {
        case .openApp(let b): return "Aç: \(b.split(separator: ".").last.map(String.init) ?? b)"
        case .openURL(let u): return "Aç: \(u)"
        case .media(let m): return m.title
        case .mouse(let m): return m.title
        case .screen(let s): return s.title
        case .appleScript: return "AppleScript"
        case .stickyModifier(let m): return "Değiştirici kilidi \(KeyChord(keyCode: 0, modifiers: m).modifierSymbols)"
        case .playRecording: return "Hareketi oynat"
        case .togglePenMode: return "Kalem / fare modu"
        }
    }
}

public enum MediaKey: String, Codable, CaseIterable, Sendable {
    case playPause, next, previous, volumeUp, volumeDown, mute, brightnessUp, brightnessDown
    public var title: String {
        switch self {
        case .playPause: return "Çal / duraklat"
        case .next: return "Sonraki parça"
        case .previous: return "Önceki parça"
        case .volumeUp: return "Ses artır"
        case .volumeDown: return "Ses azalt"
        case .mute: return "Sesi kapat"
        case .brightnessUp: return "Parlaklık artır"
        case .brightnessDown: return "Parlaklık azalt"
        }
    }
    /// NX_KEYTYPE_* değerleri (IOKit hidsystem ev_keymap.h)
    public var nxKeyType: Int32 {
        switch self {
        case .playPause: return 16
        case .next: return 17
        case .previous: return 18
        case .volumeUp: return 0
        case .volumeDown: return 1
        case .mute: return 7
        case .brightnessUp: return 2
        case .brightnessDown: return 3
        }
    }
}

public enum MouseAction: String, Codable, CaseIterable, Sendable {
    case leftClick, rightClick, middleClick, doubleClick, scrollUp, scrollDown, scrollLeft, scrollRight, back, forward
    public var title: String {
        switch self {
        case .leftClick: return "Sol tık"
        case .rightClick: return "Sağ tık"
        case .middleClick: return "Orta tık"
        case .doubleClick: return "Çift tık"
        case .scrollUp: return "Yukarı kaydır"
        case .scrollDown: return "Aşağı kaydır"
        case .scrollLeft: return "Sola kaydır"
        case .scrollRight: return "Sağa kaydır"
        case .back: return "Fare geri düğmesi"
        case .forward: return "Fare ileri düğmesi"
        }
    }
}

public enum ScreenAction: String, Codable, CaseIterable, Sendable {
    case screenshotRegion, screenshotRegionClipboard, screenshotFull, screenshotTool, lockScreen, sleepDisplay,
         spotlight, missionControl, appExpose, showDesktop, launchpad
    public var title: String {
        switch self {
        case .screenshotRegion: return "Ekran görüntüsü: bölge"
        case .screenshotRegionClipboard: return "Ekran görüntüsü: bölge → pano"
        case .screenshotFull: return "Ekran görüntüsü: tüm ekran"
        case .screenshotTool: return "Ekran görüntüsü aracı"
        case .lockScreen: return "Ekranı kilitle"
        case .sleepDisplay: return "Ekranı uyut"
        case .spotlight: return "Spotlight"
        case .missionControl: return "Mission Control"
        case .appExpose: return "Uygulamanın pencereleri"
        case .showDesktop: return "Masaüstünü göster"
        case .launchpad: return "Launchpad"
        }
    }
}
