import AppKit
import QuartzCore

/// Move the existing light, independently of the crossfade between album colours.
/// Additive coordinates stay relative to the artwork as the panel changes height.
enum AmbientMotion {
    static func update(_ light: CAGradientLayer, running: Bool, settle: Bool) {
        let key = "ambient"
        let resting = "ambient-rest"
        if running {
            guard light.animation(forKey: key) == nil else { return }
            let group = CAAnimationGroup()
            group.duration = 6.4
            group.autoreverses = true
            group.repeatCount = .infinity
            group.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            group.animations = [("startPoint", 0.39, 0.21), ("endPoint", 0.15, 0.12)].map { path, x, y in
                let drift = CABasicAnimation(keyPath: path)
                drift.isAdditive = true
                drift.fromValue = NSValue(point: .zero)
                drift.toValue = NSValue(point: CGPoint(x: x, y: y))
                drift.duration = group.duration
                return drift
            }
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = 1
            pulse.toValue = 0.74
            pulse.duration = group.duration
            group.animations?.append(pulse)
            light.add(group, forKey: key)
        } else {
            if !settle { light.removeAnimation(forKey: resting) }
            guard light.animation(forKey: key) != nil else { return }
            let shown = light.presentation()
            light.removeAnimation(forKey: key)
            if settle, let shown {
                let group = CAAnimationGroup()
                group.duration = 1.25
                group.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                group.animations = ["startPoint", "endPoint", "opacity"].map { path in
                    let fade = CABasicAnimation(keyPath: path)
                    fade.isAdditive = true
                    if path == "opacity" {
                        fade.fromValue = shown.opacity - light.opacity
                        fade.toValue = 0
                    } else {
                        let p = path == "startPoint" ? shown.startPoint : shown.endPoint
                        let base = path == "startPoint" ? light.startPoint : light.endPoint
                        fade.fromValue = NSValue(point: CGPoint(x: p.x-base.x, y: p.y-base.y))
                        fade.toValue = NSValue(point: .zero)
                    }
                    fade.duration = group.duration
                    return fade
                }
                light.add(group, forKey: resting)
            }
        }
    }
}

/// Cover colour and glass reflections over the opaque black backing.
final class GlassRim {
    let layer = CALayer()
    private let wash = CAGradientLayer()
    private let reflections = CALayer()
    private let glow = CAGradientLayer()
    private var tint: NSColor?
    private var intensity: CGFloat = 1
    var timing = 1.0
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
        layer.anchorPoint = CGPoint(x: 0.5, y: 0)
        // The full-height colour sits behind the original glass highlights.
        // Only the reflections use the rim mask, so the center stays tinted.
        layer.addSublayer(wash)
        layer.addSublayer(reflections)
        wash.startPoint = CGPoint(x: 0.5, y: 0)
        wash.endPoint = CGPoint(x: 0.5, y: 1)
        wash.locations = [0, 0.44, 0.78, 1]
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

    func updateTint(_ next: NSColor?, animated: Bool, strength factor: CGFloat = 1) {
        guard next != tint || intensity != factor || wash.colors == nil else { return }
        intensity = factor
        tint = next
        let color = (next ?? .black).usingColorSpace(.sRGB) ?? .black
        // Balance bright greens and yellows against darker blue covers.
        let brightness = 0.213 * color.redComponent + 0.715 * color.greenComponent + 0.072 * color.blueComponent
        let strength = (1.16 - 0.48 * brightness) * factor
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
                // A new cover replaces this animation under the same key.
                // Hold the visible palette through short bursts of skips.
                change.beginTime = gradient.convertTime(CACurrentMediaTime(), from: nil) + 0.125 * timing
                change.fillMode = .backwards
                change.duration = 0.595 * timing
                change.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                gradient.add(change, forKey: "song")
            }
        }
        // Keep colour at both edges, independent of the current page height.
        set(wash, [0.135, 0.17, 0.18, 0.19])
        set(glow, [0.21, 0.085, 0])
        CATransaction.commit()
    }

    func breathe(_ play: Bool, settle: Bool) {
        AmbientMotion.update(glow, running: play && tint != nil && intensity > 0 && !layer.isHidden, settle: settle)
    }

    func hide(duration: CFTimeInterval = 0) {
        breathe(false, settle: false)
        let start = layer.presentation()?.opacity ?? layer.opacity
        layer.removeAnimation(forKey: "resize")
        layer.removeAnimation(forKey: "reveal")
        layer.opacity = 0
        if duration > 0 && !layer.isHidden && start > 0 {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = start
            fade.toValue = 0
            fade.duration = duration * 0.86
            fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer.add(fade, forKey: "reveal")
        } else {
            layer.isHidden = true
        }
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
        // Tint the whole panel, including the visible areas beside the notch.
        // Only the reflections follow the inset and the artwork position.
        wash.frame = bounds
        let body = CGRect(x: 0, y: inset, width: bounds.width, height: max(1, bounds.height - inset))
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

    func show(in bounds: CGRect, below inset: CGFloat, path: CGPath, scale: CGFloat,
              animated: Bool, openingDuration: CFTimeInterval?, resize: (height: CGFloat, motion: CABasicAnimation)?) {
        layout(in: bounds, below: inset, path: path, scale: scale)
        layer.removeAnimation(forKey: "resize")
        if let resize, bounds.height > 0 {
            // Follow the same top-anchored mask with one transform instead of
            // redrawing each glass stroke at every intermediate height.
            let stretch = CABasicAnimation(keyPath: "transform.scale.y")
            stretch.fromValue = resize.height / bounds.height
            stretch.toValue = 1
            stretch.duration = resize.motion.duration
            stretch.timingFunction = resize.motion.timingFunction
            layer.add(stretch, forKey: "resize")
        }
        let wasHidden = layer.isHidden || layer.opacity == 0
        let start = layer.isHidden ? 0 : layer.presentation()?.opacity ?? layer.opacity
        layer.isHidden = false
        layer.opacity = 1
        if !animated { layer.removeAnimation(forKey: "reveal") }
        if animated && wasHidden {
            let reveal = CAKeyframeAnimation(keyPath: "opacity")
            reveal.values = [start, start, 1]
            reveal.keyTimes = openingDuration == nil ? [0, 0.45, 1] : [0, 0.08, 1]
            reveal.duration = openingDuration ?? (0.26 * timing)
            if openingDuration != nil {
                reveal.timingFunctions = [.init(name: .linear), IslandPreferences.openingCurve]
            }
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
