import AppKit
import CompanionCore
import SwiftUI

/// Kadran modu → araç döngüsü: her tıkta öndeki uygulamada sıradaki araç.
/// Kurulum: Wacom'da bu kadran moduna Companion'a özgü bir kısayol çifti yazılır (her mod için farklı, başka işle çakışmaz);
/// Companion bu kısayolları yakalayıp listedeki aracın kendi kısayolunu gönderir ve imlecin yanında adını gösterir.
enum DialCycleKeys {
    static let ctrl: UInt64 = 0x04_0000, alt: UInt64 = 0x08_0000, shift: UInt64 = 0x02_0000, cmd: UInt64 = 0x10_0000
    /// (azalt, artır) — F13/F14, kadran ve moda göre farklı değiştirici birleşimiyle
    static func chords(dial: String, mode: Int) -> (dec: KeyChord, inc: KeyChord) {
        let combos: [UInt64] = [ctrl | alt | cmd, ctrl | alt | shift, ctrl | cmd | shift, alt | cmd | shift, ctrl | alt | cmd | shift, ctrl | shift]
        let i = (dial == "rightdial" ? 3 : 0) + min(max(mode - 1, 0), 2)
        return (KeyChord(keyCode: 105, modifiers: combos[i]), KeyChord(keyCode: 107, modifiers: combos[i]))   // F13 / F14
    }
}

struct DialCycleControl: View {
    @EnvironmentObject var model: AppModel
    let dial: String
    let mode: Int
    let profileID: String
    let wacomBundle: String?
    let current: WacomPrefs.DialMode
    @State private var editing: ToolCycle?
    @ObservedObject private var q = WacomEditQueue.shared

    private var keys: (dec: KeyChord, inc: KeyChord) { DialCycleKeys.chords(dial: dial, mode: mode) }

    /// Bu kadran moduna bağlı döngü (artır kısayolunun kuralından)
    private var active: ToolCycle? {
        guard let r = model.settings.tabletRules.first(where: { $0.appID == profileID && $0.trigger == keys.inc && $0.layer == nil }),
              case .cycleStep(let id, _) = r.tap else { return nil }
        return model.settings.toolCycles.first { $0.id == id }
    }

