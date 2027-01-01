import AppKit

// Adapted from poshak2004/island (MIT), IslandPanel and DisplayGeometry.
// Keep one panel per display, including displays at negative desktop coordinates.
struct Geometry: Equatable {
    let screen: CGRect
    let centerX: CGFloat
    let cutout: CGFloat
    let bar: CGFloat
    let inset: CGFloat
    var bodyHeight: CGFloat = 180
    var style = IslandPreferences()

    init(screen: CGRect, menu: CGFloat, safe: CGFloat, left: CGFloat?, right: CGFloat?) {
        self.screen = screen
        // macOS reports the camera safe area separately from the menu bar.
        // A hidden menu bar or a Space transition can temporarily report zero.
        inset = max(0, safe)
        bar = (18...64).contains(menu) ? menu : (safe > 0 ? safe : 28)
        if safe > 0 {
            // The auxiliary areas can end on half points on Retina displays.
            if let left, let right, left > 0, right > 0, left + right < screen.width {
                cutout = screen.width - left - right
                let axis = screen.minX + left + cutout / 2
                centerX = (axis * 2).rounded() / 2
            } else {
                // During display changes AppKit can briefly omit the auxiliary areas.
                cutout = 256
                centerX = screen.midX
            }
        } else {
            centerX = screen.midX
            cutout = 0
        }
    }

    init(_ display: NSScreen) {
        self.init(screen: display.frame, menu: display.frame.maxY - display.visibleFrame.maxY,
                  safe: display.safeAreaInsets.top, left: display.auxiliaryTopLeftArea?.width,
                  right: display.auxiliaryTopRightArea?.width)
    }

    var notched: Bool { cutout > 0 }
    // NSWindow snaps its origin to whole points. Round the left edge outward
    // and mirror it about the camera axis so both edges land on whole points.
    private func centeredWidth(_ minimum: CGFloat) -> CGFloat {
        2 * (centerX - floor(centerX - minimum / 2))
    }

    var compact: CGSize {
        CGSize(width: centeredWidth(style.compactWidth(cutout: cutout)), height: bar)
    }

    enum MenuRegion { case outside, distant, nearby, side, center }

    // Quantize the short approach so trackpad noise doesn't rebuild paths.
    func menuRetraction(at point: CGPoint) -> CGFloat {
        let gap = abs(point.x - centerX) - compact.width / 2
        let t = min(1, max(0, (36 - gap) / 32))
        return (t * t * (3 - 2 * t) * 16).rounded() / 16
    }

    func menuRegion(at point: CGPoint, clearing: Bool = false) -> MenuRegion {
        let depth = screen.maxY - point.y
        let distance = abs(point.x - centerX)
        // A small exit margin keeps the sides from oscillating at a boundary.
        guard depth >= 0, depth <= bar + (clearing ? 6 : 0),
              point.x >= screen.minX, point.x < screen.maxX else { return .outside }
        guard notched && style.avoidsMenuBar else {
            return distance <= compact.width / 2 && depth <= bar ? .center : .outside
        }
        // Allow a little lead-in before the first covered menu item. Keep
        // the slots out of the way longer on exit to avoid edge flicker.
        let gap = distance - compact.width / 2
        if gap > (clearing ? 56 : 36) { return .distant }
        if gap > 0 { return .nearby }
        if distance >= cutout / 2 - (clearing ? 2 : 0) { return .side }
        return depth <= bar ? .center : .outside
    }
    var bottomRadius: CGFloat { style.radius }

    var full: CGSize { CGSize(width: max(centeredWidth(style.width), compact.width), height: inset + bodyHeight) }

    var noticeRect: CGRect {
        let width = max(centeredWidth(310), compact.width)
        let height = inset + 60
        return CGRect(x: centerX-width/2, y: screen.maxY-height, width: width, height: height)
    }

    func rect(_ expanded: Bool) -> CGRect {
        let size = expanded ? full : compact
        return CGRect(x: centerX - size.width / 2, y: screen.maxY - size.height,
                      width: size.width, height: size.height)
    }
}

