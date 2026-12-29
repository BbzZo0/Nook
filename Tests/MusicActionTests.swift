import AppKit
import CoreAudio

extension NookTests {
    static func testMusicActions() throws {
        let first = SoundOutput(id: 2, uid: "one", name: "Speaker", transport: kAudioDeviceTransportTypeBuiltIn)
        let second = SoundOutput(id: 4, uid: "two", name: "Speaker", transport: kAudioDeviceTransportTypeBluetooth)
        let swapped = SoundOutput(id: 4, uid: "new", name: "Speaker", transport: kAudioDeviceTransportTypeBluetooth)
        var writes = [AudioObjectID]()
        func choose(_ live: SoundOutput?, active: AudioObjectID = 2, allow: Bool = true) -> SoundOutput.Change {
            second.select(read: { _ in live }, current: { active }, write: { writes.append($0); return allow })
        }
        precondition(choose(second, active: 4) == .current && choose(nil) == .disconnected)
        precondition(choose(swapped) == .disconnected && writes.isEmpty)
        precondition(choose(second) == .submitted && choose(second, allow: false) == .rejected && writes == [4, 4])
        var selected: SoundOutput?
        let menu = SoundOutput.menu(for: [first, second], current: 2) { selected = $0 }
        let entries = menu.items.filter { $0 is ShelfAction }
        precondition(entries.count == 3 && entries[0].state == .on && entries[1].state == .off)
        precondition(entries[0].title != entries[1].title && entries.allSatisfy { $0.image != nil })
        menu.performActionForItem(at: menu.index(of: entries[1]))
        precondition(selected == second)
        let empty = SoundOutput.menu(for: [], current: 0) { _ in preconditionFailure() }
        precondition(empty.items.filter { $0 is ShelfAction }.count == 1)
        print("PASS — audio output menu, duplicate names, default, unplug, reused ID and write failures without touching sound settings")

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("NookPreview-\(UUID())")
        let store = Store(file: root.appendingPathComponent("test.json"))
        let media = Media()
        let song = Track(title: "Test", subtitle: "A", playing: false)
        let url = store.lyrics.file(song)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("[00:00]A\n[00:00]甲\n[00:10]B\n[00:10]乙\n[00:20]C".utf8).write(to: url)
        let art = NSImage(size: .init(width: 16, height: 16), flipped: false) { frame in
            NSColor.blue.setFill()
            frame.fill()
            return true
        }.cgImage(forProposedRect: nil, context: nil, hints: nil)!
        let island = Island(geometry: Geometry(NSScreen.screens[0]), store: store, media: media, inbox: CodexInbox(home: root))
        defer { island.tearDown() }
        func send(_ title: String, at: Double) {
            media.receive(.init(title: title, artist: song.subtitle, bundle: "test.invalid.player", playing: false, cover: art,
                                time: .init(duration: 40, elapsed: at)))
        }
        send(song.title, at: 2)
        island.open(.todos)
        island.togglePin()
        let board = island.dashboard!
        let deadline = Date().addingTimeInterval(3)
        while !board.lyric.hasSheet && Date() < deadline { RunLoop.main.run(until: .init(timeIntervalSinceNow: 0.01)) }
        precondition(board.lyric.hasSheet && media.runningPlayer() == nil)
        let cover = board.cover
        precondition(cover.hitTest(.init(x: cover.frame.midX, y: cover.frame.midY)) === cover)
        let small = island.surface.capsule.cover
        precondition(small.hitTest(.init(x: small.frame.midX, y: small.frame.midY)) == nil)
        let bar = board.progress
        let original = board.lyric.subviews.first as! NSTextField
        let secondLine = board.lyric.subviews.last as! NSTextField
        func mouse(_ seconds: Double, _ type: NSEvent.EventType, option: Bool = false) -> NSEvent {
            let x = bar.inset + (bar.bounds.width - 2*bar.inset) * seconds/40
            let p = bar.convert(.init(x: x, y: bar.bounds.midY), to: nil)
            return NSEvent.mouseEvent(with: type, location: p, modifierFlags: option ? [.option] : [], timestamp: 0,
                                     windowNumber: board.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        var seeks = [Double]()
        bar.onSeek = { seconds, _ in seeks.append(seconds); send(song.title, at: seconds) }
        store.lyrics.adjust(2, for: song)
        bar.mouseDown(with: mouse(9.9, .leftMouseDown))
        precondition(original.stringValue == "B" && secondLine.stringValue == "乙")
        bar.mouseDragged(with: mouse(25, .leftMouseDragged))
        precondition(original.stringValue == "C" && secondLine.isHidden && media.time.elapsed == 2 && seeks.isEmpty)
        send(song.title, at: 3)
        precondition(original.stringValue == "C")
        bar.mouseDragged(with: mouse(9, .leftMouseDragged, option: true))
        precondition(abs(bar.preview! - 23) < 0.01)
        bar.mouseUp(with: mouse(9, .leftMouseUp))
        precondition(seeks.count == 1 && abs(seeks[0] - 23) < 0.01 && !bar.isScrubbing && original.stringValue == "C")
        bar.mouseDown(with: mouse(4, .leftMouseDown))
        precondition(original.stringValue == "A")
        send("Another", at: 1)
        bar.mouseUp(with: mouse(9, .leftMouseUp))
        precondition(!bar.isScrubbing && seeks.count == 1 && board.lyric.isHidden)
        print("PASS — cover hit areas, timed bilingual drag preview, player updates, precision, single seek and track changes")
    }
}