    /// Bu kadran moduna bağlı Photoshop değeri (opaklık / akış)
    private var activeValue: BrushValue? {
        guard let r = model.settings.tabletRules.first(where: { $0.appID == profileID && $0.trigger == keys.inc && $0.layer == nil }),
              case .valueStep(let v, _) = r.tap else { return nil }
        return v
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let v = activeValue {
                HStack(spacing: 6) {
                    Image(systemName: "dial.medium").foregroundStyle(Color.accentColor)
                    Text("Her tıkta \(L(v.title).lowercased()) %\(BrushValue.step)").font(.caption)
                    Button("Kapat") { disable() }.controlSize(.mini)
                }
                if !wacomReady { Text("Wacom'a uygulanınca çalışır (alttaki çubuk)").font(.caption2).foregroundStyle(.orange) }
            } else if let c = active {
                HStack(spacing: 6) {
                    Image(systemName: "dial.medium").foregroundStyle(Color.accentColor)
                    Text("Araç döngüsü: \(c.name) (\(c.tools.count))").font(.caption)
                    Button("Düzenle") { editing = c }.controlSize(.mini)
                    Button("Kapat") { disable() }.controlSize(.mini)
                }
                if !wacomReady { Text("Wacom'a uygulanınca çalışır (alttaki çubuk)").font(.caption2).foregroundStyle(.orange) }
                let missing = appsNeedingSync
                if !missing.isEmpty {
                    HStack(spacing: 6) {
                        Text("\(missing.map { $0.name }.joined(separator: ", ")) kendi Wacom profilini kullanıyor; orada bu mod başka işte.")
                            .font(.caption2).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                        Button("Orada da kullan") { syncApps(missing.map { $0.bundle }, name: c.name) }.controlSize(.mini)
                    }
                }
            } else {
                Menu {
                    let app = profileID == PenProfile.defaultID ? nil : profileID
                    if let app, let p = ToolPresets.preset(for: app) {
                        Button("\(p.app) araçları (hazır liste)") { enable(new(from: p)) }
                    }
                    ForEach(ToolPresets.all) { p in Button("Hazır liste: \(p.app)") { enable(new(from: p)) } }
                    let mine = model.settings.toolCycles.filter { $0.appID == profileID }
                    if !mine.isEmpty { Divider(); ForEach(mine) { c in Button("Var olan: \(c.name)") { enable(c) } } }
                    Divider()
                    Button("Boş liste…") { enable(ToolCycle(name: "Araçlarım", appID: profileID, tools: [])) }
                    Divider()
                    ForEach(BrushValue.allCases, id: \.self) { v in
                        Button("Photoshop \(L(v.title).lowercased()) ±%\(BrushValue.step) (dodge & burn)") { enableValue(v) }
                    }
                } label: { Label("Her tıkta araç değiştir…", systemImage: "dial.medium") }
                .menuStyle(.borderlessButton).controlSize(.small).fixedSize()
            }
        }
        .sheet(item: $editing) { c in ToolCycleEditor(cycle: c) { model.updateCycle($0); editing = nil } }
    }

    /// Wacom'daki kadran modu bu kısayollara ayarlı mı (bekleyen değişiklik henüz yazılmamışsa hayır)
    private var wacomReady: Bool { current.decreaseChord == keys.dec && current.increaseChord == keys.inc }

    /// "Tüm uygulamalar"da kurulan döngü: Wacom, kendi profili olan uygulamalarda (ör. Photoshop) o profilin kadranını kullanır.
    /// O profillerde aynı mod bir araç döngüsüne (F13/F14) ayarlı değilse döngü orada çalışmaz.
    private var appsNeedingSync: [(bundle: String, name: String)] {
        guard profileID == PenProfile.defaultID, let prefs = WacomPrefs.loadCache() else { return [] }
        let pending = Set(q.pending.compactMap { e -> String? in
            if case .dial(let b?, let d, let m, _) = e, d == dial, m == mode { return b }; return nil
        })
        return prefs.containers.compactMap { c in
            guard let b = c.bundleID, !pending.contains(b), !Self.removing(b, q), let modes = c.dials[dial], modes.indices.contains(mode - 1) else { return nil }
            let m = modes[mode - 1]
            let isCycle = [m.increaseChord, m.decreaseChord].allSatisfy { ch in ch.map { [105, 107].contains($0.keyCode) } ?? false }
            return isCycle ? nil : (b, c.appName ?? WacomAppProfiles.info(b).name)
        }
    }

    private static func removing(_ b: String, _ q: WacomEditQueue) -> Bool {
        if case .removeApp? = q.pendingApp(b) { return true }; return false
    }

    private func syncApps(_ bundles: [String], name: String) {
        for b in bundles {
            q.add(.dial(bundleID: b, dial: dial, mode: mode, .keystrokes(decrease: keys.dec, increase: keys.inc, name: name)))
        }
    }

    private func new(from p: ToolPresets.Preset) -> ToolCycle {
        ToolCycle(name: "\(p.app) araçları", appID: profileID, tools: p.tools.prefix(10).map { ToolCycle.Tool(name: $0.0, chord: $0.1) })
    }

    private func enable(_ c: ToolCycle) {
        model.updateCycle(c)
        for (chord, d) in [(keys.inc, 1), (keys.dec, -1)] {
            var r = model.settings.tabletRules.first { $0.appID == profileID && $0.trigger == chord && $0.layer == nil }
                ?? TabletKeyRule(appID: profileID, trigger: chord, label: "Kadran \(dial == "leftdial" ? "sol" : "sağ") mod \(mode) · araç")
            r.tap = .cycleStep(c.id, d); r.acceleration = nil
            model.updateRule(r)
        }
        if !wacomReady {
            q.add(.dial(bundleID: wacomBundle, dial: dial, mode: mode, .keystrokes(decrease: keys.dec, increase: keys.inc, name: c.name)))
        }
        syncApps(appsNeedingSync.map { $0.bundle }, name: c.name)
        if c.tools.isEmpty { editing = c }
    }

    private func enableValue(_ v: BrushValue) {
        for (chord, d) in [(keys.inc, 1), (keys.dec, -1)] {
            var r = model.settings.tabletRules.first { $0.appID == profileID && $0.trigger == chord && $0.layer == nil }
                ?? TabletKeyRule(appID: profileID, trigger: chord, label: "")
            r.label = "Kadran \(dial == "leftdial" ? "sol" : "sağ") mod \(mode) · \(v.title)"
            r.tap = .valueStep(v, d); r.acceleration = nil
            model.updateRule(r)
        }
        if !wacomReady {
            q.add(.dial(bundleID: wacomBundle, dial: dial, mode: mode, .keystrokes(decrease: keys.dec, increase: keys.inc, name: v.title)))
        }
        syncApps(appsNeedingSync.map { $0.bundle }, name: v.title)
    }

    private func disable() {
        for chord in [keys.inc, keys.dec] {
            if let r = model.settings.tabletRules.first(where: { $0.appID == profileID && $0.trigger == chord && $0.layer == nil }) { model.removeRule(r.id) }
        }
    }
}

