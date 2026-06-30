import AppKit
import Carbon.HIToolbox

/// A permission-free global hotkey (⌃⌥⌘-Esc) that fires even when intentful isn't
/// focused — the dead-man's switch for enforcement. Uses Carbon's RegisterEventHotKey,
/// which needs no Accessibility/Input-Monitoring permission.
public final class PanicHotKey {
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private let onPanic: () -> Void

    public init(onPanic: @escaping () -> Void) {
        self.onPanic = onPanic

        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                      eventKind: UInt32(kEventHotKeyPressed))
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, _, userData in
            guard let userData else { return noErr }
            let me = Unmanaged<PanicHotKey>.fromOpaque(userData).takeUnretainedValue()
            DispatchQueue.main.async { me.onPanic() }
            return noErr
        }, 1, &eventType, selfPtr, &handlerRef)

        let hotKeyID = EventHotKeyID(signature: OSType(0x494E_544E), id: 1) // 'INTN'
        let mods = UInt32(controlKey | optionKey | cmdKey)
        RegisterEventHotKey(UInt32(kVK_Escape), mods, hotKeyID, GetApplicationEventTarget(), 0, &hotKeyRef)
    }

    deinit {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        if let handlerRef { RemoveEventHandler(handlerRef) }
    }
}
