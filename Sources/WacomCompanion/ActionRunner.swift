import AppKit
import CompanionCore
import CoreGraphics

/// Eylemleri gerçekleştirir: kısayol/metin gönderir, makro adımlarını sırayla oynatır,
/// Companion komutlarını ve radyal menü açmayı ana iş parçacığına iletir.
/// Gönderilen olayların kaynak PID'si Companion'dır; tablet tuşu yakalayıcısı bunlara tekrar dokunmaz.
final class ActionRunner {
    var onCommand: ((CompanionCommand) -> Void)?
    var onRadialMenu: ((UUID) -> Void)?
    /// Çalıştırılan eylemin adı (kullanım istatistiği için; herhangi bir iş parçacığından).
    var onPerformed: ((String) -> Void)?
    var output: PenOutput?
    /// Değiştirici kilidi, hareket oynatma ve kalem modu: AppModel bağlar.
    var onStickyModifier: ((UInt64) -> Void)?
    var onPlayRecording: ((UUID) -> Void)?
    var onTogglePenMode: (() -> Void)?
    /// Basılı tutma: kalem olaylarına eklenecek değiştiriciler (AppModel → EventPipeline)
    var onHeldFlags: ((UInt64) -> Void)?
    private var heldCount: [UInt64: Int] = [:]
    /// Araç döngüleri (AppModel verir) ve döngü başına geçerli sıra.
    private var cycles: [UUID: ToolCycle] = [:]
    func setCycles(_ c: [ToolCycle]) { cycleLock.lock(); cycles = Dictionary(uniqueKeysWithValues: c.map { ($0.id, $0) }); cycleLock.unlock() }
    private var cycleIndex: [UUID: Int] = [:]
    private let cycleLock = NSLock()
    /// Photoshop'a son gönderilen opaklık / akış (Photoshop'tan okunamaz; köprü bağlıysa oradan güncellenir)
    private var brushValues: [BrushValue: Int] = [:]
    func brushValue(_ v: BrushValue) -> Int { cycleLock.lock(); defer { cycleLock.unlock() }; return brushValues[v] ?? 100 }
    func syncBrushValue(_ v: BrushValue, _ p: Int) { cycleLock.lock(); brushValues[v] = min(100, max(0, p)); cycleLock.unlock() }

    private let queue = DispatchQueue(label: "WacomCompanion.ActionRunner", qos: .userInteractive)
    private let source = CGEventSource(stateID: .privateState)

    /// `trigger`: eylemi tetikleyen tablet tuşu (ivmede "Wacom'daki gibi" kopyaları için).
    /// `label`: istatistikte görünecek ad (verilmezse eylemin başlığı).
    func run(_ action: TabletAction, times: Int = 1, trigger: KeyChord? = nil, label: String? = nil) {
        switch action {
        case .passThrough, .nothing: break
        default: onPerformed?(label ?? action.title)
        }
        switch action {
        case .passThrough:
            if let trigger, times > 1 { post(Array(repeating: trigger, count: times - 1)) }
        case .nothing:
            break
        case .shortcut(let c):
            post(Array(repeating: c, count: times))
        case .sequence(let cs):
            post(Array((0..<times).flatMap { _ in cs }), gap: 0.03)
        case .command(let c):
            DispatchQueue.main.async { self.onCommand?(c) }
        case .runShortcut(let name):
            runShortcut(name)
        case .macro(let steps):
            queue.async { for _ in 0..<times { self.play(steps) } }
        case .radialMenu(let id):
            DispatchQueue.main.async { self.onRadialMenu?(id) }
        case .output(let e):
            for _ in 0..<min(times, 16) { output?.send(e) }
        case .system(let a):
            for _ in 0..<min(times, 8) { system(a) }
        case .hold:
            break   // yalnız tablet tuşlarında anlamlı (bırakma olayı orada gelir)
        case .cycleStep(let id, let d):
            cycleLock.lock()
            guard let c = cycles[id], !c.tools.isEmpty else { cycleLock.unlock(); break }
            // İlk tıkta listenin ilk aracı (yön ne olursa olsun) seçilir
            let i = cycleIndex[id].map { c.step(from: $0, by: d * max(times, 1)) } ?? (d >= 0 ? 0 : c.tools.count - 1)
            cycleIndex[id] = i
            cycleLock.unlock()
            let tool = c.tools[i]
            post([tool.chord])
            DispatchQueue.main.async { ToolHUD.show("\(tool.name)", detail: "\(i + 1)/\(c.tools.count) · \(tool.chord.displayName)") }
        case .valueStep(let v, let d):
            cycleLock.lock()
            var p = brushValues[v] ?? 100
            for _ in 0..<max(times, 1) { p = BrushValue.stepped(p, by: d) }
            brushValues[v] = p
            cycleLock.unlock()
            sendBrushValue(v, p)
        case .valueSet(let v, let p):
            syncBrushValue(v, p)
            sendBrushValue(v, p)
        }
    }

