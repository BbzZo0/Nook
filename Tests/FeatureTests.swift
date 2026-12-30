import AppKit
import CryptoKit

extension NookTests {
    static func testNewFeatures() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("NookFeatures-\(UUID())")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let store = Store(file: root.appendingPathComponent("todos.json"))
        let file = root.appendingPathComponent("one.lrc")
        let absent = root.appendingPathComponent("missing")
        let data = Data("[offset:+250]\n[00:01.25][00:05.250]甲\n[00:02.25]乙\n[00:02.25]B\n[00:03.25]\n[00:99]坏标签".utf8)
        try data.write(to: file)
        let groups = store.groups
        precondition(groups.save("  样例  ", urls: [file, file, absent]) == nil)
        let group = groups.entries[0]
        precondition(group.name == "样例" && group.paths.count == 2 && group.available() == [file])
        precondition(groups.save("样例", urls: [file]) != nil)
        precondition(groups.save(" ", urls: [file]) != nil)
        precondition(groups.save("改名", urls: [file], replacing: group.id) == nil)
        let disk = root.appendingPathComponent("groups.json")
        precondition(FileGroups(file: disk).entries == groups.entries)
        let folder = root.appendingPathComponent("new")
        precondition(groups.moved(from: root, to: folder))
        precondition(groups.entries[0].paths == [folder.appendingPathComponent("one.lrc").path])
        precondition(groups.remove(group.id) && fm.fileExists(atPath: file.path))
        store.park((0..<127).map { root.appendingPathComponent("a\($0)") })
        let kept = store.files
        store.park(FileGroup.merging([kept[0].url, file, absent], into: kept))
        precondition(store.files.count == 128 && store.files.first?.url == file && Array(store.files.dropFirst()) == kept)
        try Data([1]).write(to: disk)
        let corrupt = FileGroups(file: disk)
        precondition(corrupt.unreadable && corrupt.save("test", urls: [file]) != nil && fm.contents(atPath: disk.path) == Data([1]))
        print("PASS — file group persistence, missing paths, duplicates, rename, capacity and corrupt state")

