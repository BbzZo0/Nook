import AppKit

extension NookTests {
    static func testHeaderInteractions(on island: Island) {
        var swipe = TabSwipe()
        func slide(_ x: CGFloat, _ y: CGFloat, _ phase: NSEvent.Phase, _ page: Page = .todos,
                   eligible: Bool = true) -> Page? {
            swipe.move(x: x, y: y, phase: phase, eligible: eligible, from: page)
        }
        precondition(slide(-20, 2, .began) == nil)
        precondition(slide(-26, 0, .changed) == .shelf)
        precondition(slide(-60, 0, .changed, .shelf) == nil)
        precondition(slide(-80, 0, .ended) == nil)
        precondition(slide(-12, 60, .began) == nil)
        precondition(slide(-180, 0, .changed) == nil)
        precondition(slide(-80, 0, [], .shelf) == nil)
        precondition(slide(-70, 2, .began, .clipboard) == .codex)
        precondition(slide(55, 1, .began, .codex) == .shelf)
        precondition(slide(55, 1, .began, .screenshots) == .todos)
        precondition(slide(55, 1, .began, .todos) == nil)
        precondition(slide(-55, 1, .began, .mirror) == nil)
        precondition(slide(-55, 0, .began, .shelf, eligible: false) == nil)
        precondition(slide(-60, 0, .changed, .shelf) == nil)
        let board = island.dashboard!
        let header = NSPoint(x: 50, y: 25)
        precondition(island.canSwipe(at: header))
        precondition(!island.canSwipe(at: .init(x: 50, y: 73)))
        precondition(!island.canSwipe(at: .init(x: 50, y: 150)))
        island.store.swipeTabs = false
        precondition(!island.canSwipe(at: header))
        island.store.swipeTabs = true
        print("PASS — one swipe per gesture, direction lock, page limits, progress and list exclusions")

        let media = board.media
        let title = board.track
        media.receive(.init(title: "Red", artist: "Test", playing: true))
        title.reveal(reduceMotion: false)
        precondition(!title.revealing)
        let text = "Afterglow · 黄昏时分的山谷与海岸 · Extended version"
        media.receive(.init(title: text, artist: "Test", playing: true))
        title.reveal(reduceMotion: true)
        precondition(!title.revealing && title.toolTip == text)
        title.reveal(reduceMotion: false)
        precondition(title.revealing && title.toolTip == nil)
        let line = title.subviews.last
        precondition(line?.layer?.animation(forKey: "readTitle") != nil)
        precondition(title.layer?.mask?.animation(forKey: "edge") != nil)
        title.stopReveal()
        precondition(!title.revealing && title.toolTip == text && line?.superview == nil && title.layer?.mask == nil)
        title.reveal(reduceMotion: false)
        media.receive(.init(title: "Next", artist: "Test", playing: true))
        precondition(!title.revealing && title.toolTip == "Next")
        media.receive(.init(title: String(repeating: "Long", count: 4096), playing: true))
        title.reveal(reduceMotion: false)
        precondition(!title.revealing)
        media.receive(.init(title: text, playing: true))
        title.reveal(reduceMotion: false)
        island.collapse(animated: false)
        precondition(!title.revealing && !island.canSwipe(at: header))
        island.open(.shelf)
        print("PASS — title overflow animation, normal and oversized strings, reduced motion, replacement and collapse")
    }
}
