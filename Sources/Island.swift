import AppKit
import QuartzCore

/// Only sampled while a pointer is inside the collapsed panel. A fast entry
/// requires a slightly longer stop than a deliberate, slow approach.
struct HoverIntent {
    private var position: CGPoint
    private var last: TimeInterval
    private var stillSince: TimeInterval
    private var quick = false

    init(at position: CGPoint, time: TimeInterval) {
        self.position = position
        last = time
        stillSince = time
    }

    mutating func ready(at point: CGPoint, time: TimeInterval) -> Bool {
        let interval = max(0.001, time-last)
        let speed = hypot(point.x-position.x, point.y-position.y) / interval
        last = time
        position = point
        if speed > 95 {
            stillSince = time
            quick = quick || speed > 420
        }
        return time-stillSince >= (quick ? 0.16 : 0.105)
    }
}

final class Surface: Canvas {
    weak var island: Island?
    let capsule = Capsule()
    var movingCover: CALayer?
    var coverStart = CGRect.zero
    private let silhouette = CAShapeLayer()
    private var transitionStart: CGPath?
    private var expansionEnd: CFTimeInterval = 0
    private(set) var foldMotion: FoldMotion?
    private var rim: GlassRim?
    private var banner: NoticeView?
    func stopNoticeMotion() {
        banner?.stopMotion()
        capsule.completion.cancelArrival()
        island?.dashboard?.completion.cancelArrival()
        island?.dashboard?.stopNoticeMotion()
    }
    var download: DownloadHandle? { banner?.download }
    var hasDownload: Bool { download?.isHidden == false }
    var hasMeeting: Bool { banner?.join.link != nil }
    var aimingAtMeeting: Bool {
        guard let button = banner?.join, !button.isHidden, let window else { return false }
        return button.bounds.insetBy(dx: -6, dy: -6).contains(button.convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }
    private var tracking: NSTrackingArea?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        // The opaque backing stays black when the expanded glass is hidden.
        layer?.backgroundColor = NSColor.ink(0x000000).cgColor
        layer?.mask = silhouette
        capsule.wantsLayer = true
        addSubview(capsule)
        registerForDraggedTypes([.fileURL, .URL, .string])
    }
    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard tracking == nil else { return }
        let area = NSTrackingArea(rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .inVisibleRect, .activeAlways, .enabledDuringMouseDrag],
            owner: self, userInfo: nil)
        tracking = area
        addTrackingArea(area)
    }

    override func mouseEntered(with event: NSEvent) { island?.entered() }
    override func mouseExited(with event: NSEvent) { island?.exited() }
    override func mouseMoved(with event: NSEvent) {
        if island?.clearingMenuBar == true && window?.ignoresMouseEvents == true { return }
        island?.updateQuitHover(containsGlass(convert(event.locationInWindow, from: nil)))
    }
    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { island?.showMenu(); return }
        if island?.expanded == false { island?.open() }
        else { island?.dashboard?.endFocus() }
    }
    override func rightMouseDown(with event: NSEvent) { island?.showMenu() }

    // Drag destination is the entire island, even before its opening animation.
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !(sender.draggingSource is RowsTable), !(sender.draggingSource is DownloadHandle),
              sender.draggingSourceOperationMask.contains(.copy), let island else { return [] }
        let urls = QuickDrop.read(sender.draggingPasteboard)
        guard !urls.isEmpty else { return [] }
        let kind = QuickDrop.kind(urls)
        if kind == .link && island.protectDropEditor { return [] }
        island.beginDrop(kind)

        island.dashboard?.empty.highlight(at: sender.draggingLocation)
        return .copy
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let island, island.dropping else { return [] }
        island.dashboard?.empty.highlight(at: sender.draggingLocation)
        return .copy
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { island?.finishDrop([]) }
    override func draggingEnded(_ sender: NSDraggingInfo) { island?.finishDrop([]) }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { island?.dropping == true }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = QuickDrop.read(sender.draggingPasteboard)
        island?.finishDrop(urls, at: sender.draggingLocation)
        return !urls.isEmpty
    }

    func shape(_ geometry: Geometry, open: Bool, notice: Bool = false, clearing: Bool = false,
               fraction: CGFloat = 1) -> CGPath {
        let size = notice ? geometry.noticeRect.size : (open ? geometry.full : geometry.compact)
        let width = clearing ? size.width - (size.width - geometry.cutout) * fraction : size.width
        let x = (bounds.width-width)/2
        let bottom = size.height - (clearing ? max(0, size.height - geometry.inset) * fraction : 0)
        let r: CGFloat = notice ? 22 : (open ? geometry.bottomRadius : min(geometry.style.smallRadius, bottom/2))
        // The top edge stays beyond the clip, including every intermediate frame.
        // This keeps the display edge perfectly flush, without a bright seam.
        let p = CGMutablePath()
        p.move(to: .init(x: x, y: -12))
        p.addLine(to: .init(x: x+width, y: -12))
        p.addLine(to: .init(x: x+width, y: bottom-r))
        p.addCurve(to: .init(x: x+width-r, y: bottom), control1: .init(x: x+width, y: bottom-r*0.32),
                   control2: .init(x: x+width-r*0.32, y: bottom))
        p.addLine(to: .init(x: x+r, y: bottom))
        p.addCurve(to: .init(x: x, y: bottom-r), control1: .init(x: x+r*0.32, y: bottom),
                   control2: .init(x: x, y: bottom-r*0.32))
        p.closeSubpath()
        return p
    }

    // Resize the window once. Core Animation runs the transition without per-frame timers.
    func syncAmbient() {
        guard let rim, let island else { return }
        let visible = island.expanded && island.panel.onDesktop && island.panel.occlusionState.contains(.visible)
        let animate = visible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        rim.breathe(animate && island.store.appearance.breathes && island.media.controlPlaying == true, settle: animate)
    }

    func updateTint(_ tint: NSColor?, animated: Bool) {
        rim?.updateTint(tint, animated: animated, strength: island?.store.appearance.saturation ?? 1)
    }

    // The window changes width once, before the mask moves. Recenter the actual
    // on-screen outline in the new window, preserving its distance from the top.
    static func centered(_ path: CGPath, in width: CGFloat) -> CGPath {
        let offset = width / 2 - path.boundingBoxOfPath.midX
        guard abs(offset) > 0.001 else { return path }
        var shift = CGAffineTransform(translationX: offset, y: 0)
        return path.copy(using: &shift) ?? path
    }

    private func currentOutline() -> CGPath? {
        if silhouette.animation(forKey: "shape") != nil {
            // A second request can arrive before the first transaction is committed.
            return silhouette.presentation()?.path ?? transitionStart ?? silhouette.path
        }
        return silhouette.path
    }

    // The backing panel can be considerably larger than the glass during a fold.
    func containsGlass(_ point: CGPoint) -> Bool {
        bounds.contains(point) && currentOutline()?.contains(point) == true
    }

    // The panel stays fixed. Retarget from the visible outline and slot positions.
    func setMenuClearance(_ clearing: Bool, geometry: Geometry, animated: Bool, fraction: CGFloat = 1) {
        let amount: CGFloat = clearing ? (animated ? fraction : 1) : 0
        let target = shape(geometry, open: false, clearing: clearing, fraction: amount)
        let start = currentOutline()
        let opacity = capsule.layer?.presentation()?.opacity ?? Float(capsule.alphaValue)
        let slots = [capsule.cover.layer, capsule.levels.layer, capsule.completion.layer].compactMap { $0 }
        let origins = slots.map { $0.presentation()?.position.x ?? $0.position.x }
        let distance = abs(capsule.retraction - amount)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        silhouette.removeAnimation(forKey: "shape")
        capsule.layer?.removeAnimation(forKey: "fade")
        silhouette.path = target
        transitionStart = nil
        capsule.alphaValue = max(0, 1 - amount * 1.55)
        capsule.retraction = amount
        capsule.layoutSubtreeIfNeeded()
        slots.forEach { $0.removeAnimation(forKey: "retreat") }
        if animated, let start, start != target {
            transitionStart = start
            let change = IslandMotion.change("path", from: start, to: target)
            change.duration = (0.065 + distance * (clearing ? 0.095 : 0.155)) * geometry.style.timing
            change.timingFunction = IslandPreferences.pageCurve
            silhouette.add(change, forKey: "shape")
            let fade = IslandMotion.change("opacity", from: opacity, to: Float(capsule.alphaValue))
            fade.duration = change.duration * (clearing ? 0.55 : 1)
            fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            capsule.layer?.add(fade, forKey: "fade")
            for (slot, x) in zip(slots, origins) where !slot.isHidden && slot.position.x != x {
                let shift = IslandMotion.change("position.x", from: x, to: slot.position.x)
                shift.duration = change.duration
                shift.timingFunction = change.timingFunction
                slot.add(shift, forKey: "retreat")
            }
        }
        CATransaction.commit()
    }

    func apply(_ geometry: Geometry, open: Bool, animated: Bool, notice: IslandNotice? = nil,
               replay: Bool = true, fromMenu: Bool = false) {
        let showing = notice != nil
        let tucked = fromMenu || (!open && !showing && island?.clearingMenuBar == true)
        let board = island?.dashboard?.layer
        let reversing = open && board?.animation(forKey: "fold") != nil
        let visible = animated && (!open || reversing) ? board?.presentation() : nil
        let contentOpacity = visible?.opacity ?? (open ? 0 : board?.opacity ?? 0)
        let offset = visible?.transform.m42 ?? (open ? -8 : 0)
        let oldOpacity = animated ? capsule.layer?.presentation()?.opacity ?? Float(capsule.alphaValue) : 0
        if animated && !showing {
            let width = currentOutline()?.boundingBoxOfPath.width ?? geometry.compact.width
            foldMotion = FoldMotion(opening: open, width: width, geometry: geometry,
                                    previous: foldMotion, now: CACurrentMediaTime())
        } else { foldMotion = nil }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        capsule.side = geometry.notched ? (geometry.compact.width - geometry.cutout) / 2 : geometry.style.compactSide
        capsule.retraction = tucked && !open ? 1 : 0
        capsule.frame = .init(x: (bounds.width-geometry.compact.width)/2, y: 0,
                              width: geometry.compact.width, height: geometry.compact.height)
        capsule.alphaValue = open || tucked || (showing && !geometry.notched) ? 0 : 1
        if capsule.alphaValue == 0 { capsule.cover.finishTransition() }
        if !open { island?.dashboard?.cover.finishTransition() }
        if let notice {
            if banner == nil {
                let view = NoticeView(frame: .zero)
                addSubview(view)
                view.download.island = island
                banner = view
            }
            banner?.frame = CGRect(x: 0, y: geometry.inset, width: bounds.width, height: 56)
            banner?.display(notice, animated: animated, style: geometry.style, replay: replay)
        } else { banner?.dismiss(animated: animated && !open, timing: geometry.style.timing) }
        island?.dashboard?.alphaValue = open ? 1 : 0
        layoutShell(geometry, open: open, showing: showing, animated: animated)
        if !open && (!animated || showing) { island?.dashboard?.isHidden = true }
        moveCover(open: open, motion: !tucked && island?.dropping != true ? foldMotion : nil)
        capsule.layer?.removeAnimation(forKey: "fade")
        board?.removeAnimation(forKey: "fade")
        board?.removeAnimation(forKey: "unfold")
        board?.removeAnimation(forKey: "fold")
        if let foldMotion {
            let duration = foldMotion.duration
            let ease = CAMediaTimingFunction(name: .easeInEaseOut)
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = open ? [oldOpacity, 0] : [oldOpacity, oldOpacity, 1]
            fade.keyTimes = open ? [0, 1] : [0, 0.45, 1]
            fade.duration = open ? duration * 0.40 : duration
            fade.timingFunctions = open ? [ease] : [.init(name: .linear), ease]
            if !tucked { capsule.layer?.add(fade, forKey: "fade") }
            if open, let board {
                // Give the mask a short head start. Move only the presentation
                // layer so text, progress and drag targets retain their layout.
                let reveal = CAKeyframeAnimation(keyPath: "opacity")
                reveal.values = [contentOpacity, contentOpacity, 1]
                reveal.keyTimes = [0, 0.10, 1]
                reveal.timingFunctions = [.init(name: .linear), .init(controlPoints: 0.22, 0.28, 0.32, 1)]
                reveal.duration = duration * 0.91
                board.add(reveal, forKey: "fade")
                if island?.dropping != true {
                    let unfold = CABasicAnimation(keyPath: "transform.translation.y")
                    unfold.fromValue = offset
                    unfold.toValue = 0
                    unfold.duration = duration
                    unfold.timingFunction = foldMotion.curve
                    board.add(unfold, forKey: "unfold")
                }
            } else if let board, island?.dashboard?.isHidden == false {
                let dim = CABasicAnimation(keyPath: "opacity")
                dim.fromValue = contentOpacity
                dim.toValue = 0
                dim.duration = duration * 0.60
                dim.timingFunction = ease
                board.add(dim, forKey: "fade")
                let fold = CABasicAnimation(keyPath: "transform.translation.y")
                fold.fromValue = offset
                fold.toValue = -8
                fold.duration = duration * 0.72
                fold.timingFunction = foldMotion.curve
                board.add(fold, forKey: "fold")
            }
        }
        CATransaction.commit()
    }

    // Late lyrics and list updates can change the height mid-flight. Retarget
    // the visible outline without replacing the ongoing content transition.
    func resizeExpanded(_ geometry: Geometry, motion: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layoutShell(geometry, open: true, showing: false, animated: motion, retarget: true)
        CATransaction.commit()
    }

    private func layoutShell(_ geometry: Geometry, open: Bool, showing: Bool,
                             animated: Bool, retarget: Bool = false) {
        let start = animated ? currentOutline().map { Self.centered($0, in: bounds.width) } : nil
        let target = shape(geometry, open: open, notice: showing,
                           clearing: !open && !showing && island?.clearingMenuBar == true)
        var resize: (height: CGFloat, motion: CABasicAnimation)?
        silhouette.frame = bounds
        silhouette.path = target
        silhouette.removeAnimation(forKey: "shape")
        transitionStart = nil
        if let start, start != target {
            transitionStart = start
            let change = CABasicAnimation(keyPath: "path")
            change.fromValue = start
            change.toValue = target
            let now = CACurrentMediaTime()
            if !retarget, let foldMotion {
                change.duration = foldMotion.duration
                change.timingFunction = foldMotion.curve
                if open { expansionEnd = now + change.duration }
            } else if retarget && now >= expansionEnd {
                change.duration = geometry.style.pageDuration
                change.timingFunction = IslandPreferences.pageCurve
            } else if open {
                let duration = geometry.style.openingDuration
                if !retarget { expansionEnd = now + duration }
                let remaining = min(duration, max(duration * 0.4, expansionEnd - now))
                change.duration = remaining
                change.timingFunction = remaining > duration * 0.9
                    ? IslandPreferences.openingCurve
                    : CAMediaTimingFunction(controlPoints: 0.22, 0.52, 0.30, 1)
            } else {
                change.duration = showing ? 0.23 * geometry.style.timing : geometry.style.closingDuration
                change.timingFunction = IslandPreferences.closingCurve
            }
            // A stationary pointer can enter or leave as the outline moves.
            if island?.quitHoverChanged != nil {
                CATransaction.setCompletionBlock { [weak self] in self?.island?.refreshQuitHover() }
            }
            silhouette.add(change, forKey: "shape")
            if retarget && abs(start.boundingBoxOfPath.width - geometry.full.width) < 0.5 {
                resize = (start.boundingBoxOfPath.maxY, change)
            }
        } else {
            island?.refreshQuitHover()
        }
        if open || showing {
            if rim == nil {
                let glass = GlassRim()
                layer?.insertSublayer(glass.layer, at: 0)
                rim = glass
            }
            rim?.timing = geometry.style.timing
            rim?.updateTint(open ? island?.media.tint : nil, animated: false, strength: geometry.style.saturation)
            let glassBounds = open ? CGRect(origin: .zero, size: geometry.full) : bounds
            rim?.show(in: glassBounds, below: geometry.inset, path: target,
                      scale: window?.backingScaleFactor ?? 2, animated: animated,
                      openingDuration: open ? foldMotion?.duration : nil, resize: resize)
        } else {
            rim?.hide(duration: foldMotion?.duration ?? 0)
        }
    }
}

