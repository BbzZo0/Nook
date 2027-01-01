import AppKit

// Use a font cascade so a bilingual line can switch scripts without
// splitting the text or rebuilding attributed strings on playback updates.
private enum MusicType {
    static let idle = NSFont.systemFont(ofSize: 16, weight: .medium)
    static let message = NSFont.systemFont(ofSize: 12)
    static let title = face("Baskerville-SemiBold", "STSongti-SC-Bold", fallback: idle)
    static let artist = face("Baskerville", "STSongti-SC-Regular", fallback: message)

    private static func face(_ latin: String, _ chinese: String, fallback: NSFont) -> NSFont {
        let size = fallback.pointSize
        let primary = NSFont(name: latin, size: size) ?? fallback
        guard let songti = NSFont(name: chinese, size: size) else { return primary }
        let descriptor = primary.fontDescriptor.addingAttributes([.cascadeList: [songti.fontDescriptor]])
        return NSFont(descriptor: descriptor, size: size) ?? primary
    }
}

final class EntryField: NSTextField {
    private let hint = NSAttributedString(string: "添加今日待办", attributes: [.foregroundColor: NSColor.quietInk])
    func updateHint(focused: Bool) {
        let shouldShow = !focused
        let isShowing = placeholderAttributedString != nil
        guard isShowing != shouldShow else { return }
        placeholderAttributedString = shouldShow ? hint : nil
    }
    override func becomeFirstResponder() -> Bool {
        updateHint(focused: true)
        let accepted = super.becomeFirstResponder()
        if !accepted { updateHint(focused: currentEditor() != nil) }
        return accepted
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var needsPanelToBecomeKey: Bool { true }
    override func mouseDown(with event: NSEvent) {
        updateHint(focused: true)
        window?.makeKey()
        super.mouseDown(with: event)
    }
}

final class EntryBox: Canvas {
    weak var entry: EntryField?
    override func draw(_ dirtyRect: NSRect) { Self.drawPane(in: bounds) }
    static func drawPane(in bounds: CGRect) {
        let pane = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 11.5, yRadius: 11.5)
        NSGradient(colors: [.ink(0xFFFFFF, 0.098), .ink(0xFFFFFF, 0.055), .ink(0xFFFFFF, 0.068)])?
            .draw(in: pane, angle: 90)
        NSColor.ink(0xFFFFFF, 0.085).setStroke()
        pane.lineWidth = 0.75
        pane.stroke()
    }
    override var needsPanelToBecomeKey: Bool { true }
    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        window?.makeFirstResponder(entry)
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .iBeam) }
}

/// The day number comes from the local clock, even before calendar access is granted.
final class TodayButton: ActionButton {
    private(set) var day = 0
    override var isFlipped: Bool { true }

    init() {
        super.init("今日日程")
        iconOpacity = 0.76
        highlightInset = CGSize(width: 3, height: 3)
        for name in [Notification.Name.NSCalendarDayChanged, .NSSystemTimeZoneDidChange, .NSSystemClockDidChange] {
            NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: name, object: nil)
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { NotificationCenter.default.removeObserver(self) }

    @objc func refresh() {
        if Thread.isMainThread { update(Date()) }
        else { DispatchQueue.main.async { [weak self] in self?.update(Date()) } }
    }

    func update(_ date: Date) {
        let number = Calendar.current.component(.day, from: date)
        guard number != day else { return }
        day = number
        setAccessibilityValue("\(number) 日")
        image = NSImage(size: CGSize(width: 20, height: 20), flipped: true) { _ in
            let path = NSBezierPath(roundedRect: CGRect(x: 1.5, y: 2.5, width: 17, height: 16),
                                    xRadius: 3.5, yRadius: 3.5)
            for x in [6, 14] {
                path.move(to: CGPoint(x: x, y: 1))
                path.line(to: CGPoint(x: x, y: 4))
            }
            path.move(to: CGPoint(x: 2, y: 6.5))
            path.line(to: CGPoint(x: 18, y: 6.5))
            path.lineCapStyle = .round
            path.lineWidth = 1.3
            NSColor.mainInk.setStroke()
            path.stroke()
            let text = NSAttributedString(string: String(number), attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .semibold),
                .foregroundColor: NSColor.mainInk
            ])
            let size = text.size()
            text.draw(at: CGPoint(x: 10 - size.width/2, y: 12.5 - size.height/2))
            return true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        EntryBox.drawPane(in: bounds)
        super.draw(dirtyRect)
    }
}

final class Dashboard: Canvas, NSTextFieldDelegate {
    weak var island: Island?
    let store: Store
    let media: Media
    private let margin: CGFloat = 20
    private var artistOrigin: CGFloat { media.artwork == nil ? margin+3 : cover.frame.maxX+12 }
    let cover = ArtworkView()
    let chargeBadge = ChargeView(frame: .zero)
    let join = JoinButton()
    let download = DownloadHandle(frame: .zero)
    let track = HoverTitle(labelWithString: "")
    private let artist = label("", 12, .quietInk)
    let playback = PlaybackControls()
    let progress = Scrubber(frame: .zero)
    let tabs: PagePicker
    let timerControl: FocusControl
    let completion = CompletionMark(frame: .zero)
    let pin = PinButton()
    private let toolGlass = CAGradientLayer()
    private(set) var mirror: MirrorView?
    private var beforeMirror: Page = .todos
    let more = ActionButton("更多选项", "ellipsis", 13, .quietInk)
    private let fieldBox = EntryBox()
    let today = TodayButton()
    private let plus = ActionButton("添加待办", "plus", 14, .quietInk)
    private let submit = ActionButton("保存待办", "return", 13, .quietInk)
    let empty = EmptyView()
    let entry = EntryField()
    let scroll = NSScrollView()
    let table = RowsTable()
    var outgoing = Set<UUID>()
    var imageExport: ScreenshotExport?
    private(set) var trayBar: ShelfBar?
    private(set) var agendaBar: AgendaBar?
    private(set) var deviceBar: DeviceBar?
    private var beforeDevices: Page = .todos
    private(set) var agendaEditor: AgendaEditor?
    private var savedEvent: String?
    var editingAgenda: Bool { page == .agenda && agendaEditor != nil && store.agenda.state == .ready }
    private(set) var settings: FocusSettings?
    private var returnPage: Page = .todos
    private(set) var chats = [CodexChat]()
    private let status = label("", 13, .quietInk)
    private var chatRequest = 0
    private var featuredChat: CodexCompletion?
    private var chatLoad: DispatchWorkItem?
    private(set) var chatRecovery: CodexDatabaseWatch?
    private(set) var page: Page = .todos
    private var editing: UUID?
    private enum ListState: Equatable {
        case tasks(UInt, task: UUID?, active: Bool, paused: Bool, minutes: Int, synced: Bool)
        case files(UInt)
        case history(Page, UInt)
    }
    private var displayedList: ListState?
    private var dragOrigin: (list: ListState, scrollY: CGFloat, selection: IndexSet)?
    private var deferredPosition: PageReturn?
    private(set) weak var landing: CALayer?
    private var completing: (revision: UInt, index: Int, row: ListRow)?
    private var tablePage: Page?
    var listPage: Page {
        if empty.dropping, page == .shelf, tablePage == .todos { return .todos }
        return page
    }
    private let content = Canvas(frame: .zero)
    private(set) var search: SearchPanel?
    private var returnToDraft = false
    var holdingResult = false
    let lyric = LyricLine(frame: .zero)
    let lyricButton = ActionButton("实时歌词", "quote.bubble", 13, .quietInk)
    var lyricHeight: CGFloat { lyric.isHidden ? 0 : lyric.preferredHeight }
    private var trackNeedsRefresh = false
    private var displayedSong: UInt?
    private var lyricRetry: DispatchWorkItem?
    private var hoverLimit: TimeInterval?
    private var folding = false
    private var noticeJob: DispatchWorkItem?
    private var noticeArt: NoticeArt?
    private var noticeFade = false
    private(set) var showingNotice = false
    var readingOutputs = false
    private var previewingPosition = false
    var typing: Bool { search != nil || editingAgenda || (entry.currentEditor() != nil && (!entry.stringValue.isEmpty || editing != nil)) }

