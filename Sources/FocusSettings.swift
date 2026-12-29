import AppKit

/// Kept inside the island so adjusting a minute never opens another window.
final class FocusSettings: Canvas {
    final class Duration: Canvas {
        let minus = ActionButton("减少一分钟", "minus", 12)
        let plus = ActionButton("增加一分钟", "plus", 12)
        let value = label("", 13, .mainInk, .medium)
        let title = label("", 12, .quietInk)
        init(_ text: String) {
            super.init(frame: CGRect(x: 0, y: 0, width: 171, height: 74))
            title.stringValue = text
            title.frame = CGRect(x: 12, y: 9, width: 145, height: 18)
            value.alignment = .center
            value.font = .monospacedDigitSystemFont(ofSize: 14, weight: .medium)
            value.frame = CGRect(x: 39, y: 36, width: 93, height: 22)
            for (button, x) in [(minus, 8), (plus, 133)] {
                button.frame = CGRect(x: x, y: 31, width: 30, height: 30)
                button.isContinuous = true
                button.setPeriodicDelay(0.42, interval: 0.085)
                button.toolTip = "点击调整一分钟，按住连续调整"
                button.setAccessibilityLabel(text + (button === minus ? "减少一分钟" : "增加一分钟"))
                addSubview(button)
            }
            addSubview(title)
            addSubview(value)
        }
        required init?(coder: NSCoder) { fatalError() }

        func show(_ minutes: Int, range: ClosedRange<Int>) {
            value.stringValue = minutes == 0 ? "关闭" : "\(minutes) 分钟"
            minus.isEnabled = minutes > range.lowerBound
            plus.isEnabled = minutes < range.upperBound
            minus.alphaValue = minus.isEnabled ? 1 : 0.26
            plus.alphaValue = plus.isEnabled ? 1 : 0.26
        }

        override func draw(_ dirtyRect: NSRect) {
            let box = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 14, yRadius: 14)
            NSGradient(colors: [.ink(0xFFFFFF, 0.095), .ink(0xFFFFFF, 0.05)])?.draw(in: box, angle: 90)
            NSColor.ink(0xFFFFFF, 0.08).setStroke()
            box.lineWidth = 0.7
            box.stroke()
            NSColor.ink(0xFFFFFF, 0.055).setFill()
            for control in [minus, plus] { NSBezierPath(ovalIn: control.frame).fill() }
        }
    }

    let focus = Duration("专注时长")
    let rest = Duration("自动休息")
    let close = ActionButton("返回", "xmark", 11, .quietInk)
    let stats = label("", 13, .mainInk, .medium)
    private let hint = label("", 11, .quietInk)

    init(_ clock: FocusClock) {
        super.init(frame: CGRect(x: 20, y: 123, width: 352, height: 138))
        stats.frame = CGRect(x: 3, y: 6, width: 306, height: 20)
        close.frame = CGRect(x: 322, y: 0, width: 30, height: 30)
        focus.frame.origin = CGPoint(x: 0, y: 36)
        rest.frame.origin = CGPoint(x: 181, y: 36)
        hint.frame = CGRect(x: 4, y: 119, width: 345, height: 18)
        [stats, close, focus, rest, hint].forEach(addSubview)
        for (button, delta) in [(focus.plus, 1), (focus.minus, -1)] {
            button.onPress = { [weak clock] in
                guard let clock else { return }
                clock.configure(focus: clock.focusMinutes + delta, rest: clock.breakMinutes)
            }
        }
        for (button, delta) in [(rest.plus, 1), (rest.minus, -1)] {
            button.onPress = { [weak clock] in
                guard let clock else { return }
                clock.configure(focus: clock.focusMinutes, rest: clock.breakMinutes + delta)
            }
        }
        update(clock)
    }
    required init?(coder: NSCoder) { fatalError() }
    func update(_ clock: FocusClock) {
        let today = clock.summary()
        stats.stringValue = "今日专注    \(today.rounds) 轮  ·  \(today.minutes) 分钟"
        focus.show(clock.focusMinutes, range: 1...90)
        rest.show(clock.breakMinutes, range: 0...30)
        hint.stringValue = clock.active ? "调整时长不影响当前倒计时" : "按住连续调整，休息设为 0 可关闭"
    }
}
