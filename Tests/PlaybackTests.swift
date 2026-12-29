import AppKit

extension NookTests {
    static func testControls() {
        let playback = PlaybackControls()
        var actions = [Transport]()
        playback.onTransport = { actions.append($0) }
        let buttons = [playback.previous, playback.play, playback.next]
        for button in buttons {
            precondition(button.image != nil && button.frame.midY == playback.bounds.midY)
            precondition(button.frame.width >= 36 && button.frame.height >= 36)
            button.performClick(nil)
        }
        precondition(actions == [.previous, .toggle, .next])
        precondition(playback.play.frame.midX == playback.bounds.midX)
        precondition(playback.previous.frame.midX + playback.next.frame.midX == playback.bounds.width)
        playback.update(playing: true)
        precondition(playback.play.toolTip == "暂停" && playback.play.image != nil)
        playback.update(playing: false)
        precondition(playback.play.toolTip == "播放" && playback.play.image != nil)
        let picker = PagePicker()
        let tabs = [picker.todos, picker.shelf, picker.codex]
        precondition(picker.codex.frame.minX == picker.shelf.frame.maxX && picker.codex.frame.maxX == picker.bounds.maxX)
        picker.update(page: .codex, tasks: 0, files: 0)
        precondition(picker.codex.isAccessibilitySelected())
        let initial = tabs.map(\.iconFrame)
        precondition(tabs.allSatisfy { $0.bounds.size == CGSize(width: 44, height: 32) })
        precondition(initial.allSatisfy { $0.width <= 21 && $0.height <= 17 })
        for count in [0, 1, 28, 99, 128, 1000, 0] {
            picker.update(page: count.isMultiple(of: 2) ? .todos : .shelf, tasks: count, files: count)
            precondition(initial == tabs.map(\.iconFrame))
            for tab in tabs {
                precondition(tab.image != nil && tab.title.isEmpty)
                precondition(abs(tab.iconFrame.midX - tab.bounds.midX) <= 0.5)
                precondition(abs(tab.iconFrame.midY - tab.bounds.midY) <= 0.5)
                if count == 0 || tab === picker.codex { precondition(tab.countText == nil) }
                else {
                    precondition(tab.toolTip?.contains(String(count)) == true)
                    precondition(tab.countText?.string == (count > 99 ? "99+" : String(count)))
                    // The visible toolbar glyphs span 16 pt inside the symbol image.
                    precondition(tab.countFrame.minX >= tab.bounds.midX + 9)
                    precondition(tab.countFrame.maxX <= tab.bounds.maxX - 2)
                }
            }
        }
        print("PASS — playback commands, icon alignment and stable count placement")
    }

