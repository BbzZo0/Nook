import AppKit

/// The compact thumbnail stays passive. Only an expanded dashboard owns actions.
final class ArtworkView: Canvas {
    private let photo = CALayer()
    private(set) var image: CGImage?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.borderColor = NSColor.white.withAlphaComponent(0.17).cgColor
        photo.contentsGravity = .resizeAspectFill
        layer?.addSublayer(photo)
    }
    required init?(coder: NSCoder) { fatalError() }
    weak var musicOwner: Dashboard?
    private var pressedRevision: UInt?

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard musicOwner != nil, image != nil, let hit = super.hitTest(point),
              NSBezierPath(roundedRect: frame, xRadius: frame.width*0.19, yRadius: frame.height*0.19).contains(point)
        else { return nil }
        return hit
    }
    override func resetCursorRects() {
        if musicOwner != nil, image != nil { addCursorRect(bounds, cursor: .pointingHand) }
    }
    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { rightMouseDown(with: event) }
        else { pressedRevision = musicOwner?.media.itemRevision }
    }
    override func mouseUp(with event: NSEvent) {
        defer { pressedRevision = nil }
        guard let pressedRevision, pressedRevision == musicOwner?.media.itemRevision,
              bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        _ = accessibilityPerformPress()
    }
    override func rightMouseDown(with event: NSEvent) {
        pressedRevision = nil
        musicOwner?.chooseOutput(from: self)
    }
    override func accessibilityPerformPress() -> Bool {
        guard let owner = musicOwner, owner.island?.expanded == true, image != nil else { return false }
        if let player = owner.media.runningPlayer() {
            if NSApp.isActive { NSApp.yieldActivation(to: player) }
            if player.activate(options: []) { return true }
        }
        if !owner.showingNotice { owner.notice("暂时无法打开当前播放器") }
        return false
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.cornerRadius = bounds.width * 0.19
        photo.frame = bounds
        CATransaction.commit()
    }

    func update(_ media: Media) {
        guard image !== media.artwork else { return }
        let visible = window?.occlusionState.contains(.visible) == true &&
            window?.isOnActiveSpace == true && !isHiddenOrHasHiddenAncestor && superview?.alphaValue != 0
        setArtwork(media.artwork, animated: visible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                   backwards: media.artworkBackwards)
    }

    func finishTransition() {
        layer?.removeAnimation(forKey: "transition")
        photo.removeAnimation(forKey: "arrival")
    }

    func setArtwork(_ value: CGImage?, animated: Bool = false, backwards: Bool = false) {
        guard value !== image else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if animated, value != nil, image != nil, bounds.width > 0 {
            // Dissolve the previous thumbnail in a stationary frame. Only the
            // arriving photo moves, with enough overscan to fill both edges.
            let compact = bounds.width < 32
            let travel: CGFloat = compact ? 0.045 : 0.075
            let duration = compact ? 0.30 : 0.40
            let fade = CATransition()
            fade.type = .fade
            fade.duration = duration * 0.78
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer?.add(fade, forKey: "transition")
            let scale = 1 + 2 * travel
            var start = CATransform3DMakeScale(scale, scale, 1)
            start.m41 = (backwards ? -1 : 1) * bounds.width * travel
            let arrive = CABasicAnimation(keyPath: "transform")
            arrive.fromValue = start
            arrive.toValue = CATransform3DIdentity
            arrive.duration = duration
            arrive.timingFunction = CAMediaTimingFunction(controlPoints: 0.31, 0.16, 0.23, 1)
            photo.add(arrive, forKey: "arrival")
        } else {
            finishTransition()
        }
        if musicOwner != nil, (value == nil) != (image == nil) {
            pressedRevision = nil
            toolTip = value == nil ? nil : "返回播放器 · 右键切换声音输出"
            setAccessibilityElement(value != nil)
            setAccessibilityRole(.button)
            setAccessibilityLabel("返回当前播放器")
            window?.invalidateCursorRects(for: self)
        }
        image = value
        photo.contents = value
        layer?.borderWidth = value == nil ? 0 : 0.5
        CATransaction.commit()
    }
}

/// Five small, centered bands. Only their heights reflect the player's signal.
final class LevelsView: Canvas {
    var innerRadius: CGFloat? { didSet { if oldValue != innerRadius { needsDisplay = true } } }
    var small: Bool { innerRadius != nil }
    private(set) var value: UInt64 = 0
    func show(_ next: UInt64) {
        guard next != value else { return }
        let previous = value
        value = next
        if !needsDisplay && changesAppearance(from: previous, to: next, scale: window?.backingScaleFactor ?? 1) {
            needsDisplay = true
        }
    }

    // Keep the original samples. Only paint changes visible at this display's scale.
    func changesAppearance(from previous: UInt64, to next: UInt64, scale: CGFloat) -> Bool {
        if (previous == 0) != (next == 0) { return true }
        let bars = metrics(scale)
        return (0..<5).contains {
            height(previous, $0, scale, bars) != height(next, $0, scale, bars)
        }
    }

