import AppKit

struct HeadsetCharge: Equatable {
    let name: String
    let level: Int
}

/// Expanded player badge and shortcut to Bluetooth devices and audio outputs.
final class ChargeView: Canvas {
    var onPress: (() -> Void)?
    var onOutputs: (() -> Void)?
    var charge: HeadsetCharge? {
        didSet {
            guard charge != oldValue else { return }
            isHidden = charge == nil
            let description = charge.map { "\($0.name) · \($0.level)%" }
            toolTip = description.map { $0 + " · 查看蓝牙设备，右键切换声音输出" }
            setAccessibilityLabel(description)
            needsDisplay = true
        }
    }
    override init(frame: CGRect) {
        super.init(frame: frame)
        isHidden = true
        setAccessibilityRole(.button)
        setAccessibilityHelp("查看蓝牙设备")
        setAccessibilityElement(true)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { onOutputs?() } else { onPress?() }
    }
    override func rightMouseDown(with event: NSEvent) {
        onOutputs?()
    }
    override func accessibilityPerformPress() -> Bool {
        guard !isHidden, let onPress else { return false }
        onPress()
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let charge else { return }
        let center = CGPoint(x: 8, y: bounds.midY)
        let path = NSBezierPath()
        let radius: CGFloat = 7
        path.appendArc(withCenter: center, radius: radius, startAngle: -90, endAngle: 270)
        path.lineWidth = 1.5
        NSColor.ink(0xffffff,0.18).setStroke()
        path.stroke()
        if charge.level > 0 {
            path.removeAllPoints()
            path.appendArc(withCenter: center, radius: radius, startAngle: -90, endAngle: -90 + CGFloat(charge.level)*3.6)
            path.lineCapStyle = .round
            (charge.level <= 15 ? NSColor.ink(0xFFAA61) : NSColor.ink(0xffffff,0.78)).setStroke()
            path.stroke()
        }
        if let image = symbol("headphones", 8, .quietInk) {
            image.draw(in: CGRect(x: center.x-image.size.width/2, y: center.y-image.size.height/2,
                                  width: image.size.width, height: image.size.height),
                       from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        let text = NSAttributedString(string: "\(charge.level)%", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight:.medium), .foregroundColor: NSColor.quietInk])
        text.draw(at: CGPoint(x: 20, y: round(bounds.midY - text.size().height/2)))
    }
}