/// Araç listesi düzenleyici: ad + kısayol, sıra, hazır araçlardan ekleme.
struct ToolCycleEditor: View {
    @State var cycle: ToolCycle
    let done: (ToolCycle) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                TextField("Liste adı", text: $cycle.name).textFieldStyle(.roundedBorder).font(.headline).frame(width: 280)
                Spacer()
                Toggle("Sona gelince başa dön", isOn: $cycle.wrap)
            }
            Text("Kadranı bir yöne çevirdikçe sıradaki, öbür yöne çevirdikçe önceki araç seçilir. Araç, uygulamanın kendi kısayoluyla seçilir; uygulamada kısayolu değiştirdiyseniz buradan da değiştirin.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ArrowScrollView {
                VStack(spacing: 6) {
                    ForEach(Array(cycle.tools.enumerated()), id: \.element.id) { i, t in
                        HStack {
                            Text("\(i + 1)").monospacedDigit().frame(width: 22).foregroundStyle(.secondary)
                            TextField("Araç", text: Binding(get: { t.name }, set: { cycle.tools[i].name = $0 }))
                                .textFieldStyle(.roundedBorder).frame(width: 220)
                            ShortcutRecorder(chord: t.chord) { cycle.tools[i].chord = $0 }
                            Spacer()
                            Button { move(i, -1) } label: { Image(systemName: "chevron.up") }.disabled(i == 0)
                            Button { move(i, 1) } label: { Image(systemName: "chevron.down") }.disabled(i == cycle.tools.count - 1)
                            Button(role: .destructive) { cycle.tools.remove(at: i) } label: { Image(systemName: "minus.circle") }
                        }
                    }
                }
            }
            .frame(minHeight: 220, maxHeight: 380)
            HStack {
                Button { cycle.tools.append(.init(name: "Yeni araç", chord: KeyChord(keyCode: 11, modifiers: 0))) } label: { Label("Araç ekle", systemImage: "plus") }
                Menu("Hazır araçlardan ekle") {
                    ForEach(ToolPresets.all) { p in
                        Menu(L(p.app)) {
                            ForEach(Array(p.tools.enumerated()), id: \.offset) { _, t in
                                Button("\(t.0)  \(t.1.displayName)") { cycle.tools.append(.init(name: t.0, chord: t.1)) }
                            }
                        }
                    }
                }.fixedSize()
                Spacer()
                Button("Vazgeç") { dismiss() }
                Button("Kaydet") { done(cycle) }.buttonStyle(.borderedProminent)
            }
        }
        .padding(20).frame(width: 640)
    }

    private func move(_ i: Int, _ d: Int) {
        guard cycle.tools.indices.contains(i + d) else { return }
        cycle.tools.swapAt(i, i + d)
    }
}
