import Foundation
import EventKit

private final class TestList: ReminderAccess {
    var authorization: EKAuthorizationStatus = .fullAccess
    var removals = [String]()
    var readOnly = false
    func request(_ completion: @escaping (Bool) -> Void) { completion(false) }
    func remove(_ link: ReminderLink) throws {
        if readOnly { throw CocoaError(.fileWriteNoPermission) }
        precondition(link.identifier == record?.identifier)
        removals.append(link.identifier)
        record = nil
    }
    var record: ReminderLink?
    var dates: [DateComponents?] = []
    var inserts = 0
    func read(_ link: ReminderLink) -> ReminderLink? {
        link.identifier == record?.identifier ? record : nil
    }
    func write(_ task: Todo, date: DateComponents?) throws -> ReminderLink {
        if task.link == nil { inserts += 1 }
        let linked = ReminderLink(identifier: "test", externalID: nil, title: task.title, done: task.done)
        record = linked
        dates.append(date)
        return linked
    }
}

extension NookTests {
    static func testReminders() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("NookDelete-\(UUID())")
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("tasks.json")
        let remote = TestList()
        func wait(_ condition: () -> Bool, line: UInt = #line) {
            let end = Date().addingTimeInterval(2)
            while !condition() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            precondition(condition(), "Delete timeout at line \(line)")
        }
        do {
            let store = Store(file: url)
            store.connectReminders(using: remote)
            precondition(store.save("马上删除"))
            precondition(store.delete(store.tasks[0].id) && store.tasks.isEmpty)
            wait { store.deletions.isEmpty }
            precondition(remote.removals == ["test"] && remote.record == nil)
            precondition(store.save("同步后删除"))
            wait { store.tasks.first?.link != nil }
            remote.readOnly = true
            precondition(store.delete(store.tasks[0].id) && store.tasks.isEmpty)
            wait { store.reminders?.isSyncing == false }
            precondition(remote.record != nil && store.deletions.count == 1)
        }
        remote.readOnly = false
        let retry = Store(file: url)
        precondition(retry.deletions.count == 1 && retry.tasks.isEmpty)
        retry.connectReminders(using: remote)
        wait { retry.deletions.isEmpty }
        precondition(remote.record == nil && remote.removals.count == 2)
        precondition(retry.save("本地移除"))
        wait { retry.tasks.first?.link != nil }
        retry.reminders?.enabled = false
        precondition(retry.delete(retry.tasks[0].id) && retry.deletions.isEmpty)
        precondition(remote.record != nil && remote.removals.count == 2)
        print("PASS — linked reminder deletion, delete during creation, read-only retry across restart and sync off")
        // Local midnight on the opposite side of UTC, including the previous year.
        let stamp = Date(timeIntervalSince1970: 1_767_225_600)
        let morning = ReminderMerge.today(now: stamp, zone: TimeZone(secondsFromGMT: 28800)!)
        let evening = ReminderMerge.today(now: stamp, zone: TimeZone(secondsFromGMT: -28800)!)
        precondition(morning.hour == nil && morning.minute == nil && morning.second == nil && morning.timeZone == nil)
        precondition(morning.calendar?.identifier == .gregorian)
        precondition(morning.year == 2026 && morning.month == 1 && morning.day == 1)
        precondition(evening.year == 2025 && evening.month == 12 && evening.day == 31)

        let localJSON = Data(#"{"id":"549005B2-07F1-4A20-AA7C-B8376BCE18ED","title":"读书","done":false}"#.utf8)
        let task = try JSONDecoder().decode(Todo.self, from: localJSON)
        let list = TestList()
        let created = try ReminderMerge.sync(task, with: list, day: morning)
        precondition(list.inserts == 1 && list.dates[0] == morning)
        let restored = try JSONDecoder().decode(Todo.self, from: JSONEncoder().encode(created))
        let unchanged = try ReminderMerge.sync(restored, with: list, day: morning)
        precondition(unchanged == created && list.dates.count == 1)
        var rename = created
        rename.title = "阅读第一章"
        list.record?.done = true
        let combined = try ReminderMerge.sync(rename, with: list, day: morning)
        precondition(combined.title == rename.title && combined.done)
        precondition(list.record?.title == rename.title && list.dates[1] == nil)
        list.record?.title = "做读书笔记"
        var undo = combined
        undo.done = false
        let reopened = try ReminderMerge.sync(undo, with: list, day: morning)
        precondition(reopened.title == "做读书笔记" && reopened.done == false)
        precondition(list.inserts == 1 && list.dates[2] == morning)
        let changes = [task.id: (original: task, result: created)]
        var late = task
        late.title = "编辑中"
        let applied = ReminderMerge.applying(changes, to: [late])
        precondition(applied.first?.title == late.title && applied.first?.link == created.link)
        precondition(ReminderMerge.applying(changes, to: []).isEmpty)
        list.record = nil
        let missing = try? ReminderMerge.sync(created, with: list, day: morning)
        precondition(missing == nil && list.inserts == 1)
        print("PASS — today in local time, legacy data, bidirectional merging, concurrent edits and no duplication")
    }
}
