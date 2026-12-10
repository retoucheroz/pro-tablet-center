import AppKit
import Foundation

/// Uygulama dili. Türkçe kaynak dildir; İngilizce `en.lproj/Localizable.strings` ile gelir.
/// SwiftUI'daki sabit metinler (`Text("…")`) otomatik çevrilir; String olarak taşınan metinler `L(_:)` ile çevrilir.
enum AppLanguage: String, CaseIterable, Identifiable {
    case system, tr, en
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: return L("Sistem dili")
        case .tr: return "Türkçe"
        case .en: return "English"
        }
    }

    /// Seçili dil (uygulamanın kendi `AppleLanguages` ayarı).
    static var current: AppLanguage {
        guard let l = UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "")?["AppleLanguages"] as? [String],
              let first = l.first else { return .system }
        return first.hasPrefix("en") ? .en : first.hasPrefix("tr") ? .tr : .system
    }

    static func set(_ lang: AppLanguage) {
        if lang == .system { UserDefaults.standard.removeObject(forKey: "AppleLanguages") }
        else { UserDefaults.standard.set([lang.rawValue], forKey: "AppleLanguages") }
        UserDefaults.standard.synchronize()
    }

    /// Dil değişikliği yeniden açılışta geçerli olur.
    static func relaunch() {
        let path = Bundle.main.bundlePath
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", path]
        try? p.run()
        NSApp.terminate(nil)
    }
}

/// String olarak taşınan arayüz metnini etkin dile çevirir. Tam eşleşme yoksa, `%@` yer tutuculu
/// kalıplarla eşleştirmeyi dener (ör. "3 liste" ← "%@ liste"). Bulamazsa metni olduğu gibi döndürür.
func L(_ s: String) -> String { Localizer.shared.translate(s) }

final class Localizer: @unchecked Sendable {
    static let shared = Localizer()
    private let table: [String: String]
    private let patterns: [(NSRegularExpression, String)]
    private var cache: [String: String] = [:]
    private let lock = NSLock()

    private init() {
        let lang = Bundle.main.preferredLocalizations.first ?? "tr"
        if lang.hasPrefix("tr") {
            table = [:]; patterns = []; return
        }
        let url = Bundle.main.url(forResource: "Localizable", withExtension: "strings", subdirectory: nil, localization: lang)
            ?? Bundle.main.url(forResource: "Localizable", withExtension: "strings")
        let t = url.flatMap { NSDictionary(contentsOf: $0) as? [String: String] } ?? [:]
        table = t
        // Yalnız %@ içeren (String interpolasyonu) kalıplar; uzun kalıplar önce denenir
        patterns = t.keys.filter { $0.contains("%@") && !$0.contains("%lld") && !$0.contains("%lf") }
            .sorted { $0.count > $1.count }
            .compactMap { k in
                let parts = k.components(separatedBy: "%@").map { NSRegularExpression.escapedPattern(for: $0.replacingOccurrences(of: "%%", with: "%")) }
                guard parts.joined().count >= 3, let re = try? NSRegularExpression(pattern: "^" + parts.joined(separator: "(.+?)") + "$", options: [.dotMatchesLineSeparators]) else { return nil }
                return (re, t[k]!)
            }
    }

    func translate(_ s: String) -> String {
        guard !table.isEmpty, !s.isEmpty else { return s }
        if let t = table[s.replacingOccurrences(of: "%", with: "%%")] ?? table[s] { return t.replacingOccurrences(of: "%%", with: "%") }
        lock.lock(); defer { lock.unlock() }
        if let c = cache[s] { return c }
        var out = s
        let ns = s as NSString
        for (re, tr) in patterns {
            guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { continue }
            var r = tr.replacingOccurrences(of: "%%", with: "\u{1}")
            for i in 1..<m.numberOfRanges {
                // İç içe değerler de (ör. araç adı) çevrilir
                let v = translateUnlocked(ns.substring(with: m.range(at: i)))
                if let rg = r.range(of: "%@") { r.replaceSubrange(rg, with: v) }
            }
            out = r.replacingOccurrences(of: "\u{1}", with: "%")
            break
        }
        cache[s] = out
        return out
    }

    private func translateUnlocked(_ s: String) -> String {
        table[s.replacingOccurrences(of: "%", with: "%%")]?.replacingOccurrences(of: "%%", with: "%") ?? s
    }
}
