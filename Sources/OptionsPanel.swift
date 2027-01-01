import AppKit

/// Functional pages have no dependency on an expanded dashboard or a display.
final class OptionsPanel: Canvas, FavoriteHost, LyricDialogHost {
    // Preserve native single-selection behavior and keyboard navigation.
    final class Picker: NSSegmentedControl {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func draw(_ dirtyRect: NSRect) {
            let r = bounds.height / 2
            NSColor.ink(0xffffff, 0.066).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: r, yRadius: r).fill()
            let width = bounds.width / CGFloat(segmentCount)
            for index in 0..<segmentCount {
                let current = selectedSegment == index
                let area = CGRect(x: width * CGFloat(index), y: 0, width: width, height: bounds.height)
                if current {
                    let pane = NSBezierPath(roundedRect: area.insetBy(dx: 1.5, dy: 1.5), xRadius: r-1.5, yRadius: r-1.5)
                    NSGradient(colors: [.ink(0xffffff, 0.22), .ink(0xffffff, 0.12)])?.draw(in: pane, angle: 90)
                    NSColor.ink(0xffffff, 0.12).setStroke()
                    pane.lineWidth = 0.5
                    pane.stroke()
                }
                let title = NSAttributedString(string: label(forSegment: index) ?? "", attributes: [
                    .font: NSFont.systemFont(ofSize: controlSize == .small ? 11.5 : 12.5, weight: current ? .semibold : .regular),
                    .foregroundColor: current ? NSColor.mainInk : NSColor.quietInk
                ])
                let size = title.size()
                title.draw(at: CGPoint(x: round(area.midX-size.width/2), y: round(area.midY-size.height/2)))
            }
        }
    }

    // Keep the native switch cell for input and accessibility.
    private final class Toggle: NSButton {
        private let track = CALayer()
        private let knob = CALayer()
        var change: ((Bool) -> Void)?
        init(name: String, on: Bool) {
            super.init(frame: CGRect(x: 0, y: 0, width: 48, height: 34))
            setButtonType(.switch)
            isBordered = false
            title = ""
            setAccessibilityLabel(name)
            state = on ? .on : .off
            wantsLayer = true
            track.frame = CGRect(x: 7, y: 7, width: 34, height: 20)
            track.cornerRadius = 10
            knob.bounds.size = CGSize(width: 16, height: 16)
            knob.cornerRadius = 8
            knob.backgroundColor = NSColor.white.cgColor
            track.addSublayer(knob)
            layer?.addSublayer(track)
            target = self
            action = #selector(apply)
            update(animated: false)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func draw(_ dirtyRect: NSRect) {}
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
        @objc func apply() {
            update(animated: window?.isVisible == true && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            change?(state == .on)
        }
        private func update(animated: Bool) {
            CATransaction.begin()
            CATransaction.setDisableActions(!animated)
            CATransaction.setAnimationDuration(0.16)
            track.backgroundColor = (state == .on ? NSColor.ink(0x38C87D) : .ink(0xFFFFFF, 0.2)).cgColor
            knob.position = CGPoint(x: state == .on ? 24 : 10, y: 10)
            CATransaction.commit()
        }
    }

    private final class Command: ActionButton {
        private let word: NSAttributedString
        private let arrow: NSImage?
        private let verb: NSAttributedString?
        init(_ title: String, icon: String, disclosure: Bool, verb: String?, enabled: Bool) {
            word = NSAttributedString(string: title, attributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.mainInk
            ])
            arrow = disclosure ? symbol("chevron.right", 10, .quietInk) : nil
            self.verb = verb.map { NSAttributedString(string: $0, attributes: [
                .font: NSFont.systemFont(ofSize: 11.5, weight: .medium), .foregroundColor: NSColor.mainInk
            ]) }
            super.init([title, verb].compactMap { $0 }.joined(separator: "，"), icon, 13, .quietInk)
            isEnabled = enabled
            alphaValue = enabled ? 1 : 0.4
            highlightInset = CGSize(width: 4, height: 3)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func drawIcon(in rect: CGRect, opacity: CGFloat) {
            super.drawIcon(in: rect.offsetBy(dx: 21 - bounds.midX, dy: 0), opacity: opacity)
            word.draw(at: .init(x: 39, y: round(bounds.midY - word.size().height / 2)))
            if let verb {
                let size = verb.size()
                let width = max(50, ceil(size.width) + 20)
                let rect = CGRect(x: bounds.width - 14 - width, y: bounds.midY - 11, width: width, height: 22)
                NSColor.ink(0xffffff, 0.105).setFill()
                NSBezierPath(roundedRect: rect, xRadius: 11, yRadius: 11).fill()
                verb.draw(at: .init(x: round(rect.midX - size.width / 2), y: round(rect.midY - size.height / 2)))
            }
            if let arrow {
                arrow.draw(at: .init(x: bounds.width - 26, y: round(bounds.midY - arrow.size.height / 2)),
                           from: .zero, operation: .sourceOver, fraction: opacity)
            }
        }
    }

    let store: Store
    let media: Media
    let section: PreferencePage
    private let rows = Canvas(frame: .zero)
    private(set) var showingSources = false
    private(set) var timing: LyricTimingView?
    var onMessage: ((String) -> Void)?
    private var song = Track()
    private var lines = [CGFloat]()
    private var nextY: CGFloat = 0
    private weak var favoriteButton: ActionButton?
    private var canTime: Bool { store.lyrics.canAdjust(media.track) }
    private let art = ArtworkView(frame: .init(x: 15, y: 13, width: 42, height: 42))

    init(store: Store, media: Media, page: PreferencePage) {
        self.store = store
        self.media = media
        self.section = page
        super.init(frame: CGRect(x: 188, y: 76, width: 434, height: 0))
        addSubview(rows)
        let center = NotificationCenter.default
        switch page {
        case .lyrics, .music:
            center.addObserver(self, selector: #selector(mediaChanged), name: Media.didChange, object: media)
            if page == .lyrics {
                center.addObserver(self, selector: #selector(lyricsChanged), name: LyricLibrary.changed, object: store.lyrics)
            }
        case .shelf:
            center.addObserver(self, selector: #selector(rebuild), name: Store.didChange, object: store)
        case .sync:
            center.addObserver(self, selector: #selector(rebuild), name: Agenda.changed, object: store.agenda)
            if let reminders = store.reminders {
                center.addObserver(self, selector: #selector(synced(_:)), name: ReminderSync.status, object: reminders)
            }
        default: break
        }
        rebuild()
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { NotificationCenter.default.removeObserver(self) }

    @objc private func synced(_ notification: Notification) {
        if let message = notification.userInfo?["message"] as? String { onMessage?(message) }
    }
    private struct LyricState: Equatable {
        let enabled, bilingual, canTime, hasLocalFile: Bool
    }
    private var lyricState: LyricState?
    private var currentLyricState: LyricState {
        let library = store.lyrics
        return LyricState(enabled: library.enabled, bilingual: library.bilingual, canTime: canTime,
            hasLocalFile: media.hasSongTitle && FileManager.default.fileExists(atPath: library.file(media.track).path))
    }
    @objc private func lyricsChanged() {
        // Keep the calibration buttons under the pointer on repeated clicks.
        if !showingSources && lyricState != currentLyricState { rebuild() }
    }
    @objc private func mediaChanged() {
        guard !showingSources else { return }
        if song.title != media.track.title || song.subtitle != media.track.subtitle ||
            (art.image == nil) != (media.artwork == nil) { rebuild() }
        else { art.update(media) }
    }

    var canShowFavorites: Bool { window?.isVisible == true && favoriteButton != nil }
    func presentFavoriteMenu(_ menu: NSMenu) {
        guard let button = favoriteButton else { return }
        menu.popUp(positioning: nil, at: .init(x: button.bounds.maxX - 110, y: button.bounds.height), in: button)
    }
    func showFavoriteResult(_ message: String, heart: Bool) {
        onMessage?(message)
        if heart { art.showHeart() }
    }
    func withLyricPanel(_ action: () -> NSApplication.ModalResponse) -> NSApplication.ModalResponse { action() }
    func showLyricResult(_ message: String) { onMessage?(message) }
    func back() { showingSources = false; rebuild() }

    @objc private func rebuild() {
        rows.subviews.forEach { $0.removeFromSuperview() }
        lines.removeAll(keepingCapacity: true)
        nextY = 0
        timing = nil
        if (section == .music || section == .lyrics) && !showingSources {
            song = media.track
            _ = slot(68)
            art.update(media)
            if media.artwork != nil { rows.addSubview(art) }
            else {
                let note = NSImageView(frame: art.frame)
                note.image = symbol("music.note", 22, .quietInk)
                rows.addSubview(note)
            }
            let name = label(media.hasSongTitle ? song.title : "暂无播放", 14, .mainInk, .semibold)
            let artist = label(media.hasSongTitle ? song.subtitle : "播放音乐后会显示当前曲目", 12, .quietInk)
            name.frame = .init(x: 70, y: 15, width: 345, height: 20)
            artist.frame = .init(x: 70, y: 36, width: 345, height: 17)
            rows.addSubview(name)
            rows.addSubview(artist)
        }
        switch section {
        case .music:
            let line = makeRow("播放控制方式", "playpause", detail: "切歌无响应时可选媒体键")
            let mode = Picker(labels: ["自动", "媒体键"], trackingMode: .selectOne,
                              target: self, action: #selector(selectMode))
            mode.setAccessibilityLabel("播放控制方式")
            mode.controlSize = .small
            mode.segmentStyle = .capsule
            mode.segmentDistribution = .fillEqually
            mode.selectedSegment = UserDefaults.standard.bool(forKey: Media.keyMode) ? 1 : 0
            mode.frame = CGRect(x: bounds.width - 133, y: line.midY - 12, width: 120, height: 24)
            rows.addSubview(mode)
            toggle("实时音柱", "waveform", detail: "收起时跟随播放器的声音变化", on: media.rhythmEnabled) {
                $0.media.rhythmEnabled = $1
            }
            favoriteButton = command("音乐收藏", "heart", disclosure: true) { pane in
                let menu = NSMenu()
                pane.addFavoriteItems(to: menu)
                pane.presentFavoriteMenu(menu)
            }
            command("系统音频权限", "lock.shield", verb: "查看…") { _ in
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                    NSWorkspace.shared.open(url)
                }
            }
        case .lyrics:
            if showingSources { sources(store.lyrics) } else { lyrics() }
        case .shelf:
            toggle("拖出成功后移除暂存", "tray.and.arrow.up", detail: "仅移除暂存记录，原文件保留", on: store.removeAfterDrop) {
                $0.store.removeAfterDrop = $1
            }
            toggle("复制图片时短暂预览", "photo", detail: "在鼠标所在的屏幕预览 2 秒", on: store.clipboard.showPreview) {
                $0.store.clipboard.showPreview = $1
            }
            toggle("反向文件暂存", "tray.and.arrow.down", detail: "自动收取「\(store.incoming.name)」中的新项目",
                   on: store.incoming.enabled) { pane, on in
                pane.store.incoming.enabled = on
            }
            let folder = command("监听文件夹", "folder", verb: "选择…") { pane in pane.chooseIncomingFolder() }
            folder.toolTip = store.incoming.url.path
            if store.windows.hasPins {
                command("屏幕贴图", "rectangle.on.rectangle", verb: "全部关闭") { [weak self] pane in
                    pane.store.windows.closePins()
                    self?.rebuild()
                }
            }
            command("文件暂存", "tray", verb: "清空", enabled: !store.files.isEmpty) { [weak self] pane in
                pane.store.emptyShelf()
                self?.rebuild()
            }
        case .sync:
            if let reminders = store.reminders {
                toggle("同步待办到提醒事项", "checklist", detail: "新待办会出现在系统「今天」里", on: reminders.enabled) { [weak self] pane, on in
                    pane.store.reminders?.enabled = on
                    self?.rebuild()
                }
                command("提醒事项", "arrow.triangle.2.circlepath", verb: "立即同步", enabled: reminders.enabled) {
                    $0.store.reminders?.run(explicit: true)
                }
            }
            let agenda = store.agenda
            let note = agenda.state == .denied ? "请在系统设置中允许日历访问" : "读取今日日程，并在会前提醒"
            toggle("日历与会前提醒", "calendar", detail: note, on: agenda.enabled) { pane, on in
                if on { pane.store.agenda.open() } else { pane.store.agenda.disable() }
            }
        case .look, .toolbar, .notifications: return
        }
        rows.frame = CGRect(x: 0, y: 0, width: bounds.width, height: nextY)
        frame.size.height = rows.frame.maxY
        needsDisplay = true
    }

    private func chooseIncomingFolder() {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.title = "选择自动暂存的文件夹"
        panel.prompt = "选择并开启"
        panel.message = "只收取该文件夹顶层的新项目，不导入已有文件。"
        panel.directoryURL = store.incoming.url
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            let folder = url.standardizedFileURL.resolvingSymlinksInPath()
            guard folder.path != "/" else { self.onMessage?("请选择具体的文件夹"); return }
            var incoming = self.store.incoming
            incoming.url = folder
            incoming.enabled = true
            self.store.incoming = incoming
        }
    }

    @objc private func selectMode(_ mode: NSSegmentedControl) {
        media.selectMediaKeys(mode.selectedSegment == 1)
    }

    private func lyrics() {
        lyricState = currentLyricState
        let library = store.lyrics
        toggle("显示实时歌词", "text.quote", on: library.enabled) { $0.store.lyrics.enabled = $1 }
        toggle("显示双语歌词", "captions.bubble", on: library.bilingual) { $0.store.lyrics.bilingual = $1 }
        command("歌词来源", "music.note.list", disclosure: true) { [weak self] _ in
            self?.showingSources = true
            self?.rebuild()
        }
        if canTime {
            let view = LyricTimingView(library: library, song: song)
            view.frame.origin = CGPoint(x: round((bounds.width - view.frame.width) / 2), y: slot(view.frame.height).minY)
            rows.addSubview(view)
            timing = view
        }
        let exists = lyricState?.hasLocalFile == true
        command("本曲 LRC 文件", "doc.badge.plus", verb: exists ? "替换…" : "导入…", enabled: media.hasSongTitle) { pane in
            pane.chooseLyrics(pane.media.track)
        }
        if exists {
            command("本地歌词副本", "trash", verb: "移除") { pane in pane.setLyrics(pane.media.track, nil) }
        }
    }

    private func sources(_ library: LyricLibrary) {
        command("返回歌词设置", "chevron.left") { [weak self] _ in self?.back() }
        for player in LyricPlayer.allCases {
            toggle(player.name, player == .browser ? "globe" : "music.note", on: library.allows(player)) { [weak self] pane, on in
                if on { pane.allowLyrics(player) } else { pane.store.lyrics.allow(player, false) }
                self?.rebuild()
            }
            if player == .apple && library.allows(.apple) {
                toggle("本机缺词时使用 LRCLIB", "text.badge.plus", on: library.appleFallback) { [weak self] pane, on in
                    if on { pane.allowLyrics(.apple, fallback: true) } else { pane.store.lyrics.appleFallback = false }
                    self?.rebuild()
                }
            }
        }
    }

    private func slot(_ height: CGFloat) -> CGRect {
        if nextY > 0 { lines.append(nextY) }
        defer { nextY += height }
        return CGRect(x: 0, y: nextY, width: bounds.width, height: height)
    }

    private func makeRow(_ title: String, _ icon: String, detail: String?) -> CGRect {
        let line = slot(showingSources ? 43 : (detail != nil ? 61 : (section == .lyrics ? 43 : 52)))
        let glyph = NSImageView(frame: CGRect(x: 12, y: line.midY - 9, width: 18, height: 18))
        glyph.image = symbol(icon, 13, .quietInk)
        glyph.imageScaling = .scaleProportionallyDown
        rows.addSubview(glyph)
        let name = label(title, 13, .mainInk, .medium)
        name.frame = CGRect(x: 37, y: line.midY - (detail == nil ? 9 : 17), width: 222, height: 18)
        rows.addSubview(name)
        if let detail {
            let subtitle = label(detail, 11, .quietInk)
            subtitle.frame = CGRect(x: 37, y: line.midY + 1, width: 220, height: 16)
            rows.addSubview(subtitle)
        }
        return line
    }

    private func toggle(_ name: String, _ icon: String, detail: String? = nil, on: Bool,
                        change: @escaping (OptionsPanel, Bool) -> Void) {
        let line = makeRow(name, icon, detail: detail)
        let control = Toggle(name: name, on: on)
        control.frame.origin = CGPoint(x: bounds.width - control.frame.width - 7,
                                       y: round(line.midY - control.frame.height / 2))
        control.change = { [weak self] value in
            if let self { change(self, value) }
        }
        rows.addSubview(control)
    }

    @discardableResult
    private func command(_ title: String, _ icon: String, disclosure: Bool = false, verb: String? = nil, enabled: Bool = true,
                         action: @escaping (OptionsPanel) -> Void) -> ActionButton {
        let button = Command(title, icon: icon, disclosure: disclosure, verb: verb, enabled: enabled)
        button.frame = slot(section == .lyrics ? 43 : 52)
        button.onPress = { [weak self] in
            if let self, enabled { action(self) }
        }
        rows.addSubview(button)
        return button
    }

    override func draw(_ dirtyRect: NSRect) {
        EntryBox.drawPane(in: rows.frame)
        let pixel = 1 / (window?.backingScaleFactor ?? 1)
        NSColor.ink(0xFFFFFF, 0.09).setFill()
        for y in lines { CGRect(x: 39, y: rows.frame.minY + y, width: bounds.width - 54, height: pixel).fill() }
    }
}
