import AppKit

private final class SimulatedCamera: MirrorFeed {
    var callback: ((MirrorState) -> Void)?
    var starts = 0
    var stops = 0
    func start(_ display: @escaping (MirrorState) -> Void) {
        starts += 1
        callback = display
        display(.asking)
    }
    func stop() { stops += 1 }
}

extension NookTests {
    static func testMirror(_ island: Island) throws {
        let board = island.dashboard!
        let camera = SimulatedCamera()
        island.makeMirrorFeed = { camera }
        precondition(board.mirrorButton.frame.minX > board.timerControl.frame.maxX)
        precondition(board.mirrorButton.frame.maxX <= board.pin.frame.minX)
        let mirrorImage = board.mirrorButton.image!
        let mirrorFrame = board.mirrorButton.iconFrame
        precondition(mirrorFrame.size == CGSize(width: 16, height: 18))
        let left = [board.tabs.todos, board.tabs.shelf, board.tabs.codex]
        let right: [ActionButton] = [board.mirrorButton, board.pin, board.more]
        let timer = board.timerControl.frame
        precondition(timer.midX == board.bounds.midX)
        let pitch = board.tabs.todos.bounds.width
        precondition(pitch >= 44 && timer.minX - board.tabs.frame.maxX >= 4)
        for (i, pair) in zip(left, right.reversed()).enumerated() {
            let a = pair.0.convert(pair.0.bounds, to: board)
            let b = pair.1.frame
            precondition(a.size == b.size && a.height == 32)
            precondition(a.midY == timer.midY && b.midY == timer.midY)
            precondition(a.midX + b.midX == board.bounds.width)
            precondition(a.minX == board.tabs.frame.minX + CGFloat(i) * pitch)
            precondition(b.width - 2 * pair.1.highlightInset.width == 26)
        }
        precondition(board.completion.frame.maxX <= board.tabs.frame.maxX)
        print("PASS — equal toolbar spacing, mirrored button centers and centered timer")
        precondition(board.mirror == nil && camera.starts == 0)
        // An offscreen test window must never request macOS camera access.
        island.mirrorWindowVisible = { _ in true }
        weak var mirror: MirrorView?
        autoreleasepool {
            board.mirrorButton.onPress?()
            precondition(board.page == .mirror && camera.starts == 1 && board.mirror?.waitingForAccess == true)
            precondition(board.mirrorButton.image !== mirrorImage && board.mirrorButton.isAccessibilitySelected())
            precondition(board.mirrorButton.iconFrame == mirrorFrame && board.mirrorButton.toolTip == "关闭镜子")
            let layer = CALayer()
            camera.callback?(.preview(layer))
            mirror = board.mirror
            let lens = board.mirror!.lens
            precondition(layer.superlayer === lens.layer && lens.bounds.width == lens.bounds.height)
            let center = layer.position
            board.mirror!.setZoom(1.5)
            precondition(layer.bounds.width == lens.bounds.width * 1.5 && layer.position == center)
            board.mirror!.setZoom(10)
            precondition(board.mirror!.zoom == 3 && layer.bounds.height == lens.bounds.height * 3)
            board.mirror!.setZoom(0.01)
            precondition(board.mirror!.zoom == 1 && layer.bounds.size == lens.bounds.size)
            print("PASS — mirror zoom clamp, center and original size")
            precondition(lens.layer?.cornerRadius == lens.bounds.midX && lens.layer?.masksToBounds == true)
            precondition(board.mirror!.frame.midX == board.bounds.midX && board.mirror?.waitingForAccess == false)
            board.reload()
            precondition(camera.starts == 1)
            board.mirrorButton.onPress?()
            precondition(board.page == .shelf && board.mirror == nil && camera.stops == 1 && layer.superlayer == nil)
            precondition(board.mirrorButton.image === mirrorImage && !board.mirrorButton.isAccessibilitySelected())
            board.mirrorButton.onPress?()
            island.collapse(animated: false)
            camera.callback?(.preview(layer))
            precondition(camera.stops == 2 && layer.superlayer == nil && board.mirror == nil)
            island.open()
            precondition(board.page == .todos && camera.starts == 2)
            board.mirrorButton.onPress?()
            camera.callback?(.denied)
            board.show(.timer)
            board.settings?.close.onPress?()
            precondition(board.page == .todos && camera.stops == 3 && camera.starts == 3)
            board.mirrorButton.onPress?()
            island.mirrorWindowVisible = { _ in false }
            NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: island.panel)
            precondition(board.page == .todos && camera.stops == 4)
            CATransaction.flush()
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        precondition(mirror == nil)
        island.mirrorWindowVisible = { _ in true }
        for _ in 0..<100 {
            autoreleasepool {
                board.mirrorButton.onPress?()
                camera.callback?(.preview(CALayer()))
                board.mirrorButton.onPress?()
                CATransaction.flush()
            }
        }
        precondition(camera.starts == 104 && camera.stops == camera.starts && board.mirror == nil)
        print("PASS — simulated camera, round mask, permission race, deny, toggle, close, no automatic restart and release")
    }
}
