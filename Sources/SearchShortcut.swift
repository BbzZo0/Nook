import Carbon.HIToolbox

/// The system delivers just this combination. No event tap or keyboard monitor.
final class SearchShortcut {
    private static let signature: OSType = 0x4E6F6F6B
    private var registration: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: () -> Void
    var active: Bool { registration != nil }

    init(action: @escaping () -> Void) { self.action = action }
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
                                    nil, MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr,
                  key.signature == SearchShortcut.signature, key.id == 1 else { return OSStatus(eventNotHandledErr) }
            Unmanaged<SearchShortcut>.fromOpaque(context).takeUnretainedValue().action()
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr else { return false }
        let key = EventHotKeyID(signature: Self.signature, id: 1)
        guard RegisterEventHotKey(UInt32(kVK_Space), UInt32(cmdKey | shiftKey), key, target,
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
