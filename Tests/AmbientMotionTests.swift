import AppKit

extension NookTests {
    static func testAmbientMotion() throws {
        // An old installation has no ambientMotion key.
        var original = IslandPreferences()
        original.expanded = 2
        let data = try JSONEncoder().encode(original)
        let legacy = try JSONDecoder().decode(IslandPreferences.self, from: data)
        precondition(legacy.breathes && legacy.expanded == 2)
        original.ambientMotion = false
        precondition(!original.breathes)
        original.ambientMotion = true
        original.tint = 0
        precondition(!original.breathes)

        let glass = GlassRim()
        let bounds = CGRect(x: 0, y: 0, width: 392, height: 230)
        let path = CGPath(rect: bounds, transform: nil)
        glass.show(in: bounds, below: 32, path: path, scale: 2, animated: false, openingDuration: nil, resize: nil)
        let glow = glass.layer.sublayers!.flatMap { $0.sublayers ?? [] }.compactMap { $0 as? CAGradientLayer }.first { $0.type == .radial }!
        glass.breathe(true, settle: false)
        precondition(glow.animation(forKey:"ambient") == nil)
        glass.updateTint(.systemTeal, animated: false)
        for _ in 0..<100 { glass.breathe(true, settle: false) }
        precondition(glow.animationKeys() == ["ambient"])
        let drift = glow.animation(forKey: "ambient") as! CAAnimationGroup
        precondition(drift.animations?.count == 3 && drift.autoreverses && drift.duration >= 5)
        glass.updateTint(.systemOrange, animated: true)
        precondition(glow.animation(forKey:"ambient") != nil && glow.animation(forKey:"song") != nil)
        glass.breathe(false, settle: true)
        precondition(glow.animation(forKey:"ambient") == nil)
        glass.breathe(true, settle: false)
        glass.hide()
        precondition(glow.animationKeys()?.isEmpty != false && glass.layer.isHidden)
        print("PASS — legacy appearance, one ambient animation, track crossfade, pause and compact teardown")
    }
}
