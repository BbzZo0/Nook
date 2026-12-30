import AppKit
import SQLite3

extension NookTests {
    static func testCoverGlass() {
        // Sample the actual composited panel, including a mid-transition
        // collapse. Test both an ordinary menu bar and a camera safe area.
        for safe: CGFloat in [0, 32, 38] {
            let screen = Geometry(screen: CGRect(x: 0, y: 0, width: 1470, height: 956), menu: 30,
                                  safe: safe, left: 645.5, right: 645.5)
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("NookGlass-\(UUID())")
            try! FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            let media = Media()
            let island = Island(geometry: screen, store: Store(file: root.appendingPathComponent("test.json")),
                                media: media, inbox: stressInbox(home: root))
            defer { island.tearDown() }
            let view = island.surface
            func render() -> NSBitmapImageRep {
                view.layoutSubtreeIfNeeded()
                CATransaction.flush()
                let image = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
                view.cacheDisplay(in: view.bounds, to: image)
                return image
            }
            func pixel(_ image: NSBitmapImageRep, _ y: CGFloat, at x: CGFloat = 0.5) -> NSColor {
                let scale = CGFloat(image.pixelsHigh) / image.size.height
                return image.colorAt(x: Int(CGFloat(image.pixelsWide) * x), y: Int(y*scale))!.usingColorSpace(.sRGB)!
            }
            func black(_ color: NSColor) -> Bool {
                color.alphaComponent == 1 && color.redComponent == 0 && color.greenComponent == 0 && color.blueComponent == 0
            }
            func changeCover(_ color: NSColor) {
                let art = NSImage(size: NSSize(width: 32, height: 32), flipped: false) { box in
                    color.setFill()
                    box.fill()
                    return true
                }
                media.receive(.init(title: "A", artist: "B", playing: true,
                                    cover: art.cgImage(forProposedRect: nil, context: nil, hints: nil)))
            }
            changeCover(.blue)
            precondition(black(pixel(render(), 12)))
            island.open(.todos)
            island.togglePin()
            island.store.park([root.appendingPathComponent("A.txt")])
            for page: Page in [.todos, .shelf, .codex, .clipboard, .devices, .codex] {
                island.dashboard?.show(page)
                if page == .codex {
                    let end = Date().addingTimeInterval(2)
                    while island.dashboard?.chats.isEmpty == true && Date() < end {
                        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
                    }
                    precondition(island.dashboard?.chats.count == 1)
                }
                let open = render()
                // Check the first row and both visible sides of the camera,
                // including the transition from the safe area to the player.
                for x: CGFloat in [0.14, 0.5, 0.86] {
                    for y in 0...Int(safe) {
                        let color = pixel(open, CGFloat(y), at: x)
                        precondition(color.blueComponent > color.redComponent + 0.08, "missing top tint \(page) \(x) \(y)")
                    }
                    if safe > 0 {
                        let above = pixel(open, safe-1, at: x)
                        let below = pixel(open, safe+1, at: x)
                        precondition(abs(above.blueComponent - below.blueComponent) < 0.02)
                    }
                }
                for y in [safe+24, safe+119, open.size.height-10] {
                    let color = pixel(open, y)
                    precondition(color.blueComponent > color.redComponent + 0.035)
                }
                if page == .codex || page == .shelf {
                    for y in stride(from: safe+168, to: open.size.height-18, by: 12) {
                        let fill = pixel(open, y)
                        precondition(fill.blueComponent > fill.redComponent + 0.12, "weak list tint \(page) \(y)")
                    }
                }
            }
            changeCover(NSColor.ink(0xEDD7B8))
            let warm = render()
            let beige = pixel(warm, safe+189)
            precondition(beige.redComponent > 0.105 && beige.redComponent > beige.blueComponent+0.018)
            // The top stop is intentionally dimmer. Compare within the same
            // render so the display's colour profile cannot set the threshold.
            let top = pixel(warm, 0)
            precondition(top.redComponent > beige.redComponent * 0.6 &&
                         top.redComponent - top.blueComponent > (beige.redComponent - beige.blueComponent) * 0.5)
            view.updateTint(.red, animated: true)
            island.collapse(animated: true)
            precondition(black(pixel(render(), 12)))
            changeCover(.red)
            precondition(black(pixel(render(), 12)))
            island.open(.todos)
            view.apply(island.geometry, open: true, animated: false)
            let reopened = render()
            for y in [0, safe+24] {
                let red = pixel(reopened, y)
                precondition(red.redComponent > red.blueComponent + 0.035)
            }
            changeCover(.gray)
            let neutral = render()
            precondition(black(pixel(neutral, 0)) && black(pixel(neutral, safe + 24)))
            island.collapse(animated: false)
            precondition(black(pixel(render(), 12)))
        }
        print("PASS — continuous tint to the top edge on both sides of the camera, black compact panel and cover changes")
    }

