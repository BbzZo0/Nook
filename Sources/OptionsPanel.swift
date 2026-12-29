import AppKit

/// Only installed while Settings is open. The island still owns all state
/// and permission prompts, including those belonging to another display.
final class OptionsPanel: Canvas {
    enum Section: Int, CaseIterable {
        case music, lyrics, shelf, sync
        var title: String { ["音乐", "歌词", "暂存", "同步"][rawValue] }
    }

    // Preserve native single-selection behavior and keyboard navigation.
    private final class Picker: NSSegmentedControl {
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

    // Nonactivating panels dim both states of NSSwitch. Keep a native switch
    // cell for input and accessibility with a track that stays legible.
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

    private weak var owner: Dashboard?
    private let categories = Picker(labels: Section.allCases.map(\.title),
        trackingMode: .selectOne, target: nil, action: nil)
    let close = ActionButton("关闭设置", "xmark", 11, .quietInk)
    private let rows = Canvas(frame: .zero)
    private(set) var section = Section.music
    private(set) var showingSources = false
    private(set) var timing: LyricTimingView?
    private var song = Track()
    private var lines = [CGFloat]()
    private var nextY: CGFloat = 0
    private var canTime: Bool { owner?.lyric.hasSheet == true && owner?.store.lyrics.enabled == true }
    var bodyHeight: CGFloat { frame.maxY + 18 }

    init(owner: Dashboard) {
        self.owner = owner
        super.init(frame: CGRect(x: 20, y: 124, width: owner.bounds.width - 40, height: 0))
        categories.target = self
        categories.action = #selector(switchSection)
        categories.segmentStyle = .capsule
        categories.segmentDistribution = .fillEqually
        categories.setAccessibilityLabel("设置分类")
        categories.frame = CGRect(x: 0, y: 0, width: bounds.width - 40, height: 28)
        close.frame = CGRect(x: bounds.width - 28, y: 0, width: 28, height: 28)
        close.onPress = { [weak owner] in owner?.closeOptions() }
        addSubview(categories)
        addSubview(close)
        addSubview(rows)
        select(.music)
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func switchSection() {
        if let selection = Section(rawValue: categories.selectedSegment) { select(selection) }
    }

    func select(_ selection: Section) {
        section = selection
        showingSources = false
        categories.selectedSegment = selection.rawValue
        rebuild()
    }

    func lyricsChanged() {
        guard section == .lyrics, !showingSources, let owner else { return }
        let track = owner.media.track
        if track.title != song.title || track.subtitle != song.subtitle || canTime != (timing != nil) { rebuild() }
    }

    func agendaChanged() {
        if section == .sync { rebuild() }
    }

    private func rebuild() {
        guard let owner, let island = owner.island else { return }
        rows.subviews.forEach { $0.removeFromSuperview() }
        lines.removeAll(keepingCapacity: true)
        nextY = 0
        timing = nil
        let store = owner.store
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
            toggle("实时音柱", "waveform", detail: "收起时跟随播放器的声音变化", on: island.media.rhythmEnabled) {
                $0.media.rhythmEnabled = $1
            }
            command("系统音频权限", "lock.shield", verb: "查看…") { $0.audioSettings() }
        case .lyrics:
            if showingSources { sources(store.lyrics) } else { lyrics(owner) }
        case .shelf:
            toggle("拖出成功后移除暂存", "tray.and.arrow.up", detail: "仅移除暂存记录，原文件保留", on: store.removeAfterDrop) {
                $0.store.removeAfterDrop = $1
            }
            toggle("复制图片时短暂预览", "photo", detail: "在鼠标所在的屏幕预览 2 秒", on: store.clipboard.showPreview) {
                $0.store.clipboard.showPreview = $1
            }
            if store.windows.hasPins {
                command("屏幕贴图", "rectangle.on.rectangle", verb: "全部关闭") { [weak self] island in
                    island.store.windows.closePins()
                    self?.rebuild()
                }
            }
            command("文件暂存", "tray", verb: "清空", enabled: !store.files.isEmpty) { [weak self] island in
                island.store.emptyShelf()
                self?.rebuild()
            }
        case .sync:
            if let reminders = store.reminders {
                toggle("同步待办到提醒事项", "checklist", detail: "新待办会出现在系统「今天」里", on: reminders.enabled) { [weak self] island, on in
                    island.store.reminders?.enabled = on
                    self?.rebuild()
                }
                command("提醒事项", "arrow.triangle.2.circlepath", verb: "立即同步", enabled: reminders.enabled) {
                    $0.store.reminders?.run(explicit: true)
                }
            }
            let agenda = store.agenda
            let note = agenda.state == .denied ? "请在系统设置中允许日历访问" : "读取今日日程，并在会前提醒"
            toggle("日历与会前提醒", "calendar", detail: note, on: agenda.enabled) { island, on in
                if on { island.store.agenda.open() } else { island.store.agenda.disable() }
            }
        }
        rows.frame = CGRect(x: 0, y: 38, width: bounds.width, height: nextY)
        frame.size.height = rows.frame.maxY
        needsDisplay = true
        if superview != nil { owner.fitLyrics() }
    }