final class Island: NSObject {
    let inbox: CodexInbox
    let store: Store
    let media: Media
    private(set) var geometry: Geometry
    let panel: IslandPanel
    let surface: Surface
    private(set) var dashboard: Dashboard?
    private(set) var expanded = false
    private(set) var pinned = false
    private(set) var dropping = false
    var draggingOut = false
    var makeMirrorFeed: () -> MirrorFeed = { FrontCamera() }
    var mirrorWindowVisible: (IslandPanel) -> Bool = { $0.onDesktop && $0.occlusionState.contains(.visible) }
    var mirrorVisible: Bool {
        !closed && expanded && dashboard?.page == .mirror && mirrorWindowVisible(panel)
    }
    func dismissMirror() {
        guard dashboard?.page == .mirror else { return }
        if expanded && !closed { dashboard?.show(.todos) }
        else { dashboard?.stopMirror() }
    }
    private var page: Page = .todos
    private var suggestedPage: Page?
    private var recent: PageReturn?
    private var previousDropPage: Page?
    var levelsChanged: (() -> Void)?
    var quitHoverChanged: (() -> Void)?
    private(set) var quitHovered = false

    func updateQuitHover(_ inside: Bool) {
        guard !closed, inside != quitHovered else { return }
        quitHovered = inside
        quitHoverChanged?()
    }

