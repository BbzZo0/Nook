import AppKit

/// One icon per visible notice, shared by the banner, expanded header and preview.
/// All motion is finite and runs on the compositor. Hit areas never move.
final class NoticeArt: Canvas {
    private var glyph: NSImage?
    private var outline: CAShapeLayer?
    private weak var accent: CALayer?
    private var lastKind: NoticeKind?
    private var lastUpdate: CFTimeInterval = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidHide() { super.viewDidHide(); stop() }

    func stop() {
        layer?.removeAnimation(forKey: "arrival")
        layer?.removeAnimation(forKey: "inlineFade")
        outline?.removeAnimation(forKey: "trace")
        accent?.removeAllAnimations()
        accent?.removeFromSuperlayer()
        accent = nil
    }

    func clear() {
        stop()
        outline?.removeFromSuperlayer()
        outline = nil
        glyph = nil
        lastKind = nil
        lastUpdate = 0
        isHidden = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let glyph else { return }
        let scale = bounds.width / 36
        let width = glyph.size.width * scale, height = glyph.size.height * scale
        glyph.draw(in: CGRect(x: (bounds.width-width)/2, y: (bounds.height-height)/2, width: width, height: height),
                   from: .zero, operation: .sourceOver, fraction: 0.94, respectFlipped: true, hints: nil)
    }

    // A batch may arrive through multiple folder callbacks. Refresh the text
    // and icon every time, without restarting an in-flight entrance.
    @discardableResult
    func show(_ notice: IslandNotice, effect: NoticeEffect, timing: Double,
              preview: Bool = false, replay: Bool = true) -> Bool {
        let now = CACurrentMediaTime()
        let fresh = preview || lastKind != notice.category || now - lastUpdate > 0.85
        lastUpdate = now
        lastKind = notice.category
        let animate = replay && effect != .still && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if fresh || !animate { stop() }
        isHidden = false
        if notice.category != .headset {
            outline?.removeFromSuperlayer()
            outline = nil
        }
        switch notice {
        case .headphones, .disconnected:
            glyph = nil
            if outline == nil { outline = headphones() }
        case .focusFinished, .breakFinished: glyph = symbol("timer", 18, .mainInk)
        case .shareIssue: glyph = symbol("exclamationmark.circle", 18, .mainInk)
        case .system(let issue): glyph = symbol(issue.icon, 18, .mainInk)
        case .download(let files, _):
            if !preview, files.count == 1, bounds.width >= 30 {
                glyph = NSWorkspace.shared.icon(forFile: files[0].path).copy() as? NSImage
                glyph?.size = NSSize(width: 28, height: 28)
            } else { glyph = symbol(files.count > 1 ? "doc.on.doc" : "doc.fill", 16, .mainInk) }
        case .agenda: glyph = symbol("calendar", 18, .mainInk)
        case .screenshot(let image, _):
            let scale = 30 / CGFloat(max(image.width, image.height))
            glyph = preview ? symbol("photo", 18, .mainInk) :
                NSImage(cgImage: image, size: .init(width: CGFloat(image.width)*scale, height: CGFloat(image.height)*scale))
        }
        needsDisplay = true
        if animate && fresh {
            if effect == .signature { play(notice.category, timing: timing) }
            if bounds.width < 30 && layer?.animation(forKey: "arrival") == nil {
                let fade = IslandMotion.change("opacity", from: 0, to: 1)
                fade.duration = 0.24 * timing
                layer?.add(fade, forKey: "inlineFade")
            }
        }
        return animate && fresh
    }

    private func headphones() -> CAShapeLayer {
        let path = CGMutablePath()
        path.move(to: .init(x: 9, y: 21))
        path.addLine(to: .init(x: 9, y: 17.5))
        path.addCurve(to: .init(x: 27, y: 17.5), control1: .init(x: 9, y: 5), control2: .init(x: 27, y: 5))
        path.addLine(to: .init(x: 27, y: 21))
        for x: CGFloat in [9, 22.5] {
            path.addRoundedRect(in: CGRect(x: x, y: 18, width: 4.5, height: 8), cornerWidth: 2, cornerHeight: 2)
        }
        return stroke(path)
    }

