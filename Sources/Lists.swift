import AppKit

enum Page {
    case todos, shelf, screenshots, clipboard, timer, codex, mirror, agenda, devices
    var isHistory: Bool { self == .screenshots || self == .clipboard }
    var isLocalList: Bool { self == .todos || self == .shelf || isHistory }
}

final class RowsTable: NSTableView {
    var showsDraggableImages = false
    var canPreview: Bool { (allowsMultipleSelection || showsDraggableImages) && !isHiddenOrHasHiddenAncestor }
    private var hoverArea: NSTrackingArea?
    private var claimedFocus = false

    func index(at windowPoint: CGPoint) -> Int? {
        let point = convert(windowPoint, from: nil)
        guard visibleRect.contains(point) else { return nil }
        let index = row(at: point)
        return index >= 0 && index < numberOfRows ? index : nil
    }

    // Only the visible shelf borrows key status. No global keyboard hook or permissions.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard hoverArea == nil else { return }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited,.activeAlways,.inVisibleRect],
                                  owner: self, userInfo: nil)
        hoverArea = area
        addTrackingArea(area)
    }
    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        guard canPreview, let panel = window as? IslandPanel, !panel.isKeyWindow,
              panel.island?.expanded == true, index(at: event.locationInWindow) != nil,
              NSEvent.pressedMouseButtons == 0 else { return }
        panel.makeKey()
        claimedFocus = panel.isKeyWindow
    }
    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        releaseHoverFocus()
    }
    func releaseHoverFocus() {
        defer { claimedFocus = false }
        if claimedFocus, window?.isKeyWindow == true, !(window?.firstResponder is NSTextView) {
            window?.resignKey()
        }
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() {
        super.resetCursorRects()
        if allowsMultipleSelection || showsDraggableImages { addCursorRect(visibleRect, cursor: .openHand) }
    }
}

/// A cell-less control keeps the two hit targets accessible while scrolling.
final class RowButton: NSControl {
    var image: NSImage? { didSet { needsDisplay = true } }
    var onPress: (() -> Void)?
    private var hovered = false { didSet { if hovered != oldValue { needsDisplay = true } } }
    private var down = false { didSet { if down != oldValue { needsDisplay = true } } }

    init(_ hint: String, _ name: String, _ size: CGFloat, _ color: NSColor = .mainInk) {
        super.init(frame: .zero)
        image = symbol(name, size, color, .semibold)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(hint)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard !trackingAreas.contains(where: { $0.owner === self }) else { return }
        addTrackingArea(.init(rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .activeAlways],
                              owner: self, userInfo: nil))
    }
    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }
    override func viewDidHide() {
        super.viewDidHide()
        hovered = false
        down = false
        layer?.removeAnimation(forKey: "press")
    }
    func resetAction() {
        down = false
        layer?.removeAnimation(forKey: "press")
        onPress = nil
    }
    override func mouseDown(with event: NSEvent) {
        down = true
        IslandMotion.press(self, down: true)
    }
    override func mouseUp(with event: NSEvent) {
        let activate = down && bounds.contains(convert(event.locationInWindow, from: nil))
        if down { IslandMotion.press(self, down: false) }
        down = false
        if activate { onPress?() }
    }
    override func accessibilityPerformPress() -> Bool { onPress?(); return true }
    override func draw(_ dirtyRect: NSRect) {
        guard let image else { return }
        if hovered || down {
            NSColor.ink(0xffffff, down ? 0.14 : 0.075).setFill()
            NSBezierPath(ovalIn: bounds.insetBy(dx: 2, dy: 2)).fill()
        }
        let rect = CGRect(x: round(bounds.midX-image.size.width/2), y: round(bounds.midY-image.size.height/2),
                          width: image.size.width, height: image.size.height)
        image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: down ? 0.5 : 1,
                   respectFlipped: true, hints: nil)
    }
}

