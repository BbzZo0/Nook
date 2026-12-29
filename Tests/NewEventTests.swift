import AppKit
import EventKit

extension NookTests {
    static func testAgendaRemoval() {
        let source = FixtureAgenda()
        source.authorization = .fullAccess
        let agenda = Agenda { source }
        let start = Calendar.current.startOfDay(for: Date()).addingTimeInterval(10*3600)
        func occurrence(_ offset: TimeInterval) -> AgendaEntry {
            var item = source.event("重复日程", start.addingTimeInterval(offset))
            item.removal = .init(calendarID: "work", occurrence: item.start, modified: nil, hasAttendees: true)
            item.meeting = URL(string: "https://meet.google.com/abc-defg-hij")
            return item
        }
        let first = occurrence(0), second = occurrence(7200)
        let readOnly = source.event("只读", start.addingTimeInterval(14400))
        source.rows = [first,second,readOnly]
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("NookAgendaDelete-\(UUID())")
        let store = Store(file: root.appendingPathComponent("tasks.json"), agenda: agenda)
        let island = Island(geometry: Geometry(NSScreen.screens[0]), store: store, media: Media(),
                            inbox: CodexInbox(home: root))
        defer { island.tearDown() }
        island.open(.agenda)
        let board = island.dashboard!
        func row(_ index: Int) -> AgendaRow {
            let view = board.tableView(board.table, viewFor: nil, row: index) as! AgendaRow
            view.layoutSubtreeIfNeeded()
            return view
        }
        let view = row(1)
        precondition(row(2).remove.isHidden && !view.remove.isHidden && view.confirm.isHidden)
        let button = view.remove.frame
        view.remove.onPress?()
        view.layoutSubtreeIfNeeded()
        precondition(!view.confirm.isHidden && !view.cancel.isHidden && view.join.isHidden)
        precondition(!button.intersects(view.confirm.frame))
        view.cancel.onPress?()
        precondition(source.removals.isEmpty && view.confirm.isHidden && !view.remove.isHidden)
        view.remove.onPress?()
        view.confirm.onPress?()
        view.confirm.onPress?()
        var error: AgendaError?
        func attempt(_ item: AgendaEntry) {
            error = nil
            agenda.remove(item) { if case .failure(let problem) = $0 { error = problem } }
        }
        attempt(second)
        precondition(error == .removing && source.removals.map(\.key) == [second.key])
        source.removalResult?(.failure(.removeFailed))
        precondition(agenda.entries.count == 3 && !view.remove.isHidden)
        attempt(readOnly)
        precondition(error == .readOnly)
        var stale = second
        stale.removal = .init(calendarID: "work", occurrence: second.start, modified: Date(), hasAttendees: true)
        attempt(stale)
        precondition(error == .changed && source.removals.count == 1)
        let retry = row(1)
        retry.remove.onPress?()
        retry.confirm.onPress?()
        source.rows.remove(at: 1)
        source.removalResult?(.success(()))
        precondition(source.removals.count == 2 && agenda.entries.map(\.key) == [first.key,readOnly.key])
        precondition(board.table.numberOfRows == 2)
        attempt(second)
        precondition(error == .changed)
        source.authorization = .denied
        attempt(first)
        precondition(error == .access && source.removals.count == 2)
        print("PASS — calendar delete confirmation, cancel, occurrence, duplicate, changed, read-only, retry and denial")
    }

