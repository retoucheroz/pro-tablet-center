import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CompanionCore
import IOKit.hid
import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    @Published var settings: CompanionSettings
    @Published var frontBundleID: String?
    @Published var frontAppName: String = "—"
    /// Saniyede 20 kez yenilenir; yayımlanmaz (yoksa açık her sayfa 20 Hz'de yeniden çizilir, arayüz kasar).
    /// Canlı basınç gösterenler `LiveStats`'ı izler; durum (tap etkin, yeniden açma sayısı) değişince model yayımlar.
    var stats = EventPipeline.Stats()
    @Published var accessibilityGranted = AXIsProcessTrusted()
    @Published var inputMonitoringGranted = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
    @Published var driverStatus: String = "Kontrol ediliyor…"
    @Published var mapTargets: [MapTarget] = MapTarget.all()
    @Published var currentMapID: String?
    @Published var lastMessage: String?
    @Published var hotKeyFailures: [String] = []

    let pipeline = EventPipeline()
    let bridge: WacomDriverBridge = { let b = WacomDriverBridge(); WacomEditQueue.shared.bridge = b; return b }()
    let hotkeys = HotKeyCenter()
    let health = WacomHealth()
    let runner = ActionRunner()
    let output = PenOutput()
    /// Öz-test modunda gerçek istatistik dosyasına dokunulmaz.
    let usage = UsageCollector(store: UsageStore(url: CommandLine.arguments.contains("--selftest")
        ? FileManager.default.temporaryDirectory.appendingPathComponent("wc-selftest-usage.json")
        : UsageStore.defaultURL))
    @Published var outputStatus = PenOutput.Status()
    @Published var usageStats = UsageStats()
    lazy var keys = TabletKeyInterceptor(runner: runner)
    lazy var radial = RadialMenuController(model: self)
    @Published var layer = 1
    @Published var recentKeys: [TabletKeyInterceptor.Seen] = []
    /// Öğrenme modunda: yakalanan tablet tuşu bu uygulama kimliği için kurala dönüşür.
    @Published var learningForApp: String?
    @Published var wacomNeedsRestart = false
    /// Basınç bekçisi uyarısı (sürücü otomatik yeniden başlatılmadıysa)
    @Published var pressureLostWarning = false
    @Published var currentTabletMap: IntRect?
    /// Wacom'daki güncel ekran alanı (CG global; tablet bu dikdörtgene eşli)
    @Published var currentScreenMap: IntRect?
    @Published var tabletFull: IntRect?
    @Published var precisionSaved: (screen: WacomDriverBridge.MapRect, tablet: WacomDriverBridge.MapRect, id: String?)?
    lazy var region = RegionSelector()
    private var frontPID: pid_t?
    @Published var restartingDriver = false
    private let store = SettingsStore(url: SettingsStore.defaultURL)
    private var timer: Timer?
    private var saveWork: DispatchWorkItem?
    private let ownBundleID = Bundle.main.bundleIdentifier

    init() {
        settings = store.load()
        // Eski sürüm dosyası yüklenirken geçirilen değişiklikler (ör. v7 sabitleme menüsü) hemen kalıcı olsun
        if let d = try? Data(contentsOf: store.url),
           let v = (try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["version"] as? Int, v < settings.version {
            scheduleSave()
        }
        let ws = NSWorkspace.shared
        updateFront(ws.frontmostApplication)
        ws.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { self?.updateFront(app) }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            // Monitör takılıp çıkarılınca eşleme bağlı olmayan ekranda kalmasın (refreshDriver düzeltir)
            MainActor.assumeIsolated { self?.mapTargets = MapTarget.all(); self?.refreshDriver() }
        }
        // Erişilebilirlik listesi değişince Wacom_IOManager kapanıp yeniden başlayabiliyor; birkaç sn sonra kontrol et.
        DistributedNotificationCenter.default().addObserver(forName: NSNotification.Name("com.apple.accessibility.api"), object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { MainActor.assumeIsolated { self?.checkWacomHealth() } }
        }
        checkWacomHealth()
        pipeline.output = output
        pipeline.usage = usage
        runner.output = output
        runner.onPerformed = { [usage] title in usage.action(title) }
        output.configure(settings.output)
        usageStats = usage.stats
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.usage.saveSync() }
        }
        runner.onCommand = { [weak self] c in MainActor.assumeIsolated { self?.perform(c) } }
        runner.onRadialMenu = { [weak self] id in MainActor.assumeIsolated { self?.showRadialMenu(id: id) } }
        runner.onStickyModifier = { [weak self] f in MainActor.assumeIsolated { self?.toggleSticky(f) } }
        // Basılı tutma: değiştiriciler kalem olaylarına da eklenir (⌥ basılıyken kalemle tık = örnekleme)
        runner.onHeldFlags = { [pipeline] f in pipeline.heldFlags = f }
        runner.onPlayRecording = { id in MainActor.assumeIsolated { MotionRecorder.shared.play(id) } }
        runner.setCycles(settings.toolCycles)
        runner.onTogglePenMode = { [weak self] in MainActor.assumeIsolated { self?.togglePenMode() } }
        let recorder = MotionRecorder.shared, live = PenLiveState.shared, tilt = TiltActions.shared
        pipeline.onFrame = { f in recorder.ingest(f); live.ingest(f); tilt.ingest(f) }
        pipeline.onPressureLost = { [weak self] in DispatchQueue.main.async { self?.pressureLost() } }
        keys.onLearned = { [weak self] c in MainActor.assumeIsolated { self?.learned(c) } }
        keys.onSeen = { [weak self] seen, layer in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.recentKeys.insert(seen, at: 0)
                if self.recentKeys.count > 8 { self.recentKeys.removeLast() }
                self.layer = layer
                if seen.press { self.usage.key(seen.chord.displayName, app: seen.app) }
            }
        }
        keys.update(rules: settings.tabletRules, enabled: settings.tabletKeysEnabled)
        keys.setGuard(settings.keyGuard)
        keys.penState = { [pipeline] in (pipeline.penTouching, pipeline.stats.inProximity) }
        keys.setApp(frontBundleID)
        registerHotKeys()
        startPipelineIfPossible()
        refreshDriver()
        AutoBackup.start()
        startPhotoshopBridge()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 20, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        scheduleSelfTestIfRequested()
        if let i = CommandLine.arguments.firstIndex(of: "--map-wepk"), CommandLine.arguments.count > i + 1 {
            let out = CommandLine.arguments[i + 1], b = bridge
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { WepkParamMap.run(bridge: b, output: out) }
        }
        if let i = CommandLine.arguments.firstIndex(of: "--live-app-test"), CommandLine.arguments.count > i + 1 {
            let out = CommandLine.arguments[i + 1], b = bridge
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { LiveAppTest.run(bridge: b, output: out) }
        }
        if let i = CommandLine.arguments.firstIndex(of: "--live-queue-test"), CommandLine.arguments.count > i + 1 {
            let out = CommandLine.arguments[i + 1], b = bridge
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { LiveQueueTest.run(bridge: b, output: out) }
        }
    }

    /// `--selftest <saniye> <dosya>`: durumu JSON olarak yazıp çıkar (otomatik doğrulama için).
    private func scheduleSelfTestIfRequested() {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: "--selftest"), a.count > i + 2, let secs = Double(a[i + 1]) else { return }
        let path = a[i + 2]
        pipeline.recordSamples = true
        if a.contains("--maptest") { runMapTest() }
        if a.contains("--radialtest") { runRadialTest() }
        // `--settingstest`: yedek → tüm ExpressKey'leri kapat → geri yükle → sıfırla → geri yükle; her adımda sürücü ve dosya denetlenir.
        if a.contains("--settingstest") {
            let q = WacomEditQueue.shared, bridge = bridge
            var log: [String] = []
            func step(_ s: String) { log.append(s); wacomWriteLog = log }
            let live = WacomPrefs.defaultURL
            let start = try? Data(contentsOf: live)
            guard let backup = try? WacomBackups.create("companion-selftest") else { step("yedek alınamadı"); return }
            step("yedek: \(backup.lastPathComponent), dosya aynı: \((try? Data(contentsOf: backup.appendingPathComponent(WacomBackups.files[0]))) == start)")
            let checks = DriverDiagnostics.run(bridge: bridge)
            step("denetim: " + checks.map { "\($0.ok ? "✓" : "✗") \($0.title)" }.joined(separator: ", "))
            q.add(.disableAllExpressKeys)
            q.apply(bridge: bridge) { p in
                let zeros = p?.containers.allSatisfy { $0.buttons.values.allSatisfy { $0.function == 0 } } ?? false
                step("kapat: \(q.message ?? "-") · tüm tuşlar 0: \(zeros)")
                q.runFileOperation("geri yükle 1", bridge: bridge, { try WacomBackups.restoreFiles(from: backup) }) { p in
                    step("geri yükle 1: \(q.message ?? "-") · dosya başlangıçla aynı: \((try? Data(contentsOf: live)) == start) · tuş: \(p?.container(for: nil)?.buttons["LeftButton1"]?.function ?? -1)")
                    q.runFileOperation("sıfırla", bridge: bridge, { try WacomBackups.removePrefsFiles() }) { p in
                        let exists = FileManager.default.fileExists(atPath: live.path)
                        step("sıfırla: \(q.message ?? "-") · sürücü yeni dosya yazdı: \(exists) · profil: \(p?.apps?.count ?? -1)")
                        q.runFileOperation("geri yükle 2", bridge: bridge, { try WacomBackups.restoreFiles(from: backup) }) { p in
                            step("geri yükle 2: \(q.message ?? "-") · dosya başlangıçla aynı: \((try? Data(contentsOf: live)) == start) · profiller: \((p?.apps ?? []).map(\.name))")
                            try? FileManager.default.removeItem(at: backup)
                            step("bitti")
                        }
                    }
                }
            }
        }
        // `--drivertest`: tablet algılama (bağlı + Bluetooth eşleşmeleri) ve Wacom listesinden sürücü seçimi.
        if a.contains("--drivertest") {
            let d = DriverSetupModel.shared
            d.refresh(); d.scanBluetooth()
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                self?.wacomWriteLog = d.tablets.map { t in
                    let p = d.catalog?.product(vendorID: t.vendorID, productID: t.productID)
                    return "\(t.name) · \(t.link.rawValue) · \(String(format: "%04X:%04X", t.vendorID, t.productID)) → \(p.map { "\($0.name) \($0.model ?? "")" } ?? "listede yok")"
                } + ["kurulu: \(d.installed?.text ?? "yok")", "önerilen: \(d.recommended?.version.text ?? "-") \(d.recommended?.file ?? "")",
                     "boyut: \(d.downloadSize ?? -1)", "durum: \(d.status)", "liste: \(d.catalog?.drivers.count ?? -1) sürücü / \(d.catalog?.products.count ?? -1) ürün"]
            }
        }
        // `--wacomaddapp <bundle>` / `--wacomremoveapp <bundle>`: Wacom uygulama profili oluşturur / siler (doğrulama için).
        for (flag, add) in [("--wacomaddapp", true), ("--wacomremoveapp", false)] {
            guard let i = a.firstIndex(of: flag), a.count > i + 1 else { continue }
            let b = a[i + 1]
            if add { WacomAppProfiles.add(b) } else { WacomEditQueue.shared.add(.removeApp(bundleID: b)) }
            wacomWriteLog = ["başladı: \(flag) \(b)"]
            WacomEditQueue.shared.apply(bridge: bridge) { [weak self] p in
                self?.wacomWriteLog = [WacomEditQueue.shared.message ?? "-",
                                       "profiller: \((p?.apps ?? []).map { "\($0.name) [\($0.bundleID)]" }.joined(separator: ", "))",
                                       "kapsayıcı: \(p?.containers.count ?? -1)"]
            }
        }
        // `--wacomset anchor:Yol/Anahtar=değer …`: verilen değerleri tam yazma akışıyla Wacom'a yazar (doğrulama için).
        if let i = a.firstIndex(of: "--wacomset") {
            for arg in a[(i + 1)...].prefix(while: { !$0.hasPrefix("--") }) {
                let kv = arg.split(separator: "=", maxSplits: 1).map(String.init)
                let ap = kv.first?.split(separator: ":", maxSplits: 1).map(String.init) ?? []
                guard kv.count == 2, ap.count == 2, let an = WacomPrefsEditor.Anchor(rawValue: ap[0]) else { continue }
                WacomEditQueue.shared.add(.value(anchor: an, bundleID: nil, path: ap[1].split(separator: "/").map(String.init), value: kv[1], type: "string"))
            }
            let n = WacomEditQueue.shared.pending.count
            wacomWriteLog = ["başladı: \(n) düzenleme, argümanlar: \(a[(i + 1)...].prefix(while: { !$0.hasPrefix("--") }).count)"]
            WacomEditQueue.shared.apply(bridge: bridge) { [weak self] p in
                self?.wacomWriteLog = [WacomEditQueue.shared.message ?? "-", "düzenleme: \(n)",
                                       "hız: \(p?.value("penScreenAreas", ["MouseSpeed"]) ?? "?")",
                                       "ivme: \(p?.value("penScreenAreas", ["Ballistic"]) ?? "?")",
                                       "yükseklik: \(p?.value("penScreenAreas", ["MouseHeight"]) ?? "?")",
                                       "hassas: \(p?.value("tablet", ["ContextManager", "FinePointOverlay", "FinePointScale"]) ?? "?")"]
            }
        }
        if a.contains("--wacomwritetest") {
            // Zararsız tam akış: sol kadran mod 3 zaten "Atla" (47); aynı değer yazılır, sürücü yeniden başlar.
            WacomEditQueue.shared.add(.dial(bundleID: nil, dial: "leftdial", mode: 3, .function(47)))
            // Tüm tek değerli ayarlar ve 3. kalem tuşu: gerçek dosyadaki mevcut değerleriyle (değişiklik yok)
            let before = WacomPrefs.readFromWacom()
            for (anchor, path) in WacomPrefs.trackedValues {
                guard let v = before?.value(anchor, path), let an = WacomPrefsEditor.Anchor(rawValue: anchor) else { continue }
                WacomEditQueue.shared.add(.value(anchor: an, bundleID: nil, path: path, value: v, type: "string"))
            }
            if let t = before?.penButtons?["Third"], t.chord == nil {
                WacomEditQueue.shared.add(.penButton(bundleID: nil, slot: "TransducerThirdButtonSettings", .function(t.function)))
            }
            let n = WacomEditQueue.shared.pending.count
            WacomEditQueue.shared.apply(bridge: bridge) { [weak self] p in
                let same = before?.values == p?.values
                self?.wacomWriteLog = [WacomEditQueue.shared.message ?? "-", "düzenleme: \(n)", "kapsayıcı: \(p?.containers.count ?? -1)",
                                       "değerler: \(p?.values?.count ?? -1), öncekiyle aynı: \(same)",
                                       "3. tuş: \(p?.penButtons?["Third"]?.function ?? -1)",
                                       "sol kadran mod3: \(p?.container(for: nil)?.dials["leftdial"]?.last?.title ?? "?")"]
            }
        }
        if a.contains("--outputtest") || a.contains("--outputlive") { runOutputTest(synthetic: !a.contains("--outputlive")) }
        DispatchQueue.main.asyncAfter(deadline: .now() + secs) { [weak self] in
            guard let self else { return }
            let s = self.stats
            let report: [String: Any] = [
                "accessibility": self.accessibilityGranted, "tapActive": s.tapActive, "verifyTapActive": s.verifyTapActive,
                "penEvents": s.penEvents, "verifiedEvents": s.verifiedEvents, "mismatchEvents": s.mismatchEvents,
                "lastRaw": s.rawPressure, "lastOut": s.outPressure, "lastDelivered": s.deliveredPressure,
                "driverStatus": self.driverStatus, "currentMapID": self.currentMapID ?? "nil",
                "mapTargets": self.mapTargets.map { "\($0.title) \($0.rect)" },
                "frontApp": self.frontBundleID ?? "nil", "activeProfile": self.activeProfile.id,
                "hotkeys": self.hotkeys.bindings.map(\.label), "hotkeyFailures": self.hotKeyFailures,
                "radialTest": self.radialTestLog, "wacomWrite": self.wacomWriteLog,
                "tabletKeysActive": self.keys.isActive, "layer": self.layer,
                "recentKeys": self.recentKeys.map { "\($0.chord.displayName) [\($0.app ?? "-")] → \($0.result)" },
                "wacomNeedsRestart": self.wacomNeedsRestart, "mapTest": self.mapTestLog,
                "ioManagerPID": Int(self.health.ioManagerPID ?? -1), "driverPID": Int(self.health.driverPID ?? -1),
                "output": ["midiActive": self.output.status.midiActive, "oscActive": self.output.status.oscActive,
                           "midiMessages": self.output.status.midiMessages, "oscMessages": self.output.status.oscMessages,
                           "error": self.output.status.error ?? ""],
                "usage": ["strokes": self.usage.stats.total.strokes, "penSeconds": self.usage.stats.total.penSeconds,
                          "keys": self.usage.stats.keys, "actions": self.usage.stats.actions],
                "samples": self.pipeline.recordedSamples().map { [Double($0.0), $0.1, $0.2] },
            ]
            if let d = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                try? d.write(to: URL(fileURLWithPath: path))
            }
            NSApp.terminate(nil)
        }
    }

    // MARK: Ön plandaki uygulama → profil

    /// Son seçilen "dış" uygulama (kendi penceremiz öne geldiğinde değişmez).
    private func updateFront(_ app: NSRunningApplication?) {
        guard let app, app.bundleIdentifier != ownBundleID else { return }
        frontBundleID = app.bundleIdentifier
        frontPID = app.processIdentifier
        frontAppName = app.localizedName ?? app.bundleIdentifier ?? "?"
        keys.setApp(frontBundleID)
        usage.setApp(frontBundleID, name: frontAppName)
        applyActiveProfile()
    }

    var activeProfile: PenProfile { settings.profile(for: frontBundleID) }

    func applyActiveProfile() {
        pipeline.apply(profile: activeProfile, enabled: settings.pipelineEnabled)
    }

    /// Profilin canlı bağlaması: birden çok kart aynı profili düzenlerken birbirinin değerini ezmez.
    func profileBinding(_ id: String) -> Binding<PenProfile> {
        Binding(get: { [unowned self] in self.settings.profiles.first { $0.id == id } ?? self.settings.profile(for: id) },
                set: { [unowned self] in self.update($0) })
    }

    /// Havada kaydırmayı tüm profillerde aynı düğmeye bağlar (aynı düğmedeki fırça boyutu sürüklemesi kapanır).
    func setHoverScroll(_ t: BrushDragTrigger, slot: String? = nil) {
        for var p in settings.profiles {
            p.hoverScroll = t
            p.hoverScrollSlot = t == .off ? nil : slot
            if t != .off, p.brushDrag == t { p.brushDrag = .off }
            settings.upsert(p)
        }
        applyActiveProfile(); scheduleSave()
    }

    func update(_ p: PenProfile) {
        settings.upsert(p)
        applyActiveProfile()
        scheduleSave()
    }

    func addProfileForFrontApp() -> String? {
        guard let id = frontBundleID else { return nil }
        if !settings.profiles.contains(where: { $0.id == id }) {
            var base = settings.profile(for: nil); base.id = id; base.displayName = frontAppName
            settings.upsert(base)
            applyActiveProfile(); scheduleSave()
        }
        return id
    }

    /// Herhangi bir uygulama için profil ("Tüm uygulamalar"ın kopyasıyla başlar).
    @discardableResult
    func addProfile(bundleID id: String, name: String) -> String {
        if !settings.profiles.contains(where: { $0.id == id }) {
            var base = settings.profile(for: nil); base.id = id; base.displayName = name
            settings.upsert(base)
            applyActiveProfile(); scheduleSave()
        }
        return id
    }

    func removeProfile(id: String) {
        guard id != PenProfile.defaultID else { return }
        settings.profiles.removeAll { $0.id == id }
        applyActiveProfile(); scheduleSave()
    }

    // MARK: MIDI/OSC çıkışı ve istatistik

    func updateOutput(_ o: OutputSettings) {
        settings.output = o
        output.configure(o)
        scheduleSave()
    }

    func resetUsage() {
        usage.reset()
        usageStats = usage.stats
        flash("Kullanım istatistikleri sıfırlandı")
    }

    func setPipelineEnabled(_ on: Bool) {
        settings.pipelineEnabled = on
        applyActiveProfile(); scheduleSave()
        flash(on ? "Kalem işleme açık" : "Kalem işleme kapalı (sürücü olduğu gibi)")
    }

    private let isSelfTest = CommandLine.arguments.contains("--selftest")

    private func scheduleSave() {
        runner.setCycles(settings.toolCycles)
        guard !isSelfTest else { return }   // öz-test kullanıcının ayar dosyasına yazmaz
        saveWork?.cancel()
        let s = settings, st = store
        let w = DispatchWorkItem { do { try st.save(s) } catch { NSLog("WacomCompanion kayıt hatası: \(error)") } }
        saveWork = w
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.4, execute: w)
    }

    func saveNow() { saveWork?.perform(); usage.saveSync() }

    // MARK: İzinler ve olay hattı

    func requestAccessibility() {
        let opt = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        accessibilityGranted = AXIsProcessTrustedWithOptions(opt)
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    func requestInputMonitoring() {
        _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!)
    }

    func startPipelineIfPossible() {
        accessibilityGranted = AXIsProcessTrusted()
        guard !stats.tapActive else { return }
        if pipeline.start() { applyActiveProfile() }
        keys.start()
    }

    private var lastStartAttempt = Date.distantPast

    private var tickCount = 0

    private func tick() {
        let s = pipeline.stats
        if s.tapActive != stats.tapActive || s.reenableCount != stats.reenableCount || s.verifyTapActive != stats.verifyTapActive {
            objectWillChange.send()
        }
        stats = s
        LiveStats.shared.update(s)
        tickCount += 1
        if tickCount % 10 == 0 {
            let os = output.status
            if os != outputStatus { outputStatus = os }
        }
        if tickCount % 40 == 0 { let u = usage.stats; if u != usageStats { usageStats = u } }
        if tickCount % 1200 == 0 { usage.saveIfNeeded() }   // dakikada bir
        // İzin sonradan verildiyse kendiliğinden başla (en fazla 2 sn'de bir dene).
        if !stats.tapActive, Date().timeIntervalSince(lastStartAttempt) > 2 {
            lastStartAttempt = Date()
            let ax = AXIsProcessTrusted()
            if ax != accessibilityGranted { accessibilityGranted = ax }
            if ax { startPipelineIfPossible() }
        }
    }

    /// Öz-test: MIDI + OSC'yi (127.0.0.1:9123) geçici açar, yapay bir vuruş ve iki tek seferlik eylem gönderir.
    /// Ayar dosyasına yazılmaz. Dinleyici: Tools/OutputListen.swift
    /// `--outputlive`: yapay veri göndermez, yalnız gerçek kalemi iletir.
    private func runOutputTest(synthetic: Bool) {
        var o = settings.output
        o.midiEnabled = true; o.oscEnabled = true; o.oscHost = "127.0.0.1"; o.oscPort = 9123; o.oscPrefix = "/wacom"
        output.configure(o)
        let out = output, runner = runner
        guard synthetic else { return }
        DispatchQueue.global().asyncAfter(deadline: .now() + 2.0) {
            out.proximity(true)
            out.ingest(pressure: 0, tiltX: 0.2, tiltY: -0.4, location: CGPoint(x: 100, y: 100), down: false)
            Thread.sleep(forTimeInterval: 0.05)
            for i in 0...20 {
                out.ingest(pressure: Double(i) / 20, tiltX: 0.2, tiltY: -0.4, location: CGPoint(x: 100 + i * 10, y: 100), down: true)
                Thread.sleep(forTimeInterval: 0.012)
            }
            out.ingest(pressure: 0, tiltX: 0.2, tiltY: -0.4, location: CGPoint(x: 300, y: 100), down: false)
            Thread.sleep(forTimeInterval: 0.05)
            out.proximity(false)
            Thread.sleep(forTimeInterval: 0.1)
            runner.run(.output(.midiNote(note: 36, velocity: 100)), label: "Test notası")
            runner.run(.output(.osc(address: "tetik", value: 1)))
        }
    }

    /// Öz-test: menüyü ekran ortasında aç, alt menüye gir, öğe seç (kısayol ön plandaki uygulamaya gitmeli).
    var radialTestLog: [String] = []
    var wacomWriteLog: [String] = ["bitmedi"]
    private func runRadialTest() {
        let sub = RadialMenu(name: "Test alt", items: [RadialItem(label: "B gönder", action: .shortcut(KeyChord(keyCode: 11, modifiers: 0))),
                                                     RadialItem(label: "Metin", action: .macro([.text("ğü"), .delay(0.05), .shortcut(KeyChord(keyCode: 45, modifiers: 0))]))])
        let main = RadialMenu(name: "Test", items: [RadialItem(label: "A gönder", action: .shortcut(KeyChord(keyCode: 0, modifiers: 0))),
                                                    RadialItem(label: "Alt menü", action: .radialMenu(sub.id))])
        settings.radialMenus += [main, sub]   // kaydedilmez (selftest çıkışta kapanır)
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [self] in
            // Güvenlik: tuşlar yalnız test penceresine gitsin.
            let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
            guard front == "app.wacomcompanion.PressureCheck" else {
                radialTestLog.append("ATLANDI: ön plandaki uygulama \(front ?? "-") (test penceresi değil)"); return
            }
            let f = NSScreen.main!.frame
            radial.show(main, at: NSPoint(x: f.midX, y: f.midY))
            radialTestLog.append("açık: \(radial.isOpen)")
            radial.select(0)
            radialTestLog.append("seçim: \(radial.lastSelection ?? "-") açık: \(radial.isOpen)")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [self] in
                radial.show(main, at: NSPoint(x: f.midX, y: f.midY))
                radial.select(1)
                radialTestLog.append("alt menüye geçti, açık: \(radial.isOpen)")
                radial.select(0)
                radial.show(main, at: NSPoint(x: f.midX, y: f.midY)); radial.select(1); radial.select(1)
                radialTestLog.append("son seçim: \(radial.lastSelection ?? "-") açık: \(radial.isOpen)")
            }
        }
    }

    /// Öz-test: her hedefe geç, geri oku, sonunda başlangıç alanını geri yükle.
    var mapTestLog: [String] = []
    /// Her hedef için ekran alanını ve oranı korunmuş tablet alanını yazar, geri okur, oranları karşılaştırır;
    /// sonunda başlangıçtaki iki alanı geri yükler. Ayar dosyasına dokunmaz.
    private func runMapTest() {
        let b = bridge
        var targets = MapTarget.all()
        if let w = activeWindowTarget() { targets.append(w) }
        let main = WacomDriverBridge.MapRect(CGDisplayBounds(CGMainDisplayID())).intRect
        let fine = AreaMath.precision(around: Double(main.left + main.width / 2), Double(main.top + main.height / 2), in: main, scale: 3)
        targets.append(.fixed(id: "precision", title: "Hassas ×3", CGRect(x: fine.left, y: fine.top, width: fine.width, height: fine.height)))
        targets.append(.fixed(id: "region", title: "Bölge 800×800", CGRect(x: main.left + 100, y: main.top + 100, width: 800, height: 800)))
        b.async({ () -> [String] in
            var log: [String] = []
            let os = try b.readScreenMap(), ot = try b.readTabletMap(), size = try b.tabletSize()
            log.append("başlangıç: ekran \(os) · tablet \(ot) · yüzey \(size.width)×\(size.height)")
            var firstError: Error?
            for t in targets {
                let r = WacomDriverBridge.MapRect(t.rect)
                let tab = WacomDriverBridge.MapRect(AreaMath.fit(tabletWidth: size.width, tabletHeight: size.height, aspect: r.intRect.aspect))
                do {
                    for pt in try b.penTargets() {
                        try b.writeScreenMap(r, tcap: pt.tcap, tran: pt.tran)
                        try b.writeTabletMap(tab, tcap: pt.tcap, tran: pt.tran)
                    }
                    let gs = try b.readScreenMap().intRect, gt = try b.readTabletMap().intRect
                    let ok = gs == r.intRect && gt == tab.intRect && abs(gs.aspect - gt.aspect) < 0.002
                    log.append("\(ok ? "OK" : "FARK") \(t.title): ekran \(gs) (oran \(String(format: "%.4f", gs.aspect))) · tablet \(gt) (oran \(String(format: "%.4f", gt.aspect)))")
                } catch { log.append("HATA \(t.title): \(error.localizedDescription)"); firstError = firstError ?? error }
            }
            for pt in try b.penTargets() {
                try b.writeScreenMap(os, tcap: pt.tcap, tran: pt.tran)
                try b.writeTabletMap(ot, tcap: pt.tcap, tran: pt.tran)
            }
            let rs = try b.readScreenMap(), rt = try b.readTabletMap()
            log.append("geri yüklendi: ekran \(rs) · tablet \(rt) · \(rs == os && rt == ot ? "başlangıçla aynı" : "FARKLI!")")
            return log
        }) { [weak self] r in
            switch r {
            case .success(let l): self?.mapTestLog = l
            case .failure(let e): self?.mapTestLog = ["HATA: \(e.localizedDescription)"]
            }
        }
    }

    // MARK: Radyal menü

    /// `id` nil ise ön plandaki uygulamanın profiline atanmış menü.
    func showRadialMenu(id: UUID? = nil) {
        let m = id.flatMap { settings.menu(id: $0) } ?? settings.menu(for: frontBundleID)
        guard let m else { flash("Bu uygulama için radyal menü atanmadı"); return }
        radial.toggle(m)
    }

    func updateMenu(_ m: RadialMenu) {
        if let i = settings.radialMenus.firstIndex(where: { $0.id == m.id }) { settings.radialMenus[i] = m } else { settings.radialMenus.append(m) }
        scheduleSave()
    }

    func removeMenu(_ id: UUID) {
        settings.radialMenus.removeAll { $0.id == id }
        settings.appMenus = settings.appMenus.filter { $0.value != id }
        scheduleSave()
    }

    func assignMenu(_ id: UUID?, to appID: String) {
        settings.appMenus[appID] = id
        scheduleSave()
    }

    @discardableResult
    func addSmoothingTemplate() -> UUID {
        let m = RadialTemplates.smoothing()
        settings.radialMenus.append(m)
        scheduleSave()
        return m.id
    }

    @discardableResult
    func addPhotoshopTemplate() -> UUID {
        let t = RadialTemplates.photoshop()
        settings.radialMenus += [t.main, t.tools]
        scheduleSave()
        return t.main.id
    }

    @discardableResult
    func addDodgeBurnTemplate() -> UUID {
        let m = RadialTemplates.dodgeBurn()
        settings.radialMenus.append(m)
        scheduleSave()
        return m.id
    }

    // MARK: Tablet tuşu kuralları

    func rules(for appID: String) -> [TabletKeyRule] { settings.tabletRules.filter { $0.appID == appID } }

    func updateRule(_ r: TabletKeyRule) {
        if let i = settings.tabletRules.firstIndex(where: { $0.id == r.id }) { settings.tabletRules[i] = r } else { settings.tabletRules.append(r) }
        rulesChanged()
    }

    func removeRule(_ id: UUID) {
        settings.tabletRules.removeAll { $0.id == id }
        rulesChanged()
    }

    func setTabletKeysEnabled(_ on: Bool) { settings.tabletKeysEnabled = on; rulesChanged() }

    private func rulesChanged() {
        keys.update(rules: settings.tabletRules, enabled: settings.tabletKeysEnabled)
        keys.setGuard(settings.keyGuard)
        scheduleSave()
    }

    func startLearning(for appID: String) {
        learningForApp = appID
        keys.setLearning(true)
        flash("Bir tablet tuşuna basın ya da kadranı bir tık çevirin…")
    }

    func cancelLearning() { learningForApp = nil; keys.setLearning(false) }

    private func learned(_ chord: KeyChord) {
        guard let app = learningForApp else { return }
        learningForApp = nil
        if settings.tabletRules.contains(where: { $0.appID == app && $0.trigger == chord && $0.layer == nil }) {
            flash("\(chord.displayName) için bu profilde zaten kural var"); return
        }
        updateRule(TabletKeyRule(appID: app, trigger: chord, label: "Tablet \(chord.displayName)"))
        flash("Yakalandı: \(chord.displayName)")
    }

    // MARK: Değiştirici kilidi ve kalem modu

    @Published var stickyModifiers: UInt64 = 0

    func toggleSticky(_ f: UInt64) { setSticky(stickyModifiers == f ? 0 : f) }

    func setSticky(_ f: UInt64) {
        stickyModifiers = f
        pipeline.stickyFlags = f
        flash(f == 0 ? "Değiştirici kilidi kapalı" : "Değiştirici kilidi: \(KeyChord(keyCode: 0, modifiers: f).modifierSymbols) (tekrar basınca kapanır)")
    }

    func setCycle(_ ids: [String]?) { settings.area.cycleIDs = ids; scheduleSave() }

    // MARK: Araç döngüleri

    func updateCycle(_ c: ToolCycle) {
        if let i = settings.toolCycles.firstIndex(where: { $0.id == c.id }) { settings.toolCycles[i] = c } else { settings.toolCycles.append(c) }
        scheduleSave()
    }

    func removeCycle(_ id: UUID) {
        settings.toolCycles.removeAll { $0.id == id }
        let ruleIDs = settings.tabletRules.filter { r in
            if case .cycleStep(let x, _) = r.tap { return x == id }; return false
        }.map(\.id)
        ruleIDs.forEach { removeRule($0) }
        scheduleSave()
    }

    func showPenViewer() { PenViewerWindow.show(model: self) }

    func togglePenMode() {
        let w = WacomSettingsModel.shared
        w.load(bridge)
        let next = w.s.mode == "Absl" ? "Rela" : "Absl"
        w.s.mode = next
        w.apply { try $0.setPenMode(next) }
        flash(next == "Rela" ? "Kalem: fare modu" : "Kalem: kalem modu")
    }

    func perform(_ c: CompanionCommand) {
        switch c {
        case .cycleMapArea: cycleMap()
        case .togglePipeline: setPipelineEnabled(!settings.pipelineEnabled)
        case .toggleSmoothing: toggleSmoothingForFront()
        case .mapActiveWindow: mapActiveWindow()
        case .selectMapRegion: selectMapRegion()
        case .togglePrecision: togglePrecision()
        case .restoreWacomArea: restoreWacomArea()
        case .toggleRecording: MotionRecorder.shared.toggleRecording()
        case .stopPlayback: MotionRecorder.shared.stopPlayback()
        case .clearStickyModifiers: setSticky(0)
        case .showTiltViewer: showPenViewer()
        case .smoothOff, .smoothStreamLine, .smoothStabilizer, .smoothMotionFilter, .smoothPulledString, .smoothOneEuro:
            if let m = c.smoothingMode { setSmoothingForFront(m) }
        case .smoothStronger: adjustSmoothingStrength(0.1)
        case .smoothWeaker: adjustSmoothingStrength(-0.1)
        case .togglePenOnly: setPenOnly(!penOnly)
        case .toggleKeyMap: KeyMapPanel.toggle(model: self)
        case .nextLayer, .layer1, .layer2, .layer3:
            layer = keys.layer
            flash("Katman \(layer)")
        }
    }

    // MARK: Wacom sağlık kontrolü

    func checkWacomHealth() {
        health.refresh()
        wacomNeedsRestart = health.ioManagerRestartedAfterDriver
    }

    /// Yalnız kalem: tablet tuşları ve kadranlar kilitli (oturumluk; yeniden açılınca kapalı başlar)
    @Published private(set) var penOnly = false
    func setPenOnly(_ on: Bool) {
        penOnly = on
        keys.setPenOnly(on)
        ToolHUD.show(L(on ? "Yalnız kalem: açık" : "Yalnız kalem: kapalı"), detail: L(on ? "Tablet tuşları ve kadranlar kilitli" : "Tuşlar yeniden çalışıyor"))
    }
    func setKeyGuard(_ m: KeyGuardMode) { settings.keyGuard = m; keys.setGuard(m); scheduleSave() }

    // MARK: Photoshop köprüsü
    @Published var photoshopConnected = false
    @Published var photoshopState = PhotoshopBridge.State()

    func startPhotoshopBridge() {
        let on = UserDefaults.standard.object(forKey: PhotoshopBridge.enabledKey) as? Bool ?? true
        if !on { PhotoshopBridge.shared?.stop(); PhotoshopBridge.shared = nil; photoshopConnected = false; return }
        guard PhotoshopBridge.shared == nil else { return }
        let b = PhotoshopBridge()
        b.onValues = { [runner] s in
            if let o = s.opacity { runner.syncBrushValue(.opacity, o) }
            if let f = s.flow { runner.syncBrushValue(.flow, f) }
        }
        b.onChange = { [weak self] connected, s in
            MainActor.assumeIsolated { self?.photoshopConnected = connected; self?.photoshopState = s }
        }
        PhotoshopBridge.shared = b
        b.start()
    }

    static let autoFixPressureKey = "autoFixPressure"
    private var lastPressureFix: Date?

    /// Basınç bekçisi: uç değiyor ama basınç gelmiyor. Ayar açıksa (varsayılan) sürücü yeniden başlatılır, 5 dakikada en fazla bir kez.
    func pressureLost() {
        let auto = UserDefaults.standard.object(forKey: Self.autoFixPressureKey) as? Bool ?? true
        let recent = lastPressureFix.map { Date().timeIntervalSince($0) < 300 } ?? false
        if auto, !recent, !restartingDriver {
            lastPressureFix = Date()
            ToolHUD.show(L("Basınç gelmiyor"), detail: L("Wacom sürücüsü yeniden başlatılıyor…"))
            restartWacomDriver()
        } else {
            pressureLostWarning = true
            ToolHUD.show(L("Basınç gelmiyor"), detail: L("Wacom sürücüsünü yeniden başlatın"))
            flash("Kalem basıncı gelmiyor; Wacom sürücüsünü yeniden başlatın")
        }
    }

    func restartWacomDriver() {
        restartingDriver = true
        flash("Wacom sürücüsü yeniden başlatılıyor…")
        health.restartDriver { [weak self] ok, msg in
            guard let self else { return }
            self.restartingDriver = false
            if ok { self.pressureLostWarning = false }
            self.checkWacomHealth()
            self.flash(ok ? "Wacom sürücüsü yeniden başlatıldı" : "Yeniden başlatılamadı: \(msg)")
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.refreshDriver() }
        }
    }

    // MARK: Sürücü köprüsü — alan haritalama

    func refreshDriver() {
        guard bridge.isDriverRunning else { driverStatus = "Wacom sürücüsü çalışmıyor"; return }
        bridge.async({ () -> (Int, Bool, String, WacomDriverBridge.MapRect, IntRect?, IntRect?) in
            let i = try self.bridge.tabletInfo()
            let tm = try? self.bridge.readTabletMap().intRect
            let full = (try? self.bridge.tabletSize()).map { IntRect(left: 0, top: 0, right: $0.width, bottom: $0.height) }
            return (i.model, i.connected, i.name, try self.bridge.readScreenMap(), tm, full)
        }) { [weak self] r in
            guard let self else { return }
            switch r {
            case .success(let (model, connected, name, map, tm, full)):
                self.currentTabletMap = tm; self.tabletFull = full
                self.currentScreenMap = map.intRect
                let clean = name.trimmingCharacters(in: CharacterSet(charactersIn: "\u{0}").union(.whitespaces))
                self.driverStatus = "\(clean) · \(connected ? "bağlı" : "bağlı değil") · model \(model)"
                self.mapTargets = MapTarget.all()
                // Smap okunurken sağ/alt 1 eksik gelir; 1 piksel tolerans
                self.currentMapID = self.mapTargets.first { t in
                    let r = WacomDriverBridge.MapRect(t.rect)
                    return abs(r.left - map.left) <= 1 && abs(r.top - map.top) <= 1 && abs(r.right - map.right) <= 1 && abs(r.bottom - map.bottom) <= 1
                }?.id
                self.fixMapOutsideDisplays(map.intRect)
            case .failure(let e):
                self.driverStatus = "Sürücüye erişilemedi: \(e.localizedDescription)"
            }
        }
    }

    /// Eşleme artık bağlı olmayan bir monitörü (ör. çıkarılmış harici ekran) kapsıyorsa kalem ekranın bir kısmına ulaşamaz
    /// ve tabletin bir bölümü boşa gider. Bu durumda bağlı ekranların tümüne yeniden eşlenir.
    private func fixMapOutsideDisplays(_ m: IntRect) {
        guard currentMapID == nil, precisionSaved == nil, m.isValid else { return }
        let union = MapTarget.displays().reduce(CGRect.null) { $0.union(CGDisplayBounds($1.0)) }
        guard !union.isNull else { return }
        let r = CGRect(x: m.left, y: m.top, width: m.width, height: m.height)
        let outside = r.width * r.height - r.intersection(union).width * r.intersection(union).height
        guard outside > 0.02 * r.width * r.height else { return }
        map(to: .allDisplays) { [weak self] ok in
            if ok { self?.flash("Kalem bağlı olmayan bir ekrana eşliydi; bağlı ekranlara yeniden eşlendi") }
        }
    }

    /// Hedefe eşler. Oranı koru açıksa tablet alanı hedefin en-boy oranına kırpılır.
    /// İlk değişiklikten önce Wacom'daki alan saklanır (bir kez).
    func map(to t: MapTarget, completion: ((Bool) -> Void)? = nil) {
        precisionSaved = nil
        let rect = WacomDriverBridge.MapRect(t.rect)
        let keep = settings.area.keepAspect
        let needOriginal = settings.area.originalScreen == nil
        let bridge = bridge
        bridge.async({ () -> (WacomDriverBridge.MapRect?, WacomDriverBridge.MapRect?, WacomDriverBridge.MapRect, WacomDriverBridge.MapRect) in
            let os = needOriginal ? try bridge.readScreenMap() : nil
            let ot = needOriginal ? try bridge.readTabletMap() : nil
            let size = try bridge.tabletSize()
            let full = WacomDriverBridge.MapRect(left: 0, top: 0, right: size.width, bottom: size.height)
            let tablet = keep ? WacomDriverBridge.MapRect(AreaMath.fit(tabletWidth: size.width, tabletHeight: size.height, aspect: rect.intRect.aspect)) : full
            return (os, ot, tablet, full)
        }) { [weak self] r in
            guard let self else { return }
            switch r {
            case .success(let (os, ot, tablet, _)):
                if let os, let ot {
                    self.settings.area.originalScreen = os.intRect
                    self.settings.area.originalTablet = ot.intRect
                    self.scheduleSave()
                }
                self.write(screen: rect, tablet: tablet, id: t.id, title: t.title, completion: completion)
            case .failure(let e):
                self.flash("Alan değiştirilemedi: \(e.localizedDescription)"); completion?(false)
            }
        }
    }

    private func write(screen: WacomDriverBridge.MapRect, tablet: WacomDriverBridge.MapRect?, id: String?, title: String,
                       completion: ((Bool) -> Void)? = nil) {
        bridge.applyMap(screen: screen, tablet: tablet) { [weak self] r in
            guard let self else { return }
            switch r {
            case .success(let n):
                self.currentMapID = id
                self.currentTabletMap = tablet?.intRect
                self.currentScreenMap = screen.intRect
                var crop = false
                if let t = tablet?.intRect, let f = self.tabletFull { crop = t.width < f.width || t.height < f.height }
                let note = crop ? " · oran korundu" : ""
                self.flash("Kalem alanı: " + title + note + " (\(n) profil)")
                completion?(true)
            case .failure(let e):
                self.flash("Alan değiştirilemedi: \(e.localizedDescription)"); completion?(false)
            }
        }
    }

    /// Yalnız tablet alanını değiştirir (ekran eşlemesi aynı kalır). `nil` = tüm yüzey.
    func setTabletArea(_ r: IntRect?) {
        guard let full = tabletFull else { flash("Tablet boyutu okunamadı"); return }
        let area = r ?? full
        let bridge = bridge
        bridge.async({ try bridge.setTabletArea(WacomDriverBridge.MapRect(area)) }) { [weak self] res in
            guard let self else { return }
            switch res {
            case .success:
                self.currentTabletMap = area
                self.flash(r == nil ? "Tablet alanı: tüm yüzey" : "Tablet alanı: özel \(area.width)×\(area.height)")
            case .failure(let e): self.flash("Tablet alanı yazılamadı: \(e.localizedDescription)")
            }
        }
    }

    /// Döngü: tüm ekranlar → her ekran → aktif pencere.
    func cycleMap() {
        var ts = MapTarget.all(); mapTargets = ts
        if let w = activeWindowTarget() { ts.append(w) }
        if let ids = settings.area.cycleIDs { ts = ids.compactMap { id in ts.first { $0.id == id } } }
        guard !ts.isEmpty else { return }
        let i = ts.firstIndex { $0.id == currentMapID } ?? -1
        map(to: ts[(i + 1) % ts.count])
    }

    func activeWindowTarget() -> MapTarget? {
        guard let pid = frontPID else { return nil }
        return MapTarget.activeWindow(pid: pid, appName: frontAppName)
    }

    func mapActiveWindow() {
        guard let t = activeWindowTarget() else { flash("\(frontAppName) için görünür pencere bulunamadı"); return }
        map(to: t)
    }

    func selectMapRegion() {
        if region.isActive { return }
        region.begin { [weak self] r in
            guard let self, let r else { self?.flash("Bölge seçimi iptal edildi"); return }
            self.map(to: .fixed(id: "region", title: "Seçili bölge \(Int(r.width))×\(Int(r.height))", r))
        }
    }

    /// Hassas mod: imlecin bulunduğu ekranın 1/ölçek kadarlık, imleç merkezli parçası tüm tablete (orana uygun) eşlenir.
    /// İkinci çağrı önceki alanı geri yükler.
    func togglePrecision() {
        if let saved = precisionSaved {
            precisionSaved = nil
            write(screen: saved.screen, tablet: saved.tablet, id: saved.id, title: "hassas mod kapalı")
            return
        }
        let m = NSEvent.mouseLocation
        let primaryTop = NSScreen.screens.first?.frame.maxY ?? 0
        let cg = CGPoint(x: m.x, y: primaryTop - m.y)
        guard let disp = MapTarget.displays().map({ CGDisplayBounds($0.0) }).first(where: { $0.contains(cg) }) else { return }
        let scale = settings.area.precisionScale
        let area = AreaMath.precision(around: cg.x, cg.y, in: WacomDriverBridge.MapRect(disp).intRect, scale: scale)
        let bridge = bridge, prevID = currentMapID
        bridge.async({ () -> (WacomDriverBridge.MapRect, WacomDriverBridge.MapRect, WacomDriverBridge.MapRect) in
            let size = try bridge.tabletSize()
            return (try bridge.readScreenMap(), try bridge.readTabletMap(),
                    WacomDriverBridge.MapRect(AreaMath.fit(tabletWidth: size.width, tabletHeight: size.height, aspect: area.aspect)))
        }) { [weak self] r in
            guard let self else { return }
            switch r {
            case .success(let (os, ot, tablet)):
                self.write(screen: WacomDriverBridge.MapRect(area), tablet: tablet, id: "precision",
                           title: "hassas mod ×\(String(format: "%g", scale))") { ok in
                    if ok { self.precisionSaved = (os, ot, prevID) }
                }
            case .failure(let e): self.flash("Hassas mod açılamadı: \(e.localizedDescription)")
            }
        }
    }

    /// Companion'ın ilk değişiklikten önce sakladığı Wacom alanını geri yazar.
    func restoreWacomArea() {
        guard let s = settings.area.originalScreen, let t = settings.area.originalTablet else {
            flash("Pro Center alanı hiç değiştirmedi; geri dönülecek bir şey yok"); return
        }
        precisionSaved = nil
        write(screen: WacomDriverBridge.MapRect(s), tablet: WacomDriverBridge.MapRect(t), id: nil, title: "Wacom ayarı geri yüklendi") { [weak self] ok in
            guard let self, ok else { return }
            self.settings.area.originalScreen = nil; self.settings.area.originalTablet = nil
            self.scheduleSave(); self.refreshDriver()
        }
    }

    func setKeepAspect(_ on: Bool) { settings.area.keepAspect = on; scheduleSave() }
    func setPrecisionScale(_ v: Double) { settings.area.precisionScale = v; scheduleSave() }

    // MARK: Kısayollar

    private func registerHotKeys() {
        let m = HotKeyCenter.ctrlOptCmd
        let list: [(Int, String, () -> Void)] = [
            (kVK_ANSI_M, "⌃⌥⌘M  Kalem alanını sıradaki ekrana geçir", { [weak self] in self?.cycleMap() }),
            (kVK_ANSI_K, "⌃⌥⌘K  Kalem işlemeyi aç/kapat", { [weak self] in
                guard let self else { return }; self.setPipelineEnabled(!self.settings.pipelineEnabled) }),
            (kVK_ANSI_L, "⌃⌥⌘L  Bu uygulamada yumuşatmayı aç/kapat", { [weak self] in self?.toggleSmoothingForFront() }),
            (kVK_ANSI_R, "⌃⌥⌘R  Bu uygulamanın radyal menüsünü aç", { [weak self] in self?.showRadialMenu() }),
            (kVK_ANSI_W, "⌃⌥⌘W  Kalem alanını aktif pencereye eşle", { [weak self] in self?.mapActiveWindow() }),
            (kVK_ANSI_B, "⌃⌥⌘B  Kalem alanı için bölge seç", { [weak self] in self?.selectMapRegion() }),
            (kVK_ANSI_F, "⌃⌥⌘F  Hassas modu aç/kapat", { [weak self] in self?.togglePrecision() }),
            (kVK_ANSI_H, "⌃⌥⌘H  Tuş haritasını göster/gizle", { [weak self] in if let self { KeyMapPanel.toggle(model: self) } }),
        ]
        for (k, label, a) in list where !hotkeys.register(keyCode: k, modifiers: m, label: label, action: a) {
            hotKeyFailures.append(label)
        }
    }

    func toggleSmoothingForFront() {
        var p = activeProfile
        if p.smoothing.mode == .off { p.smoothing.mode = p.smoothing.lastMode == .off ? .streamLine : p.smoothing.lastMode }
        else { p.smoothing.lastMode = p.smoothing.mode; p.smoothing.mode = .off }
        update(p)
        flash("\(p.displayName): yumuşatma \(p.smoothing.mode == .off ? "kapalı" : "açık")")
    }

    /// Ön plandaki uygulamanın profilinde sabitleme yöntemini seç (radyal menü, tuş).
    func setSmoothingForFront(_ m: SmoothingMode) {
        var p = activeProfile
        if m == .off { if p.smoothing.mode != .off { p.smoothing.lastMode = p.smoothing.mode } } else { p.smoothing.lastMode = m }
        p.smoothing.mode = m
        update(p)
        flash(m == .off ? L("Sabitleme kapalı") : String(format: L("Sabitleme: %@, güç %d%%"), L(Self.smoothingName(m)), Int((p.smoothing.strength * 100).rounded())))
    }

    func adjustSmoothingStrength(_ d: Double) {
        var p = activeProfile
        p.smoothing.strength = min(1, max(0, ((p.smoothing.strength + d) * 10).rounded() / 10))
        if p.smoothing.mode == .off { p.smoothing.mode = p.smoothing.lastMode == .off ? .streamLine : p.smoothing.lastMode }
        update(p)
        flash(String(format: L("Sabitleme: %@, güç %d%%"), L(Self.smoothingName(p.smoothing.mode)), Int((p.smoothing.strength * 100).rounded())))
    }

    static func smoothingName(_ m: SmoothingMode) -> String {
        switch m {
        case .off: return "Kapalı"
        case .streamLine: return "StreamLine"
        case .stabilizer: return "Sabitleme"
        case .motionFilter: return "Hareket filtresi"
        case .pulledString: return "İp çekme"
        case .oneEuro: return "Hıza duyarlı"
        }
    }

    // MARK: Bildirim

    func flash(_ s: String) {
        lastMessage = s
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            if self?.lastMessage == s { self?.lastMessage = nil }
        }
    }
}


/// Canlı kalem değerleri (basınç, eğim). Yalnız bunları gösteren küçük görünümler izler.
@MainActor
final class LiveStats: ObservableObject {
    static let shared = LiveStats()
    @Published private(set) var stats = EventPipeline.Stats()
    func update(_ s: EventPipeline.Stats) { if s != stats { stats = s } }
}
