import AppKit

extension NookTests {
    static func testNoticeMotion() throws {
        var style = IslandPreferences()
        style.speed = 0
        style.priorities = [.meeting: 2, .headset: 0]
        let old = try JSONEncoder().encode(style)
        precondition(!String(decoding: old, as: UTF8.self).contains("noticeEffects"))
        let loaded = try JSONDecoder().decode(IslandPreferences.self, from: old)
        precondition(NoticeEvent.all.allSatisfy { loaded.effect(for: $0) == .signature })
        style.setEffect(.fade, for: .banner(.headset))
        style.setEffect(.still, for: .codex)
        let saved = try JSONDecoder().decode(IslandPreferences.self, from: JSONEncoder().encode(style))
        precondition(saved == style && saved.priority(.headset) == 0 && saved.priority(.meeting) == 2)
        precondition(saved.effect(for: .headset) == .fade && saved.effect(for: .codex) == .still)
        precondition(saved.effect(for: .download) == .signature && saved.effect(for: nil) == .fade)

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("NookEffects-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("sample.txt")
        try Data("sample".utf8).write(to: file)
        let store = Store(file: root.appendingPathComponent("tasks.json"))
        store.appearance = style
        let panel = PreferencesPanel(store: store, media: Media())
        panel.select(.notifications)
        func views<T>(_ type: T.Type, _ parent: NSView) -> [T] {
            ([parent as? T].compactMap { $0 }) + parent.subviews.flatMap { views(type, $0) }
        }
        let content = panel.contentView!
        let tabs = views(NSSegmentedControl.self, content).first { $0.label(forSegment: 0) == "优先级" }!
        tabs.selectedSegment = 1
        tabs.sendAction(tabs.action, to: tabs.target)
        let sample = views(NoticeSample.self, content).first!
        let choices = views(NSSegmentedControl.self, content).filter { $0.label(forSegment: 0) == "静止" }
        precondition(choices.count == 7)
        let demo = views(NoticeView.self, sample).first!
        let mark = views(CompletionMark.self, sample).first!
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        for (i, event) in NoticeEvent.all.enumerated() {
            let control = choices.first { $0.tag == i }!
            for effect: NoticeEffect in [.still, .fade, .signature] {
                control.selectedSegment = effect.rawValue
                control.sendAction(control.action, to: control.target)
                precondition(store.appearance.effect(for: event) == effect && sample.event == event)
                precondition(store.appearance.priorities == style.priorities && store.files.isEmpty)
                precondition(demo.download.urls.isEmpty && demo.join.link == nil)
                let animate = !reduced && effect != .still
                if event == .codex {
                    precondition(mark.count == 1 && !mark.isHidden && demo.isHidden)
                    let arrival = mark.layer?.animation(forKey: "status")
                    precondition((arrival != nil) == animate)
                    if animate { precondition((arrival is CAAnimationGroup) == (effect == .signature)) }
                } else {
                    precondition(mark.isHidden && !demo.isHidden)
                    precondition((demo.layer?.animation(forKey: "appear") != nil) == animate)
                    let motion = demo.art.layer?.animation(forKey: "arrival") != nil ||
                        demo.art.layer?.sublayers?.contains { $0.animation(forKey: "trace") != nil } == true ||
                        demo.layer?.sublayers?.contains { $0.animation(forKey: "pulse") != nil } == true
                    precondition(motion == (animate && effect == .signature))
                }
            }
        }
        precondition(store.appearance.noticeEffects == nil)
        views(NSButton.self, content).first { $0.toolTip == "预览蓝牙耳机" }!.performClick(nil)
        precondition(sample.event == .banner(.headset) && demo.accessibilityLabel() != nil)
        store.appearance.setEffect(.still, for: .banner(.meeting))
        views(NSButton.self, content).first { $0.title == "恢复本页默认值" }!.performClick(nil)
        precondition(store.appearance.noticeEffects == nil && store.appearance.priorities == style.priorities)
        panel.select(.look)
        precondition(sample.superview == nil && demo.isHidden && mark.layer?.animation(forKey: "status") == nil)
        panel.close()
        print("PASS — seven live previews, 21 motion choices, legacy settings, independent priorities and reset")

        let host = Canvas(frame: CGRect(x: 0, y: 0, width: 320, height: 56))
        host.wantsLayer = true
        let banner = NoticeView(frame: host.bounds)
        host.addSubview(banner)
        let meeting = URL(string: "https://example.com/test")!
        let files = IslandNotice.download([file])
        banner.display(files, animated: true)
        banner.layoutSubtreeIfNeeded()
        precondition(banner.hitTest(CGPoint(x: 90, y: 28)) === banner.download)
        let first = banner.layer?.sublayers?.first { $0.animation(forKey: "pulse") != nil }
        banner.display(.download([file, file]), animated: true)
        if !reduced { precondition(first != nil && first?.superlayer === banner.layer) }
        banner.dismiss(animated: true)
        precondition(banner.download.urls.isEmpty && banner.hitTest(CGPoint(x: 90, y: 28)) == nil)
        banner.display(.agenda("Meeting", "10:30", meeting), animated: true)
        RunLoop.main.run(until: Date().addingTimeInterval(0.18))
        precondition(!banner.isHidden && banner.join.link == meeting && first?.superlayer == nil)
        banner.display(files, animated: true, replay: false)
        precondition(banner.download.urls == [file] && banner.art.layer?.animation(forKey: "arrival") == nil)
        precondition(banner.layer?.animation(forKey: "appear") == nil)
        banner.dismiss()
        let alerts: [IslandNotice] = [.focusFinished(25, 5), .system(.cpu(95)), .headphones("Headset", 35),
                                      .download([file, file]), .agenda("Meeting", "10:30", meeting)]
        for i in 0..<(CommandLine.arguments.contains("--stress") ? 2000 : 100) {
            autoreleasepool {
                banner.display(alerts[i % alerts.count], animated: true)
                precondition((banner.layer?.sublayers ?? []).filter { $0.animation(forKey: "pulse") != nil }.count <= 1)
                if i % 50 == 49 { CATransaction.flush() }
            }
        }
        banner.dismiss()
        precondition(banner.isHidden && banner.download.urls.isEmpty && banner.join.link == nil)
        precondition(banner.art.layer?.sublayers?.isEmpty != false && banner.art.layer?.animationKeys()?.isEmpty != false)
        precondition(banner.layer?.sublayers?.contains { $0.animation(forKey: "pulse") != nil } != true)
        print("PASS — coalesced notices, drag target, meeting interruption, handoff and animation cleanup")

        let geometry = Geometry(screen: CGRect(x: -25000, y: -25000, width: 1440, height: 900),
                                menu: 30, safe: 0, left: nil, right: nil)
        let island = Island(geometry: geometry, store: store, media: Media(), inbox: CodexInbox(home: root))
        defer { island.tearDown() }
        island.panel.ignoresMouseEvents = true
        island.display()
        island.open(.todos)
        let board = island.dashboard!
        board.notice(file.lastPathComponent, files: [file], event: files)
        let icon = views(NoticeArt.self, board).first!
        precondition(!icon.isHidden && board.download.urls == [file])
        precondition(icon.hitTest(icon.frame.origin) == nil && board.download.frame.contains(icon.frame))
        if !reduced { precondition(icon.layer?.animation(forKey: "arrival") != nil) }
        store.appearance.setEffect(.still, for: .banner(.download))
        precondition(board.download.urls == [file] && icon.layer?.animation(forKey: "arrival") == nil)
        board.hideDownload()
        precondition(icon.isHidden && !board.showingNotice)
        board.notice("Meeting", meeting: meeting, event: .agenda("Meeting", "10:30", meeting))
        precondition(!icon.isHidden && board.join.link == meeting)
        board.notice("Test")
        precondition(icon.isHidden && board.join.link == nil)
        island.collapse(animated: false)
        print("PASS — expanded notices preserve file and meeting actions while editing motion settings")
    }
}