    /// Köprü bağlıysa önce Photoshop eklentisiyle doğrudan ayarlanır (katman opaklığına karışmaz);
    /// eklenti ayarlayamazsa bir daha denenmez ve rakam tuşları kullanılır.
    private var bridgeSetFailed = false

    private func sendBrushValue(_ v: BrushValue, _ p: Int) {
        let hud = { (via: String) in DispatchQueue.main.async { ToolHUD.show("\(L(v.title)) %\(p)", detail: via) } }
        let keys = { [self] in post(v.keys(for: p)); hud(v == .flow ? "⇧ + rakam" : L("rakam")) }
        guard let bridge = PhotoshopBridge.shared, !bridgeSetFailed, bridge.isConnected else { keys(); return }
        bridge.set(v, p) { [self] ok in
            if ok { hud("Photoshop") } else { bridgeSetFailed = true; keys() }
        }
    }

    // MARK: Sistem eylemleri

    private func system(_ a: SystemAction) {
        switch a {
        case .openApp(let b):
            DispatchQueue.main.async {
                guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: b) else { return }
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            }
        case .openURL(let u):
            DispatchQueue.main.async {
                let url = u.hasPrefix("/") || u.hasPrefix("~") ? URL(fileURLWithPath: (u as NSString).expandingTildeInPath) : URL(string: u)
                if let url { NSWorkspace.shared.open(url) }
            }
        case .media(let m):
            DispatchQueue.main.async { self.mediaKey(m.nxKeyType) }
        case .mouse(let m):
            queue.async { self.mouse(m) }
        case .screen(let s):
            screen(s)
        case .appleScript(let src):
            queue.async {
                var err: NSDictionary?
                _ = NSAppleScript(source: src)?.executeAndReturnError(&err)
            }
        case .stickyModifier(let f):
            DispatchQueue.main.async { self.onStickyModifier?(f) }
        case .playRecording(let id):
            DispatchQueue.main.async { self.onPlayRecording?(id) }
        case .togglePenMode:
            DispatchQueue.main.async { self.onTogglePenMode?() }
        }
    }

    /// Klavyedeki medya tuşlarıyla aynı sistem olayı (NX_SYSDEFINED, alt tür 8).
    private func mediaKey(_ key: Int32) {
        for down in [true, false] {
            let flags = NSEvent.ModifierFlags(rawValue: down ? 0xA00 : 0xB00)
            let data1 = Int((key << 16) | ((down ? 0xA : 0xB) << 8))
            NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                               context: nil, subtype: 8, data1: data1, data2: -1)?.cgEvent?.post(tap: .cghidEventTap)
        }
    }

    private func mouse(_ m: MouseAction) {
        let loc = CGEvent(source: nil)?.location ?? .zero
        func click(_ down: CGEventType, _ up: CGEventType, _ button: CGMouseButton, count: Int64 = 1, number: Int64? = nil) {
            for c in 1...count {
                for t in [down, up] {
                    let e = CGEvent(mouseEventSource: source, mouseType: t, mouseCursorPosition: loc, mouseButton: button)
                    e?.setIntegerValueField(.mouseEventClickState, value: c)
                    if let number { e?.setIntegerValueField(.mouseEventButtonNumber, value: number) }
                    e?.post(tap: .cghidEventTap)
                }
            }
        }
        func scroll(_ dy: Int32, _ dx: Int32) {
            CGEvent(scrollWheelEvent2Source: source, units: .line, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0)?.post(tap: .cghidEventTap)
        }
        switch m {
        case .leftClick: click(.leftMouseDown, .leftMouseUp, .left)
        case .rightClick: click(.rightMouseDown, .rightMouseUp, .right)
        case .middleClick: click(.otherMouseDown, .otherMouseUp, .center, number: 2)
        case .doubleClick: click(.leftMouseDown, .leftMouseUp, .left, count: 2)
        case .scrollUp: scroll(3, 0)
        case .scrollDown: scroll(-3, 0)
        case .scrollLeft: scroll(0, 3)
        case .scrollRight: scroll(0, -3)
        case .back: click(.otherMouseDown, .otherMouseUp, .center, number: 3)
        case .forward: click(.otherMouseDown, .otherMouseUp, .center, number: 4)
        }
    }

    private func screen(_ s: ScreenAction) {
        let cmd: UInt64 = 0x10_0000, shift: UInt64 = 0x02_0000, ctrl: UInt64 = 0x04_0000
        func mc(_ arg: String?) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/System/Applications/Mission Control.app/Contents/MacOS/Mission Control")
            p.arguments = arg.map { [$0] } ?? []
            try? p.run()
        }
        switch s {
        case .screenshotRegion: post([KeyChord(keyCode: 21, modifiers: cmd | shift)])                 // ⌘⇧4
        case .screenshotRegionClipboard: post([KeyChord(keyCode: 21, modifiers: cmd | shift | ctrl)]) // ⌃⌘⇧4
        case .screenshotFull: post([KeyChord(keyCode: 20, modifiers: cmd | shift)])                    // ⌘⇧3
        case .screenshotTool: post([KeyChord(keyCode: 23, modifiers: cmd | shift)])                    // ⌘⇧5
        case .lockScreen: post([KeyChord(keyCode: 12, modifiers: cmd | ctrl)])                         // ⌃⌘Q
        case .sleepDisplay:
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset"); p.arguments = ["displaysleepnow"]; try? p.run()
        case .spotlight: post([KeyChord(keyCode: 49, modifiers: cmd)])                                  // ⌘Boşluk
        case .missionControl: mc(nil)
        case .showDesktop: mc("1")
        case .appExpose: mc("2")
        case .launchpad:
            DispatchQueue.main.async {
                if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.launchpad.launcher") {
                    NSWorkspace.shared.openApplication(at: u, configuration: NSWorkspace.OpenConfiguration())
                }
            }
        }
    }

    // MARK: Makro (kuyrukta, sırayla)

    private func play(_ steps: [MacroStep]) {
        for s in steps {
            switch s {
            case .shortcut(let c): emit(c)
            case .text(let t): type(t)
            case .delay(let d): Thread.sleep(forTimeInterval: min(max(d, 0), 10))
            case .command(let c):
                let sem = DispatchSemaphore(value: 0)
                DispatchQueue.main.async { self.onCommand?(c); sem.signal() }
                sem.wait()
            case .runShortcut(let n): runShortcut(n)
            }
            Thread.sleep(forTimeInterval: 0.02)
        }
    }

    // MARK: Basılı tutma (ExpressKey basılıyken ⌥ / boşluk / ⌃⌥)

    /// Değiştirici tuş kodları (sol): ⇧ 56, ⌃ 59, ⌥ 58, ⌘ 55
    private static let modifierKeys: [(UInt64, CGKeyCode)] = [(0x02_0000, 56), (0x04_0000, 59), (0x08_0000, 58), (0x10_0000, 55)]

    func hold(_ h: HeldKeys, down: Bool) {
        queue.async {
            // Birden çok tuş aynı anda tutulabilir: değiştiriciler sayılır
            self.heldCount[h.modifiers, default: 0] += down ? 1 : -1
            if self.heldCount[h.modifiers]! <= 0 { self.heldCount[h.modifiers] = nil }
            let flags = self.heldCount.keys.reduce(UInt64(0)) { $0 | $1 }
            self.onHeldFlags?(flags)
            let mods = Self.modifierKeys.filter { h.modifiers & $0.0 != 0 }
            if down {
                var acc: UInt64 = 0
                for (bit, code) in mods {
                    acc |= bit
                    self.postKey(code, down: true, flags: acc | flags)
                }
                if let k = h.keyCode { self.postKey(CGKeyCode(k), down: true, flags: flags) }
            } else {
                if let k = h.keyCode { self.postKey(CGKeyCode(k), down: false, flags: flags | h.modifiers) }
                var acc = h.modifiers
                for (bit, code) in mods.reversed() {
                    acc &= ~bit
                    self.postKey(code, down: false, flags: acc | flags)
                }
            }
        }
    }

    private func postKey(_ code: CGKeyCode, down: Bool, flags: UInt64) {
        guard let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { return }
        e.flags = CGEventFlags(rawValue: flags)
        e.post(tap: .cgSessionEventTap)
    }

    // MARK: Olay gönderme

    private func post(_ chords: [KeyChord], gap: Double = 0) {
        queue.async {
            for c in chords {
                self.emit(c)
                if gap > 0 { Thread.sleep(forTimeInterval: gap) }
            }
        }
    }

    /// Kuyruk içinden çağrılır.
    private func emit(_ c: KeyChord) {
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(c.keyCode), keyDown: down) else { continue }
            e.flags = CGEventFlags(rawValue: c.modifiers)
            e.post(tap: .cgSessionEventTap)
        }
    }

    /// Unicode metni klavye düzeninden bağımsız yazar (20 UTF-16 birimlik parçalar).
    private func type(_ text: String) {
        let units = Array(text.utf16)
        var i = 0
        while i < units.count {
            let chunk = Array(units[i..<min(i + 20, units.count)])
            for down in [true, false] {
                guard let e = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else { continue }
                e.flags = []
                chunk.withUnsafeBufferPointer { e.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: $0.baseAddress) }
                e.post(tap: .cgSessionEventTap)
            }
            i += 20
            Thread.sleep(forTimeInterval: 0.01)
        }
    }

    private func runShortcut(_ name: String) {
        guard !name.isEmpty else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            p.arguments = ["run", name]
            try? p.run()
        }
    }
}
