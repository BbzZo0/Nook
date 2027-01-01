import AppKit

extension NookTests {
    static func testMenuClearance() {
        var direct = HoverIntent(at: .zero, time: 0)
        precondition(direct.ready(at: .zero, time: 0.11))

        let cases: [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)] = [
            // Different scaling, camera safe insets, auto-hidden bars and external displays.
            (1470, 956, 33, 32, 33), (1512, 982, 32, 38, 32), (1728, 1117, 38, 37, 38),
            (1512, 982, 0, 32, 32), (1920, 1080, 24, 0, 24), (2560, 1440, 36, 0, 36)
        ]
        for (width, height, menu, safe, expected) in cases {
            let screen = CGRect(x: -width, y: -height, width: width, height: height)
            let space = (width - 179) / 2
            var geometry = Geometry(screen: screen, menu: menu, safe: safe, left: space, right: space)
            for widthChoice in 0...2 {
                geometry.style.compact = widthChoice
                let frame = geometry.rect(false)
                precondition(frame.maxY == screen.maxY && frame.minY == screen.maxY - expected)
                precondition(geometry.inset == safe && geometry.rect(true).height == safe + geometry.bodyHeight)
                precondition(geometry.menuRegion(at: .init(x: frame.midX, y: frame.maxY)) == .center)
                for x in [screen.minX + 1, screen.maxX - 1] {
                    precondition(geometry.menuRegion(at: .init(x: x, y: frame.midY)) == (safe > 0 ? .distant : .outside))
                }
                precondition(geometry.menuRegion(at: .init(x: screen.maxX + 1, y: frame.midY)) == .outside)
                precondition(geometry.menuRegion(at: .init(x: screen.minX - 1, y: frame.midY)) == .outside)
                for x in [frame.minX + 10, frame.maxX - 10] {
                    let side = CGPoint(x: x, y: frame.midY)
                    precondition(geometry.menuRegion(at: side) == (safe > 0 ? .side : .center))
                    let below = CGPoint(x: x, y: frame.minY - 2)
                    precondition(geometry.menuRegion(at: below) == .outside)
                    if safe > 0 { precondition(geometry.menuRegion(at: below, clearing: true) == .side) }
                }
            }
        }
        print("PASS — per-display menu bar heights, safe area fallback, side margins and external displays")

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = Store(file: root.appendingPathComponent("tasks.json"))
        let geometry = Geometry(screen: CGRect(x: -26000, y: -22000, width: 1470, height: 956),
                                menu: 33, safe: 32, left: 645.5, right: 645.5)
        let island = Island(geometry: geometry, store: store, media: Media(), inbox: CodexInbox(home: root))
        defer { island.tearDown() }
        let frame = geometry.rect(false)
        let left = CGPoint(x: frame.minX + 15, y: frame.midY)
        let right = CGPoint(x: frame.maxX - 15, y: frame.midY)
        let center = CGPoint(x: frame.midX, y: frame.maxY)
        let farLeft = CGPoint(x: geometry.screen.minX + 8, y: frame.midY)
        let farRight = CGPoint(x: geometry.screen.maxX - 8, y: frame.midY)
        let below = CGPoint(x: frame.midX, y: frame.minY - 30)
        @discardableResult
        func enter(_ point: CGPoint) -> Bool { island.trackMenuPointer(at: point, option: false, buttons: 0) }
        func approach(_ point: CGPoint) -> Bool {
            enter(point.x < center.x ? farLeft : farRight)
            return enter(point)
        }
        precondition(!enter(left))
        island.display()
        let mask = island.surface.layer?.mask as! CAShapeLayer
        for point in [farLeft, farRight, below, center, below, left, below, right, below,
                      CGPoint(x: frame.minX - 12, y: frame.minY + 1), left, center] {
            precondition(!enter(point) && !island.clearingMenuBar && !island.panel.ignoresMouseEvents)
            precondition(mask.path!.boundingBoxOfPath.width == frame.width && island.surface.capsule.alphaValue == 1)
        }
        enter(below)
        for step in 0...16 {
            let point = CGPoint(x: frame.maxX + 35 - CGFloat(step), y: frame.midY)
            precondition(enter(point) == (step == 16))
        }
        precondition(enter(.init(x: frame.maxX + 46, y: frame.midY)))
        precondition(!enter(.init(x: frame.maxX + 64, y: frame.midY)) && !island.clearingMenuBar)
        precondition(!enter(center) && island.clearingMenuBar && !island.panel.ignoresMouseEvents)
        let first = island.pendingHover!
        precondition(Island.menuHoverDelay == 1.6)
        for step in 0...160 {
            let point = CGPoint(x: frame.midX - 80 + CGFloat(step),
                                y: frame.midY + (step.isMultiple(of: 2) ? 9 : -9))
            precondition(!enter(point) && island.pendingHover === first && !first.isCancelled)
        }
        precondition(enter(left) && first.isCancelled && island.pendingHover == nil)
        precondition(!enter(center))
        let second = island.pendingHover!
        precondition(second !== first && !second.isCancelled)
        precondition(!enter(farRight) && !island.clearingMenuBar)
        precondition(second.isCancelled && island.pendingHover == nil)
        print("PASS — one 1.6 s wait through continuous movement, cancellation on exit and a fresh wait on return")
        precondition(!enter(below) && !enter(center) && !island.clearingMenuBar)
        print("PASS — distant menu use, direct and diagonal aim, slow approach, fast center jump and exit margin")
        precondition(!enter(center) && !island.trackMenuPointer(at: left, option: true, buttons: 0))
        precondition(!island.trackMenuPointer(at: right, option: false, buttons: 1))
        island.updateQuitHover(true)
        precondition(approach(left) && island.clearingMenuBar && island.panel.ignoresMouseEvents)
        precondition(!island.quitHovered && !island.canQuitFromHover(at: left))
        let shape = mask.path!.boundingBoxOfPath
        precondition(shape.width == geometry.cutout && shape.midX == frame.width / 2)
        precondition(island.surface.capsule.alphaValue == 0 && island.panel.frame == frame)
        enter(right)
        precondition(island.clearingMenuBar && !island.expanded)
        for point in [left, center, right, center] {
            enter(point)
            precondition(island.clearingMenuBar && island.panel.ignoresMouseEvents == (point != center))
            precondition(island.surface.capsule.alphaValue == 0 && mask.path!.boundingBoxOfPath == shape)
        }
        enter(.zero)
        precondition(island.surface.capsule.alphaValue == 1 && mask.path!.boundingBoxOfPath.width == frame.width)
        precondition(!enter(farLeft) && !enter(center) && island.clearingMenuBar)
        let artwork = CGContext(data: nil, width: 12, height: 12, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        island.media.receive(MediaSnapshot(title: "Test", playing: true, cover: artwork.makeImage()!))
        precondition(!enter(farRight) && !enter(center) && island.clearingMenuBar)
        island.surface.setMenuClearance(true, geometry: geometry, animated: false)
        island.open(.todos)
        precondition(!island.clearingMenuBar && island.expanded && !island.panel.ignoresMouseEvents)
        precondition(island.surface.capsule.alphaValue == 0 && island.surface.movingCover == nil)
        precondition(island.surface.capsule.layer?.animation(forKey: "fade") == nil)
        precondition(island.dashboard?.cover.image != nil)
        if let opening = mask.animation(forKey: "shape") as? CABasicAnimation {
            let start = (opening.fromValue as! CGPath).boundingBoxOfPath
            precondition(start.width == geometry.cutout && start.midX == island.panel.frame.width / 2)
        }
        island.collapse(animated: false)
        print("PASS — horizontal crossing, direct opening from the camera outline and no compact icon reveal")
        island.exited()
        precondition(approach(right))
        store.appearance.menuClearance = false
        precondition(!island.clearingMenuBar && !island.panel.ignoresMouseEvents && !enter(right))
        store.appearance.menuClearance = true
        precondition(approach(right))
        island.beginDrop()
        precondition(!island.clearingMenuBar && !island.panel.ignoresMouseEvents && island.expanded && !enter(left))
        island.finishDrop([])
        island.collapse(animated: false)
        precondition(approach(left))
        island.present(.headphones("Test", 90))
        precondition(!island.clearingMenuBar && !island.panel.ignoresMouseEvents && !enter(right))
        island.open(.todos)
        island.collapse(animated: false)
        for i in 0..<200 {
            precondition(approach(i.isMultiple(of: 2) ? left : right))
            enter(center)
            enter(.zero)
            precondition(!island.clearingMenuBar && !island.panel.ignoresMouseEvents)
        }
        precondition(approach(right))
        island.panel.orderOut(nil)
        precondition(!island.clearingMenuBar && !island.panel.ignoresMouseEvents)
        island.display()
        precondition(approach(right))
        island.tearDown()
        precondition(!island.clearingMenuBar && !island.panel.ignoresMouseEvents)
        weak var released: MenuBarPointer?
        autoreleasepool {
            let pointer = MenuBarPointer { _, _, _ in }
            released = pointer
            pointer.start()
            pointer.start()
            pointer.stop()
            pointer.start()
        }
        precondition(released == nil)
        print("PASS — symmetric clearance, click-through, center return, Option, drop, notice, 200 reversals and cleanup")
    }
}
