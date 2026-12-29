import AppKit

struct HeadsetCharge: Equatable {
    let name: String
    let level: Int
}

/// The compact ring shares the status slot. Playback and Codex stay in front.
final class ChargeView: Canvas {
    private let compact: Bool
    var onPress: (() -> Void)?
    var onOutputs: (() -> Void)?
    var emptyCenter = false { didSet { if oldValue != emptyCenter { needsDisplay = true } } }
    var charge: HeadsetCharge? {
        didSet {
            guard charge != oldValue else { return }
            isHidden = charge == nil
            let description = charge.map { "\($0.name) · \($0.level)%" }
            toolTip = compact ? nil : description.map { $0 + " · 查看蓝牙设备，右键切换声音输出" }
            setAccessibilityLabel(description)
            needsDisplay = true
        }
    }
    init(compact: Bool) {
        self.compact = compact
        super.init(frame: .zero)
        isHidden = true
        setAccessibilityRole(compact ? .staticText : .button)
        if !compact { setAccessibilityHelp("查看蓝牙设备") }
        setAccessibilityElement(true)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { compact ? nil : super.hitTest(point) }
    override func resetCursorRects() {
        if !compact { addCursorRect(bounds, cursor: .pointingHand) }
    }
    override func mouseDown(with event: NSEvent) {
        if !compact {
            if event.modifierFlags.contains(.control) { onOutputs?() } else { onPress?() }
        }
    }
    override func rightMouseDown(with event: NSEvent) {
        onOutputs?()
    }
    override func accessibilityPerformPress() -> Bool {
        guard !compact, !isHidden, let onPress else { return false }
        onPress()
        return true
    }
    static let stroke: CGFloat = 1.5
    static func compactRadius(_ size: CGSize) -> CGFloat { min(24, size.width, size.height)/2 - 1 }

    override func draw(_ dirtyRect: NSRect) {
        guard let charge else { return }
        let center = CGPoint(x: compact ? bounds.midX : 8, y: bounds.midY)
        let path = NSBezierPath()
        let radius = compact ? Self.compactRadius(bounds.size) : 7
        path.appendArc(withCenter: center, radius: radius, startAngle: -90, endAngle: 270)
        path.lineWidth = Self.stroke
        NSColor.ink(0xffffff,0.18).setStroke()
        path.stroke()
        if charge.level > 0 {
            path.removeAllPoints()
            path.appendArc(withCenter: center, radius: radius, startAngle: -90, endAngle: -90 + CGFloat(charge.level)*3.6)
            path.lineCapStyle = .round
            (charge.level <= 15 ? NSColor.ink(0xFFAA61) : NSColor.ink(0xffffff,0.78)).setStroke()
            path.stroke()
        }
        if !compact || emptyCenter {
            let image = symbol("headphones", compact ? 11 : 8, .quietInk)
            if let image {
                image.draw(in: CGRect(x: center.x-image.size.width/2, y: center.y-image.size.height/2,
                                      width: image.size.width, height: image.size.height),
                           from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
        }
        if !compact {
            let text = NSAttributedString(string: "\(charge.level)%", attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight:.medium), .foregroundColor: NSColor.quietInk])
            text.draw(at: CGPoint(x: 20,y: round(bounds.midY - text.size().height/2)))
        }
    }
}
