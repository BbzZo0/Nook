import AppKit
import QuartzCore

/// A fold and the cover travel share the same clock. The width is unaffected
/// by a lyric arriving or the user changing the list during a transition.
struct FoldMotion {
    let start: CFTimeInterval
    let distance: CGFloat
    let duration: CFTimeInterval
    let curve: CAMediaTimingFunction

    init(opening: Bool, width: CGFloat, geometry: Geometry, previous: FoldMotion?, now: CFTimeInterval) {
        start = now
        let compact = geometry.compact.width
        let expanded = geometry.full.width
        distance = (opening ? expanded : compact) - width
        let base = opening ? geometry.style.openingDuration : geometry.style.closingDuration
        guard let previous, previous.distance * distance < 0, now < previous.start + previous.duration,
              abs(distance) > 1 else {
            duration = base
            curve = opening ? IslandPreferences.openingCurve : IslandPreferences.closingCurve
            return
        }
        let fraction = min(1, abs(distance) / max(1, expanded - compact))
        duration = base * (0.46 + 0.54 * sqrt(fraction))
        // Match the incoming tangent, then brake within a small fraction of
        // the remaining travel. Bound overshoot for very early reversals.
        let slope = previous.velocity(at: now) * duration / distance
        let x = min(0.19, 0.16 / max(0.01, abs(slope)))
        curve = CAMediaTimingFunction(controlPoints: Float(x), Float(x * slope), 0.29, 1)
    }

    func velocity(at now: CFTimeInterval) -> CGFloat {
        let time = min(1, max(0, (now - start) / duration))
        var a = [Float](repeating: 0, count: 2), b = a
        curve.getControlPoint(at: 1, values: &a)
        curve.getControlPoint(at: 2, values: &b)
        var low = 0.0, high = 1.0
        // Solve x(u) = elapsed time, then dy/dx. Only evaluated on interruption.
        for _ in 0..<14 {
            let u = (low + high) / 2, v = 1 - u
            let x = 3 * v * u * (v * Double(a[0]) + u * Double(b[0])) + u * u * u
            if x < time { low = u } else { high = u }
        }
        let u = (low + high) / 2, v = 1 - u
        func derivative(_ index: Int) -> Double {
            let p = Double(a[index]), q = Double(b[index])
            return v * v * p + 2 * v * u * (q - p) + u * u * (1 - q)
        }
        return distance / duration * derivative(1) / max(0.0001, derivative(0))
    }
}

/// Explicit animations keep the view's layout and hit targets at their final values.
enum IslandMotion {
    // Scale the presentation only. AppKit owns the anchor and the hit area.
    static func press(_ view: NSControl, down: Bool) {
        guard let layer = view.layer else { return }
        let prior = layer.presentation()?.transform.m11
        layer.removeAnimation(forKey: "press")
        guard view.isEnabled, view.window?.isVisible == true, !view.isHiddenOrHasHiddenAncestor,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        func centered(_ scale: CGFloat) -> NSValue {
            var transform = CATransform3DMakeScale(scale, scale, 1)
            transform.m41 = (0.5 - layer.anchorPoint.x) * layer.bounds.width * (1 - scale)
            transform.m42 = (0.5 - layer.anchorPoint.y) * layer.bounds.height * (1 - scale)
            return NSValue(caTransform3D: transform)
        }
        let change = CAKeyframeAnimation(keyPath: "transform")
        let timing = (view.window as? IslandPanel)?.island?.geometry.style.timing ?? 1
        if down {
            change.values = [centered(prior ?? 1), centered(0.95)]
            change.duration = 0.085 * timing
            change.isRemovedOnCompletion = false
            change.fillMode = .forwards
        } else {
            change.values = [centered(min(prior ?? 0.95, 0.972)), centered(1.008), centered(1)]
            change.keyTimes = [0, 0.64, 1]
            change.duration = 0.2 * timing
        }
        change.timingFunctions = Array(repeating: IslandPreferences.pageCurve, count: down ? 1 : 2)
        layer.add(change, forKey: "press")
    }

    static func change(_ key: String, from: Any, to: Any) -> CABasicAnimation {
        let change = CABasicAnimation(keyPath: key)
        change.fromValue = from
        change.toValue = to
        return change
    }

    static func group(_ changes: [CABasicAnimation], duration: CFTimeInterval,
                      curve: CAMediaTimingFunction = IslandPreferences.pageCurve) -> CAAnimationGroup {
        let animation = CAAnimationGroup()
        for change in changes { change.duration = duration }
        animation.animations = changes
        animation.duration = duration
        animation.timingFunction = curve
        return animation
    }
}

extension Surface {
    func stopCoverMotion() {
        guard let movingCover else { return }
        self.movingCover = nil
        movingCover.removeAllAnimations()
        movingCover.removeFromSuperlayer()
        capsule.cover.layer?.removeAnimation(forKey: "handoff")
        island?.dashboard?.cover.layer?.removeAnimation(forKey: "handoff")
    }

    // Reuse the decoded thumbnail. Only the moving layer crosses the fading
    // compact and expanded containers, both of which keep their click handlers.
    func moveCover(open: Bool, motion: FoldMotion?) {
        let small = capsule.cover
        guard let motion, window?.isVisible == true, let layer,
              let large = island?.dashboard?.cover, !large.isHiddenOrHasHiddenAncestor,
              let image = small.image, image === large.image else {
            stopCoverMotion()
            return
        }
        capsule.layoutSubtreeIfNeeded()
        let compact = small.convert(small.bounds, to: self)
        let expanded = large.convert(large.bounds, to: self)
        let current = movingCover?.presentation()
        let start = current?.frame ?? (movingCover == nil ? (open ? compact : expanded) : coverStart)
        let radius = current?.cornerRadius ?? (open ? small.artRadius : large.artRadius)
        let end = open ? expanded : compact
        stopCoverMotion()
        guard !start.isEmpty, !end.isEmpty, start != end else { return }
        let duration = motion.duration
        let cover = CALayer()
        movingCover = cover
        coverStart = start
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self, weak cover] in
            guard let self, let cover, self.movingCover === cover else { return }
            self.stopCoverMotion()
        }
        cover.frame = end
        cover.contents = image
        cover.contentsGravity = .resizeAspectFill
        cover.masksToBounds = true
        cover.cornerRadius = open ? large.artRadius : small.artRadius
        cover.borderWidth = 0.5
        cover.borderColor = small.layer?.borderColor
        cover.opacity = 0
        layer.addSublayer(cover)
        let moving = IslandMotion.group([
            IslandMotion.change("position", from: CGPoint(x: start.midX, y: start.midY), to: cover.position),
            IslandMotion.change("bounds.size", from: start.size, to: end.size),
            IslandMotion.change("cornerRadius", from: radius, to: cover.cornerRadius),
            IslandMotion.change("opacity", from: 1, to: 1)
        ], duration: duration, curve: motion.curve)
        cover.add(moving, forKey: "travel")
        let hide = IslandMotion.change("opacity", from: 0, to: 0)
        hide.duration = duration
        small.layer?.add(hide, forKey: "handoff")
        large.layer?.add(hide, forKey: "handoff")
        CATransaction.commit()
    }
}
