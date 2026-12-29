import AppKit
import QuartzCore

extension NookTests {
    static func testPerformance() throws {
        var lines = MediaLines(limit: 6)
        var received = [String]()
        for part in ["ab", "cdef", "\n12\n\n12345", "67", "ignored\nok\nx", "y\n1234567\nend\n"] {
            lines.consume(Array(part.utf8)[...]) { received.append(String(decoding: $0, as: UTF8.self)) }
        }
        precondition(received == ["abcdef", "12", "ok", "xy", "end"])
        let glyph = symbol("timer", 13, .quietInk)
        precondition(glyph != nil && glyph === symbol("timer", 13, .quietInk))
        precondition(glyph !== symbol("timer", 13, .mainInk))
        let bands = LevelsView(frame: CGRect(x: 0, y: 0, width: 26, height: 26))
        for scale: CGFloat in [1, 2] {
            precondition(!bands.changesAppearance(from: 1, to: 2, scale: scale))
            precondition(bands.changesAppearance(from: 1, to: 255, scale: scale))
            precondition(bands.changesAppearance(from: 1, to: 0, scale: scale))
            precondition(bands.changesAppearance(from: 1, to: 0xFF_0000_0001, scale: scale))
        }
        print("PASS — split metadata, bounded overflow recovery, shared glyphs and pixel-aligned levels")

        let geometry = Geometry(NSScreen.screens[0])
        let surface = Surface(frame: .init(origin: .zero, size: geometry.compact))
        surface.apply(geometry, open: false, animated: false)
        let mask = surface.layer!.mask as! CAShapeLayer
        let compact = mask.path!
        surface.frame.size = geometry.full
        surface.apply(geometry, open: true, animated: true)
        let animation = mask.animation(forKey: "shape") as! CABasicAnimation
        let from = animation.fromValue as! CGPath
        precondition(from == Surface.centered(compact, in: geometry.full.width))
        precondition(from.boundingBoxOfPath.midX == geometry.full.width/2)
        precondition(from.boundingBoxOfPath.maxY == geometry.compact.height)
        surface.apply(geometry, open: false, animated: false)
        precondition(mask.animation(forKey: "shape") == nil && surface.capsule.layer?.animation(forKey: "fade") == nil)
        // Simulate an interrupted reveal at an intermediate size, with no display link.
        let intermediate = surface.shape(geometry, open: false, notice: true)
        mask.path = intermediate
        surface.apply(geometry, open: true, animated: true)
        let resumed = mask.animation(forKey: "shape") as! CABasicAnimation
        precondition(resumed.fromValue as! CGPath == intermediate)
        surface.apply(geometry, open: true, animated: false)
        precondition(mask.animation(forKey: "shape") == nil)
        surface.updateTrackingAreas()
        let tracker = surface.trackingAreas.first { $0.owner === surface }!
        surface.updateTrackingAreas()
        precondition(surface.trackingAreas.contains { $0 === tracker })
        print("PASS — centered interrupted transition, immediate cancellation and stable hover tracking")

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("NookRefresh-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("tasks.json")
        let store = Store(file: file)
        let media = Media()
        precondition(store.save("One") && Store(file: file).pending == 1)
        let island = Island(geometry: geometry, store: store, media: media, inbox: CodexInbox(home: root))
        defer { island.tearDown() }
        island.open(.todos)
        let board = island.dashboard!
        func first() -> NSTableCellView {
            board.layoutSubtreeIfNeeded()
            return board.table.view(atColumn: 0, row: 0, makeIfNecessary: true) as! NSTableCellView
        }
        let task = store.tasks[0].id
        let row = first() as! ListRow
        row.toolTip = "unchanged"
        board.reload()
        precondition(first() === row && row.toolTip == "unchanged")
        island.collapse(animated: false)
        precondition(store.save("Edited", editing: task))
        store.focus.toggle(task)
        media.receive(MediaSnapshot(title: "Next", artist: "Artist", playing: true,
                                    time: PlaybackTime(duration: 60, elapsed: 17)))
        precondition(!board.progress.active && board.playback.play.toolTip != "暂停")
        island.open(.todos)
        let current = first() as! ListRow
        precondition(current.toolTip?.hasPrefix("Edited") == true && current.start.toolTip == "暂停专注")
        precondition(board.progress.active && board.playback.play.toolTip == "暂停")
        precondition(board.progress.accessibilityValue() as? Double == 17)
        store.focus.toggle(task)
        precondition((first() as! ListRow).start.toolTip == "继续专注")
        precondition(store.toggle(task) && store.pending == 0 && (first() as! ListRow).start.isHidden)
        store.park([file])
        board.show(.shelf)
        precondition(first().toolTip?.contains("tasks.json") == true)
        store.emptyShelf()
        precondition(board.table.numberOfRows == 0)
        print("PASS — unchanged list, hidden task edits, timer and music refresh on reopen, shelf invalidation")

        let history = store.clipboard
        let art = NSImage(size: NSSize(width: 8, height: 8), flipped: false) { rect in
            NSColor.orange.setFill(); rect.fill(); return true
        }.cgImage(forProposedRect: nil, context: nil, hints: nil)!
        history.insert(Clip(value: .text("A"), preview: "A", thumbnail: nil, cost: 1))
        history.insert(Clip(value: .image(Data([1]), .png), preview: "8 × 8", thumbnail: art, cost: 256))
        board.show(.clipboard)
        let text = first() as! ClipRow
        precondition(text.subviews.contains { ($0 as? NSTextField)?.stringValue == "A" })
        board.show(.screenshots)
        let image = first() as! ScreenshotRow
        precondition(text.copyButton.onPress == nil && text.remove.onPress == nil)
        precondition(text.subviews.compactMap { $0 as? NSTextField }.allSatisfy { $0.stringValue.isEmpty })
        precondition(image.subviews.contains { ($0 as? NSImageView)?.image != nil })
        history.insert(Clip(value: .text("B"), preview: "B", thumbnail: nil, cost: 1))
        board.show(.clipboard)
        let next = first() as! ClipRow
        precondition(image.copyButton.onPress == nil && image.remove.onPress == nil)
        precondition(!image.subviews.contains { ($0 as? NSImageView)?.image != nil })
        precondition(next.subviews.contains { ($0 as? NSTextField)?.stringValue == "B" })
        next.remove.onPress?()
        precondition(history.items.map(\.preview) == ["A"])
        print("PASS — detached clipboard and screenshot cells release previews and reset action targets")

        // Replacing a column must work even when the row count stays the same.
        let tray = board.trayBar!
        for _ in 0..<4 {
            board.show(.screenshots)
            precondition(tray.shots.state == .on && tray.clips.state == .off && tray.shots.isAccessibilitySelected())
            precondition(first() is ScreenshotRow && board.table.rect(ofRow: 0).height == ScreenshotRow.height)
            board.show(.clipboard)
            precondition(tray.clips.state == .on && tray.shots.state == .off && !tray.shots.isAccessibilitySelected())
            precondition(first() is ClipRow && board.table.rect(ofRow: 0).height == 36)
            board.show(.shelf)
            precondition(tray.files.state == .on && tray.clips.state == .off)
            precondition(board.table.numberOfRows == 0 && board.scroll.isHidden)
            board.show(.todos)
            precondition(tray.isHidden && board.tabs.todos.isAccessibilitySelected())
            precondition(first().toolTip?.hasPrefix("Edited") == true && !board.scroll.isHidden)
        }
        let urls = (0..<48).map { root.appendingPathComponent("fixture-\($0).pdf") }
        store.park(urls)
        board.show(.shelf)
        precondition(board.table.numberOfRows == urls.count && board.table.allowsMultipleSelection)
        board.table.selectRowIndexes(IndexSet(integersIn: 46..<48), byExtendingSelection: false)
        board.table.scrollRowToVisible(47)
        board.layoutSubtreeIfNeeded()
        precondition(board.scroll.contentView.bounds.minY > 0)
        board.show(.todos)
        precondition(board.table.selectedRow == -1 && !board.table.allowsMultipleSelection)
        precondition(board.scroll.contentView.bounds.minY == 0 && board.table.numberOfRows == 1)
        precondition(!(first() as! ListRow).toggle.isHidden)
        board.show(.shelf)
        let top = first() as! ListRow
        precondition(board.scroll.contentView.bounds.minY == 0 && top.toolTip?.contains("fixture-0.pdf") == true)
        precondition(top.toggle.isHidden && top.toggle.onPress == nil)
        top.remove.onPress?()
        precondition(store.files.map(\.url) == Array(urls.dropFirst()) && store.tasks.first?.id == task)
        print("PASS — switching empty, same-size and scrolled lists resets row metrics, selection and button targets")
    }
}
