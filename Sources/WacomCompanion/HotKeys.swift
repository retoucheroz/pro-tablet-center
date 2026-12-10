import Carbon.HIToolbox
import Foundation

/// Sistem genelinde kısayol (izin gerektirmez). ExpressKey'ler Wacom Center'da bu kısayollara atanır.
final class HotKeyCenter {
    struct Binding { let id: UInt32; let keyCode: UInt32; let modifiers: UInt32; let label: String; let action: () -> Void }

    private var refs: [EventHotKeyRef?] = []
    private var actions: [UInt32: () -> Void] = [:]
    private(set) var bindings: [Binding] = []
    private var handler: EventHandlerRef?

    init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let me = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, ctx in
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &hk)
            let c = Unmanaged<HotKeyCenter>.fromOpaque(ctx!).takeUnretainedValue()
            DispatchQueue.main.async { c.actions[hk.id]?() }
            return noErr
        }, 1, &spec, me, &handler)
    }

    /// Kayıt başarısızsa (başka uygulama kullanıyor) false döner.
    @discardableResult
    func register(keyCode: Int, modifiers: Int, label: String, action: @escaping () -> Void) -> Bool {
        let id = UInt32(bindings.count + 1)
        var ref: EventHotKeyRef?
        let st = RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), EventHotKeyID(signature: OSType(0x5743_4D50), id: id),
                                     GetApplicationEventTarget(), 0, &ref)
        guard st == noErr else { return false }
        refs.append(ref); actions[id] = action
        bindings.append(Binding(id: id, keyCode: UInt32(keyCode), modifiers: UInt32(modifiers), label: label, action: action))
        return true
    }

    static let ctrlOptCmd = controlKey | optionKey | cmdKey
}