    static func height(_ page: Page, store: Store) -> CGFloat {
        if page == .devices { return 176 + CGFloat(min(4, max(2, store.bluetooth.devices.count))) * DeviceRow.height }
        if page == .codex { return 142 + 4 * 36 }
        if page == .timer { return 278 }
        if page == .mirror { return 374 }
        if page == .agenda { return 176 + CGFloat(min(4, max(2, store.agenda.entries.count))) * AgendaRow.height }
        if page == .screenshots {
            return 180 + CGFloat(min(3, max(2, store.clipboard.screenshots.count))) * ScreenshotRow.height
        }
        if page == .shelf || page == .clipboard {
            let count = page == .shelf ? store.files.count : store.clipboard.items.count
            return 180 + CGFloat(min(4, max(2, count))) * 36
        }
        return store.tasks.isEmpty ? 180 : 184 + CGFloat(min(3, store.tasks.count)) * 36
    }

    init(owner: Island) {
        self.island = owner
        self.store = owner.store
        self.media = owner.media
        timerControl = FocusControl(owner.store.focus)
        // Preserve the original tab widths independently of the pin's visibility.
        let slotWidth = floor((owner.geometry.full.width - 2 * margin - timerControl.frame.width - 8) / 6)
        tabs = PagePicker(slotWidth: slotWidth)
        super.init(frame: CGRect(x: 0, y: owner.geometry.inset, width: owner.geometry.full.width, height: owner.geometry.bodyHeight))
        wantsLayer = true
        let w = bounds.width
        func put(_ v: NSView, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) {
            v.frame = CGRect(x: x, y: y, width: width, height: height)
            (v === cover ? self : content).addSubview(v)
        }
        let contentWidth = w - 2 * margin
        content.wantsLayer = true
        addSubview(content)
        cover.musicOwner = self
        put(cover, margin, 16, 46, 46)
        chargeBadge.onOutputs = { [weak self] in
            guard let self else { return }
            chooseOutput(from: chargeBadge)
        }
        addSubview(lyricButton)
        lyricButton.onPress = { [weak self] in self?.toggleLyrics() }
        chargeBadge.onPress = { [weak self] in
            guard let self else { return }
            if self.page == .devices { self.closeDevices() }
            else { self.show(.devices) }
        }
        addSubview(chargeBadge)
        addSubview(join)
        track.textColor = .mainInk
        track.maximumNumberOfLines = 1
        track.lineBreakMode = .byTruncatingTail
        addSubview(track)
        addSubview(artist)
        download.island = owner
        addSubview(download)
        playback.frame.origin = CGPoint(x: w-margin-playback.frame.width, y: cover.frame.midY-playback.frame.height/2)
        addSubview(playback)
        playback.onTransport = { [weak self] action in
            self?.media.send(action) { [weak self] in self?.notice("媒体键发送失败，请重试") }
        }
        track.setAccessibilityLabel("当前播放器或曲目")
        put(progress, margin-progress.inset, 67, contentWidth+2*progress.inset, 16)
        progress.onPreview = { [weak self] in self?.previewPosition($0) }
        progress.onSeek = { [weak self] seconds, revision in
            guard let self else { return }
            if !self.media.seek(to: seconds, revision: revision) { self.notice("当前无法调整进度") }
        }
        tabs.frame.origin = CGPoint(x: margin, y: 83)
        content.addSubview(tabs)
        tabs.onSelect = { [weak self] in self?.selectTab($0) }
        put(completion, tabs.frame.minX + tabs.codex.frame.midX + 9, 83, 11, 32)
        completion.count = owner.surface.capsule.completion.count
        completion.activity = owner.inbox.activity
        let toolWidth: CGFloat = 38
        for (index, button) in [pin, more].enumerated() {
            let x = w - margin - CGFloat(2 - index) * toolWidth
            put(button, x, tabs.frame.minY, toolWidth, tabs.frame.height)
            button.highlightInset = CGSize(width: 2, height: 3)
        }
        toolGlass.anchorPoint = CGPoint(x: 1, y: 0.5)
        toolGlass.position = CGPoint(x: more.frame.maxX, y: more.frame.midY)
        toolGlass.cornerRadius = 14
        toolGlass.colors = [0.078, 0.048].map { NSColor.ink(0xFFFFFF, $0).cgColor }
        content.layer?.insertSublayer(toolGlass, at: 0)
        content.addSubview(timerControl)
        timerControl.onSettings = { [weak self] in
            guard let self else { return }
            self.show(self.page == .timer ? self.returnPage : .timer)
        }
        updatePin(owner.pinned)
        pin.onPress = { [weak self] in self?.island?.togglePin() }
        more.onPress = { [weak self] in self?.island?.showMenu() }
        put(today, w - margin - 36, 125, 36, 36)
        today.onPress = { [weak self] in self?.show(.agenda) }
        put(fieldBox, margin, 125, today.frame.minX - margin - 8, 36)
        fieldBox.entry = entry
        fieldBox.wantsLayer = true
        entry.frame = CGRect(x: 38, y: 9, width: fieldBox.bounds.width-76, height: 20)
        entry.font = .systemFont(ofSize: 14)
        entry.textColor = .mainInk
        entry.isBezeled = false
        entry.drawsBackground = false
        entry.usesSingleLineMode = true
        entry.cell?.isScrollable = true
        entry.updateHint(focused: false)
        entry.focusRingType = .none
        entry.delegate = self
        entry.setAccessibilityLabel("待办内容")
        entry.unregisterDraggedTypes()
        submit.isHidden = true
        plus.frame = .init(x: 6, y: 4, width: 28, height: 28)
        submit.frame = .init(x: fieldBox.bounds.width-plus.frame.maxX, y: 4, width: 28, height: 28)
        plus.onPress = { [weak self] in self?.saveOrFocus() }
        submit.onPress = { [weak self] in self?.saveOrFocus() }
        [entry, plus, submit].forEach { fieldBox.addSubview($0) }
        content.addSubview(scroll)
        content.addSubview(empty)
        status.alignment = .center
        status.isHidden = true
        put(status, margin, 186, contentWidth, 20)
        lyric.owner = self
        addSubview(lyric)
        NotificationCenter.default.addObserver(self, selector: #selector(updateLyrics), name: LyricLibrary.changed, object: store.lyrics)
        NotificationCenter.default.addObserver(self, selector: #selector(syncNotice(_:)), name: FileGroups.warning, object: store)
        configureTable()
        updateTrack()
        updateTime()
        if let reminders = store.reminders {
            NotificationCenter.default.addObserver(self, selector: #selector(syncNotice(_:)),
                name: ReminderSync.status, object: reminders)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(updateTrack), name: Media.didChange, object: media)
        NotificationCenter.default.addObserver(self, selector: #selector(updateTime), name: Media.timeChanged, object: media)
        NotificationCenter.default.addObserver(self, selector: #selector(historyChanged), name: ClipboardHistory.changed, object: store.clipboard)
        NotificationCenter.default.addObserver(self, selector: #selector(devicesChanged), name: BluetoothDevices.changed, object: store.bluetooth)
        NotificationCenter.default.addObserver(self, selector: #selector(agendaChanged), name: Agenda.changed, object: store.agenda)
        NotificationCenter.default.addObserver(self, selector: #selector(refreshStats), name: .NSCalendarDayChanged, object: nil)
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit {
        lyricRetry?.cancel()
        noticeJob?.cancel()
        chatLoad?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func updateLyrics() {
        lyric.sync()
    }

    func configureToolbar() {
        let style = store.appearance
        cover.timing = style.timing
        progress.timing = style.timing
        empty.timing = style.timing
        tabs.arrange(style)
        if completion.isHidden != tabs.codex.isHidden {
            completion.isHidden = tabs.codex.isHidden
            completion.refreshMotion()
        }
        completion.frame.origin.x = tabs.frame.minX + tabs.codex.frame.midX + 9
    }

    func inheritDraft(_ other: Dashboard) {
        entry.stringValue = other.entry.stringValue
        editing = other.editing
        if editing != nil {
            submit.isHidden = false
            plus.image = symbol("pencil", 14, .mainInk)
        }
        entry.updateHint(focused: false)
    }

    // Grow the shared capsule to the left. The ellipsis and page tabs never move.
    func updatePin(_ pinned: Bool) {
        let animated = more.canAnimate && island?.expanded == true
        let startWidth = toolGlass.presentation()?.bounds.width ?? toolGlass.bounds.width
        let timer = timerControl.layer
        let startX = timer?.presentation()?.position.x ?? timer?.position.x
        let startOpacity = pin.isHidden ? 0 : pin.layer?.presentation()?.opacity ?? Float(pin.alphaValue)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        toolGlass.removeAnimation(forKey: "width")
        timer?.removeAnimation(forKey: "slide")
        pin.layer?.removeAnimation(forKey: "reveal")
        pin.isHidden = !pinned && !animated
        pin.isEnabled = pinned
        pin.update(pinned: pinned)
        pin.alphaValue = pinned ? 1 : 0
        let edge = pinned ? pin.frame.minX : more.frame.minX
        timerControl.frame.origin = CGPoint(x: edge - timerControl.frame.width, y: more.frame.minY)
        toolGlass.bounds.size = CGSize(width: more.frame.maxX - timerControl.frame.minX, height: 28)
        if animated, let timer, let startX {
            let width = CABasicAnimation(keyPath: "bounds.size.width")
            width.fromValue = startWidth
            width.toValue = toolGlass.bounds.width
            width.duration = 0.24 * store.appearance.timing
            width.timingFunction = CAMediaTimingFunction(controlPoints: 0.26, 0.74, 0.25, 1)
            toolGlass.add(width, forKey: "width")
            let slide = CABasicAnimation(keyPath: "position.x")
            slide.fromValue = startX
            slide.toValue = timer.position.x
            slide.duration = width.duration
            slide.timingFunction = width.timingFunction
            timer.add(slide, forKey: "slide")
            // Keep the pin out of the way while the time passes through its slot.
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = pinned ? [startOpacity, startOpacity, 1] : [startOpacity, 0, 0]
            fade.keyTimes = pinned ? [0, 0.32, 1] : [0, 0.26, 1]
            fade.duration = width.duration
            if !pinned {
                CATransaction.setCompletionBlock { [weak pin] in
                    if pin?.isEnabled == false { pin?.isHidden = true }
                }
            }
            pin.layer?.add(fade, forKey: "reveal")
        }
        CATransaction.commit()
    }

    // Don't shift a control underneath a press. Allow a short grace period
    // when aiming, but never wait indefinitely for a stationary pointer.
    func deferLyricResize() -> Bool {
        guard let island, island.canDeferLyrics, !folding, let window else { return false }
        let location = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        let overBody = content.frame.contains(location)
        let manipulating = progress.isScrubbing || island.menuActive || island.dropping || island.draggingOut || landing != nil ||
            (overBody && NSEvent.pressedMouseButtons != 0)
        let aiming = overBody && content.hitTest(location) is NSControl
        guard manipulating || aiming else { return false }
        let now = ProcessInfo.processInfo.systemUptime
        if hoverLimit == nil { hoverLimit = now + 0.62 }
        guard manipulating || now < (hoverLimit ?? now) else { return false }
        if lyricRetry == nil {
            let retry = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.lyricRetry = nil
                self.lyric.sync()
            }
            lyricRetry = retry
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.13, execute: retry)
        }
        return true
    }

    func cancelLyricResize() {
        lyricRetry?.cancel()
        lyricRetry = nil
        hoverLimit = nil
    }

    func fitLyrics() {
        let base = search != nil ? 67 + SearchPanel.height : (editingAgenda ? agendaEditor!.bodyHeight : Self.height(page, store: store))
        let total = base + lyricHeight
        if frame.height != total { frame.size.height = total }
        // Keep list and toolbar coordinates stable when the music header grows.
        let body = CGRect(x: 0, y: 67 + lyricHeight, width: bounds.width, height: base - 67)
        if let search {
            search.frame.origin.y = 67 + lyricHeight
        } else if content.frame != body {
            let oldY = content.frame.minY
            let start = oldY + (content.layer?.presentation()?.transform.m42 ?? 0)
            content.frame = body
            content.setBoundsOrigin(CGPoint(x: 0, y: 67))
            if oldY != body.minY {
                content.layer?.removeAnimation(forKey: "lyrics")
                lyric.layer?.removeAnimation(forKey: "lyrics")
                if island?.canAnimatePage == true, !typing, !progress.isScrubbing, oldY >= 67 {
                    let move = CABasicAnimation(keyPath: "transform.translation.y")
                    move.fromValue = start - body.minY
                    move.toValue = 0
                    move.duration = store.appearance.pageDuration
                    move.timingFunction = IslandPreferences.pageCurve
                    content.layer?.add(move, forKey: "lyrics")
                    if oldY == 67 && lyricHeight > 0 {
                        let fade = CAKeyframeAnimation(keyPath: "opacity")
                        fade.values = [0, 0, 1]
                        fade.keyTimes = [0, 0.38, 1]
                        fade.duration = move.duration
                        lyric.layer?.add(fade, forKey: "lyrics")
                    }
                }
            }
        }
        if !lyric.isHidden {
            lyric.frame = CGRect(x: margin, y: 67, width: bounds.width - 2*margin, height: lyricHeight - 1)
        }
        island?.fitContent(height: total)
    }

    @objc private func updateTime() {
        lyric.sync()
        progress.update(media.time, revision: media.itemRevision)
    }

    private func previewPosition(_ text: String?) {
        if let text {
            if showingNotice {
                noticeJob?.cancel()
                clearNoticeArt()
                showingNotice = false
                join.setLink(nil)
                download.update([])
            }
            if !previewingPosition {
                previewingPosition = true
                updateTrack()
                artist.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
                artist.textColor = .mainInk
            } else { lyric.previewPosition() }
            let compactTime = !chargeBadge.isHidden && text.count > 14
            let preview = compactTime ? text.replacingOccurrences(of: "  /  ", with: "/") : text
            let size: CGFloat = compactTime ? 11 : 12
            if artist.font?.pointSize != size { artist.font = .monospacedDigitSystemFont(ofSize: size, weight: .medium) }
            if artist.stringValue != preview { artist.stringValue = preview }
        } else {
            previewingPosition = false
            if !showingNotice { artist.textColor = .quietInk }
            updateTrack()
            island?.checkLeave()
        }
    }

    func prepareForCollapse(animated: Bool) {
        folding = true
        cancelLyricResize()
        track.layer?.removeAnimation(forKey: "metadata")
        artist.layer?.removeAnimation(forKey: "metadata")
        deferredPosition = nil
        stopLanding()
        dragOrigin = nil
        if table.selectedRow != -1 && island?.draggingOut != true { table.deselectAll(nil) }
        clearNoticeArt()
        endTaskMotion()
        transitionPage(from: page, animated: false)
        holdingResult = false
        let reset = search != nil || page.isHistory || [.codex, .mirror, .agenda, .devices].contains(page)
        endSearch(restoreFocus: false)
        // Keep the header alive for the fold, without flashing the replacement
        // list or keeping private previews on screen as their data is released.
        if reset { content.isHidden = true }
        if !animated { isHidden = true }
    }

    func resumePlayback() {
        folding = false
        content.isHidden = false
        content.layer?.removeAnimation(forKey: "lyrics")
        lyric.layer?.removeAnimation(forKey: "lyrics")
        if trackNeedsRefresh { updateTrack() }
        progress.active = true
        lyric.sync()
    }

    @objc func updateTrack() {
        trackNeedsRefresh = isHidden || folding
        if trackNeedsRefresh {
            if isHidden, cover.image !== media.artwork { cover.setArtwork(nil) }
            return
        }
        let song = media.track
        let changing = displayedSong != nil && displayedSong != media.itemRevision
        displayedSong = media.itemRevision
        let animate = changing && island?.canAnimatePage == true && song != Track()
        let titleChanged = track.stringValue != song.title
        let artistChanged = artist.stringValue != song.subtitle
        lyric.sync()
        cover.update(media)
        chargeBadge.charge = store.charge
        chargeBadge.isHidden = store.charge == nil
        let x = artistOrigin
        let right = playback.frame.minX-12
        let single = !showingNotice && !progress.isScrubbing && song.subtitle.isEmpty && chargeBadge.isHidden
        let titleY = single ? (song == Track() ? 28 : 30) : 19
        lyricButton.isHidden = song == Track()
        lyricButton.frame = CGRect(x: right-21, y: CGFloat(titleY)-2, width: 25, height: 25)
        let titleEnd = lyricButton.isHidden ? right : lyricButton.frame.minX - 3
        let titleRect = CGRect(x: x, y: CGFloat(titleY), width: titleEnd-x, height: 22)
        if track.frame != titleRect || track.stringValue != song.title { track.stopReveal() }
        track.frame = titleRect
        chargeBadge.frame = CGRect(x: right-46, y: 42, width: 55, height: 18)
        let end = chargeBadge.isHidden ? right : chargeBadge.frame.minX - 4
        join.frame = CGRect(x: end-34, y: 39, width: 34, height: 24)
        download.frame = CGRect(x: x, y: 39, width: end-x, height: 24)
        artist.lineBreakMode = download.isHidden ? .byTruncatingTail : .byTruncatingMiddle
        let reserve: CGFloat = !download.isHidden ? 30 : (!join.isHidden ? 40 : 0)
        let inset: CGFloat = noticeArt?.isHidden == false ? 21 : 0
        noticeArt?.frame.origin = CGPoint(x: x, y: 42)
        artist.frame = CGRect(x: x+inset, y: 43, width: end-x-reserve-inset, height: 18)
        track.font = song == Track() ? MusicType.idle : MusicType.title
        track.stringValue = song.title
        if !track.revealing { track.toolTip = song.title }
        if !showingNotice && !progress.isScrubbing {
            artist.font = MusicType.artist
            artist.stringValue = song.subtitle
            if animate && artistChanged { revealMetadata(artist, delay: 0.045) }
        } else {
            artist.layer?.removeAnimation(forKey: "metadata")
        }
        if animate && titleChanged { revealMetadata(track, delay: 0) }
        playback.update(playing: media.controlPlaying)
    }

    private func revealMetadata(_ label: NSTextField, delay: Double) {
        guard let layer = label.layer, !label.stringValue.isEmpty else { return }
        let timing = store.appearance.timing
        let current = layer.animation(forKey: "metadata") != nil ? layer.presentation() : nil
        let reveal = IslandMotion.group([
            IslandMotion.change("opacity", from: current?.opacity ?? 0.33, to: 1),
            IslandMotion.change("transform.translation.y", from: current?.transform.m42 ?? 2.5, to: 0)
        ], duration: 0.215 * timing)
        reveal.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + delay * timing
        reveal.fillMode = .backwards
        layer.add(reveal, forKey: "metadata")
    }

    @objc private func syncNotice(_ message: Notification) {
        if island?.expanded == true, let text = message.userInfo?["message"] as? String { notice(text) }
    }

    func hideDownload() {
        guard !download.isHidden else { return }
        noticeJob?.cancel()
        clearNoticeArt()
        download.update([])
        showingNotice = false
        artist.textColor = .quietInk
        updateTrack()
    }

    func stopNoticeMotion() {
        noticeArt?.stop()
        artist.layer?.removeAnimation(forKey: "transition")
        noticeFade = false
    }

    private func clearNoticeArt() {
        noticeArt?.clear()
        artist.layer?.removeAnimation(forKey: "transition")
        if noticeFade, island?.canAnimatePage == true { fadeNotice() }
        noticeFade = false
    }

    private func fadeNotice() {
        artist.wantsLayer = true
        let fade = CATransition()
        fade.type = .fade
        fade.duration = 0.22 * store.appearance.timing
        fade.timingFunction = IslandPreferences.pageCurve
        artist.layer?.add(fade, forKey: "transition")
    }

    func notice(_ text: String, meeting: URL? = nil, files: [URL] = [],
                event: IslandNotice? = nil, replay: Bool = true) {
        download.update(files)
        join.setLink(meeting)
        noticeJob?.cancel()
        if let event {
            if noticeArt == nil {
                let art = NoticeArt(frame: CGRect(x: 0, y: 0, width: 20, height: 20))
                addSubview(art, positioned: .below, relativeTo: download)
                noticeArt = art
            }
            noticeArt?.frame.origin = CGPoint(x: artistOrigin, y: 42)
            let style = store.appearance
            let effect = style.effect(for: event.category)
            let animate = replay && island?.canAnimatePage == true
            noticeFade = effect != .still && animate
            if noticeArt?.show(event, effect: effect, timing: style.timing, replay: animate) == true {
                fadeNotice()
            } else if !noticeFade { artist.layer?.removeAnimation(forKey: "transition") }
        } else { clearNoticeArt() }
        showingNotice = true
        artist.font = MusicType.message
        artist.stringValue = text
        artist.textColor = .mainInk
        updateTrack()
        if !files.isEmpty { return }
        let job = DispatchWorkItem { [weak self] in
            self?.clearNoticeArt()
            self?.showingNotice = false
            self?.join.setLink(nil)
            self?.artist.textColor = .quietInk
            self?.updateTrack()
        }
        noticeJob = job
        DispatchQueue.main.asyncAfter(deadline: .now() + (meeting == nil ? 2.4 : 10), execute: job)
    }

    @objc private func devicesChanged() {
        guard page == .devices, island?.expanded == true else { return }
        if store.bluetooth.loading && store.bluetooth.snapshot != nil { deviceBar?.update(store.bluetooth) }
        else { reload() }
    }

    func closeDevices() {
        if page == .devices { show(beforeDevices) }
    }

    static func pageOffset(from old: Page, to new: Page, style: IslandPreferences) -> CGFloat {
        let tray: [Page] = [.shelf, .screenshots, .clipboard]
        if let a = tray.firstIndex(of: old), let b = tray.firstIndex(of: new) {
            return a == b ? 0 : (a < b ? 9 : -9)
        }
        let order = style.visible.map(\.page)
        guard let a = order.firstIndex(of: old.isHistory ? .shelf : old),
              let b = order.firstIndex(of: new.isHistory ? .shelf : new), a != b else { return 0 }
        return a < b ? 9 : -9
    }

    // Only animate incoming content. The player, tabs and hit targets stay put.
    // In particular, never take a snapshot of a clipboard or camera page.
    private func transitionPage(from previous: Page, animated: Bool) {
        let style = store.appearance
        let offset = animated ? Self.pageOffset(from: previous, to: page, style: style) : 0
        let insideTray = (previous == .shelf || previous.isHistory) && (page == .shelf || page.isHistory)
        let views: [NSView?] = [scroll, empty, status, fieldBox, today, settings, agendaBar, deviceBar, trayBar]
        for case let view? in views {
            guard let layer = view.layer else { continue }
            // A rapid reversal reuses the visible list. Continue from its
            // current offset and opacity, without snapping to the opposite edge.
            let prior = animated && layer.animation(forKey: "page") != nil ? layer.presentation() : nil
            layer.removeAnimation(forKey: "page")
            guard animated, !view.isHidden, !(insideTray && view === trayBar) else { continue }
            let alpha = IslandMotion.change("opacity", from: prior?.opacity ?? 0.42, to: 1)
            let start = prior?.transform.m41 ?? offset
            if abs(start) < 0.1 {
                alpha.duration = 0.18 * style.timing
                alpha.timingFunction = CAMediaTimingFunction(name: .easeOut)
                layer.add(alpha, forKey: "page")
            } else {
                let slide = IslandMotion.change("transform.translation.x", from: start, to: 0)
                let fraction = prior == nil ? 1 : max(0.50, min(1, abs(start)/9))
                layer.add(IslandMotion.group([slide, alpha], duration: style.pageDuration * fraction), forKey: "page")
            }
        }
    }

    // Reselecting a local list should not clear a selection or scroll to the top.
    // Explicit navigation (search results, parking new files, Codex retry) still refreshes.
    func selectTab(_ target: Page) {
        guard target != page || !target.isLocalList || search != nil else { return }
        show(target)
    }

    func rememberDragOrigin() {
        guard let list = displayedList, !scroll.isHidden else { return }
        dragOrigin = (list, scroll.contentView.bounds.minY, table.selectedRowIndexes)
    }

    func finishDrag(restoring: Bool) {
        defer { dragOrigin = nil }
        guard restoring, let origin = dragOrigin, displayedList == origin.list, !scroll.isHidden else { return }
        if !origin.selection.isEmpty { table.selectRowIndexes(origin.selection, byExtendingSelection: false) }
        if origin.scrollY > 0 {
            scroll.contentView.scroll(to: CGPoint(x: 0, y: origin.scrollY))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
    }

    private func stopLanding() {
        landing?.removeFromSuperlayer()
        landing = nil
        tabs.shelf.layer?.removeAnimation(forKey: "count")
    }

    // One small symbol even for a multi-file drag. No file reads or snapshots.
    func landed(at point: CGPoint, countChanged: Bool) {
        guard island?.canAnimatePage == true, page == .shelf, !scroll.isHidden,
              table.numberOfRows > 0, let layer else { return }
        layoutSubtreeIfNeeded()
        guard let row = table.view(atColumn: 0, row: 0, makeIfNecessary: true) as? ListRow,
              let image = row.icon.image else { return }
        row.layoutSubtreeIfNeeded()
        let target = row.icon.convert(row.icon.bounds, to: self)
        guard !target.isEmpty else { return }
        stopLanding()
        let token = CALayer()
        let start = convert(point, from: nil)
        let end = CGPoint(x: target.midX, y: target.midY)
        let timing = store.appearance.timing
        token.contentsScale = window?.backingScaleFactor ?? 2
        token.contents = image.layerContents(forContentsScale: token.contentsScale)
        token.contentsGravity = .resizeAspect
        token.frame = target
        token.opacity = 0
        let path = CGMutablePath()
        path.move(to: start)
        path.addQuadCurve(to: end, control: CGPoint(x: start.x * 0.38 + end.x * 0.62,
                                                   y: min(start.y, end.y) - 15))
        let travel = CAKeyframeAnimation(keyPath: "position")
        travel.path = path
        let shrink = IslandMotion.change("transform.scale", from: 1.65, to: 1)
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0.92, 0.95, 0]
        fade.keyTimes = [0, 0.77, 1]
        let group = CAAnimationGroup()
        group.duration = 0.31 * timing
        group.timingFunction = IslandPreferences.pageCurve
        let parts: [CAAnimation] = [travel, shrink, fade]
        parts.forEach { $0.duration = group.duration }
        group.animations = parts
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak token] in token?.removeFromSuperlayer() }
        layer.addSublayer(token)
        landing = token
        token.add(group, forKey: "land")
        if countChanged {
            let pulse = CAKeyframeAnimation(keyPath: "opacity")
            pulse.values = [0.68, 1]
            pulse.duration = group.duration
            tabs.shelf.layer?.add(pulse, forKey: "count")
        }
        CATransaction.commit()
    }

    func show(_ target: Page, dropping: Bool = false, automatic: Bool = false) {
        guard target != .mirror || island?.expanded == true else { return }
        deferredPosition = nil
        if landing != nil { stopLanding() }
        holdingResult = false
        if search != nil { endSearch(restoreFocus: false) }
        if target != .screenshots && island?.draggingOut != true { imageExport = nil }
        if target != page {
            endTaskMotion()
            table.releaseHoverFocus()
            endFocus()
        }
        if target == .devices && page != .devices {
            let origin = page == .timer ? returnPage : (page == .mirror ? beforeMirror : page)
            if origin != .devices { beforeDevices = origin }
        }
        if target != .mirror { stopMirror() }
        if target == .mirror && page != .mirror {
            beforeMirror = page == .timer ? returnPage : page
        }
        if page == .codex && target != .codex { clearChats() }
        if target == .timer && page != .timer { returnPage = page == .mirror ? beforeMirror : page }
        if target.isHistory { store.clipboard.updatePermission() }
        if target == .screenshots { store.scenes.openedScreenshots() }
        if target == .agenda {
            if automatic { store.agenda.refresh() } else { store.agenda.open() }
        }
        let previous = page
        let updateDevices = target == .devices || page == .devices
        page = target
        if updateDevices { island?.syncDevices() }
        island?.levelsChanged?()
        if target == .codex { loadChats() }
        empty.dropping = dropping
        reload()
        if previous != target || dropping {
            let animate = !dropping && target != .mirror && island?.canAnimatePage == true && !typing
            transitionPage(from: previous, animated: animate)
        }
        if target == .mirror && mirror == nil {
            let view = MirrorView()
            view.frame.origin = .init(x: round((bounds.width-view.frame.width)/2), y: 126)
            mirror = view
            content.addSubview(view)
            view.start(in: island)
        }
        if !dropping && scroll.contentView.bounds.origin != .zero {
            scroll.contentView.scroll(to: .zero)
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        if target == .agenda { revealUpcoming() }
    }

    private func revealUpcoming() {
        let now = Date()
        if store.smartScenes, let meeting = store.scenes.upcoming(store.agenda, now: now),
           let row = store.agenda.entries.firstIndex(where: { $0.key == meeting.key }) {
            store.scenes.openedMeeting(meeting)
            table.scrollRowToVisible(row)
            return
        }
        if let row = store.agenda.entries.firstIndex(where: { !$0.allDay && $0.end > now }) {
            table.scrollRowToVisible(row)
        }
    }
    func newAgendaEvent() {
        guard page == .agenda, store.agenda.state == .ready, agendaEditor == nil else { return }
        let editor = AgendaEditor(owner: self)
        agendaEditor = editor
        content.addSubview(editor)
        reload()
        editor.focusTitle()
    }

    func finishAgendaEditor(saved id: String? = nil) {
        if page == .agenda { endFocus() }
        agendaEditor?.removeFromSuperview()
        agendaEditor = nil
        if page == .agenda {
            savedEvent = id
            reload()
            island?.checkLeave()
        }
    }

    @objc private func agendaChanged() {
        if !store.agenda.enabled {
            agendaEditor?.removeFromSuperview()
            agendaEditor = nil
            savedEvent = nil
            if beforeMirror == .agenda { beforeMirror = .todos }
            if beforeDevices == .agenda { beforeDevices = .todos }
            if returnPage == .agenda { returnPage = .todos }
            if page == .agenda { show(.todos) }
        } else if page == .agenda {
            let wasEmpty = table.numberOfRows == 0
            reload()
            if let id = savedEvent, let row = store.agenda.entries.firstIndex(where: { $0.id == id }) {
                table.scrollRowToVisible(row)
                savedEvent = nil
            } else if wasEmpty { revealUpcoming() }
        }
        island?.checkLeave()
    }

    func toggleMirror() {
        guard island?.expanded == true else { return }
        show(page == .mirror ? beforeMirror : .mirror)
    }

    func stopMirror() {
        guard let mirror else { return }
        mirror.stop()
        mirror.removeFromSuperview()
        self.mirror = nil
    }

    @objc private func historyChanged() {
        if page.isHistory { reload() }
    }

    @objc func refreshStats() {
        if page == .timer { settings?.update(store.focus) }
    }

    func reload() {
        if let editing, !store.tasks.contains(where: { $0.id == editing }) { finishEdit(clear: true) }
        let shelf = page == .shelf
        let tray = shelf || page.isHistory
        if tray && trayBar == nil {
            let bar = ShelfBar(owner: self)
            trayBar = bar
            content.addSubview(bar)
        }
        if tray {
            trayBar?.update(store.clipboard, files: store.files.count, page: page, busy: store.processingFiles,
                            timing: store.appearance.timing,
                            animated: trayBar?.isHidden == false && island?.canAnimatePage == true)
        }
        trayBar?.isHidden = !tray
        let devices = page == .devices
        if devices && deviceBar == nil {
            let bar = DeviceBar(owner: self)
            deviceBar = bar
            content.addSubview(bar)
        }
        deviceBar?.isHidden = !devices
        if devices { deviceBar?.update(store.bluetooth) }
        let agenda = page == .agenda
        if agenda && agendaBar == nil {
            let bar = AgendaBar(owner: self)
            agendaBar = bar
            content.addSubview(bar)
        }
        let composing = editingAgenda
        agendaBar?.isHidden = !agenda || composing
        agendaEditor?.isHidden = !composing
        if composing { agendaEditor?.updateCalendars(store.agenda.targets) }
        else if agenda { agendaBar?.update(store.agenda) }
        if page == .timer && settings == nil {
            let panel = FocusSettings(store.focus)
            panel.frame.origin.x = round((bounds.width-panel.frame.width)/2)
            panel.close.onPress = { [weak self] in
                guard let self else { return }
                self.show(self.returnPage)
            }
            settings = panel
            content.addSubview(panel)
        }
        settings?.isHidden = page != .timer
        refreshStats()
        let height = composing ? agendaEditor!.bodyHeight : Self.height(page, store: store)
        fitLyrics()
        let contentPage = page == .timer ? returnPage : (page == .mirror ? beforeMirror : page)
        let selected = contentPage == .devices ? beforeDevices : contentPage
        tabs.update(page: selected.isHistory ? .shelf : (selected == .agenda ? .todos : selected), tasks: store.pending, files: store.files.count)
        let listOnly = page != .todos
        fieldBox.isHidden = listOnly
        today.isHidden = listOnly
        if !listOnly { today.refresh() }
        status.isHidden = page != .codex || !chats.isEmpty
        if devices {
            status.isHidden = !store.bluetooth.devices.isEmpty
            status.font = .systemFont(ofSize: 12)
            status.stringValue = store.bluetooth.message
        } else if agenda {
            status.isHidden = composing || !store.agenda.entries.isEmpty
            status.font = .systemFont(ofSize: 12)
            switch store.agenda.state {
            case .denied: status.stringValue = "点齿轮，在系统设置中允许访问日历"
            case .requesting: status.stringValue = "请允许 Nook 读取日历"
            case .ready: status.stringValue = "今天没有安排"
            default: status.stringValue = "正在读取日程…"
            }
        } else if page.isHistory {
            let history = store.clipboard
            let showingImages = page == .screenshots
            status.isHidden = showingImages ? !history.screenshots.isEmpty : !history.items.isEmpty
            status.font = .systemFont(ofSize: 12)
            status.stringValue = !history.recording ? "记录已暂停，点击播放按钮恢复" :
                (history.blocked ? "请在系统设置中允许 Nook 访问剪贴板" :
                    (showingImages ? "复制的截图和图片会显示在这里" : "复制的文字和链接会显示在这里"))
        } else if page == .codex { status.font = .systemFont(ofSize: 13) }
        let hasHeader = devices || agenda
        let area = CGRect(x: margin, y: hasHeader ? 158 : (tray ? 162 : (listOnly ? 124 : 168)), width: bounds.width-2*margin,
                          height: hasHeader ? height-176 : (tray ? height-180 : (listOnly ? height-142 : max(0, height-184))))
        status.frame.origin.y = round(area.midY - status.frame.height/2)
        empty.frame = area
        // Keep the existing list untouched under the drop destinations.
        // A cancelled drag restores it without rebuilding the covered rows.
        // History pages still go through the normal preview cleanup below.
        if empty.dropping && shelf && (tablePage == .todos || tablePage == .shelf) {
            scroll.isHidden = true
            empty.isHidden = false
            return
        }
        scroll.frame = area
        scroll.verticalScroller?.controlSize = page == .codex ? .small : .regular
        if table.frame.width != area.width { table.frame.size.width = area.width }
        if table.tableColumns.first?.width != area.width { table.tableColumns.first?.width = area.width }
        let switchingLists = tablePage != page && page.isLocalList && tablePage?.isLocalList == true
        if tablePage != page {
            // A column reload can replace a cell without removing its row view.
            if switchingLists && tablePage?.isHistory == true {
                table.enumerateAvailableRowViews { row, _ in row.clearHistoryPreview() }
            }
            tablePage = page
            table.showsDraggableImages = page == .screenshots
            let rowHeight: CGFloat = devices ? DeviceRow.height :
                (agenda ? AgendaRow.height : (page == .screenshots ? ScreenshotRow.height : 36))
            if table.rowHeight != rowHeight { table.rowHeight = rowHeight }
            table.setDraggingSourceOperationMask(page == .screenshots ? .copy : [.copy, .link, .generic], forLocal: false)
            table.allowsMultipleSelection = shelf
        }
        refreshRows(reusingViews: switchingLists)
        scroll.isHidden = composing || numberOfRows(in: table) == 0 || empty.dropping
        empty.isHidden = !shelf || !scroll.isHidden
        if let position = deferredPosition, !scroll.isHidden { restorePosition(position) }
        if store.failedToRead && page == .todos { notice("待办文件无法读取") }
    }

    func refreshRows(reusingViews: Bool = false) {
        guard listPage == page else { return }
        if let completing {
            if page == .todos && completing.revision == store.taskRevision { return }
            endTaskMotion()
        }
        let state: ListState?
        switch page {
        case .todos:
            let clock = store.focus
            state = .tasks(store.taskRevision, task: clock.task, active: clock.active,
                           paused: clock.paused, minutes: clock.focusMinutes, synced: store.reminders?.enabled == true)
        case .shelf:
            state = .files(store.fileRevision)
        case .clipboard: state = .history(page, store.clipboard.textRevision)
        case .screenshots: state = .history(page, store.clipboard.imageRevision)
        default: state = nil
        }
        guard state == nil || state != displayedList else { return }
        if table.selectedRow != -1 { table.deselectAll(nil) }
        let previous = displayedList
        displayedList = state
        // A full reload discards AppKit's reuse queue. Switching the four
        // local lists only changes row count, metrics and the content column.
        guard reusingViews else { table.reloadData(); return }
        let count = numberOfRows(in: table)
        if table.numberOfRows != count { table.noteNumberOfRowsChanged() }
        // Tasks and files share the same row class and dimensions. Rebind
        // only attached rows, avoiding detaching all their controls on every switch.
        if count > 0, (page == .todos || page == .shelf), let previous {
            switch previous {
            case .tasks, .files:
                table.enumerateAvailableRowViews { rowView, row in
                    guard row >= 0, row < count, let cell = rowView.view(atColumn: 0) as? ListRow else { return }
                    if self.page == .todos { cell.configure(task: self.displayedTask(at: row), owner: self) }
                    else { cell.configure(item: self.store.files[row], owner: self) }
                }
                return
            case .history: break
            }
        }
        if count > 0 {
            table.reloadData(forRowIndexes: IndexSet(integersIn: 0..<count), columnIndexes: IndexSet(integer: 0))
        }
    }

    private func cancelChatLoad() {
        chatRequest += 1
        chatLoad?.cancel()
        chatLoad = nil
        chatRecovery = nil
    }

    func clearChats() {
        cancelChatLoad()
        featuredChat = nil
        chats.removeAll()
        if page == .codex { table.reloadData() }
    }

    func loadChats() {
        cancelChatLoad()
        if let hint = island?.inbox.suggestedChat {
            featuredChat = store.smartScenes ? hint : nil
            island?.inbox.clearSuggestion()
        }
        let request = chatRequest
        status.stringValue = ""
        chatLoad = island?.inbox.load { [weak self] rows in self?.displayChats(rows, request: request) }
    }

    private func displayChats(_ rows: [CodexChat]?, request: Int) {
        guard chatRequest == request, page == .codex, let island, island.expanded else { return }
        chatLoad = nil
        if let rows {
            chatRecovery = nil
            chats = rows
            if let hint = featuredChat,
               let index = chats.firstIndex(where: { $0.pending[hint.thread] == hint.turn }), index > 0 {
                let selected = chats.remove(at: index)
                chats.insert(selected, at: 0)
            }
            status.stringValue = "暂无最近会话"
        } else if chatRecovery == nil {
            // Preserve the current list while the desktop client is writing.
            status.stringValue = "正在重新读取会话…"
            chatRecovery = island.inbox.recoverList { [weak self] recovered in
                guard self?.chatRecovery != nil else { return }
                self?.displayChats(recovered, request: request)
            }
        } else {
            status.stringValue = "点上方 Codex 图标重试"
        }
        reload()
    }

    func openChat(_ chat: CodexChat) {
        island?.inbox.open(chat) { [weak self] success in
            guard let self, self.page == .codex else { return }
            if !success { self.notice("未能打开 Codex，请重试") }
            else if self.island?.pinned == false { self.island?.collapse() }
        }
    }

    func focus() {
        window?.makeKey()
        window?.makeFirstResponder(entry)
    }

    func startEdit(_ task: Todo) {
        editing = task.id
        entry.stringValue = task.title
        submit.isHidden = false
        plus.image = symbol("pencil", 14, .mainInk)
        focus()
        entry.selectText(nil)
    }

    func endFocus() {
        window?.makeFirstResponder(nil)
        entry.updateHint(focused: false)
        if window?.isKeyWindow == true { window?.resignKey() }
    }

    private func finishEdit(clear: Bool) {
        if clear { entry.stringValue = "" }
        editing = nil
        submit.isHidden = true
        plus.image = symbol("plus", 14, .mainInk)
    }

    func saveOrFocus() {
        let text = entry.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { focus(); return }
        guard store.save(text, editing: editing) else { notice("保存失败，请检查文件权限"); return }
        finishEdit(clear: true)
        if !store.tasks.isEmpty { table.scrollRowToVisible(0) }
        focus()
        island?.checkLeave()
    }

    // Store.toggle immediately moves the completed task to the end and starts
    // sync. Keep the old visual order just until the check has finished drawing.
    func displayedTask(at index: Int) -> Todo {
        let tasks = store.tasks
        guard let completing, completing.revision == store.taskRevision,
              index >= completing.index else { return tasks[index] }
        return tasks[index == completing.index ? tasks.count - 1 : index - 1]
    }

    func displayedRow(for id: UUID) -> Int? {
        let tasks = store.tasks
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return nil }
        guard let completing, completing.revision == store.taskRevision, index >= completing.index else { return index }
        return index == tasks.count - 1 ? completing.index : index + 1
    }

    private func endTaskMotion() {
        completing?.row.clearTaskMotion()
        completing = nil
    }

    func toggleTask(_ id: UUID) {
        if completing != nil {
            endTaskMotion()
            refreshRows()
        }
        let revision = store.taskRevision &+ 1
        if page == .todos, island?.canAnimatePage == true, search == nil,
           let index = store.tasks.firstIndex(where: { $0.id == id && !$0.done }),
           let row = table.view(atColumn: 0, row: index, makeIfNecessary: false) as? ListRow,
           !row.visibleRect.isEmpty {
            completing = (revision, index, row)
        }
        guard store.toggle(id) else {
            endTaskMotion()
            notice("未能保存待办")
            return
        }
        guard let completing, completing.revision == revision else { return }
        completing.row.showTaskMotion(timing: store.appearance.timing) { [weak self] in
            guard let self, self.completing?.revision == revision else { return }
            self.endTaskMotion()
            self.refreshRows()
        }
    }
    func deleteTask(_ id: UUID) {
        if !store.delete(id) { notice("未能删除待办") }
    }

    func controlTextDidChange(_ obj: Notification) {
        submit.isHidden = entry.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        entry.updateHint(focused: false)
        island?.checkLeave()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.insertNewline(_:)):
            saveOrFocus()
        case #selector(NSResponder.cancelOperation(_:)):
            finishEdit(clear: true)
            endFocus()
            island?.checkLeave()
        default: return false
        }
        return true
    }
}

extension Dashboard {
    func beginSearch() {
        guard let island, island.expanded, !island.dropping, !island.draggingOut, !progress.isScrubbing else { return }
        if let search { search.focusQuery(); return }
        if completing != nil {
            endTaskMotion()
            refreshRows()
        }
        if page == .mirror { show(beforeMirror) }
        holdingResult = false
        returnToDraft = entry.currentEditor() != nil
        table.releaseHoverFocus()
        window?.makeFirstResponder(nil)
        let view = SearchPanel(owner: self)
        search = view
        content.isHidden = true
        progress.active = false
        addSubview(view)
        fitLyrics()
        island.syncDevices()
        view.focusQuery()
    }

    func endSearch(restoreFocus: Bool = true) {
        guard let view = search else { return }
        search = nil
        view.stop()
        view.field.abortEditing()
        view.removeFromSuperview()
        content.isHidden = false
        guard island?.expanded == true else { return }
        fitLyrics()
        progress.active = true
        island?.syncDevices()
        if restoreFocus {
            if returnToDraft && page == .todos { focus() }
            else if editingAgenda { agendaEditor?.focusTitle() }
            else { endFocus() }
        }
        island?.checkLeave()
    }

    func openResult(_ result: SearchHit) {
        guard let search, search.hits.contains(result) else { return }
        let row: Int?
        let target: Page
        switch result.scope {
        case .text:
            // Copy by stable identity, never the row number from an earlier snapshot.
            guard store.clipboard.copy(result.id) else { notice("无法复制，请重新搜索"); return }
            endSearch()
            notice("已复制到剪贴板")
            return
        case .todos:
            target = .todos
            row = store.tasks.firstIndex { $0.id == result.id }
        case .files:
            target = .shelf
            row = store.files.firstIndex { $0.id == result.id }
        case .groups:
            guard let group = store.groups.entries.first(where: { $0.id == result.id }) else { search.refresh(); return }
            show(.shelf)
            holdSearchResult()
            restore(group)
            return
        case .shots:
            target = .screenshots
            row = store.clipboard.screenshots.firstIndex { $0.id == result.id }
        case .all: return
        }
        guard let row else { search.refresh(); return }
        show(target)
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        table.scrollRowToVisible(row)
        holdSearchResult()
    }

    private func holdSearchResult() {
        // A keyboard invocation may start with the cursor far from the notch.
        // Keep the located row available until the user arrives or leaves focus.
        if let window, !window.frame.contains(NSEvent.mouseLocation) {
            holdingResult = true
            window.makeKey()
            window.makeFirstResponder(table)
        } else { endFocus() }
    }
}

/// References only. A brief return must never keep a screenshot, clipboard
/// payload, chat title, row view or camera session alive.
struct PageReturn {
    enum Row: Equatable { case local(UUID), external(String) }
    let page: Page
    let expires: TimeInterval
    let top: Row?
    let offset: CGFloat
    let selection: Set<UUID>

    func available(at time: TimeInterval, store: Store) -> Bool {
        guard time < expires, page != .mirror else { return false }
        if page == .agenda && !store.agenda.enabled { return false }
        let tab: Page = page.isHistory ? .shelf : page
        return !store.appearance.hidden.contains { $0.page == tab }
    }
}

extension Dashboard {
    private func rowKey(at index: Int) -> PageReturn.Row? {
        switch page {
        case .todos: return .local(displayedTask(at: index).id)
        case .shelf: return .local(store.files[index].id)
        case .clipboard: return .local(store.clipboard.items[index].id)
        case .screenshots: return .local(store.clipboard.screenshots[index].id)
        case .agenda: return .external(store.agenda.entries[index].key)
        case .codex: return .external(chats[index].id)
        case .devices: return .external(store.bluetooth.devices[index].name)
        case .mirror, .timer: return nil
        }
    }

    func returnPoint(now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> PageReturn? {
        guard page != .mirror, search == nil, !editingAgenda, !empty.dropping else { return nil }
        let count = scroll.isHidden ? 0 : min(table.numberOfRows, numberOfRows(in: table))
        let y = max(0, scroll.contentView.bounds.minY)
        let row = table.row(at: CGPoint(x: 1, y: y + 0.01))
        let hasAnchor = (0..<count).contains(row)
        var selection = Set<UUID>()
        for index in table.selectedRowIndexes where index < count {
            if case let .local(id) = rowKey(at: index) { selection.insert(id) }
        }
        return PageReturn(page: page, expires: now + 3, top: hasAnchor ? rowKey(at: row) : nil,
                          offset: hasAnchor ? y - table.rect(ofRow: row).minY : 0, selection: selection)
    }

    func restorePosition(_ point: PageReturn) {
        deferredPosition = nil
        guard page == point.page, point.top != nil || !point.selection.isEmpty else { return }
        if scroll.isHidden {
            if page == .codex || page == .devices || page == .agenda { deferredPosition = point }
            return
        }
        var selected = IndexSet()
        var top: Int?
        for index in 0..<min(table.numberOfRows, numberOfRows(in: table)) {
            let key = rowKey(at: index)
            if top == nil && key == point.top { top = index }
            if case let .local(id) = key, point.selection.contains(id) { selected.insert(index) }
            if top != nil && selected.count == point.selection.count { break }
        }
        if !selected.isEmpty { table.selectRowIndexes(selected, byExtendingSelection: false) }
        if let top {
            let clip = scroll.contentView
            let y = table.rect(ofRow: top).minY + point.offset
            clip.scroll(to: CGPoint(x: 0, y: min(max(0, y), max(0, table.frame.height - clip.bounds.height))))
            scroll.reflectScrolledClipView(clip)
        }
    }
}
