import AppKit

/// Both covers can return to the player. The expanded one also supports favorites.
final class ArtworkView: Canvas {
    private let photo = CALayer()
    var timing = 1.0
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
    weak var compactOwner: Island?
    private var owner: Island? { musicOwner?.island ?? compactOwner }
    private var interactive: Bool {
        guard image != nil, let owner else { return false }
        return owner.expanded == (musicOwner != nil)
    }
    private var firstClick: UInt?
    private var heart: CALayer?

    func cancelPress() {
        firstClick = nil
        pressedRevision = nil
        dismissHeart()
    }

    private func dismissHeart() {
        guard let heart else { return }
        self.heart = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        heart.removeAllAnimations()
        heart.removeFromSuperlayer()
        CATransaction.commit()
    }

    func showHeart() {
        guard image != nil, heart == nil, let layer,
              let icon = symbol("heart.fill", 21, .white),
              let pixels = icon.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        let veil = CALayer()
        let glyph = CALayer()
        let duration = 0.80 * timing
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Always leave a transparent model layer, even if the main thread is
        // busy when the compositor finishes the fade.
        veil.opacity = 0
        veil.frame = bounds
        veil.backgroundColor = NSColor.black.withAlphaComponent(0.27).cgColor
        glyph.contents = pixels
        glyph.contentsGravity = .resizeAspect
        glyph.contentsScale = window?.backingScaleFactor ?? 2
        glyph.bounds.size = icon.size
        glyph.position = .init(x: bounds.midX, y: bounds.midY)
        veil.addSublayer(glyph)
        layer.addSublayer(veil)
        heart = veil
        CATransaction.setCompletionBlock { [weak self, weak veil] in
            guard let self, let veil, self.heart === veil else { return }
            self.dismissHeart()
        }
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0, 1, 1, 0]
        fade.keyTimes = [0, 0.21, 0.58, 1]
        fade.timingFunctions = [.init(name: .easeInEaseOut), .init(name: .linear), .init(name: .easeInEaseOut)]
        fade.duration = duration
        veil.add(fade, forKey: "fade")
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            // Only the glyph moves. Scaling the dark backing as well makes the
            // cover edges flash during the pulse.
            let pulse = CAKeyframeAnimation(keyPath: "transform.scale")
            pulse.values = [0.86, 1.045, 1]
            pulse.keyTimes = [0, 0.54, 1]
            pulse.timingFunctions = [.init(name: .easeOut), .init(name: .easeInEaseOut)]
            pulse.duration = duration * 0.48
            glyph.add(pulse, forKey: "pulse")
        }
        CATransaction.commit()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard interactive, let hit = super.hitTest(point) else { return nil }
        return NSBezierPath(roundedRect: frame, xRadius: artRadius, yRadius: artRadius).contains(point) ? hit : nil
    }
    override func resetCursorRects() {
        if interactive { addCursorRect(bounds, cursor: .pointingHand) }
    }
    override func mouseDown(with event: NSEvent) {
        guard interactive, let owner else { return }
        if event.modifierFlags.contains(.control) { rightMouseDown(with: event); return }
        owner.beginCoverPress()
        if event.clickCount == 1 { firstClick = nil }
        pressedRevision = owner.media.itemRevision
    }
    override func mouseUp(with event: NSEvent) {
        defer { pressedRevision = nil }
        guard let pressedRevision, interactive, let owner, pressedRevision == owner.media.itemRevision,
              bounds.contains(convert(event.locationInWindow, from: nil)) else {
            firstClick = nil
            return
        }
        if event.clickCount == 2 {
            guard firstClick == pressedRevision else { return }
            firstClick = nil
            musicOwner?.favoriteCurrent()
        } else if event.clickCount == 1 {
            if musicOwner == nil {
                _ = owner.revealPlayer()
            } else {
                firstClick = pressedRevision
                owner.schedulePlayerOpen()
            }
        }
    }
    override func rightMouseDown(with event: NSEvent) {
        cancelPress()
        owner?.beginCoverPress()
        if let musicOwner { musicOwner.chooseOutput(from: self) }
        else { compactOwner?.showMenu() }
    }
    override func accessibilityPerformPress() -> Bool {
        guard interactive, let owner else { return false }
        owner.beginCoverPress()
        return owner.revealPlayer()
    }

    var artRadius: CGFloat { musicOwner == nil ? min(4.8, bounds.width * 0.22) : bounds.width * 0.19 }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.cornerRadius = artRadius
        photo.frame = bounds
        CATransaction.commit()
    }

    private var itemRevision: UInt?
    func update(_ media: Media) {
        if itemRevision != media.itemRevision {
            itemRevision = media.itemRevision
            cancelPress()
        }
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
        owner?.surface.stopCoverMotion()
        if value == nil { dismissHeart() }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if animated, value != nil, image != nil, bounds.width > 0 {
            // Dissolve the previous thumbnail in a stationary frame. Only the
            // arriving photo moves, with enough overscan to fill both edges.
            let compact = bounds.width < 32
            let travel: CGFloat = compact ? 0.045 : 0.075
            let duration = (compact ? 0.30 : 0.40) * timing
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
        if owner != nil, (value == nil) != (image == nil) {
            cancelPress()
            toolTip = musicOwner != nil && value != nil ? "单击返回播放器 · 双击喜欢 · 右键收藏与声音输出" : nil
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
        let bars = metrics
        return (0..<5).contains {
            height(previous, $0, scale, bars) != height(next, $0, scale, bars)
        }
    }

    struct Metrics {
        let width, pitch, peak: CGFloat
    }

    // The status slot is shared in time, never in space. Keep all five bands
    // the same size, even if a headset is connected or Codex is running.
    var metrics: Metrics {
        Metrics(width: 2, pitch: min(4, max(0, bounds.width - 2) / 4), peak: min(15, max(2, bounds.height - 4)))
    }

    private func height(_ samples: UInt64, _ band: Int, _ scale: CGFloat, _ bars: Metrics) -> CGFloat {
        let level = CGFloat((samples >> (8 * band)) & 255) / 255
        return ((bars.width + (bars.peak-bars.width)*level) * scale).rounded() / scale
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let scale = window?.backingScaleFactor ?? 1
        let bars = metrics
        let width = bars.width
        NSColor.white.withAlphaComponent(value == 0 ? 0.36 : 0.88).setFill()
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
    let completion = CompletionMark(frame: .zero, compact: true)
    var completionEffect: NoticeEffect = .signature
    let levels = LevelsView()
    var side: CGFloat = 44 {
        didSet {
            guard oldValue != side else { return }
            needsLayout = true
            needsDisplay = true
        }
    }
    private enum Status: Equatable { case idle, levels, activity(CodexActivity), complete }
    private var status: Status = .idle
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
        levels.isHidden = true
        levels.wantsLayer = true
        addSubview(levels)
        addSubview(completion)
    }
    required init?(coder: NSCoder) { fatalError() }

    var retraction: CGFloat = 0 {
        didSet {
            guard retraction != oldValue else { return }
            needsLayout = true
            if status == .idle { needsDisplay = true }
        }
    }

    override func layout() {
        super.layout()
        let size = max(0, min(22, bounds.height - 8))
        let slot = CGRect(x: round((side - size)/2 + retraction * side * 0.36),
                          y: (bounds.height-size)/2, width: size, height: size)
        cover.frame = slot
        let right = slot.offsetBy(dx: bounds.width - 2 * slot.midX, dy: 0)
        levels.frame = right
        completion.frame = right
    }

    func update(_ media: Media) {
        hasMedia = media.artwork != nil || media.track.playing != nil
        cover.update(media)
        let next: Status
        if completion.count > 0 { next = .complete }
        else if let activity = completion.activity { next = .activity(activity) }
        else { next = hasMedia && media.rhythmEnabled ? .levels : .idle }

        // Hiding the meter also stops audio sampling when no other screen needs it.
        levels.isHidden = next != .levels
        if levels.isHidden || media.track.playing != true { levels.show(0) }
        if next != status {
            let previous = status
            status = next
            levels.layer?.removeAnimation(forKey: "status")
            completion.cancelArrival()
            if next != .idle, alphaValue > 0, window?.occlusionState.contains(.visible) == true,
               !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                if next == .complete {
                    completion.showSunrise(afterOrbit: previous == .activity(.working), timing: cover.timing,
                                           effect: completionEffect)
                } else {
                    let fade = IslandMotion.change("opacity", from: 0.25, to: 1)
                    fade.duration = 0.18 * cover.timing
                    fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    (next == .levels ? levels.layer : completion.layer)?.add(fade, forKey: "status")
                }
            }
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard status == .idle, !hasMedia, counts != (0, 0) else { return }
        func drawCount(_ icon: String, _ count: Int, _ center: CGFloat) {
            guard count > 0, let image = symbol(icon, 10, .quietInk) else { return }
            let digits = NSAttributedString(string: count > 99 ? "99+" : String(count), attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium), .foregroundColor: NSColor.mainInk])
            let size = digits.size()
            let x = round(center - (image.size.width + 2 + size.width)/2)
            let point = CGPoint(x: x, y: round(bounds.midY-image.size.height/2))
            image.draw(in: CGRect(origin: point, size: image.size), from: .zero,
                       operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            digits.draw(at: .init(x: x + image.size.width + 2, y: round(bounds.midY-size.height/2)))
        }
        drawCount("checklist", counts.0, cover.frame.midX)
        drawCount("tray", counts.1, completion.frame.midX)
    }
}

