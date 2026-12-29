import AppKit
import EventKit

/// The last values shared with this exact reminder. Three-way merge prevents
/// an offline title edit from undoing a completion in Reminders, or vice versa.
struct ReminderLink: Equatable, Codable {
    var identifier: String
    var externalID: String?
    var title: String
    var done: Bool
}

protocol ReminderBackend {
    func read(_ link: ReminderLink) -> ReminderLink?
    func write(_ value: Todo, date: DateComponents?) throws -> ReminderLink
}

protocol ReminderAccess: ReminderBackend {
    var authorization: EKAuthorizationStatus { get }
    func request(_ completion: @escaping (Bool) -> Void)
    func remove(_ link: ReminderLink) throws
}

enum ReminderMerge {
    static func today(now: Date = Date(), zone: TimeZone = .current) -> DateComponents {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        var day = calendar.dateComponents([.year, .month, .day], from: now)
        day.calendar = calendar
        return day
    }

    static func sync(_ task: Todo, with backend: ReminderBackend, day: DateComponents) throws -> Todo {
        var result = task
        guard let link = task.link else {
            guard !task.done else { return task }
            result.link = try backend.write(task, date: day)
            return result
        }
        // Never duplicate a reminder on a transient lookup failure or remote deletion.
        guard let current = backend.read(link) else { throw SyncError.missing }
        if link.title == task.title { result.title = current.title }
        if link.done == task.done { result.done = current.done }
        result.link = current
        if result.title != current.title || result.done != current.done {
            let reopen = current.done && !result.done
            result.link = try backend.write(result, date: reopen ? day : nil)
        }
        return result
    }

    // A local edit or removal can occur while EventKit is working off the main thread.
    static func applying(_ changes: [UUID: (original: Todo, result: Todo)], to items: [Todo]) -> [Todo] {
        let merged = items.map { item -> Todo in
            guard let change = changes[item.id] else { return item }
            var value = item
            if value.title == change.original.title { value.title = change.result.title }
            if value.done == change.original.done { value.done = change.result.done }
            value.link = change.result.link
            return value
        }
        return merged.filter { !$0.done } + merged.filter(\.done)
    }
}

private enum SyncError: Error { case missing, unavailable }

private final class SystemReminders: ReminderAccess {
    private let events = EKEventStore()
    var authorization: EKAuthorizationStatus { EKEventStore.authorizationStatus(for: .reminder) }
    func request(_ completion: @escaping (Bool) -> Void) {
        events.requestFullAccessToReminders { allowed, _ in completion(allowed) }
    }

    func remove(_ link: ReminderLink) throws {
        guard authorization == .fullAccess else { throw SyncError.unavailable }
        // A previous successful commit may already have removed the reminder.
        // Never fall back to matching a title or deleting multiple candidates.
        guard let item = reminder(for: link) else {
            if let external = link.externalID, !external.isEmpty,
               events.calendarItems(withExternalIdentifier: external).contains(where: { $0 is EKReminder }) {
                throw SyncError.unavailable
            }
            return
        }
        guard item.calendar.allowsContentModifications else { throw SyncError.unavailable }
        do { try events.remove(item, commit: true) }
        catch { events.reset(); throw error }
    }

    private func reminder(for link: ReminderLink) -> EKReminder? {
        if let value = events.calendarItem(withIdentifier: link.identifier) as? EKReminder {
            return value
        }
        // EventKit may reissue local identifiers after an account sync.
        guard let external = link.externalID, !external.isEmpty else { return nil }
        let matches = events.calendarItems(withExternalIdentifier: external).compactMap { $0 as? EKReminder }
        return matches.count == 1 ? matches.first : nil
    }

    private func state(_ reminder: EKReminder) -> ReminderLink {
        ReminderLink(identifier: reminder.calendarItemIdentifier,
                     externalID: reminder.calendarItemExternalIdentifier,
                     title: reminder.title ?? "", done: reminder.isCompleted)
    }

    func read(_ link: ReminderLink) -> ReminderLink? {
        reminder(for: link).map(state)
    }

