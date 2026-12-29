import AppKit
import CoreAudio

extension NookTests {
    private static func testCompactIndicators() {
        let media = Media()
        for height in 26...36 {
            let capsule = Capsule(frame: CGRect(x: 0, y: 0, width: 156, height: height))
            capsule.battery.charge = HeadsetCharge(name: "Test", level: 100)
            capsule.completion.count = 1
            capsule.update(media)
            capsule.layoutSubtreeIfNeeded()
            let mark = capsule.completion
            precondition(mark.frame == capsule.battery.frame && mark.insideBattery)
            for scale: CGFloat in [1, 2] {
                // Measure the visible circle, not just the view's frame. The
                // system glyph previously drifted within a correctly centered view.
                let side = Int(mark.bounds.width * scale)
                let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                bitmap.size = mark.bounds.size
                let context = NSGraphicsContext(bitmapImageRep: bitmap)!
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = context
                context.cgContext.clear(mark.bounds)
                mark.draw(mark.bounds)
                NSGraphicsContext.restoreGraphicsState()
                var weight: CGFloat = 0, dx: CGFloat = 0, dy: CGFloat = 0
                for y in 0..<side {
                    for x in 0..<side {
                        let u = CGFloat(x) + 0.5 - CGFloat(side)/2
                        let v = CGFloat(y) + 0.5 - CGFloat(side)/2
                        guard hypot(u, v) >= 3.75 * scale else { continue }
                        let alpha = bitmap.colorAt(x: x, y: y)!.alphaComponent
                        weight += alpha
                        dx += alpha * u
                        dy += alpha * v
                    }
                }
                precondition(weight > 0 && hypot(dx, dy) / weight < 0.1)
            }
            mark.count = 0
            mark.activity = .working
            for charged in [true, false] {
                if !charged { capsule.battery.charge = nil }
                capsule.update(media)
                capsule.layoutSubtreeIfNeeded()
                let radius = mark.workingRadius
                precondition(mark.frame == capsule.levels.frame && mark.insideBattery == charged)
                if charged {
                    let outer = ChargeView.compactRadius(mark.bounds.size) - ChargeView.stroke/2
                    precondition(outer - radius - CompletionMark.stroke/2 >= 1)
                }
                for scale: CGFloat in [1, 2] {
                    let bars = capsule.levels.metrics(scale)
                    for band in 0..<5 {
                        // Even the corners of each full-height bar clear the
                        // moving arc at every angle by more than one point.
                        let x = CGFloat(abs(band - 2)) * bars.pitch + bars.width/2
                        let farthest = hypot(x, bars.limit(band)/2)
                        precondition(radius - CompletionMark.stroke/2 - farthest >= 1)
                    }
                }
            }
            mark.activity = nil
            capsule.update(media)
            precondition(!capsule.levels.small)
        }
        print("PASS — compact check centering and full-scale five-band clearance with and without battery at 1x and 2x")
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
