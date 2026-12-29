import AppKit
import QuartzCore

/// A single dark glass surface keeps all three symbols on the album's centerline.
final class PlaybackControls: Canvas {
    let previous = ActionButton("上一首", "backward.end.fill", 15)
    let play = ActionButton("播放或暂停", "play.fill", 19)
    let next = ActionButton("下一首", "forward.end.fill", 15)
    var onTransport: ((Transport) -> Void)?
    private var playing: Bool?

    init() {
        super.init(frame: .init(x: 0, y: 0, width: 128, height: 40))
        for (button, action, x) in [(previous, Transport.previous, 4), (play, .toggle, 44), (next, .next, 84)] {
            button.frame = .init(x: CGFloat(x), y: 0, width: 40, height: 40)
            button.highlightInset = .init(width: 3, height: 3)
            button.iconOpacity = action == .toggle ? 1 : 0.78
            button.onPress = { [weak self] in self?.onTransport?(action) }
            addSubview(button)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    func update(playing: Bool?) {
        guard playing != self.playing else { return }
        let changedGlyph = (self.playing == true) != (playing == true)
        self.playing = playing
        let title = playing.map { $0 ? "暂停" : "播放" } ?? "播放或暂停"
        play.setAccessibilityLabel(title)
        play.toolTip = title
        guard changedGlyph else { return }
        play.fadeContent()
        play.image = symbol(playing == true ? "pause.fill" : "play.fill", 19, .mainInk)
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds, xRadius: bounds.midY, yRadius: bounds.midY)
        NSGradient(colors: [.ink(0xFFFFFF, 0.11), .ink(0xFFFFFF, 0.047), .ink(0xFFFFFF, 0.061)])?.draw(in: path, angle: 90)
        // A grazing reflection on each end, feathered across the center.
        let edge = NSBezierPath()
        edge.append(path)
        edge.appendRoundedRect(bounds.insetBy(dx: 0.8, dy: 0.8), xRadius: 19.2, yRadius: 19.2)
        edge.windingRule = .evenOdd
        NSGradient(colors: [.ink(0xFFFFFF, 0.15), .ink(0xFFFFFF, 0.03), .ink(0xFFFFFF, 0.014),
                            .ink(0xFFFFFF, 0.09)])?.draw(in: edge, angle: 32)
    }
}

/// A tabletop mirror. Both states share the same rim, reflection and stand.
final class MirrorButton: ActionButton {
    private static let outline = glyph(lit: false)
    private static let illuminated = glyph(lit: true)

    init() {
        super.init("镜子")
        update(active: false)
    }
    required init?(coder: NSCoder) { fatalError() }

    func update(active: Bool) {
        let hint = active ? "关闭镜子" : "镜子"
        toolTip = hint
        setAccessibilityLabel(hint)
        setAccessibilitySelected(active)
        iconOpacity = active ? 1 : 0.66
        image = active ? Self.illuminated : Self.outline
    }

    private static func glyph(lit: Bool) -> NSImage {
        NSImage(size: CGSize(width: 16, height: 18), flipped: true) { _ in
            let rim = NSBezierPath(ovalIn: CGRect(x: 2.5, y: 1.5, width: 11, height: 11))
            NSColor.mainInk.withAlphaComponent(lit ? 0.94 : 0.09).setFill()
            rim.fill()
            rim.move(to: CGPoint(x: 8, y: 12.5))
            rim.line(to: CGPoint(x: 8, y: 16))
            rim.move(to: CGPoint(x: 4.8, y: 16))
            rim.line(to: CGPoint(x: 11.2, y: 16))
            rim.lineCapStyle = .round
            rim.lineWidth = 1.35
            NSColor.mainInk.setStroke()
            rim.stroke()

            let glint = NSBezierPath()
            glint.move(to: CGPoint(x: 5.7, y: 8.1))
            glint.line(to: CGPoint(x: 9.1, y: 4.7))
            glint.move(to: CGPoint(x: 8.2, y: 9))
            glint.line(to: CGPoint(x: 10, y: 7.2))
            glint.lineCapStyle = .round
            glint.lineWidth = 1.1
            (lit ? NSColor.ink(0x292929) : NSColor.mainInk).setStroke()
            glint.stroke()
            return true
        }
    }
}

/// The outline and its fill turn together, leaving the hit area and highlight stationary.
final class PinButton: ActionButton {
    private static let tilt: CGFloat = 25 * .pi / 180
    let glyph = CALayer()
    private let fill = CALayer()

