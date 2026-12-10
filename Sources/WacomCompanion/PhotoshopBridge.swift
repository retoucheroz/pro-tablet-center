import CompanionCore
import Foundation
import Network

/// Photoshop köprüsü: Pro Center yalnız bu Mac'ten erişilebilen (127.0.0.1) bir WebSocket sunucusu açar;
/// Photoshop'taki "Pro Tablet Center Bridge" UXP eklentisi bağlanır (eklenti: PhotoshopPlugin/).
/// Eklenti etkin aracın opaklık / akış değerini ve etkin katmanı bildirir; Pro Center kadran adımlarını gerçek değerden başlatır.
/// Değer ayarlarken önce eklentiden doğrudan ayarlamasını ister; olmazsa (ya da bağlı değilse) rakam tuşlarına düşer.
final class PhotoshopBridge: @unchecked Sendable {
    static let port: UInt16 = 47913
    static let enabledKey = "photoshopBridgeEnabled"
    nonisolated(unsafe) static var shared: PhotoshopBridge?

    struct State: Equatable {
        var tool: String?
        var opacity: Int?
        var flow: Int?
        var layer: String?
    }

    /// Bağlantı / durum değişince (ana iş parçacığında)
    var onChange: ((Bool, State) -> Void)?
    /// Photoshop bildirdiği değerler (ActionRunner'a aktarılır; herhangi bir iş parçacığından)
    var onValues: ((State) -> Void)?

    private let queue = DispatchQueue(label: "WacomCompanion.PhotoshopBridge")
    private var listener: NWListener?
    private var conns: [ObjectIdentifier: NWConnection] = [:]
    private var pending: [Int: (Bool) -> Void] = [:]
    private var nextID = 1
    private(set) var state = State()
    var isConnected: Bool { queue.sync { !conns.isEmpty } }

    func start() {
        queue.async { [self] in
            guard listener == nil else { return }
            let params = NWParameters.tcp
            let ws = NWProtocolWebSocket.Options()
            ws.autoReplyPing = true
            params.defaultProtocolStack.applicationProtocols.insert(ws, at: 0)
            params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: Self.port)!)
            params.allowLocalEndpointReuse = true
            guard let l = try? NWListener(using: params) else { return }
            l.newConnectionHandler = { [weak self] c in self?.accept(c) }
            l.stateUpdateHandler = { [weak self] st in
                if case .failed = st { self?.queue.async { self?.listener?.cancel(); self?.listener = nil } }
            }
            l.start(queue: queue)
            listener = l
        }
    }

    func stop() {
        queue.async { [self] in
            listener?.cancel(); listener = nil
            conns.values.forEach { $0.cancel() }; conns.removeAll()
            failPending()
            notify()
        }
    }

    /// Değeri eklenti üzerinden ayarla. Bağlı değilse ya da eklenti 0,4 sn içinde başarıyla yanıtlamazsa `done(false)`.
    func set(_ v: BrushValue, _ percent: Int, done: @escaping (Bool) -> Void) {
        queue.async { [self] in
            guard let c = conns.values.first else { done(false); return }
            let id = nextID; nextID += 1
            pending[id] = done
            send(["type": "set", "id": id, "key": v.rawValue, "value": percent], on: c)
            queue.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.pending.removeValue(forKey: id)?(false) }
        }
    }

    // MARK: Bağlantılar (kuyruk üzerinde)

    private func accept(_ c: NWConnection) {
        let key = ObjectIdentifier(c)
        conns[key] = c
        c.stateUpdateHandler = { [weak self] st in
            switch st {
            case .failed, .cancelled:
                self?.queue.async {
                    self?.conns.removeValue(forKey: key)
                    if self?.conns.isEmpty == true { self?.failPending() }
                    self?.notify()
                }
            default: break
            }
        }
        c.start(queue: queue)
        receive(c)
        notify()
    }

    private func receive(_ c: NWConnection) {
        c.receiveMessage { [weak self] data, _, _, error in
            guard let self else { return }
            if let data, !data.isEmpty { self.handle(data) }
            if error == nil { self.receive(c) } else { c.cancel() }
        }
    }

    private func handle(_ data: Data) {
        guard let m = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let type = m["type"] as? String else { return }
        switch type {
        case "state":
            let s = State(tool: m["tool"] as? String, opacity: (m["opacity"] as? NSNumber)?.intValue,
                          flow: (m["flow"] as? NSNumber)?.intValue, layer: m["layer"] as? String)
            if s != state { state = s; onValues?(s); notify() }
        case "ack":
            if let id = (m["id"] as? NSNumber)?.intValue { pending.removeValue(forKey: id)?((m["ok"] as? Bool) ?? false) }
        case "hello":
            notify()
        default: break
        }
    }

    private func send(_ obj: [String: Any], on c: NWConnection) {
        guard let d = try? JSONSerialization.data(withJSONObject: obj) else { return }
        let meta = NWProtocolWebSocket.Metadata(opcode: .text)
        let ctx = NWConnection.ContentContext(identifier: "msg", metadata: [meta])
        c.send(content: d, contentContext: ctx, isComplete: true, completion: .contentProcessed { _ in })
    }

    private func failPending() {
        let p = pending; pending.removeAll()
        p.values.forEach { $0(false) }
    }

    private func notify() {
        let connected = !conns.isEmpty, s = state
        DispatchQueue.main.async { self.onChange?(connected, s) }
    }
}

