import AppKit
import EventKit

struct AgendaEntry {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let allDay: Bool
    let location: String
    let calendar: String
    let color: CGColor?
    var meeting: URL?
    struct Removal: Equatable {
        let calendarID: String
        let occurrence: Date?
        let modified: Date?
        let hasAttendees: Bool
    }
    var removal: Removal?
    func matchesForRemoval(_ other: AgendaEntry) -> Bool {
        removal != nil && removal == other.removal && id == other.id && start == other.start &&
            end == other.end && title == other.title && allDay == other.allDay && location == other.location
    }
    var key: String { id + "@" + String(start.timeIntervalSinceReferenceDate) }
    var time: String { allDay ? "全天" : Self.clock.string(from: start) }
    static let clock: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()
}

protocol AgendaSource: AnyObject {
    var authorization: EKAuthorizationStatus { get }
    func request(_ respond: @escaping (Bool) -> Void)
    func fetch(_ interval: DateInterval, refreshSources: Bool, done: @escaping ([AgendaEntry], [AgendaTarget]) -> Void)
    func add(_ draft: NewEvent, done: @escaping (Result<String, AgendaError>) -> Void)
    func remove(_ entry: AgendaEntry, done: @escaping (Result<Void, AgendaError>) -> Void)
}

private final class SystemAgenda: AgendaSource {
    private let events = EKEventStore()
    private let queue = DispatchQueue(label: "local.nook.agenda", qos: .utility)
    var authorization: EKAuthorizationStatus { EKEventStore.authorizationStatus(for: .event) }
    func request(_ respond: @escaping (Bool) -> Void) {
        events.requestFullAccessToEvents { allowed, _ in DispatchQueue.main.async { respond(allowed) } }
    }
    private static func entry(_ item: EKEvent) -> AgendaEntry? {
        guard item.status != .canceled,
              item.attendees?.contains(where: { $0.isCurrentUser && $0.participantStatus == .declined }) != true,
              let start = item.startDate, let end = item.endDate else { return nil }
        let title = item.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var row = AgendaEntry(id: item.calendarItemIdentifier, title: title.isEmpty ? "无标题日程" : title,
            start: start, end: end, allDay: item.isAllDay, location: item.location ?? "",
            calendar: item.calendar?.title ?? "", color: item.calendar?.cgColor,
            meeting: Meeting.invitation(url: item.url, location: item.location, notes: item.notes))
        if let calendar = item.calendar, calendar.allowsContentModifications {
            row.removal = .init(calendarID: calendar.calendarIdentifier, occurrence: item.occurrenceDate,
                                modified: item.lastModifiedDate, hasAttendees: item.hasAttendees)
        }
        return row
    }
    func fetch(_ interval: DateInterval, refreshSources: Bool, done: @escaping ([AgendaEntry], [AgendaTarget]) -> Void) {
        queue.async { [events] in
            // The remote pull can complete after this query. EventKit changes
            // and a short follow-up read cover delayed account updates.
            if refreshSources { events.refreshSourcesIfNecessary() }
            let preferred = events.defaultCalendarForNewEvents?.calendarIdentifier
            let targets = events.calendars(for: .event).filter(\.allowsContentModifications).map {
                AgendaTarget(id: $0.calendarIdentifier, name: $0.title, account: $0.source?.title ?? "",
                             isDefault: $0.calendarIdentifier == preferred)
            }
            let rows: [AgendaEntry] = autoreleasepool {
                let predicate = events.predicateForEvents(withStart: interval.start, end: interval.end, calendars: nil)
                return events.events(matching: predicate).compactMap(Self.entry)
            }
            DispatchQueue.main.async { done(rows, targets) }
        }
    }

