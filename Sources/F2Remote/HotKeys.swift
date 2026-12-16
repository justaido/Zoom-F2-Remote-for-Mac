import Carbon.HIToolbox
import Foundation

/// System-wide shortcuts through Carbon hot keys (no Accessibility permission needed).
final class HotKeys {
    private var refs: [EventHotKeyRef?] = []
    private var actions: [UInt32: () -> Void] = [:]
    private var handler: EventHandlerRef?

    init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let me = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, ctx in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            let hk = Unmanaged<HotKeys>.fromOpaque(ctx!).takeUnretainedValue()
            DispatchQueue.main.async { hk.actions[id.id]?() }
            return noErr
        }, 1, &spec, me, &handler)
    }

    /// ⌥⌘ + key.
    func register(_ keyCode: Int, _ action: @escaping () -> Void) {
        let id = UInt32(actions.count + 1)
        actions[id] = action
        var ref: EventHotKeyRef?
        RegisterEventHotKey(UInt32(keyCode), UInt32(cmdKey | optionKey), EventHotKeyID(signature: OSType(0x4632524D), id: id), GetApplicationEventTarget(), 0, &ref)
        refs.append(ref)
    }
}
