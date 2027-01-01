import AppKit
import QuartzCore

extension NookTests {
    static func testPolish() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = Store(file: root.appendingPathComponent("tasks.json"))
        let sheet = LyricSheet(Data("[00:00]Test line\n[00:00]测试".utf8))!
        store.lyrics = LyricLibrary(folder: root, defaults: nil) { _ in .ready(sheet) }
        store.lyrics.allow(.netEase, true)
        let geometry = Geometry(screen: CGRect(x: -23000, y: -27000, width: 1470, height: 956),
                                menu: 33, safe: 32, left: 645.5, right: 645.5)
        let island = Island(geometry: geometry, store: store, media: Media(), inbox: CodexInbox(home: root))
        defer { island.tearDown() }
        let motion = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let surface = island.surface
        func wait(_ t: TimeInterval) {
            CATransaction.flush()
            RunLoop.main.run(until: Date().addingTimeInterval(t))
        }
        let open = FoldMotion(opening: true, width: geometry.compact.width, geometry: geometry, previous: nil, now: 0)
        let fold = FoldMotion(opening: false, width: geometry.compact.width + 50, geometry: geometry, previous: open, now: 0.12)
        precondition(fold.duration < geometry.style.closingDuration && fold.velocity(at: fold.start) > 0)
        precondition(abs(open.velocity(at: fold.start) - fold.velocity(at: fold.start)) < 5)
        let reverse = FoldMotion(opening: true, width: geometry.compact.width + 25, geometry: geometry,
                                 previous: fold, now: 0.22)
        precondition(reverse.velocity(at: reverse.start) < 0 && reverse.velocity(at: reverse.start + 0.14) > 0)
        print("PASS — continuous velocity through both fold directions and distance-adjusted duration")

        island.display()
        let box = geometry.rect(false)
        let mask = surface.layer!.mask as! CAShapeLayer
        func approach(_ gap: CGFloat) {
            island.trackMenuPointer(at: CGPoint(x: box.maxX + gap, y: box.midY), option: false, buttons: 0)
        }
        approach(120)
        approach(23)
        let partial = mask.path!.boundingBoxOfPath
        if motion {
            precondition(partial.width > geometry.cutout && partial.width < box.width)
            precondition(surface.capsule.alphaValue > 0 && surface.capsule.alphaValue < 1)
        }
        approach(2)
        precondition(surface.capsule.alphaValue == 0 && mask.path!.boundingBoxOfPath.width == geometry.cutout)
        approach(23)
        precondition(mask.path!.boundingBoxOfPath == partial)
        approach(120)
        precondition(surface.capsule.alphaValue == 1 && !island.panel.ignoresMouseEvents)
        print("PASS — proportional menu clearance, full tuck and symmetric recovery")

        island.togglePin()
        island.open(.shelf)
        let board = island.dashboard!
        surface.layoutSubtreeIfNeeded()
        wait(0.45)
        let button = board.playback.play
        let frame = button.frame
        IslandMotion.press(button, down: true)
        if motion {
            let keyframes = button.layer!.animation(forKey: "press") as! CAKeyframeAnimation
            let last = keyframes.values!.last as! NSValue
            precondition(abs(last.caTransform3DValue.m11 - 0.95) < 0.001)
        }
        IslandMotion.press(button, down: false)
        wait(0.26)
        precondition(button.frame == frame && (button.layer?.presentation()?.transform.m11 ?? 1) == 1)
        print("PASS — press and gentle release preserve button frames and retire animations")

