import AppKit
import SQLite3

struct CodexChat {
    let id: String
    let title: String
    let date: Date
    // Only these specific turns can be acknowledged by clicking this row.
    let pending: [String: String]
    var activity: CodexActivity?
}

/// Read the local desktop index, which may use a different ID from turn history.
/// Newer rollouts end with <public UUID>_<history UUID>.jsonl.
struct CodexIndex {
    let home: URL
    var file: URL { home.appendingPathComponent("state_5.sqlite") }
    private let historyID = "substr(rollout_path, -42, 36)"
    private let mainThread = """
        attached_thread_parent_id IS NULL AND agent_role IS NULL
        AND (thread_source IS NULL OR thread_source = 'user')
        """

    // After the desktop client exits it may remove both WAL sidecars. On
    // macOS a read-only SQLite handle can then open but fail at the first
    // statement. Only use immutable mode for a quiescent, checkpointed index.
    private struct ClosedIndex: Equatable {
        let device: dev_t
        let inode: ino_t
        let size: off_t
        let seconds: Int
        let nanos: Int

        init?(_ file: URL) {
            var info = stat()
            for suffix in ["-wal", "-shm", "-journal"] {
                guard lstat(file.path + suffix, &info) != 0, errno == ENOENT else { return nil }
            }
            guard lstat(file.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
            device = info.st_dev
            inode = info.st_ino
            size = info.st_size
            seconds = info.st_ctimespec.tv_sec
            nanos = info.st_ctimespec.tv_nsec
        }
    }

    private func read<T>(_ query: (OpaquePointer) -> T?) -> T? {
        guard let db = readOnlyDatabase(file) else { return nil }
        let result = query(db)
        let error = sqlite3_errcode(db)
        sqlite3_close(db)
        guard result == nil, error == SQLITE_CANTOPEN || error == SQLITE_READONLY,
              let baseline = ClosedIndex(file), let offline = readOnlyDatabase(file, immutable: true)
        else { return result }
        let snapshot = query(offline)
        sqlite3_close(offline)
        // If Codex started, replaced the index or wrote anything during the
        // query, discard it. In particular never acknowledge a stale receipt.
        return ClosedIndex(file) == baseline ? snapshot : nil
    }

    private func value(_ statement: OpaquePointer?, _ column: Int32) -> String {
        sqlite3_column_text(statement, column).map { String(cString: $0) } ?? ""
    }

    private func bind(_ id: String, to statement: OpaquePointer?, at index: Int32) {
        sqlite3_bind_text(statement, index, id, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
    }

    // Resolve at completion so a later context rollover won't detach a check.
    // When the index is busy, keep the original ID and match it on tab open.
    func resolve(_ events: [CodexCompletion]) -> [CodexCompletion] {
        read { resolve(events, db: $0) } ?? events
    }

    private func resolve(_ events: [CodexCompletion], db: OpaquePointer) -> [CodexCompletion]? {
        let sql = """
            SELECT id, (\(mainThread)) FROM threads
            WHERE id = ?1 OR \(historyID) = ?1 LIMIT 1
            """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(statement) }
        return events.compactMap { event in
            sqlite3_reset(statement)
            bind(event.thread, to: statement, at: 1)
            guard sqlite3_step(statement) == SQLITE_ROW else { return event }
            guard sqlite3_column_int(statement, 1) == 1 else { return nil }
            return CodexCompletion(thread: value(statement, 0), turn: event.turn)
        }
    }

    /// A missing receipt, an older read, or an unread turn is never an acknowledgement.
    /// During an index lock the completion monitor can have saved the rollout ID.
    func readTurns(_ pending: [String: String]) -> [String: String]? {
        guard !pending.isEmpty else { return [:] }
        return read { readTurns(pending, db: $0) }
    }

    private func readTurns(_ pending: [String: String], db: OpaquePointer) -> [String: String]? {
        let sql = """
            SELECT 1 FROM thread_read_receipts
            WHERE first_unread_turn IS NULL AND last_published_turn = ?2
              AND (thread_id = ?1 OR thread_id = (
                  SELECT id FROM threads WHERE \(historyID) = ?1 LIMIT 1
              ))
            LIMIT 1
            """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(statement) }
        var read = [String: String]()
        for (id, turn) in pending {
            sqlite3_reset(statement)
            bind(id, to: statement, at: 1)
            bind(turn, to: statement, at: 2)
            switch sqlite3_step(statement) {
            case SQLITE_ROW: read[id] = turn
            case SQLITE_DONE: break
            default: return nil
            }
        }
        return read
    }

