import AppKit
import QuartzCore

/// Secondary tabs live inside the tray and leave the compact panel untouched.
final class ShelfBar: Canvas {
    final class Choice: ActionButton {
        private let caption: String
        init(_ text: String) {
            caption = text
            super.init(text, "tray", 12)
            image = nil
        }
        required init?(coder: NSCoder) { fatalError() }
        override func draw(_ dirtyRect: NSRect) {
            super.draw(dirtyRect)
            let word = NSAttributedString(string: caption, attributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: .medium),
                .foregroundColor: state == .on ? NSColor.mainInk : NSColor.quietInk])
            let size = word.size()
            word.draw(at: CGPoint(x: round(bounds.midX-size.width/2), y: round(bounds.midY-size.height/2)))
        }
    }
    let groups = ActionButton("文件工作组", "folder", 14, .quietInk)
    private let selection = CALayer()
    let files = Choice("文件")
    let shots = Choice("截图")
    let clips = Choice("剪贴板")
    let refresh = ActionButton("重新读取 Mac 剪贴板中的文字，包含已接力的内容", "arrow.clockwise", 13, .quietInk)
    let pause = ActionButton("暂停记录", "pause.fill", 11, .quietInk)
    let clear = ActionButton("清空剪贴板历史", "trash", 13, .quietInk)
    private let caption = label("", 11, .quietInk)

    init(owner: Dashboard) {
        super.init(frame: CGRect(x: 20, y: 123, width: owner.bounds.width-40, height: 30))
        files.frame = CGRect(x: 2, y: 2, width: 60, height: 26)
        shots.frame = files.frame.offsetBy(dx: 62, dy: 0)
        clips.frame = shots.frame.offsetBy(dx: 62, dy: 0)
        wantsLayer = true
        selection.frame = files.frame
        selection.cornerRadius = files.frame.height / 2
        selection.backgroundColor = NSColor.ink(0xFFFFFF, 0.11).cgColor
        layer?.addSublayer(selection)
        shots.toolTip = "智能截图暂存"
        clear.frame = CGRect(x: bounds.width-30, y: 0, width: 30, height: 30)
        groups.frame = clear.frame
        groups.onPress = { [weak self, weak owner] in
            guard let self, let owner else { return }
            owner.island?.showAnchoredMenu(owner.groupMenu(), anchor: self.groups)
        }
        pause.frame = clear.frame.offsetBy(dx: -32, dy: 0)
        refresh.frame = pause.frame.offsetBy(dx: -32, dy: 0)
        caption.frame = CGRect(x: 194, y: 7, width: bounds.width-264, height: 16)
        caption.alignment = .right
        files.onPress = { [weak owner] in owner?.selectTab(.shelf) }
        shots.onPress = { [weak owner] in owner?.selectTab(.screenshots) }
        clips.onPress = { [weak owner] in owner?.selectTab(.clipboard) }
        pause.onPress = { [weak owner] in owner?.store.clipboard.toggle() }
        refresh.onPress = { [weak owner] in
            guard let owner, owner.page == .clipboard else { return }
            owner.store.clipboard.poll { [weak owner] message in
                if owner?.page == .clipboard { owner?.notice(message) }
            }
        }
        clear.onPress = { [weak owner] in
            guard let owner, owner.page.isHistory else { return }
            owner.store.clipboard.clear(screenshots: owner.page == .screenshots)
        }
        [files, shots, clips, refresh, pause, clear, groups, caption].forEach(addSubview)
    }
    required init?(coder: NSCoder) { fatalError() }

    func update(_ history: ClipboardHistory, files count: Int, page: Page, busy: Bool = false,
                timing: Double = 1, animated: Bool = false) {
        let active = page == .screenshots ? shots : (page == .clipboard ? clips : files)
        PagePicker.slide(selection, to: active.frame.midX, timing: timing, animated: animated)
        for (button, target) in [(files, Page.shelf), (shots, .screenshots), (clips, .clipboard)] {
            let state: NSControl.StateValue = target == page ? .on : .off
            if button.state != state { button.state = state }
            button.setAccessibilitySelected(target == page)
        }
        let images = page == .screenshots
        let total = images ? history.screenshots.count : history.items.count
        pause.isHidden = !page.isHistory
        refresh.isHidden = page != .clipboard || !history.recording || history.blocked
        groups.isHidden = page != .shelf
        clear.isHidden = !page.isHistory
        clear.isEnabled = total > 0
        let clearHint = images ? "清空截图暂存" : "清空剪贴板历史"
        clear.toolTip = clearHint
        clear.setAccessibilityLabel(clearHint)
        clear.alphaValue = clear.isEnabled ? 1 : 0.4
        pause.image = symbol(history.recording ? "pause.fill" : "play.fill", 11, .quietInk)
        let hint = history.recording ? "暂停记录图片和文字" : "继续记录图片和文字"
        pause.toolTip = hint
        pause.setAccessibilityLabel(hint)
        caption.frame.size.width = bounds.width - (refresh.isHidden ? (page.isHistory ? 264 : 234) : 296)
        if page == .shelf && busy { caption.stringValue = "正在处理…" }
        else if !page.isHistory { caption.stringValue = count == 0 ? "" : "\(count) 个文件" }
        else if !history.recording { caption.stringValue = "已暂停" }
        else if history.blocked { caption.stringValue = "等待授权" }
        else { caption.stringValue = images ? "最近 \(total) 张" : "\(total) 条" }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.ink(0xFFFFFF, 0.055).setFill()
        NSBezierPath(roundedRect: CGRect(x: 0, y: 0, width: 188, height: 30), xRadius: 15, yRadius: 15).fill()
    }
}

