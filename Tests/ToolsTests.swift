import AppKit

extension NookTests {
    static func testTools() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("NookTools-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "local.nook.test.\(UUID())"
        let prefs = UserDefaults(suiteName: suite)!
        defer { prefs.removePersistentDomain(forName: suite) }
        let store = Store(file: root.appendingPathComponent("tasks.json"), defaults: prefs)
        let island = Island(geometry: Geometry(NSScreen.screens[0]), store: store, media: Media(),
                            inbox: CodexInbox(home: root))
        defer { island.tearDown() }
        let files = ["A", "B", "C"].map { root.appendingPathComponent($0) }
        for file in files { try Data("test".utf8).write(to: file) }
        store.park(Array(files.prefix(2)))
        island.open(.shelf)
        // Offscreen clipboard waits outlast the normal hover timeout.
        island.togglePin()
        let board = island.dashboard!
        let first = IndexSet(integer: 0)
        for operation: NSDragOperation in [[], .delete, .move] {
            board.beginTransfer(rows: first)
            board.finishTransfer(operation)
            precondition(store.files.count == 2)
        }
        board.beginTransfer(rows: first)
        store.park([files[2]])
        board.finishTransfer(.copy)
        precondition(store.files.map(\.name) == ["C","B"])
        board.beginTransfer(rows: first)
        store.removeFile(store.files[0].id)
        store.park([files[2]])
        board.finishTransfer(.generic)
        precondition(store.files.map(\.name) == ["C","B"])
        store.removeAfterDrop = false
        board.beginTransfer(rows: first)
        board.finishTransfer(.link)
        precondition(store.files.count == 2)
        store.removeAfterDrop = true
        board.beginTransfer(rows: IndexSet(integersIn: 0..<2))
        board.finishTransfer(.link)
        precondition(store.files.isEmpty)
        for file in files { let data = try Data(contentsOf: file); precondition(data == Data("test".utf8)) }
        print("PASS — external drop success, cancellation, reorder, re-add, retention, original files and multi-selection")

        let clock = store.focus
        let now = Calendar.current.startOfDay(for: Date()).addingTimeInterval(12*3600)
        precondition(clock.focusMinutes == 25 && clock.breakMinutes == 5)
        clock.configure(focus: 200, rest: 100)
        precondition(clock.focusMinutes == 90 && clock.breakMinutes == 30)
        clock.configure(focus: 0, rest: -1)
        precondition(clock.focusMinutes == 1 && clock.breakMinutes == 0)
        clock.configure(focus: 35, rest: 7)
        var events = [IslandNotice]()
        clock.onFinish = { events.append($0) }
        clock.toggle(nil, now: now)
        clock.configure(focus: 20, rest: 7)
        precondition(clock.remaining(at: now) == 35*60)
        let end = now.addingTimeInterval(35*60)
        clock.refresh(now: end)
        precondition(clock.resting && clock.remaining(at: end) == 420)
        precondition(clock.summary(at: end).rounds == 1 && clock.summary(at: end).minutes == 35)
        precondition(events.count == 1 && events[0].detail.contains("35") && events[0].detail.contains("7"))
        clock.toggle(nil, now: end.addingTimeInterval(20))
        precondition(clock.paused && clock.resting)
        let restored = FocusClock(defaults: prefs)
        precondition(restored.paused && restored.resting && restored.summary(at: end).minutes == 35)
        clock.toggle(nil, now: end.addingTimeInterval(120))
        clock.refresh(now: end.addingTimeInterval(520))
        precondition(!clock.active && events.count == 2 && events[1].title == "休息结束")
        precondition(clock.summary(at: end.addingTimeInterval(86400)).rounds == 0)
        clock.toggle(nil, now: now)
        clock.stop()
        precondition(clock.summary(at: now).rounds == 1)
        clock.configure(focus: 5, rest: 0)
        clock.toggle(nil, now: now)
        clock.refresh(now: now.addingTimeInterval(360))
        precondition(!clock.active && clock.summary(at: now).minutes == 40)
        let timer = board.timerControl.toggle
        let rightClick = NSEvent.mouseEvent(with: .rightMouseDown,
            location: timer.convert(NSPoint(x: 10, y: 12), to: nil), modifierFlags: [],
            timestamp: 0, windowNumber: island.panel.windowNumber, context: nil,
            eventNumber: 0, clickCount: 1, pressure: 1)!
        timer.rightMouseDown(with: rightClick)
        precondition(board.page == .timer && board.settings?.stats.stringValue.contains("40 分钟") == true)
        board.settings?.focus.plus.onPress?()
        precondition(clock.focusMinutes == 6 && board.timerControl.toggle.stamp.string == "06:00")
        board.settings?.close.onPress?()
        precondition(board.page == .shelf)
        let legacy = Date().addingTimeInterval(400)
        prefs.set(try JSONEncoder().encode(["end":legacy]), forKey:"nook.focus")
        let upgraded = FocusClock(defaults:prefs)
        precondition(upgraded.active && upgraded.remaining() > 395)
        print("PASS — adjustable focus, automatic rest, pause, skip, local day rollover, totals, new toolbar and legacy session")

        let paste = NSPasteboard.withUniqueName()
        defer { paste.releaseGlobally() }
        func write(_ value: String, marker: String? = nil) {
            let item = NSPasteboardItem()
            item.setString(value, forType:.string)
            if let marker { item.setData(Data(), forType: .init(marker)) }
            paste.clearContents()
            precondition(paste.writeObjects([item]))
        }
        let history = store.clipboard
        write("before launch")
        history.start(paste)
        history.poll()
        precondition(history.items.isEmpty)
        for marker in ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType","com.agilebits.onepassword"] {
            write("private", marker: marker)
            precondition(Clip.read(from: paste) == nil)
        }
        write(String(repeating:"x",count:Clip.textLimit+1))
        precondition(Clip.read(from: paste) == nil)
        let sample = "  Example\ntext  "
        write(sample)
        history.poll()
        let deadline = Date().addingTimeInterval(2)
        while history.items.isEmpty && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        precondition(history.items.first?.value == .text(sample))
        let textID = history.items[0].id
        write("https://example.com/a?q=1")
        let link = Clip.read(from: paste)!
        history.insert(link)
        precondition(history.items.first?.value == .link("https://example.com/a?q=1"))
        history.insert(link)
        precondition(history.items.count == 2)
        let image = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:160,pixelsHigh:100,bitsPerSample:8,
                      samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        let data = image.representation(using:.png,properties:[:])!
        paste.clearContents()
        paste.setData(data, forType:.png)
        let picture = Clip.read(from: paste)!
        precondition(picture.thumbnail?.width == 160 && picture.isImage)
        var previews = 0
        history.onScreenshot = { _ in previews += 1 }
        func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.08)) }
        func mixed(_ bytes: Data, format: NSPasteboard.PasteboardType = .png, hidden: Bool = false) {
            let item = NSPasteboardItem()
            item.setString("https://example.org", forType: .URL)
            item.setString("OCR", forType: .string)
            item.setData(bytes, forType: format)
            if hidden { item.setData(Data(), forType: .init("org.nspasteboard.ConcealedType")) }
            paste.clearContents()
            precondition(paste.writeObjects([item]))
        }
        mixed(data, hidden: true)
        precondition(Clip.read(from: paste) == nil)
        mixed(Data())
        precondition(Clip.read(from: paste) == nil)
        autoreleasepool {
            let highDPI = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:2200,pixelsHigh:1100,bitsPerSample:8,
                      samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
            highDPI.bitmapData!.initialize(repeating: 180, count: highDPI.bytesPerRow * highDPI.pixelsHigh)
            let tiff = highDPI.representation(using:.tiff,properties:[.compressionMethod:NSBitmapImageRep.TIFFCompression.none.rawValue])!
            precondition(tiff.count > Clip.imageLimit)
            mixed(tiff, format: .tiff)
            let converted = Clip.read(from: paste)
            precondition(converted?.imageExtension == "png" && converted?.preview == "2200 × 1100")
        }
        let fileItem = NSPasteboardItem()
        fileItem.setString(files[0].absoluteString, forType: .fileURL)
        fileItem.setString(files[0].path, forType: .string)
        paste.clearContents()
        precondition(paste.writeObjects([fileItem]) && Clip.read(from: paste) == nil)
        mixed(data)
        history.poll()
        settle()
        precondition(previews == 1 && history.items.count == 2 && history.screenshots.count == 1)
        let shot = history.screenshots[0]
        precondition(shot.value == picture.value && shot.imageExtension == "png")
        history.insert(picture)
        precondition(history.screenshots.count == 1)
        board.trayBar?.clips.performClick(nil)
        precondition(board.page == .clipboard && board.table.numberOfRows == 2)
        let row = board.tableView(board.table, viewFor:nil, row:1) as! ClipRow
        row.layoutSubtreeIfNeeded()
        let click = NSPoint(x: 76, y: 18)
        precondition(row.hitTest(click) === row && row.hitTest(NSPoint(x: row.remove.frame.midX, y: row.remove.frame.midY)) === row.remove)
        row.copyButton.onPress?()
        precondition(paste.string(forType:.string) == sample && history.items.first?.id == textID)
        board.trayBar?.shots.performClick(nil)
        precondition(board.page == .screenshots && board.table.numberOfRows == 1 && board.table.rowHeight == ScreenshotRow.height)
        let imageRow = board.tableView(board.table, viewFor: nil, row: 0) as! ScreenshotRow
        imageRow.copyButton.onPress?()
        precondition(paste.data(forType:.png) == data && history.items.count == 2)
        history.poll()
        settle()
        precondition(previews == 1 && history.screenshots.count == 1)
        let drop = NSPasteboard.withUniqueName()
        defer { drop.releaseGlobally() }
        func startDrag() throws -> URL {
            let writer = board.tableView(board.table, pasteboardWriterForRow: 0)!
            drop.clearContents()
            precondition(drop.writeObjects([writer]))
            let urls = drop.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly:true]) as! [URL]
            let result = try Data(contentsOf: urls[0])
            precondition(urls.count == 1 && result == data)
            board.beginTransfer(rows: first)
            return urls[0]
        }
        let cancelled = try startDrag()
        board.finishTransfer([])
        precondition(history.screenshots.count == 1 && !FileManager.default.fileExists(atPath: cancelled.path))
        store.removeAfterDrop = false
        let kept = try startDrag()
        let firstExport = board.imageExport!
        defer { firstExport.expire() }
        board.finishTransfer(.copy)
        precondition(history.screenshots.count == 1 && FileManager.default.fileExists(atPath: kept.path))
        store.removeAfterDrop = true
        let shared = try startDrag()
        let secondExport = board.imageExport!
        defer { secondExport.expire() }
        let jpg = image.representation(using: .jpeg, properties: [:])!
        mixed(jpg, format: .init("public.jpeg"))
        let second = Clip.read(from: paste)!
        history.insert(second)
        board.finishTransfer(.copy)
        precondition(FileManager.default.fileExists(atPath: shared.path))
        precondition(history.screenshots.map(\.id) == [second.id] && history.items.count == 2)
        precondition(history.copy(second.id) && paste.data(forType: .init("public.jpeg")) == jpg)
        board.trayBar?.clear.performClick(nil)
        precondition(history.screenshots.isEmpty && history.items.count == 2)
        precondition(paste.data(forType: .init("public.jpeg")) == jpg)
        history.insert(picture)
        board.trayBar?.clips.performClick(nil)
        precondition(board.table.rowHeight == 36)
        precondition(history.copy(link.id) && paste.string(forType:.URL) == "https://example.com/a?q=1")
        row.remove.onPress?()
        precondition(history.items.count == 1)
        board.trayBar?.pause.performClick(nil)
        write("paused")
        history.poll()
        mixed(jpg, format: .init("public.jpeg"))
        history.poll()
        precondition(!history.recording && history.items.count == 1 && history.screenshots.count == 1)
        board.trayBar?.pause.performClick(nil)
        precondition(history.recording)
        history.poll()
        for index in 0..<25 {
            write("Clip \(index)")
            history.insert(Clip.read(from: paste)!)
        }
        precondition(history.items.count == 20 && history.items.first?.preview == "Clip 24")
        for i in 0..<4 {
            history.insert(Clip(value: .image(Data([UInt8(i)]),.png),preview:"test",thumbnail:nil,cost:5*1024*1024))
        }
        precondition(history.screenshots.count == 2 && history.items.count == 20 && history.bytes <= ClipboardHistory.maxBytes)
        board.trayBar?.clear.performClick(nil)
        precondition(history.items.isEmpty && history.screenshots.count == 2 && paste.string(forType:.string) == "Clip 24")
        history.clear(screenshots: true)
        precondition(history.bytes == 0)
        write("clear during read")
        history.poll()
        history.clear()
        settle()
        precondition(history.items.isEmpty)
        mixed(data)
        history.poll()
        history.clear()
        settle()
        precondition(history.screenshots.count == 1 && history.items.isEmpty)
        mixed(jpg, format: .init("public.jpeg"))
        history.poll()
        history.clear(screenshots: true)
        settle()
        precondition(history.screenshots.isEmpty)
        print("PASS — high DPI TIFF to full-size PNG and file-only exclusion")
        board.show(.clipboard)
        let refresh = board.trayBar!.refresh
        precondition(!refresh.isHiddenOrHasHiddenAncestor && refresh.frame.maxX <= board.trayBar!.pause.frame.minX)
        let continuity = "com.apple.is-remote-clipboard"
        write("手机上的文字", marker: continuity)
        let previous = paste.changeCount
        history.poll()
        settle()
        precondition(history.items.first?.fromContinuity == true && history.items.first?.value == .text("手机上的文字"))
        precondition(paste.changeCount == previous)
        let remoteRow = board.tableView(board.table, viewFor: nil, row: 0) as! ClipRow
        precondition(remoteRow.toolTip?.contains("通用剪贴板") == true)
        history.clear()
        history.poll(manual: { _ in preconditionFailure("A pending manual result survived Clear") })
        history.clear()
        settle()
        precondition(history.items.isEmpty)
        refresh.performClick(nil)
        settle()
        precondition(history.items.count == 1 && paste.changeCount == previous)
        write("https://example.org", marker: continuity)
        history.poll()
        settle()
        precondition(history.items.first?.value == .link("https://example.org") && history.items.count == 2)
        for kind in [NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"), .png, .fileURL] {
            let hidden = NSPasteboardItem()
            hidden.setData(Data(), forType: Clip.continuity)
            hidden.setString("不应记录", forType: .string)
            hidden.setData(data, forType: kind)
            paste.clearContents()
            precondition(paste.writeObjects([hidden]))
            let result = Clip.probe(paste)
            precondition(result.clip == nil && !result.waiting)
        }
        paste.clearContents()
        paste.setData(Data(), forType: Clip.continuity)
        precondition(Clip.probe(paste).waiting)
        history.poll()
        settle()
        write("新的本地文字")
        history.poll()
        settle()
        precondition(history.items.count == 3 && history.items.first?.fromContinuity == false)
        history.toggle()
        precondition(refresh.isHidden)
        write("已暂停", marker: continuity)
        history.poll()
        history.toggle()
        history.poll()
        settle()
        precondition(history.items.count == 3 && history.items.first?.value == .text("新的本地文字"))
        history.clear()
        print("PASS — Continuity text, URL, refresh, remote markers, privacy filtering and pause")
        history.suspend()
        island.togglePin()
        board.show(.screenshots)
        island.collapse(animated:false)
        island.open()
        precondition(board.page == .shelf)
        print("PASS — separate screenshots and text, mixed types, URL, PNG, JPEG, privacy, drag ID, cleanup, pause and budgets")
        try testMirror(island)
    }
}
