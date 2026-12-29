import Foundation

struct LyricSheet {
    struct Line {
        var time: Double
        var text: String
        var translation: String?
    }
    private(set) var lines: [Line]
    private(set) var isBilingual: Bool
    static let limit = 512 * 1024

    init?(_ data: Data, translation: Data? = nil) {
        guard data.count <= Self.limit,
              let text = String(data: data, encoding: .utf8) ??
                (data.starts(with: [0xff, 0xfe]) || data.starts(with: [0xfe, 0xff]) ?
                    String(data: data, encoding: .utf16) : nil) else { return nil }
        var offset = 0
        var byTime = [Int: Int]()
        var parsed: [Line] = []
        var count = 0
        for raw in text.split(whereSeparator: \.isNewline) {
            guard raw.utf8.count <= 4096 else { continue }
            var part = raw.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\u{FEFF}")))[...]
            var stamps = [Int]()
            while part.first == "[", let end = part.firstIndex(of: "]") {
                let tag = part[part.index(after: part.startIndex)..<end]
                let pair = tag.split(separator: ":", maxSplits: 1)
                guard pair.count == 2 else { break }
                if pair[0].lowercased() == "offset", let ms = Int(pair[1]), (-600000...600000).contains(ms) {
                    offset = ms
                } else {
                    let time = pair[1].split(separator: ".", omittingEmptySubsequences: false)
                    guard (1...2).contains(time.count), let m = Int(pair[0]), (0...1440).contains(m),
                          let s = Int(time[0]), (0..<60).contains(s) else { break }
                    let fraction = time.count == 2 ? String(time[1]) : ""
                    guard fraction.count <= 3, fraction.utf8.allSatisfy({ (48...57).contains($0) }),
                          let ms = Int((fraction + "000").prefix(3)) else { break }
                    stamps.append((60*m+s)*1000+ms)
                }
                part = part[part.index(after: end)...]
            }
            count += stamps.count
            guard count <= 10000 else { return nil }
            let words = String(part.trimmingCharacters(in: .whitespaces).prefix(512))
            for stamp in stamps {
                if let index = byTime[stamp] {
                    // Local LRC often uses the same timestamp for both languages.
                    if parsed[index].text.isEmpty { parsed[index].text = words }
                    else if !words.isEmpty && words != "//" && words != parsed[index].text && parsed[index].translation == nil {
                        parsed[index].translation = words
                    }
                } else {
                    byTime[stamp] = parsed.count
                    parsed.append(Line(time: Double(stamp) / 1000, text: words))
                }
            }
        }
        guard parsed.contains(where: { !$0.text.isEmpty }) else { return nil }
        parsed.sort { $0.time < $1.time }
        if offset != 0 {
            // Preserve integer millisecond boundaries even for negative offsets.
            for i in parsed.indices {
                parsed[i].time = ((parsed[i].time * 1000).rounded() - Double(offset)) / 1000
            }
        }
        if let translation, let second = LyricSheet(translation) {
            Self.align(second.lines, to: &parsed)
        }
        lines = parsed
        isBilingual = lines.contains { $0.translation != nil }
    }

    // Pair translations by time, never by row number. Missing lines must not shift the rest of the song.
    private static func align(_ translated: [Line], to original: inout [Line]) {
        var index = 0
        var last = -1
        var bestDistance = Double.infinity
        for other in translated where !other.text.isEmpty && other.text != "//" {
            while index + 1 < original.count &&
                    abs(original[index+1].time - other.time) < abs(original[index].time - other.time) { index += 1 }
            let distance = abs(original[index].time - other.time)
            guard distance <= 0.35, !original[index].text.isEmpty, original[index].text != other.text else { continue }
            if last == index {
                guard distance < bestDistance else { continue }
            } else if original[index].translation != nil { continue }
            original[index].translation = other.text
            last = index
            bestDistance = distance
        }
    }

    func cue(_ clock: PlaybackTime, now: TimeInterval = Date().timeIntervalSince1970,
             advance: Double = 0) -> (text: String, translation: String?, delay: Double?) {
        guard clock.available else { return ("等待播放器提供进度", nil, nil) }
        let position = clock.position(at: now) + advance
        var lo = 0, hi = lines.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if lines[mid].time <= position { lo = mid+1 } else { hi = mid }
        }
        let next = lo < lines.count && clock.rate > 0 && lines[lo].time <= clock.duration + advance
            ? (lines[lo].time - position) / clock.rate : nil
        guard lo > 0 else { return ("", nil, next) }
        return (lines[lo-1].text, lines[lo-1].translation, next)
    }
}