final class ListRow: NSTableCellView {
    // A row is frequently detached and reused by NSTableView. Draw its immutable
    // title directly, avoiding repeated NSTextField glass-context observations.
    private var titleText = NSAttributedString(string: "") {
        didSet {
            needsDisplay = true
            setAccessibilityLabel(titleText.string)
        }
    }
    private static func paragraph(_ mode: NSLineBreakMode) -> NSParagraphStyle {
        let value = NSMutableParagraphStyle()
        value.lineBreakMode = mode
        return value
    }
    private static let fileStyle = paragraph(.byTruncatingMiddle)
    private static let taskStyle = paragraph(.byTruncatingTail)
    let toggle = RowButton("切换完成状态", "circle", 16)
    let start = RowButton("开始 25 分钟专注", "timer", 13, .quietInk)
    let stop = RowButton("结束本轮专注", "stop.fill", 10, .quietInk)
    private var time = ""
    private var focused = false
    private var taskMotion: CALayer?
    private var temporaryBacking = false
    let remove = RowButton("移除", "xmark", 10, .quietInk)
    let icon = NSImageView()

    init() {
        super.init(frame: .init(x: 0, y: 0, width: 360, height: 36))
        identifier = NSUserInterfaceItemIdentifier("row")
        [icon, toggle, start, stop, remove].forEach(addSubview)
        stop.toolTip = "结束本轮专注"
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        toggle.frame = .init(x: 0, y: 3, width: 30, height: 30)
        icon.frame = .init(x: 5, y: 8, width: 20, height: 20)
        remove.frame = .init(x: bounds.width-41, y: 5, width: 26, height: 26)
        stop.frame = remove.frame.offsetBy(dx: -27, dy: 0)
        start.frame = stop.frame.offsetBy(dx: focused ? -27 : 0, dy: 0)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let x: CGFloat = 36
        let h = ceil(titleText.size().height)
        let trailing: CGFloat = focused ? 151 : (start.isHidden ? 48 : 74)
        let box = CGRect(x: x, y: round((bounds.height-h)/2), width: max(0, bounds.width-x-trailing), height: h)
        titleText.draw(with: box, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        if focused {
            let stamp = NSAttributedString(string: time, attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
                .foregroundColor: NSColor.mainInk])
            stamp.draw(at: CGPoint(x: start.frame.minX-6-stamp.size().width, y: round((bounds.height-stamp.size().height)/2)))
        }
    }

    func tick(_ clock: FocusClock) {
        guard focused else { return }
        time = clock.readout
        needsDisplay = true
    }

    func clearTaskMotion() {
        guard let taskMotion else { return }
        taskMotion.removeFromSuperlayer()
        self.taskMotion = nil
        layer?.removeAnimation(forKey: "taskInk")
        if temporaryBacking {
            wantsLayer = false
            temporaryBacking = false
        }
    }

    func showTaskMotion(timing: Double, finished: @escaping () -> Void) {
        // AppKit normally draws table cells together. Back just the clicked
        // row while its marks are being drawn, then return it to the table.
        temporaryBacking = layer == nil && !wantsLayer
        if temporaryBacking { wantsLayer = true }
        guard let layer else {
            if temporaryBacking { wantsLayer = false; temporaryBacking = false }
            finished()
            return
        }
        layoutSubtreeIfNeeded()
        let marks = CALayer()
        taskMotion = marks
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock(finished)
        marks.frame = bounds
        layer.addSublayer(marks)
        func stroke(_ line: CGMutablePath, width: CGFloat, delay: Double, opacity: Float) {
            let shape = CAShapeLayer()
            shape.frame = marks.bounds
            shape.contentsScale = window?.backingScaleFactor ?? 2
            shape.fillColor = nil
            shape.lineCap = .round
            shape.lineJoin = .round
            shape.lineWidth = width
            shape.path = line
            shape.strokeColor = NSColor.mainInk.cgColor
            shape.opacity = opacity
            marks.addSublayer(shape)
            let draw = IslandMotion.change("strokeEnd", from: 0, to: 1)
            draw.duration = 0.17 * timing
            draw.beginTime = shape.convertTime(CACurrentMediaTime(), from: nil) + delay * timing
            draw.fillMode = .backwards
            draw.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            shape.add(draw, forKey: "draw")
        }
        let x = toggle.frame.midX, y = toggle.frame.midY
        let tick = CGMutablePath()
        let down: CGFloat = isFlipped ? 1 : -1
        tick.addLines(between: [.init(x: x - 3.5, y: y), .init(x: x - 1, y: y + 2.5 * down),
                                .init(x: x + 3.8, y: y - 3 * down)])
        stroke(tick, width: 1.65, delay: 0, opacity: 1)
        let strike = CGMutablePath()
        let width = min(titleText.size().width, max(0, bounds.width - 36 - (focused ? 151 : 74)))
        strike.addLines(between: [.init(x: 36, y: y), .init(x: 36 + width, y: y)])
        stroke(strike, width: 1, delay: 0.075, opacity: 0.8)
        let dim = IslandMotion.change("opacity", from: 1, to: 0.65)
        dim.duration = 0.245 * timing
        dim.timingFunction = CAMediaTimingFunction(name: .easeIn)
        layer.add(dim, forKey: "taskInk")
        CATransaction.commit()
    }

