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
        weak var closed: PreferencesPanel?
        autoreleasepool {
            let settings = PreferencesPanel(store: store, media: island.media)
            closed = settings
            var requests = [PreferencePage]()
            store.presentPreferences = { [weak settings] page in
                requests.append(page)
                settings?.select(page)
            }
            let menu = island.makeOptionsMenu()
            menu.performActionForItem(at: menu.indexOfItem(withTitle: "设置…"))
            precondition(requests == [.look] && settings.page == .look && settings.options == nil)
            precondition(board.page == .todos && island.expanded && island.pinned)
            let compact = island.geometry.rect(false)
            island.collapse(animated: false)
            var sidebar = [NSButton]()
            func collect(_ view: NSView) {
                if let button = view as? NSButton, button.accessibilityRole() == .radioButton { sidebar.append(button) }
                view.subviews.forEach(collect)
            }
            collect(settings.contentView!)
            precondition(sidebar.count == 7)
            sidebar[PreferencePage.music.rawValue].performClick(nil)
            precondition(settings.page == .music)
            var pane = settings.options!
            released = pane
            func controls<T: NSView>(_ type: T.Type) -> [T] {
                pane.subviews.flatMap(\.subviews).compactMap { $0 as? T }
            }
            let mode = controls(NSSegmentedControl.self).first!
            precondition(mode.segmentCount == 2 && (0...1).contains(mode.selectedSegment))
            let savedMode = UserDefaults.standard.object(forKey: Media.keyMode)
            defer { UserDefaults.standard.set(savedMode, forKey: Media.keyMode) }
            var settingsOpens = 0
            let permission = MediaKeyAccess(status: { .blocked }, request: { false },
                                            openSettings: { settingsOpens += 1 }, granted: { preconditionFailure() })
            pane.media.keyAccess = permission
            for index in [1, 0] {
                mode.selectedSegment = index
                mode.sendAction(mode.action, to: mode.target)
                precondition(UserDefaults.standard.bool(forKey: Media.keyMode) == (index == 1))
                precondition(mode.isSelected(forSegment: index) && !mode.isSelected(forSegment: 1-index))
                precondition(permission.watching == (index == 1))
                if index == 1 {
                    for action in Transport.allCases {
                        pane.media.send(action) { preconditionFailure("Denied media keys must open settings, not a banner") }
                    }
                }
            }
            precondition(settingsOpens == 1)
            pane.media.keyAccess = nil
            sidebar[PreferencePage.shelf.rawValue].performClick(nil)
            pane = settings.options!
            precondition(pane.section == .shelf)
            let toggles = controls(NSButton.self).filter { !($0 is ActionButton) }
            precondition(toggles.count == 3 && toggles[0].state == .on && toggles[1].state == .off && toggles[2].state == .off)
            toggles[0].performClick(nil)
            precondition(!store.removeAfterDrop && !store.clipboard.showPreview)
            toggles[1].performClick(nil)
            precondition(!store.removeAfterDrop && store.clipboard.showPreview)
            toggles[2].performClick(nil)
            precondition(store.incoming.enabled && IncomingFolder(defaults: defaults).enabled)
            store.incoming.enabled = false
            settings.select(.lyrics)
            pane = settings.options!
            let sources = controls(ActionButton.self).first { $0.toolTip == "歌词来源" }!
            sources.performClick(nil)
            precondition(pane.showingSources)
            precondition(controls(NSButton.self).filter { !($0 is ActionButton) }.count == LyricPlayer.allCases.count)
            settings.cancelOperation(nil)
            precondition(!pane.showingSources && settings.page == .lyrics)
            for _ in 0..<15 {
                for page in PreferencePage.allCases {
                    settings.select(page)
                    precondition((settings.options == nil) == page.showsPreview)
                    if let child = settings.options {
                        precondition(child.section == page && child.frame.width == 434 && child.frame.maxY < 438)
                    }
                    precondition(!island.expanded && island.panel.frame == compact)
                }
            }
            settings.close()
            store.presentPreferences = nil
            precondition(board.page == .todos && board.entry.stringValue == "待办草稿")
        }
        settle(0.12)
        precondition(released == nil && closed == nil)
        print("PASS — direct settings window, seven sidebar items, switches, sources, draft preservation and window release")
    }
}