    func remove(_ entry: AgendaEntry, done: @escaping (Result<Void, AgendaError>) -> Void) {
        queue.async { [events] in
            let result: Result<Void, AgendaError> = autoreleasepool {
                guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return .failure(.access) }
                guard let id = entry.removal?.calendarID, let calendar = events.calendar(withIdentifier: id),
                      calendar.allowsContentModifications else { return .failure(.readOnly) }
                // Fetch occurrences instead of resolving an ID to the first event of a series.
                let predicate = events.predicateForEvents(withStart: entry.start.addingTimeInterval(-1),
                    end: entry.start.addingTimeInterval(1), calendars: [calendar])
                let matches = events.events(matching: predicate).filter { event in
                    guard event.calendarItemIdentifier == entry.id, let current = Self.entry(event) else { return false }
                    return entry.matchesForRemoval(current)
                }
                guard matches.count == 1 else { return .failure(.changed) }
                do {
                    try events.remove(matches[0], span: .thisEvent, commit: true)
                    return .success(())
                } catch { return .failure(.removeFailed) }
            }
            DispatchQueue.main.async { done(result) }
        }
    }

    func add(_ draft: NewEvent, done: @escaping (Result<String, AgendaError>) -> Void) {
        queue.async { [events] in
            let result: Result<String, AgendaError> = autoreleasepool {
                guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return .failure(.access) }
                // Resolve the exact selection again. Never redirect a write after an account change.
                guard let destination = events.calendars(for: .event).first(where: {
                    $0.calendarIdentifier == draft.target && $0.allowsContentModifications
                }) else { return .failure(.calendar) }
                let event = EKEvent(eventStore: events)
                event.calendar = destination
                event.title = draft.title
                event.location = draft.location.isEmpty ? nil : draft.location
                event.isAllDay = draft.allDay
                event.startDate = draft.start
                event.endDate = draft.end
                do {
                    try events.save(event, span: .thisEvent, commit: true)
                    return .success(event.calendarItemIdentifier)
                } catch {
                    return .failure(.failed)
                }
            }
            DispatchQueue.main.async { done(result) }
        }
    }
}

/// Schedule only the next boundary. Include the first five minutes of tomorrow
/// in the alert calculation without leaking them into today's list.
struct AgendaPlan {
    static let lead: TimeInterval = 300
    let today: [AgendaEntry]
    let due: [AgendaEntry]
    let next: Date

    init(rows: [AgendaEntry], now: Date, day: DateInterval, alerts: Bool, delivered: Set<String>) {
        let ordered = rows.sorted { a, b in
            if a.allDay != b.allDay { return a.allDay }
            return a.start == b.start ? a.title < b.title : a.start < b.start
        }
        today = ordered.filter { $0.start < day.end && ($0.end > day.start || $0.start >= day.start) }
        var alarm = day.end
        var pending = [AgendaEntry]()
        for row in ordered where !row.allDay {
            if row.end > now { alarm = min(alarm, row.end) }
            guard row.start > now else { continue }
            alarm = min(alarm, row.start)
            guard alerts, !delivered.contains(row.key) else { continue }
            let date = row.start.addingTimeInterval(-Self.lead)
            if date <= now { pending.append(row) }
            else { alarm = min(alarm, date) }
        }
        due = pending
        next = alarm
    }
}

final class Agenda: NSObject {
    static let changed = Notification.Name("NookAgendaChanged")
    enum State { case off, requesting, denied, loading, ready }
    private(set) var state: State = .off
    private(set) var entries: [AgendaEntry] = []
    private(set) var targets: [AgendaTarget] = []
    private(set) var enabled: Bool
    var alerts: Bool {
        didSet {
            defaults?.set(!alerts, forKey: "silenceAgenda")
            refresh()
        }
    }
    var onNotice: ((IslandNotice) -> Void)?
    private let defaults: UserDefaults?
    private let create: () -> AgendaSource
    private var source: AgendaSource?
    private var delivered = Set<String>()
    private var removing = Set<String>()
    private var alarm: Timer?
    private var change: DispatchWorkItem?
    private var revision = 0
    private var fetching = false
    private var pending = false
    private var pendingPull = false
    private var nextPull = Date.distantPast
    private var catchUp: DispatchWorkItem?

    init(defaults: UserDefaults? = nil, create: @escaping () -> AgendaSource = { SystemAgenda() }) {
        self.defaults = defaults
        self.create = create
        enabled = defaults?.bool(forKey: "showAgenda") == true
        alerts = defaults?.bool(forKey: "silenceAgenda") != true
        super.init()
        for name in [Notification.Name.EKEventStoreChanged, .NSCalendarDayChanged,
                     .NSSystemTimeZoneDidChange, .NSSystemClockDidChange] {
            NotificationCenter.default.addObserver(self, selector: #selector(reschedule), name: name, object: nil)
        }
    }
    deinit {
        alarm?.invalidate()
        change?.cancel()
        catchUp?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func reschedule() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.enabled else { return }
            guard self.change == nil else { return }
            let work = DispatchWorkItem { [weak self] in
                self?.change = nil
                self?.refresh()
            }
            self.change = work
            DispatchQueue.main.asyncAfter(deadline: .now()+0.35, execute: work)
        }
    }