    func write(_ value: Todo, date: DateComponents?) throws -> ReminderLink {
        let reminder: EKReminder
        if let link = value.link {
            guard let found = self.reminder(for: link) else { throw SyncError.missing }
            reminder = found
        } else {
            guard let list = events.defaultCalendarForNewReminders(), list.allowsContentModifications else {
                throw SyncError.unavailable
            }
            reminder = EKReminder(eventStore: events)
            reminder.calendar = list
        }
        guard reminder.calendar.allowsContentModifications else { throw SyncError.unavailable }
        reminder.title = value.title
        if let date {
            reminder.startDateComponents = date
            reminder.dueDateComponents = date
        }
        if reminder.isCompleted != value.done { reminder.isCompleted = value.done }
        do {
            try events.save(reminder, commit: true)
        } catch {
            events.reset()
            throw error
        }
        return state(reminder)
    }
}

final class ReminderSync: NSObject {
    private weak var store: Store?
    private let worker = DispatchQueue(label: "local.nook.reminders", qos: .utility)
    private var backend: ReminderAccess?
    private let defaults: UserDefaults?
    private(set) var creating = Set<UUID>()
    private var disabled = false
    private var refresh: DispatchWorkItem?
    private(set) var isSyncing = false
    private var again = false
    private var lastFailure: String?
    static let status = Notification.Name("NookRemindersStatus")
    private let key = "disableReminderSync"
    var enabled: Bool {
        get { !disabled }
        set {
            disabled = !newValue
            defaults?.set(disabled, forKey: key)
            if newValue { run(explicit: true) }
        }
    }

    init(store: Store, defaults: UserDefaults?, backend: ReminderAccess?) {
        self.store = store
        self.defaults = defaults
        self.backend = backend
        disabled = defaults?.bool(forKey: key) == true
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(calendarChanged),
            name: .EKEventStoreChanged, object: nil)
        if !store.tasks.isEmpty || !store.deletions.isEmpty { run() }
    }

    deinit {
        refresh?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func calendarChanged() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.enabled, let store = self.store, !store.tasks.isEmpty || !store.deletions.isEmpty else { return }
            self.refresh?.cancel()
            let item = DispatchWorkItem { [weak self] in self?.run() }
            self.refresh = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: item)
        }
    }

    private func notify(_ text: String) {
        NotificationCenter.default.post(name: Self.status, object: self, userInfo: ["message": text])
    }

    func run(explicit: Bool = false) {
        guard enabled, let store, !store.failedToRead else { return }
        guard !isSyncing else { again = true; return }
        let items = store.tasks
        let deletions = store.deletions
        guard explicit || !deletions.isEmpty || items.contains(where: { !$0.done || $0.link != nil }) else { return }
        let system = backend ?? SystemReminders()
        backend = system
        switch system.authorization {
        case .fullAccess: break
        case .notDetermined:
            isSyncing = true
            system.request { [weak self] allowed in
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.isSyncing = false
                    self.again = false
                    if allowed { self.run(explicit: explicit) }
                    else { self.notify("仅保存在本机，未获提醒事项权限") }
                }
            }
            return
        default:
            if explicit, let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders") {
                NSWorkspace.shared.open(url)
            } else { notify("仅保存在本机，未获提醒事项权限") }
            return
        }
        creating = Set(items.filter { $0.link == nil && !$0.done }.map(\.id))
        isSyncing = true
        worker.async { [weak self] in
            let day = ReminderMerge.today()
            var changes = [UUID: (original: Todo, result: Todo)]()
            var failure: String?
            var removed = Set<UUID>()
            for task in deletions {
                guard let link = task.link else { continue }
                do {
                    try system.remove(link)
                    removed.insert(task.id)
                } catch {
                    failure = "系统提醒未能删除，将重试"
                }
            }
            for task in items {
                do {
                    let changed = try ReminderMerge.sync(task, with: system, day: day)
                    if task != changed { changes[task.id] = (task, changed) }
                } catch SyncError.missing {
                    failure = failure ?? "部分提醒已移除，本机仍保留"
                } catch {
                    failure = "提醒事项暂时不可用，已存本机"
                }
            }
            DispatchQueue.main.async { [weak self, changes, failure, removed] in
                guard let self, let store = self.store else { return }
                self.creating.removeAll()
                let saved = store.finishSync(changes, removed: removed)
                if !saved { self.notify("未能保存提醒事项的关联") }
                if let failure, explicit || failure != self.lastFailure { self.notify(failure) }
                if explicit && saved && failure == nil { self.notify("已连接提醒事项") }
                self.lastFailure = failure
                self.isSyncing = false
                if self.again { self.again = false; self.run() }
            }
        }
    }
}