    // Rebinding an attached row must also cancel any unfinished press
    // on the previous item, before the new action is installed.
    private func prepareActions() {
        clearTaskMotion()
        toggle.resetAction()
        start.resetAction()
        stop.resetAction()
        remove.resetAction()
    }

    func configure(task: Todo, owner: Dashboard) {
        prepareActions()
        icon.isHidden = true
        icon.image = nil
        toggle.isHidden = false
        titleText = .init(string: task.title, attributes: [
            .paragraphStyle: Self.taskStyle,
            .font: NSFont.systemFont(ofSize: 14, weight: .regular),
            .foregroundColor: task.done ? NSColor.quietInk : NSColor.mainInk,
            .strikethroughStyle: task.done ? NSUnderlineStyle.single.rawValue : 0
        ])
        toggle.image = symbol(task.done ? "checkmark.circle" : "circle", 16,
                              task.done ? .mainInk : .quietInk, .regular)
        let id = task.id
        let clock = owner.store.focus
        focused = clock.task == id
        let hint = focused ? (clock.paused ? "继续专注" : "暂停专注") :
            (clock.active ? "切换到此待办，重新专注 \(clock.focusMinutes) 分钟" : "开始 \(clock.focusMinutes) 分钟专注")
        start.isHidden = task.done
        start.toolTip = hint
        start.setAccessibilityLabel(hint)
        start.image = symbol(focused ? (clock.paused ? "play.fill" : "pause.fill") : "timer",
                             focused ? 11 : 13, focused ? .mainInk : .quietInk)
        stop.isHidden = !focused
        start.onPress = { [weak owner] in
            guard let store = owner?.store, store.tasks.contains(where: { $0.id == id && !$0.done }) else { return }
            store.focus.toggle(id)
        }
        stop.onPress = { [weak clock] in if clock?.task == id { clock?.stop() } }
        tick(clock)
        toggle.onPress = { [weak owner] in owner?.toggleTask(id) }
        remove.onPress = { [weak owner] in owner?.deleteTask(id) }
        remove.toolTip = owner.store.reminders?.enabled == true
            ? "删除待办和对应的系统提醒" : "仅删除 Nook 待办"
        remove.setAccessibilityLabel(remove.toolTip)
        toolTip = task.title + "  ·  双击编辑"
        needsLayout = true
    }

    func configure(item: ShelfItem, owner: Dashboard) {
        prepareActions()
        focused = false
        start.isHidden = true
        stop.isHidden = true
        icon.isHidden = false
        toggle.isHidden = true
        let iconName = item.url.hasDirectoryPath ? "folder" : "doc"
        icon.image = symbol(item.automatic ? "tray.and.arrow.down" : iconName, 15, .quietInk, .regular)
        titleText = .init(string: item.name, attributes: [
            .paragraphStyle: Self.fileStyle,
            .font: NSFont.systemFont(ofSize: 13, weight: .regular), .foregroundColor: NSColor.mainInk])
        let id = item.id
        remove.onPress = { [weak owner] in owner?.store.removeFile(id) }
        remove.toolTip = "移出暂存，保留原文件"
        remove.setAccessibilityLabel(remove.toolTip)
        toolTip = item.url.path + (item.automatic ? "  ·  自动暂存，右键可转为手动暂存" : "  ·  空格预览，双击在访达中显示")
        needsLayout = true
    }
}

