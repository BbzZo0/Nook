import Foundation

/// MediaRemote sends a position and the time at which it was measured. Interpolate
/// between those events locally, even when the player only reports at track changes.
struct PlaybackTime: Equatable {
    var duration: TimeInterval = 0
    var elapsed: TimeInterval?
    var timestamp: TimeInterval = 0
    var rate: Double = 0
    var allowsSeek = true

    var available: Bool { duration.isFinite && duration > 0 && elapsed?.isFinite == true }
    var seekable: Bool { available && allowsSeek }

    func position(at now: TimeInterval = Date().timeIntervalSince1970) -> TimeInterval {
        guard available, let elapsed else { return 0 }
        let advance = max(0, now - timestamp) * rate
        return min(duration, max(0, elapsed + advance))
    }

    mutating func update(_ payload: [String: Any], playing: Bool?, now: TimeInterval = Date().timeIntervalSince1970) {
        func number(_ key: String) -> Double? {
            guard let value = (payload[key] as? NSNumber)?.doubleValue, value.isFinite else { return nil }
            return value
        }
        let previous = position(at: now)
        let hasPosition = payload["elapsedTimeMicros"] != nil
        let hasStamp = payload["timestampEpochMicros"] != nil
        if payload["durationMicros"] != nil {
            duration = (number("durationMicros") ?? 0) / 1_000_000
        }
        if hasPosition {
            elapsed = number("elapsedTimeMicros").map { $0 / 1_000_000 }
        }
        if hasPosition || hasStamp {
            timestamp = number("timestampEpochMicros").map { $0 / 1_000_000 } ?? now
        } else if elapsed != nil && (payload["playing"] != nil || payload["playbackRate"] != nil) {
            // Some players announce a pause/resume without a fresh timestamp.
            elapsed = previous
            timestamp = now
        }
        if playing == false { rate = 0 }
        else if let speed = number("playbackRate") { rate = max(0, speed) }
        else if playing == true && rate == 0 && payload["playing"] != nil { rate = 1 }
        if let commands = payload["supportedCommands"] as? [[String: Any]], !commands.isEmpty {
            let seek = commands.first { ($0["id"] as? Int) == 24 || ($0["name"] as? String) == "SeekToPlaybackPosition" }
            allowsSeek = seek != nil && seek?["enabled"] as? Bool != false
        } else if payload["supportedCommands"] != nil {
            allowsSeek = true
        }
    }
}
