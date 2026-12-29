import AppKit

struct BluetoothAccessory: Equatable {
    enum Kind: Equatable {
        case headset, mouse, keyboard, trackpad, speaker, controller, other

        init(_ text: String) {
            let type = text.lowercased()
            if type.contains("trackpad") || type.contains("touchpad") { self = .trackpad }
            else if type.contains("mouse") { self = .mouse }
            else if type.contains("keyboard") { self = .keyboard }
            else if type.contains("speaker") { self = .speaker }
            else if type.contains("head") || type.contains("earbud") || type.contains("airpods") { self = .headset }
            else if type.contains("gamepad") || type.contains("controller") { self = .controller }
            else { self = .other }
        }

        var symbolName: String {
            switch self {
            case .headset: return "headphones"
            case .mouse: return "computermouse"
            case .keyboard: return "keyboard"
            case .trackpad: return "rectangle.bottomthird.inset.filled"
            case .speaker: return "hifispeaker"
            case .controller: return "gamecontroller"
            case .other: return "radiowaves.left.and.right"
            }
        }
    }

    let name: String
    let kind: Kind
    let connected: Bool
    var level: Int?
    let left: Int?
    let right: Int?
    let chargingCase: Int?

    init(name: String, connected: Bool, info: [String: Any]) {
        self.name = name
        self.connected = connected
        let type = (info["device_minorType"] as? String) ?? ""
        let category = Kind(type)
        kind = category == .other ? Kind(name) : category
        func percentage(_ key: String) -> Int? {
            guard connected else { return nil }
            if let number = info[key] as? NSNumber {
                guard CFGetTypeID(number) != CFBooleanGetTypeID(), let value = Int(exactly: number.doubleValue),
                      (0...100).contains(value) else { return nil }
                return value
            }
            guard var raw = (info[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
            if raw.last == "%" { raw.removeLast() }
            guard let value = Int(raw.trimmingCharacters(in: .whitespaces)), (0...100).contains(value) else { return nil }
            return value
        }
        left = percentage("device_batteryLevelLeft")
        right = percentage("device_batteryLevelRight")
        chargingCase = percentage("device_batteryLevelCase")
        level = percentage("device_batteryLevelMain") ?? percentage("device_batteryLevel") ??
            [left, right].compactMap { $0 }.min()
    }

    var detail: String {
        guard connected else { return "未连接" }
        var parts = ["已连接"]
        if let left { parts.append("左 \(left)%") }
        if let right { parts.append("右 \(right)%") }
        if let chargingCase { parts.append("盒 \(chargingCase)%") }
        return parts.joined(separator: "  ·  ")
    }
}

struct BluetoothSnapshot: Equatable {
    let powered: Bool
    private(set) var devices: [BluetoothAccessory]
    var connectedCount: Int { devices.lazy.filter(\.connected).count }

    init?(_ data: Data) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sections = json["SPBluetoothDataType"] as? [[String: Any]], !sections.isEmpty else { return nil }
        var devices = [BluetoothAccessory]()
        var states = [String]()
        var recognized = false
        for section in sections {
            if let controller = section["controller_properties"] as? [String: Any],
               let state = controller["controller_state"] as? String {
                states.append(state)
                recognized = true
            }
            for (key, connected) in [("device_connected", true), ("device_not_connected", false)] {
                guard let rows = section[key] as? [[String: Any]] else { continue }
                recognized = true
                for row in rows {
                    for (name, value) in row {
                        guard let info = value as? [String: Any], !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                        devices.append(BluetoothAccessory(name: name, connected: connected, info: info))
                    }
                }
            }
        }
        guard recognized else { return nil }
        powered = states.isEmpty || states.contains { $0 != "attrib_off" }
        self.devices = powered ? devices.sorted {
            if $0.connected != $1.connected { return $0.connected }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        } : []
    }

    func uniqueLevel(for name: String) -> Int? {
        let matches = devices.filter { $0.connected && $0.name == name }
        return matches.count == 1 ? matches.first?.level : nil
    }

    // A power-source report has no reliable identity beyond the accessory name.
    // Never apply it to a disconnected device or one of several matching names.
    mutating func fillMissingLevels(accessories: () -> AccessoryPower = AccessoryPower.read,
                                    _ report: () -> String?) {
        let names = Dictionary(grouping: devices.filter(\.connected), by: \.name)
        let missing = devices.indices.filter { i in
            let item = devices[i]
            return item.connected && item.level == nil && names[item.name]?.count == 1
        }
        guard !missing.isEmpty else { return }
        let power = accessories()
        lazy var text = report()
        for i in missing {
            let name = devices[i].name
            devices[i].level = power.level(for: name) {
                text.flatMap { BluetoothOutput.percentage(for: name, in: $0) }
            }
        }
    }

    static func read() -> BluetoothSnapshot? {
        guard var result = BluetoothProfile.shared.current() else { return nil }
        result.fillMissingLevels {
            BluetoothOutput.report("/usr/bin/pmset", ["-g", "accps"]).map { String(decoding: $0, as: UTF8.self) }
        }
        return result
    }
}

/// The headset badge and the device page can request the same report on
/// expansion. Serialize those worker requests and briefly share the parsed
/// result. Never cache the raw report (which contains hardware addresses).
final class BluetoothProfile {
    static let shared = BluetoothProfile()
    private let queue = DispatchQueue(label: "local.nook.bluetooth.profile", qos: .utility)
    private var recent: BluetoothSnapshot?
    private let fetch: () -> Data?

