import AppKit
import QuartzCore

/// A horizontal trackpad gesture belongs to the header it started in. One
/// gesture can change the tab at most once, even when the panel changes size.
struct TabSwipe {
    private var delta: CGPoint?

    mutating func move(x: CGFloat, y: CGFloat, phase: NSEvent.Phase,
                       eligible: Bool, from page: Page, order: [Page] = [.todos, .shelf, .codex]) -> Page? {
        if phase.contains(.began) { delta = .zero }
        guard eligible, !phase.contains(.cancelled), !phase.contains(.ended),
              !phase.isEmpty, var travel = delta else {
            delta = nil
            return nil
        }
        travel.x += x
        travel.y += y
        if abs(travel.y) >= 10 && abs(travel.y) > abs(travel.x) {
            delta = nil
            return nil
        }
        delta = travel
        guard abs(travel.x) >= 44, abs(travel.x) > abs(travel.y) * 1.8 else { return nil }
        delta = nil
        let next = travel.x < 0
        let active: Page = page.isHistory ? .shelf : (page == .agenda ? .todos : page)
        guard let index = order.firstIndex(of: active) else { return nil }
        let target = index + (next ? 1 : -1)
        return order.indices.contains(target) ? order[target] : nil
    }
}

/// Keep the normal NSTextField, truncation and font cascade at rest. Create
/// the wider rendering only for a deliberate hover, never a periodic timer.
final class HoverTitle: NSTextField {
    private var area: NSTrackingArea?
    private var fullLine: NSTextField?
    var revealing: Bool { fullLine != nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard area == nil else { return }
        let zone = NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited],
                                  owner: self, userInfo: nil)
        addTrackingArea(zone)
        area = zone
    }

    override func mouseEntered(with event: NSEvent) {
        reveal(reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }
    override func mouseExited(with event: NSEvent) { stopReveal() }
    override func viewDidHide() {
        stopReveal()
        super.viewDidHide()
    }

    func reveal(reduceMotion: Bool) {
        guard !revealing, !reduceMotion, !isHiddenOrHasHiddenAncestor, bounds.width > 0,
              !stringValue.isEmpty, stringValue.utf8.count <= 1024 else { return }
        let width = ceil(attributedStringValue.size().width) + 5
        let distance = width - bounds.width
        // Extremely long metadata keeps the system tooltip and never allocates
        // a large backing store.
        guard distance > 1, distance <= 560 else { return }
        let line = NSTextField(labelWithString: stringValue)
        line.font = font
        line.textColor = textColor
        line.maximumNumberOfLines = 1
        line.lineBreakMode = .byClipping
        line.frame = CGRect(x: 0, y: 0, width: width, height: bounds.height)
        line.setAccessibilityElement(false)
        wantsLayer = true
        layer?.masksToBounds = true
        line.wantsLayer = true
        fullLine = line
        toolTip = nil
        addSubview(line)
        needsDisplay = true

        let scroll = CAKeyframeAnimation(keyPath: "transform.translation.x")
        scroll.values = [0, 0, -distance, -distance, 0]
        let move = max(0.85, Double(distance) / 38)
        let total = 0.36 + move + 1.1 + min(1.7, move)
        scroll.keyTimes = [0, 0.36 / total, (0.36 + move) / total, (1.46 + move) / total, 1].map(NSNumber.init(value:))
        scroll.duration = total
        scroll.timingFunctions = [.linear, .easeInEaseOut, .linear, .easeInEaseOut].map { CAMediaTimingFunction(name: $0) }
        let edge = CAGradientLayer()
        edge.frame = bounds
        edge.startPoint = CGPoint(x: 0, y: 0.5)
        edge.endPoint = CGPoint(x: 1, y: 0.5)
        let ink = NSColor.black.cgColor
        let clear = NSColor.clear.cgColor
        edge.colors = [clear, ink, ink, clear]
        let start: [NSNumber] = [0, 0, 0.92, 1]
        let end: [NSNumber] = [0, 0.08, 1, 1]
        edge.locations = start
        let fade = CAKeyframeAnimation(keyPath: "locations")
        fade.values = [start, start, end, end, start]
        fade.keyTimes = scroll.keyTimes
        fade.duration = total
        fade.timingFunctions = scroll.timingFunctions
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self, weak line] in
            guard let self, let line, self.fullLine === line else { return }
            self.stopReveal()
        }
        layer?.mask = edge
        edge.add(fade, forKey: "edge")
        line.layer?.add(scroll, forKey: "readTitle")
        CATransaction.commit()
    }

    override func draw(_ dirtyRect: NSRect) {
        if !revealing { super.draw(dirtyRect) }
    }

    func stopReveal() {
        guard let line = fullLine else { return }
        layer?.mask?.removeAnimation(forKey: "edge")
        layer?.mask = nil
        line.layer?.removeAnimation(forKey: "readTitle")
        line.removeFromSuperview()
        fullLine = nil
        toolTip = stringValue
        needsDisplay = true
    }
}