final class EmptyView: Canvas {
    var timing = 1.0
    private var glow: CAGradientLayer?
    private var overShelf = false
    var dropping = false {
        didSet {
            if !dropping && oldValue {
                layer?.removeAnimation(forKey: "transition")
                glow?.removeFromSuperlayer()
                glow = nil
                overShelf = false
                targetingAirDrop = false
                targetingTools = false
                suggestion = nil
            }
            if oldValue != dropping { needsDisplay = true }
        }
    }
    var suggestion: QuickDrop? { didSet { if oldValue != suggestion { needsDisplay = true } } }
    private(set) var targetingTools = false
    var toolsRect: CGRect {
        guard let suggestion else { return .zero }
        return CGRect(x: 0, y: 0, width: floor(bounds.width * (suggestion == .link ? 0.5 : 0.32)), height: bounds.height)
            .insetBy(dx: 1, dy: 1)
    }
    private(set) var targetingAirDrop = false
    var airDropRect: CGRect {
        guard suggestion != .link else { return .zero }
        let width = floor(bounds.width * (suggestion == nil ? 0.36 : 0.32))
        return CGRect(x: bounds.maxX - width, y: 0, width: width, height: bounds.height).insetBy(dx: 1, dy: 1)
    }

    var shelfRect: CGRect {
        let x = suggestion == nil ? 1 : toolsRect.maxX + 7
        let end = suggestion == .link ? bounds.width - 1 : airDropRect.minX - 7
        return CGRect(x: x, y: 1, width: end - x, height: bounds.height - 2)
    }

    // Expand just the reflection. The drag destinations never move.
    private func reflectDrop(_ active: Bool, animated: Bool) {
        guard let layer, active || glow != nil else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let light = glow ?? CAGradientLayer()
        if glow == nil {
            light.cornerRadius = 13
            light.borderWidth = 0.6
            light.borderColor = NSColor.ink(0xffffff, 0.38).cgColor
            light.colors = [0.19, 0.025, 0.085].map { NSColor.ink(0xffffff, $0).cgColor }
            light.endPoint = CGPoint(x: 0.92, y: 1)
            light.opacity = 0
            layer.addSublayer(light)
            glow = light
        }
        let visible = light.presentation()
        let scale = visible?.transform.m11 ?? (active ? 0.955 : 1)
        let opacity = visible?.opacity ?? light.opacity
        light.removeAnimation(forKey: "magnet")
        light.frame = shelfRect.insetBy(dx: -1, dy: -1)
        light.opacity = active ? 1 : 0
        if animated {
            let effect = IslandMotion.group([
                IslandMotion.change("transform.scale", from: scale, to: active ? 1 : 0.965),
                IslandMotion.change("opacity", from: opacity, to: light.opacity)
            ], duration: (active ? 0.2 : 0.12) * timing)
            light.add(effect, forKey: "magnet")
        }
        CATransaction.commit()
    }

    @discardableResult
    func highlight(at windowPoint: NSPoint) -> Bool {
        let point = convert(windowPoint, from: nil)
        let share = dropping && !isHiddenOrHasHiddenAncestor && airDropRect.contains(point)
        let tools = dropping && !isHiddenOrHasHiddenAncestor && toolsRect.contains(point)
        let shelf = dropping && !isHiddenOrHasHiddenAncestor && shelfRect.contains(point)
        if share != targetingAirDrop || tools != targetingTools || shelf != overShelf {
            // Only blend the drawn destinations, never the file list or drag target.
            let animate = window?.isVisible == true && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            if shelf != overShelf {
                overShelf = shelf
                reflectDrop(shelf, animated: animate)
            }
            if animate {
                let fade = CATransition()
                fade.type = .fade
                fade.duration = 0.12 * timing
                fade.timingFunction = IslandPreferences.pageCurve
                layer?.add(fade, forKey: "transition")
            }
            targetingTools = tools
            targetingAirDrop = share
            needsDisplay = true
        }
        return share
    }