    private func stroke(_ path: CGPath) -> CAShapeLayer {
        let shape = CAShapeLayer()
        let s = bounds.width / 36
        var transform = CGAffineTransform(scaleX: s, y: s)
        shape.path = path.copy(using: &transform)
        shape.frame = bounds
        shape.fillColor = nil
        shape.strokeColor = NSColor.mainInk.cgColor
        shape.lineWidth = max(1.25, 1.85*s)
        shape.lineJoin = .round
        shape.lineCap = .round
        shape.contentsScale = window?.backingScaleFactor ?? 2
        layer?.addSublayer(shape)
        return shape
    }

    private func play(_ kind: NoticeKind?, timing: Double) {
        guard let layer else { return }
        switch kind {
        case .headset:
            let trace = IslandMotion.change("strokeEnd", from: 0, to: 1)
            trace.duration = 0.64 * timing
            trace.timingFunction = CAMediaTimingFunction(controlPoints: 0.24, 0.14, 0.30, 1)
            outline?.add(trace, forKey: "trace")
        case .meeting, .image:
            let calendar = kind == .meeting
            let x = (0.5-layer.anchorPoint.x) * bounds.width
            let y = ((calendar ? 0.31 : 0.5)-layer.anchorPoint.y) * bounds.height
            var start = CATransform3DMakeTranslation(x, y, 0)
            if calendar {
                start.m34 = -1/180
                start = CATransform3DRotate(start, -.pi * 0.44, 1, 0, 0)
            } else { start = CATransform3DScale(start, 0.74, 0.74, 1) }
            start = CATransform3DTranslate(start, -x, -y, 0)
            let reveal = IslandMotion.group([
                IslandMotion.change("transform", from: start, to: CATransform3DIdentity),
                IslandMotion.change("opacity", from: 0.08, to: 1)
            ], duration: (calendar ? 0.56 : 0.45) * timing, curve: IslandPreferences.openingCurve)
            layer.add(reveal, forKey: "arrival")
        case .download:
            let drop = CAKeyframeAnimation(keyPath: "transform.translation.y")
            drop.values = [-bounds.height * 0.34, bounds.height * 0.035, 0]
            drop.keyTimes = [0, 0.68, 1]
            drop.timingFunctions = [IslandPreferences.openingCurve, .init(name: .easeInEaseOut)]
            drop.duration = 0.58 * timing
            layer.add(drop, forKey: "arrival")
            let path = CGMutablePath()
            path.addLines(between: [.init(x: 9, y: 29), .init(x: 10, y: 31.5),
                                    .init(x: 26, y: 31.5), .init(x: 27, y: 29)])
            let tray = stroke(path)
            // Keep the tray fixed while the document descends.
            tray.frame = frame
            superview?.layer?.addSublayer(tray)
            pulse(tray, peak: 0.78, duration: 0.73 * timing)
        case .focus, .system:
            guard let host = superview?.layer else { return }
            let glow = CAGradientLayer()
            let color: NSColor = kind == .system ? .ink(0xFFAF54) : .ink(0xD1E5FF)
            let clear = color.withAlphaComponent(0).cgColor
            glow.startPoint = .init(x: 0, y: 0.5)
            glow.endPoint = .init(x: 1, y: 0.5)
            glow.colors = [color.cgColor, clear, clear, color.cgColor]
            glow.locations = [0, 0.28, 0.72, 1]
            glow.frame = CGRect(x: 0, y: 0, width: host.bounds.width, height: min(host.bounds.height, 76))
            let feather = CAGradientLayer()
            feather.frame = glow.bounds
            feather.colors = [clear, color.cgColor, color.cgColor, clear]
            feather.locations = [0, 0.3, 0.7, 1]
            glow.mask = feather
            host.insertSublayer(glow, at: 0)
            let duration = 1.12 * timing
            if kind == .focus {
                let spread = IslandMotion.change("transform.scale.x", from: 0.1, to: 1)
                spread.duration = duration
                spread.timingFunction = IslandPreferences.openingCurve
                glow.add(spread, forKey: "spread")
            }
            pulse(glow, peak: kind == .system ? 0.32 : 0.16, duration: duration)
        case nil: break
        }
    }

    private func pulse(_ decoration: CALayer, peak: Float, duration: Double) {
        accent = decoration
        decoration.opacity = 0
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0, peak, 0]
        fade.keyTimes = [0, 0.42, 1]
        fade.duration = duration
        fade.timingFunctions = [.init(name: .easeInEaseOut), .init(name: .easeInEaseOut)]
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak decoration] in decoration?.removeFromSuperlayer() }
        decoration.add(fade, forKey: "pulse")
        CATransaction.commit()
    }
}