    static func testStableTransport() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("NookTransport-\(UUID())")
        let media = Media()
        let store = Store(file: root.appendingPathComponent("test.json"))
        let island = Island(geometry: Geometry(NSScreen.screens[0]), store: store, media: media, inbox: CodexInbox(home: root))
        defer { island.tearDown() }
        // Build the actual controls without opening a player or sending system keys.
        let panel = Dashboard(owner: island)
        let other = Dashboard(owner: island)
        let controls = panel.playback
        controls.onTransport = { [weak media] in media?.noteTransport($0) }
        func report(_ title: String, _ state: Bool?) {
            media.receive(MediaSnapshot(title: title, artist: "Test", playing: state))
            precondition(media.track.playing == state && media.track.title == title)
        }
        func advance(_ seconds: TimeInterval) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }
        report("A", true)
        let pauseImage = controls.play.image
        func steady(line: UInt = #line) {
            precondition(controls.play.image === pauseImage && controls.play.toolTip == "暂停" &&
                         other.playback.play.toolTip == "暂停", "Button flicker at \(line)")
        }
        controls.next.onPress?()
        report("A", false)
        steady()
        media.receive(MediaSnapshot())
        steady()
        report("B", nil)
        advance(0.38)
        steady()
        report("B", false)
        steady()
        controls.previous.onPress?()
        report("C", false)
        steady()
        report("C", true)
        steady()
        // A mid-skip explicit pause must take precedence on both displays.
        controls.play.onPress?()
        report("C", false)
        precondition(controls.play.toolTip == "播放" && other.playback.play.toolTip == "播放")
        controls.play.onPress?()
        report("C", true)
        let resumed = controls.play.image
        report("C", false)
        report("D", nil)
        report("D", true)
        advance(1.16)
        precondition(controls.play.image === resumed && controls.play.toolTip == "暂停")
        report("D", false)
        advance(0.45)
        precondition(controls.play.toolTip == "播放")
        report("D", true)
        controls.next.onPress?()
        report("E", false)
        precondition(controls.play.toolTip == "暂停")
        advance(1.2)
        precondition(controls.play.toolTip == "播放" && media.controlPlaying == false)
        report("F", true)
        media.receive(MediaSnapshot())
        media.stop()
        precondition(media.controlPlaying == nil && controls.play.toolTip == "播放或暂停")
        print("PASS — stable pause glyph on skips, empty and paused frames, explicit pause, stop, two panels and delayed callbacks")
    }

    static func testMedia() throws {
        var state = MediaSnapshot()
        let img = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 300, pixelsHigh: 150,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)!
        let data = img.representation(using: .png, properties: [:])!.base64EncodedString()
        func event(_ payload: [String: Any], diff: Bool = true) throws -> Data {
            try JSONSerialization.data(withJSONObject: ["type": "data", "payload": payload, "diff": diff])
        }
        let start = try event(["title":"Track 1","processIdentifier": 47, "playing":true, "artworkData": data,
                               "durationMicros": 240_000_000, "elapsedTimeMicros": 3_500_000,
                               "timestampEpochMicros": 1_000_000_000, "playbackRate": 1.5], diff:false)
        let pause = try event(["playing": false])
        let progress = try event(["elapsedTimeMicros": 40_600_000, "timestampEpochMicros": 1_123_000_000])
        let next = try event(["title":"Track 2","processIdentifier":48,"playing":true],diff:false)
        let reset = try event([:],diff:false)
        precondition(state.update(start) && state.cover?.width == 96 && state.pid == 47 && state.playing == true)
        let thumbnail = state.cover
        precondition(state.update(start) && state.cover === thumbnail)
        precondition(state.time.position(at: 1002) == 6.5 && state.time.duration == 240)
        precondition(state.update(progress) && state.cover === thumbnail)
        precondition(state.time.position(at: 1123) == 40.6 && state.time.position(at: 1500) == 240)
        let disabled = try event(["supportedCommands": [["id": 24, "enabled": false]]])
        let enabled = try event(["supportedCommands": [["id": 24, "enabled": true]]])
        precondition(state.update(disabled) && !state.time.seekable && state.time.available)
        precondition(state.update(enabled) && state.time.seekable)
        precondition(state.update(pause) && state.playing == false && state.cover === thumbnail)
        precondition(state.time.rate == 0)
        precondition(state.update(next) && state.title == "Track 2" && state.pid == 48 && state.cover == nil)
        precondition(!state.time.available)
        precondition(state.update(reset) && state.pid == nil && state.title == nil && state.playing == nil)
        print("PASS — thumbnail, pause/resume metadata, track changes and clearing")
    }

    static func testCoverTransitions() {
        func cover(_ color: NSColor) -> CGImage {
            let image = NSImage(size: CGSize(width: 96, height: 96), flipped: false) { rect in
                color.setFill()
                rect.fill()
                return true
            }
            return image.cgImage(forProposedRect: nil, context: nil, hints: nil)!
        }
        let a = cover(.red), b = cover(.blue)
        let media = Media()
        media.receive(.init(title: "A", playing: true, cover: a))
        let tint = media.tint
        media.noteTransport(.previous)
        media.receive(.init(title: "B", playing: true))
        precondition(media.track.title == "B" && media.artwork === a && media.tint === tint)
        media.receive(.init(title: "B", playing: true, cover: b))
        precondition(media.artworkBackwards && media.artwork === b && media.tint !== tint)
        for size: CGFloat in [22, 28, 46] {
            let view = ArtworkView(frame: .init(x: 0, y: 0, width: size, height: size))
            view.layoutSubtreeIfNeeded()
            let frame = view.layer!, photo = frame.sublayers!.first!
            func idle() -> Bool {
                frame.animation(forKey: "transition") == nil && photo.animation(forKey: "arrival") == nil
            }
            view.setArtwork(a, animated: true)
            precondition(idle() && frame.masksToBounds && photo.frame == view.bounds)
            for i in 0..<100 {
                let back = i.isMultiple(of: 2)
                view.setArtwork(back ? b : a, animated: true, backwards: back)
                let fade = frame.animation(forKey: "transition") as! CATransition
                let arrival = photo.animation(forKey: "arrival") as! CABasicAnimation
                let start = (arrival.fromValue as! NSValue).caTransform3DValue
                precondition(fade.type == .fade && fade.duration < arrival.duration && arrival.duration <= 0.4)
                precondition(back ? start.m41 < 0 : start.m41 > 0)
                precondition(abs(start.m41) * 2 <= size * (start.m11 - 1) + 0.001)
                precondition(frame.sublayers?.count == 1 && photo.animationKeys() == ["arrival"])
            }
            view.finishTransition()
            view.setArtwork(a, animated: true)
            precondition(idle())
            view.setArtwork(b, animated: false)
            precondition(idle() && view.image === b)
            view.setArtwork(a, animated: true)
            view.update(media) // No visible window.
            precondition(idle() && view.image === b)
            view.setArtwork(nil, animated: true)
            precondition(idle() && photo.contents == nil && frame.borderWidth == 0)
        }
        media.noteTransport(.next)
        media.receive(.init(title: "C", playing: true, cover: a))
        precondition(!media.artworkBackwards)
        media.receive(.init(title: "C", playing: true))
        media.receive(.init(title: "C", playing: true, cover: a))
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.4))
        precondition(media.artwork === a)
        media.receive(.init(title: "No art", playing: true))
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.4))
        precondition(media.artwork == nil && media.tint == nil)
        media.receive(.init(title: "A", playing: true, cover: a))
        media.receive(.init(title: "B", playing: true))
        media.stop()
        precondition(media.artwork == nil && media.tint == nil)
        print("PASS — directional cover transitions, rapid replacement, delayed artwork, hidden and static updates")
    }

    static func testScrubber(_ board: Dashboard) {
        let title = "内心幻想 SAY MY NAME"
        let artist = "邹沛沛 / DIMO REX"
        board.media.receive(MediaSnapshot(title: title, artist: artist, playing: true))
        let labels = board.subviews.compactMap { $0 as? NSTextField }
        let heading = labels.first { $0.stringValue == title }!
        let byline = labels.first { $0.stringValue == artist }!
        func checkFonts(_ field: NSTextField, _ size: CGFloat, _ latin: String, _ chinese: String) {
            precondition(field.font?.pointSize == size && field.lineBreakMode == .byTruncatingTail)
            let line = CTLineCreateWithAttributedString(field.attributedStringValue)
            let names = (CTLineGetGlyphRuns(line) as! [CTRun]).map {
                ((CTRunGetAttributes($0) as NSDictionary)[kCTFontAttributeName] as! NSFont).fontName
            }
            for name in [latin, chinese] where NSFont(name: name, size: size) != nil {
                precondition(names.contains(name))
            }
            precondition(field.frame.maxX < board.playback.frame.minX)
        }
        checkFonts(heading, 16, "Baskerville-SemiBold", "STSongti-SC-Bold")
        checkFonts(byline, 12, "Baskerville", "STSongti-SC-Regular")
        board.notice("已复制")
        precondition(byline.font == NSFont.systemFont(ofSize: 12))
        defer { board.media.receive(MediaSnapshot()) }
        var clock = PlaybackTime(duration: 210, elapsed: 10, timestamp: 100, rate: 1)
        clock.update(["playing": false], playing: false, now: 108)
        precondition(clock.position(at: 112) == 18)
        clock.update(["playing": true], playing: true, now: 124)
        precondition(clock.position(at: 130) == 24)
        precondition(Scrubber.format(37) == "0:37" && Scrubber.format(3650) == "1:00:50")
        let bar = board.progress
        let previous = bar.onSeek
        var seeks = [Double]()
        bar.onSeek = { value, _ in seeks.append(value) }
        defer { bar.onSeek = previous }
        func mouse(_ x: CGFloat, _ type: NSEvent.EventType) -> NSEvent {
            let p = bar.convert(CGPoint(x: x, y: bar.bounds.midY), to: nil)
            return NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: 0,
                windowNumber: board.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        bar.update(clock, revision: 1)
        board.store.charge = HeadsetCharge(name: "Buds", level: 100)
        bar.mouseDown(with: mouse(5, .leftMouseDown))
        bar.mouseDragged(with: mouse(bar.bounds.midX, .leftMouseDragged))
        precondition(bar.isScrubbing && seeks.isEmpty && bar.accessibilityValue() as? Double == 105)
        precondition(!board.chargeBadge.isHidden && byline.frame.maxX < board.chargeBadge.frame.minX)
        precondition(byline.font == NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium))
        bar.mouseUp(with: mouse(bar.bounds.midX, .leftMouseUp))
        precondition(seeks == [105] && !bar.isScrubbing)
        board.store.charge = nil
        precondition(byline.stringValue == artist && byline.textColor == .quietInk)
        checkFonts(byline, 12, "Baskerville", "STSongti-SC-Regular")
        print("PASS — Baskerville and Songti music labels, system notice, time and artist restoration")
        bar.mouseDown(with: mouse(70, .leftMouseDown))
        bar.mouseUp(with: mouse(-80, .leftMouseUp))
        bar.mouseDown(with: mouse(10, .leftMouseDown))
        bar.mouseUp(with: mouse(bar.bounds.maxX + 80, .leftMouseUp))
        precondition(seeks == [105, 0, 210])
        bar.mouseDown(with: mouse(120, .leftMouseDown))
        bar.update(clock, revision: 2)
        bar.mouseUp(with: mouse(180, .leftMouseUp))
        precondition(!bar.isScrubbing && seeks.count == 3)
        bar.update(PlaybackTime(), revision: 3)
        bar.mouseDown(with: mouse(70, .leftMouseDown))
        bar.mouseUp(with: mouse(70, .leftMouseUp))
        precondition(!bar.isScrubbing && seeks.count == 3)
        print("PASS — playback clock, pause, drag preview, single seek, bounds, track changes and missing duration")
    }
}