/// Table reuse must not retain an original image or a sensitive string after clearing.
final class ClipRow: NSTableCellView {
    let copyButton = RowButton("复制到剪贴板", "doc.on.doc", 12, .quietInk)
    let remove = RowButton("从剪贴板历史移除", "xmark", 10, .quietInk)
    private let icon = NSImageView()
    private let text = label("", 13, .mainInk)
    private var hovered = false { didSet { needsDisplay = true } }
    private var tracking: NSTrackingArea?
    private var pressed = false

    init(width: CGFloat) {
        super.init(frame: CGRect(x: 0, y: 0, width: width, height: 36))
        identifier = .init("clip")
        [icon, text, copyButton, remove].forEach(addSubview)
        copyButton.toolTip = "复制到剪贴板"
        remove.toolTip = "移除此条记录"
    }

    func clearPreview() {
        text.stringValue = ""
        hovered = false
        pressed = false
        copyButton.resetAction()
        remove.resetAction()
    }

    func configure(_ clip: Clip, owner: Dashboard) {
        text.stringValue = clip.preview
        if clip.fromContinuity { icon.image = symbol("macbook.and.iphone", 14, .quietInk) }
        else if case .link = clip.value { icon.image = symbol("link", 14, .quietInk) }
        else { icon.image = symbol("text.alignleft", 13, .quietInk) }
        let id = clip.id
        copyButton.onPress = { [weak owner] in
            guard let owner else { return }
            let success = owner.store.clipboard.copy(id)
            owner.notice(success ? "已复制" : "复制失败")
        }
        remove.onPress = { [weak owner] in owner?.store.clipboard.remove(id) }
        toolTip = clip.fromContinuity ? "通用剪贴板 · 点击复制" : "点击复制"
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        icon.frame = CGRect(x: 6, y: 6, width: 24, height: 24)
        text.frame = CGRect(x: 39, y: 9, width: bounds.width-110, height: 18)
        remove.frame = CGRect(x: bounds.width-34, y: 4, width: 28, height: 28)
        copyButton.frame = remove.frame.offsetBy(dx: -30, dy: 0)
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return hit is RowButton ? hit : self
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(visibleRect, cursor: .pointingHand) }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard tracking == nil else { return }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        tracking = area
        addTrackingArea(area)
    }
    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }
    override func mouseDown(with event: NSEvent) { pressed = true }
    override func mouseUp(with event: NSEvent) {
        defer { pressed = false }
        if pressed, bounds.contains(convert(event.locationInWindow, from: nil)) { copyButton.onPress?() }
    }
    override func draw(_ dirtyRect: NSRect) {
        guard hovered else { return }
        NSColor.ink(0xFFFFFF, 0.075).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 10, yRadius: 10).fill()
    }
}