        let art = CGContext(data: nil, width: 12, height: 12, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        for i in 1...12 {
            art.setFillColor(red: CGFloat(i)/12, green: 0.3, blue: 0.7, alpha: 1)
            art.fill(.init(x: 0, y: 0, width: 12, height: 12))
            island.media.receive(.init(title: "Title \(i)", artist: "Artist \(i)", playing: false, cover: art.makeImage()))
        }
        let fades = board.subviews.compactMap { $0.layer?.animation(forKey: "metadata") }
        if motion {
            precondition(fades.count == 2 && abs(fades[0].beginTime - fades[1].beginTime) > 0.03)
        }
        precondition(board.track.stringValue == "Title 12")
        wait(0.33)
        precondition((board.track.layer?.presentation()?.opacity ?? 1) == 1)
        print("PASS — rapid music changes converge on the latest title and staggered artist")

        let urls = (1...20).map { root.appendingPathComponent("file-\($0).txt") }
        island.beginDrop(.pdf)
        surface.layoutSubtreeIfNeeded()
        let empty = board.empty
        let rect = empty.shelfRect
        let position = empty.convert(CGPoint(x: rect.midX, y: rect.midY), to: nil)
        empty.highlight(at: position)
        island.media.receive(.init(title: "Pending", artist: "Sample", bundle: LyricSong.netEaseBundleID,
                                   playing: false, time: .init(duration: 60, elapsed: 0)))
        let deadline = Date().addingTimeInterval(2)
        while !board.lyric.hasSheet && Date() < deadline { wait(0.01) }
        precondition(board.lyric.hasSheet && board.lyricHeight == 0)
        precondition(empty.convert(CGPoint(x: rect.midX, y: rect.midY), to: nil) == position)
        let reflection = empty.layer?.sublayers?.first { $0 is CAGradientLayer }
        precondition(reflection != nil && empty.shelfRect == rect)
        island.finishDrop(urls, at: position)
        precondition(reflection?.superlayer == nil && store.files.count == urls.count)
        if motion { precondition(board.landing?.animation(forKey: "land") != nil) }
        wait(0.64)
        precondition(board.landing == nil)
        precondition(board.lyricHeight == 46)
        precondition(button.layer?.animation(forKey: "press") == nil && board.track.layer?.animation(forKey: "metadata") == nil)
        print("PASS — late lyrics wait for a safe layout, then restore the bilingual header")
        island.beginDrop()
        island.finishDrop([])
        precondition(board.landing == nil)
        print("PASS — drop reflection preserves hit targets, one landing for a batch and immediate cancellation")

        board.table.selectRowIndexes(IndexSet(integersIn: 12...14), byExtendingSelection: false)
        board.table.scrollRowToVisible(14)
        surface.layoutSubtreeIfNeeded()
        let y = board.scroll.contentView.bounds.minY
        precondition(y > 0)
        let mark = board.returnPoint(now: 1)!
        precondition(mark.available(at: 3.99, store: store) && !mark.available(at: 4, store: store))
        island.collapse(animated: false, remembering: true)
        store.park([root.appendingPathComponent("insert.txt")], reveal: false)
        island.open()
        surface.layoutSubtreeIfNeeded()
        precondition(board.page == .shelf && board.table.selectedRowIndexes == IndexSet(integersIn: 13...15))
        precondition(abs(board.scroll.contentView.bounds.minY - y - board.table.rowHeight) < 1)
        for i in 0..<10 {
            store.clipboard.insert(Clip(value: .image(Data([UInt8(i)]), .png), preview: "Test", thumbnail: nil, cost: 1))
        }
        board.show(.screenshots)
        surface.layoutSubtreeIfNeeded()
        board.table.selectRowIndexes(IndexSet(integer: 6), byExtendingSelection: false)
        board.table.scrollRowToVisible(6)
        let screenshotY = board.scroll.contentView.bounds.minY
        island.collapse(animated: false, remembering: true)
        island.open()
        precondition(board.page == .screenshots && board.table.selectedRow == 6)
        precondition(screenshotY > 0 && board.scroll.contentView.bounds.minY == screenshotY)
        island.collapse(animated: false, remembering: true)
        island.open(.todos)
        precondition(board.page == .todos)
        print("PASS — three-second return by stable file and screenshot identity, expiry and explicit navigation")
    }
}