    init() {
        super.init("固定展开", "pin", 11.5)
        setButtonType(.pushOnPushOff)
        for (part, icon) in [(glyph, image), (fill, symbol("pin.fill", 11.5, .mainInk))] {
            part.contentsScale = 2
            part.contents = icon?.layerContents(forContentsScale: part.contentsScale)
        }
        glyph.addSublayer(fill)
        layer?.addSublayer(glyph)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func drawIcon(in rect: CGRect, opacity: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glyph.position = CGPoint(x: bounds.midX, y: bounds.midY)
        glyph.bounds = CGRect(origin: .zero, size: rect.size)
        fill.frame = glyph.bounds
        glyph.opacity = Float(opacity)
        CATransaction.commit()
    }

    override func fadeContent() {
        if glyph.animation(forKey: "turn") == nil { super.fadeContent() }
    }

    func update(pinned: Bool) {
        let hint = pinned ? "取消固定" : "固定展开"
        state = pinned ? .on : .off
        toolTip = hint
        setAccessibilityLabel(hint)
        iconOpacity = pinned ? 1 : 0.58

        // Take the current presentation values before reversing a rapid second click.
        let start = (glyph.presentation() ?? glyph).transform
        let startFill = (fill.presentation() ?? fill).opacity
        let angle: CGFloat = pinned ? 0 : Self.tilt
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.removeAnimation(forKey: "transition")
        glyph.removeAnimation(forKey: "turn")
        fill.removeAnimation(forKey: "fill")
        glyph.transform = CATransform3DMakeRotation(angle, 0, 0, 1)
        fill.opacity = pinned ? 1 : 0
        if canAnimate {
            let turn = CABasicAnimation(keyPath: "transform.rotation.z")
            turn.fromValue = atan2(start.m12, start.m11)
            turn.toValue = angle
            turn.duration = 0.28
            turn.timingFunction = CAMediaTimingFunction(controlPoints: 0.28, 0.08, 0.18, 1)
            glyph.add(turn, forKey: "turn")
            let tint = CABasicAnimation(keyPath: "opacity")
            tint.fromValue = startFill
            tint.toValue = fill.opacity
            tint.duration = turn.duration
            tint.timingFunction = turn.timingFunction
            fill.add(tint, forKey: "fill")
        }
        CATransaction.commit()
    }
}

final class PagePicker: Canvas {
    let todos = ActionButton("待办", "checklist", 14)
    let shelf = ActionButton("文件、截图与剪贴板", "tray.full", 14)
    let codex = ActionButton("Codex 最近会话")
    var onSelect: ((Page) -> Void)?
    private let selection = CAGradientLayer()
    private var selectedPage: Page?
    private var counts = (-1, -1)

