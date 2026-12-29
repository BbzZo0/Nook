import AppKit
import QuartzCore

/// An opaque black pane. No wallpaper sampling or light across the camera.
final class GlassRim {
    let layer = CALayer()
    private let wash = CAGradientLayer()
    private let reflections = CALayer()
    private let glow = CAGradientLayer()
    private var tint: NSColor?
    private let glint = CAGradientLayer()
    private let fade = CAGradientLayer()
    private let profile = CALayer()
    private let strokes: [CAShapeLayer] = [(1.25, 0.35), (2.4, 0.14), (4.5, 0.074),
                                            (8, 0.044), (14, 0.025), (22, 0.013)].map { width, alpha in
        let line = CAShapeLayer()
        line.fillColor = nil
        line.strokeColor = NSColor.white.withAlphaComponent(alpha).cgColor
        line.lineWidth = width
        return line
    }

    init() {
        layer.isHidden = true
        // The full-height colour sits behind the original glass highlights.
        // Only the reflections use the rim mask, so the center stays tinted.
        layer.addSublayer(wash)
        layer.addSublayer(reflections)
        wash.startPoint = CGPoint(x: 0.5, y: 0)
        wash.endPoint = CGPoint(x: 0.5, y: 1)
        glow.type = .radial
        glow.locations = [0, 0.52, 1]
        reflections.addSublayer(glow)
        reflections.addSublayer(glint)
        reflections.mask = fade
        fade.startPoint = CGPoint(x: 0.5, y: 0)
        fade.endPoint = CGPoint(x: 0.5, y: 1)
        fade.colors = [0, 0.55, 0.33, 0.54, 1].map { NSColor.white.withAlphaComponent($0).cgColor }
        fade.locations = [0, 0.18, 0.52, 0.79, 1]
        glint.startPoint = CGPoint(x: 0, y: 0.5)
        glint.endPoint = CGPoint(x: 1, y: 0.5)
        // Mirrored highlights turn the two bottom corners without a hard outline.
        glint.colors = [0.43, 0.74, 0.38, 0.13, 0.24, 0.13, 0.38, 0.74, 0.43]
            .map { NSColor.white.withAlphaComponent($0).cgColor }
        glint.locations = [0, 0.028, 0.096, 0.24, 0.5, 0.76, 0.904, 0.972, 1]
        glint.mask = profile
        strokes.forEach(profile.addSublayer)
    }

    func updateTint(_ next: NSColor?, animated: Bool) {
        guard next != tint || wash.colors == nil else { return }
        tint = next
        let color = (next ?? .black).usingColorSpace(.sRGB) ?? .black
        // Balance bright greens and yellows against darker blue covers.
        let brightness = 0.213 * color.redComponent + 0.715 * color.greenComponent + 0.072 * color.blueComponent
        let strength = 1.16 - 0.48 * brightness
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        func set(_ gradient: CAGradientLayer, _ stops: [CGFloat]) {
            let colors = stops.map { color.withAlphaComponent($0 * strength).cgColor }
            let previous = gradient.presentation()?.colors ?? gradient.colors
            gradient.removeAnimation(forKey: "song")
            gradient.colors = colors
            if animated, let previous {
                let change = CABasicAnimation(keyPath: "colors")
                change.fromValue = previous
                change.toValue = colors
                change.duration = 0.72
                change.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                gradient.add(change, forKey: "song")
            }
        }
        // The radial reflection fades away below the player. Maintain a
        // continuous colour floor across the list, even on the tallest pages.
        set(wash, [0, 0.135, 0.17, 0.18, 0.19])
        set(glow, [0.21, 0.085, 0])
        CATransaction.commit()
    }

    func hide() {
        layer.isHidden = true
        layer.removeAnimation(forKey: "reveal")
        wash.removeAnimation(forKey: "song")
        glow.removeAnimation(forKey: "song")
    }

    private func layout(in bounds: CGRect, below inset: CGFloat, path: CGPath, scale: CGFloat) {
        guard layer.frame != bounds || fade.frame.minY != inset ||
              strokes.first?.contentsScale != scale || strokes.first?.path != path else { return }
        layer.frame = bounds
        reflections.frame = bounds
        glint.frame = bounds
        profile.frame = bounds
        // All colour starts below the camera. Anchor the radial light to the
        // cover instead of moving it when a taller page is opened.
        let body = CGRect(x: 0, y: inset, width: bounds.width, height: max(1, bounds.height - inset))
        wash.frame = body
        wash.startPoint.y = inset > 0 ? 0 : -0.12
        wash.locations = [0, NSNumber(value: Double(min(0.16, 30 / body.height))), 0.44, 0.78, 1]
        glow.frame = body
        glow.startPoint = CGPoint(x: 43 / max(1, body.width), y: 39 / body.height)
        glow.endPoint = CGPoint(x: 0.98, y: glow.startPoint.y + 190 / body.height)
        fade.frame = body
        for line in strokes {
            line.contentsScale = scale
            line.frame = bounds
            line.path = path
        }
    }

    func show(in bounds: CGRect, below inset: CGFloat, path: CGPath, scale: CGFloat, animated: Bool) {
        layout(in: bounds, below: inset, path: path, scale: scale)
        let wasHidden = layer.isHidden
        layer.isHidden = false
        if !animated { layer.removeAnimation(forKey: "reveal") }
        if animated && wasHidden {
            let reveal = CAKeyframeAnimation(keyPath: "opacity")
            reveal.values = [0, 0, 1]
            reveal.keyTimes = [0, 0.45, 1]
            reveal.duration = 0.26
            layer.add(reveal, forKey: "reveal")
        }
    }
}

/// Give large coloured areas more weight than white text, black bars or a
/// single bright pixel. The 16 x 16 render is shared across all displays.
enum CoverTint {
    static func color(_ image: CGImage) -> NSColor? {
        var pixels = [UInt8](repeating: 0, count: 16 * 16 * 4)
        let ok = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let ctx = CGContext(data: bytes.baseAddress, width: 16, height: 16, bitsPerComponent: 8,
                bytesPerRow: 64, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: 16, height: 16))
            return true
        }
        guard ok else { return nil }
        var buckets = [SIMD4<Double>](repeating: .zero, count: 12)
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = Double(pixels[i]), g = Double(pixels[i+1]), b = Double(pixels[i+2])
            let high = max(r, g, b), diff = high - min(r, g, b)
            guard high > 28, diff > 12, pixels[i+3] > 150 else { continue }
            let hue = high == r ? (g-b)/diff : (high == g ? 2+(b-r)/diff : 4+(r-g)/diff)
            let bucket = (Int((hue * 2).rounded()) + 12) % 12
            let weight = diff.squareRoot()
            buckets[bucket] += SIMD4(r, g, b, 1) * weight
        }
        guard let best = buckets.max(by: { $0.w < $1.w }), best.w > 25 else { return nil }
        let peak = max(best.x, best.y, best.z)
        func channel(_ c: Double) -> CGFloat { 0.075 + 0.925 * c / peak }
        return NSColor(srgbRed: channel(best.x), green: channel(best.y), blue: channel(best.z), alpha: 1)
    }
}
