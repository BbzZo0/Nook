import AppKit

extension NookTests {
    static func testInteractionPolish() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("NookPolish-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("tasks.json")
        let tasks = (0..<20).map { Todo(id: UUID(), title: "Task \($0)") }
        try JSONEncoder().encode(tasks).write(to: file)
        let store = Store(file: file)
        store.park((0..<20).map { root.appendingPathComponent("file-\($0).pdf") })
        let geometry = Geometry(screen: CGRect(x: -26000, y: -24000, width: 1512, height: 982),
                                menu: 33, safe: 32, left: 665, right: 665)
        let island = Island(geometry: geometry, store: store, media: Media(), inbox: CodexInbox(home: root))
        defer { island.tearDown() }
        island.panel.ignoresMouseEvents = true
        island.togglePin()
        island.display()
        island.open(.todos)
        let board = island.dashboard!
        let motion = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        func settle(_ seconds: Double) {
            CATransaction.flush()
            RunLoop.main.run(until: Date().addingTimeInterval(seconds))
        }
        func layout() { island.surface.layoutSubtreeIfNeeded() }
        layout()
        settle(0.42)
        let bar = board.progress
        let event = NSEvent.enterExitEvent(with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: island.panel.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil)!
        let longTitle = "An intentionally long title for the scrolling label · Extended version"
        island.media.receive(.init(title: longTitle, artist: "Artist", playing: false))
        board.track.mouseEntered(with: event)
        precondition(!board.track.revealing && board.track.toolTip == longTitle)
        board.track.mouseExited(with: event)
        settle(0.34)
        precondition(!board.track.revealing)
        board.track.mouseEntered(with: event)
        settle(0.35)
        precondition(board.track.revealing == motion)
        board.track.mouseExited(with: event)
        board.track.mouseEntered(with: event)
        island.media.receive(.init(title: "New " + longTitle, artist: "Artist", playing: false))
        let time = PlaybackTime(duration: 400, elapsed: 100, timestamp: Date().timeIntervalSince1970, rate: 1)
        bar.update(time, revision: 10)
        let layers = bar.layer!.sublayers!
        let fill = layers[1], handle = layers[2]
        let elapsed = fill.animation(forKey: "elapsed") as! CABasicAnimation
        bar.mouseEntered(with: event)
        let after = fill.animation(forKey: "elapsed") as! CABasicAnimation
        precondition(after.duration == elapsed.duration && handle.opacity == 1 && fill.bounds.height == 4)
        precondition((handle.animation(forKey: "emphasis") != nil) == motion)
        bar.mouseExited(with: event)
        precondition(handle.opacity == 0 && fill.bounds.height == 2 && handle.animation(forKey: "elapsed") == nil)
        island.collapse()
        precondition(fill.animation(forKey: "elapsed") == nil && handle.animation(forKey: "emphasis") == nil)
        let fraction = fill.bounds.width / (bar.bounds.width - 2 * bar.inset)
        precondition(abs(fraction - 0.25) < 0.01)
        settle(0.39)
        precondition(!board.track.revealing && board.track.layer?.mask == nil)
        island.open(.todos)
        print("PASS — title dwell and cancellation, uninterrupted playhead hover and actual progress during fold")

        layout()
        board.show(.shelf)
        layout()
        settle(0.055)
        let x = board.scroll.layer?.presentation()?.transform.m41 ?? 0
        board.show(.todos)
        if motion && x > 0.3 {
            let group = board.scroll.layer?.animation(forKey: "page") as? CAAnimationGroup
            let slide = group?.animations?.first as? CABasicAnimation
            let start = (slide?.fromValue as? NSNumber)?.doubleValue
            precondition(start.map { $0 >= 0 && $0 <= 9 } == true)
        }
        for i in 0..<40 {
            board.show(i.isMultiple(of: 2) ? .shelf : .todos)
            layout()
            let top = board.table.view(atColumn: 0, row: 0, makeIfNecessary: true) as! ListRow
            precondition(top.toggle.isHidden == (board.page == .shelf))
            precondition((top.toggle.onPress == nil) == (board.page == .shelf))
            precondition((top.toolTip?.contains("file-0.pdf") == true) == (board.page == .shelf))
        }
        print("PASS — interrupted list motion, same-sized row actions and titles after rapid tab switches")

        board.show(.shelf)
        let selected = IndexSet(integersIn: 17..<20)
        board.table.selectRowIndexes(selected, byExtendingSelection: false)
        board.table.scrollRowToVisible(19)
        layout()
        let origin = board.scroll.contentView.bounds.minY
        precondition(origin > 0)
        board.tabs.onSelect?(.shelf)
        board.trayBar?.files.onPress?()
        precondition(store.save("Unrelated task"))
        layout()
        precondition(board.table.selectedRowIndexes == selected && board.scroll.contentView.bounds.minY == origin)
        island.beginDrop(.pdf)
        layout()
        let zone = board.empty
        let tools = zone.convert(CGPoint(x: zone.toolsRect.midX, y: zone.toolsRect.midY), to: nil)
        zone.highlight(at: tools)
        precondition(zone.targetingTools && (zone.layer?.animation(forKey: "transition") != nil) == motion)
        island.finishDrop([])
        layout()
        precondition(!zone.dropping && !zone.targetingTools && zone.layer?.animation(forKey: "transition") == nil)
        precondition(board.table.selectedRowIndexes == selected && board.scroll.contentView.bounds.minY == origin)
        island.beginDrop(.image)
        store.removeFile(store.files[0].id)
        island.finishDrop([])
        layout()
        precondition(board.table.selectedRow == -1 && board.table.numberOfRows == 19)
        board.show(.todos)
        board.table.scrollRowToVisible(18)
        layout()
        let taskY = board.scroll.contentView.bounds.minY
        island.beginDrop(.pdf)
        island.finishDrop([])
        layout()
        precondition(taskY > 0 && board.page == .todos && board.scroll.contentView.bounds.minY == taskY)
        print("PASS — repeat clicks, unrelated updates and cancelled drags preserve position and only valid selections")

        store.clipboard.insert(Clip(value: .image(Data([1]), .png), preview: "Picture", thumbnail: nil, cost: 1))
        board.show(.screenshots)
        layout()
        board.table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        store.clipboard.insert(Clip(value: .text("New"), preview: "New", thumbnail: nil, cost: 3))
        precondition(board.table.selectedRow == 0)
        store.clipboard.clear(screenshots: true)
        precondition(board.table.numberOfRows == 0 && board.table.selectedRow == -1)
        board.show(.clipboard)
        precondition(board.table.numberOfRows == 1)
        store.clipboard.clear()
        precondition(board.table.numberOfRows == 0)
        print("PASS — independent history updates, stable screenshot selection and immediate clearing")
    }
}