    private func destination(_ name: String, icon: NSImage?, rect: CGRect, active: Bool) {
        let shape = NSBezierPath(roundedRect: rect, xRadius: 13, yRadius: 13)
        NSColor.white.withAlphaComponent(active ? 0.13 : 0.035).setFill()
        shape.fill()
        NSColor.white.withAlphaComponent(active ? 0.45 : 0.12).setStroke()
        shape.stroke()
        let title = NSAttributedString(string: name, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium),
            .foregroundColor: active ? NSColor.mainInk : NSColor.quietInk])
        let start = round(rect.midX - (title.size().width + 25) / 2)
        icon?.draw(in: CGRect(x: start, y: round(rect.midY - 9), width: 18, height: 18),
                   from: .zero, operation: .sourceOver, fraction: active ? 0.95 : 0.60,
                   respectFlipped: true, hints: nil)
        title.draw(at: .init(x: start + 25, y: round(rect.midY - title.size().height / 2)))
    }

    override func draw(_ dirtyRect: NSRect) {
        if dropping {
            if let suggestion {
                destination(suggestion.label, icon: symbol(suggestion.icon, 15, .white), rect: toolsRect, active: targetingTools)
            }
            destination(suggestion == .link ? "稍后阅读" : "松开暂存", icon: symbol("tray.and.arrow.down", 16, .white),
                        rect: shelfRect, active: !targetingAirDrop && !targetingTools)
            if suggestion != .link {
                destination("隔空投送", icon: AirDrop.glyph, rect: airDropRect, active: targetingAirDrop)
            }
            return
        }
        let border = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 13, yRadius: 13)
        NSColor.white.withAlphaComponent(0.025).setFill()
        border.fill()
        border.setLineDash([4, 4], count: 2, phase: 0)
        NSColor.white.withAlphaComponent(0.22).setStroke()
        border.stroke()
        let text = NSAttributedString(string: "将文件或文件夹拖到这里", attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .regular),
            .foregroundColor: NSColor.quietInk])
        text.draw(at: CGPoint(x: round(bounds.midX-text.size().width/2), y: round(bounds.midY-text.size().height/2)))
    }
}

final class FileSelection: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        // Search can also select a specific task or screenshot.
        guard view(atColumn: 0) is ListRow || view(atColumn: 0) is ScreenshotRow else { return }
        NSColor.ink(0xFFFFFF, 0.125).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 9, yRadius: 9).fill()
    }
}

extension NSTableRowView {
    func clearHistoryPreview() {
        let cell = view(atColumn: 0)
        (cell as? ClipRow)?.clearPreview()
        (cell as? ScreenshotRow)?.clearPreview()
    }
}

