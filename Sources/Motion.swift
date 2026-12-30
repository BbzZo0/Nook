import AppKit
import QuartzCore

/// Explicit animations keep the view's layout and hit targets at their final values.
enum IslandMotion {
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
    func moveCover(open: Bool, animated: Bool, style: IslandPreferences) {
        let small = capsule.cover
        guard animated, window?.isVisible == true, let layer,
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
        let duration = open ? style.openingDuration : style.closingDuration
        let curve = open ? IslandPreferences.openingCurve : IslandPreferences.closingCurve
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
        ], duration: duration, curve: curve)
        cover.add(moving, forKey: "travel")
        let hide = IslandMotion.change("opacity", from: 0, to: 0)
        hide.duration = duration
        small.layer?.add(hide, forKey: "handoff")
        large.layer?.add(hide, forKey: "handoff")
        CATransaction.commit()
    }
}
