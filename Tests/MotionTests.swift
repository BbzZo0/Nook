import AppKit

extension NookTests {
    static func testIslandMotion() throws {
        var style = IslandPreferences()
        precondition(Dashboard.pageOffset(from: .todos, to: .shelf, style: style) == 9)
        precondition(Dashboard.pageOffset(from: .clipboard, to: .screenshots, style: style) == -9)
        style.order = [.chats, .shelf, .tasks]
        precondition(Dashboard.pageOffset(from: .todos, to: .codex, style: style) == -9)
        precondition(Dashboard.pageOffset(from: .timer, to: .shelf, style: style) == 0)

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("items.json")
        let store = Store(file: file)
        precondition(store.save("One") && store.save("Two") && store.save("Three"))
        let sample = LyricSheet(Data("[00:00]A\n[00:00]甲\n[00:01]B\n[00:01]乙".utf8))!
        store.lyrics = LyricLibrary(folder: root, defaults: nil) { _ in .ready(sample) }
        store.lyrics.allow(.netEase, true)
        store.lyrics.bilingual = true
        let geo = Geometry(screen: CGRect(x: -25000, y: -25000, width: 1470, height: 950),
                           menu: 33, safe: 32, left: 645.5, right: 645.5)
        let media = Media()
        let island = Island(geometry: geo, store: store, media: media, inbox: CodexInbox(home: root))
        defer { island.tearDown() }
        let animated = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let surface = island.surface
        island.togglePin()
        island.panel.ignoresMouseEvents = true
        func cue(at time: Double) {
            media.receive(.init(title: "Example", artist: "Sample", bundle: LyricSong.netEaseBundleID,
                                playing: false, time: .init(duration: 60, elapsed: time)))
        }
        cue(at: 0.25)
        island.open(.todos)
        let board = island.dashboard!
        let lyric = board.lyric
        lyric.isVisibleForTiming = { _ in true }
        let deadline = Date().addingTimeInterval(2)
        while !lyric.hasSheet && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        precondition(lyric.hasSheet && board.lyricHeight == 46)
        surface.layoutSubtreeIfNeeded()
        cue(at: 1.25)
        lyric.sync()
        let lines = lyric.subviews.compactMap { $0.layer?.animation(forKey: "line") as? CAAnimationGroup }
        let old = lyric.layer?.sublayers?.first { $0.animation(forKey: "exit") != nil }
        if animated {
            precondition(lines.count == 2 && lines.allSatisfy { $0.duration == 0.245 * store.appearance.timing })
            precondition(old?.sublayers?.count == 2)
        } else { precondition(lines.isEmpty && old == nil) }
        island.collapse(animated: false)
        precondition(old?.superlayer == nil && lyric.subviews.allSatisfy { $0.layer?.animation(forKey: "line") == nil })
        print("PASS — bilingual lyric handoff and cleanup on collapse")
        island.panel.orderFrontRegardless()
        let pixels = CGContext(data: nil, width: 48, height: 48, bitsPerComponent: 8, bytesPerRow: 0,
                               space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let art = pixels.makeImage()!
        media.receive(.init(title: "Example", playing: false, cover: art))
        surface.layoutSubtreeIfNeeded()
        island.open(.todos)
        let small = surface.capsule.cover
        if animated {
            precondition(surface.movingCover?.contents as AnyObject? === art)
            precondition(surface.movingCover?.frame == board.cover.convert(board.cover.bounds, to: surface))
            precondition(small.layer?.animation(forKey: "handoff") != nil)
            precondition(board.cover.layer?.animation(forKey: "handoff") != nil)
            let travel = surface.movingCover?.animation(forKey: "travel") as? CAAnimationGroup
            precondition(travel?.duration == store.appearance.openingDuration)
        } else { precondition(surface.movingCover == nil) }
        CATransaction.flush()
        island.collapse()
        island.open(.todos)
        media.receive(.init(title: "Changed", playing: false, cover: pixels.makeImage()!))
        precondition(surface.movingCover == nil && small.layer?.animation(forKey: "handoff") == nil)
        precondition(board.cover.layer?.animation(forKey: "handoff") == nil)
        print("PASS — single thumbnail handoff, reversal, artwork replacement and cancellation")

        board.show(.shelf)
        board.show(.todos)
        if animated {
            let group = board.scroll.layer?.animation(forKey: "page") as? CAAnimationGroup
            let slide = group?.animations?.first as? CABasicAnimation
            precondition(slide?.keyPath == "transform.translation.x" && (slide?.fromValue as? NSNumber)?.intValue == -9)
            precondition(board.cover.layer?.animation(forKey: "page") == nil)
        }
        surface.layoutSubtreeIfNeeded()
        let first = store.tasks[0].id
        let second = store.tasks[1].id
        let row = board.table.view(atColumn: 0, row: 0, makeIfNecessary: true) as! ListRow
        board.toggleTask(first)
        precondition(store.tasks.last?.id == first && store.tasks.last?.done == true)
        precondition(Store(file: file).tasks == store.tasks)
        if animated && !row.visibleRect.isEmpty {
            let marks = row.layer?.sublayers?.flatMap { $0.sublayers ?? [] }.filter { $0.animation(forKey: "draw") != nil }
            precondition(marks?.count == 2)
            precondition(board.displayedRow(for: first) == 0 && board.displayedRow(for: second) == 1)
            precondition(board.displayedTask(at: 0).id == first && board.displayedTask(at: 1).id == second)
        }
        board.toggleTask(first)
        precondition(store.tasks.first?.id == first && store.tasks.first?.done == false)
        board.toggleTask(second)
        board.show(.shelf, dropping: true)
        precondition(board.scroll.layer?.animation(forKey: "page") == nil)
        board.show(.todos)
        precondition(board.displayedTask(at: 0) == store.tasks[0])
        island.collapse(animated: false)
        precondition(surface.movingCover == nil && board.scroll.layer?.animation(forKey: "page") == nil)
        print("PASS — directional tabs, stationary player, immediate save, undo and row reuse")
        testSunriseHandoff()
    }

    private static func testSunriseHandoff() {
        final class Host: NSPanel {
            override var isVisible: Bool { true }
            override var occlusionState: NSWindow.OcclusionState { [.visible] }
        }
        let panel = Host(contentRect: .init(x: -26000, y: -26000, width: 156, height: 32),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let capsule = Capsule(frame: panel.contentView!.bounds)
        capsule.wantsLayer = true
        panel.contentView!.addSubview(capsule)
        panel.contentView!.layoutSubtreeIfNeeded()
        capsule.displayIfNeeded()
        let media = Media()
        let mark = capsule.completion
        mark.activity = .working
        capsule.update(media)
        mark.count = 1
        capsule.update(media)
        let rise = mark.layer?.animation(forKey: "status") as? CAAnimationGroup
        let tracks = capsule.layer?.sublayers?.first { $0.animation(forKey: "retire") != nil }
        precondition(capsule.levels.isHidden)
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            precondition(rise == nil && tracks == nil)
        } else {
            precondition(rise?.fillMode == .backwards && tracks != nil)
            precondition((mark.layer?.sublayers ?? []).allSatisfy { $0.animation(forKey: "orbit") == nil })
        }
        mark.count = 0
        capsule.update(media)
        precondition(tracks?.superlayer == nil)
        print("PASS — orbit retirement, sunrise, meter exclusion and immediate read")
    }
}