    struct Metrics {
        let width, pitch, peak: CGFloat
        var edgePeak: CGFloat? = nil

        func limit(_ band: Int) -> CGFloat {
            band == 0 || band == 4 ? (edgePeak ?? peak) : peak
        }
    }

    func metrics(_ scale: CGFloat) -> Metrics {
        guard let innerRadius else {
            let width: CGFloat = scale > 1 ? 2.5 : 2
            return Metrics(width: width, pitch: min(4.5, (bounds.width-width)/4), peak: min(16, bounds.height-4))
        }
        // On 1x displays leave a dark pixel between adjacent bars. Shorter
        // outer bars follow the curve instead of crowding the moving stroke.
        if scale == 1 && (6.5..<8).contains(innerRadius) {
            return Metrics(width: 1, pitch: bounds.midX.rounded() == bounds.midX ? 2.25 : 2,
                           peak: 6, edgePeak: 4)
        }
        // Fit all five full-height bars inside the innermost stroke for every
        // rotation angle. Round the maximum down so pixel snapping can't bridge the gap.
        let space = max(1, innerRadius - 1.5)
        let factor = min(1, space / hypot(2 * 2.65 + 0.75, 4.5))
        return Metrics(width: 1.5 * factor, pitch: 2.65 * factor, peak: floor(9 * factor * scale) / scale)
    }

    private func height(_ samples: UInt64, _ band: Int, _ scale: CGFloat, _ bars: Metrics) -> CGFloat {
        let level = CGFloat((samples >> (8 * band)) & 255) / 255
        return ((bars.width + (bars.limit(band)-bars.width)*level) * scale).rounded() / scale
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let scale = window?.backingScaleFactor ?? 1
        let bars = metrics(scale)
        let width = bars.width
        NSColor.white.withAlphaComponent(value == 0 ? 0.36 : 0.78).setFill()
        for i in 0..<5 {
            let height = height(value, i, scale, bars)
            let rect = CGRect(x: bounds.midX + CGFloat(i-2)*bars.pitch - width/2,
                              y: bounds.midY - height/2, width: width, height: height)
            NSBezierPath(roundedRect: rect, xRadius: width/2, yRadius: width/2).fill()
        }
    }
}

final class Capsule: Canvas {
    let cover = ArtworkView()
    let completion = CompletionMark(frame: .zero)
    let levels = LevelsView()
    let battery = ChargeView(compact: true)
    var cutout: CGFloat = 0 {
        didSet {
            guard oldValue != cutout else { return }
            needsLayout = true
            needsDisplay = true
        }
    }
    private var hasMedia = false
    var counts = (0, 0) {
        didSet {
            guard counts != oldValue else { return }
            needsDisplay = true
            setAccessibilityLabel("Nook，待办 \(counts.0) 项，暂存 \(counts.1) 项")
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        addSubview(cover)
        addSubview(battery)
        levels.isHidden = true
        levels.wantsLayer = true
        addSubview(levels)
        addSubview(completion)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let size = min(28, bounds.height-8)
        let padding: CGFloat = cutout > 0 ? round((bounds.width-cutout)/4 - size/2) : 9
        let slot = CGRect(x: padding, y: (bounds.height-size)/2, width: size, height: size)
        cover.frame = slot
        battery.frame = slot.offsetBy(dx: bounds.width - 2 * slot.midX, dy: 0)
        levels.frame = battery.frame
        // Give both layers the same origin, even on a slot with an odd pixel width.
        completion.frame = battery.frame
        fitIndicators()
    }

    private func fitIndicators() {
        completion.insideBattery = battery.charge != nil
        if completion.activity == .working {
            levels.innerRadius = completion.workingRadius - CompletionMark.stroke/2
        } else if battery.charge != nil {
            levels.innerRadius = ChargeView.compactRadius(battery.bounds.size) - ChargeView.stroke/2
        } else {
            levels.innerRadius = nil
        }
    }

    func update(_ media: Media) {
        hasMedia = media.artwork != nil || media.track.playing != nil
        cover.update(media)
        fitIndicators()
        levels.isHidden = !hasMedia || completion.count > 0 || completion.activity == .waiting || !media.rhythmEnabled
        battery.emptyCenter = levels.isHidden && completion.count == 0 && completion.activity == nil
        if levels.isHidden || media.track.playing != true { levels.show(0) }
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        guard completion.count == 0, completion.activity == nil, !hasMedia, counts != (0, 0) else { return }
        let notched = cutout > 0
        func drawCount(_ name: String, _ count: Int, _ center: CGFloat) {
            guard count > 0 else { return }
            let word = NSMutableAttributedString(string: name + " ", attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.quietInk])
            word.append(NSAttributedString(string: count > 99 ? "99+" : String(count), attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.mainInk]))
            word.draw(at: .init(x: round(center-word.size().width/2), y: round(bounds.midY-word.size().height/2)))
        }
        if notched && battery.charge != nil {
            if counts.0 > 0 { drawCount("待办", counts.0, cover.frame.midX) }
            else { drawCount("暂存", counts.1, cover.frame.midX) }
        } else if notched || (counts.0 > 0 && counts.1 > 0) {
            drawCount("待办", counts.0, notched ? cover.frame.midX : bounds.midX-32)
            drawCount("暂存", counts.1, notched ? completion.frame.midX : bounds.midX+32)
        } else {
            drawCount("待办", counts.0, bounds.midX)
            drawCount("暂存", counts.1, bounds.midX)
        }
    }
}