    @objc private func selectMode(_ mode: NSSegmentedControl) {
        UserDefaults.standard.set(mode.selectedSegment == 1, forKey: Media.keyMode)
    }

    private func lyrics(_ board: Dashboard) {
        let library = board.store.lyrics
        song = board.media.track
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
        let exists = song != Track() && FileManager.default.fileExists(atPath: library.file(song).path)
        command("本曲 LRC 文件", "doc.badge.plus", verb: exists ? "替换…" : "导入…", enabled: song != Track()) { island in
            island.chooseLyrics(island.media.track)
        }
        if exists {
            command("本地歌词副本", "trash", verb: "移除") { island in island.setLyrics(island.media.track, nil) }
        }
    }

    private func sources(_ library: LyricLibrary) {
        command("返回歌词设置", "chevron.left") { [weak self] _ in self?.select(.lyrics) }
        for player in LyricPlayer.allCases {
            toggle(player.name, player == .browser ? "globe" : "music.note", on: library.allows(player)) { [weak self] island, on in
                if on { island.allowLyrics(player) } else { island.store.lyrics.allow(player, false) }
                self?.rebuild()
            }
            if player == .apple && library.allows(.apple) {
                toggle("本机缺词时使用 LRCLIB", "text.badge.plus", on: library.appleFallback) { [weak self] island, on in
                    if on { island.allowLyrics(.apple, fallback: true) } else { island.store.lyrics.appleFallback = false }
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
        let line = slot(detail == nil ? 40 : 54)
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
                        change: @escaping (Island, Bool) -> Void) {
        let line = makeRow(name, icon, detail: detail)
        let control = Toggle(name: name, on: on)
        control.frame.origin = CGPoint(x: bounds.width - control.frame.width - 7,
                                       y: round(line.midY - control.frame.height / 2))
        control.change = { [weak island = owner?.island] value in
            if let island { change(island, value) }
        }
        rows.addSubview(control)
    }

    private func command(_ title: String, _ icon: String, disclosure: Bool = false, verb: String? = nil, enabled: Bool = true,
                         action: @escaping (Island) -> Void) {
        let button = Command(title, icon: icon, disclosure: disclosure, verb: verb, enabled: enabled)
        button.frame = slot(40)
        button.onPress = { [weak island = owner?.island] in
            if let island, enabled { action(island) }
        }
        rows.addSubview(button)
    }

    override func draw(_ dirtyRect: NSRect) {
        EntryBox.drawPane(in: rows.frame)
        let pixel = 1 / (window?.backingScaleFactor ?? 1)
        NSColor.ink(0xFFFFFF, 0.09).setFill()
        for y in lines { CGRect(x: 39, y: rows.frame.minY + y, width: bounds.width - 54, height: pixel).fill() }
    }
}
