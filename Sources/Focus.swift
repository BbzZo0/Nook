import AppKit

/// A single wall-clock deadline across displays. Legacy sessions were always 25 minutes.
final class FocusClock: NSObject {
    static let changed = Notification.Name("NookFocusChanged")
    static let tick = Notification.Name("NookFocusTick")
    private static let key = "nook.focus"
    private static let totalsKey = "nook.focus.today"
    private struct Session: Codable {
        let task: UUID?
        var end: Date?
        var paused: TimeInterval?
        var minutes: Int?
        var resting: Bool?
    }
    struct Totals: Codable, Equatable {
        let day: Date
        var rounds = 0
        var minutes = 0
    }
    private var session: Session?
    private let defaults: UserDefaults?
    private var timer: Timer?
    private var secondsVisible = false
    private var totals: Totals?
    private(set) var focusMinutes: Int
    private(set) var breakMinutes: Int
    var active: Bool { session != nil }
    var task: UUID? { session?.task }
    var paused: Bool { session?.paused != nil }
    var resting: Bool { session?.resting == true }
    var onFinish: ((IslandNotice) -> Void)?

    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
        focusMinutes = min(90, max(1, defaults?.object(forKey: "focusMinutes") as? Int ?? 25))
        breakMinutes = min(30, max(0, defaults?.object(forKey: "breakMinutes") as? Int ?? 5))
        super.init()
        if let data = defaults?.data(forKey: Self.totalsKey) {
            totals = try? JSONDecoder().decode(Totals.self, from: data)
        }
        if let data = defaults?.data(forKey: Self.key),
           let stored = try? JSONDecoder().decode(Session.self, from: data),
           (stored.end == nil) != (stored.paused == nil), (1...90).contains(stored.minutes ?? 25) {
            session = stored
            refresh()
        }
    }

    deinit { timer?.invalidate() }

    func configure(focus: Int, rest: Int) {
        let minutes = min(90, max(1, focus))
        let pause = min(30, max(0, rest))
        guard focusMinutes != minutes || breakMinutes != pause else { return }
        focusMinutes = minutes
        breakMinutes = pause
        defaults?.set(minutes, forKey: "focusMinutes")
        defaults?.set(pause, forKey: "breakMinutes")
        NotificationCenter.default.post(name: Self.changed, object: self)
    }

    func summary(at date: Date = Date()) -> Totals {
        if let totals, Calendar.current.isDate(totals.day, inSameDayAs: date) { return totals }
        return Totals(day: Calendar.current.startOfDay(for: date))
    }

    func remaining(at now: Date = Date()) -> TimeInterval {
        let duration = TimeInterval((session?.minutes ?? 25) * 60)
        return min(duration, max(0, session?.end?.timeIntervalSince(now) ?? session?.paused ?? 0))
    }

    var readout: String {
        let seconds = active ? Int(ceil(remaining())) : focusMinutes * 60
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    func toggle(_ id: UUID?, now: Date = Date()) {
        if !active || task != id {
            session = Session(task: id, end: now.addingTimeInterval(Double(focusMinutes * 60)), minutes: focusMinutes)
        } else if let left = session?.paused {
            session?.end = now.addingTimeInterval(left)
            session?.paused = nil
        } else {
            let left = remaining(at: now)
            guard left > 0 else { refresh(now: now); return }
            session?.end = nil
            session?.paused = left
        }
        publish(now)
    }

    func reconcile(_ tasks: [Todo]) {
        if let task, !tasks.contains(where: { $0.id == task && !$0.done }) { stop() }
    }

    func stop() {
        guard session != nil else { return }
        session = nil
        publish(Date())
    }

    func showSeconds(_ visible: Bool) {
        guard secondsVisible != visible else { return }
        secondsVisible = visible
        if session?.end != nil { refresh() }
    }

    private func publish(_ now: Date) {
        if let session { defaults?.set(try? JSONEncoder().encode(session), forKey: Self.key) }
        else { defaults?.removeObject(forKey: Self.key) }
        schedule(now)
        NotificationCenter.default.post(name: Self.changed, object: self)
    }

    func refresh(now: Date = Date()) {
        guard let end = session?.end else { return }
        guard now >= end else {
            schedule(now)
            NotificationCenter.default.post(name: Self.tick, object: self)
            return
        }
        if resting {
            stop()
            onFinish?(.breakFinished)
            return
        }
        // Credit the local day of the deadline, even if the computer woke later.
        let minutes = session?.minutes ?? 25
        var day = summary(at: end)
        day.rounds += 1
        day.minutes += minutes
        totals = day
        defaults?.set(try? JSONEncoder().encode(day), forKey: Self.totalsKey)
        let until = end.addingTimeInterval(Double(breakMinutes * 60))
        session = until > now ? Session(task: nil, end: until, minutes: breakMinutes, resting: true) : nil
        publish(now)
        onFinish?(.focusFinished(minutes, resting ? breakMinutes : 0))
    }

    private func schedule(_ now: Date) {
        timer?.invalidate()
        timer = nil
        guard session?.end != nil else { return }
        let left = remaining(at: now)
        let fraction = left.truncatingRemainder(dividingBy: 1)
        let next = secondsVisible ? min(left, fraction > 0.015 ? fraction : 1) : left
        let alarm = Timer(timeInterval: max(0.02, next), repeats: false) { [weak self] _ in self?.refresh() }
        alarm.tolerance = 0.05
        timer = alarm
        RunLoop.main.add(alarm, forMode: .common)
    }
}

