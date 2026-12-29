import AppKit
import CoreAudio

struct BluetoothOutput: Equatable {
    let name: String
    let uid: String

    // Some headsets expose separate input/output endpoints. Only count live outputs.
    static func connected() -> [BluetoothOutput]? {
        func readIDs(_ device: AudioObjectID, _ key: AudioObjectPropertySelector,
                     _ scope: AudioObjectPropertyScope) -> [AudioObjectID]? {
            var address = AudioObjectPropertyAddress(mSelector: key, mScope: scope, mElement: 0)
            var size: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr else { return nil }
            if size == 0 { return [] }
            var ids = [AudioObjectID](repeating: 0, count: Int(size)/4)
            guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &ids) == noErr else { return nil }
            return ids
        }
        func number(_ device: AudioObjectID, _ key: AudioObjectPropertySelector) -> UInt32 {
            var address = AudioObjectPropertyAddress(mSelector: key, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
            var size: UInt32 = 4, value: UInt32 = 0
            return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr ? value : 0
        }
        func string(_ device: AudioObjectID, _ key: AudioObjectPropertySelector) -> String? {
            var address = AudioObjectPropertyAddress(mSelector: key, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
            var value: Unmanaged<CFString>?
            var size = UInt32(MemoryLayout.size(ofValue: value))
            guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr else { return nil }
            return value?.takeRetainedValue() as String?
        }
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard let devices = readIDs(system, kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal) else { return nil }
        let preferred = number(system, kAudioHardwarePropertyDefaultOutputDevice)
        var outputs = [BluetoothOutput]()
        for id in devices {
            let type = number(id, kAudioDevicePropertyTransportType)
            guard type == kAudioDeviceTransportTypeBluetooth || type == kAudioDeviceTransportTypeBluetoothLE,
                  number(id, kAudioDevicePropertyDeviceIsAlive) != 0,
                  readIDs(id, kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput)?.isEmpty == false,
                  let name = string(id, kAudioObjectPropertyName), !name.isEmpty else { continue }
            let output = BluetoothOutput(name: name, uid: string(id, kAudioDevicePropertyDeviceUID) ?? name)
            outputs.insert(output, at: id == preferred ? 0 : outputs.count)
        }
        return outputs
    }

    // Match the full accessory name. Never show another device's battery.
    static func percentage(for name: String, in report: String) -> Int? {
        let prefix = "-" + name + " (id="
        var matches = [Int]()
        for line in report.components(separatedBy: .newlines) {
            let entry = line.trimmingCharacters(in: .whitespaces)
            guard entry.hasPrefix(prefix), !entry.contains("present: false"),
                  let end = entry.dropFirst(prefix.count).firstIndex(of: ")") else { continue }
            let tail = entry[entry.index(after: end)...].trimmingCharacters(in: .whitespaces)
            guard let percent = tail.firstIndex(of: "%"),
                  let value = Int(tail[..<percent]), (0...100).contains(value) else { continue }
            matches.append(value)
        }
        return matches.count == 1 ? matches.first : nil
    }

    // Some third-party headphones are listed only in the local Bluetooth report.
    // Ignore remembered devices, charging cases, unknown percentages and duplicate names.
    static func profileLevel(for name: String, data: Data) -> Int? {
        BluetoothSnapshot(data)?.uniqueLevel(for: name)
    }

    static let profileArguments = ["SPBluetoothDataType", "-json", "-timeout", "5"]

    static func report(_ path: String, _ arguments: [String]) -> Data? {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.environment = ["LC_ALL": "C"]
        do { try process.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? data : nil
    }

    func battery(accessories: () -> AccessoryPower = AccessoryPower.read,
                 report: ((String, [String]) -> Data?)? = nil) -> Int? {
        let profile: BluetoothSnapshot?
        if let report {
            profile = report("/usr/sbin/system_profiler", Self.profileArguments).flatMap(BluetoothSnapshot.init)
        } else {
            profile = BluetoothProfile.shared.current()
        }
        if let profile {
            let matching = profile.devices.filter { $0.connected && $0.name == name }
            guard profile.powered && matching.count <= 1 else { return nil }
            if let level = matching.first?.level { return level }
        }
        // A live output can be missing from the report on some third-party headsets.
        return accessories().level(for: name) {
            guard let data = (report ?? Self.report)("/usr/bin/pmset", ["-g", "accps"]) else { return nil }
            return Self.percentage(for: name, in: String(decoding: data, as: UTF8.self))
        }
    }
}

struct OutputChanges {
    private var known: Set<String>?
    mutating func added(_ outputs: [BluetoothOutput]) -> BluetoothOutput? {
        let previous = known
        known = Set(outputs.map(\.uid))
        guard let previous else { return nil } // don't announce existing devices at launch
        return outputs.first { !previous.contains($0.uid) }
    }
}

final class Headphones {
    private let queue = DispatchQueue(label: "local.nook.headphones", qos: .utility, autoreleaseFrequency: .workItem)
    private let system = AudioObjectID(kAudioObjectSystemObject)
    private var addresses = [AudioObjectPropertyAddress]()
    private var listener: AudioObjectPropertyListenerBlock?
    private var changes = OutputChanges()
    private var pending: DispatchWorkItem?
    private var refresh: DispatchWorkItem?
    private let persistent: Bool
    private let alerts: Bool
    private var primary: BluetoothOutput?
    private var showingDetails = false // main queue
    private var expanded = false       // worker queue
    private var lastRead = -Double.infinity
    private var lastSuccess = -Double.infinity
    private var missedLevels = 0
    private var missedRoutes = 0
    private let uptime: () -> TimeInterval
    private var ambiguity = false
    private let outputs: () -> [BluetoothOutput]?
    private let readLevel: (BluetoothOutput) -> Int?
    var onNotice: ((IslandNotice) -> Void)?
    var onCharge: ((HeadsetCharge?) -> Void)?

    init(persistent: Bool = true, alerts: Bool = true,
         uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         outputs: @escaping () -> [BluetoothOutput]? = BluetoothOutput.connected,
         readLevel: @escaping (BluetoothOutput) -> Int? = { $0.battery() }) {
        self.uptime = uptime
        self.outputs = outputs
        self.readLevel = readLevel
        self.persistent = persistent
        self.alerts = alerts
    }

    func start() {
        guard listener == nil else { return }
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self else { return }
            self.pending?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.scan(manual: false) }
            self.pending = work
            self.queue.asyncAfter(deadline: .now() + 0.65, execute: work)
        }
        listener = block
        for key in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice] {
            var address = AudioObjectPropertyAddress(mSelector: key, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
            if AudioObjectAddPropertyListenerBlock(system, &address, queue, block) == noErr { addresses.append(address) }
        }
        queue.async { [weak self] in self?.scan(manual: false) }
    }

