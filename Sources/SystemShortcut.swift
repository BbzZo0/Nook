import Carbon.HIToolbox

/// The system delivers only registered combinations. No event tap or keyboard monitor.
final class SystemShortcut {
    enum Binding: OSType {
        case search = 0x4E6F6F6B
        case hoverQuit = 0x4E6F6F51

        var code: UInt32 { UInt32(self == .search ? kVK_Space : kVK_ANSI_Q) }
        var modifiers: UInt32 { UInt32(self == .search ? cmdKey | shiftKey : cmdKey) }
    }

    private let binding: Binding
    private var generation: UInt32 = 0
    private var registration: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: () -> Void
    var active: Bool { registration != nil }

    init(_ binding: Binding, action: @escaping () -> Void) {
        self.binding = binding
        self.action = action
    }
    deinit { stop() }

    @discardableResult
    func start() -> Bool {
        guard registration == nil else { return true }
        let target = GetApplicationEventTarget()
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(target, { _, event, context in
            var key = EventHotKeyID()
            guard let context, let event,
                  GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                    nil, MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr
            else { return OSStatus(eventNotHandledErr) }
            let shortcut = Unmanaged<SystemShortcut>.fromOpaque(context).takeUnretainedValue()
            guard shortcut.active, key.signature == shortcut.binding.rawValue,
                  key.id == shortcut.generation else { return OSStatus(eventNotHandledErr) }
            shortcut.action()
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr else { return false }
        // A key press queued before mouseExited must not fire on the next hover.
        generation &+= 1
        let key = EventHotKeyID(signature: binding.rawValue, id: generation)
        guard RegisterEventHotKey(binding.code, binding.modifiers, key, target,
                                  OptionBits(kEventHotKeyExclusive), &registration) == noErr else {
            stop()
            return false
        }
        return true
    }

    func stop() {
        if let registration { UnregisterEventHotKey(registration); self.registration = nil }
        if let handler { RemoveEventHandler(handler); self.handler = nil }
    }
}