    init(fetch: @escaping () -> Data? = {
        BluetoothOutput.report("/usr/sbin/system_profiler", BluetoothOutput.profileArguments)
    }) { self.fetch = fetch }

    func current() -> BluetoothSnapshot? {
        queue.sync {
            if let recent { return recent }
            guard let data = fetch(), let result = BluetoothSnapshot(data) else { return nil }
            recent = result
            queue.asyncAfter(deadline: .now() + 1) { [weak self] in self?.recent = nil }
            return result
        }
    }
}

/// Shared by the visible devices pages on all displays. No scanning when closed.
final class BluetoothDevices: NSObject {
    static let changed = Notification.Name("NookBluetoothDevicesChanged")
    private let read: () -> BluetoothSnapshot?
    private let queue = DispatchQueue(label: "local.nook.bluetooth", qos: .utility, autoreleaseFrequency: .workItem)
    private var viewers = Set<ObjectIdentifier>()
    private var scheduled: DispatchWorkItem?
    var onUpdate: ((BluetoothSnapshot) -> Void)?
    private(set) var loading = false
    private(set) var snapshot: BluetoothSnapshot?
    var devices: [BluetoothAccessory] { snapshot?.devices ?? [] }
    var message: String {
        if loading && snapshot == nil { return "正在读取蓝牙设备…" }
        guard let snapshot else { return "暂时无法读取设备，请点刷新重试" }
        return snapshot.powered ? "暂无蓝牙设备" : "蓝牙已关闭，可在系统设置中开启"
    }

    init(read: @escaping () -> BluetoothSnapshot? = BluetoothSnapshot.read) {
        self.read = read
        super.init()
    }
    deinit { scheduled?.cancel() }

    func setVisible(_ visible: Bool, for owner: AnyObject) {
        let id = ObjectIdentifier(owner)
        if visible {
            if viewers.insert(id).inserted && viewers.count == 1 { refresh() }
        } else if viewers.remove(id) != nil && viewers.isEmpty {
            scheduled?.cancel()
            scheduled = nil
            snapshot = nil
        }
    }

    func refresh() {
        guard !loading, !viewers.isEmpty else { return }
        scheduled?.cancel()
        loading = true
        announce()
        queue.async { [weak self, read] in
            let result = read()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.loading = false
                guard !self.viewers.isEmpty else { return }
                self.snapshot = result
                if let result { self.onUpdate?(result) }
                self.announce()
                guard !self.viewers.isEmpty else { return }
                let next = DispatchWorkItem { [weak self] in self?.refresh() }
                self.scheduled = next
                DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: next)
            }
        }
    }

    private func announce() {
        NotificationCenter.default.post(name: Self.changed, object: self)
    }
}
