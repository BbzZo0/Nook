import AppKit
import ImageIO

/// Retain only the shared 96 px thumbnail between events.
struct MediaSnapshot {
    var title: String?
    var artist: String?
    var bundle: String?
    var parent: String?
    var pid: pid_t?
    var playing: Bool?
    var cover: CGImage?
    var time = PlaybackTime()

    mutating func update(_ line: Data) -> Bool {
        guard let event = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              event["type"] as? String == "data",
              let payload = event["payload"] as? [String: Any] else { return false }
        let diff = event["diff"] as? Bool == true
        let previous = cover
        if !diff { self = MediaSnapshot() }
        else if !payload.keys.contains(where: {
            switch $0 {
            case "title", "artist", "bundleIdentifier", "parentApplicationBundleIdentifier",
                 "processIdentifier", "playing", "artworkData", "durationMicros",
                 "elapsedTimeMicros", "timestampEpochMicros", "playbackRate", "supportedCommands": return true
            default: return false
            }
        }) { return false }
        if let value = payload["title"] { title = value as? String }
        if let value = payload["artist"] { artist = value as? String }
        if let value = payload["bundleIdentifier"] { bundle = value as? String }
        if let value = payload["parentApplicationBundleIdentifier"] { parent = value as? String }
        if let value = payload["processIdentifier"] { pid = (value as? NSNumber)?.int32Value }
        if let value = payload["playing"] { playing = (value as? NSNumber)?.boolValue }
        time.update(payload, playing: playing)
        if let value = payload["artworkData"] {
            let encoded = value as? String ?? ""
            let data = !encoded.isEmpty && encoded.utf8.count <= 8 * 1024 * 1024 ? Data(base64Encoded: encoded) : nil
            let decoded = data.flatMap { Picture.decode($0, maxEdge: 96) }
            // Players sometimes resend the same artwork on pause or seek.
            // Compare only decoded thumbnails on the reader queue, never the
            // full-size source or every playback tick.
            if let previous, let decoded,
               previous.width == decoded.width, previous.height == decoded.height,
               previous.bytesPerRow == decoded.bytesPerRow, previous.bitmapInfo == decoded.bitmapInfo,
               previous.bitsPerPixel == decoded.bitsPerPixel, previous.colorSpace == decoded.colorSpace,
               let a = previous.dataProvider?.data, let b = decoded.dataProvider?.data, CFEqual(a, b) {
                cover = previous
            } else {
                cover = decoded
            }
        }
        return true
    }
}

/// Split newline-delimited metadata without rescanning the accumulated artwork.
/// Drop an oversized message through its delimiter, then accept the very next one.
struct MediaLines {
    private var partial = Data()
    private var discarding = false
    let limit: Int

    init(limit: Int = 10 * 1024 * 1024) { self.limit = limit }

    mutating func consume(_ chunk: ArraySlice<UInt8>, receive: (Data) -> Void) {
        var bytes = chunk
        while !bytes.isEmpty {
            let end = bytes.firstIndex(of: 10) ?? bytes.endIndex
            if !discarding {
                let fragment = bytes[..<end]
                if partial.count + fragment.count > limit {
                    partial = Data()
                    discarding = true
                } else {
                    partial.append(contentsOf: fragment)
                }
            }
            guard end < bytes.endIndex else { break }
            if !discarding && !partial.isEmpty { receive(partial) }
            partial = Data()
            discarding = false
            bytes = bytes[(end + 1)...]
        }
    }
}

final class ArtworkFeed {
    private let process = Process()
    private let pipe = Pipe()
    private let reader = DispatchQueue(label: "local.nook.metadata", qos: .utility)
    private(set) var active = false
    var onSnapshot: ((MediaSnapshot) -> Void)?
    var disconnected: (() -> Void)?

    func start() {
        guard !active,
              let script = Bundle.main.url(forResource: "mediaremote-adapter", withExtension: "pl"),
              let framework = Bundle.main.privateFrameworksURL?.appendingPathComponent("MediaRemoteAdapter.framework"),
              FileManager.default.isExecutableFile(atPath: "/usr/bin/perl") else { return }
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = [script.path, framework.path, "stream", "--micros", "--debounce=85", "--allow-missing-title"]
        process.standardOutput = pipe
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return }
        active = true
        let handle = pipe.fileHandleForReading
        reader.async { [weak self] in
            var lines = MediaLines()
            var snapshot = MediaSnapshot()
            // Blocking read sleeps until a media notification arrives or the child exits.
            var bytes = [UInt8](repeating: 0, count: 16384)
            while true {
                let length = Darwin.read(handle.fileDescriptor, &bytes, 16384)
                if length < 0 && errno == EINTR { continue }
                guard length > 0 else { break }
                autoreleasepool {
                    lines.consume(bytes[..<length]) { line in
                        guard snapshot.update(line) else { return }
                        DispatchQueue.main.async { [weak self, snapshot] in
                            guard let self, self.active else { return }
                            self.onSnapshot?(snapshot)
                        }
                    }
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.active else { return }
                self.stop()
                self.disconnected?()
            }
        }
    }

    func stop() {
        active = false
        if process.isRunning { process.terminate() }
    }
    deinit { stop() }
}
