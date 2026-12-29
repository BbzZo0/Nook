import AppKit

/// A single click anywhere on a row opens the exact conversation shown.
final class ChatButton: NSButton {
    private let mark = CompletionMark(frame: .zero)
    private static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()
    private static let day: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "M/d"
        return formatter
    }()
    private var timestamp = ""
    private var hovered = false { didSet { needsDisplay = true } }
    private var area: NSTrackingArea?
    private var onPress: (() -> Void)?

    init() {
        super.init(frame: .init(x: 0, y: 0, width: 356, height: 36))
        identifier = .init("chat")
        isBordered = false
        focusRingType = .none
        target = self
        action = #selector(open)
        addSubview(mark)
    }
    override func layout() {
        super.layout()
        mark.frame = CGRect(x: bounds.maxX-38, y: bounds.midY-8, width: 16, height: 16)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override func resetCursorRects() { addCursorRect(visibleRect, cursor: .pointingHand) }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard area == nil else { return }
        let next = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(next)
        area = next
    }
    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }
    @objc private func open() { onPress?() }

    func configure(_ chat: CodexChat, owner: Dashboard) {
        let line = NSMutableParagraphStyle()
        line.lineBreakMode = .byTruncatingTail
        attributedTitle = .init(string: chat.title, attributes: [.paragraphStyle: line,
            .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.mainInk])
        let today = Calendar.current.isDateInToday(chat.date)
        mark.count = chat.pending.count
        mark.activity = chat.activity
        let state = chat.pending.isEmpty ? chat.activity?.label : "有新回复"
        timestamp = state == nil ? (today ? Self.clock : Self.day).string(from: chat.date) : ""
        let hint = chat.title + (state.map { "，" + $0 } ?? "")
        setAccessibilityLabel(hint)
        toolTip = hint
        hovered = false
        onPress = { [weak owner] in owner?.openChat(chat) }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        if hovered || isHighlighted {
            NSColor.ink(0xFFFFFF, isHighlighted ? 0.12 : 0.068).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 10, yRadius: 10).fill()
        }
        let h = ceil(attributedTitle.size().height)
        let box = CGRect(x: 11, y: round((bounds.height-h)/2), width: max(0, bounds.width-79), height: h)
        attributedTitle.draw(with: box, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        if !timestamp.isEmpty {
            let stamp = NSAttributedString(string: timestamp, attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular), .foregroundColor: NSColor.quietInk])
            stamp.draw(at: .init(x: round(bounds.maxX-22-stamp.size().width), y: round(bounds.midY-stamp.size().height/2)))
        }
    }
}