        let sheet = LyricSheet(data)!
        precondition(sheet.lines.count == 4 && sheet.lines[1].text == "乙" && sheet.lines[1].translation == "B")
        let clock = PlaybackTime(duration: 12, elapsed: 0, timestamp: 10, rate: 2)
        precondition(sheet.cue(clock, now: 10).delay == 0.5 && sheet.cue(clock, now: 10.5).text == "甲")
        precondition(sheet.cue(clock, now: 11.5).text.isEmpty && sheet.cue(clock, now: 12.5).delay == nil)
        var paused = clock
        paused.rate = 0
        paused.elapsed = 2
        precondition(sheet.cue(paused).delay == nil && sheet.cue(paused).text == "乙" && sheet.cue(paused).translation == "B")
        precondition(LyricSheet(Data("[00:70]test".utf8)) == nil && LyricSheet(Data(count: LyricSheet.limit+1)) == nil)
        precondition(LyricSheet(Data("[offset:-500]\n[01:01.5]test".utf8))?.lines.first?.time == 62)
        let media = Media()
        let geometry = Geometry(screen: NSScreen.screens[0].frame, menu: 30, safe: 32, left: nil, right: nil)
        let island = Island(geometry: geometry, store: store, media: media, inbox: CodexInbox(home: root))
        defer { island.tearDown() }
        island.open(.shelf)
        island.togglePin()
        let board = island.dashboard!
        let before = board.frame.height
        media.receive(.init(title: "Synthetic", artist: "A", playing: false, time: paused))
        let song = media.track
        precondition(board.trayBar?.groups.isHidden == false && board.shelfMenu(row: 0)?.item(withTitle: "设为当前歌曲的歌词") != nil)
        precondition(island.makeOptionsMenu().item(withTitle: "设置…") != nil)
        var completed = false
        func wait(_ predicate: () -> Bool) {
            let end = Date().addingTimeInterval(4)
            while !predicate() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
            precondition(predicate())
        }
        store.lyrics.replace(song, with: file) { precondition($0 == nil); completed = true }
        wait { completed && board.lyric.hasSheet }
        precondition(board.frame.height == before + 46 && board.lyric.frame.minY > board.cover.frame.maxY
                     && board.lyric.frame.maxY < board.progress.convert(board.progress.bounds, to: board).minY)
        let text = board.lyric.subviews.first as! NSTextField
        precondition(text.stringValue == "乙" && (board.lyric.subviews.last as? NSTextField)?.stringValue == "B")
        let settings = PreferencesPanel(store: store, media: media)
        store.presentPreferences = { [weak settings] in settings?.select($0) }
        board.lyric.rightMouseDown(with: NSEvent())
        precondition(settings.page == .lyrics && board.page == .shelf)
        let timing = settings.options!.timing!
        timing.laterLyrics()
        precondition(text.stringValue == "甲" && media.time.elapsed == 2 && store.lyrics.tenths == -2)
        timing.earlierLyrics()
        precondition(text.stringValue == "乙" && store.lyrics.tenths == 0)
        timing.earlierLyrics()
        timing.resetLyrics()
        precondition(store.lyrics.tenths == 0)
        settings.close()
        store.presentPreferences = nil
        precondition(board.page == .shelf && board.frame.height == before + 46)
        store.lyrics.bilingual = false
        precondition(board.frame.height == before + 26 && board.lyric.subviews.last?.isHidden == true)
        store.lyrics.bilingual = true
        precondition(board.frame.height == before + 46 && board.lyric.subviews.last?.isHidden == false)
        paused.elapsed = 1
        media.receive(.init(title: "Synthetic", artist: "A", playing: false, time: paused))
        precondition(text.stringValue == "甲")
        board.lyric.isVisibleForTiming = { _ in true }
        let live = PlaybackTime(duration: 12, elapsed: 1.8, timestamp: Date().timeIntervalSince1970, rate: 1)
        media.receive(.init(title: "Synthetic", artist: "A", playing: true, time: live))
        wait { text.stringValue == "乙" && (board.lyric.subviews.last as? NSTextField)?.stringValue == "B" }
        media.receive(.init(title: "Synthetic", artist: "A", playing: false, time: paused))
        precondition(text.stringValue == "甲")
        board.show(.clipboard)
        precondition(board.trayBar?.groups.isHidden == true && board.lyric.hasSheet)
        store.lyrics.enabled = false
        precondition(!board.lyric.hasSheet)
        store.lyrics.enabled = true
        wait { board.lyric.hasSheet }
        media.receive(.init(title: "Other", artist: "A", playing: false, time: paused))
        precondition(!board.lyric.hasSheet)
        completed = false
        store.lyrics.replace(song, with: nil) { precondition($0 == nil); completed = true }
        wait { completed }
        precondition(fm.fileExists(atPath: file.path) && !fm.fileExists(atPath: store.lyrics.file(song).path))
        print("PASS — LRC import, multiple timestamps, offsets, bilingual lines, pause, seek, song switch and removal")

        let view = NoticeView(frame: CGRect(x: 0, y: 0, width: 310, height: 56))
        let headset = IslandNotice.headphones("Buds", 60)
        view.display(headset, animated: true)
        precondition(view.accessibilityLabel() == headset.summary && view.download.isHidden && view.join.isHidden)
        view.display(.download([file]), animated: false)
        precondition(view.download.urls == [file] && !view.download.isHidden && view.join.isHidden)
        precondition(view.accessibilityLabel() == IslandNotice.download([file]).summary)
        let meeting = URL(string: "https://example.com/meeting")!
        view.display(.agenda("会议", "10:00", meeting), animated: false)
        precondition(view.download.isHidden && view.download.urls.isEmpty && view.join.link == meeting)
        view.dismiss()
        precondition(view.isHidden && view.join.link == nil && view.accessibilityLabel() == nil)
        print("PASS — headphone, download and meeting notices replace each other and release their actions")

        let raw = ["1.9.0", "1.11.0", "9.9.9-beta", "2.0", "01.0.0"].map {
            "<entry><link href=\"\(Release.root)/tag/v\($0)\"/></entry>"
        }.joined()
        let newest = try Release.newest(Data(("<feed>" + raw + "</feed>").utf8))
        precondition(newest.version == "1.11.0" && newest > Release("1.9.0")!)
        precondition(Release("../../bad") == nil && Release("1.2.3\n") == nil)
        let signing = Curve25519.Signing.PrivateKey()
        let package = UpdatePackage(target: newest, build: 1, publicKey: signing.publicKey.rawRepresentation.base64EncodedString())
        let sig = try signing.signature(for: data).base64EncodedData()
        try package.verify(bytes: data, signature: sig)
        do { try package.verify(bytes: data + Data([0]), signature: sig); preconditionFailure() } catch UpdateIssue.invalid {}
        do { try package.verify(bytes: data, signature: Data()); preconditionFailure() } catch UpdateIssue.invalid {}
        print("PASS — release feed, numeric ordering, invalid tags, missing signature and altered archive rejection")
    }
}
