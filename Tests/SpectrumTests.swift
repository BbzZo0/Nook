import AppKit
import CoreAudio

extension NookTests {
    private static func testCompactIndicators() {
        let media = Media()
        media.receive(.init(title: "Test", playing: true))
        for height in 26...41 {
            let capsule = Capsule(frame: CGRect(x: 0, y: 0, width: 156, height: height))
            capsule.update(media)
            capsule.layoutSubtreeIfNeeded()
            let mark = capsule.completion
            let bars = capsule.levels
            precondition(mark.frame == bars.frame && mark.frame.width == min(22, CGFloat(height) - 8))
            precondition(bars.metrics.pitch * 4 + bars.metrics.width <= bars.bounds.width)
            precondition(bars.metrics.peak <= bars.bounds.height)
            precondition(bars.isHidden == !media.rhythmEnabled)
            bars.show(0xFF_FFFF_FFFF)
            mark.activity = .working
            capsule.update(media)
            capsule.layoutSubtreeIfNeeded()
            precondition(bars.isHidden && bars.value == 0)
            for scale: CGFloat in [1, 2] {
                let side = Int(mark.bounds.width * scale)
                let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                bitmap.size = mark.bounds.size
                let context = NSGraphicsContext(bitmapImageRep: bitmap)!
                func render(_ activity: CodexActivity, unread: Int = 0) -> CGRect {
                    mark.activity = activity
                    mark.count = unread
                    capsule.update(media)
                    precondition(bars.isHidden && mark.layer?.sublayers?.isEmpty != false)
                    NSGraphicsContext.saveGraphicsState()
                    NSGraphicsContext.current = context
                    context.cgContext.clear(mark.bounds)
                    mark.draw(mark.bounds)
                    NSGraphicsContext.restoreGraphicsState()
                    var ink = CGRect.null
                    var peak: CGFloat = 0
                    for y in 0..<side {
                        for x in 0..<side {
                            let pixel = bitmap.colorAt(x: x, y: y)!
                            if pixel.alphaComponent > peak {
                                peak = pixel.alphaComponent
                                if peak > 0.72 {
                                    let color = pixel.usingColorSpace(.sRGB)!
                                    precondition(abs(color.redComponent - 209/255) < 0.03)
                                    precondition(abs(color.greenComponent - 213/255) < 0.03)
                                    precondition(abs(color.blueComponent - 221/255) < 0.03)
                                }
                            }
                            if pixel.alphaComponent > 0.12 {
                                ink = ink.union(CGRect(x: x, y: y, width: 1, height: 1))
                            }
                        }
                    }
                    precondition(peak > 0.72 && ink.width <= 18*scale && ink.height <= 17*scale)
                    precondition(abs(ink.midX - CGFloat(side)/2) <= scale && abs(ink.midY - CGFloat(side)/2) <= scale)
                    return ink
                }
                // Odd point sizes at 1x can give different glyphs identical ink bounds.
                func pixels() -> Data { Data(bytes: bitmap.bitmapData!, count: bitmap.bytesPerRow * side) }
                let orbit = render(.working)
                let orbitPixels = pixels()
                let brackets = render(.approval)
                let bracketPixels = pixels()
                let message = render(.reply)
                let messagePixels = pixels()
                let sunrise = render(.working, unread: 1)
                let unreadPixels = pixels()
                precondition(orbit.width == orbit.height && brackets.width == brackets.height)
                precondition(message.width >= brackets.width && message.height >= brackets.height)
                precondition(sunrise.width > sunrise.height && sunrise.height < message.height)
                precondition(Set([orbitPixels, bracketPixels, messagePixels, unreadPixels]).count == 4)
                precondition(render(.reply, unread: 1) == sunrise && pixels() == unreadPixels)
            }
            mark.count = 0
            mark.activity = nil
            capsule.update(media)
            precondition(bars.isHidden == !media.rhythmEnabled)
        }
        print("PASS — centered silver sunrise, electron orbits, approval brackets and pixel message at 1x and 2x, unread priority and return to audio")
    }

