import AppKit

@main
struct NookTests {
    static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        testMenuClearance()
        testPolish()
        testHoverQuit()
        testMediaKeyAccess()
        testHealth()
        try testIncoming()
        try testAmbientMotion()
        try testNoticeMotion()
        try testInteractionPolish()
        try testSearch()
        try testOptionsAndLeave()
        try testPersonalization()
        try testNewFeatures()
        try testNetEaseLyrics()
        try testLyricPlayers()
        try testMusicActions()
        try testCompletions()
        try testMedia()
        testCoverTransitions()
        try testStableTransport()
        try testPerformance()
        try testIslandMotion()
        try testScenes()
        try testIslandFeatures()
        try testTools()
        try testExtras()
        try testActions()
        try testSharingAndDownloads()

        testSpectrum()
        testControls()
        try testReminders()
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("NookTest-\(UUID())")
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        let file = temp.appendingPathComponent("test.json")
        let store = Store(file: file)
        precondition(store.tasks.isEmpty && !store.failedToRead)
        precondition(!store.save("   \n "))
        precondition(store.save("  测试  "))
        let id = store.tasks[0].id
        precondition(store.tasks[0].title == "测试")
        precondition(store.save("已编辑", editing: id))
        precondition(store.toggle(id) && store.pending == 0)
        precondition(Store(file: file).tasks == store.tasks)
        precondition(store.toggle(id) && store.pending == 1)
        precondition(store.delete(id) && Store(file: file).tasks.isEmpty)
        let bad = temp.appendingPathComponent("bad.json")
        try Data("broken".utf8).write(to: bad)
        let unreadable = Store(file: bad)
        precondition(unreadable.failedToRead && !unreadable.save("不得覆盖"))
        let unchanged = try String(contentsOf: bad, encoding: .utf8)
        precondition(unchanged == "broken")
        print("PASS — task edits, persistence and read failure")
        let local = temp.appendingPathComponent("示例 1.txt")
        try Data("Nook".utf8).write(to: local)
        let nested = temp.appendingPathComponent("nested/../示例 1.txt")
        store.park([local, nested, temp, URL(string:"https://example.com")!])
        precondition(store.files.count == 2)
        let old = store.files[0]
        store.park([local])
        precondition(store.files.count == 2 && store.files[0] == old)
        store.removeFile(old.id)
        precondition(store.files.count == 1)
        store.park((0..<300).map{ temp.appendingPathComponent("file\($0)") })
        precondition(store.files.count == ShelfLogic.maxItems)
        store.emptyShelf()
        let data = try Data(contentsOf: local)
        precondition(data == Data("Nook".utf8))
        print("PASS — local files, deduplication, capacity and original contents")
        for action in Transport.allCases {
            let pair = SystemKeys.events(action)
            precondition(pair.count == 2)
            for (i, event) in pair.enumerated() {
                let value = NSEvent(cgEvent: event)!
                precondition(value.subtype.rawValue == 8)
                precondition(value.data1 == (Int(action.keyCode) << 16) | (i == 0 ? 0xA00 : 0xB00))
            }
        }
        print("PASS — three media-key event pairs")
        let left = Geometry(screen: CGRect(x: -1920, y: 40, width: 1920, height: 1080),
                            menu: 30, safe: 0, left: nil, right: nil)
        let notebook = Geometry(screen: CGRect(x: 0, y: -982, width: 1512, height: 982),
                                menu: 38, safe: 38, left: 666, right: 666)
        precondition(left.rect(true).midX == -960 && left.rect(false).maxY == 1120)
        precondition(notebook.cutout == 180 && notebook.rect(false).maxY == 0 && notebook.inset == 38)
        let retina = Geometry(screen: CGRect(x: 0, y: 0, width: 1470, height: 956),
                              menu: 33, safe: 32, left: 645.5, right: 645.5)
        let offset = Geometry(screen: CGRect(x: -1470, y: -956, width: 1470, height: 956),
                              menu: 33, safe: 32, left: 644, right: 647)
        precondition(retina.cutout == 179 && retina.compact.width == 268)
        precondition(retina.rect(false).minX == 601 && retina.rect(true).minX == 539)
        precondition(offset.centerX == -736.5)
        for screen in [left, notebook, retina, offset] {
            for open in [false, true] {
                let rect = screen.rect(open)
                precondition(rect.maxY == screen.screen.maxY && rect.midX == screen.centerX)
                precondition(rect.minX == floor(rect.minX) && rect.maxX == ceil(rect.maxX))
                let leftGap = screen.centerX - screen.cutout/2 - rect.minX
                let rightGap = rect.maxX - (screen.centerX + screen.cutout/2)
                precondition(leftGap == rightGap && leftGap >= 44)
                let surface = Surface(frame: CGRect(origin: .zero, size: rect.size))
                surface.apply(screen, open: open, animated: false)
                surface.layoutSubtreeIfNeeded()
                precondition(surface.layer?.backgroundColor == NSColor.ink(0x000000).cgColor)
                let capsule = surface.capsule
                let art = capsule.cover.frame
                let mark = capsule.completion.frame
                precondition(art.width == 22 && art.size == mark.size && art.midY == mark.midY)
                precondition(abs(art.midX - 22) <= 0.5 && capsule.levels.frame == mark)
                precondition(art.midX + mark.midX == capsule.bounds.width)
                precondition(art.maxX < capsule.bounds.midX-screen.cutout/2)
                let path = surface.shape(screen, open: open)
                precondition(path.contains(.init(x: 0.5, y: 0.5)))
                precondition(path.contains(.init(x: rect.width-0.5, y: 0.5)))
                precondition(!path.contains(.init(x: 0.5, y: rect.height-0.5)))
            }
        }
        print("PASS — pure black backing, mirrored slots and integral edges on centered and offset camera displays")
        let media = Media()
        weak var weakIsland: Island?
        weak var weakView: Dashboard?
        weak var weakPanel: IslandPanel?
        autoreleasepool {
            let a = Island(geometry: left, store: store, media: media)
            let b = Island(geometry: notebook, store: store, media: media)
            for panel in [a.panel, b.panel] {
                let behavior = panel.collectionBehavior
                precondition(behavior.contains([.canJoinAllSpaces, .transient, .fullScreenNone, .fullScreenDisallowsTiling]))
                precondition(behavior.intersection([.stationary, .fullScreenAuxiliary, .canJoinAllApplications, .fullScreenPrimary]).isEmpty)
            }
            print("PASS — panels follow desktops and hide in Mission Control and full-screen Spaces")
            weakIsland = b
            weakPanel = b.panel
            a.beginDrop()
            a.finishDrop([local, temp])
            a.dashboard?.show(.todos)
            a.dashboard?.entry.stringValue = "保留草稿"
            a.collapse(animated: false)
            a.entered()
            RunLoop.main.run(until: .init(timeIntervalSinceNow: 0.13))
            precondition(!a.expanded && !a.panel.onDesktop && a.dashboard?.entry.stringValue == "保留草稿")
            precondition(store.files.count == 2)
            b.open()
            weakView = b.dashboard
            let board = b.dashboard!
            precondition(board.frame.minY == notebook.inset)
            precondition(board.tabs.frame.minX == board.bounds.width-board.playback.frame.maxX)
            precondition(board.scroll.frame.minX == board.tabs.frame.minX && board.scroll.frame.midX == board.bounds.midX)
            precondition(board.progress.frame.minX+board.progress.inset == board.tabs.frame.minX)
            precondition(board.progress.frame.maxX-board.progress.inset == board.playback.frame.maxX)
            testScrubber(board)
            precondition(board.page == .shelf && board.table.numberOfRows == 2)
            let writer = board.tableView(board.table, pasteboardWriterForRow: 0) as? NSURL
            precondition(writer?.path == local.path)
            let pb = NSPasteboard.withUniqueName()
            precondition(pb.writeObjects([writer!]))
            let result = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly:true]) as? [URL]
            precondition(result?.first?.path == local.path)
            pb.releaseGlobally()
            store.emptyShelf()
            precondition(board.table.numberOfRows == 0)
            board.tabs.todos.performClick(nil)
            precondition(board.page == .todos && board.tabs.shelf.countText == nil)
            precondition(board.entry.placeholderAttributedString?.string == "添加今日待办")
            board.entry.updateHint(focused: true)
            precondition(board.entry.placeholderAttributedString == nil)
            board.endFocus()
            precondition(board.entry.placeholderAttributedString?.string == "添加今日待办")
            store.save("多屏同步")
            precondition(board.table.numberOfRows == 1 && a.surface.capsule.counts.0 == 1)
            precondition(board.tabs.todos.countText?.string == "1")
            board.tabs.shelf.performClick(nil)
            precondition(board.page == .shelf && board.table.numberOfRows == 0)
            let options = b.makeOptionsMenu()
            let removed = ["新建待办", "番茄钟与今日统计…", "智能截图暂存", "剪贴板历史"]
            precondition(options.items.prefix(4).map(\.title) == ["镜子", "固定展开", "全局搜索", "蓝牙设备"])
            precondition(removed.allSatisfy { options.item(withTitle: $0) == nil })
            precondition(options.items.map(\.title) == ["镜子", "固定展开", "全局搜索", "蓝牙设备", "", "设置…", "退出 Nook"])
            precondition(options.items.allSatisfy { $0.state == .off && $0.submenu == nil })
            precondition(options.items.first?.isSeparatorItem == false && options.items.last?.isSeparatorItem == false)
            precondition(!zip(options.items, options.items.dropFirst()).contains { $0.isSeparatorItem && $1.isSeparatorItem })
            print("PASS — mirror and pin in More, previous settings and separators preserved")
            let pin = board.pin
            let pinFrame = pin.frame
            let tabs = [board.tabs.todos, board.tabs.shelf, board.tabs.codex]
            let slots = tabs.map { $0.convert($0.bounds, to: board) }
            let more = board.more.frame
            let timer = board.timerControl.frame
            let strip = board.more.superview!
            let glass = strip.layer!.sublayers!.compactMap { $0 as? CAGradientLayer }.first!
            let pinPoint = CGPoint(x: pinFrame.midX, y: pinFrame.midY)
            func checkTools(_ pinned: Bool) {
                precondition(tabs.map { $0.convert($0.bounds, to: board) } == slots && board.more.frame == more)
                precondition(board.completion.frame.maxX <= board.tabs.frame.maxX)
                precondition(board.timerControl.frame.maxX == (pinned ? pinFrame.minX : more.minX))
                precondition(board.timerControl.frame.minX > board.tabs.frame.maxX)
                precondition(glass.frame == board.timerControl.frame.union(more).insetBy(dx: 0, dy: 2))
                precondition(pin.isHidden == !pinned && pin.isEnabled == pinned)
                let hit = strip.hitTest(strip.convert(pinPoint, to: board))
                precondition(pinned ? hit === pin : hit === board.timerControl.toggle)
            }
            precondition(timer.width == 80 && more.width == 38 && timer.midY == more.midY)
            precondition(more.maxX == board.bounds.width - board.tabs.frame.minX)
            for (i, tab) in slots.enumerated() {
                precondition(tab.width == 44 && tab.height == 32 && tab.midY == timer.midY)
                precondition(tab.minX == board.tabs.frame.minX + CGFloat(i) * tab.width)
            }
            checkTools(false)
            let tilt = pin.glyph.transform
            precondition(abs(atan2(tilt.m12, tilt.m11) - 25 * .pi / 180) < 0.001)
            precondition(pin.glyph.sublayers?.first?.opacity == 0)
            precondition(pin.isHidden && pin.image != nil && pin.state == .off)
            precondition(pin.frame.midY == board.tabs.frame.midY && pin.frame.minX > board.tabs.frame.maxX)
            precondition(pin.toolTip == "固定展开" && !b.pinned)
            b.checkLeave()
            options.performActionForItem(at: options.indexOfItem(withTitle: "固定展开"))
            checkTools(true)
            precondition(b.makeOptionsMenu().item(withTitle: "固定展开") == nil)
            precondition(b.pinned && !a.pinned && pin.state == .on && pin.toolTip == "取消固定")
            precondition(CATransform3DIsIdentity(pin.glyph.transform) && pin.glyph.sublayers?.first?.opacity == 1)
            precondition(pin.frame == pinFrame)
            board.show(.todos)
            b.checkLeave()
            RunLoop.main.run(until: .init(timeIntervalSinceNow: 0.4))
            precondition(b.expanded && b.pinned && !pin.isHidden)
            pin.performClick(nil)
            checkTools(false)
            precondition(!b.pinned && pin.state == .off && pin.toolTip == "固定展开")
            precondition(CATransform3DEqualToTransform(pin.glyph.transform, tilt) && pin.frame == pinFrame)
            let outside = !b.containsPointer(true)
            RunLoop.main.run(until: .init(timeIntervalSinceNow: 0.55))
            if outside && !b.containsPointer(true) { precondition(!b.expanded) }
            b.open()
            b.togglePin()
            precondition(pin.state == .on && pin.toolTip == "取消固定")
            b.togglePin()
            precondition(pin.state == .off && pin.toolTip == "固定展开")
            for _ in 0..<20 { b.togglePin() }
            checkTools(false)
            precondition(pin.glyph.sublayers?.count == 1 && pin.glyph.animationKeys()?.isEmpty != false)
            precondition(CATransform3DEqualToTransform(pin.glyph.transform, tilt) && !b.pinned)
            print("PASS — two-button glass toolbar, fixed tabs, menu pin, timer hit testing, rapid toggles and display isolation")
            b.collapse(animated: false)
            precondition(b.panel.frame == notebook.rect(false))
            a.tearDown()
            b.tearDown()
        }
        RunLoop.main.run(until: .init(timeIntervalSinceNow: 0.15))
        precondition(weakIsland == nil, "island retained")
        precondition(weakView == nil, "dashboard retained")
        precondition(weakPanel == nil, "panel retained")
        print("PASS — separate display coordinates, shared state, URL drag round trip, window release")
        if CommandLine.arguments.contains("--stress") {
            let cycles = CommandLine.arguments.contains("--long") ? 2000 : 500
            let a = Island(geometry: Geometry(NSScreen.screens[0]), store: store, media: media,
                           inbox: stressInbox(home: temp))
            var loadedLists = 0
            let art = NSImage(size: CGSize(width: 96, height: 96), flipped: false) { rect in
                NSColor.orange.setFill(); rect.fill(); return true
            }.cgImage(forProposedRect: nil, context: nil, hints: nil)!
            func footprint() -> UInt64 {
                var i = task_vm_info_data_t()
                var n = mach_msg_type_number_t(MemoryLayout.size(ofValue: i) / MemoryLayout<integer_t>.size)
                let status = withUnsafeMutablePointer(to: &i) {
                    $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) {
                        task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n)
                    }
                }
                precondition(status == KERN_SUCCESS)
                return i.phys_footprint
            }
            for i in 1...cycles {
                autoreleasepool {
                    a.open(.todos)
                    if i % 5 == 0 {
                        store.charge = HeadsetCharge(name: "Test", level: i % 101)
                        media.receive(MediaSnapshot(title: "Test · An extended track title for hover preview", playing: true, cover: art))
                        a.dashboard?.track.reveal(reduceMotion: false)
                        precondition(a.dashboard?.cover.image === art && a.dashboard?.cover.frame.width == 46)
                        store.charge = nil
                        a.dashboard?.show(.timer)
                        a.dashboard?.show(.clipboard)
                        a.dashboard?.show(.screenshots)
                    }
                    a.dashboard?.show(.codex)
                    if i % 10 == 0 {
                        RunLoop.main.run(until: .init(timeIntervalSinceNow: 0.01))
                        if a.dashboard?.chats.count == 1 { loadedLists += 1 }
                    }
                    a.beginDrop()
                    if let zone = a.dashboard?.empty, i % 5 == 0 {
                        let point = zone.convert(CGPoint(x: zone.airDropRect.midX, y: zone.airDropRect.midY), to: nil)
                        precondition(zone.highlight(at: point))
                    }
                    a.finishDrop([local, temp, bad])
                    a.dashboard?.layoutSubtreeIfNeeded()
                    store.emptyShelf()
                    a.collapse(animated: false)
                    precondition(a.dashboard?.track.revealing == false && a.dashboard?.empty.targetingAirDrop == false)
                    CATransaction.flush()
                }
                if i % 10 == 0 { RunLoop.main.run(until: .init(timeIntervalSinceNow: 0.02)) }
                if i % 100 == 0 {
                    print("Cycle", i, "physical footprint", footprint(), "bytes")
                    fflush(stdout)
                }
            }
            a.tearDown()
            RunLoop.main.run(until: .init(timeIntervalSinceNow: 0.3))
            precondition(loadedLists > 0)
            print("PASS — \(loadedLists) completed chat loads interleaved with rapid tab changes")
            print("PASS — \(cycles) cycles, pid", getpid())
            fflush(stdout)
            if CommandLine.arguments.contains("--leaks") {
                RunLoop.main.run(until: .init(timeIntervalSinceNow: 20))
            }
        }
    }
}
