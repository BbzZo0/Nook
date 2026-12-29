import AppKit
import QuartzCore

/// A wide mouse target around a two-point track. WindowServer interpolates
/// the elapsed portion between player events. No timer or display link.
final class Scrubber: Canvas {
    private let rail = CALayer()
    private let fill = CAGradientLayer()
    private let handle = CALayer()
    let inset: CGFloat = 5
    private var tracker: NSTrackingArea?
    private var hovered = false
    private var clock = PlaybackTime()
    private var revision: UInt = 0
    private(set) var preview: TimeInterval?
    private var lastX: CGFloat = 0
    private var fineDrag = false
    var isScrubbing: Bool { preview != nil }
    var onPreview: ((String?) -> Void)?
    var onSeek: ((TimeInterval, UInt) -> Void)?
    var active = false {
        didSet {
            guard active != oldValue else { return }
            if !active { hovered = false; cancelScrub() }
            render()
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        fill.anchorPoint = CGPoint(x: 0, y: 0.5)
        fill.colors = [NSColor.ink(0xFFFFFF, 0.52).cgColor, NSColor.ink(0xFFFFFF, 0.90).cgColor]
        fill.startPoint = .init(x: 0, y: 0.5)
        fill.endPoint = .init(x: 1, y: 0.5)
        fill.masksToBounds = true
        handle.backgroundColor = NSColor.ink(0xFAFAFA).cgColor
        handle.shadowColor = NSColor.black.cgColor
        handle.shadowOpacity = 0.38
        handle.shadowRadius = 2
        handle.shadowOffset = .init(width: 0, height: 1)
        [rail, fill, handle].forEach { layer?.addSublayer($0) }
        setAccessibilityRole(.slider)
        setAccessibilityLabel("播放进度")
        setAccessibilityHelp("拖动预览进度与歌词，按住 Option 可精调")
    }
    required init?(coder: NSCoder) { fatalError() }

    func update(_ value: PlaybackTime, revision: UInt) {
        let changed = self.revision != revision
        let wasSeekable = clock.seekable
        self.revision = revision
        clock = value
        if changed || !value.seekable { cancelScrub() }
        if wasSeekable != value.seekable {
            window?.invalidateCursorRects(for: self)
            setAccessibilityElement(value.seekable)
        }
        if active { render() }
    }

    private func render() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        fill.removeAnimation(forKey: "elapsed")
        handle.removeAnimation(forKey: "elapsed")
        guard active else { return }

        let wide = (hovered || isScrubbing) && clock.seekable
        let thickness: CGFloat = clock.available ? (wide ? 4 : 2) : 1
        let width = bounds.width - 2 * inset
        let y = floor(bounds.midY - thickness/2)
        rail.frame = .init(x: inset, y: y, width: width, height: thickness)
        rail.cornerRadius = thickness/2
        rail.backgroundColor = NSColor.ink(0xFFFFFF, clock.available ? (wide ? 0.24 : 0.15) : 0.075).cgColor
        fill.isHidden = !clock.available
        handle.isHidden = !wide
        guard clock.available else { return }

        let position = preview ?? clock.position()
        let start = width * (position / clock.duration)
        let advancing = !isScrubbing && clock.rate > 0 && position < clock.duration
        let end = advancing ? width : start
        fill.bounds = CGRect(x: 0, y: 0, width: end, height: thickness)
        fill.position = .init(x: inset, y: bounds.midY)
        fill.cornerRadius = thickness/2
        fill.opacity = wide ? 1 : 0.84
        let size: CGFloat = isScrubbing ? 10 : 8
        handle.bounds = CGRect(x: 0, y: 0, width: size, height: size)
        handle.position = .init(x: inset + end, y: bounds.midY)
        handle.cornerRadius = size/2

        guard advancing else { return }
        func animate(_ target: CALayer, key: String, offset: CGFloat) {
            let motion = CABasicAnimation(keyPath: key)
            motion.fromValue = start + offset
            motion.toValue = end + offset
            motion.duration = (clock.duration - position) / clock.rate
            motion.timingFunction = CAMediaTimingFunction(name: .linear)
            target.add(motion, forKey: "elapsed")
        }
        animate(fill, key: "bounds.size.width", offset: 0)
        if wide { animate(handle, key: "position.x", offset: inset) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard tracker == nil else { return }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        tracker = area
        addTrackingArea(area)
    }
    override func resetCursorRects() {
        if clock.seekable { addCursorRect(bounds, cursor: .pointingHand) }
    }
    override func mouseEntered(with event: NSEvent) { hovered = true; render() }
    override func mouseExited(with event: NSEvent) { hovered = false; render() }
    override func mouseDown(with event: NSEvent) {
        guard active, clock.seekable, !event.modifierFlags.contains(.control) else { super.mouseDown(with: event); return }
        fineDrag = false
        move(to: event)
    }
    override func mouseDragged(with event: NSEvent) { if isScrubbing { move(to: event) } }
    override func mouseUp(with event: NSEvent) {
        guard isScrubbing else { return }
        move(to: event)
        let target = preview
        preview = nil
        // Commit before restoring the live lyric, avoiding a flash of the previous line.
        if let target { onSeek?(target, revision) }
        onPreview?(nil)
        render()
    }

    private func move(to event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let width = bounds.width - 2 * inset
        guard width > 0 else { return }
        let fine = event.modifierFlags.contains(.option)
        // Once precision mode is used, continue relative to the last point
        // even when Option is released. Never jump back under the pointer.
        fineDrag = fineDrag || fine
        let seconds: Double
        if let preview, fineDrag {
            let speed = clock.duration / width / (fine ? 8 : 1)
            seconds = min(clock.duration, max(0, preview + (point.x - lastX) * speed))
        } else {
            seconds = clock.duration * min(1, max(0, (point.x - inset) / width))
        }
        lastX = point.x
        guard preview != seconds else { return }
        preview = seconds
        onPreview?(Self.format(seconds) + "  /  " + Self.format(clock.duration))
        render()
    }

    private func cancelScrub() {
        guard isScrubbing else { return }
        preview = nil
        onPreview?(nil)
    }

    static func format(_ value: TimeInterval) -> String {
        let t = Int(min(999_999_999, max(0, value)))
        if t >= 3600 { return String(format: "%d:%02d:%02d", t/3600, t/60%60, t%60) }
        return String(format: "%d:%02d", t/60, t%60)
    }

    override func accessibilityValue() -> Any? { preview ?? clock.position() }
    override func accessibilityMinValue() -> Any? { 0.0 }
    override func accessibilityMaxValue() -> Any? { clock.duration }
    override func accessibilityPerformIncrement() -> Bool { adjust(5) }
    override func accessibilityPerformDecrement() -> Bool { adjust(-5) }
    private func adjust(_ delta: Double) -> Bool {
        guard active, clock.seekable else { return false }
        onSeek?(min(clock.duration, max(0, clock.position()+delta)), revision)
        return true
    }
}
