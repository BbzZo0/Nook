import AppKit
import QuartzCore

/// Measure synchronous UI work and transaction submission in an offscreen panel.
/// Build with Sources/*.swift alone, without the Tests entry point.
@main
struct Benchmark {
    static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("NookBench-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("tasks.json")
        let tasks = (0..<48).map { Todo(id: UUID(), title: "设计评审 \($0)") }
        try JSONEncoder().encode(tasks).write(to: file)
        let store = Store(file: file)
        let media = Media()
        // --interactions exercises the active animation paths in a non-key
        // panel outside the desktop. The timings are not display frame rates.
        let interactions = CommandLine.arguments.contains("--interactions")
        let geometry = interactions ? Geometry(screen: CGRect(x: -27000, y: -24000, width: 1512, height: 982),
                                                menu: 33, safe: 32, left: 665, right: 665) : Geometry(NSScreen.screens.last!)
        let island = Island(geometry: geometry, store: store, media: media,
                            inbox: CodexInbox(home: root))
        defer { island.tearDown() }
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 120, pixelsHigh: 80,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)!
        for i in 0..<20 {
            let name = "文档 \(i)"
            store.clipboard.insert(Clip(value: .text(name), preview: name, thumbnail: nil, cost: 50))
            bitmap.bitmapData![0] = UInt8(10 * i)
            bitmap.bitmapData![3] = 255
            let data = bitmap.representation(using: .png, properties: [:])!
            store.clipboard.insert(Clip(value: .image(data, .png), preview: "120 × 80",
                                        thumbnail: Picture.decode(data, maxEdge: 120), cost: data.count + 38400))
        }
        store.park((0..<48).map { root.appendingPathComponent("样本-\($0).pdf") })
        precondition(store.clipboard.screenshots.count == 20 && store.clipboard.items.count == 20)
        precondition(store.tasks.count == 48 && store.files.count == 48)
        if interactions {
            island.panel.ignoresMouseEvents = true
            precondition(!NSScreen.screens.contains { $0.frame.intersects(island.panel.frame) })
            island.display()
        }
        island.open(.todos)
        let board = island.dashboard!
        island.togglePin()
        func layout() {
            island.surface.layoutSubtreeIfNeeded()
            for i in 0..<min(4, board.table.numberOfRows) {
                _ = board.table.view(atColumn: 0, row: i, makeIfNecessary: true)
            }
            CATransaction.flush()
        }
        layout()
        if interactions {
            func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.50)) }
            settle()
            print("initial", footprint(), "MiB")
            let pages: [Page] = [.shelf, .screenshots, .clipboard, .todos]
            measure("switch", count: 640) { i in
                board.show(pages[i % 4])
                layout()
            }
            settle()
            measure("todos-shelf", count: 400) { i in
                board.show(i.isMultiple(of: 2) ? .shelf : .todos)
                layout()
            }
            settle()
            board.show(.shelf)
            settle()
            measure("same-tab", count: 400) { _ in
                board.tabs.onSelect?(.shelf)
                layout()
            }
            board.show(.todos)
            media.receive(.init(title: "Test long music title · 经过很长的标题测试文字 · Mix 2026 · Test",
                                artist: "Test", playing: false))
            settle()
            let event = NSEvent.enterExitEvent(with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: island.panel.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil)!
            measure("brush-title", count: 500) { _ in
                board.track.mouseEntered(with: event)
                board.track.mouseExited(with: event)
                layout()
            }
            settle()
            measure("drop", count: 160) { _ in
                island.beginDrop(.pdf)
                layout()
                island.finishDrop([])
                layout()
            }
            settle()
            print("settled", footprint(), "MiB")
            return
        }
        island.collapse(animated: false)
        measure("toggle", count: 400) { _ in
            island.open(.todos)
            layout()
            island.collapse(animated: false)
            layout()
        }
        island.open(.todos)
        measure("switch", count: 180) { _ in
            for page: Page in [.shelf, .screenshots, .clipboard, .todos] {
                board.show(page)
                layout()
            }
        }
        measure("progress", count: 1500) { i in
            let time = PlaybackTime(duration: 480, elapsed: Double(i) * 0.1,
                                    timestamp: Date().timeIntervalSince1970, rate: 1)
            media.receive(MediaSnapshot(title: "测试", artist: "Artist", pid: getpid(), playing: true, time: time))
        }
        func changeTrack(_ i: Int) {
            media.receive(MediaSnapshot(title: "Song \(i)", artist: "Artist", pid: getpid(), playing: true))
        }
        measure("track", count: 500, changeTrack)
        measure("reload", count: 1200) { _ in
            board.reload()
            layout()
        }
        island.collapse(animated: false)
        measure("inactive", count: 600, changeTrack)
    }

    static func measure(_ name: String, count: Int, _ body: (Int) -> Void) {
        for i in 0..<16 { autoreleasepool { body(i) } }
        var samples = [Double]()
        samples.reserveCapacity(count)
        let start = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
        for i in 0..<count {
            let begin = CACurrentMediaTime()
            autoreleasepool { body(i) }
            samples.append((CACurrentMediaTime() - begin) * 1000)
        }
        let cpu = Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - start) / 1_000_000
        samples.sort()
        print(String(format: "%@ n=%d p50=%.4f p95=%.4f cpu_ms=%.1f footprint_MiB=%.1f",
                     name, count, samples[count / 2], samples[count * 95 / 100], cpu, footprint()))
        fflush(stdout)
    }

    static func footprint() -> Double {
        var info = task_vm_info_data_t()
        var size = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &size)
            }
        }
        precondition(result == KERN_SUCCESS)
        return Double(info.phys_footprint) / 1_048_576
    }
}