    static func testIslandFeatures() throws {
        testCoverGlass()
        let device = BluetoothOutput(name: "EDIFIER FitBuds Pro", uid: "out")
        let another = BluetoothOutput(name: "Different", uid: "other")
        let report = """
             -EDIFIER FitBuds Pro Max (id=400)    10%; discharging present: true
             -EDIFIER FitBuds Pro (id=123)    86%; discharging present: true
            """
        precondition(BluetoothOutput.percentage(for: device.name, in: report) == 86)
        precondition(BluetoothOutput.percentage(for: "EDIFIER", in: report) == nil)
        for text in ["", report + "\n" + report, report.replacingOccurrences(of: "86%", with: "105%"),
                     report.replacingOccurrences(of: "true", with: "false")] {
            precondition(BluetoothOutput.percentage(for: device.name, in: text) == nil)
        }
        var changes = OutputChanges()
        precondition(changes.added([device]) == nil)
        precondition(changes.added([device, another]) == another)
        precondition(changes.added([another, device]) == nil)
        precondition(changes.added([]) == nil && changes.added([device]) == device)
        print("PASS — Bluetooth connection, reconnect, no duplicate on launch or output reorder, exact battery matching")

        func cover(_ rgb: Int) -> CGImage {
            let ctx = CGContext(data: nil, width: 24, height: 24, bitsPerComponent: 8, bytesPerRow: 96,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.setFillColor(NSColor.ink(rgb).cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: 24, height: 24))
            return ctx.makeImage()!
        }
        let media = Media()
        let art = cover(0xE43125)
        media.receive(MediaSnapshot(cover: art))
        let red = media.tint
        precondition(red != nil && red!.redComponent > red!.blueComponent)
        media.receive(MediaSnapshot(playing: false, cover: art))
        precondition(media.tint === red)
        media.receive(MediaSnapshot(cover: cover(0x2130EE)))
        precondition(media.tint!.blueComponent > media.tint!.redComponent)
        media.receive(MediaSnapshot(cover: cover(0x727272)))
        precondition(media.tint == nil)
        media.receive(MediaSnapshot())
        precondition(media.tint == nil)
        print("PASS — album hue changes with artwork only, neutral art and missing images stay black")

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("NookFeatureTest-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "local.nook.test.\(UUID())"
        let settings = UserDefaults(suiteName: suite)!
        defer { settings.removePersistentDomain(forName: suite) }
        let file = root.appendingPathComponent("todos.json")
        let store = Store(file: file, defaults: settings)
        let clock = store.focus
        store.save("Focus")
        let id = store.tasks[0].id
        let now = Date()
        clock.toggle(id, now: now)
        precondition(clock.remaining(at: now.addingTimeInterval(60)) == 1440)
        clock.toggle(id, now: now.addingTimeInterval(100))
        precondition(clock.paused && clock.remaining(at: now.addingTimeInterval(1000)) == 1400)
        let restored = Store(file: file, defaults: settings)
        precondition(restored.focus.task == id && restored.focus.paused)
        clock.toggle(id, now: now.addingTimeInterval(1000))
        precondition(clock.remaining(at: now.addingTimeInterval(1500)) == 900)
        var notices = 0
        clock.configure(focus: 25, rest: 0)
        clock.onFinish = { _ in notices += 1 }
        clock.refresh(now: now.addingTimeInterval(2500))
        clock.refresh(now: now.addingTimeInterval(3000))
        precondition(clock.task == nil && notices == 1 && !store.tasks[0].done)
        let geometry = Geometry(screen: CGRect(x: 0, y: 0, width: 1512, height: 982),
                                menu: 38, safe: 38, left: 666, right: 666)
        precondition(geometry.noticeRect.midX == geometry.centerX && geometry.noticeRect.maxY == geometry.screen.maxY)
        let inbox = CodexInbox(home: root)
        let island = Island(geometry: geometry, store: store, media: media, inbox: inbox)
        defer { island.tearDown() }
        island.open()
        let board = island.dashboard!
        let control = board.timerControl
        precondition(control.frame.minX > board.tabs.frame.maxX && control.frame.maxX == board.more.frame.minX)
        precondition(board.pin.isHidden && !board.pin.isEnabled)
        precondition(control.toggle.stamp.string == "25:00" && control.stop.isHidden)
        let row = board.tableView(board.table, viewFor: nil, row: 0) as! ListRow
        row.start.onPress?()
        precondition(clock.task == id && !control.stop.isHidden)
        control.toggle.performClick(nil)
        precondition(clock.paused && clock.task == id)
        control.toggle.performClick(nil)
        precondition(!clock.paused && clock.task == id)
        row.configure(task: store.tasks[0], owner: board)
        row.layoutSubtreeIfNeeded()
        precondition(!row.stop.isHidden && row.start.frame.maxX < row.stop.frame.minX)
        row.start.onPress?()
        precondition(clock.paused)
        row.stop.onPress?()
        precondition(!clock.active && control.stop.isHidden)
        clock.toggle(id)
        store.toggle(id)
        precondition(clock.task == nil)
        store.toggle(id)
        clock.toggle(id)
        store.delete(id)
        precondition(clock.task == nil && notices == 1)
        print("PASS — 25 minute focus, pause, resume, restore, wake, completion, task deletion and row controls")
        precondition(store.tasks.isEmpty && !clock.active && !control.isHidden)
        control.toggle.performClick(nil)
        precondition(clock.active && clock.task == nil && !clock.paused && !control.stop.isHidden)
        precondition(control.toggle.frame.maxX <= control.stop.frame.minX)
        precondition(store.tasks.isEmpty && Store(file: file, defaults: settings).focus.active)
        board.show(.shelf)
        control.toggle.performClick(nil)
        precondition(clock.paused && control.toggle.toolTip?.hasPrefix("继续专注") == true)
        island.collapse(animated: false)
        island.open(.codex)
        control.toggle.performClick(nil)
        precondition(clock.active && !clock.paused && control.toggle.toolTip?.hasPrefix("暂停专注") == true)
        board.show(.todos)
        store.save("Unrelated")
        store.delete(store.tasks[0].id)
        precondition(clock.active && clock.task == nil && !control.stop.isHidden)
        control.stop.performClick(nil)
        precondition(!clock.active && control.stop.isHidden)
        precondition(control.toggle.stamp.string == "25:00")
        clock.toggle(nil, now: Date().addingTimeInterval(-1495))
        precondition(control.toggle.stamp.string == "00:05")
        clock.refresh(now: Date().addingTimeInterval(6))
        precondition(!clock.active && notices == 2 && control.stop.isHidden)
        print("PASS — standalone toolbar timer, empty task list, all tabs, persistence, task edits and expiry")

        // The compact island must stay visually identical across focus states.
        island.collapse(animated: false)
        func compactPixels() -> Data {
            let capsule = island.surface.capsule
            island.surface.layoutSubtreeIfNeeded()
            let image = capsule.bitmapImageRepForCachingDisplay(in: capsule.bounds)!
            capsule.cacheDisplay(in: capsule.bounds, to: image)
            return image.representation(using: .png, properties: [:])!
        }
        let idle = compactPixels()
        clock.toggle(nil)
        precondition(clock.active && compactPixels() == idle)
        clock.toggle(nil)
        precondition(clock.paused && compactPixels() == idle)
        clock.stop()
        precondition(compactPixels() == idle)
        print("PASS — no compact progress line when running, paused or stopped")

        let dbFile = root.appendingPathComponent("history.sqlite")
        var db: OpaquePointer?
        precondition(sqlite3_open(dbFile.path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }
        func run(_ sql: String) { precondition(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK) }
        run("""
            CREATE TABLE thread_turns(thread_id,turn_id,status,root_turn_id,first_user_item_id,completed_at,error_json,rollout_ordinal);
            CREATE TABLE thread_items(thread_id,turn_id,item_type,completed_at_ms);
            INSERT INTO thread_turns VALUES
                ('a','one','inProgress','one','u',NULL,NULL,1),
                ('b','two','waitingOnApproval','two','u',NULL,NULL,1),
                ('c','three','inProgress','one','u',NULL,NULL,1),
                ('d','four','interrupted',NULL,'u',NULL,NULL,1),
                ('e','five','inProgress',NULL,NULL,NULL,NULL,1);
            """)
        precondition(CodexActivity.read(dbFile) == ["a": .working, "b": .approval])
        run("INSERT INTO thread_items VALUES ('a','one','requestUserInput',NULL)")
        precondition(CodexActivity.read(dbFile)?["a"] == .reply)
        run("INSERT INTO thread_items VALUES ('a','one','commandExecutionApproval',NULL)")
        precondition(CodexActivity.read(dbFile)?["a"] == .approval)
        run("UPDATE thread_turns SET status='waitingOnUserInput' WHERE thread_id='b'")
        precondition(CodexActivity.read(dbFile)?["b"] == .reply)
        run("UPDATE thread_turns SET status='requiresAction' WHERE thread_id='b'")
        precondition(CodexActivity.read(dbFile)?["b"] == .approval)
        run("INSERT INTO thread_items VALUES ('b','two','userInputRequest',NULL)")
        precondition(CodexActivity.read(dbFile)?["b"] == .reply)
        run("UPDATE thread_items SET completed_at_ms=10; UPDATE thread_turns SET status='completed' WHERE thread_id='b'")
        precondition(CodexActivity.read(dbFile) == ["a": .working])
        media.receive(.init(title: "Track", playing: true))
        inbox.updateActivity(["a":.working])
        let capsule = island.surface.capsule
        precondition(capsule.completion.activity == .working && capsule.levels.isHidden && !island.canShowLevels)
        inbox.updateActivity(["a":.working,"c":.reply])
        precondition(capsule.completion.activity == .reply && capsule.levels.isHidden)
        inbox.updateActivity(["a":.working,"b":.approval,"c":.reply])
        precondition(capsule.completion.activity == .approval && capsule.levels.isHidden)
        inbox.receive([.init(thread: "done", turn: "t")])
        inbox.updateActivity([:])
        precondition(capsule.completion.count == 1 && capsule.levels.isHidden)
        inbox.receive([.init(thread:"done", turn:"t", alreadyRead:true)])
        precondition(capsule.completion.count == 0 && capsule.levels.isHidden == !media.rhythmEnabled)
        print("PASS — working, explicit approval, user input, completion priority and interrupted/background turns")
    }
}
