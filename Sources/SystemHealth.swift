import AppKit

enum SystemIssue: Equatable {
    case cpu(Int)
    case disk(UInt64)
    case pressure(critical: Bool)
    case growth(String, UInt64)

    // Keep the cooldown across display, Space and sleep transitions.
    var cooldownKey: String {
        switch self {
        case .cpu: return "cpu"
        case .disk: return "disk"
        case .pressure(let critical): return critical ? "critical" : "warning"
        case .growth: return "growth"
        }
    }
    var title: String {
        switch self {
        case .cpu: return "CPU 持续高负载"
        case .disk: return "磁盘空间不足"
        case .pressure(let critical): return critical ? "内存压力过高" : "内存压力升高"
        case .growth(let app, _): return "\(app) 内存增长较快"
        }
    }

    var detail: String {
        switch self {
        case .cpu(let percent): return "整机占用 \(percent)% · 已持续 1 分钟"
        case .disk(let bytes): return "主目录所在磁盘剩余 " + Self.size(bytes)
        case .pressure: return "可在活动监视器中查看内存占用"
        case .growth(_, let bytes): return "主进程短时增加 " + Self.size(bytes)
        }
    }
    var icon: String {
        switch self {
        case .cpu: return "cpu"
        case .disk: return "internaldrive"
        case .pressure, .growth: return "memorychip"
        }
    }
    private static func size(_ bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .file)
    }
}

/// Small, bounded state machine. Alert once per episode with extra recovery
/// headroom, so values hovering at a threshold don't generate repeated banners.
struct HealthSignals {
    struct ProcessSample {
        let pid: pid_t
        let started: UInt64
        let name: String
        let footprint: UInt64
    }

    private struct History {
        let started: UInt64
        var points: [(time: TimeInterval, bytes: UInt64)] = []
        var previousSpike = false
        var lastAlert = -TimeInterval.infinity
    }

    private var histories = [pid_t: History]()
    private var highSince: TimeInterval?
    private var lastSample: TimeInterval?
    private var cpuReported = false
    private var lowDisk = false
    private var pressureLevel = 0
    private var lastPressure = -TimeInterval.infinity

    mutating func cpu(_ busy: Double, since start: TimeInterval, now: TimeInterval) -> SystemIssue? {
        guard now > start, now-start <= 30 else {
            highSince = nil
            return nil
        }
        if busy < 0.80 { cpuReported = false }
        guard busy >= 0.90 else { highSince = nil; return nil }
        if highSince == nil { highSince = start }
        guard !cpuReported, now - (highSince ?? now) >= 60 else { return nil }
        cpuReported = true
        return .cpu(Int((busy * 100).rounded()))
    }

    mutating func disk(free: UInt64, total: UInt64) -> SystemIssue? {
        let limit = min(total / 20, 10 * 1_024 * 1_024 * 1_024)
        if free > limit + limit / 4 { lowDisk = false }
        guard !lowDisk, free < limit else { return nil }
        lowDisk = true
        return .disk(free)
    }

    mutating func pressure(_ event: DispatchSource.MemoryPressureEvent, now: TimeInterval) -> SystemIssue? {
        let level = event.contains(.critical) ? 2 : (event.contains(.warning) ? 1 : 0)
        let prior = pressureLevel
        pressureLevel = level
        guard level > prior, (level == 2 && prior == 1) || now-lastPressure >= 300 else { return nil }
        lastPressure = now
        return .pressure(critical: level == 2)
    }

    mutating func applications(_ samples: [ProcessSample], now: TimeInterval) -> SystemIssue? {
        if let previous = lastSample, now-previous > 100 { histories.removeAll() }
        lastSample = now
        let active = Set(samples.map(\.pid))
        histories = histories.filter { active.contains($0.key) }
        var largest: (pid: pid_t, name: String, gain: UInt64)?
        let gib: UInt64 = 1 << 30
        for sample in samples {
            var h = histories[sample.pid] ?? History(started: sample.started)
            if h.started != sample.started { h = History(started: sample.started) }
            h.points.removeAll { now-$0.time > 300 }
            let baseline = h.points.map(\.bytes).min() ?? sample.footprint
            let gain = sample.footprint - min(sample.footprint, baseline)
            let spike = sample.footprint >= 2 * gib && gain >= gib
            if spike, h.previousSpike, now-h.lastAlert >= 1800, gain > (largest?.gain ?? 0) {
                largest = (sample.pid, sample.name, gain)
            }
            h.previousSpike = spike
            h.points.append((now, sample.footprint))
            if h.points.count > 6 { h.points.removeFirst() }
            histories[sample.pid] = h
        }
        guard let largest else { return nil }
        histories[largest.pid]?.lastAlert = now
        return .growth(largest.name, largest.gain)
    }
}