    func containsGlass(at screenPoint: CGPoint) -> Bool {
        let point = surface.convert(panel.convertPoint(fromScreen: screenPoint), from: nil)
        return surface.containsGlass(point)
    }

    func canQuitFromHover(at point: CGPoint) -> Bool {
        !closed && panel.onDesktop && panel.occlusionState.contains(.visible) &&
            !panel.ignoresMouseEvents && containsGlass(at: point)
    }

    func refreshQuitHover() {
        guard quitHoverChanged != nil else { return }
        updateQuitHover(canQuitFromHover(at: NSEvent.mouseLocation))
    }
    var canShowLevels: Bool {
        !closed && !expanded && !clearingMenuBar && !surface.capsule.levels.isHidden &&
            panel.onDesktop && panel.occlusionState.contains(.visible)
    }
    private(set) var menuActive = false
    static let menuHoverDelay: TimeInterval = 1.6
    private(set) var pendingHover: DispatchWorkItem?
    private var menuApproach: CGPoint?
    private enum Clearance { case none, yielding, center }
    private var clearance = Clearance.none
    var clearingMenuBar: Bool { clearance != .none }
    private var pendingPlayerOpen: DispatchWorkItem?
    private var leaveTimer: Timer?
    private var keyboardOpening = false
    private var lastKeystroke: TimeInterval = 0
    private var shrink: DispatchWorkItem?
    private var measuringExpansion = false
    private var layoutRevision: UInt = 0
    var canAnimatePage: Bool {
        expanded && !closed && !measuringExpansion && !dropping && !draggingOut &&
            panel.isVisible && motion
    }
    var canDeferLyrics: Bool { expanded && !closed && !measuringExpansion && panel.onDesktop }
    private var dismissNotice: DispatchWorkItem?
    private var downloadExpiry: DispatchWorkItem?
    private var queuedDownloads = [URL]()
    private var downloadRetry: DispatchWorkItem?
    private var previewingScreenshot = false
    private var previewingAgenda = false
    private var priorityUntil: TimeInterval = 0
    private var closed = false
    private var motion: Bool { !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    init(geometry: Geometry, store: Store, media: Media, inbox: CodexInbox = CodexInbox()) {
        self.inbox = inbox
        var geometry = geometry
        geometry.style = store.appearance
        self.geometry = geometry
        self.store = store
        self.media = media
        let rect = geometry.rect(false)
        panel = IslandPanel(rect)
        surface = Surface(frame: CGRect(origin: .zero, size: rect.size))
        super.init()
        surface.island = self
        surface.capsule.cover.compactOwner = self
        surface.capsule.cover.timing = store.appearance.timing
        surface.capsule.completionEffect = store.appearance.effect(for: .codex)
        panel.island = self
        panel.contentView = surface
        panel.setFrame(rect, display: false)
        surface.apply(geometry, open: false, animated: false)
        NotificationCenter.default.addObserver(self, selector: #selector(preferencesChanged), name: IslandPreferences.changed, object: store)
        NotificationCenter.default.addObserver(self, selector: #selector(changed(_:)), name: Store.didChange, object: store)
        NotificationCenter.default.addObserver(self, selector: #selector(focusChanged), name: FocusClock.changed, object: store.focus)
        NotificationCenter.default.addObserver(self, selector: #selector(focusTick), name: FocusClock.tick, object: store.focus)
        NotificationCenter.default.addObserver(self, selector: #selector(resigned), name: NSWindow.didResignKeyNotification, object: panel)
        NotificationCenter.default.addObserver(self, selector: #selector(mediaChanged), name: Media.didChange, object: media)
        NotificationCenter.default.addObserver(self, selector: #selector(inboxChanged), name: CodexInbox.changed, object: inbox)
        NotificationCenter.default.addObserver(self, selector: #selector(visibilityChanged),
            name: NSWindow.didChangeOcclusionStateNotification, object: panel)
        NotificationCenter.default.addObserver(self, selector: #selector(chargeChanged), name: Store.chargeChanged, object: store)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(refreshAmbient),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        chargeChanged()
        inboxChanged()
        updateCounts()
    }

    @objc private func focusChanged() {
        dashboard?.timerControl.update(store.focus)
        dashboard?.refreshStats()
        if expanded && dashboard?.page == .todos { dashboard?.refreshRows() }
    }

    @objc private func focusTick() {
        guard expanded, let board = dashboard else { return }
        board.timerControl.tick(store.focus)
        guard board.page == .todos, let task = store.focus.task,
              let row = board.displayedRow(for: task) else { return }
        (board.table.view(atColumn: 0, row: row, makeIfNecessary: false) as? ListRow)?.tick(store.focus)
    }

    @objc private func chargeChanged() {
        // The charge badge lives entirely in the expanded player.
        dashboard?.updateTrack()
    }

    @objc private func inboxChanged() {
        surface.capsule.completion.count = inbox.count
        surface.capsule.completion.activity = inbox.activity
        if let mark = dashboard?.completion {
            let arriving = mark.count == 0 && inbox.count > 0
            let working = mark.activity == .working
            mark.count = inbox.count
            mark.activity = inbox.activity
            if arriving && canAnimatePage {
                mark.showSunrise(afterOrbit: working, timing: geometry.style.timing,
                                 effect: geometry.style.effect(for: .codex))
            } else if mark.count == 0 { mark.cancelArrival() }
        }
        mediaChanged()
        if expanded && dashboard?.page == .codex { dashboard?.loadChats() }
    }

    @objc private func mediaChanged() {
        surface.capsule.update(media)
        if expanded { surface.updateTint(media.tint, animated: motion && panel.onDesktop) }
        visibilityChanged()
    }

    func syncDevices() {
        let visible = !closed && expanded && dashboard?.search == nil && dashboard?.page == .devices &&
            panel.onDesktop && panel.occlusionState.contains(.visible)
        store.bluetooth.setVisible(visible, for: self)
    }

    @objc func refreshAmbient() {
        surface.syncAmbient()
        if !motion { surface.stopNoticeMotion() }
    }

    @objc private func visibilityChanged() {
        refreshQuitHover()
        refreshAmbient()
        if dashboard?.page == .devices { syncDevices() }
        let visible = panel.onDesktop && panel.occlusionState.contains(.visible)
        if visible && expanded { dashboard?.lyric.sync() } else { dashboard?.lyric.stop() }
        if !visible {
            endMenuClearance(animated: false)
            surface.stopNoticeMotion()
            surface.stopCoverMotion()
            surface.capsule.cover.finishTransition()
            dashboard?.cover.finishTransition()
        }
        if dashboard?.page == .mirror && !mirrorWindowVisible(panel) { dismissMirror() }
        surface.capsule.completion.visible = visible && !expanded && !clearingMenuBar
        dashboard?.completion.visible = visible && expanded
        if !canShowLevels { surface.capsule.levels.show(0) }
        levelsChanged?()
    }

    @objc private func preferencesChanged() {
        guard !closed else { return }
        endMenuClearance(animated: false)
        var next = store.appearance
        if expanded { next.expanded = geometry.style.expanded }
        if geometry.style.noticeEffects != next.noticeEffects {
            surface.stopNoticeMotion()
            geometry.style.noticeEffects = next.noticeEffects
            surface.capsule.completionEffect = next.effect(for: .codex)
            // Editing a preview should not resize or restart the live island.
            if geometry.style == next { return }
        }
        geometry.style = next
        surface.capsule.cover.timing = next.timing
        if expanded {
            dashboard?.configureToolbar()
            surface.updateTint(media.tint, animated: motion)
            refreshAmbient()
            if !draggingOut && !dropping && geometry.full.width == dashboard?.bounds.width {
                resizePanel()
            }
        } else if dismissNotice == nil && !surface.hasDownload {
            shrink?.cancel()
            compact(animated: false)
        }
    }

    func display() {
        guard !closed, !panel.isVisible else { return }
        panel.orderFrontRegardless()
    }

    func tearDown() {
        guard !closed else { return }
        closed = true
        endMenuClearance(animated: false)
        quitHovered = false
        quitHoverChanged?()
        quitHoverChanged = nil
        surface.stopNoticeMotion()
        surface.stopCoverMotion()
        dashboard?.endSearch(restoreFocus: false)
        syncDevices()
        dashboard?.stopMirror()
        cancelDownloads()
        levelsChanged = nil
        dashboard?.lyric.stop()
        if let line = dashboard?.lyric { store.lyrics.close(line) }
        dashboard?.progress.active = false
        cancelHover()
        pendingPlayerOpen?.cancel()
        stopLeaveChecks()
        shrink?.cancel()
        dismissNotice?.cancel()
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        panel.orderOut(nil)
        panel.close()
    }
    deinit { tearDown() }

    @objc private func changed(_ event: Notification) {
        updateCounts()
        if event.userInfo?["parked"] as? Bool == true,
           !(expanded && (dashboard?.typing == true || dashboard?.page == .mirror ||
                          dashboard?.progress.isScrubbing == true || (pinned && dashboard?.page != .shelf))) {
            revealShelf()
        } else if expanded { dashboard?.reload() }
    }

    private func updateCounts() {
        let counts = (store.pending, store.files.count)
        surface.capsule.counts = counts
    }

    func fitContent(height: CGFloat) {
        guard expanded, geometry.bodyHeight != height else { return }
        geometry.bodyHeight = height
        guard !measuringExpansion else { return }
        resizePanel()
        checkLeave()
    }

    // Keep the top edge still. Grow the transparent window before revealing
    // new content, and trim it only once the visible bottom edge arrives.
    private func resizePanel(opening: Bool = false, fromMenu: Bool = false) {
        layoutRevision &+= 1
        let revision = layoutRevision
        let target = geometry.rect(true)
        let animate = opening ? motion : canAnimatePage
        let trim = animate && panel.isVisible && panel.frame.height > target.height
        CATransaction.begin()
        if trim {
            // A tall page can still be folding when a shorter page opens.
            // Keep enough window space for the interrupted outline.
            CATransaction.setCompletionBlock { [weak self] in
                guard let self, self.layoutRevision == revision, self.expanded, !self.closed else { return }
                self.panel.setFrame(target, display: false)
                self.surface.resizeExpanded(self.geometry, motion: false)
            }
        }
        var frame = target
        if trim {
            frame.origin.y = target.maxY - panel.frame.height
            frame.size.height = panel.frame.height
        }
        if panel.frame != frame { panel.setFrame(frame, display: false) }
        if opening { surface.apply(geometry, open: true, animated: animate, fromMenu: fromMenu) }
        else { surface.resizeExpanded(geometry, motion: animate) }
        CATransaction.commit()
    }

    @objc private func resigned() {
        keyboardOpening = false
        lastKeystroke = 0
        dashboard?.holdingResult = false
        dashboard?.endSearch(restoreFocus: false)
        dashboard?.entry.updateHint(focused: false)
        checkLeave()
    }

    func beginCoverPress() {
        // A quick press on the small cover must win against the hover timer.
        cancelHover()
        pendingPlayerOpen?.cancel()
        pendingPlayerOpen = nil
    }

    func schedulePlayerOpen() {
        let revision = media.itemRevision
        // The click has already finished. Auto-collapse can precede the end
        // of the double-click interval, so this belongs to the island, not the view.
        let click = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingPlayerOpen = nil
            guard self.media.itemRevision == revision else { return }
            _ = self.revealPlayer()
        }
        pendingPlayerOpen = click
        DispatchQueue.main.asyncAfter(deadline: .now() + NSEvent.doubleClickInterval, execute: click)
    }

    func revealPlayer() -> Bool {
        guard !closed else { return false }
        let revision = media.itemRevision
        let finish: (Bool) -> Void = { [weak self] success in
            guard !success, let self, !self.closed, self.media.itemRevision == revision,
                  self.expanded, let board = self.dashboard, !board.showingNotice else { return }
            board.notice("暂时无法打开当前播放器")
        }
        guard let player = media.runningPlayer() else { finish(false); return false }
        media.activatePlayer(player, finish)
        return true
    }

    // Keep one reference point outside the island, only while in the bar.
    // Accumulate small movements so slow and fast horizontal passes agree.
    private func approachingAlongBar(_ point: CGPoint, region: Geometry.MenuRegion) -> Bool {
        guard let start = menuApproach else {
            if region == .nearby { menuApproach = point }
            return false
        }
        if region == .nearby && abs(point.x - geometry.centerX) > abs(start.x - geometry.centerX) {
            menuApproach = point
            return false
        }
        let dx = abs(point.x - start.x), dy = abs(point.y - start.y)
        if dx >= 16 && dx >= 2 * dy { return true }
        // A diagonal arrival is now inside. Adjusting the pointer over
        // the cover or the camera should not turn it into a crossing.
        if region == .center || (region == .side && dy > dx / 2) { menuApproach = nil }
        return false
    }

    // No frame changes or WindowServer queries for movement far from Nook.
    @discardableResult
    func trackMenuPointer(at point: CGPoint, option: Bool, buttons: Int) -> Bool {
        guard !closed, !expanded, geometry.notched, geometry.style.avoidsMenuBar else { return false }
        let region = geometry.menuRegion(at: point, clearing: clearingMenuBar)
        if region == .outside || buttons != 0 || (option && abs(point.x - geometry.centerX) <= geometry.compact.width / 2) {
            endMenuClearance(animated: motion)
            return false
        }
        if region == .distant {
            if clearingMenuBar { endMenuClearance(animated: motion) }
            if menuApproach == nil || abs(point.x - geometry.centerX) > geometry.compact.width / 2 + 56 {
                menuApproach = point
            }
            return false
        }
        if !clearingMenuBar {
            guard approachingAlongBar(point, region: region),
                  !draggingOut, !dropping, !menuActive, dismissNotice == nil, !surface.hasDownload,
                  !panel.ignoresMouseEvents, panel.onDesktop, panel.frame == geometry.rect(false)
            else { return false }
            // Fast movement can skip both wings and land in the center.
            yieldToMenuBar(overCenter: region == .center)
        }
        let fraction = region == .nearby ? geometry.menuRetraction(at: point) : 1
        if surface.capsule.retraction != fraction && (motion || surface.capsule.retraction != 1) {
            surface.setMenuClearance(true, geometry: geometry, animated: motion, fraction: fraction)
        }
        if region == .center {
            // Start once on entry. Moving inside the visible island keeps
            // the same deadline. Returning to either menu item cancels it.
            if clearance == .yielding {
                clearance = .center
                panel.ignoresMouseEvents = false
                beginHover(at: point)
            }
            return false
        }
        if clearance != .yielding { yieldToMenuBar() }
        return true
    }

    private func yieldToMenuBar(overCenter: Bool = false) {
        cancelHover()
        updateQuitHover(false)
        clearance = .yielding
        panel.ignoresMouseEvents = !overCenter
        surface.capsule.completion.visible = false
        levelsChanged?()
    }

    func endMenuClearance(animated: Bool) {
        menuApproach = nil
        guard clearingMenuBar else { return }
        cancelHover()
        clearance = .none
        panel.ignoresMouseEvents = false
        guard !expanded else { return }
        updateQuitHover(false)
        surface.setMenuClearance(false, geometry: geometry, animated: animated)
        surface.capsule.completion.visible = !closed && panel.onDesktop && panel.occlusionState.contains(.visible)
        if !closed { levelsChanged?() }
    }

    func entered() {
        let point = NSEvent.mouseLocation
        if trackMenuPointer(at: point, option: NSEvent.modifierFlags.contains(.option),
                            buttons: NSEvent.pressedMouseButtons) { return }
        if clearance == .center && pendingHover != nil { return }
        beginHover(at: point)
    }

    private func cancelHover() {
        pendingHover?.cancel()
        pendingHover = nil
    }

    private func beginHover(at point: CGPoint) {
        refreshQuitHover()
        keyboardOpening = false
        dashboard?.holdingResult = false
        cancelHover()
        if expanded { checkLeave(); return }
        guard !closed, panel.onDesktop, !surface.hasDownload, !draggingOut else { return }
        let intent = HoverIntent(at: point, time: ProcessInfo.processInfo.systemUptime)
        if clearance == .center {
            sampleHover(intent, after: Self.menuHoverDelay)
            return
        }
        let delay = surface.hasMeeting ? 0.45 : (store.smartHover ? 0.055 : 0.09)
        sampleHover(intent, after: delay)
    }

    private func sampleHover(_ intent: HoverIntent, after delay: TimeInterval) {
        let job = DispatchWorkItem { [weak self] in
            guard let self, !self.expanded, !self.closed, self.panel.onDesktop, !self.draggingOut,
                  !self.surface.hasDownload, !self.surface.aimingAtMeeting,
                  (self.previewingScreenshot || self.previewingAgenda) ? self.panel.frame.contains(NSEvent.mouseLocation) : self.containsPointer(false)
            else { return }
            let previous = self.clearance
            guard !self.trackMenuPointer(at: NSEvent.mouseLocation, option: NSEvent.modifierFlags.contains(.option),
                                         buttons: NSEvent.pressedMouseButtons), previous == self.clearance,
                  self.pendingHover != nil else { return }
            if self.clearance == .center {
                guard !self.dropping, !self.menuActive else { return }
                self.open()
                return
            }
            if self.geometry.menuRegion(at: NSEvent.mouseLocation) == .side,
               NSEvent.modifierFlags.contains(.option) { return }
            var next = intent
            if self.store.smartHover && !next.ready(at: NSEvent.mouseLocation, time: ProcessInfo.processInfo.systemUptime) {
                self.sampleHover(next, after: 0.055)
                return
            }
            self.open()
        }
        pendingHover = job
        DispatchQueue.main.asyncAfter(deadline: .now()+delay, execute: job)
    }

    func exited() {
        updateQuitHover(false)
        keyboardOpening = false
        dashboard?.holdingResult = false
        cancelHover()
        checkLeave()
    }

    func containsPointer(_ wide: Bool) -> Bool {
        let rect = geometry.rect(wide)
        let p = NSEvent.mouseLocation
        return p.x >= rect.minX && p.x <= rect.maxX && p.y >= rect.minY && p.y <= rect.maxY
    }

    func textKeyPressed() { lastKeystroke = ProcessInfo.processInfo.systemUptime }

    private func stopLeaveChecks() {
        leaveTimer?.invalidate()
        leaveTimer = nil
    }

    // Field editors can consume mouseExited during click tracking. Reuse one
    // low-frequency check while expanded and unpinned, even after a blocked exit.
    func checkLeave() {
        guard expanded, !closed, !pinned else { stopLeaveChecks(); return }
        if leaveTimer == nil {
            let timer = Timer(timeInterval: 0.65, repeats: true) { [weak self] _ in self?.checkPointer() }
            timer.tolerance = 0.06
            leaveTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }
        leaveTimer?.fireDate = Date().addingTimeInterval(0.32)
    }

    private func checkPointer() {
        refreshQuitHover()
        guard expanded, !closed, !pinned else { stopLeaveChecks(); return }
        if containsPointer(true) {
            keyboardOpening = false
            dashboard?.holdingResult = false
            return
        }
        guard !menuActive, !dropping, !draggingOut, let board = dashboard,
              !board.progress.isScrubbing, board.mirror?.waitingForAccess != true,
              !(board.page == .agenda && store.agenda.state == .requesting),
              !(board.editingAgenda && (board.agendaEditor?.choosing == true || board.agendaEditor?.saving == true))
        else { return }
        if panel.isKeyWindow {
            if board.holdingResult || (keyboardOpening && (board.search != nil || board.entry.currentEditor() != nil)) { return }
            if let editor = panel.firstResponder as? NSTextView,
               editor.hasMarkedText() || NSEvent.pressedMouseButtons & 1 != 0 ||
               ProcessInfo.processInfo.systemUptime - lastKeystroke < 1.25 { return }
        }
        collapse(remembering: true)
    }

    func open(_ target: Page? = nil) {
        guard !closed else { return }
        cancelHover()
        shrink?.cancel()
        let incoming = downloadExpiry == nil ? [] : (surface.download?.urls ?? [])
        dismissNotice?.cancel()
        dismissNotice = nil
        var returning: PageReturn?
        if !expanded {
            // Explicit commands and drafts take precedence. A suggestion never
            // changes an open panel or replaces the user's normal starting page.
            let resumingDraft = page == .todos && dashboard?.entry.stringValue.isEmpty == false
            if let target {
                page = target
                suggestedPage = nil
            } else if let recent, !resumingDraft, incoming.isEmpty, !previewingScreenshot, !previewingAgenda,
                      recent.available(at: ProcessInfo.processInfo.systemUptime, store: store) {
                returning = recent
                suggestedPage = recent.page
            } else if !resumingDraft {
                suggestedPage = store.scenes.next(store: store, inbox: inbox, agendaBanner: previewingAgenda)
            }
            recent = nil
        }
        previewingScreenshot = false
        previewingAgenda = false
        if !expanded { priorityUntil = 0 }
        if expanded {
            if let target { dashboard?.show(target, dropping: dropping) }
            return
        }
        // Collect synchronous layout passes (including cached lyrics) before
        // changing the window or touching the compact silhouette.
        let fromMenu = clearingMenuBar
        measuringExpansion = true
        expanded = true
        endMenuClearance(animated: false)
        visibilityChanged()
        if target == nil, suggestedPage == nil, dashboard?.entry.stringValue.isEmpty != false,
           let tab = ToolbarItem.allCases.first(where: { $0.page == page }), store.appearance.hidden.contains(tab) {
            page = store.appearance.visible.first?.page ?? .todos
        }
        let opening = suggestedPage ?? page
        geometry.bodyHeight = Dashboard.height(opening, store: store)
        if dashboard == nil || dashboard?.bounds.width != geometry.full.width {
            let content = Dashboard(owner: self)
            if let previous = dashboard {
                content.inheritDraft(previous)
                previous.removeFromSuperview()
            }
            dashboard = content
            surface.addSubview(content)
        }
        dashboard?.configureToolbar()
        dashboard?.isHidden = false
        dashboard?.completion.refreshMotion()
        dashboard?.resumePlayback()
        dashboard?.show(opening, dropping: dropping, automatic: suggestedPage != nil)
        if let returning { dashboard?.restorePosition(returning) }
        focusTick()
        measuringExpansion = false
        resizePanel(opening: true, fromMenu: fromMenu)
        refreshAmbient()
        if panel.onDesktop && containsPointer(true) { checkLeave() }
        if !incoming.isEmpty { presentFiles(incoming, replay: false) }
        if panel.isVisible { media.refresh() }
    }

    func canSwipe(at point: CGPoint) -> Bool {
        guard expanded, store.swipeTabs, !draggingOut, !dropping, !menuActive,
              let board = dashboard, !board.typing, !board.progress.isScrubbing,
              board.bounds.contains(point), point.y < board.tabs.frame.maxY + board.lyricHeight,
              !board.progress.frame.offsetBy(dx: 0, dy: board.lyricHeight).contains(point) else { return false }
        return board.page.isLocalList || board.page == .codex || board.page == .agenda
    }

    func collapse(animated: Bool = true, remembering: Bool = false) {
        guard expanded else { return }
        recent = remembering && !draggingOut && !dropping ? dashboard?.returnPoint() : nil
        let incoming = downloadExpiry == nil ? [] : (dashboard?.download.urls ?? [])
        hideDownload()
        expanded = false
        let glide = animated && motion && panel.isVisible && incoming.isEmpty
        geometry.style = store.appearance
        dashboard?.prepareForCollapse(animated: glide)
        if let line = dashboard?.lyric { store.lyrics.close(line) }
        visibilityChanged()
        stopLeaveChecks()
        keyboardOpening = false
        lastKeystroke = 0
        if let dashboard {
            if dashboard.page != suggestedPage {
                switch dashboard.page {
                case .codex, .timer, .mirror, .agenda, .devices: page = .todos
                case .clipboard, .screenshots: page = .shelf
                default: page = dashboard.page
                }
            }
            suggestedPage = nil
            previousDropPage = nil
            dashboard.cover.cancelPress()
            dashboard.track.stopReveal()
            dashboard.clearChats()
            if dashboard.page.isHistory || dashboard.page == .mirror || dashboard.page == .agenda || dashboard.page == .devices { dashboard.show(page) }
            dashboard.progress.active = false
            dashboard.endFocus()
        }
        if !incoming.isEmpty && panel.onDesktop {
            presentFiles(incoming, replay: false)
        } else {
            compact(animated: glide)
        }
    }

    private func presentFiles(_ urls: [URL], replay: Bool = true) {
        let parked = store.files.contains { $0.automatic && urls.contains($0.url) }
        present(.download(urls, staged: parked), replay: replay)
    }

    var canPresentHealth: Bool {
        guard panel.onDesktop, !closed, !menuActive, !dropping, !draggingOut,
              !surface.hasDownload, dismissNotice == nil else { return false }
        return !expanded || (dashboard?.progress.isScrubbing != true && dashboard?.showingNotice != true)
    }

    func offerDownloads(_ files: [URL]) {
        guard !closed, panel.onDesktop else { return }
        let current = expanded ? dashboard?.download : surface.download
        var seen = Set<URL>()
        let batch = (queuedDownloads + files).filter { seen.insert($0).inserted }
        guard !batch.isEmpty else { return }
        downloadRetry?.cancel()
        if menuActive || dropping || draggingOut || current?.busy == true ||
            (store.appearance.priority(.download) == 1 && ProcessInfo.processInfo.systemUptime < priorityUntil) ||
            (expanded && (dashboard?.progress.isScrubbing == true || dashboard?.join.isHidden == false)) ||
            (!expanded && dismissNotice != nil && !surface.hasDownload) {
            queuedDownloads = Array(batch.suffix(128))
            let job = DispatchWorkItem { [weak self] in self?.offerDownloads([]) }
            downloadRetry = job
            DispatchQueue.main.asyncAfter(deadline: .now()+1, execute: job)
            return
        }
        queuedDownloads.removeAll()
        let existing = (current?.urls ?? []).filter { seen.insert($0).inserted }
        presentFiles(Array((existing + batch).suffix(128)))
    }

    private func expireDownload(after delay: Double) {
        downloadExpiry?.cancel()
        let job = DispatchWorkItem { [weak self] in
            guard let self, !self.closed else { return }
            let handle = self.expanded ? self.dashboard?.download : self.surface.download
            guard let handle, !handle.isHidden else { return }
            if self.draggingOut || handle.busy {
                self.expireDownload(after: 1)
            } else { self.hideDownload() }
        }
        downloadExpiry = job
        DispatchQueue.main.asyncAfter(deadline: .now()+delay, execute: job)
    }

    func hideDownload() {
        if downloadExpiry != nil { priorityUntil = 0 }
        downloadExpiry?.cancel()
        downloadExpiry = nil
        dashboard?.hideDownload()
        if surface.hasDownload && !expanded && !closed {
            compact(animated: motion && panel.onDesktop && store.appearance.effect(for: .download) != .still)
        }
    }

    func cancelDownloads() {
        downloadRetry?.cancel()
        downloadRetry = nil
        queuedDownloads.removeAll()
        hideDownload()
    }

    func takePendingDownloads() -> [URL] {
        let active = expanded ? dashboard?.download.urls : surface.download?.urls
        let files = queuedDownloads + (downloadExpiry == nil ? [] : active ?? [])
        if !files.isEmpty { cancelDownloads() }
        return files
    }

    func present(_ notice: IslandNotice, replay: Bool = true) {
        guard !closed, panel.onDesktop else { return }
        if draggingOut && (surface.hasDownload || dashboard?.download.isHidden == false) { return }
        let priority = notice.category.map(store.appearance.priority) ?? 2
        if notice.category != nil {
            let now = ProcessInfo.processInfo.systemUptime
            guard priority > 0, priority == 2 || now >= priorityUntil else { return }
        }
        if case .screenshot = notice {
            guard !expanded, !surface.hasDownload, dismissNotice == nil || previewingScreenshot else { return }
            previewingScreenshot = true
        } else { previewingScreenshot = false }
        if expanded && dashboard?.progress.isScrubbing == true { return }
        let files = notice.downloads
        let protectedFor: TimeInterval = !files.isEmpty ? 7 : notice.meeting != nil ? 10 :
            (previewingScreenshot ? 2 : expanded ? 2.4 : 3)
        priorityUntil = priority == 2 && notice.category != nil ? ProcessInfo.processInfo.systemUptime + protectedFor : 0
        if !files.isEmpty { expireDownload(after: 7) }
        if expanded {
            if dashboard?.progress.isScrubbing == false {
                dashboard?.notice(files.isEmpty ? notice.summary : notice.title, meeting: notice.meeting,
                                  files: files, event: notice, replay: replay)
            }
            return
        }
        if case .agenda = notice { previewingAgenda = true } else { previewingAgenda = false }
        endMenuClearance(animated: false)
        shrink?.cancel()
        dismissNotice?.cancel()
        panel.setFrame(geometry.noticeRect, display: false)
        let category = notice.category
        let animate = motion && store.appearance.effect(for: category) != .still
        surface.apply(geometry, open: false, animated: animate, notice: notice, replay: replay)
        if !files.isEmpty {
            cancelHover()
            dismissNotice = nil
            return
        }
        let dismiss = DispatchWorkItem { [weak self] in
            guard let self, !self.closed, !self.expanded else { return }
            self.dismissNotice = nil
            self.previewingScreenshot = false
            self.previewingAgenda = false
            self.compact(animated: self.motion && self.panel.onDesktop &&
                         self.store.appearance.effect(for: category) != .still)
        }
        dismissNotice = dismiss
        let duration: TimeInterval = notice.meeting != nil ? 10 : (previewingScreenshot ? 2 : 3)
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: dismiss)
    }

    private func compact(animated animate: Bool) {
        if !panel.ignoresMouseEvents, geometry.menuRegion(at: NSEvent.mouseLocation) == .side,
           panel.onDesktop, !NSEvent.modifierFlags.contains(.option), NSEvent.pressedMouseButtons == 0,
           !draggingOut, !dropping, !menuActive {
            yieldToMenuBar()
        }
        if animate { surface.apply(geometry, open: false, animated: true) }
        let job = DispatchWorkItem { [weak self] in
            guard let self, !self.expanded, !self.closed else { return }
            self.panel.setFrame(self.geometry.rect(false), display: false)
            self.surface.apply(self.geometry, open: false, animated: false)
            let point = NSEvent.mouseLocation
            if self.containsPointer(false) { self.entered() }
            else {
                self.trackMenuPointer(at: point, option: NSEvent.modifierFlags.contains(.option),
                                      buttons: NSEvent.pressedMouseButtons)
            }
        }
        shrink = job
        if animate { DispatchQueue.main.asyncAfter(deadline: .now() + (surface.foldMotion?.duration ?? geometry.style.closingDuration) + 0.01, execute: job) }
        else { job.perform() }
    }

    func togglePin() {
        pinned.toggle()
        dashboard?.updatePin(pinned)
        checkLeave()
    }

    var protectDropEditor: Bool {
        guard expanded, let board = dashboard else { return false }
        return board.typing || board.page == .mirror || board.progress.isScrubbing || board.editingAgenda
    }

    func beginDrop(_ kind: QuickDrop? = nil) {
        guard !dropping else { return }
        dropping = true
        // A cancelled drag restores the old page and never consumes a hint.
        // Keep a live editor or camera session intact while accepting the file.
        if protectDropEditor { return }
        if expanded { dashboard?.rememberDragOrigin() }
        previousDropPage = expanded ? dashboard?.page : page
        open(.shelf)
        dashboard?.empty.suggestion = kind
    }

    func finishDrop(_ urls: [URL], at windowPoint: CGPoint? = nil) {
        guard dropping else { return }
        dropping = false
        let previous = previousDropPage
        previousDropPage = nil
        // Only the visible, explicitly targeted secondary zone opens the picker.
        // Recheck on mouse-up because the panel can move during a drag.
        let send = !urls.isEmpty && previous != nil && dashboard?.page == .shelf &&
            windowPoint.map { dashboard?.empty.highlight(at: $0) == true } == true
        let kind = dashboard?.empty.suggestion
        let tools = previous != nil && kind != nil && dashboard?.page == .shelf &&
            dashboard?.empty.targetingTools == true && kind == QuickDrop.kind(urls)
        dashboard?.empty.dropping = false
        if let url = urls.first, QuickDrop.isWeb(url) {
            dashboard?.show(.shelf)
            dashboard?.runDrop(.link(url, qr: tools), urls)
        } else if tools {
            dashboard?.show(.shelf)
            menuActive = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                defer { self.menuActive = false; self.checkLeave() }
                guard !self.closed, self.expanded, let board = self.dashboard, board.page == .shelf else { return }
                let menu = board.quickMenu(urls)
                menu.popUp(positioning: nil, at: CGPoint(x: 20, y: board.empty.frame.minY + 4), in: board.empty.superview)
            }
        } else if !urls.isEmpty && !send {
            let oldCount = store.files.count
            store.park(urls)
            if previous != nil, let windowPoint, let first = urls.first(where: { $0.isFileURL }),
               store.files.first?.url == first.standardizedFileURL {
                dashboard?.landed(at: windowPoint, countChanged: store.files.count != oldCount)
            }
            if oldCount + urls.count > ShelfLogic.maxItems {
                dashboard?.notice("最多暂存 \(ShelfLogic.maxItems) 项")
            }
        } else if let previous, dashboard?.page == .shelf {
            dashboard?.show(previous)
        }
        dashboard?.finishDrag(restoring: previous != nil && (urls.isEmpty || send))
        if send {
            // Let AppKit finish its drag session before presenting the native picker.
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.closed else { return }
                self.share(urls)
            }
        }
        checkLeave()
    }

    func revealShelf() {
        recent = nil
        page = .shelf
        if expanded && dashboard?.typing != true { dashboard?.show(.shelf) }
    }

    func share(_ urls: [URL], screenshot: ScreenshotExport? = nil) {
        store.airDrop.send(urls, screenshot: screenshot) { [weak self] message in
            self?.present(.shareIssue(message))
        }
    }

    func showMenu() {
        menuActive = true
        defer { menuActive = false; checkLeave() }
        let menu = makeOptionsMenu()
        var origin = CGPoint(x: surface.bounds.width - 46, y: 26)
        if expanded, let more = dashboard?.more {
            // Keep the pointer inside the island when choosing the mirror.
            let anchor = more.convert(more.bounds, to: surface)
            origin = CGPoint(x: max(0, anchor.maxX - menu.size.width), y: anchor.maxY + 3)
        }
        menu.popUp(positioning: nil, at: origin, in: surface)
    }

    func makeOptionsMenu() -> NSMenu {
        let menu = NSMenu()
        func item(_ title: String, _ action: Selector) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
            i.target = self
            menu.addItem(i)
            return i
        }
        if expanded {
            let title = dashboard?.page == .mirror ? "关闭镜子" : "镜子"
            item(title, #selector(toggleMirror)).image = MirrorIcon.menu
            if !pinned {
                item("固定展开", #selector(pinOpen)).image = NSImage(systemSymbolName: "pin", accessibilityDescription: nil)
            }
        }
        for tab in store.appearance.order where store.appearance.hidden.contains(tab) {
            menu.addItem(ShelfAction(tab.title, icon: tab.icon) { [weak self] in self?.open(tab.page) })
        }
        let search = item("全局搜索", #selector(showSearch))
        search.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
        item("蓝牙设备", #selector(showDevices)).image = NSImage(systemSymbolName: "headphones", accessibilityDescription: nil)
        menu.addItem(.separator())
        item("设置…", #selector(showOptions)).image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        menu.addItem(withTitle: "退出 Nook", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
            .image = NSImage(systemSymbolName: "power", accessibilityDescription: nil)
        return menu
    }
    @objc private func pinOpen() {
        guard expanded, !pinned else { return }
        togglePin()
    }
    @objc private func toggleMirror() { dashboard?.toggleMirror() }
    @objc func showSearch() {
        guard !closed, !dropping, !draggingOut else { return }
        if !expanded { open(.todos) }
        dashboard?.beginSearch()
        keyboardOpening = !containsPointer(true)
    }
    func newTodo() {
        open(.todos)
        dashboard?.focus()
        keyboardOpening = !containsPointer(true)
    }
    @objc private func showDevices() { open(.devices) }
    @objc private func showOptions() { store.presentPreferences?(.look) }
    func withLyricPanel(_ action: () -> NSApplication.ModalResponse) -> NSApplication.ModalResponse {
        let previous = menuActive
        menuActive = true
        defer { menuActive = previous; checkLeave() }
        return action()
    }

    func showAnchoredMenu(_ menu: NSMenu, anchor: NSView) {
        menuActive = true
        defer { menuActive = false; checkLeave() }
        menu.popUp(positioning: nil, at: CGPoint(x: 0, y: anchor.bounds.height), in: anchor)
    }
    func showShelfMenu(_ menu: NSMenu, event: NSEvent, in view: NSView) {
        menuActive = true
        defer { menuActive = false; checkLeave() }
        NSMenu.popUpContextMenu(menu, with: event, for: view)
    }
}
