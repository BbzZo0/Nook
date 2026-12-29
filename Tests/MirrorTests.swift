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
        func chooseMirror(_ title: String) {
            let menu = island.makeOptionsMenu()
            precondition(menu.items.first?.title == title)
            precondition(menu.items.first?.image?.isTemplate == true)
            menu.performActionForItem(at: 0)
        }
        let initial = island.makeOptionsMenu()
        precondition(initial.items.first?.title == "镜子")
        let initialTools = [board.timerControl.frame, board.more.frame, board.pin.frame]
        precondition(board.mirror == nil && camera.starts == 0)
        // An offscreen test window must never request macOS camera access.
        island.mirrorWindowVisible = { _ in true }
        weak var mirror: MirrorView?
        autoreleasepool {
            chooseMirror("镜子")
            precondition(board.page == .mirror && camera.starts == 1 && board.mirror?.waitingForAccess == true)
            precondition([board.timerControl.frame, board.more.frame, board.pin.frame] == initialTools)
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
            chooseMirror("关闭镜子")
            precondition(board.page == .shelf && board.mirror == nil && camera.stops == 1 && layer.superlayer == nil)
            chooseMirror("镜子")
            island.collapse(animated: false)
            precondition(island.makeOptionsMenu().item(withTitle: "镜子") == nil)
            initial.performActionForItem(at: 0)
            camera.callback?(.preview(layer))
            precondition(camera.stops == 2 && layer.superlayer == nil && board.mirror == nil)
            island.open()
            precondition(board.page == .todos && camera.starts == 2)
            chooseMirror("镜子")
            camera.callback?(.denied)
            board.show(.timer)
            board.settings?.close.onPress?()
            precondition(board.page == .todos && camera.stops == 3 && camera.starts == 3)
            chooseMirror("镜子")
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
                board.toggleMirror()
                camera.callback?(.preview(CALayer()))
                board.toggleMirror()
                CATransaction.flush()
            }
        }
        precondition(camera.starts == 104 && camera.stops == camera.starts && board.mirror == nil)
        print("PASS — simulated camera, round mask, permission race, deny, toggle, close, no automatic restart and release")
    }
}
