import AppKit

extension NookTests {
    static func testOptionsAndLeave() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("NookOptions-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let suite = "local.nook.test.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let store = Store(file: root.appendingPathComponent("tasks.json"), defaults: defaults)
        let geometry = Geometry(screen: CGRect(x: -25000, y: -25000, width: 1440, height: 900),
                                menu: 30, safe: 0, left: nil, right: nil)
        let island = Island(geometry: geometry, store: store, media: Media(), inbox: CodexInbox(home: root))
        defer { island.tearDown() }
        func settle(_ time: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(time)) }
        island.open(.todos)
        let board = island.dashboard!
        island.panel.ignoresMouseEvents = true
        precondition(!NSScreen.screens.contains { $0.frame.intersects(island.panel.frame) })
        island.panel.orderFrontRegardless()
        board.focus()
        island.exited()
        settle(0.44)
        precondition(!island.expanded && !island.pinned)
        island.open(.todos)
        board.entry.stringValue = "待办草稿"
        board.focus()
        precondition(board.typing && board.entry.currentEditor() != nil)
        island.exited()
        settle(0.44)
        precondition(!island.expanded && board.entry.stringValue == "待办草稿" && store.tasks.isEmpty)
        island.open(.todos)
        board.focus()
        island.textKeyPressed()
        island.exited()
        settle(0.44)
        if island.panel.isKeyWindow { precondition(island.expanded) }
        settle(1.5)
        precondition(!island.expanded && board.entry.stringValue == "待办草稿")
        island.open(.todos)
        island.draggingOut = true
        island.exited()
        settle(0.44)
        precondition(island.expanded)
        island.draggingOut = false
        settle(0.76)
        precondition(!island.expanded && board.entry.stringValue == "待办草稿")
        print("PASS — focused input, unsaved text, missed exit during drag and automatic retry")

        island.open(.todos)
        island.togglePin()
        island.exited()
        settle(0.42)
        precondition(island.expanded && island.pinned)
        // Only the field editor needs an ordered window. Release it before
        // performing menu actions in the command-line runner without NSApp.run.
        island.panel.orderOut(nil)
        weak var released: OptionsPanel?
        autoreleasepool {
            let menu = island.makeOptionsMenu()
            menu.performActionForItem(at: menu.indexOfItem(withTitle: "设置…"))
            let pane = board.options!
            released = pane
            precondition(board.page == .options && pane.section == .music)
            func controls<T: NSView>(_ type: T.Type) -> [T] {
                pane.subviews.flatMap(\.subviews).compactMap { $0 as? T }
            }
            let mode = controls(NSSegmentedControl.self).first!
            precondition(mode.segmentCount == 2 && (0...1).contains(mode.selectedSegment))
            let savedMode = UserDefaults.standard.object(forKey: Media.keyMode)
            defer { UserDefaults.standard.set(savedMode, forKey: Media.keyMode) }
            for index in [1, 0] {
                mode.selectedSegment = index
                mode.sendAction(mode.action, to: mode.target)
                precondition(UserDefaults.standard.bool(forKey: Media.keyMode) == (index == 1))
                precondition(mode.isSelected(forSegment: index) && !mode.isSelected(forSegment: 1-index))
            }
            let categories = pane.subviews.compactMap { $0 as? NSSegmentedControl }.first!
            categories.selectedSegment = OptionsPanel.Section.shelf.rawValue
            categories.sendAction(categories.action, to: categories.target)
            precondition(pane.section == .shelf)
            let toggles = controls(NSButton.self).filter { !($0 is ActionButton) }
            precondition(toggles.count == 2 && toggles[0].state == .on && toggles[1].state == .off)
            toggles[0].performClick(nil)
            precondition(!store.removeAfterDrop && !store.clipboard.showPreview)
            toggles[1].performClick(nil)
            precondition(!store.removeAfterDrop && store.clipboard.showPreview)
            pane.select(.lyrics)
            let sources = controls(ActionButton.self).first { $0.toolTip == "歌词来源" }!
            sources.performClick(nil)
            precondition(pane.showingSources)
            precondition(controls(NSButton.self).filter { !($0 is ActionButton) }.count == LyricPlayer.allCases.count)
            for _ in 0..<15 {
                for section in OptionsPanel.Section.allCases {
                    pane.select(section)
                    precondition(board.frame.height == pane.bodyHeight + board.lyricHeight)
                    precondition(pane.frame.maxY + 18 == pane.bodyHeight && pane.frame.width == board.bounds.width - 40)
                }
            }
            pane.close.performClick(nil)
            precondition(board.page == .todos && board.entry.stringValue == "待办草稿")
        }
        settle(0.12)
        precondition(released == nil && board.options == nil)
        print("PASS — menu, settings categories, independent switches, player sources, back navigation and panel release")
    }
}
