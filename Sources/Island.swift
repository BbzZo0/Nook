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
    private let silhouette = CAShapeLayer()
    private var transitionStart: CGPath?
    private var rim: GlassRim?
    private var banner: NoticeView?
    func adjustLevel(_ level: SystemLevel, animated: Bool) -> Bool {
        guard banner?.showingLevel == true else { return false }
        banner?.adjust(level, animated: animated)
        return true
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
        registerForDraggedTypes([.fileURL])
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
              sender.draggingSourceOperationMask.contains(.copy),
              sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
        else { return [] }
        island?.beginDrop()
        island?.dashboard?.empty.highlight(at: sender.draggingLocation)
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
        let urls = (sender.draggingPasteboard.readObjects(forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []).filter(\.isFileURL)
        island?.finishDrop(urls, at: sender.draggingLocation)
        return !urls.isEmpty
    }

    func shape(_ geometry: Geometry, open: Bool, notice: Bool = false) -> CGPath {
        let size = notice ? geometry.noticeRect.size : (open ? geometry.full : geometry.compact)
        let width = size.width
        let x = (bounds.width-width)/2
        let bottom = size.height
        let r: CGFloat = notice ? 22 : (open ? geometry.bottomRadius : 11)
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
        rim?.updateTint(tint, animated: animated)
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
        let start = animated ? currentOutline().map { Self.centered($0, in: bounds.width) } : nil
        let target = shape(geometry, open: open, notice: showing)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        capsule.cutout = geometry.cutout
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
        silhouette.frame = bounds
        silhouette.path = target
        silhouette.removeAnimation(forKey: "shape")
        transitionStart = nil
        if let start, start != target {
            transitionStart = start
            let change = CABasicAnimation(keyPath: "path")
            change.fromValue = start
            change.toValue = target
            change.duration = open || showing ? 0.23 : 0.16
            change.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.82, 0.25, 1)
            silhouette.add(change, forKey: "shape")
        }
        if open || showing {
            if rim == nil {
                let glass = GlassRim()
                layer?.insertSublayer(glass.layer, at: 0)
                rim = glass
            }
            rim?.updateTint(open ? island?.media.tint : nil, animated: false)
            rim?.show(in: bounds, below: geometry.inset, path: target,
                      scale: window?.backingScaleFactor ?? 2, animated: animated)
        } else {
            rim?.hide()
        }
        let reveal = open ? island?.dashboard?.layer : capsule.layer
        let opacity = reveal?.presentation()?.opacity ?? 0
        capsule.layer?.removeAnimation(forKey: "fade")
        island?.dashboard?.layer?.removeAnimation(forKey: "fade")
        if animated && !showing && opacity < 1 {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = opacity
            fade.toValue = 1
            fade.duration = open ? 0.21 : 0.15
            reveal?.add(fade, forKey: "fade")
        }
        CATransaction.commit()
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
    private var menuActive = false
    private var pendingHover: DispatchWorkItem?
    private var leaveTimer: Timer?
    private var keyboardOpening = false
    private var lastKeystroke: TimeInterval = 0
    private var shrink: DispatchWorkItem?
    private var dismissNotice: DispatchWorkItem?
    private var downloadExpiry: DispatchWorkItem?
    private var queuedDownloads = [URL]()
    private var downloadRetry: DispatchWorkItem?
    private var previewingScreenshot = false
    private var previewingAgenda = false
    private var closed = false
    private var motion: Bool { !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    init(geometry: Geometry, store: Store, media: Media, inbox: CodexInbox = CodexInbox()) {
        self.inbox = inbox
        self.geometry = geometry
        self.store = store
        self.media = media
        let rect = geometry.rect(false)
        panel = IslandPanel(rect)
        surface = Surface(frame: CGRect(origin: .zero, size: rect.size))
        super.init()
        surface.island = self
        panel.island = self
        panel.contentView = surface
        panel.setFrame(rect, display: false)
        surface.apply(geometry, open: false, animated: false)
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
              let row = store.tasks.firstIndex(where: { $0.id == task }) else { return }
        (board.table.view(atColumn: 0, row: row, makeIfNecessary: false) as? ListRow)?.tick(store.focus)
    }

    @objc private func chargeChanged() {
        let capsule = surface.capsule
        capsule.battery.charge = store.charge
        capsule.needsLayout = true
        capsule.needsDisplay = true
        capsule.update(media)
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
            surface.capsule.cover.finishTransition()
            dashboard?.cover.finishTransition()
        }
        if dashboard?.page == .mirror && !mirrorWindowVisible(panel) { dismissMirror() }
        surface.capsule.completion.visible = visible && !expanded
        dashboard?.completion.visible = visible && expanded
        if !canShowLevels { surface.capsule.levels.show(0) }
        levelsChanged?()
    }

    func display() {
        guard !closed, !panel.isVisible else { return }
        panel.orderFrontRegardless()
    }

    func tearDown() {
        guard !closed else { return }
        closed = true
        dashboard?.endSearch(restoreFocus: false)
        syncDevices()
        dashboard?.stopMirror()
        cancelDownloads()
        levelsChanged = nil
        dashboard?.lyric.stop()
        if let line = dashboard?.lyric { store.lyrics.close(line) }
        dashboard?.progress.active = false
        pendingHover?.cancel()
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
        panel.setFrame(geometry.rect(true), display: false)
        surface.apply(geometry, open: true, animated: false)
        checkLeave()
    }

    @objc private func resigned() {
        keyboardOpening = false
        lastKeystroke = 0
        dashboard?.holdingResult = false
        dashboard?.endSearch(restoreFocus: false)
        dashboard?.entry.updateHint(focused: false)
        checkLeave()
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
              !((board.page == .agenda || board.options?.section == .sync) && store.agenda.state == .requesting),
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
        if expanded {
            if let target { dashboard?.show(target, dropping: dropping) }
            return
        }
        expanded = true
        visibilityChanged()
        let opening = suggestedPage ?? page
        geometry.bodyHeight = Dashboard.height(opening, store: store)
        panel.setFrame(geometry.rect(true), display: false)
        if dashboard == nil {
            let content = Dashboard(owner: self)
            dashboard = content
            surface.addSubview(content)
        }
        dashboard?.isHidden = false
        dashboard?.completion.refreshMotion()
        dashboard?.resumePlayback()
        dashboard?.show(opening, dropping: dropping, automatic: suggestedPage != nil)
        focusTick()
        surface.apply(geometry, open: true, animated: motion)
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
        dashboard?.holdingResult = false
        dashboard?.endSearch(restoreFocus: false)
        if let line = dashboard?.lyric { store.lyrics.close(line) }
        visibilityChanged()
        stopLeaveChecks()
        keyboardOpening = false
        lastKeystroke = 0
        if let dashboard {
            if dashboard.page != suggestedPage {
                switch dashboard.page {
                case .codex, .timer, .mirror, .agenda, .devices, .options: page = .todos
                case .clipboard, .screenshots: page = .shelf
                default: page = dashboard.page
                }
            }
            suggestedPage = nil
            previousDropPage = nil
            dashboard.hideLevel()
            dashboard.track.stopReveal()
            dashboard.clearChats()
            if dashboard.page.isHistory || dashboard.page == .options || dashboard.page == .mirror || dashboard.page == .agenda || dashboard.page == .devices { dashboard.show(page) }
            dashboard.progress.active = false
            dashboard.endFocus()
            dashboard.isHidden = true
        }
        if !incoming.isEmpty && panel.onDesktop {
            present(.download(incoming))
        } else {
            compact(animated: animated && motion)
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
        var adjusting = false
        var isLevel = false
        if case .level(let level) = notice {
            guard !dropping, !draggingOut, !menuActive, !surface.hasDownload else { return }
            if expanded { dashboard?.showLevel(level, animated: motion); return }
            adjusting = surface.adjustLevel(level, animated: motion)
            guard adjusting || dismissNotice == nil else { return }
            isLevel = true
        }
        if case .screenshot = notice {
            guard !expanded, !surface.hasDownload, dismissNotice == nil || previewingScreenshot else { return }
            previewingScreenshot = true
        } else { previewingScreenshot = false }
        let files = notice.downloads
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
        if !adjusting {
            panel.setFrame(geometry.noticeRect, display: false)
            surface.apply(geometry, open: false, animated: motion, notice: notice)
        }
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
        let duration: TimeInterval = isLevel ? 1.15 : notice.meeting != nil ? 10 : (previewingScreenshot ? 2 : 3)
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
        if animate { DispatchQueue.main.asyncAfter(deadline: .now()+0.17, execute: job) }
        else { job.perform() }
    }

    func togglePin() {
        pinned.toggle()
        dashboard?.updatePin(pinned)
        checkLeave()
    }

    func beginDrop() {
        guard !dropping else { return }
        dropping = true
        // A cancelled drag restores the old page and never consumes a hint.
        // Keep a live editor or camera session intact while accepting the file.
        if expanded, let board = dashboard, board.typing || board.page == .mirror || board.progress.isScrubbing { return }
        previousDropPage = expanded ? dashboard?.page : page
        open(.shelf)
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
        dashboard?.empty.dropping = false
        if !urls.isEmpty && !send {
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
    @objc private func showOptions() { open(.options) }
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
    func audioSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }
}