/// One status mark shared by the compact slot, Codex tab and conversation rows.
final class CompletionMark: Canvas {
    private static let check = symbol("checkmark.circle", 13, .ink(0xE2E4E6))
    private var ring: CAShapeLayer?
    static let stroke: CGFloat = 1.35
    var workingRadius: CGFloat {
        if insideBattery {
            return max(1, min(7.5, ChargeView.compactRadius(bounds.size) - 2.8))
        }
        return max(1, min(10, bounds.width/2-1.5))
    }
    var insideBattery = false {
        didSet {
            guard insideBattery != oldValue else { return }
            needsLayout = true
            needsDisplay = true
        }
    }
    var count = 0 { didSet { if count != oldValue { update() } } }
    var activity: CodexActivity? { didSet { if activity != oldValue { update() } } }
    var visible = true { didSet { if visible != oldValue { refreshMotion() } } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        setAccessibilityRole(.staticText)
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); refreshMotion() }

    private func update() {
        setAccessibilityElement(count > 0 || activity != nil)
        setAccessibilityLabel(count > 0 ? "Codex 有 \(count) 个会话待查看" : activity?.label)
        if count == 0, activity == .working, ring == nil {
            let arc = CAShapeLayer()
            arc.fillColor = nil
            arc.strokeColor = NSColor.ink(0xEBEDF1, 0.78).cgColor
            arc.lineCap = .round
            arc.lineWidth = Self.stroke
            arc.contentsScale = 2
            layer?.addSublayer(arc)
            ring = arc
        }
        needsDisplay = true
        needsLayout = true
        superview?.needsDisplay = true
        refreshMotion()
    }

    override func layout() {
        super.layout()
        guard let ring else { return }
        let path = CGMutablePath()
        let radius = workingRadius
        path.addArc(center: .init(x: bounds.midX, y: bounds.midY), radius: radius,
                    startAngle: -.pi/2, endAngle: .pi * 1.05, clockwise: false)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.frame = bounds
        ring.path = path
        CATransaction.commit()
        refreshMotion()
    }

    func refreshMotion() {
        guard let ring else { return }
        let active = count == 0 && activity == .working
        ring.isHidden = !active
        guard active, visible, window?.isVisible == true, !isHiddenOrHasHiddenAncestor,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            ring.removeAnimation(forKey: "working")
            return
        }
        guard ring.animation(forKey: "working") == nil else { return }
        let turn = CABasicAnimation(keyPath: "transform.rotation.z")
        turn.byValue = 2 * Double.pi
        turn.duration = 3.8
        turn.repeatCount = .infinity
        ring.add(turn, forKey: "working")
    }

    // SF Symbols can round their ink origin independently of the destination
    // rectangle. Trace the nested mark around the charge ring's exact center.
    private func drawBatteryCheck() {
        let x = bounds.midX, y = bounds.midY
        let path = NSBezierPath(ovalIn: CGRect(x: x-5, y: y-5, width: 10, height: 10))
        path.move(to: CGPoint(x: x-2.3, y: y-0.1))
        path.line(to: CGPoint(x: x-0.6, y: y+1.7))
        path.line(to: CGPoint(x: x+2.3, y: y-1.7))
        path.lineWidth = 1.2
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        NSColor.ink(0xE2E4E6).setStroke()
        path.stroke()
    }

    override func draw(_ dirtyRect: NSRect) {
        if count > 0 && insideBattery {
            drawBatteryCheck()
        } else if count > 0 {
            let side: CGFloat = bounds.width <= 16 ? min(13, bounds.width) : 17
            Self.check?.draw(in: CGRect(x: bounds.midX - side/2, y: bounds.midY - side/2,
                                       width: side, height: side), from: .zero, operation: .sourceOver,
                            fraction: 1, respectFlipped: true, hints: nil)
        } else if activity == .waiting {
            let d: CGFloat = insideBattery || bounds.width <= 16 ? 6 : 8
            NSColor.ink(0xFFBA5E).setFill()
            NSBezierPath(ovalIn: CGRect(x: bounds.midX-d/2, y: bounds.midY-d/2, width: d, height: d)).fill()
        }
    }
}