final class IslandPanel: NSPanel {
    weak var island: Island?
    private var swipe = TabSwipe()
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    init(_ frame: CGRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        // Transient panels leave the thumbnail strip clear in Mission Control.
        // Follow ordinary desktops and let WindowServer exclude each panel from
        // full-screen Spaces, even when the island is pinned or the menu bar appears.
        collectionBehavior = [.canJoinAllSpaces, .transient, .fullScreenNone,
                              .fullScreenDisallowsTiling, .ignoresCycle]
        isMovable = false
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isFloatingPanel = true
        level = .init(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        isReleasedWhenClosed = false
        animationBehavior = .none
        title = "Nook"
        appearance = NSAppearance(named: .darkAqua)
        setAccessibilityLabel("Nook 灵动岛")
    }

    var onDesktop: Bool { isVisible && isOnActiveSpace }

    override func orderOut(_ sender: Any?) {
        super.orderOut(sender)
        // Click-through panels can disappear without a mouseExited or a
        // visibility change. Never carry that input state to the next show.
        island?.endMenuClearance(animated: false)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, firstResponder is NSTextView { island?.textKeyPressed() }
        // AppKit may finish an entire text-selection drag inside sendEvent.
        defer {
            if event.type == .leftMouseDown || event.type == .leftMouseUp {
                island?.refreshQuitHover()
                island?.checkLeave()
            }
        }
        if event.type == .scrollWheel, let island, island.expanded, let board = island.dashboard {
            let point = board.convert(event.locationInWindow, from: nil)
            let eligible = board.search == nil && event.hasPreciseScrollingDeltas && event.momentumPhase.isEmpty &&
                event.modifierFlags.intersection([.control, .shift, .option, .command]).isEmpty &&
                !(firstResponder is NSTextView) && island.canSwipe(at: point)
            if let target = swipe.move(x: event.scrollingDeltaX, y: event.scrollingDeltaY,
                                       phase: event.phase, eligible: eligible, from: board.page, order: island.geometry.style.visible.map(\.page)) {
                board.show(target)
                return
            }
        }
        if event.type == .keyDown, let board = island?.dashboard, board.holdingResult, event.keyCode == 53 {
            board.holdingResult = false
            board.endFocus()
            island?.checkLeave()
            return
        }
        if event.type == .keyDown, let board = island?.dashboard, board.search == nil, board.editingAgenda,
           let editor = board.agendaEditor, (firstResponder as? NSTextView)?.hasMarkedText() != true {
            let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if modifiers == .command, event.keyCode == 36 || event.keyCode == 76 {
                if !event.isARepeat { editor.submit() }
                return
            }
            if modifiers.isEmpty, event.keyCode == 53 { editor.discard(); return }
        }
        if let island, island.expanded, let dashboard = island.dashboard,
           dashboard.table.canPreview, !island.draggingOut, !island.dropping {
            let table = dashboard.table
            if event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control)) {
                if let index = table.index(at: event.locationInWindow), let menu = dashboard.shelfMenu(row: index) {
                    island.showShelfMenu(menu, event: event, in: table)
                    return
                }
            } else if event.type == .keyDown, event.keyCode == 49,
                      event.modifierFlags.intersection([.command,.control,.option,.shift]).isEmpty,
                      !(firstResponder is NSTextView) {
                let hovered = table.index(at: mouseLocationOutsideOfEventStream)
                if let row = hovered ?? table.selectedRowIndexes.first {
                    if !event.isARepeat { dashboard.preview(row: row) }
                    return
                }
            }
        }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command,
           event.charactersIgnoringModifiers == "f", island?.expanded == true {
            island?.showSearch()
            return true
        }
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           let editor = firstResponder as? NSTextView {
            switch event.charactersIgnoringModifiers {
            case "v": editor.pasteAsPlainText(nil)
            case "x": editor.cut(nil)
            case "c": editor.copy(nil)
            case "a": editor.selectAll(nil)
            case "z": editor.undoManager?.undo()
            default: return super.performKeyEquivalent(with: event)
            }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
