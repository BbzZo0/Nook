import AppKit
import CoreAudio

/// A streaming five-band analyser. The tap supplies mono Float32 samples.
/// No FFT windows, arrays, locks, sample history or main-thread work in the IO callback.
final class BandMeter {
    private let coefficients: SIMD4<Float>
    private let window: Int
    private var filters = SIMD4<Float>.zero
    private var energy = SIMD8<Float>.zero
    private var envelope = SIMD8<Float>.zero
    private var frames = 0
    private(set) var packed: UInt64 = 0

    init(rate: Double) {
        func pole(_ hz: Double) -> Float { Float(1 - exp(-2 * .pi * hz / rate)) }
        coefficients = .init(pole(120), pole(390), pole(1400), pole(4600))
        window = max(1, Int(rate / 24))
    }

    /// Low-pass differences split the spectrum into bass, low mid, mid, upper mid and treble.
    /// Each 42 ms frame emits five 8-bit levels with fast attack and slower decay.
    func consume(_ samples: UnsafePointer<Float>, count: Int, stride: Int = 1) -> Bool {
        let previous = packed
        var state = filters
        var sums = energy
        var n = frames
        for i in 0..<count {
            let x = samples[i*stride]
            guard x.isFinite, abs(x) < 256 else { continue }
            state += coefficients * (SIMD4<Float>(repeating: x) - state)
            let split = SIMD8<Float>(state[0], state[1]-state[0], state[2]-state[1],
                                     state[3]-state[2], x-state[3], 0, 0, 0)
            sums += split * split
            n += 1
            if n >= window {
                finishFrame(sums)
                sums = .zero
                n = 0
            }
        }
        frames = n
        filters = state
        energy = sums
        return packed != previous
    }

    private func finishFrame(_ sums: SIMD8<Float>) {
        let gains = SIMD8<Float>(3.2, 4.6, 5.5, 8.4, 10, 0, 0, 0)
        var value: UInt64 = 0
        for band in 0..<5 {
            let rms = (sums[band] / Float(window)).squareRoot()
            // Soft compression leaves room for transients in loud masters.
            let power = max(0, (rms - 0.0003) * gains[band])
            let target = (power / (0.55 + power)).squareRoot()
            let coefficient: Float = target > envelope[band] ? 0.68 : 0.23
            envelope[band] += coefficient * (target - envelope[band])
            if envelope[band] < 0.012 { envelope[band] = 0 }
            value |= UInt64(envelope[band] * 255) << (band * 8)
        }
        packed = value
    }
}

struct MeterPlayer: Equatable {
    let pid: pid_t
    let bundle: String?
}

enum TapFailure: Error {
    case waitingForPlayer, permission, unavailable

    static func check(_ status: OSStatus) throws {
        if status == kAudioDevicePermissionsError { throw TapFailure.permission }
        if status != noErr { throw TapFailure.unavailable }
    }
}

protocol MeterSession: AnyObject {
    func setRunning(_ active: Bool) throws
}

@available(macOS 14.2, *)
private final class PlayerTap: MeterSession {
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var io: AudioDeviceIOProcID?
    private var running = false
    private let levels = DispatchSource.makeUserDataReplaceSource(queue: .main)
    private let callbackQueue = DispatchQueue(label: "local.nook.levels", qos: .userInteractive)