/// Created once for the application, independent of display count. No subprocess,
/// per-window timer or persisted process history.
final class SystemHealthWatch {
    private let queue = DispatchQueue(label: "local.nook.health", qos: .utility)
    private let pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)
    private let timer = DispatchSource.makeTimerSource(queue: .main)
    private var signals = HealthSignals()
    private var tick = 0
    private var lastCPU: (ticks: [UInt32], time: TimeInterval)?
    private var sampling = false
    private let notify: (SystemIssue) -> Void

    init(notify: @escaping (SystemIssue) -> Void) {
        self.notify = notify
        pressure.setEventHandler { [weak self] in
            guard let self, let issue = self.signals.pressure(self.pressure.data, now: ProcessInfo.processInfo.systemUptime) else { return }
            self.notify(issue)
        }
        pressure.activate()
        timer.schedule(deadline: .now(), repeating: .seconds(15), leeway: .seconds(2))
        timer.setEventHandler { [weak self] in self?.sample() }
        timer.activate()
    }
    deinit { timer.cancel(); pressure.cancel() }

    static func ticks() -> [UInt32]? {
        var cpu = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: cpu) / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &cpu) { p in
            p.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return [cpu.cpu_ticks.0, cpu.cpu_ticks.1, cpu.cpu_ticks.2, cpu.cpu_ticks.3]
    }

    static func load(before: [UInt32], after: [UInt32]) -> Double? {
        guard before.count == 4, after.count == 4 else { return nil }
        let delta = zip(after, before).map { Double($0 &- $1) }
        let total = delta.reduce(0,+)
        return total > 0 ? 1 - delta[Int(CPU_STATE_IDLE)] / total : nil
    }

    static func readApp(pid: pid_t, name: String) -> HealthSignals.ProcessSample? {
        var info = rusage_info_v2()
        let result = withUnsafeMutablePointer(to: &info) { p in
            p.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V2, $0)
            }
        }
        guard result == 0, info.ri_phys_footprint > 0 else { return nil }
        return .init(pid: pid, started: info.ri_proc_start_abstime, name: name, footprint: info.ri_phys_footprint)
    }

    static func disk() -> (free: UInt64, total: UInt64)? {
        let volume = FileManager.default.homeDirectoryForCurrentUser
        guard let values = try? volume.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey,
                                                                 .volumeAvailableCapacityForImportantUsageKey]),
              let total = values.volumeTotalCapacity, total > 0,
              let free = values.volumeAvailableCapacityForImportantUsage ?? values.volumeAvailableCapacity.map(Int64.init),
              free >= 0 else { return nil }
        return (UInt64(free), UInt64(total))
    }

    private func sample() {
        guard !sampling else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if let ticks = Self.ticks() {
            if let previous = lastCPU, let busy = Self.load(before: previous.ticks, after: ticks),
               let issue = signals.cpu(busy, since: previous.time, now: now) { notify(issue) }
            lastCPU = (ticks, now)
        }
        let readDisk = tick == 0
        let readApps = tick % 4 == 0
        tick = (tick + 1) % 20
        guard readApps else { return }
        let apps = NSWorkspace.shared.runningApplications.compactMap { app -> (pid_t,String)? in
            guard app.activationPolicy == .regular, let name = app.localizedName else { return nil }
            return (app.processIdentifier, name)
        }
        sampling = true
        queue.async { [weak self] in
            let samples = apps.compactMap { Self.readApp(pid: $0.0, name: $0.1) }
            let space = readDisk ? Self.disk() : nil
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.sampling = false
                if let space, let issue = self.signals.disk(free: space.free, total: space.total) { self.notify(issue) }
                if let issue = self.signals.applications(samples, now: now) { self.notify(issue) }
            }
        }
    }
}
