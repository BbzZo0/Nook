import AppKit
import SQLite3

extension NookTests {
    static func testNetEaseLyrics() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("NookSong-\(UUID())")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let file = root.appendingPathComponent("fixture.db")
        func write(_ sql: String) {
            var connection: OpaquePointer?
            precondition(sqlite3_open(file.path, &connection) == SQLITE_OK)
            defer { sqlite3_close(connection) }
            precondition(sqlite3_exec(connection, sql, nil, nil, nil) == SQLITE_OK)
        }
        write("""
        CREATE TABLE historyTracks (id TEXT PRIMARY KEY, jsonStr TEXT);
        CREATE TABLE dbTrack (id TEXT PRIMARY KEY, jsonStr TEXT);
        INSERT INTO historyTracks VALUES('11','{"name":"Demo","duration":60000,"artists":[{"name":"Other"}]}');
        INSERT INTO historyTracks VALUES('12','{"name":"Demo","duration":80000,"artists":[{"name":"A"},{"name":"B"}]}');
        INSERT INTO dbTrack VALUES('13','{"name":"Demo","duration":60000,"artists":[{"name":"A"},{"name":"B"}]}');
        """)
        let track = Track(title: "Demo", subtitle: "A / B", playing: true)
        let song = LyricSong(track: track, source: LyricSong.netEaseBundleID, duration: 60)!
        precondition(LyricSong(track: track, source: "test.other", duration: 60) == nil)
        precondition(LyricSong(track: track, source: LyricSong.netEaseBundleID, duration: 0) == nil)
        precondition(song.identifier(in: file) == 13)
        write("INSERT INTO dbTrack SELECT '14',jsonStr FROM dbTrack WHERE id='13'")
        precondition(song.identifier(in: file) == nil)
        let link = root.appendingPathComponent("link")
        try fm.createSymbolicLink(at: link, withDestinationURL: file)
        precondition(song.identifier(in: link) == nil)
        let request = NetEaseLyrics.request(13)!
        precondition(request.url?.host == "music.163.com" && request.url?.scheme == "https")
        precondition(request.httpBody == nil && !request.httpShouldHandleCookies && NetEaseLyrics.request(0) == nil)
        let sample = Data(#"{"code":200,"lrc":{"lyric":"[00:00.00]示例甲\n[00:01.00]示例乙"}}"#.utf8)
        guard case .ready(let lines) = NetEaseLyrics.parse(sample),
              case .instrumental = NetEaseLyrics.parse(Data(#"{"code":200,"nolyric":true}"#.utf8)),
              case .instrumental = NetEaseLyrics.parse(Data(#"{"code":200,"lrc":{"lyric":"[00:00]纯音乐，请欣赏"}}"#.utf8)),
              case .unavailable = NetEaseLyrics.parse(Data(#"{"code":200,"lrc":{"lyric":"无时间轴"}}"#.utf8)),
              case .unavailable = NetEaseLyrics.parse(Data("{}".utf8)) else { preconditionFailure() }
        print("PASS — local player lookup by title, artist and duration, ambiguous IDs, text-only request and response")
        let store = Store(file: root.appendingPathComponent("tasks.json"))
        final class Requests { var titles = [String]() }
        let calls = Requests()
        store.lyrics = LyricLibrary(folder: root, defaults: nil) { song in
            await MainActor.run { calls.titles.append(song.title) }
            if song.title == "Delayed" {
                try? await Task.sleep(nanoseconds: 200_000_000)
                return .offline
            }
            if song.title == "Instrumental" { return .instrumental }
            if song.title == "Untimed" { return .unavailable }
            if song.title == "No match" { return .unmatched }
            if song.title == "Offline" { return .offline }
            return .ready(lines)
        }
        let island = Island(geometry: Geometry(NSScreen.screens[0]), store: store, media: Media(), inbox: CodexInbox(home: root))
        defer { island.tearDown() }
        island.open(.todos)
        island.togglePin()
        let view = island.dashboard!
        let h = view.frame.height
        func play(_ title: String, _ source: String = LyricSong.netEaseBundleID, at seconds: Double = 0) {
            island.media.receive(.init(title: title, artist: "A / B", bundle: source, playing: false,
                                       time: .init(duration: 60, elapsed: seconds)))
        }
        func wait(_ predicate: () -> Bool, line: UInt = #line) {
            let deadline = Date().addingTimeInterval(2)
            while !predicate() && Date() < deadline { RunLoop.main.run(until: .init(timeIntervalSinceNow: 0.015)) }
            precondition(predicate(), "Lyrics wait failed at \(line)")
        }
        play("Delayed")
        precondition(!view.lyricButton.isHidden && view.lyric.isHidden && !store.lyrics.allows(.netEase))
        store.lyrics.allow(.netEase, true)
        wait { calls.titles.count == 1 }
        play("Demo")
        wait { view.lyric.hasSheet }
        let label = view.lyric.subviews.first as! NSTextField
        precondition(label.stringValue == "示例甲" && view.frame.height == h + 26)
        let center = view.lyricButton.convert(CGPoint(x: 12, y: 12), to: view.superview)
        precondition(view.hitTest(center) === view.lyricButton)
        precondition(view.track.frame.maxX < view.lyricButton.frame.minX && view.lyricButton.frame.maxX < view.playback.frame.minX)
        let scrub = view.progress.convert(view.progress.bounds, to: view)
        precondition(scrub.minY > view.lyric.frame.maxY && !island.canSwipe(at: .init(x: scrub.midX, y: scrub.midY)))
        play("Demo", at: 1.3)
        precondition(label.stringValue == "示例乙" && calls.titles == ["Delayed", "Demo"])
        precondition(view.lyric.toolTip == nil && label.toolTip == nil && !label.allowsExpansionToolTips)
        view.lyricButton.performClick(nil)
        precondition(view.lyric.isHidden && !store.lyrics.enabled && view.frame.height == h)
        view.lyricButton.performClick(nil)
        wait { view.lyric.hasSheet }
        play("Demo", "another.player")
        precondition(view.lyric.isHidden)
        let count = calls.titles.count
        try Data("[00:00.00]本地样本".utf8).write(to: store.lyrics.file(track))
        play("Demo")
        wait { label.stringValue == "本地样本" }
        precondition(calls.titles.count == count)
        island.collapse(animated: false)
        play("Hidden")
        RunLoop.main.run(until: .init(timeIntervalSinceNow: 0.08))
        precondition(calls.titles.count == count)
        island.open(.todos)
        play("Switching", "com.tencent.QQMusicMac")
        store.lyrics.allow(.qq, true)
        island.collapse(animated: false)
        RunLoop.main.run(until: .init(timeIntervalSinceNow: 0.32))
        precondition(calls.titles.count == count)
        island.open(.todos)
        wait { view.lyric.hasSheet }
        precondition(calls.titles.last == "Switching" && calls.titles.count == count + 1)
        play("Switching", "com.apple.Safari")
        precondition(!view.lyric.hasSheet && view.lyric.isHidden)
        store.lyrics.allow(.browser, true)
        island.media.receive(.init(title: "Private", bundle: "com.apple.Safari", playing: false,
                                   time: .init(duration: 60, elapsed: 2)))
        RunLoop.main.run(until: .init(timeIntervalSinceNow: 0.3))
        precondition(calls.titles.count == count + 1)
        print("PASS — opted-in player, stale reply, seek, header toggle, offline priority and collapsed state")
        for name in ["Instrumental", "Untimed", "No match"] {
            play("Offline")
            wait { store.lyrics.canRetry && !view.lyric.isHidden }
            precondition(label.stringValue.contains("重试"))
            play(name)
            precondition(view.lyric.isHidden && view.frame.height == h)
            wait { calls.titles.last == name }
            RunLoop.main.run(until: Date().addingTimeInterval(0.04))
            play(name, at: 2)
            precondition(!store.lyrics.canRetry && store.lyrics.status == nil && label.stringValue.isEmpty)
            precondition(view.lyric.isHidden && view.lyricHeight == 0 && !view.lyricButton.isHidden)
            precondition(view.frame.height == h && store.lyrics.enabled)
        }
        play("With lyrics")
        wait { view.lyric.hasSheet }
        precondition(!view.lyric.isHidden && label.stringValue == "示例甲" && view.frame.height == h + 26)
        print("PASS — silent instrumental and untimed tracks, network retry and automatic lyrics on next song")
    }
}