import AppKit
import SwiftUI

/// Ayarlar: köprüyü aç/kapat, bağlantı durumu, eklentiyi yükleme yolu.
struct PhotoshopBridgeCard: View {
    @EnvironmentObject var model: AppModel
    @AppStorage(PhotoshopBridge.enabledKey) private var enabled = true

    /// Paketteki eklenti; geliştirme derlemesinde depo klasörü
    static var pluginURL: URL? {
        if let u = Bundle.main.resourceURL?.appendingPathComponent("PhotoshopPlugin"), FileManager.default.fileExists(atPath: u.path) { return u }
        return nil
    }

    var body: some View {
        SettingsCard(title: "Photoshop köprüsü") {
            Toggle("Photoshop eklentisiyle bağlantıya izin ver", isOn: $enabled)
                .onChange(of: enabled) { _, _ in model.startPhotoshopBridge() }
            HStack(spacing: 6) {
                Circle().fill(model.photoshopConnected ? Color.green : Color.secondary).frame(width: 8, height: 8)
                Text(model.photoshopConnected ? "Photoshop bağlı" : "Photoshop bağlı değil").font(.callout)
                if model.photoshopConnected {
                    let s = model.photoshopState
                    Text([s.opacity.map { L("Opaklık") + " %\($0)" }, s.flow.map { L("Akış") + " %\($0)" }, s.layer]
                        .compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                }
            }
            Text("Eklenti, Photoshop'taki etkin aracın opaklık ve akış değerini ve etkin katmanı Pro Center'a bildirir. Böylece kadranla opaklık/akış ayarı gerçek değerden başlar ve mümkünse doğrudan ayarlanır (katman opaklığına karışmaz). Bağlantı yalnız bu Mac içindedir (127.0.0.1:\(String(PhotoshopBridge.port))).")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text("Kurulum: Adobe UXP Developer Tools → Add Plugin → eklenti klasöründeki manifest.json → Load. Photoshop'ta Eklentiler → Pro Center panelini bir kez açın.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Eklenti klasörünü göster") {
                    if let u = Self.pluginURL { NSWorkspace.shared.activateFileViewerSelecting([u.appendingPathComponent("manifest.json")]) }
                }.disabled(Self.pluginURL == nil)
                Button("UXP Developer Tools'u aç") {
                    NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications/Adobe UXP Developer Tools/Adobe UXP Developer Tools.app"))
                }.disabled(!FileManager.default.fileExists(atPath: "/Applications/Adobe UXP Developer Tools/Adobe UXP Developer Tools.app"))
            }
        }
    }
}
