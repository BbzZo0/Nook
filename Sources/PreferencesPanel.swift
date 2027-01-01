import AppKit

enum PreferencePage: Int, CaseIterable {
    case look, toolbar, notifications, music, lyrics, shelf, sync
    var title: String {
        ["外观与动画", "工具栏", "通知与动画", "音乐", "歌词", "暂存", "同步"][rawValue]
    }
    var symbol: String {
        ["circle.lefthalf.filled", "slider.horizontal.3", "bell", "music.note", "quote.bubble", "tray", "arrow.triangle.2.circlepath"][rawValue]
    }
    var showsPreview: Bool {
        switch self {
        case .look, .toolbar, .notifications: return true
        default: return false
        }
    }
}

private final class PreferenceButton: NSButton {
    let page: PreferencePage
    var selected = false {
        didSet { setAccessibilitySelected(selected); needsDisplay = true }
    }
    init(_ page: PreferencePage, y: CGFloat, target: AnyObject, action: Selector) {
        self.page = page
        super.init(frame: CGRect(x: 12, y: y, width: 140, height: 35))
        isBordered = false
        self.target = target
        self.action = action
        setAccessibilityLabel(page.title)
        setAccessibilityRole(.radioButton)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override func draw(_ dirtyRect: NSRect) {
        if selected || isHighlighted {
            let pill = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 10, yRadius: 10)
            NSColor.ink(0xffffff, selected ? 0.14 : 0.06).setFill()
            pill.fill()
            NSColor.ink(0xffffff, 0.07).setStroke()
            pill.lineWidth = 0.5
            pill.stroke()
        }
        if let icon = symbol(page.symbol, 14, selected ? .mainInk : .quietInk) {
            let origin = CGPoint(x: round(21 - icon.size.width/2), y: round(bounds.midY - icon.size.height/2))
            icon.draw(in: CGRect(origin: origin, size: icon.size), from: .zero, operation: .sourceOver,
                      fraction: 1, respectFlipped: true, hints: nil)
        }
        let name = NSAttributedString(string: page.title, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: selected ? .semibold : .regular),
            .foregroundColor: NSColor.white.withAlphaComponent(selected ? 1 : 0.84)])
        name.draw(at: .init(x: 40, y: round(bounds.midY - name.size().height/2)))
    }
}