    func disable() {
        enabled = false
        defaults?.set(false, forKey: "showAgenda")
        source = nil
        delivered.removeAll()
        clear(.off)
    }
    private func clear(_ status: State) {
        revision &+= 1
        fetching = false
        pending = false
        pendingPull = false
        nextPull = .distantPast
        catchUp?.cancel()
        catchUp = nil
        alarm?.invalidate()
        change?.cancel()
        change = nil
        entries.removeAll()
        targets.removeAll()
        state = status
        announce()
    }
    private func announce() {
        NotificationCenter.default.post(name: Self.changed, object: self)
    }

    func open() {
        enabled = true
        defaults?.set(true, forKey: "showAgenda")
        refresh(explicit: true)
    }

    func add(_ draft: NewEvent, done: @escaping (Result<String, AgendaError>) -> Void) {
        guard enabled, state == .ready, let source, source.authorization == .fullAccess else {
            done(.failure(.access))
            refresh()
            return
        }
        guard targets.contains(where: { $0.id == draft.target }) else {
            done(.failure(.calendar))
            return
        }
        source.add(draft) { [weak self] result in
            done(result)
            self?.refresh()
        }
    }
    func remove(_ entry: AgendaEntry, done: @escaping (Result<Void, AgendaError>) -> Void) {
        guard enabled, state == .ready, let source, source.authorization == .fullAccess else {
            done(.failure(.access))
            refresh()
            return
        }
        guard let id = entry.removal?.calendarID, targets.contains(where: { $0.id == id }) else {
            done(.failure(.readOnly))
            return
        }
        guard entries.contains(where: entry.matchesForRemoval) else { done(.failure(.changed)); return }
        guard removing.insert(entry.key).inserted else { done(.failure(.removing)); return }
        let ticket = revision
        source.remove(entry) { [weak self] result in
            guard let self else { return }
            self.removing.remove(entry.key)
            guard self.revision == ticket else { return }
            if case .success = result {
                self.entries.removeAll(where: entry.matchesForRemoval)
                self.announce()
            }
            done(result)
            self.refresh()
        }
    }

    func refresh(explicit: Bool = false, pull: Bool = false) {
        guard enabled, state != .requesting else { return }
        let backend = source ?? create()
        source = backend
        switch backend.authorization {
        case .fullAccess: break
        case .notDetermined, .writeOnly:
            guard explicit else { clear(.denied); return }
            clear(.requesting)
            let ticket = revision
            backend.request { [weak self] granted in
                guard let self, ticket == self.revision else { return }
                self.state = .off
                if granted { self.refresh() } else { self.clear(.denied) }
            }
            return
        default: clear(.denied); return
        }
        let shouldPull = explicit || pull || Date() >= nextPull
        if fetching {
            pending = true
            pendingPull = pendingPull || shouldPull
            return
        }
        if shouldPull {
            nextPull = Date().addingTimeInterval(300)
            catchUp?.cancel()
            let job = DispatchWorkItem { [weak self] in self?.refresh() }
            catchUp = job
            DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: job)
        }
        alarm?.invalidate()
        if state != .ready { state = .loading; announce() }
        let ticket = revision
        let day = Calendar.current.dateInterval(of: .day, for: Date())!
        fetching = true
        let interval = DateInterval(start: day.start, end: day.end.addingTimeInterval(AgendaPlan.lead))
        backend.fetch(interval, refreshSources: shouldPull) { [weak self] rows, targets in
            guard let self, ticket == self.revision else { return }
            self.fetching = false
            if self.pending || Date() >= day.end {
                let pullAgain = self.pendingPull
                self.pending = false
                self.pendingPull = false
                self.refresh(pull: pullAgain)
                return
            }
            guard self.source?.authorization == .fullAccess else { self.clear(.denied); return }
            let now = Date()
            self.delivered.formIntersection(rows.map(\.key))
            let plan = AgendaPlan(rows: rows, now: now, day: day, alerts: self.alerts, delivered: self.delivered)
            self.entries = plan.today
            self.targets = targets
            self.state = .ready
            self.announce()
            if let first = plan.due.first {
                self.delivered.formUnion(plan.due.map(\.key))
                let suffix = plan.due.count > 1 ? " 等 \(plan.due.count) 项" : ""
                let minutes = Int(ceil(first.start.timeIntervalSince(now)/60))
                self.onNotice?(.agenda(first.title + suffix, "\(first.time)  ·  \(minutes) 分钟后开始", first.meeting))
            }
            let timer = Timer(fire: min(plan.next, self.nextPull), interval: 0, repeats: false) { [weak self] _ in self?.refresh() }
            self.alarm = timer
            RunLoop.main.add(timer, forMode: .common)
        }
    }
}