    init(slotWidth: CGFloat = 44) {
        super.init(frame: .init(x: 0, y: 0, width: 3 * slotWidth, height: 32))
        wantsLayer = true
        // Inset only the glass and artwork. Each whole segment stays clickable.
        let glass = CALayer()
        glass.frame = bounds.insetBy(dx: 0, dy: 2)
        glass.backgroundColor = NSColor.ink(0xFFFFFF, 0.052).cgColor
        glass.cornerRadius = glass.bounds.midY
        layer?.addSublayer(glass)
        selection.colors = [0.154, 0.095, 0.074].map { NSColor.ink(0xFFFFFF, $0).cgColor }
        selection.borderWidth = 0.5
        selection.borderColor = NSColor.ink(0xFFFFFF, 0.08).cgColor
        selection.frame = CGRect(x: 1, y: 4, width: slotWidth - 2, height: bounds.height - 8)
        selection.cornerRadius = selection.bounds.midY
        layer?.addSublayer(selection)
        codex.image = Self.codexSymbol
        let pages = [(todos, Page.todos), (shelf, .shelf), (codex, .codex)]
        for (index, (button, page)) in pages.enumerated() {
            button.frame = .init(x: CGFloat(index) * slotWidth, y: 0, width: slotWidth, height: bounds.height)
            button.highlightInset = .init(width: 1, height: 4)
            button.onPress = { [weak self] in self?.onSelect?(page) }
            addSubview(button)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    func update(page: Page, tasks: Int, files: Int) {
        if counts.0 != tasks { count(tasks, for: todos, title: "待办") }
        if counts.1 != files { count(files, for: shelf, title: "文件、截图与剪贴板") }
        counts = (tasks, files)
        guard page != selectedPage else { return }
        let previous = selectedPage
        selectedPage = page
        let active = page == .codex ? codex : (page == .todos ? todos : shelf)
        for button in [todos, shelf, codex] {
            button.iconOpacity = button === active ? 0.87 : 0.6
            button.setAccessibilitySelected(button === active)
        }

        let start = selection.presentation()?.position.x ?? selection.position.x
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        selection.removeAnimation(forKey: "slide")
        selection.position.x = active.frame.midX
        if previous != nil, window?.isVisible == true, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let slide = CABasicAnimation(keyPath: "position.x")
            slide.fromValue = start
            slide.toValue = selection.position.x
            // Spread movement over the whole slide. A very long ease-out
            // produced identical pixels before the indicator actually stopped.
            slide.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.65, 0.4, 1)
            slide.duration = 0.18
            selection.add(slide, forKey: "slide")
        }
        CATransaction.commit()
    }

    // A monochrome vector at the same optical size as the adjacent SF Symbols.
    private static let codexSymbol = NSImage(size: .init(width: 18, height: 16), flipped: true) { _ in
        let transform = NSAffineTransform()
        transform.translateX(by: 0.2, yBy: 0)
        transform.scale(by: 0.8)
        transform.concat()
        let cloud = NSBezierPath()
        cloud.move(to: .init(x: 6, y: 17))
        cloud.curve(to: .init(x: 4.6, y: 6.2), controlPoint1: .init(x: -0.6, y: 16.6), controlPoint2: .init(x: -1.2, y: 8))
        cloud.curve(to: .init(x: 14.4, y: 3.6), controlPoint1: .init(x: 5.3, y: 1.5), controlPoint2: .init(x: 11, y: 0.5))
        cloud.curve(to: .init(x: 20.3, y: 10.4), controlPoint1: .init(x: 18.9, y: 3.1), controlPoint2: .init(x: 21.8, y: 6.6))
        cloud.curve(to: .init(x: 15.4, y: 17.1), controlPoint1: .init(x: 21.6, y: 14), controlPoint2: .init(x: 19.2, y: 17.2))
        cloud.curve(to: .init(x: 6, y: 17), controlPoint1: .init(x: 13.1, y: 19.1), controlPoint2: .init(x: 8.1, y: 19.1))
        cloud.close()
        NSColor.mainInk.setFill()
        cloud.fill()
        let prompt = NSBezierPath()
        prompt.move(to: .init(x: 6.7, y: 7.5))
        prompt.line(to: .init(x: 9, y: 10.5))
        prompt.line(to: .init(x: 6.7, y: 13.5))
        prompt.move(to: .init(x: 11.9, y: 13))
        prompt.line(to: .init(x: 15.7, y: 13))
        prompt.lineWidth = 1.7
        prompt.lineCapStyle = .round
        prompt.lineJoinStyle = .round
        NSColor.ink(0x101010).setStroke()
        prompt.stroke()
        return true
    }

    private func count(_ value: Int, for button: ActionButton, title: String) {
        let hint = value > 0 ? "\(title)（\(value) 项）" : title
        button.toolTip = hint
        button.setAccessibilityLabel(hint)
        guard value > 0 else { button.countText = nil; return }
        let font: NSFont
        switch value {
        case 1...9: font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        case 10...99: font = .systemFont(ofSize: 9.5, weight: .medium, width: .compressed)
        default: font = .systemFont(ofSize: 8, weight: .medium, width: .compressed)
        }
        button.countText = NSAttributedString(string: value > 99 ? "99+" : String(value),
            attributes: [.font: font, .foregroundColor: NSColor.quietInk])
    }
}