private final class IslandSample: Canvas {
    private let backdrop = CAGradientLayer()
    private let plate = CAGradientLayer()
    private let light = CAGradientLayer()
    private let cover = CAGradientLayer()
    private let bars = (0..<5).map { _ in CALayer() }
    private let title = CALayer()
    private let subtitle = CALayer()
    private let buttons = (0..<3).map { _ in CALayer() }
    private let tools = CALayer()
    private let toolKeys = (0..<3).map { _ in CALayer() }
    private let play = CALayer()
    private let progress = CALayer()
    private let symbols = (0..<3).map { _ in CALayer() }
    private let mediaKeys = (0..<3).map { _ in CALayer() }
    private func icon(_ name: String, size: CGFloat) -> CGImage? {
        guard let glyph = symbol(name,size,.white) else { return nil }
        var rect = CGRect(origin: .zero, size: glyph.size)
        return glyph.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }
    private var style = IslandPreferences()
    private var expanded = true
    private var color: NSColor = .ink(0x8ABAED)
    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        backdrop.frame = bounds
        backdrop.masksToBounds = true
        backdrop.cornerRadius = 15
        backdrop.startPoint = .init(x: 0.05, y: 0.1)
        backdrop.endPoint = .init(x: 0.94, y: 0.88)
        backdrop.colors = [0x243444,0x596E85,0x97919D,0x564656].map { NSColor.ink($0).cgColor }
        layer?.addSublayer(backdrop)
        plate.anchorPoint = CGPoint(x: 0.5, y: 0)
        plate.position = .init(x: bounds.midX, y: -40)
        plate.maskedCorners = [.layerMinXMaxYCorner,.layerMaxXMaxYCorner]
        plate.cornerCurve = .continuous
        plate.masksToBounds = true
        backdrop.addSublayer(plate)
        light.type = .radial
        light.startPoint = CGPoint(x: 0.12, y: 0.30)
        light.endPoint = CGPoint(x: 1, y: 1.55)
        plate.addSublayer(light)
        cover.cornerRadius = 5
        cover.startPoint = .init(x: 0, y: 1)
        cover.endPoint = .init(x: 0.9, y: 0)
        for line in [title,subtitle,tools] + buttons + bars { line.backgroundColor = NSColor.white.cgColor }
        play.backgroundColor = NSColor.white.withAlphaComponent(0.1).cgColor
        progress.backgroundColor = NSColor.white.withAlphaComponent(0.26).cgColor
        for line in [cover,title,subtitle,tools,play,progress] + buttons + bars { plate.addSublayer(line) }
        for icon in symbols + mediaKeys + toolKeys {
            icon.contentsGravity = .resizeAspect
            plate.addSublayer(icon)
        }
        for (i,name) in ["backward.end.fill","pause.fill","forward.end.fill"].enumerated() {
            mediaKeys[i].contents = icon(name,size:12)
        }
        for (i,name) in ["timer","pin","ellipsis"].enumerated() {
            toolKeys[i].contents = icon(name,size:12)
        }
        toolTip = "点按预览展开或收起"
    }
    required init?(coder:NSCoder) { fatalError() }
    override func mouseDown(with event: NSEvent) { refresh(style, tint: color, open: !expanded) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    func stopAmbient() { AmbientMotion.update(light, running: false, settle: false) }

    func refresh(_ value: IslandPreferences, tint: NSColor?, open: Bool, animated: Bool = true) {
        style = value
        expanded = open
        color = tint ?? .ink(0x8ABAED)
        let cutout = (window?.screen ?? NSScreen.main).map { Geometry($0).cutout } ?? 0
        let w = round((open ? style.width : style.compactWidth(cutout: cutout)) * 0.69)
        let slotCenter = style.compactSide * 0.69 / 2
        let h: CGFloat = open ? 83 : 25
        let strength = open ? style.saturation : 0
        CATransaction.begin()
        CATransaction.setDisableActions(!animated || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        CATransaction.setAnimationDuration(open ? value.openingDuration : value.closingDuration)
        CATransaction.setAnimationTimingFunction(open ? IslandPreferences.openingCurve : IslandPreferences.closingCurve)
        // Clip the upper corners above the display edge, just like the real island.
        plate.bounds = CGRect(x: 0, y: -40, width: w, height: h+40)
        plate.cornerRadius = (open ? style.radius : style.smallRadius) * 0.69
        light.frame = CGRect(x: 0, y: 0, width: w, height: h)
        light.colors = [color.withAlphaComponent(0.11 * strength).cgColor, color.withAlphaComponent(0).cgColor]
        AmbientMotion.update(light, running: open && style.breathes &&
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, settle: false)
        plate.colors = [0.22,0.12].map { NSColor.black.blended(withFraction: $0 * strength, of: color)?.cgColor ?? NSColor.black.cgColor }
        cover.colors = [color, .ink(0x4B5C80), .ink(0xE5B699)].map(\.cgColor)
        cover.cornerRadius = open ? 5 : 3.3
        cover.frame = open ? CGRect(x: 14, y: 11, width: 32, height: 32) :
            CGRect(x: slotCenter - 7.5, y: (h-15)/2, width: 15, height: 15)
        for (i, bar) in bars.enumerated() {
            let height = CGFloat([5,12,8,15,7][i]) * 0.69
            let x = w - slotCenter + CGFloat(i-2)*2.8
            bar.frame = CGRect(x: x-0.7, y: h/2-height/2, width: 1.4, height: height)
            bar.cornerRadius = 0.7
            bar.opacity = open ? 0 : 0.88
        }
        title.frame = CGRect(x: 55, y: 16, width: 78, height: 6)
        subtitle.frame = CGRect(x: 55, y: 30, width: 48, height: 4)
        tools.frame = CGRect(x: w-82, y: 58, width: 66, height: 17)
        title.cornerRadius = 3
        subtitle.cornerRadius = 2
        tools.cornerRadius = 8.5
        play.frame = CGRect(x:w-98, y:14, width:84, height:25)
        play.cornerRadius = 12.5
        play.opacity = open ? 1 : 0
        progress.frame = CGRect(x:15,y:50,width:w-30,height:1)
        progress.opacity = open ? 1 : 0
        title.opacity = open ? 0.92 : 0
        subtitle.opacity = open ? 0.44 : 0
        tools.opacity = open ? 0.16 : 0
        let visible = value.visible
        for (i,b) in buttons.enumerated() {
            b.frame = CGRect(x: 16+CGFloat(i)*28, y: 59, width: 22, height: 15)
            b.cornerRadius = 7.5
            b.opacity = open && i < visible.count ? (i == 0 ? 0.24 : 0.055) : 0
            symbols[i].frame = b.frame.insetBy(dx:5,dy:2)
            symbols[i].contents = i < visible.count ? icon(visible[i].icon, size: 12) : nil
            symbols[i].opacity = open ? 0.85 : 0
            toolKeys[i].frame = CGRect(x:w-74+CGFloat(i)*20,y:61,width:10,height:11)
            toolKeys[i].opacity = open ? 0.8 : 0
            mediaKeys[i].frame = CGRect(x:w-87+CGFloat(i)*25,y: 21,width:11,height:11)
            mediaKeys[i].opacity = open ? 0.9 : 0
        }
        CATransaction.commit()
    }
}

private final class ReorderLine: Canvas {
    var moved: ((Int) -> Void)?
    private var start: CGFloat?
    private var offset = 0
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return moved != nil && point.x < 225 ? self : hit
    }
    override func resetCursorRects() {
        if moved != nil { addCursorRect(CGRect(x:0,y:0,width:225,height:bounds.height), cursor:.openHand) }
    }
    override func mouseDown(with event: NSEvent) { if moved != nil { start = event.locationInWindow.y } }
    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        let delta = start - event.locationInWindow.y
        offset = Int((delta / bounds.height).rounded())
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.09).cgColor
        layer?.zPosition = 2
        layer?.transform = CATransform3DMakeTranslation(0, max(-frame.minY,min(delta,(superview?.bounds.height ?? 0)-frame.maxY)), 0)
    }
    override func mouseUp(with event: NSEvent) {
        let value = offset
        offset = 0
        start = nil
        layer?.transform = CATransform3DIdentity
        layer?.backgroundColor = nil
        layer?.zPosition = 0
        if value != 0 { moved?(value) }
    }
}

