import AppKit
import EventKit
import Quartz

final class FixtureAgenda: AgendaSource {
    var authorization: EKAuthorizationStatus = .notDetermined
    var requests = 0
    var answer: ((Bool) -> Void)?
    var rows = [AgendaEntry]()
    var hold = false
    var respond: (([AgendaEntry]) -> Void)?
    func request(_ callback: @escaping (Bool) -> Void) { requests += 1; answer = callback }
    var targets = [AgendaTarget(id: "work", name: "工作", account: "iCloud", isDefault: true)]
    var writes = [NewEvent]()
    var writeResult: ((Result<String, AgendaError>) -> Void)?
    var removals = [AgendaEntry]()
    var removalResult: ((Result<Void, AgendaError>) -> Void)?
    func remove(_ entry: AgendaEntry, done: @escaping (Result<Void, AgendaError>) -> Void) {
        removals.append(entry)
        removalResult = done
    }
    var pulls = 0
    func fetch(_ interval: DateInterval, refreshSources: Bool, done: @escaping ([AgendaEntry], [AgendaTarget]) -> Void) {
        if refreshSources { pulls += 1 }
        if hold { respond = { [targets] in done($0, targets) } } else { done(rows, targets) }
    }
    func add(_ draft: NewEvent, done: @escaping (Result<String, AgendaError>) -> Void) {
        writes.append(draft)
        writeResult = done
    }
    func event(_ title: String, _ start: Date, allDay: Bool = false, length: Double = 3600) -> AgendaEntry {
        AgendaEntry(id: title, title: title, start: start, end: start.addingTimeInterval(length),
                    allDay: allDay, location: "线上会议", calendar: "工作", color: NSColor.systemBlue.cgColor)
    }
}

