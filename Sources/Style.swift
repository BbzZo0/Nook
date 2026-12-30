import AppKit
import QuartzCore

extension NSColor {
    static func ink(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: alpha)
    }
    static let mainInk = ink(0xF5F5F5)
    static let quietInk = ink(0xFFFFFF, 0.62)
}

// Only app-owned, read-only system glyphs. No artwork, files or clipboard data.
private struct Glyph: Hashable {
    let name: String
    let size: CGFloat
    let color: NSColor
    let weight: CGFloat
    static var images = [Glyph: NSImage]()
    static var order = [Glyph]()
    static var next = 0
}

func symbol(_ name: String, _ size: CGFloat, _ color: NSColor,
            _ weight: NSFont.Weight = .medium) -> NSImage? {
    let key = Glyph(name: name, size: size, color: color, weight: weight.rawValue)
    if Thread.isMainThread, let image = Glyph.images[key] { return image }
    let config = NSImage.SymbolConfiguration(pointSize: size, weight: weight)
        .applying(.init(paletteColors: [color]))
    let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
    if Thread.isMainThread, let image {
        // Visiting all settings pages can fill the cache. Rotate the oldest
        // slot so newly used symbols can still be shared at the same limit.
        if Glyph.order.count < 64 {
            Glyph.order.append(key)
        } else {
            Glyph.images.removeValue(forKey: Glyph.order[Glyph.next])
            Glyph.order[Glyph.next] = key
            Glyph.next = (Glyph.next + 1) % Glyph.order.count
        }
        Glyph.images[key] = image
    }
    return image
}

func label(_ text: String, _ size: CGFloat, _ color: NSColor, _ weight: NSFont.Weight = .regular) -> NSTextField {
    let result = NSTextField(labelWithString: text)
    result.font = .systemFont(ofSize: size, weight: weight)
    result.textColor = color
    result.maximumNumberOfLines = 1
    result.lineBreakMode = .byTruncatingTail
    return result
}

class Canvas: NSView {
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
}

class ActionButton: NSButton {
    private var tracker: NSTrackingArea?
    private var hovered = false {
        didSet {
            guard oldValue != hovered else { return }
            fadeContent()
            needsDisplay = true
        }
    }
    var iconOpacity: CGFloat = 1 {
        didSet { if oldValue != iconOpacity { needsDisplay = true } }
    }
    var highlightInset = CGSize.zero
    var countText: NSAttributedString? { didSet { needsDisplay = true } }
    var onPress: (() -> Void)?

    init(_ hint: String, _ icon: String? = nil, _ size: CGFloat = 14, _ color: NSColor = .mainInk) {
        super.init(frame: .zero)
        wantsLayer = true
        isBordered = false
        focusRingType = .none
        title = ""
        toolTip = hint
        setAccessibilityLabel(hint)
        imagePosition = .imageOnly
        imageScaling = .scaleNone
        image = icon.flatMap { symbol($0, size, color) }
        target = self
        action = #selector(pressed)
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func pressed() { onPress?() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard tracker == nil else { return }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracker = area
    }
    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    var canAnimate: Bool {
        window?.isVisible == true && !isHiddenOrHasHiddenAncestor &&
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    func fadeContent() {
        guard canAnimate else { return }
        let fade = CATransition()
        fade.type = .fade
        fade.duration = 0.13
        layer?.add(fade, forKey: "content")
    }

    // Keep the symbol on its own centerline, independent of the count or
    // the highlight. Align to physical pixels on both standard and Retina screens.
    var iconFrame: CGRect {
        guard let image else { return .zero }
        let scale = window?.backingScaleFactor ?? 1
        func snap(_ n: CGFloat) -> CGFloat { (n * scale).rounded() / scale }
        return .init(x: snap(bounds.midX - image.size.width/2), y: snap(bounds.midY - image.size.height/2),
                     width: image.size.width, height: image.size.height)
    }

    var countFrame: CGRect {
        guard let countText else { return .zero }
        let size = countText.size()
        let x = min(bounds.midX + 11, floor(bounds.maxX - 2 - size.width))
        return CGRect(origin: CGPoint(x: x, y: round(bounds.midY - size.height/2) - 1), size: size)
    }

    override func draw(_ dirtyRect: NSRect) {
        if hovered || isHighlighted {
            let r = bounds.insetBy(dx: highlightInset.width, dy: highlightInset.height)
            NSColor.ink(0xFFFFFF, isHighlighted ? 0.14 : 0.075).setFill()
            NSBezierPath(roundedRect: r, xRadius: r.height/2, yRadius: r.height/2).fill()
        }
        let opacity = isHighlighted ? 0.68 : (hovered ? 1 : iconOpacity)
        let r = isHighlighted ? iconFrame.insetBy(dx: 0.8, dy: 0.8) : iconFrame
        drawIcon(in: r, opacity: opacity)
        countText?.draw(at: countFrame.origin)
    }

    func drawIcon(in rect: CGRect, opacity: CGFloat) {
        image?.draw(in: rect, from: .zero, operation: .sourceOver, fraction: opacity,
                    respectFlipped: true, hints: nil)
    }
}
