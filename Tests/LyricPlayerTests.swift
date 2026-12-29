import AppKit

extension NookTests {
    static func testLyricPlayers() throws {
        let track = Track(title: "A+B", subtitle: "Artist 1 / Artist 2")
        func song(_ source: String, _ duration: Double = 180) -> LyricSong {
            LyricSong(track: track, source: source, duration: duration)!
        }
        let qq = song("com.tencent.QQMusicMac")
        let kg = song("com.kugou.mac.Music")
        let spotify = song("com.spotify.client")
        let apple = song("com.apple.Music")
        precondition(qq.player == .qq && kg.player == .kugou && spotify.player == .spotify && apple.player == .apple)
        precondition(song("com.apple.Safari").player == .browser && song("com.microsoft.edgemac").player == .browser)
        precondition(LyricPlayer(bundle: "com.tencent.QQMusicMac.fake") == nil)
        precondition(LyricSong(track: Track(title: "https://invalid.local", subtitle: "A"), source: "com.apple.Safari", duration: 1) == nil)
        precondition(qq.matches(title: "A+B", artist: "Artist 2, Artist 1", seconds: 181))
        precondition(!qq.matches(title: "A+B (Live)", artist: track.subtitle, seconds: 180))
        precondition(!qq.matches(title: "A+B", artist: track.subtitle, seconds: 183))
        precondition(qq.identifier() == nil)

        let sample = Data(#"{"code":200,"lrc":{"lyric":"[00:00]A\n[00:01]B\n[00:02]C\n[00:03]D\n[00:04]E"},"tlyric":{"lyric":"[00:00.05]甲\n[00:02.10]丙\n[00:03]//\n[00:04]E"}}"#.utf8)
        guard case .ready(let parsed) = NetEaseLyrics.parse(sample) else { preconditionFailure() }
        precondition(parsed.isBilingual && parsed.lines.map(\.translation) == ["甲", nil, "丙", nil, nil])
        let clock = PlaybackTime(duration: 30, elapsed: 0.8, timestamp: 100, rate: 2)
        precondition(parsed.cue(clock, now: 100, advance: 0.2).text == "B")
        let late = parsed.cue(clock, now: 100, advance: -0.2)
        precondition(late.text == "A" && abs(late.delay! - 0.2) < 0.00001)

        // Simulate all requests offline, including explicit fallback consent.
        let original = Data("[00:00]A".utf8).base64EncodedString()
        let translated = Data("[00:00]甲".utf8).base64EncodedString()
        final class Recorder { var hosts = [String](); var done = false }
        let record = Recorder()
        let providers = LyricProviders { request in
            let url = request.url!
            precondition(url.scheme == "https" && !request.httpShouldHandleCookies && request.httpBody == nil)
            precondition(!url.absoluteString.contains("180") && !url.absoluteString.contains("duration"))
            let host = url.host!
            let text: String
            switch host {
            case "c.y.qq.com":
                precondition(url.absoluteString.contains("A%2BB"))
                text = #"{"data":{"song":{"itemlist":[{"name":"A+B","singer":"Artist 1/Artist 2","id":"9"}]}}}"#
            case "u.y.qq.com":
                text = """
                {"info":{"code":0,"data":{"track_info":{"id":9,"title":"A+B","interval":180,"singer":[{"name":"Artist 1"},{"name":"Artist 2"}]}}},
                "lyric":{"code":0,"data":{"songID":9,"lyric":"\(original)","trans":"\(translated)"}}}
                """
            case "lyrics.kugou.com" where url.path == "/search":
                text = """
                {"candidates":[{"id":"1","accesskey":"a","song":"A+B","singer":"Artist 1、Artist 2","duration":20000},
                {"id":"3","accesskey":"b","song":"A+B","singer":"Artist 1、Artist 2","duration":180100}]}
                """
            case "lyrics.kugou.com":
                precondition(url.query!.contains("id=3") && url.query!.contains("fmt=lrc"))
                text = #"{"status":200,"content":"\#(original)"}"#
            case "lrclib.net" where url.path.hasSuffix("/search"):
                text = #"[{"id":8,"trackName":"A+B","artistName":"Artist 1 & Artist 2","duration":180,"hasSyncedLyrics":true}]"#
            case "lrclib.net":
                precondition(url.path == "/api/get/8")
                text = #"{"id":8,"trackName":"A+B","artistName":"Artist 1 / Artist 2","duration":180,"syncedLyrics":"[00:00]A"}"#
            default: preconditionFailure()
            }
            record.hosts.append(host)
            return Data(text.utf8)
        }
        Task {
            guard case .unavailable = await providers.lookup(apple),
                  case .ready(let pair) = await providers.lookup(qq),
                  case .ready = await providers.lookup(kg),
                  case .ready = await providers.lookup(spotify),
                  case .unmatched = await providers.lookup(song("com.tencent.QQMusicMac", 210)) else { preconditionFailure() }
            precondition(pair.lines.first?.translation == "甲")
            precondition(record.hosts == ["c.y.qq.com", "u.y.qq.com", "lyrics.kugou.com", "lyrics.kugou.com",
                                          "lrclib.net", "lrclib.net", "c.y.qq.com", "u.y.qq.com"])
            await MainActor.run { record.done = true }
        }
        let end = Date().addingTimeInterval(3)
        while !record.done && Date() < end { RunLoop.main.run(until: .init(timeIntervalSinceNow: 0.005)) }
        precondition(record.done)
        let suite = "NookLyrics-\(UUID())"
        let prefs = UserDefaults(suiteName: suite)!
        defer { prefs.removePersistentDomain(forName: suite) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = LyricLibrary(folder: root, defaults: prefs)
        first.allow(.qq, true)
        first.bilingual = false
        let reader = LyricLine(frame: .zero)
        func local(_ library: LyricLibrary, _ song: Track) throws {
            let url = library.file(song)
            try Data("[00:00]A".utf8).write(to: url)
            let until = Date().addingTimeInterval(2)
            while library.lookup(url, song: nil, reader: reader) == nil {
                precondition(Date() < until)
                RunLoop.main.run(until: .init(timeIntervalSinceNow: 0.01))
            }
        }
        try local(first, track)
        first.adjust(200, for: track)
        precondition(first.tenths == 150)
        first.adjust(-4, for: track)
        let restored = LyricLibrary(folder: root, defaults: prefs)
        precondition(!restored.bilingual && restored.allows(.qq) && !restored.allows(.netEase))
        try local(restored, track)
        precondition(restored.tenths == -4)
        try local(restored, Track(title: "Other", subtitle: track.subtitle))
        restored.adjust(10, for: track)
        precondition(restored.tenths == 0)
        print("PASS — source-specific text endpoints, private metadata, wrong versions, bilingual timestamps and timing")
    }
}