extension NookTests {
    static func testExtras() throws {
        testAgendaRemoval()
        let backend = FixtureAgenda()
        let now = Date()
        let day = Calendar.current.dateInterval(of: .day, for: now)!
        let event = backend.event("设计评审", day.start.addingTimeInterval(12*3600))
        let nearMidnight = backend.event("跨日会议", day.end.addingTimeInterval(120))
        let holiday = backend.event("全天活动", day.start, allDay: true)
        let noon = event.start
        let rows = [event, nearMidnight, holiday]
        func plan(_ at: Date, _ delivered: Set<String> = []) -> AgendaPlan {
            AgendaPlan(rows: rows, now: at, day: day, alerts: true, delivered: delivered)
        }
        let scheduled = plan(noon.addingTimeInterval(-360))
        precondition(scheduled.today.map(\.title) == ["全天活动","设计评审"])
        precondition(scheduled.next == noon.addingTimeInterval(-300))
        precondition(plan(scheduled.next).due.map(\.key) == [event.key])
        precondition(plan(scheduled.next, [event.key]).due.isEmpty)
        precondition(plan(noon).due.isEmpty)
        precondition(plan(day.end.addingTimeInterval(-155)).due.map(\.key) == [nearMidnight.key])
        print("PASS — calendar ordering, all-day suppression, lead time, duplicate and midnight")

        let agenda = Agenda { backend }
        var notices = [IslandNotice]()
        agenda.onNotice = { notices.append($0) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("NookExtras-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = Store(file: root.appendingPathComponent("tasks.json"), agenda: agenda)
        let island = Island(geometry: Geometry(NSScreen.screens[0]), store: store, media: Media(), inbox: CodexInbox(home:root))
        let windows = store.windows
        defer { windows.closeAll(); island.tearDown() }
        agenda.refresh()
        precondition(backend.requests == 0)
        island.open(.todos)
        let board = island.dashboard!
        let button = board.today
        let field = board.entry.superview!
        precondition(!button.isHidden && button.image != nil && button.toolTip == "今日日程")
        precondition(button.frame.minX - field.frame.maxX == 8 && button.frame.midY == field.frame.midY)
        precondition(button.frame.maxX == board.playback.frame.maxX && button.frame.height == field.frame.height)
        precondition(button.frame.width == 36 && button.iconFrame.midX == button.bounds.midX)
        precondition(board.entry.frame.maxX < field.bounds.width && board.entry.frame.width > 200)
        let today = Calendar.current.component(.day, from: now)
        let icon = button.image
        board.reload()
        precondition(button.day == today && icon === button.image)
        button.update(day.end)
        precondition(button.day != today)
        NotificationCenter.default.post(name: .NSCalendarDayChanged, object: nil)
        precondition(button.day == today && backend.requests == 0 && !agenda.enabled)
        board.entry.stringValue = "尚未保存"
        board.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        button.performClick(nil)
        precondition(board.page == .agenda && button.isHidden && field.isHidden)
        precondition(agenda.state == .requesting && backend.requests == 1)
        agenda.open()
        precondition(backend.requests == 1)
        backend.authorization = .denied
        backend.answer?(false)
        precondition(agenda.state == .denied && board.agendaBar?.settings.isHidden == false)
        board.agendaBar?.close.performClick(nil)
        precondition(board.page == .todos && !button.isHidden && board.entry.stringValue == "尚未保存")
        board.show(.shelf)
        precondition(button.isHidden)
        board.tabs.todos.performClick(nil)
        button.performClick(nil)
        precondition(board.page == .agenda && backend.requests == 1 && store.tasks.isEmpty)
        print("PASS — today button, date rollover, unchanged toolbar, draft and permission handling")
        backend.authorization = .fullAccess
        backend.rows = [holiday, backend.event("即将开始", now.addingTimeInterval(120))]
        agenda.refresh()
        precondition(notices.count == 1 && notices[0].title == "即将开始" && agenda.state == .ready)
        precondition(board.table.numberOfRows == agenda.entries.count && board.agendaBar?.bell.isHidden == false)
        for _ in 0..<5 { agenda.refresh() }
        precondition(notices.count == 1)
        board.agendaBar?.bell.onPress?()
        backend.rows.append(backend.event("静音", now.addingTimeInterval(150)))
        agenda.refresh()
        precondition(!agenda.alerts && notices.count == 1)
        island.togglePin()
        let pulls = backend.pulls
        board.agendaBar!.refresh.performClick(nil)
        precondition(backend.pulls == pulls + 1)
        precondition(board.agendaBar!.refresh.frame.maxX <= board.agendaBar!.add.frame.minX)
        let phone = backend.event("手机新增", noon)
        backend.rows.append(phone)
        for _ in 0..<5 { NotificationCenter.default.post(name: .EKEventStoreChanged, object: nil) }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.6))
        precondition(agenda.entries.contains { $0.id == phone.id } && backend.pulls == pulls + 1)
        precondition(board.table.numberOfRows == agenda.entries.count && notices.count == 1)
        backend.hold = true
        agenda.refresh()
        agenda.refresh(pull: true)
        backend.hold = false
        backend.respond?([])
        precondition(agenda.entries.contains { $0.id == phone.id } && backend.pulls == pulls + 2)
        print("PASS — remote calendar update, refresh button, delayed result and in-flight refresh")
        island.togglePin()
        try testNewEvent(board, backend: backend, day: day)
        backend.hold = true
        agenda.refresh()
        agenda.disable()
        backend.respond?(backend.rows)
        precondition(agenda.entries.isEmpty && agenda.targets.isEmpty && board.page == .todos && agenda.state == .off)
        print("PASS — opt-in, refusal, calendar reload, silent mode and discarded stale result")

        let pixels = NSBitmapImageRep(bitmapDataPlanes: nil,pixelsWide:1050,pixelsHigh:350,bitsPerSample:8,
           samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:pixels)!
        NSColor.white.setFill()
        NSBezierPath(rect: CGRect(x:0,y:0,width:1050,height:350)).fill()
        for (i, line) in ["灵动岛 今日计划","Nook 2026","Design review 10:30"].enumerated() {
            (line as NSString).draw(at:CGPoint(x:40,y:240-i*95),withAttributes:[.font:NSFont.systemFont(ofSize:58,weight:.medium), .foregroundColor:NSColor.black])
        }
        NSGraphicsContext.restoreGraphicsState()
        let data = pixels.representation(using:.png,properties:[:])!
        let clip = Clip(value:.image(data,.png),preview:"1050 × 350",thumbnail:Picture.decode(data,maxEdge:160),cost:data.count)
        store.clipboard.insert(clip)
        let local = root.appendingPathComponent("Local.txt")
        try Data("Nook preview".utf8).write(to: local)
        store.park([local])
        island.open(.shelf)
        island.surface.layoutSubtreeIfNeeded()
        precondition(board.shelfMenu(row: 0)?.item(withTitle: "重命名…") != nil && board.shelfMenu(row: -1) == nil)
        let point = board.table.convert(CGPoint(x: 48,y: 18), to:nil)
        precondition(board.table.index(at:point) == 0)
        board.table.selectRowIndexes(IndexSet(integer:0), byExtendingSelection:false)
        func space(_ window: NSWindow) {
            let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1,
                windowNumber:window.windowNumber,context:nil,characters:" ",charactersIgnoringModifiers:" ",isARepeat:false,keyCode:49)!
            window.sendEvent(key)
        }
        space(island.panel)
        precondition(windows.preview?.contentView is QLPreviewView)
        space(windows.preview!)
        precondition(windows.preview == nil)
        board.show(.screenshots)
        let menu = board.shelfMenu(row:0)!
        precondition(menu.item(withTitle:"提取文字…") != nil && menu.item(withTitle:"贴到屏幕") != nil)
        board.preview(row:0)
        precondition(windows.preview?.contentView is NSImageView)
        board.preview(row:0)
        precondition(windows.preview == nil)
        print("PASS — Space, Quick Look, screenshot preview, close and contextual actions")

