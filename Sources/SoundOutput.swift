import AppKit
import CoreAudio

/// Shared with the battery reader. All hardware calls run off the main thread.
enum AudioHardware {
    static func readIDs(_ device: AudioObjectID, _ key: AudioObjectPropertySelector,
                 _ scope: AudioObjectPropertyScope) -> [AudioObjectID]? {
        var address = AudioObjectPropertyAddress(mSelector: key, mScope: scope, mElement: 0)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr else { return nil }
        if size == 0 { return [] }
        guard size % 4 == 0 else { return nil }
        var ids = [AudioObjectID](repeating: 0, count: Int(size)/4)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &ids) == noErr else { return nil }
        return Array(ids.prefix(Int(size)/4))
    }
    static func number(_ device: AudioObjectID, _ key: AudioObjectPropertySelector,
                       _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> UInt32 {
        var address = AudioObjectPropertyAddress(mSelector: key, mScope: scope, mElement: 0)
        var size: UInt32 = 4, value: UInt32 = 0
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr ? value : 0
    }
    static func string(_ device: AudioObjectID, _ key: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: key, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout.size(ofValue: value))
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }
}

struct SoundOutput: Equatable {
    let id: AudioObjectID
    let uid: String
    let name: String
    let transport: UInt32

    var icon: String {
        switch transport {
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return "headphones"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: return "display"
        case kAudioDeviceTransportTypeAirPlay: return "airplayaudio"
        case kAudioDeviceTransportTypeUSB: return "cable.connector"
        default: return "speaker.wave.2"
        }
    }

    private static let system = AudioObjectID(kAudioObjectSystemObject)
    static func current() -> AudioObjectID {
        AudioHardware.number(system, kAudioHardwarePropertyDefaultOutputDevice)
    }

    static func read(_ id: AudioObjectID) -> Self? {
        guard id != kAudioObjectUnknown,
              AudioHardware.number(id, kAudioDevicePropertyDeviceIsAlive) != 0,
              AudioHardware.number(id, kAudioDevicePropertyIsHidden) == 0,
              AudioHardware.number(id, kAudioDevicePropertyDeviceCanBeDefaultDevice, kAudioObjectPropertyScopeOutput) != 0,
              AudioHardware.readIDs(id, kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput)?.isEmpty == false,
              let uid = AudioHardware.string(id, kAudioDevicePropertyDeviceUID), !uid.isEmpty,
              let name = AudioHardware.string(id, kAudioObjectPropertyName), !name.isEmpty else { return nil }
        return Self(id: id, uid: uid, name: name, transport: AudioHardware.number(id, kAudioDevicePropertyTransportType))
    }

    static func available() -> [Self] {
        let ids = AudioHardware.readIDs(system, kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal)
        return ids?.compactMap(read) ?? []
    }

    // Switch media output only. Never change microphone, system alert output or volume.
    private static func setDefault(_ id: AudioObjectID) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                  mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
        var device = id
        return AudioObjectSetPropertyData(system, &address, 0, nil, UInt32(MemoryLayout.size(ofValue: device)), &device) == noErr
    }

    enum Change { case current, disconnected, submitted, rejected }

    func select(read: (AudioObjectID) -> Self? = Self.read, current: () -> AudioObjectID = Self.current,
                write: (AudioObjectID) -> Bool = Self.setDefault) -> Change {
        // A device ID can be reused after hot unplug. Check the stable UID again.
        guard read(id)?.uid == uid else { return .disconnected }
        if current() == id { return .current }
        return write(id) ? .submitted : .rejected
    }

    static func menu(for outputs: [Self], current: AudioObjectID, choose: @escaping (Self) -> Void) -> NSMenu {
        let menu = NSMenu()
        menu.addItem(.sectionHeader(title: outputs.isEmpty ? "暂无可用声音输出" : "声音输出"))
        for device in outputs {
            let duplicated = outputs.contains { $0.name == device.name && $0.id != device.id }
            let title = duplicated ? "\(device.name) · \(device.id)" : device.name
            let item = ShelfAction(title, icon: device.icon) { choose(device) }
            item.state = device.id == current ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(ShelfAction("声音设置…", icon: "gearshape") {
            if let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") {
                NSWorkspace.shared.open(url)
            }
        })
        return menu
    }
}

private let routeQueue = DispatchQueue(label: "Nook.SoundOutput", qos: .userInitiated)

extension Dashboard {
    func chooseOutput(from anchor: NSView) {
        guard !readingOutputs else { return }
        readingOutputs = true
        routeQueue.async { [weak self, weak anchor] in
            let outputs = SoundOutput.available()
            let current = SoundOutput.current()
            DispatchQueue.main.async { [weak self, weak anchor] in
                guard let self else { return }
                readingOutputs = false
                guard let island, island.expanded, let anchor, !anchor.isHiddenOrHasHiddenAncestor,
                      anchor.window?.isVisible == true, anchor !== cover || cover.image != nil else { return }
                let menu = SoundOutput.menu(for: outputs, current: current) { [weak self] device in
                    self?.changeOutput(to: device)
                }
                menu.insertItem(.separator(), at: 0)
                let favorites = NSMenu()
                addFavoriteItems(to: favorites)
                for item in favorites.items.reversed() {
                    favorites.removeItem(item)
                    menu.insertItem(item, at: 0)
                }
                island.showAnchoredMenu(menu, anchor: anchor)
            }
        }
    }

    private func changeOutput(to device: SoundOutput) {
        routeQueue.async { [weak self] in
            let result = device.select()
            guard result != .current else { return }
            // Core Audio acknowledges a write before all drivers expose the new default.
            routeQueue.asyncAfter(deadline: .now() + (result == .submitted ? 0.45 : 0)) { [weak self] in
                let message: String
                if result == .disconnected { message = "设备已断开，请重新选择" }
                else if result == .submitted && SoundOutput.current() == device.id && SoundOutput.read(device.id)?.uid == device.uid {
                    message = "声音输出 · \(device.name)"
                } else { message = "未确认切换，请检查声音设置" }
                DispatchQueue.main.async { [weak self] in
                    guard let self, island?.expanded == true, !progress.isScrubbing, !showingNotice else { return }
                    notice(message)
                }
            }
        }
    }
}
