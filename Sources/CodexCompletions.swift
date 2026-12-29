import Foundation
import SQLite3

func codexDatabase(_ url: URL, immutable: Bool = false) -> OpaquePointer? {
    var db: OpaquePointer?
    let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX | SQLITE_OPEN_NOFOLLOW
    // macOS exposes /private/var as /var. Canonicalize the parent while
    // still refusing to open a database that is itself a symbolic link.
    guard let parent = realpath(url.deletingLastPathComponent().path, nil) else { return nil }
    defer { free(parent) }
    let path = String(cString: parent) + "/" + url.lastPathComponent
    let target = immutable ? URL(fileURLWithPath: path).absoluteString + "?mode=ro&immutable=1" : path
    let result = sqlite3_open_v2(target, &db, immutable ? (flags | SQLITE_OPEN_URI) : flags, nil)
    guard result == SQLITE_OK else { sqlite3_close(db); return nil }
    sqlite3_busy_timeout(db, 120)
    return db
}

struct CodexCompletion: Equatable {
    let thread: String
    let turn: String
    var alreadyRead = false
}

/// Read the desktop client's local turn status only. Never select message bodies,
/// titles, projects or tool outputs. Leave Codex's own notify command untouched.
struct CompletionCursor {
    private var since: Int64
    private var seen = Set<String>()

    init(now: Date = Date()) {
        since = Int64(now.timeIntervalSince1970)
    }

    mutating func read(_ url: URL) -> [CodexCompletion]? {
        guard let db = codexDatabase(url) else { return nil }
        defer { sqlite3_close(db) }
        let sql = """
            SELECT turn_id, completed_at, thread_id FROM thread_turns
            WHERE completed_at >= ? AND status = 'completed' AND error_json IS NULL
              AND first_user_item_id IS NOT NULL AND final_agent_item_id IS NOT NULL
              AND (root_turn_id IS NULL OR root_turn_id = turn_id)
            ORDER BY completed_at, turn_id
            """
        var query: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &query, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(query) }
        sqlite3_bind_int64(query, 1, since)
        // Several tasks may finish in one second. Commit the new cursor only
        // after a complete read, so a busy database cannot drop a notification.
        var newest = since
        var ids = seen
        var events = [CodexCompletion]()
        while true {
            switch sqlite3_step(query) {
            case SQLITE_ROW:
                guard let text = sqlite3_column_text(query, 0), let thread = sqlite3_column_text(query, 2) else { continue }
                let timestamp = sqlite3_column_int64(query, 1)
                if timestamp > newest {
                    newest = timestamp
                    ids.removeAll(keepingCapacity: true)
                }
                let turn = String(cString: text)
                if ids.insert(turn).inserted {
                    events.append(.init(thread: String(cString: thread), turn: turn))
                }
            case SQLITE_DONE:
                since = newest
                seen = ids
                return events
            default:
                return nil
            }
        }
    }
}

final class CodexCompletions {
    private let queue = DispatchQueue(label: "local.nook.completions", qos: .utility)
    private let database: URL
    private let notify: ([CodexCompletion]) -> Void
    private var cursor = CompletionCursor()
    private var lastLive = [String: CodexActivity]()
    var onActivity: (([String: CodexActivity]) -> Void)?
    private var watcher: CodexDatabaseWatch?

    static var home: URL {
        if let path = UserDefaults.standard.string(forKey: "codexHome") ?? ProcessInfo.processInfo.environment["CODEX_HOME"],
           path.hasPrefix("/") { return URL(fileURLWithPath: path, isDirectory: true) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
    }

    init(home: URL = CodexCompletions.home, notify: @escaping ([CodexCompletion]) -> Void) {
        database = home.resolvingSymlinksInPath().appendingPathComponent("thread_history_1.sqlite")
        self.notify = notify
    }

    func start() {
        guard watcher == nil else { return }
        watcher = CodexDatabaseWatch(database, queue: queue, delay: 0.45) { [weak self] initial in
            guard let self else { return true }
            if initial { self.cursor = CompletionCursor() }
            guard let events = self.cursor.read(self.database) else { return false }
            let index = CodexIndex(home: self.database.deletingLastPathComponent())
            if self.onActivity != nil, let states = CodexActivity.read(self.database),
               let live = index.resolveActivity(states), live != self.lastLive {
                self.lastLive = live
                DispatchQueue.main.async { [weak self] in self?.onActivity?(live) }
            }
            // Baseline the cursor without replaying tasks completed before launch.
            guard !initial, !events.isEmpty else { return true }
            var updates = index.resolve(events)
            // A conversation already in view can be read before this batch arrives.
            let latest = Dictionary(updates.map { ($0.thread, $0.turn) }, uniquingKeysWith: { _, new in new })
            if let read = index.readTurns(latest) {
                for i in updates.indices {
                    updates[i].alreadyRead = read[updates[i].thread] == updates[i].turn
                }
            }
            if !updates.isEmpty {
                DispatchQueue.main.async { [weak self, updates] in self?.notify(updates) }
            }
            return true
        }
    }
}

/// Coalesce SQLite file and WAL changes on a serial utility queue. Reattach on
/// checkpoint or replacement, without polling or keeping a database handle open.
final class CodexDatabaseWatch {
    private let queue: DispatchQueue
    private let database: URL
    private let delay: TimeInterval
    private let refresh: (_ initial: Bool) -> Bool
    private var sources = [String: DispatchSourceFileSystemObject]()
    private var scheduled = false

    init(_ database: URL, queue: DispatchQueue, delay: TimeInterval,
         refresh: @escaping (_ initial: Bool) -> Bool) {
        self.database = database
        self.queue = queue
        self.delay = delay
        self.refresh = refresh
        queue.async { [weak self] in
            guard let self else { return }
            self.attach()
            if !self.refresh(true) { self.schedule() }
        }
    }

    deinit { sources.values.forEach { $0.cancel() } }

    private func attach() {
        let databasePath = database.path
        let directory = database.deletingLastPathComponent().path
        for path in [databasePath, databasePath + "-wal", directory] where sources[path] == nil {
            // Only watch the parent while waiting for the DB or WAL to appear.
            if path == directory && sources.count == 2 { continue }
            let fd = open(path, O_EVTONLY | O_CLOEXEC | O_NOFOLLOW)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd,
                eventMask: [.write, .extend, .delete, .rename, .revoke], queue: queue)
            source.setCancelHandler { close(fd) }
            source.setEventHandler { [weak self] in
                guard let self, let current = self.sources[path] else { return }
                if !current.data.intersection([.delete, .rename, .revoke]).isEmpty {
                    self.sources.removeValue(forKey: path)?.cancel()
                }
                self.schedule()
            }
            sources[path] = source
            source.resume()
        }
        if sources[databasePath] != nil && sources[databasePath + "-wal"] != nil {
            sources.removeValue(forKey: directory)?.cancel()
        }
    }

    private func schedule(retry: Bool = true) {
        guard !scheduled else { return }
        scheduled = true
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            self.scheduled = false
            self.attach()
            if !self.refresh(false) && retry { self.schedule(retry: false) }
        }
    }
}