    // Limit normal history, but keep completed conversations reachable even
    // when they're older than the current page of recent chats.
    func recent(pending: [String: String], activity: [String: CodexActivity] = [:]) -> [CodexChat]? {
        read { recent(pending: pending, activity: activity, db: $0) }
    }

    private func recent(pending: [String: String], activity: [String: CodexActivity],
                        db: OpaquePointer) -> [CodexChat]? {
        let ids = Set(pending.keys).union(activity.keys).sorted()
        let params = ids.indices.map { "?\($0 + 1)" }.joined(separator: ",")
        let flagged = ids.isEmpty ? "0" : "id IN (\(params)) OR \(historyID) IN (\(params))"
        let sql = """
            SELECT id, \(historyID), substr(coalesce(nullif(trim(name), ''), title), 1, 180),
                   coalesce(recency_at_ms, recency_at * 1000, updated_at_ms, updated_at * 1000) AS stamp,
                   (\(flagged)) AS waiting
            FROM threads WHERE \(mainThread) AND (archived = 0 OR waiting)
            ORDER BY waiting DESC, stamp DESC, id DESC LIMIT \(12 + ids.count)
            """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(statement) }
        for (index, id) in ids.enumerated() { bind(id, to: statement, at: Int32(index+1)) }
        var rows = [CodexChat]()
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW:
                let id = value(statement, 0)
                guard UUID(uuidString: id) != nil else { continue }
                let alias = value(statement, 1)
                var matched = [String: String]()
                matched[id] = pending[id]
                matched[alias] = pending[alias]
                let title = value(statement, 2).split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
                let date = Date(timeIntervalSince1970: sqlite3_column_double(statement, 3) / 1000)
                rows.append(.init(id: id, title: title.isEmpty ? "未命名会话" : title, date: date, pending: matched,
                                  activity: activity[id] ?? activity[alias]))
            case SQLITE_DONE: return rows
            default: return nil
            }
        }
    }

    func resolveActivity(_ activity: [String: CodexActivity]) -> [String: CodexActivity]? {
        guard !activity.isEmpty else { return [:] }
        return read { resolveActivity(activity, db: $0) }
    }

    private func resolveActivity(_ activity: [String: CodexActivity], db: OpaquePointer) -> [String: CodexActivity]? {
        let sql = """
            SELECT id FROM threads WHERE (id = ?1 OR \(historyID) = ?1)
              AND archived = 0 AND \(mainThread) LIMIT 1
            """
        var query: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &query, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(query) }
        var found = [String: CodexActivity]()
        for (key, state) in activity {
            sqlite3_reset(query)
            bind(key, to: query, at: 1)
            switch sqlite3_step(query) {
            case SQLITE_ROW:
                let id = value(query, 0)
                if found[id] != .waiting { found[id] = state }
            case SQLITE_DONE: break
            default: return nil
            }
        }
        return found
    }
}

/// One inbox for all displays. No titles or message contents in preferences.
final class CodexInbox: NSObject {
    static let changed = Notification.Name("Nook.CodexInboxChanged")
    typealias Opener = (URL, @escaping (Bool) -> Void) -> Void
    private let index: CodexIndex
    private let defaults: UserDefaults?
    private let key: String
    private let opener: Opener
    private let reader = DispatchQueue(label: "local.nook.recent", qos: .utility)
    private var pending: [String: String]
    // Suggest a newly completed turn once. Only receipts and explicit chat
    // launches can clear the actual unread mark.
    private(set) var suggestedChat: CodexCompletion?
    func clearSuggestion() { suggestedChat = nil }
    private var receiptWatch: CodexDatabaseWatch?
    private var opening = false
    private var live = [String: CodexActivity]()
    var activity: CodexActivity? {
        guard enabled, !live.isEmpty else { return nil }
        return live.values.contains(.waiting) ? .waiting : .working
    }
    func updateActivity(_ update: [String: CodexActivity]) {
        guard enabled, live != update else { return }
        live = update
        notify()
    }
    var enabled = true {
        didSet {
            if oldValue != enabled {
                if !enabled { live.removeAll(); clearSuggestion() }
                watchReceipts()
                notify()
            }
        }
    }
    var count: Int { enabled ? pending.count : 0 }

