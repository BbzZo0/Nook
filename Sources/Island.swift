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
    private var rim: GlassRim?
    private var banner: NoticeView?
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
            options: [.mouseEnteredAndExited, .inVisibleRect, .activeAlways, .enabledDuringMouseDrag],
            owner: self, userInfo: nil)
        tracking = area
        addTrackingArea(area)
    }

    override func mouseEntered(with event: NSEvent) { island?.entered() }
    override func mouseExited(with event: NSEvent) { island?.exited() }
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

    func shape(_ geometry: Geometry, open: Bool, notice: Bool = false) -> CGPath {
        let size = notice ? geometry.noticeRect.size : (open ? geometry.full : geometry.compact)
        let width = size.width
        let x = (bounds.width-width)/2
        let bottom = size.height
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

    func apply(_ geometry: Geometry, open: Bool, animated: Bool, notice: IslandNotice? = nil) {
        let showing = notice != nil
        let board = island?.dashboard?.layer
        let reversing = open && board?.animation(forKey: "fold") != nil
        let visible = animated && (!open || reversing) ? board?.presentation() : nil
        let contentOpacity = visible?.opacity ?? (open ? 0 : board?.opacity ?? 0)
        let offset = visible?.transform.m42 ?? (open ? -8 : 0)
        let oldOpacity = animated ? capsule.layer?.presentation()?.opacity ?? Float(capsule.alphaValue) : 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        capsule.side = geometry.notched ? (geometry.compact.width - geometry.cutout) / 2 : geometry.style.compactSide
        capsule.frame = .init(x: (bounds.width-geometry.compact.width)/2, y: 0,
                              width: geometry.compact.width, height: geometry.compact.height)
        capsule.alphaValue = open || (showing && !geometry.notched) ? 0 : 1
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
            banner?.display(notice, animated: animated)
        } else { banner?.dismiss() }
        island?.dashboard?.alphaValue = open ? 1 : 0
        layoutShell(geometry, open: open, showing: showing, animated: animated)
        if !open && (!animated || showing) { island?.dashboard?.isHidden = true }
        moveCover(open: open, animated: animated && !showing && island?.dropping != true, style: geometry.style)
        capsule.layer?.removeAnimation(forKey: "fade")
        board?.removeAnimation(forKey: "fade")
        board?.removeAnimation(forKey: "unfold")
        board?.removeAnimation(forKey: "fold")
        if animated && !showing {
            let duration = open ? geometry.style.openingDuration : geometry.style.closingDuration
            let ease = CAMediaTimingFunction(name: .easeInEaseOut)
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = open ? [oldOpacity, 0] : [oldOpacity, oldOpacity, 1]
            fade.keyTimes = open ? [0, 1] : [0, 0.45, 1]
            fade.duration = open ? duration * 0.40 : duration
            fade.timingFunctions = open ? [ease] : [.init(name: .linear), ease]
            capsule.layer?.add(fade, forKey: "fade")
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
                    unfold.timingFunction = IslandPreferences.openingCurve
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
                fold.timingFunction = IslandPreferences.closingCurve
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
        let target = shape(geometry, open: open, notice: showing)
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
            if retarget && now >= expansionEnd {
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
            silhouette.add(change, forKey: "shape")
            if retarget && abs(start.boundingBoxOfPath.width - geometry.full.width) < 0.5 {
                resize = (start.boundingBoxOfPath.maxY, change)
            }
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
                      openingDuration: open ? geometry.style.openingDuration : nil, resize: resize)
        } else {
            rim?.hide(duration: animated ? geometry.style.closingDuration : 0)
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
    private var previousDropPage: Page?
    var levelsChanged: (() -> Void)?
    var canShowLevels: Bool {
        !closed && !expanded && !surface.capsule.levels.isHidden &&
            panel.onDesktop && panel.occlusionState.contains(.visible)
    }
    private(set) var menuActive = false
    private var pendingHover: DispatchWorkItem?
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
        dashboard?.completion.count = inbox.count
        dashboard?.completion.activity = inbox.activity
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

    @objc private func visibilityChanged() {
        if dashboard?.page == .devices { syncDevices() }
        let visible = panel.onDesktop && panel.occlusionState.contains(.visible)
        if visible && expanded { dashboard?.lyric.sync() } else { dashboard?.lyric.stop() }
        if !visible {
            surface.stopCoverMotion()
            surface.capsule.cover.finishTransition()
            dashboard?.cover.finishTransition()
        }
        if dashboard?.page == .mirror && !mirrorWindowVisible(panel) { dismissMirror() }
        surface.capsule.completion.visible = visible && !expanded
        dashboard?.completion.visible = visible && expanded
        if !canShowLevels { surface.capsule.levels.show(0) }
        levelsChanged?()
    }

    @objc private func preferencesChanged() {
        guard !closed else { return }
        let currentWidth = geometry.style.expanded
        geometry.style = store.appearance
        surface.capsule.cover.timing = store.appearance.timing
        if expanded {
            geometry.style.expanded = currentWidth
            dashboard?.configureToolbar()
            surface.updateTint(media.tint, animated: motion)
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
        surface.stopCoverMotion()
        dashboard?.endSearch(restoreFocus: false)
        syncDevices()
        dashboard?.stopMirror()
        cancelDownloads()
        levelsChanged = nil
        dashboard?.lyric.stop()
        if let line = dashboard?.lyric { store.lyrics.close(line) }
        dashboard?.progress.active = false
        pendingHover?.cancel()
        pendingPlayerOpen?.cancel()
        stopLeaveChecks()
        shrink?.cancel()
        dismissNotice?.cancel()
        NotificationCenter.default.removeObserver(self)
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
    private func resizePanel(opening: Bool = false) {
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
        if opening { surface.apply(geometry, open: true, animated: animate) }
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
        pendingHover?.cancel()
        pendingHover = nil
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

    func entered() {
        keyboardOpening = false
        dashboard?.holdingResult = false
        pendingHover?.cancel()
        if expanded { checkLeave(); return }
        guard !closed, panel.onDesktop, !surface.hasDownload, !draggingOut else { return }
        let intent = HoverIntent(at: NSEvent.mouseLocation, time: ProcessInfo.processInfo.systemUptime)
        let delay = surface.hasMeeting ? 0.45 : (store.smartHover ? 0.055 : 0.09)
        sampleHover(intent, after: delay)
    }

    private func sampleHover(_ intent: HoverIntent, after delay: TimeInterval) {
        let job = DispatchWorkItem { [weak self] in
            guard let self, !self.expanded, !self.closed, self.panel.onDesktop, !self.draggingOut,
                  !self.surface.hasDownload, !self.surface.aimingAtMeeting,
                  (self.previewingScreenshot || self.previewingAgenda) ? self.panel.frame.contains(NSEvent.mouseLocation) : self.containsPointer(false)
            else { return }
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
        keyboardOpening = false
        dashboard?.holdingResult = false
        pendingHover?.cancel()
        pendingHover = nil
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
        collapse()
    }

    func open(_ target: Page? = nil) {
        guard !closed else { return }
        pendingHover?.cancel()
        shrink?.cancel()
        let incoming = downloadExpiry == nil ? [] : (surface.download?.urls ?? [])
        dismissNotice?.cancel()
        dismissNotice = nil
        if !expanded {
            // Explicit commands and drafts take precedence. A suggestion never
            // changes an open panel or replaces the user's normal starting page.
            let resumingDraft = page == .todos && dashboard?.entry.stringValue.isEmpty == false
            if let target {
                page = target
                suggestedPage = nil
            } else if !resumingDraft {
                suggestedPage = store.scenes.next(store: store, inbox: inbox, agendaBanner: previewingAgenda)
            }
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
        measuringExpansion = true
        expanded = true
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
        focusTick()
        measuringExpansion = false
        resizePanel(opening: true)
        if panel.onDesktop && containsPointer(true) { checkLeave() }
        if !incoming.isEmpty { present(.download(incoming)) }
        if panel.isVisible { media.refresh() }
    }

    func canSwipe(at point: CGPoint) -> Bool {
        guard expanded, store.swipeTabs, !draggingOut, !dropping, !menuActive,
              let board = dashboard, !board.typing, !board.progress.isScrubbing,
              board.bounds.contains(point), point.y < board.tabs.frame.maxY + board.lyricHeight,
              !board.progress.frame.offsetBy(dx: 0, dy: board.lyricHeight).contains(point) else { return false }
        return board.page.isLocalList || board.page == .codex || board.page == .agenda
    }

    func collapse(animated: Bool = true) {
        guard expanded else { return }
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
            present(.download(incoming))
        } else {
            compact(animated: glide)
        }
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
        present(.download(Array((existing + batch).suffix(128))))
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
            compact(animated: motion && panel.onDesktop)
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

    func present(_ notice: IslandNotice) {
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
                dashboard?.notice(files.isEmpty ? notice.summary : notice.title, meeting: notice.meeting, files: files)
            }
            return
        }
        if case .agenda = notice { previewingAgenda = true } else { previewingAgenda = false }
        shrink?.cancel()
        dismissNotice?.cancel()
        panel.setFrame(geometry.noticeRect, display: false)
        surface.apply(geometry, open: false, animated: motion, notice: notice)
        if !files.isEmpty {
            pendingHover?.cancel()
            dismissNotice = nil
            return
        }
        let dismiss = DispatchWorkItem { [weak self] in
            guard let self, !self.closed, !self.expanded else { return }
            self.dismissNotice = nil
            self.previewingScreenshot = false
            self.previewingAgenda = false
            self.compact(animated: self.motion && self.panel.onDesktop)
        }
        dismissNotice = dismiss
        let duration: TimeInterval = notice.meeting != nil ? 10 : (previewingScreenshot ? 2 : 3)
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: dismiss)
    }

    private func compact(animated animate: Bool) {
        if animate { surface.apply(geometry, open: false, animated: true) }
        let job = DispatchWorkItem { [weak self] in
            guard let self, !self.expanded, !self.closed else { return }
            self.panel.setFrame(self.geometry.rect(false), display: false)
            self.surface.apply(self.geometry, open: false, animated: false)
            if self.containsPointer(false) { self.entered() }
        }
        shrink = job
        if animate { DispatchQueue.main.asyncAfter(deadline: .now()+geometry.style.closingDuration + 0.01, execute: job) }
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
            if oldCount + urls.count > ShelfLogic.maxItems {
                dashboard?.notice("最多暂存 \(ShelfLogic.maxItems) 项")
            }
        } else if let previous, dashboard?.page == .shelf {
            dashboard?.show(previous)
        }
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