/// One status mark shared by the compact slot, Codex tab and conversation rows.
final class CompletionMark: Canvas {
    private static let silver = NSColor.ink(0xD1D5DD)
    private let compact: Bool
    private var electrons: [CALayer] = []
    private var animatedBounds = CGRect.null
    private var retiringOrbit: CAShapeLayer?
    var count = 0 { didSet { if count != oldValue { update() } } }
    var activity: CodexActivity? { didSet { if activity != oldValue { update() } } }
    var visible = true { didSet { if visible != oldValue { refreshMotion() } } }

    init(frame: CGRect, compact: Bool = false) {
        self.compact = compact
        super.init(frame: frame)
        wantsLayer = true
        setAccessibilityRole(.staticText)
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); observeMotion() }
    override func viewDidHide() { super.viewDidHide(); stopMotion(); cancelArrival() }
    override func viewDidUnhide() { super.viewDidUnhide(); refreshMotion() }
    override func layout() { super.layout(); refreshMotion() }

    private var working: Bool { count == 0 && activity == .working }
    private var unit: CGFloat { min(compact ? 18 : 24, bounds.width, bounds.height) / 24 }

    private func update() {
        setAccessibilityElement(count > 0 || activity != nil)
        setAccessibilityLabel(count > 0 ? "Codex 有 \(count) 个会话待查看" : activity?.label)
        needsDisplay = true
        observeMotion()
    }

    private func observeMotion() {
        let display = NSWorkspace.shared.notificationCenter
        let options = NSWorkspace.accessibilityDisplayOptionsDidChangeNotification
        let occlusion = NSWindow.didChangeOcclusionStateNotification
        display.removeObserver(self, name: options, object: nil)
        NotificationCenter.default.removeObserver(self, name: occlusion, object: nil)
        if working, let window {
            display.addObserver(self, selector: #selector(motionChanged), name: options, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(motionChanged), name: occlusion, object: window)
        }
        refreshMotion()
    }

    @objc private func motionChanged(_ notification: Notification) { refreshMotion() }

    // Both the fixed stroke and its moving highlight use this exact path.
    // Offset the second start by a half-turn so the dots never meet at a crossing.
    private func orbit(_ index: Int) -> CGPath {
        let transform = CGAffineTransform(translationX: bounds.midX, y: bounds.midY)
            .rotated(by: index == 0 ? .pi / 4 : 3 * .pi / 4)
            .scaledBy(x: 4.15 * unit, y: 9.7 * unit)
        // End exactly at the start without a closeSubpath segment. Core Animation
        // assigns that zero-length segment a slice of the loop, causing a pause.
        let path = CGMutablePath()
        path.addArc(center: .zero, radius: 1, startAngle: 0, endAngle: 2 * .pi,
                    clockwise: false, transform: transform)
        return path
    }

    private func stopMotion() {
        guard !electrons.isEmpty else { return }
        for dot in electrons {
            dot.removeAnimation(forKey: "orbit")
            dot.removeFromSuperlayer()
        }
        electrons.removeAll()
        animatedBounds = .null
    }

    func cancelArrival() {
        retiringOrbit?.removeFromSuperlayer()
        retiringOrbit = nil
        layer?.removeAnimation(forKey: "status")
    }

    func showSunrise(afterOrbit: Bool, timing: Double, effect: NoticeEffect = .signature) {
        cancelArrival()
        guard effect != .still, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              count > 0, visible, !isHiddenOrHasHiddenAncestor, !bounds.isEmpty,
              let layer, let parent = superview?.layer else { return }
        if effect == .fade {
            let fade = IslandMotion.change("opacity", from: 0, to: 1)
            fade.duration = 0.32 * timing
            fade.timingFunction = IslandPreferences.pageCurve
            layer.add(fade, forKey: "status")
            return
        }
        let delay = afterOrbit ? 0.125 * timing : 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if afterOrbit {
            let tracks = CAShapeLayer()
            let path = CGMutablePath()
            for i in 0...1 { path.addPath(orbit(i)) }
            tracks.path = path
            tracks.frame = frame
            tracks.contentsScale = window?.backingScaleFactor ?? 2
            tracks.fillColor = nil
            tracks.strokeColor = Self.silver.cgColor
            tracks.lineWidth = max(0.95, unit * 1.65)
            tracks.opacity = 0
            retiringOrbit = tracks
            parent.addSublayer(tracks)
            CATransaction.setCompletionBlock { [weak self, weak tracks] in
                guard let self, let tracks, self.retiringOrbit === tracks else { return }
                tracks.removeFromSuperlayer()
                self.retiringOrbit = nil
            }
            let retire = IslandMotion.group([
                IslandMotion.change("transform.scale", from: 1, to: 0.76),
                IslandMotion.change("opacity", from: 0.74, to: 0)
            ], duration: delay)
            tracks.add(retire, forKey: "retire")
        }
        // AppKit often anchors backing layers at the top left. Keep the
        // sunrise centered on the old orbit throughout its small lift.
        let scale: CGFloat = 0.82
        var start = CATransform3DMakeScale(scale, scale, 1)
        start.m41 = (0.5 - layer.anchorPoint.x) * bounds.width * (1 - scale)
        start.m42 = (0.5 - layer.anchorPoint.y) * bounds.height * (1 - scale) + 2
        let rise = IslandMotion.group([
            IslandMotion.change("transform", from: start, to: CATransform3DIdentity),
            IslandMotion.change("opacity", from: 0, to: 1)
        ], duration: 0.52 * timing, curve: IslandPreferences.openingCurve)
        rise.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + delay
        rise.fillMode = .backwards
        layer.add(rise, forKey: "status")
    }

    func refreshMotion() {
        if !visible || window == nil || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            cancelArrival()
        }
        guard working, visible, !bounds.isEmpty, !isHiddenOrHasHiddenAncestor, let layer,
              let window, window.isVisible, window.occlusionState.contains(.visible),
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            stopMotion()
            return
        }
        guard animatedBounds != bounds else { return }
        stopMotion()
        animatedBounds = bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let start = layer.convertTime(CACurrentMediaTime(), from: nil)
        let duration = 4.2
        for index in 0...1 {
            let dot = CALayer()
            let size = max(1.6, 3.6 * unit)
            dot.bounds = CGRect(x: 0, y: 0, width: size, height: size)
            dot.cornerRadius = size / 2
            dot.backgroundColor = Self.silver.cgColor
            dot.contentsScale = window.backingScaleFactor
            let travel = CAKeyframeAnimation(keyPath: "position")
            let path = orbit(index)
            travel.path = path
            travel.duration = duration
            dot.position = path.currentPoint

            // Project depth with opposite phases. Only the two highlights move.
            func depth(_ key: String, far: CGFloat) -> CAKeyframeAnimation {
                let effect = CAKeyframeAnimation(keyPath: key)
                effect.values = index == 0 ? [1, far, 1] : [far, 1, far]
                effect.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: 2)
                effect.duration = duration
                return effect
            }
            let loop = CAAnimationGroup()
            loop.animations = [travel, depth("opacity", far: 0.34), depth("transform.scale", far: 0.62)]
            loop.beginTime = start
            loop.duration = duration
            loop.repeatCount = .infinity
            layer.addSublayer(dot)
            dot.add(loop, forKey: "orbit")
            electrons.append(dot)
        }
    }

    // The static glyphs share the orbit's centered 24-point drawing space.
    private static let sunrise: CGPath = {
        let path = CGMutablePath()
        path.addArc(center: CGPoint(x: 12, y: 15.7), radius: 6.4, startAngle: .pi, endAngle: 2 * .pi, clockwise: false)
        path.closeSubpath()
        return path
    }()
    private static let rays: CGPath = {
        let path = CGMutablePath()
        path.addLines(between: [.init(x: 2, y: 15.8), .init(x: 22, y: 15.8)])
        path.addLines(between: [.init(x: 6.4, y: 19.7), .init(x: 17.6, y: 19.7)])
        path.addLines(between: [.init(x: 12, y: 3.9), .init(x: 12, y: 6.3)])
        path.addLines(between: [.init(x: 4.2, y: 7.1), .init(x: 5.85, y: 8.8)])
        path.addLines(between: [.init(x: 19.8, y: 7.1), .init(x: 18.15, y: 8.8)])
        return path
    }()
    private static let brackets: CGPath = {
        let path = CGMutablePath()
        path.addLines(between: [.init(x: 7.5, y: 4), .init(x: 4, y: 4), .init(x: 4, y: 20), .init(x: 7.5, y: 20)])
        path.addLines(between: [.init(x: 16.5, y: 4), .init(x: 20, y: 4), .init(x: 20, y: 20), .init(x: 16.5, y: 20)])
        return path
    }()
    private static let pixelMessage: CGPath = {
        // Keep the stepped corners, tail and counters even at toolbar size.
        let path = CGMutablePath()
        func contour(_ points: [(CGFloat, CGFloat)]) {
            path.addLines(between: points.map { CGPoint(x: $0.0, y: $0.1 - 1.5) })
            path.closeSubpath()
        }
        contour([(4,4), (20,4), (20,6), (22,6), (22,17), (20,17), (20,19), (13,19),
                 (13,21), (10,21), (10,23), (6,23), (6,19), (4,19), (4,17), (2,17), (2,6), (4,6)])
        contour([(5,7), (5,16), (9,16), (9,19), (10,19), (10,18), (12,18), (12,16), (19,16), (19,7)])
        for x in [7, 11, 15] {
            path.addRect(CGRect(x: CGFloat(x), y: 8.75, width: 2, height: 2.5))
        }
        return path
    }()

    override func draw(_ dirtyRect: NSRect) {
        guard !bounds.isEmpty, count > 0 || activity != nil,
              let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.setFillColor(Self.silver.cgColor)
        context.setStrokeColor(Self.silver.cgColor)
        if working {
            context.setLineWidth(max(0.95, unit * 1.65))
            for index in 0...1 {
                context.setAlpha(index == 0 ? 0.85 : 0.55)
                context.addPath(orbit(index))
                context.strokePath()
            }
            return
        }

        context.translateBy(x: bounds.midX - 12 * unit, y: bounds.midY - 12 * unit)
        context.scaleBy(x: unit, y: unit)
        context.setLineWidth(1.75)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        if count > 0 {
            context.addPath(Self.sunrise)
            context.fillPath()
            context.addPath(Self.rays)
            context.strokePath()
        } else if activity == .approval {
            context.addPath(Self.brackets)
            context.strokePath()
            context.setLineWidth(2.3)
            context.move(to: CGPoint(x: 12, y: 8))
            context.addLine(to: CGPoint(x: 12, y: 12.3))
            context.strokePath()
            context.fillEllipse(in: CGRect(x: 10.77, y: 15.17, width: 2.46, height: 2.46))
        } else if activity == .reply {
            context.addPath(Self.pixelMessage)
            context.fillPath(using: .evenOdd)
        }
    }
}