    private static func testCodexMotion() {
        // Simulate a visible window without placing a panel on the user's desktop.
        final class Host: NSPanel {
            var exposed = true
            override var isVisible: Bool { true }
            override var occlusionState: NSWindow.OcclusionState { exposed ? [.visible] : [] }
        }
        let panel = Host(contentRect: .init(x: -26000, y: -26000, width: 48, height: 48),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let mark = CompletionMark(frame: .init(x: 8, y: 8, width: 22, height: 22), compact: true)
        panel.contentView!.addSubview(mark)
        defer { mark.removeFromSuperview() }
        func particles() -> [CALayer] {
            (mark.layer?.sublayers ?? []).filter { $0.animation(forKey: "orbit") != nil }
        }
        mark.activity = .working
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            precondition(particles().isEmpty)
            return
        }
        let dots = particles()
        mark.refreshMotion()
        precondition(dots.count == 2 && dots == particles())
        precondition(mark.layer?.animationKeys()?.isEmpty != false)
        for dot in dots {
            let loop = dot.animation(forKey: "orbit") as! CAAnimationGroup
            let parts = loop.animations!.compactMap { $0 as? CAKeyframeAnimation }
            precondition(parts.compactMap(\.keyPath) == ["position", "opacity", "transform.scale"])
            let path = parts[0].path!
            var start = CGPoint.zero
            path.applyWithBlock { item in
                if item.pointee.type == .moveToPoint { start = item.pointee.points[0] }
                precondition(item.pointee.type != .closeSubpath)
            }
            precondition(hypot(path.currentPoint.x-start.x, path.currentPoint.y-start.y) < 0.001)
        }
        panel.exposed = false
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: panel)
        precondition(particles().isEmpty && dots.allSatisfy { $0.superlayer == nil })
        panel.exposed = true
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: panel)
        precondition(particles().count == 2)
        mark.count = 1
        precondition(particles().isEmpty)
        mark.count = 0
        precondition(particles().count == 2)
        mark.activity = .reply
        precondition(particles().isEmpty)
        print("PASS — fixed Codex orbits, continuous paths, no duplicate animations and hidden-state cleanup")
    }

    private static func testMeterConnection() {
        final class FakeDevice: MeterSession {
            var running = false
            var startStatus: OSStatus = noErr
            func setRunning(_ active: Bool) throws {
                if active { try TapFailure.check(startStatus) }
                running = active
            }
        }
        let player = MeterPlayer(pid: 42, bundle: "test.player")
        let other = MeterPlayer(pid: 43, bundle: "test.other")
        var connection = MeterConnection()
        var opens = 0
        weak var current: FakeDevice?
        func open(_ player: MeterPlayer) -> MeterSession {
            opens += 1
            let device = FakeDevice()
            current = device
            return device
        }
        func follow(_ next: MeterPlayer?, active: Bool) {
            precondition(connection.update(next, active: active, open: open) == .done)
        }
        follow(player, active: false)
        precondition(opens == 0)
        for _ in 0..<2000 {
            follow(player, active: true)
            precondition(current?.running == true)
            follow(player, active: false)
            precondition(current?.running == false)
        }
        precondition(opens == 1)
        connection.releaseIdleDevice()
        precondition(current == nil)
        follow(player, active: true)
        follow(other, active: true)
        precondition(current?.running == true && opens == 3)
        follow(nil, active: false)
        precondition(current == nil)
        let wait = connection.update(player, active: true) { _ in throw TapFailure.waitingForPlayer }
        precondition(wait == .waitForPlayer)
        let denied = connection.update(player, active: true) { _ in
            let device = FakeDevice()
            device.startStatus = kAudioDevicePermissionsError
            return device
        }
        precondition(denied == .done)
        for _ in 0..<100 {
            follow(nil, active: false)
            follow(player, active: true)
            follow(other, active: true)
        }
        precondition(opens == 3 && current == nil)
        connection = MeterConnection() // explicit off / on
        follow(other, active: true)
        precondition(opens == 4 && current?.running == true)
        print("PASS — 2,000 hover cycles reuse one stopped device, no retry after permission error")
    }

    static func testSpectrum() {
        testCompactIndicators()
        testCodexMotion()
        testMeterConnection()
        // Generate isolated test signals in memory. No audio device, tap or playback.
        func measure(_ hz: Double, amplitude: Float = 0.25) -> [Int] {
            let meter = BandMeter(rate: 48_000)
            let samples = (0..<16_000).map { i in
                amplitude * Float(sin(2 * .pi * hz * Double(i) / 48_000))
            }
            _ = samples.withUnsafeBufferPointer { meter.consume($0.baseAddress!, count: $0.count) }
            let bands = (0..<5).map { Int((meter.packed >> (8 * $0)) & 255) }
            let silence = [Float](repeating: 0, count: 48_000)
            _ = silence.withUnsafeBufferPointer { meter.consume($0.baseAddress!, count: $0.count) }
            precondition(meter.packed == 0)
            return bands
        }
        let bass = measure(48)
        let mid = measure(800)
        let high = measure(9600)
        precondition(bass[0] > bass[4] && high[4] > high[0])
        precondition(mid[2] > mid[0] && mid[2] > mid[4])
        precondition(measure(48, amplitude: 0.025)[0] < bass[0])
        precondition(measure(0) == [0, 0, 0, 0, 0])

        let island = Island(geometry: Geometry(NSScreen.screens[0]), store: Store(file:
            FileManager.default.temporaryDirectory.appendingPathComponent("Nook-Spectrum-\(UUID()).json")),
            media: Media(), inbox: CodexInbox(home: FileManager.default.temporaryDirectory.appendingPathComponent("Nook-NoIndex-\(UUID())")))
        defer { island.tearDown() }
        let capsule = island.surface.capsule
        capsule.layoutSubtreeIfNeeded()
        precondition(capsule.levels.frame == capsule.completion.frame && capsule.levels.isHidden)
        let media = island.media
        media.receive(.init(title: "Track", playing: true))
        precondition(capsule.levels.isHidden == !media.rhythmEnabled)
        capsule.levels.show(0xA0_8080_9080)
        media.receive(.init(title: "Track", playing: false))
        precondition(capsule.levels.value == 0 && media.playingPID == nil)
        media.receive(.init(title: "Track", playing: true))
        island.inbox.receive([.init(thread: "meter-fixture", turn: "test")])
        precondition(capsule.completion.count == 1 && capsule.levels.isHidden)
        island.inbox.receive([.init(thread: "meter-fixture", turn: "test", alreadyRead: true)])
        precondition(capsule.completion.count == 0 && capsule.levels.isHidden == !media.rhythmEnabled)
        media.stop()
        precondition(capsule.levels.isHidden && capsule.levels.value == 0)
        print("PASS — real five-band response, amplitude, silence, pause, mirrored layout and Codex priority")
    }
}
