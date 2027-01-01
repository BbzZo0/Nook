import AppKit

/// Preview the real views with inert data. No file lookup, notifications or inbox changes.
final class NoticeSample: Canvas {
    private let plate = Canvas()
    // Clip the top corners outside the screen, as on the physical island.
    private let banner = NoticeView(frame: CGRect(x: 0, y: 32, width: 300, height: 56))
    private let mark = CompletionMark(frame: .zero, compact: true)
    private let cover = CAGradientLayer()
    private let caption = NSButton(title: "", target: nil, action: nil)
    private var style = IslandPreferences()
    private(set) var event: NoticeEvent = .banner(.focus)

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 15
        layer?.masksToBounds = true
        let sky = CAGradientLayer()
        sky.frame = bounds
        sky.startPoint = .init(x: 0, y: 0)
        sky.endPoint = .init(x: 1, y: 0.5)
        sky.colors = [0x23374E,0x67758E,0x98828A,0x483E52].map { NSColor.ink($0).cgColor }
        let shade = CAGradientLayer()
        shade.frame = bounds
        shade.colors = [NSColor.clear.cgColor, NSColor.ink(0x0A0B12, 0.66).cgColor]
        layer?.addSublayer(sky)
        layer?.addSublayer(shade)
        plate.wantsLayer = true
        plate.layer?.backgroundColor = NSColor.black.cgColor
        plate.layer?.cornerCurve = .continuous
        plate.layer?.masksToBounds = true
        addSubview(plate)
        plate.addSubview(banner)
        plate.addSubview(mark)
        mark.count = 1
        cover.frame = CGRect(x: 11, y: 34, width: 22, height: 22)
        cover.cornerRadius = 5
        cover.colors = [0x445B81, 0xF1CAA7, 0x9C6F73].map { NSColor.ink($0).cgColor }
        plate.layer?.addSublayer(cover)
        caption.target = self
        caption.action = #selector(replay)
        caption.isBordered = false
        caption.image = symbol("arrow.clockwise", 11, .mainInk)
        caption.imagePosition = .imageLeading
        caption.font = .systemFont(ofSize: 12, weight: .medium)
        addSubview(caption)
        toolTip = "点按重播通知预览"
    }

    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func mouseDown(with event: NSEvent) { replay() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    func stop() {
        banner.dismiss()
        mark.cancelArrival()
    }

    func show(_ event: NoticeEvent, style: IslandPreferences) {
        self.event = event
        self.style = style
        replay()
    }

    @objc private func replay() {
        stop()
        let compact = event == .codex
        let width = compact ? min(300, style.compactWidth(cutout: 100)) : 300
        let effect = style.effect(for: event)
        let name = effect == .signature ? event.signature : effect == .fade ? "淡入" : "静止"
        caption.title = "  \(event.title)  ·  \(name)"
        caption.sizeToFit()
        caption.frame = CGRect(x: round(bounds.midX-caption.frame.width/2), y: compact ? 51 : 68,
                               width: caption.frame.width, height: 26)
        caption.setAccessibilityLabel("重播\(event.title)预览，\(name)")
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        plate.frame = CGRect(x: (bounds.width-width)/2, y: -28, width: width, height: compact ? 62 : 92)
        plate.layer?.cornerRadius = compact ? style.smallRadius : 22
        cover.isHidden = !compact
        mark.isHidden = !compact
        switch event {
        case .codex:
            cover.frame.origin.x = style.compactSide/2 - 11
            mark.frame = CGRect(x: width-cover.frame.maxX, y: 34, width: 22, height: 22)
            mark.showSunrise(afterOrbit: true, timing: style.timing, effect: effect)
        case .banner(let category):
            let sample: IslandNotice
            switch category {
            case .focus: sample = .focusFinished(25, 5)
            case .meeting: sample = .agenda("设计讨论", "10:00  ·  5 分钟后开始")
            case .headset: sample = .headphones("蓝牙耳机", 80)
            case .download: sample = .download([URL(fileURLWithPath: "/项目资料.zip")])
            case .system: sample = .system(.cpu(94))
            case .image:
                guard let icon = symbol("photo", 18, .mainInk)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
                    else { return }
                sample = .screenshot(icon, "1920 × 1080")
            }
            banner.display(sample, animated: true, style: style, preview: true)
        }
    }
}