    init(home: URL = CodexCompletions.home, defaults: UserDefaults? = nil, opener: @escaping Opener = CodexInbox.launch) {
        index = CodexIndex(home: home)
        self.defaults = defaults
        self.opener = opener
        key = "codexPending." + home.standardizedFileURL.path
        pending = defaults?.dictionary(forKey: key) as? [String: String] ?? [:]
        super.init()
        watchReceipts()
    }

    private func notify() {
        NotificationCenter.default.post(name: Self.changed, object: self)
    }

    private func save() {
        if let hint = suggestedChat, pending[hint.thread] != hint.turn { clearSuggestion() }
        if pending.isEmpty { defaults?.removeObject(forKey: key) }
        else { defaults?.set(pending, forKey: key) }
        watchReceipts()
        notify()
    }

    // Observe the state database only while a check is visible. Attach before
    // the initial query to catch reads during restart and during monitor setup.
    private func watchReceipts() {
        receiptWatch = nil
        guard enabled, !pending.isEmpty else { return }
        receiptWatch = CodexDatabaseWatch(index.file, queue: reader, delay: 0.22) {
            [weak self, index, pending] _ in
            guard let read = index.readTurns(pending) else { return false }
            if !read.isEmpty {
                DispatchQueue.main.async { [weak self] in self?.acknowledge(read) }
            }
            return true
        }
    }

    private func acknowledge(_ read: [String: String]) {
        guard enabled else { return }
        let before = pending.count
        for (id, turn) in read where pending[id] == turn {
            pending.removeValue(forKey: id)
        }
        if pending.count != before { save() }
    }

    func receive(_ events: [CodexCompletion]) {
        guard enabled, !events.isEmpty else { return }
        var next = pending
        for event in events { next[event.thread] = event.alreadyRead ? nil : event.turn }
        guard next != pending else { return }
        if let fresh = events.last(where: { !$0.alreadyRead && next[$0.thread] == $0.turn && pending[$0.thread] != $0.turn }) {
            suggestedChat = fresh
        }
        pending = next
        save()
    }

    @discardableResult
    func load(_ completion: @escaping ([CodexChat]?) -> Void) -> DispatchWorkItem {
        let snapshot = enabled ? pending : [:]
        let job = DispatchWorkItem { [index, live] in
            let rows = index.recent(pending: snapshot, activity: live)
            DispatchQueue.main.async { completion(rows) }
        }
        reader.async(execute: job)
        return job
    }

    // Only a visible, failed list installs this short-lived watcher. Retry
    // transient locks, then wait for an actual file change (e.g. app launch).
    func recoverList(_ completion: @escaping ([CodexChat]?) -> Void) -> CodexDatabaseWatch {
        let snapshot = enabled ? pending : [:]
        var failures = 0
        return CodexDatabaseWatch(index.file, queue: reader, delay: 0.32) { [index, live] _ in
            let rows = index.recent(pending: snapshot, activity: live)
            if rows == nil { failures += 1 }
            if rows != nil || failures == 3 {
                DispatchQueue.main.async { completion(rows) }
            }
            return rows != nil
        }
    }

    func open(_ chat: CodexChat, completion: @escaping (Bool) -> Void) {
        guard !opening, UUID(uuidString: chat.id) != nil,
              let url = URL(string: "codex://threads/\(chat.id)") else { return }
        opening = true
        opener(url) { [weak self] success in
            guard let self else { return }
            self.opening = false
            if success { self.acknowledge(chat.pending) }
            completion(success)
        }
    }

    private static func launch(_ url: URL, done: @escaping (Bool) -> Void) {
        let workspace = NSWorkspace.shared
        let bundle = "com.openai.codex"
        guard let app = workspace.urlForApplication(withBundleIdentifier: bundle) else {
            done(false)
            return
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        workspace.open([url], withApplicationAt: app, configuration: config) { running, error in
            DispatchQueue.main.async {
                guard error == nil, let running, running.bundleIdentifier == bundle else {
                    done(false)
                    return
                }
                // Launch Services can accept the URL before the window is active.
                func confirm(_ attempts: Int) {
                    if running.isActive { done(true) }
                    else if attempts == 0 || running.isTerminated { done(false) }
                    else { DispatchQueue.main.asyncAfter(deadline: .now()+0.1) { confirm(attempts-1) } }
                }
                confirm(50)
            }
        }
    }
}
