import AppKit

extension NookTests {
    static func testSharingAndDownloads() throws {
        func advance(_ seconds: Double) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }
        func waitFor(_ test: () -> Bool, line: UInt = #line) {
            let end = Date(timeIntervalSinceNow: 4)
            while !test() && Date() < end { advance(0.02) }
            precondition(test(), "Timed out at line \(line)")
        }
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("NookDownloads-\(UUID())", isDirectory: true)
        let folder = root.appendingPathComponent("Downloads", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        func write(_ name: String, tagged: Bool = false) throws -> URL {
            let url = folder.appendingPathComponent(name)
            try Data("example".utf8).write(to: url)
            if tagged {
                let tag = try PropertyListSerialization.data(fromPropertyList: ["https://example.invalid/sample"],
                                                               format: .binary, options: 0)
                let status = tag.withUnsafeBytes { setxattr(url.path, "com.apple.metadata:kMDItemWhereFroms",
                                                           $0.baseAddress, $0.count, 0, 0) }
                precondition(status == 0)
            }
            return url
        }
        _ = try write("already.pdf", tagged: true)
        var watcher: DownloadWatch? = DownloadWatch(folder: folder, delay: 0.14)
        weak var weakWatcher: DownloadWatch?
        weakWatcher = watcher
        var received = [String]()
        watcher?.onReady = { received += $0.map(\.lastPathComponent) }
        precondition(watcher!.start() && watcher!.start())
        advance(0.25)
        _ = try write("ordinary.txt")
        _ = try write(".hidden", tagged: true)
        _ = try write("work.tmp", tagged: true)
        try fm.createDirectory(at: folder.appendingPathComponent("Nook"), withIntermediateDirectories: false)
        _ = try write("Nook/result.zip", tagged: true)
        let part = try write("软件包.zip.crdownload")
        let tagged = try write("文稿.pdf", tagged: true)
        let link = folder.appendingPathComponent("symlink.pdf")
        try fm.createSymbolicLink(at: link, withDestinationURL: tagged)
        waitFor { received.contains("文稿.pdf") }
        advance(0.35)
        precondition(received == ["文稿.pdf"])
        let final = folder.appendingPathComponent("软件包.zip")
        try fm.moveItem(at: part, to: final)
        waitFor { received.contains("软件包.zip") }
        let safari = folder.appendingPathComponent("项目.pdf.download", isDirectory: true)
        try fm.createDirectory(at: safari, withIntermediateDirectories: false)
        _ = try write("项目.pdf", tagged: true)
        advance(0.55)
        precondition(received.count == 2)
        try fm.removeItem(at: safari)
        waitFor { received.contains("项目.pdf") }
        let unknown = try write("Unconfirmed 2734.crdownload")
        advance(0.45)
        let renamed = folder.appendingPathComponent("最终名称.csv")
        try fm.moveItem(at: unknown, to: renamed)
        waitFor { received.contains("最终名称.csv") }
        let delayed = try write("稍后标记.pdf")
        advance(0.95)
        precondition(!received.contains("稍后标记.pdf"))
        let attribute = Data("0081;00000000;Test;".utf8)
        let marked = attribute.withUnsafeBytes {
            setxattr(delayed.path, "com.apple.quarantine", $0.baseAddress, $0.count, 0, 0)
        }
        precondition(marked == 0)
        waitFor { received.contains("稍后标记.pdf") }
        var deferred = DeferredDownloads()
        deferred.append([renamed, tagged, link, unknown, tagged])
        precondition(deferred.take() == [renamed,tagged] && deferred.take().isEmpty)
        deferred.append((0..<160).map { folder.appendingPathComponent(String($0)) })
        precondition(deferred.files.count == 128 && deferred.files.first?.lastPathComponent == "32")
        print("PASS — unrelated partial filename, late metadata and bounded desktop deferral")
        watcher?.stop()
        _ = try write("stopped.pdf", tagged: true)
        advance(0.45)
        precondition(received == ["文稿.pdf", "软件包.zip", "项目.pdf", "最终名称.csv", "稍后标记.pdf"])
        watcher = nil
        precondition(weakWatcher == nil)
        print("PASS — live download events, temporary files, Safari packages, tagged files, old files, nested outputs and stop")

        var intent = HoverIntent(at: .zero, time: 0)
        precondition(!intent.ready(at: .init(x: 52,y: 1), time: 0.055))
        precondition(!intent.ready(at: .init(x: 92,y: 1), time: 0.11))
        precondition(!intent.ready(at: .init(x: 120,y: 1), time: 0.165))
        precondition(!intent.ready(at: .init(x: 120,y: 1), time: 0.275))
        precondition(intent.ready(at: .init(x: 120,y: 1), time: 0.33))
        var still = HoverIntent(at: .zero, time: 0)
        precondition(!still.ready(at: .init(x: 1,y: 1), time: 0.055))
        precondition(still.ready(at: .init(x: 2,y: 2), time: 0.11))
        print("PASS — hover ignores fast passes and responds to an intentional stop")

        let store = Store(file: root.appendingPathComponent("tasks.json"))
        let media = Media()
        let geometry = Geometry(screen: NSScreen.screens[0].frame, menu: 30, safe: 32, left: nil, right: nil)
        let island = Island(geometry: geometry, store: store, media: media, inbox: CodexInbox(home: root))
        defer { island.tearDown() }
        precondition(store.smartHover)
        island.panel.setFrame(geometry.noticeRect, display: false)
        let surface = island.surface
        surface.apply(geometry, open: false, animated: false, notice: .download([final,tagged]))
        surface.layoutSubtreeIfNeeded()
        let handle = surface.download!
        let point = handle.convert(NSPoint(x: 73,y: 19), to: nil)
        precondition(surface.hasDownload && surface.hitTest(point) === handle)
        let button = handle.airDrop
        let sharePoint = button.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
        precondition(surface.hitTest(sharePoint) === button)
        precondition(handle.dragItems(at: .zero).count == 2 && store.files.isEmpty)
        precondition(handle.accessibilityPerformPress())
        precondition(store.files.map(\.url) == [final,tagged] && island.dashboard?.page == .shelf && !surface.hasDownload)
        let board = island.dashboard!
        testHeaderInteractions(on: island)
        board.show(.todos)
        island.beginDrop()
        let zone = board.empty
        let target = zone.convert(NSPoint(x: zone.airDropRect.midX, y: zone.airDropRect.midY), to: nil)
        let mainZone = zone.convert(NSPoint(x: zone.bounds.midX, y: zone.bounds.midY), to: nil)
        precondition(zone.dropping && zone.highlight(at: target))
        precondition(!zone.highlight(at: mainZone) && !zone.targetingAirDrop)
        precondition(!island.canSwipe(at: .init(x: 20, y: 28)))
        island.finishDrop([])
        precondition(board.page == .todos && !zone.dropping && !zone.targetingAirDrop)
        precondition(!zone.highlight(at: target) && store.files.count == 2)
        print("PASS — shelf and AirDrop targets on a notched display, cancellation restores the page")
        board.show(.todos)
        board.entry.stringValue = "preserved draft"
        board.notice("文稿.pdf", files: [tagged])
        board.layoutSubtreeIfNeeded()
        precondition(!board.download.isHidden && board.download.urls == [tagged])
        precondition(board.download.frame.maxX < board.playback.frame.minX)
        precondition(board.entry.stringValue == "preserved draft" && board.page == .todos)
        board.hideDownload()
        precondition(board.download.isHidden && board.download.urls.isEmpty)
        board.show(.shelf)
        board.table.selectRowIndexes(IndexSet([0,1]), byExtendingSelection: false)
        let menu = board.shelfMenu(row: 0)!
        precondition(menu.item(withTitle: "隔空投送…") != nil)
        // Exercise the real service's capability test, replacing only the picker launch.
        var sent = [[URL]]()
        store.airDrop.launch = { [weak store] service, items in
            sent.append(items.map { $0 as URL })
            store?.airDrop.sharingService(service, didFailToShareItems: items, error: CocoaError(.userCancelled))
        }
        if NSSharingService(named: .sendViaAirDrop)?.canPerform(withItems: [final as NSURL,tagged as NSURL]) == true {
            menu.performActionForItem(at: menu.indexOfItem(withTitle:"隔空投送…"))
            waitFor { sent.count == 1 }
            precondition(sent[0] == [final, tagged] && store.files.count == 2)
            board.notice("文稿.pdf", files: [tagged])
            board.download.airDrop.onPress?()
            precondition(sent.count == 2 && sent[1] == [tagged] && board.download.isHidden)
            board.show(.todos)
            island.beginDrop()
            island.finishDrop([tagged,final], at: target)
            island.finishDrop([tagged,final], at: target)
            waitFor { sent.count == 3 }
            precondition(sent.last == [tagged,final] && store.files.map(\.url) == [final,tagged])
            precondition(!zone.dropping && board.page == .todos)
            island.beginDrop()
            precondition(zone.highlight(at: target))
            island.finishDrop([tagged], at: mainZone)
            advance(0.03)
            precondition(!zone.targetingAirDrop && sent.count == 3 && board.page == .shelf)
            print("PASS — multi-file drop opens the picker once, mouse-up overrides previous hover")
        }
        let n = sent.count
        var failure = ""
        store.airDrop.send([folder.appendingPathComponent("missing.txt")]) { failure = $0 }
        precondition(sent.count == n && !failure.isEmpty)
        let pixels = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 40, pixelsHigh: 20,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)!
        let data = pixels.representation(using: .png, properties: [:])!
        let clip = Clip(value: .image(data,.png),preview:"40 × 20",thumbnail:Picture.decode(data,maxEdge:40),cost:data.count)
        store.clipboard.insert(clip)
        board.show(.screenshots)
        let shotMenu = board.shelfMenu(row:0)!
        precondition(shotMenu.item(withTitle:"隔空投送…") != nil)
        if n > 0 {
            shotMenu.performActionForItem(at:shotMenu.indexOfItem(withTitle:"隔空投送…"))
            waitFor { sent.count > n }
            precondition(!fm.fileExists(atPath: sent.last![0].path) && store.clipboard.screenshots.count == 1)
        }
        print("PASS — download drag, click to park, draft, multi-selection and \(sent.count) intercepted AirDrop requests, no transfer")
    }
}