    func showCurrent() { queue.async { [weak self] in self?.scan(manual: true) } }

    func setExpanded(_ value: Bool) {
        guard persistent, showingDetails != value else { return }
        showingDetails = value
        queue.async { [weak self] in
            guard let self else { return }
            self.expanded = value
            guard self.primary != nil else { return }
            let age = max(0, self.uptime() - self.lastRead)
            if value && age >= 8 {
                self.scan(manual: false, periodic: true)
            } else if value && age.isFinite && self.missedLevels == 0 && self.missedRoutes == 0 {
                self.schedule(in: max(1, 20 - age))
            }
        }
    }

    private func scan(manual: Bool, periodic: Bool = false) {
        if !manual && !periodic { pending = nil }
        guard let outputs = outputs() else {
            // A failed Core Audio query is not a disconnect.
            missedRoutes += 1
            if missedRoutes >= 3 {
                primary = nil
                publish(nil)
            }
            schedule(in: missedRoutes < 3 ? 2 : 30)
            if manual {
                DispatchQueue.main.async { [weak self] in self?.onNotice?(.shareIssue("暂时无法读取耳机状态")) }
            }
            return
        }
        // Route changes can briefly remove the entire list of audio endpoints.
        // Confirm once before dropping the current ring or announcing a reconnect.
        if outputs.isEmpty, primary != nil, persistent, !manual, missedRoutes == 0 {
            missedRoutes = 1
            schedule(in: 1.5)
            return
        }
        missedRoutes = 0
        let added = changes.added(outputs)
        let primary = outputs.first
        let duplicate = primary.map { device in outputs.filter { $0.name == device.name }.count > 1 } ?? false
        let switched = primary != self.primary || duplicate != ambiguity
        ambiguity = duplicate
        self.primary = primary
        if switched || primary == nil {
            lastSuccess = -Double.infinity
            missedLevels = 0
            publish(nil)
        }
        if primary == nil { refresh?.cancel(); refresh = nil }
        let announce = manual ? primary : (alerts ? added : nil)
        var readings = [String: Int?]()
        func battery(_ device: BluetoothOutput) -> Int? {
            if let cached = readings[device.uid] { return cached }
            let unique = outputs.filter { $0.name == device.name }.count == 1
            let level = unique ? readLevel(device) : nil
            readings[device.uid] = .some(level)
            return level
        }
        if persistent, let primary, switched || periodic || manual || refresh == nil {
            let level = battery(primary)
            lastRead = uptime()
            let interval: TimeInterval = expanded ? 20 : 60
            if let level {
                missedLevels = 0
                lastSuccess = lastRead
                publish(HeadsetCharge(name: primary.name, level: level))
                schedule(in: interval)
            } else {
                // Leave the latest displayed reading alone, including a more
                // recent refresh from the devices page. Never carry it to a
                // different UID or keep a stale percentage indefinitely.
                missedLevels += 1
                let remaining = 180 - (lastRead - lastSuccess)
                if remaining <= 0 { publish(nil) }
                let retry = !duplicate && missedLevels <= 2 ? 8 : interval
                schedule(in: remaining > 0 ? min(retry, remaining) : retry)
            }
        }
        if let device = announce {
            let message = IslandNotice.headphones(device.name, battery(device))
            DispatchQueue.main.async { [weak self] in self?.onNotice?(message) }
        } else if manual { DispatchQueue.main.async { [weak self] in self?.onNotice?(.disconnected) } }
    }

    private func publish(_ value: HeadsetCharge?) {
        DispatchQueue.main.async { [weak self] in self?.onCharge?(value) }
    }

    private func schedule(in delay: TimeInterval) {
        guard persistent else { return }
        refresh?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.scan(manual: false, periodic: true) }
        refresh = work
        queue.asyncAfter(deadline: .now()+delay, execute: work)
    }

    deinit {
        if let listener {
            for var address in addresses { AudioObjectRemovePropertyListenerBlock(system, &address, queue, listener) }
        }
        pending?.cancel()
        refresh?.cancel()
    }
}