extension Dashboard: NSTableViewDelegate, NSTableViewDataSource {
    func configureTable() {
        table.headerView = nil
        table.backgroundColor = .clear
        table.intercellSpacing = .zero
        table.rowHeight = 36
        table.style = .plain
        table.selectionHighlightStyle = .regular
        table.usesAutomaticRowHeights = false
        table.focusRingType = .none
        let column = NSTableColumn(identifier: .init("content"))
        column.resizingMask = [.autoresizingMask]
        table.addTableColumn(column)
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.delegate = self
        table.dataSource = self
        table.target = self
        table.doubleAction = #selector(editRow)
        table.setDraggingSourceOperationMask([.copy, .link, .generic], forLocal: false)
        table.setDraggingSourceOperationMask([], forLocal: true)
        table.verticalMotionCanBeginDrag = true
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.documentView = table
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let id = NSUserInterfaceItemIdentifier("selection")
        if let view = tableView.makeView(withIdentifier: id, owner: self) as? FileSelection { return view }
        let view = FileSelection()
        view.identifier = id
        return view
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        switch listPage {
        case .todos: return store.tasks.count
        case .agenda: return store.agenda.entries.count
        case .devices: return store.bluetooth.devices.count
        case .shelf: return store.files.count
        case .screenshots: return store.clipboard.screenshots.count
        case .clipboard: return store.clipboard.items.count
        case .timer, .mirror: return 0
        case .codex: return chats.count
        }
    }
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        page == .shelf || page == .screenshots
    }

    // AppKit can pool an offscreen view long before it calls prepareForReuse.
    // Discard the preview and action targets as soon as the row leaves the table.
    func tableView(_ tableView: NSTableView, didRemove rowView: NSTableRowView, forRow row: Int) {
        rowView.clearHistoryPreview()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        if page == .devices {
            guard store.bluetooth.devices.indices.contains(row) else { return nil }
            return DeviceRow(store.bluetooth.devices[row], width: tableView.bounds.width)
        }
        if page == .agenda {
            guard store.agenda.entries.indices.contains(row) else { return nil }
            return AgendaRow(store.agenda.entries[row], width: tableView.bounds.width, owner: self)
        }
        if page == .clipboard {
            guard store.clipboard.items.indices.contains(row) else { return nil }
            let view = tableView.makeView(withIdentifier: .init("clip"), owner: self) as? ClipRow ??
                ClipRow(width: tableView.bounds.width)
            view.configure(store.clipboard.items[row], owner: self)
            return view
        }
        if page == .screenshots {
            guard store.clipboard.screenshots.indices.contains(row) else { return nil }
            let view = tableView.makeView(withIdentifier: .init("screenshot"), owner: self) as? ScreenshotRow ??
                ScreenshotRow(width: tableView.bounds.width)
            view.configure(store.clipboard.screenshots[row], owner: self)
            return view
        }
        guard page != .timer && page != .mirror else { return nil }
        if page == .codex {
            guard chats.indices.contains(row) else { return nil }
            let view = tableView.makeView(withIdentifier: .init("chat"), owner: self) as? ChatButton ?? ChatButton()
            view.configure(chats[row], owner: self)
            return view
        }
        let view = tableView.makeView(withIdentifier: .init("row"), owner: self) as? ListRow ?? ListRow()
        if listPage == .todos {
            guard store.tasks.indices.contains(row) else { return nil }
            view.configure(task: displayedTask(at: row), owner: self)
        } else {
            guard store.files.indices.contains(row) else { return nil }
            view.configure(item: store.files[row], owner: self)
        }
        return view
    }

    @objc func editRow() {
        let row = table.clickedRow
        if page == .todos, store.tasks.indices.contains(row) {
            startEdit(displayedTask(at: row))
        } else if page == .shelf, store.files.indices.contains(row) {
            let url = store.files[row].url
            guard FileManager.default.fileExists(atPath: url.path) else { notice("原文件已移动或不可用"); return }
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    // Use file URLs for both the regular shelf and image drops into apps accepting attachments.
    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        if page == .screenshots {
            guard store.clipboard.screenshots.indices.contains(row) else { return nil }
            let shot = store.clipboard.screenshots[row]
            if imageExport?.id != shot.id { imageExport = ScreenshotExport(shot) }
            guard let imageExport else { notice("无法导出图片，请尝试复制"); return nil }
            return imageExport.url as NSURL
        }
        guard page == .shelf, store.files.indices.contains(row) else { return nil }
        let url = store.files[row].url
        guard FileManager.default.fileExists(atPath: url.path) else {
            notice("原文件已移动或不可用")
            return nil
        }
        return url as NSURL
    }

    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession,
                   willBeginAt screenPoint: NSPoint, forRowIndexes rowIndexes: IndexSet) {
        beginTransfer(rows: rowIndexes)
        island?.draggingOut = true
    }
    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession,
                   endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        island?.draggingOut = false
        finishTransfer(operation)
        island?.checkLeave()
    }

    // Capture identities, never row numbers. Another display may reorder the shelf mid-drag.
    func beginTransfer(rows: IndexSet) {
        outgoing.removeAll()
        guard page == .shelf else { return }
        for row in rows where store.files.indices.contains(row) {
            let file = store.files[row]
            if FileManager.default.fileExists(atPath: file.url.path) { outgoing.insert(file.id) }
        }
    }

    func finishTransfer(_ operation: NSDragOperation) {
        let ids = outgoing
        outgoing.removeAll()
        if let export = imageExport {
            imageExport = nil
            let accepted = !operation.intersection([.copy, .generic]).isEmpty
            export.finish(accepted: accepted)
            if accepted && store.removeAfterDrop { store.clipboard.remove(export.id) }
        }
        store.finishTransfer(ids, accepted: !operation.intersection([.copy, .link, .generic]).isEmpty)
    }
}