/// The timer and its controls stay in the same toolbar slot on every page.
final class FocusControl: Canvas {
    final class ToggleButton: ActionButton {
        override func rightMouseDown(with event: NSEvent) { superview?.rightMouseDown(with: event) }
        var color = NSColor.mainInk
        private var drawnColor: NSColor?
        private(set) var stamp = NSAttributedString(string: "")

        func setTime(_ value: String) {
            guard stamp.string != value || drawnColor != color else { return }
            drawnColor = color
            stamp = NSAttributedString(string: value, attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
                .foregroundColor: color
            ])
            setAccessibilityValue(value)
            needsDisplay = true
        }

        override func drawIcon(in rect: CGRect, opacity: CGFloat) {
            let size = stamp.size()
            let split = bounds.width <= 60
            let gap: CGFloat = split ? 3 : 5
            // Center between the inset rim and the divider when the stop button is visible.
            let origin = round((bounds.width-rect.width-gap-size.width)/2) + (split ? 2 : 0)
            super.drawIcon(in: CGRect(x: origin, y: rect.minY, width: rect.width, height: rect.height), opacity: opacity)
            stamp.draw(at: CGPoint(x: round(origin + rect.width + gap), y: round(bounds.midY-size.height/2)))
        }
    }

    var onSettings: (() -> Void)?
    override func rightMouseDown(with event: NSEvent) { onSettings?() }
    let toggle = ToggleButton("开始 25 分钟专注", "timer", 12)
    let stop = ActionButton("结束本轮专注", "stop.fill", 9, .quietInk)

    init(_ clock: FocusClock) {
        super.init(frame: CGRect(x: 0, y: 0, width: 80, height: 32))
        wantsLayer = true
        addSubview(toggle)
        addSubview(stop)
        toggle.highlightInset = CGSize(width: 3, height: 2)
        toggle.onPress = { [weak clock] in
            guard let clock else { return }
            clock.toggle(clock.task)
        }
        stop.onPress = { [weak clock] in clock?.stop() }
        stop.frame = CGRect(x: 56, y: 4, width: 24, height: 24)
        update(clock)
    }
    required init?(coder: NSCoder) { fatalError() }

    func update(_ clock: FocusClock) {
        let phase = clock.resting ? "休息" : "专注"
        let hint = clock.active ? (clock.paused ? "继续" : "暂停") + phase : "开始 \(clock.focusMinutes) 分钟专注"
        toggle.color = clock.resting ? .ink(0x9BDACE) : .mainInk
        stop.toolTip = clock.resting ? "跳过休息" : "结束本轮专注"
        stop.setAccessibilityLabel(stop.toolTip)
        toggle.toolTip = hint + " · 右键设置时长和查看今日统计"
        toggle.setAccessibilityLabel(hint)
        let icon = clock.active ? (clock.paused ? "play.fill" : "pause.fill") : "timer"
        toggle.image = symbol(icon, clock.active ? 9 : 12, toggle.color)
        toggle.frame = CGRect(x: 0, y: 0, width: clock.active ? 56 : 80, height: bounds.height)
        stop.isHidden = !clock.active
        tick(clock)
        needsDisplay = true
    }

    func tick(_ clock: FocusClock) { toggle.setTime(clock.readout) }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 3.5, dy: 2.5)
        let pane = NSBezierPath(roundedRect: rect, xRadius: rect.height/2, yRadius: rect.height/2)
        NSGradient(colors: [.ink(0xFFFFFF, 0.12), .ink(0xFFFFFF, 0.055)])?.draw(in: pane, angle: 90)
        NSColor.ink(0xFFFFFF, 0.095).setStroke()
        pane.lineWidth = 0.7
        pane.stroke()
        if !stop.isHidden {
            NSColor.ink(0xFFFFFF, 0.15).setFill()
            CGRect(x: stop.frame.minX, y: 10, width: 1, height: 12).fill()
        }
    }
}