    private static func processes(pid: pid_t, bundle: String?) -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var list = [AudioObjectID](repeating: 0, count: Int(size)/MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &list) == noErr else { return [] }
        // Include render helpers for the current player only. Never open a global tap.
        return list.filter { id in
            var addr = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyPID,
                mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var pidSize = UInt32(MemoryLayout<pid_t>.size)
            var audioPID: pid_t = 0
            guard AudioObjectGetPropertyData(id, &addr, 0, nil, &pidSize, &audioPID) == noErr, audioPID > 0 else { return false }
            if audioPID == pid { return true }
            guard let bundle, !bundle.isEmpty,
                  let candidate = NSRunningApplication(processIdentifier: audioPID)?.bundleIdentifier else { return false }
            return candidate == bundle || candidate.lowercased().hasPrefix(bundle.lowercased() + ".helper")
        }
    }

    init(player: MeterPlayer, onLevel: @escaping (UInt64) -> Void) throws {
        levels.setEventHandler { [weak self] in
            guard let self else { return }
            onLevel(UInt64(self.levels.data) & 0xFF_FFFF_FFFF)
        }
        levels.resume()
        let ids = Self.processes(pid: player.pid, bundle: player.bundle)
        guard !ids.isEmpty else { throw TapFailure.waitingForPlayer }
        let description = CATapDescription(monoMixdownOfProcesses: ids)
        description.name = "Nook"
        description.isPrivate = true
        description.muteBehavior = .unmuted
        try TapFailure.check(AudioHardwareCreateProcessTap(description, &tap))

        var format = AudioStreamBasicDescription()
        var address = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        try TapFailure.check(AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &format))
        guard format.mFormatID == kAudioFormatLinearPCM, format.mBitsPerChannel == 32,
              format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              format.mSampleRate >= 8000 && format.mSampleRate < 768000 else { throw TapFailure.unavailable }
        let config: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Nook",
            kAudioAggregateDeviceUIDKey: "local.nook.meter.\(UUID().uuidString)",
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString,
                                                kAudioSubTapDriftCompensationKey: true]]
        ]
        try TapFailure.check(AudioHardwareCreateAggregateDevice(config as CFDictionary, &device))
        let meter = BandMeter(rate: format.mSampleRate)
        let signal = levels
        let status = AudioDeviceCreateIOProcIDWithBlock(&io, device, callbackQueue) { _, buffers, _, _, _ in
            guard buffers.pointee.mNumberBuffers > 0 else { return }
            let buffer = buffers.pointee.mBuffers
            guard let raw = buffer.mData else { return }
            let stride = max(1, Int(buffer.mNumberChannels))
            let count = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size / stride
            if meter.consume(raw.assumingMemoryBound(to: Float.self), count: count, stride: stride) {
                // A marker bit lets a zero/silent level cross a replace dispatch source.
                signal.replace(data: UInt(meter.packed) | (1 << 40))
            }
        }
        try TapFailure.check(status)
        guard io != nil else { throw TapFailure.unavailable }
    }

    func setRunning(_ active: Bool) throws {
        guard running != active, let io else { return }
        try TapFailure.check(active ? AudioDeviceStart(device, io) : AudioDeviceStop(device, io))
        running = active
    }

    deinit {
        levels.cancel()
        if let io {
            if running { AudioDeviceStop(device, io) }
            AudioDeviceDestroyIOProcID(device, io)
        }
        if device != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(device) }
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
    }
}

/// Confined to the tap queue. A stopped device can be reused across a hover.
/// Only reset a permission failure when the user switches the feature off.
final class MeterConnection {
    private var player: MeterPlayer?
    private var session: MeterSession?
    private var denied = false
    private var unavailable = false

    enum Result { case done, waitForPlayer }

    func update(_ next: MeterPlayer?, active: Bool, open: (MeterPlayer) throws -> MeterSession) -> Result {
        if player != next {
            session = nil
            player = next
            unavailable = false
        }
        guard let next, !denied, !unavailable else { return .done }
        do {
            if active && session == nil { session = try open(next) }
            try session?.setRunning(active)
        } catch TapFailure.waitingForPlayer {
            return .waitForPlayer
        } catch {
            session = nil
            if case TapFailure.permission = error { denied = true }
            else { unavailable = true }
        }
        return .done
    }

    func releaseIdleDevice() { session = nil }
}

/// One device shared by all displays. Keep changes on the main queue and
/// serialize hardware work, including a possible system consent dialog.
final class Rhythm {
    private let worker = DispatchQueue(label: "local.nook.tap", qos: .userInitiated)
    private var connection = MeterConnection() // worker only
    private var target: MeterPlayer?
    private var active = false
    private var enabled = true
    private var pending: DispatchWorkItem?
    private var delayed: DispatchWorkItem?
    var onLevel: ((UInt64) -> Void)?

    func follow(_ pid: pid_t?, bundle: String?, showing: Bool = true, enabled: Bool = true) {
        let next = pid.flatMap { enabled && $0 > 0 ? MeterPlayer(pid: $0, bundle: bundle) : nil }
        let run = next != nil && showing
        guard next != target || run != active || self.enabled != enabled else { return }
        target = next
        active = run
        self.enabled = enabled
        pending?.cancel()
        delayed?.cancel()
        onLevel?(0)
        if !enabled {
            // Don't cancel this reset even if the user immediately switches back on.
            worker.async { [weak self] in self?.connection = MeterConnection() }
            return
        }
        schedule(next, active: run, retry: false)
        if next != nil && !run {
            // A long expansion (e.g. a pinned panel) doesn't need an idle device.
            let release = DispatchWorkItem { [weak self] in self?.connection.releaseIdleDevice() }
            delayed = release
            worker.asyncAfter(deadline: .now() + 8, execute: release)
        }
    }

    private func schedule(_ next: MeterPlayer?, active: Bool, retry: Bool) {
        let job = DispatchWorkItem { [weak self] in
            guard let self, #available(macOS 14.2, *) else { return }
            let result = self.connection.update(next, active: active) { player in
                try PlayerTap(player: player) { [weak self] packed in
                    guard let self, self.active, self.target == player else { return }
                    self.onLevel?(packed)
                }
            }
            if result == .waitForPlayer && !retry {
                // Some players publish the song before they open their output.
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.active, self.target == next else { return }
                    self.schedule(next, active: true, retry: true)
                }
            }
        }
        pending = job
        if retry { worker.asyncAfter(deadline: .now() + 1.25, execute: job) }
        else { worker.async(execute: job) }
    }
}