        func awaitResult(_ seconds: Double, _ predicate: () -> Bool) {
            let end = Date().addingTimeInterval(seconds)
            while !predicate(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        }
        menu.performActionForItem(at:menu.indexOfItem(withTitle:"提取文字…"))
        guard let view = windows.recognition?.contentView as? RecognitionView else { preconditionFailure("Missing OCR window") }
        view.layoutSubtreeIfNeeded()
        awaitResult(45) { view.copy.isEnabled }
        precondition(view.result.string.contains("2026") && view.result.string.contains("今日计划"))
        windows.recognition?.close()
        precondition(windows.recognition == nil)
        print("PASS — real local Vision OCR on synthetic Chinese and English text")
        // This offscreen panel cannot own keyboard focus. Keep it open for
        // the asynchronous scan as a focused real search would be.
        if !island.pinned { island.togglePin() }
        let member = local.deletingLastPathComponent().appendingPathComponent("今日计划.pdf")
        precondition(store.groups.save("会议材料", urls: [member]) == nil)
        island.showSearch()
        board.search?.field.stringValue = "今日计划"
        board.search?.refresh()
        awaitResult(30) { board.search?.hits.first?.id == clip.id }
        precondition(board.search?.hits.map(\.scope) == [.shots, .groups])
        board.search?.session.update("2026", scope: .shots, immediate: true)
        awaitResult(2) { board.search?.hits.first?.id == clip.id }
        precondition(board.search?.session.scanStatus == nil)
        board.search?.accept(0)
        precondition(board.page == .screenshots && board.table.selectedRow == 0 && board.search == nil)
        island.togglePin()
        print("PASS — real local OCR search, reuse within session and screenshot navigation")
        menu.performActionForItem(at:menu.indexOfItem(withTitle:"贴到屏幕"))
        awaitResult(3) { !windows.pinned.isEmpty }
        let pin = windows.pinned[clip.id]!
        let size = pin.frame.width
        let picture = pin.contentView as! FloatingPicture
        picture.resize(by:0.7)
        precondition(pin.frame.width < size && pin.level == .floating)
        let wheel = CGEvent(scrollWheelEvent2Source:nil,units:.line,wheelCount:1,wheel1:-1,wheel2:0,wheel3:0)!
        wheel.flags = .maskAlternate
        picture.scrollWheel(with:NSEvent(cgEvent:wheel)!)
        precondition(pin.alphaValue < 1 && pin.alphaValue >= 0.2)
        store.clipboard.clear(screenshots:true)
        precondition(windows.pinned.count == 1)
        picture.closeButton.onPress?()
        precondition(!windows.hasPins)
        print("PASS — pinned image, independent lifetime, resize, opacity and close")
    }
}