final class PreferencesPanel: NSPanel, NSWindowDelegate {
    private let store: Store
    private let media: Media
    var onClose: (() -> Void)?
    private let body = Canvas(frame: .init(x: 0,y: 0,width: 646,height: 507))
    private let preview = IslandSample(frame: .init(x: 188,y: 76,width: 434,height: 102))
    private let noticeTabs = OptionsPanel.Picker(labels: ["优先级", "动画"], trackingMode: .selectOne, target: nil, action: nil)
    private var noticeSample: NoticeSample?
    private var editingEffects: Bool { page == .notifications && noticeTabs.selectedSegment == 1 }
    private let heading = label("", 19, .mainInk, .semibold)
    private var navigation = [PreferenceButton]()
    private let rows = Canvas(frame: .init(x: 188,y: 194,width: 434,height: 235))
    private let tip = label("", 11.5, .quietInk)
    private let reset = NSButton(title:"恢复本页默认值",target:nil,action:nil)
    private(set) var options: OptionsPanel?
    private(set) var page = PreferencePage.look

    init(store: Store, media: Media) {
        self.store = store
        self.media = media
        super.init(contentRect: body.bounds, styleMask: [.titled,.closable,.fullSizeContentView], backing: .buffered, defer: false)
        title = "Nook 设置"
        titlebarAppearsTransparent = true
        appearance = NSAppearance(named: .darkAqua)
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        let effect = NSVisualEffectView(frame: body.bounds)
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        contentView = effect
        body.wantsLayer = true
        body.layer?.backgroundColor = NSColor.ink(0x0A0B0E,0.80).cgColor
        effect.addSubview(body)
        delegate = self
        let sidebar = Canvas(frame: .init(x: 0, y: 0, width: 164, height: body.bounds.height))
        sidebar.wantsLayer = true
        sidebar.layer?.backgroundColor = NSColor.ink(0xffffff, 0.031).cgColor
        body.addSubview(sidebar)
        let divider = CALayer()
        divider.backgroundColor = NSColor.ink(0xffffff, 0.10).cgColor
        divider.frame = .init(x: 163.5, y: 0, width: 0.5, height: body.bounds.height)
        sidebar.layer?.addSublayer(divider)
        for (group, pages) in [[PreferencePage.look, .toolbar, .notifications], [.music, .lyrics, .shelf, .sync]].enumerated() {
            let top: CGFloat = group == 0 ? 43 : 206
            let caption = label(group == 0 ? "个性化" : "功能", 11, .quietInk, .medium)
            caption.frame = .init(x: 24, y: top, width: 116, height: 16)
            sidebar.addSubview(caption)
            for (index, page) in pages.enumerated() {
                let item = PreferenceButton(page, y: top + 22 + CGFloat(index)*39, target: self, action: #selector(navigate(_:)))
                navigation.append(item)
                sidebar.addSubview(item)
            }
        }
        heading.frame = .init(x: 189, y: 35, width: 400, height: 29)
        rows.wantsLayer = true
        rows.layer?.backgroundColor = NSColor.ink(0xffffff,0.051).cgColor
        rows.layer?.borderColor = NSColor.ink(0xffffff,0.08).cgColor
        rows.layer?.borderWidth = 0.5
        rows.layer?.cornerRadius = 14
        rows.layer?.masksToBounds = true
        tip.frame = CGRect(x: 191,y: 439,width: 430,height: 19)
        reset.target = self
        reset.action = #selector(resetPage)
        reset.bezelStyle = .rounded
        reset.controlSize = .small
        reset.frame = CGRect(x: 184,y: 466,width: 116,height: 26)
        let done = NSButton(title:"完成",target:self,action:#selector(performClose(_:)))
        done.bezelStyle = .rounded
        done.frame = CGRect(x: 541,y: 462,width: 86,height: 32)
        done.keyEquivalent = "\r"
        noticeTabs.target = self
        noticeTabs.action = #selector(toggleNoticeTab)
        noticeTabs.selectedSegment = 0
        noticeTabs.segmentDistribution = .fillEqually
        noticeTabs.setAccessibilityLabel("通知设置")
        noticeTabs.frame = CGRect(x: 446, y: 35, width: 175, height: 28)
        for v in [heading,preview,rows,tip,reset,done,noticeTabs] { body.addSubview(v) }
        select(.look)
    }
    func present(_ section: PreferencePage) {
        if !isVisible { center() }
        select(section)
        NSApp.activate()
        makeKeyAndOrderFront(nil)
    }
    func windowWillClose(_ notification: Notification) {
        noticeSample?.stop()
        preview.stopAmbient()
        onClose?()
    }
    @objc private func toggleNoticeTab() { select(.notifications) }
    override func cancelOperation(_ sender: Any?) {
        if let options, options.showingSources { options.back() }
        else { close() }
    }
    @objc private func navigate(_ sender: PreferenceButton) { select(sender.page) }
    @objc private func resetPage() {
        var p = store.appearance
        let original = IslandPreferences()
        switch page {
        case .look:
            p.compact = original.compact; p.expanded = original.expanded; p.tint = original.tint
            p.corners = original.corners; p.speed = original.speed
            p.ambientMotion = original.ambientMotion
            p.menuClearance = original.menuClearance
        case .toolbar: p.hidden = []; p.order = original.order
        case .notifications:
            if editingEffects { p.noticeEffects = nil }
            else { p.priorities = [:] }
        default: return
        }
        store.appearance = p
        select(page)
    }

    func select(_ new: PreferencePage) {
        page = new
        heading.stringValue = new.title
        navigation.forEach { $0.selected = $0.page == new }
        options?.removeFromSuperview()
        options = nil
        rows.subviews.forEach { $0.removeFromSuperview() }
        noticeTabs.isHidden = new != .notifications
        preview.isHidden = !new.showsPreview || editingEffects
        if preview.isHidden { preview.stopAmbient() }
        if !editingEffects {
            noticeSample?.stop()
            noticeSample?.removeFromSuperview()
            noticeSample = nil
        }
        rows.isHidden = !new.showsPreview
        reset.isHidden = !new.showsPreview
        let p = store.appearance
        if !preview.isHidden {
            preview.refresh(p, tint: media.tint, open: true, animated: isVisible)
        }
        rows.frame.size.height = new == .toolbar ? 168 : editingEffects ? 238 : 234
        tip.frame.origin.y = rows.frame.maxY + 10
        switch new {
        case .look:
            let specs = [("收起宽度","rectangle.compress.vertical",["紧凑","标准","宽松"],p.compact),
                         ("展开宽度","arrow.left.and.right",["392","424","456"],p.expanded),
                         ("下方圆角","rectangle.roundedbottom",["轻微","标准","圆润"],p.corners),
                         ("封面取色","paintpalette",["关闭","淡雅","标准","浓郁"],p.tint),
                         ("动画速度","wind",["轻快","标准","舒缓"],p.speed),
                         ("环境色呼吸","water.waves",["关闭","播放时"],p.ambientMotion == false ? 0 : 1),
                         ("菜单栏避让","arrow.left.and.right.square",["关闭","双侧避让"],p.avoidsMenuBar ? 1 : 0)]
            for (i, spec) in specs.enumerated() {
                addPicker(i, title:spec.0, icon:spec.1, choices:spec.2, selected:spec.3)
            }
            tip.stringValue = "点按预览切换形态。刘海屏上移到中间展开，按住 ⌥ 移入可点按小封面。"
        case .notifications where editingEffects:
            if noticeSample == nil {
                let sample = NoticeSample(frame: preview.frame)
                body.addSubview(sample)
                noticeSample = sample
            }
            if let sample = noticeSample { sample.show(sample.event, style: p) }
            for (i, event) in NoticeEvent.all.enumerated() {
                addPicker(i, title: event.title, icon: event.symbol, choices: ["静止","淡入",event.signature],
                          selected: p.effect(for: event).rawValue)
            }
            tip.stringValue = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ?
                "系统已开启「减弱动态效果」。选择会保存，预览和提醒保持静止。" :
                "点按左侧名称预览，点按上方重播。「静止」仍会显示通知。"
        case .notifications:
            for (i,category) in NoticeKind.allCases.enumerated() {
                addPicker(i, title: category.title, icon: category.symbol, choices: ["静默","普通","优先"], selected:p.priority(category))
            }
            tip.stringValue = "系统异常包含 CPU、内存和磁盘。设为静默会停止系统检测。"
        case .toolbar:
            for (i,item) in p.order.enumerated() { addToolbarRow(i,item) }
            tip.stringValue = "拖动左侧手柄排序。隐藏的标签仍可从「…」打开，至少保留一项。"
        case .music, .lyrics, .shelf, .sync:
            let pane = OptionsPanel(store: store, media: media, page: new)
            options = pane
            body.addSubview(pane)
            pane.onMessage = { [weak self] text in self?.tip.stringValue = text }
            tip.frame.origin.y = 438
            switch new {
            case .music: tip.stringValue = "展开后双击封面添加喜欢，右键管理播放器和本机收藏。"
            case .lyrics: tip.stringValue = "仅在展开时匹配歌词。可为不同播放器单独设置歌词来源。"
            case .shelf: tip.stringValue = "自动暂存保留最近 12 项。右键可转为手动暂存，移除时保留原文件。"
            default: tip.stringValue = "跨设备同步由系统日历和提醒事项使用的账户管理。"
            }
        }
    }
    private func line(_ i: Int, title: String, icon: String, height: CGFloat, inset: CGFloat = 0) -> ReorderLine {
        let line = ReorderLine(frame: CGRect(x: 0, y: CGFloat(i)*height,width:rows.bounds.width,height:height))
        line.wantsLayer = true
        if i > 0 {
            let rule = CALayer()
            rule.frame = CGRect(x: 15, y: 0, width: 404, height: 0.5)
            rule.backgroundColor = NSColor.white.withAlphaComponent(0.10).cgColor
            line.layer?.addSublayer(rule)
        }
        let image = NSImageView(frame:CGRect(x: 15+inset,y: (height-18)/2,width:18,height:18))
        image.image = symbol(icon,14,.quietInk)
        let name = label(title,13,.mainInk,.medium)
        name.frame = CGRect(x: 42+inset,y: (height-18)/2,width:125,height:18)
        line.addSubview(image)
        line.addSubview(name)
        rows.addSubview(line)
        return line
    }
    private func addPicker(_ i:Int, title:String, icon:String, choices:[String], selected:Int) {
        let count = editingEffects ? NoticeEvent.all.count : page == .look ? 7 : NoticeKind.allCases.count
        let height = rows.bounds.height / CGFloat(count)
        let line = line(i,title:title,icon:icon,height:height)
        let picker = OptionsPanel.Picker(labels:choices,trackingMode:.selectOne,target:self,action:#selector(pick(_:)))
        picker.segmentDistribution = .fillEqually
        picker.frame = CGRect(x: 173,y:(height-27)/2,width:247,height:27)
        picker.tag = i
        picker.selectedSegment = selected
        picker.setAccessibilityLabel(title)
        if page == .notifications, !editingEffects, NoticeKind.allCases[i] == .system {
            picker.toolTip = "整机 CPU 持续高负载、内存压力、应用内存快速增长及磁盘空间不足。静默后停止采样。"
        }
        if editingEffects {
            let preview = NSButton(title: "", target: self, action: #selector(previewEvent(_:)))
            preview.frame = CGRect(x: 0, y: 0, width: 168, height: height)
            preview.isBordered = false
            preview.tag = i
            preview.toolTip = "预览" + title
            preview.setAccessibilityLabel("预览" + title)
            line.addSubview(preview)
        }
        line.addSubview(picker)
    }
    @objc private func previewEvent(_ sender: NSButton) {
        noticeSample?.show(NoticeEvent.all[sender.tag], style: store.appearance)
    }
    @objc private func pick(_ sender:NSSegmentedControl) {
        let n = sender.selectedSegment
        guard n >= 0 else { return }
        var p = store.appearance
        if editingEffects, let effect = NoticeEffect(rawValue: n) {
            let event = NoticeEvent.all[sender.tag]
            p.setEffect(effect, for: event)
            store.appearance = p
            noticeSample?.show(event, style: p)
            return
        }
        if page == .notifications {
            p.priorities[NoticeKind.allCases[sender.tag]] = n
        } else {
            switch sender.tag {
            case 0: p.compact = n
            case 1: p.expanded = n
            case 2: p.corners = n
            case 3: p.tint = n
            case 4: p.speed = n
            case 5: p.ambientMotion = n == 1
            case 6: p.menuClearance = n == 1
            default: return
            }
        }
        store.appearance = p
        preview.refresh(p, tint: media.tint, open: page != .look || sender.tag != 0 && sender.tag != 4)
        if page == .look && sender.tag == 4 {
            DispatchQueue.main.asyncAfter(deadline: .now()+p.closingDuration+0.06) { [weak self] in
                guard let self, self.page == .look, self.store.appearance == p else { return }
                self.preview.refresh(p,tint:self.media.tint,open:true)
            }
        }
    }
    func move(_ index:Int, by delta:Int) {
        var p = store.appearance
        guard p.order.indices.contains(index) else { return }
        let to = min(p.order.count-1,max(0,index+delta))
        guard index != to else { return }
        let item = p.order.remove(at:index)
        p.order.insert(item,at:to)
        store.appearance = p
        select(.toolbar)
    }
    private func addToolbarRow(_ index:Int, _ item:ToolbarItem) {
        let line = line(index,title:item.title,icon:item.icon,height:56,inset:28)
        let grip = NSImageView(frame: .init(x:13,y:17,width:21,height:22))
        grip.image = symbol("line.3.horizontal",13,.quietInk)
        line.addSubview(grip)
        line.moved = { [weak self] in self?.move(index,by:$0) }
        for (i,delta) in [-1,1].enumerated() {
            let arrow = ActionButton(delta < 0 ? "上移" : "下移", delta < 0 ? "chevron.up" : "chevron.down", 11,.quietInk)
            arrow.frame = .init(x:247+CGFloat(i)*37,y:10,width:34,height:36)
            arrow.isEnabled = store.appearance.order.indices.contains(index+delta)
            arrow.alphaValue = arrow.isEnabled ? 1 : 0.25
            arrow.onPress = { [weak self] in self?.move(index,by:delta) }
            line.addSubview(arrow)
        }
        let toggle = NSButton(checkboxWithTitle: "显示", target:self, action:#selector(toggleTab(_:)))
        toggle.frame = .init(x:351,y:15,width:70,height:26)
        toggle.state = store.appearance.hidden.contains(item) ? .off : .on
        toggle.setAccessibilityLabel("显示" + item.title)
        toggle.isEnabled = toggle.state == .off || store.appearance.visible.count > 1
        toggle.tag = index
        line.addSubview(toggle)
    }
    @objc private func toggleTab(_ sender:NSButton) {
        var p = store.appearance
        let item = p.order[sender.tag]
        if sender.state == .on { p.hidden.remove(item) }
        else if p.visible.count > 1 { p.hidden.insert(item) }
        store.appearance = p
        select(.toolbar)
    }
}