    static func testNewEvent(_ board: Dashboard, backend: FixtureAgenda, day: DateInterval) throws {
        let agenda = board.store.agenda
        let cal = Calendar.current
        let first = cal.date(bySettingHour: 14, minute: 30, second: 0, of: day.start)!
        let last = first.addingTimeInterval(3600)
        let personal = AgendaTarget(id: "private", name: "个人", account: "iCloud", isDefault: false)
        backend.targets.insert(personal, at: 0)
        agenda.refresh()
        let plus = board.agendaBar!.add
        func press(_ code: UInt16, _ flags: NSEvent.ModifierFlags = []) {
            let panel = board.window!
            let char = code == 36 ? "\r" : "\u{1b}"
            panel.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 1,
                windowNumber: panel.windowNumber, context: nil, characters: char, charactersIgnoringModifiers: char,
                isARepeat: false, keyCode: code)!)
        }
        precondition(!plus.isHiddenOrHasHiddenAncestor && plus.frame.maxX <= board.agendaBar!.bell.frame.minX)
        plus.performClick(nil)
        let editor = board.agendaEditor!
        precondition(board.editingAgenda && board.scroll.isHidden && board.agendaBar!.isHidden)
        precondition(editor.targetID == "work" && !editor.saving && editor.frame.maxY < board.frame.height)
        editor.title.stringValue = "   "
        editor.submit()
        precondition(backend.writes.isEmpty && !editor.saving)
        editor.title.stringValue = "  设计复盘  "
        editor.place.stringValue = "  会议室 A  "
        editor.day.dateValue = first
        editor.start.dateValue = first
        editor.end.dateValue = first
        editor.submit()
        precondition(backend.writes.isEmpty)
        editor.end.dateValue = last
        let choose = NSMenuItem()
        choose.representedObject = personal.id
        editor.selectCalendar(choose)
        board.show(.todos)
        precondition(board.entry.stringValue == "尚未保存" && editor.isHidden)
        board.today.performClick(nil)
        precondition(board.agendaEditor === editor && board.editingAgenda && editor.targetID == personal.id)
        editor.save.performClick(nil)
        editor.submit()
        editor.discard()
        precondition(backend.writes.count == 1 && editor.saving && !editor.save.isEnabled)
        let draft = backend.writes[0]
        precondition(draft.target == personal.id && draft.title == "设计复盘" && draft.location == "会议室 A")
        precondition(!draft.allDay && draft.start == first && draft.end == last)
        backend.writeResult?(.failure(.failed))
        precondition(board.agendaEditor === editor && editor.title.stringValue.contains("设计复盘") && !editor.saving)
        backend.targets.removeFirst()
        agenda.refresh()
        editor.submit()
        precondition(backend.writes.count == 1 && editor.targetID == nil)
        choose.representedObject = "work"
        editor.selectCalendar(choose)
        editor.submit()
        precondition(backend.writes.count == 2 && backend.writes.last?.target == "work")
        let result = backend.event(draft.title, first)
        backend.rows.append(result)
        backend.writeResult?(.success(result.id))
        precondition(board.agendaEditor == nil && !board.scroll.isHidden && !board.agendaBar!.isHidden)
        precondition(agenda.entries.filter { $0.id == result.id }.count == 1)
        precondition(board.table.numberOfRows == agenda.entries.count)
        print("PASS — calendar target, title, time, retry, duplicate save guard, in-memory draft and refresh")
        plus.performClick(nil)
        let all = board.agendaEditor!
        all.title.stringValue = "全天安排"
        all.allDay.performClick(nil)
        precondition(all.start.isHidden && all.end.isHidden)
        all.day.dateValue = first
        press(36, .command)
        let full = backend.writes.last!
        precondition(full.allDay && full.start == day.start && full.end == day.end)
        backend.writeResult?(.success("all"))
        plus.performClick(nil)
        press(53)
        precondition(board.agendaEditor == nil && backend.writes.count == 3)
        backend.targets.removeAll()
        agenda.refresh()
        plus.performClick(nil)
        let empty = board.agendaEditor!
        empty.title.stringValue = "无可写日历"
        empty.submit()
        precondition(backend.writes.count == 3 && empty.targetID == nil)
        empty.discard()
        var pacific = Calendar(identifier: .gregorian)
        pacific.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let shortDay = pacific.date(from: DateComponents(year: 2026,month:3,day:8))!
        let longDay = pacific.date(from: DateComponents(year: 2026,month:11,day:1))!
        for (date, hours) in [(shortDay, 23), (longDay, 25)] {
            let event = try NewEvent(title:"全天",location:"",target:"test",day:date,from:first,to:first,
                                     allDay:true,calendar:pacific)
            precondition(event.end.timeIntervalSince(event.start) == Double(hours*3600))
        }
        let ten = pacific.date(bySettingHour:22,minute:0,second:0,of:shortDay)!
        let one = pacific.date(bySettingHour:1,minute:0,second:0,of:shortDay)!
        let overnight = try NewEvent(title:"跨日",location:"",target:"test",day:shortDay,
                                     from:ten,to:one,allDay:false,calendar:pacific)
        precondition(overnight.end.timeIntervalSince(overnight.start) == 3*3600)
        print("PASS — cancel, no writable calendar, overnight, 23-hour and 25-hour all-day events")
    }
}
