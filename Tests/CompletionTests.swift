import AppKit
import SQLite3

extension NookTests {
    static func stressInbox(home: URL) -> CodexInbox {
        let path = home.appendingPathComponent("state_5.sqlite")
        var db: OpaquePointer?
        precondition(sqlite3_open(path.path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }
        let id = UUID().uuidString
        let sql = """
            CREATE TABLE threads AS SELECT '\(id)' AS id, '' AS rollout_path, '测试' AS name,
                '' AS title, 0 AS recency_at_ms, 0 AS recency_at, 0 AS updated_at_ms, 0 AS updated_at,
                0 AS archived, 'user' AS thread_source, NULL AS agent_role, NULL AS attached_thread_parent_id;
            """
        precondition(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
        let inbox = CodexInbox(home: home) { _, done in done(true) }
        inbox.receive([CodexCompletion(thread: id, turn: "test")])
        return inbox
    }

    private static func testIndexRecovery(_ index: CodexIndex, expected: String, store: Store) throws {
        let inbox = CodexInbox(home: index.home) { _, done in done(true) }
        let host = Island(geometry: Geometry(NSScreen.screens[0]), store: store, media: Media(), inbox: inbox)
        defer { host.tearDown() }
        func waitFor(_ condition: () -> Bool, line: UInt = #line) {
            let end = Date().addingTimeInterval(3)
            while !condition() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
            precondition(condition(), "Codex recovery at line \\(line)")
        }
        host.open(.codex)
        host.togglePin()
        let board = host.dashboard!
        waitFor { board.chats.first?.id == expected }
        var lock: OpaquePointer?
        precondition(sqlite3_open(index.file.path, &lock) == SQLITE_OK)
        precondition(sqlite3_exec(lock, "PRAGMA journal_mode=DELETE; BEGIN EXCLUSIVE", nil, nil, nil) == SQLITE_OK)
        board.loadChats()
        waitFor { board.chatRecovery != nil }
        precondition(board.chats.first?.id == expected && board.table.numberOfRows == 2)
        precondition(sqlite3_exec(lock, "ROLLBACK", nil, nil, nil) == SQLITE_OK)
        sqlite3_close(lock)
        waitFor { board.chatRecovery == nil }
        let tmp = index.home.appendingPathComponent("reopen.sqlite")
        try FileManager.default.moveItem(at: index.file, to: tmp)
        board.show(.todos)
        board.show(.codex)
        waitFor { board.chatRecovery != nil }
        weak var old: CodexDatabaseWatch?
        old = board.chatRecovery
        board.show(.todos)
        waitFor { old == nil }
        board.show(.codex)
        waitFor { board.chatRecovery != nil }
        RunLoop.main.run(until: Date().addingTimeInterval(0.9))
        try FileManager.default.moveItem(at: tmp, to: index.file)
        waitFor { board.chatRecovery == nil && board.chats.first?.id == expected }
        let link = index.home.appendingPathComponent("source.sqlite")
        try FileManager.default.moveItem(at: index.file, to: link)
        try FileManager.default.createSymbolicLink(at: index.file, withDestinationURL: link)
        precondition(index.recent(pending: [:]) == nil)
        host.collapse(animated: false)
        precondition(board.chats.isEmpty && board.chatRecovery == nil)
        print("PASS — pinned Codex list survives locks, reopens automatically, releases watchers and refuses symlinks")
    }

    static func testCompletions() throws {
        let home = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("NookAlerts-\(UUID())")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let path = home.appendingPathComponent("thread_history_1.sqlite")
        var db: OpaquePointer?
        precondition(sqlite3_open(path.path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }
        func execute(_ sql: String) {
            precondition(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
        }
        let alias = UUID().uuidString
        let first = UUID().uuidString
        let second = UUID().uuidString
        let stamp = Int(Date().timeIntervalSince1970)
        execute("""
            PRAGMA journal_mode=WAL;
            CREATE TABLE thread_turns(thread_id TEXT, turn_id TEXT PRIMARY KEY, root_turn_id TEXT, status TEXT,
                completed_at INTEGER, error_json TEXT, first_user_item_id TEXT, final_agent_item_id TEXT);
            INSERT INTO thread_turns VALUES
                ('\(alias)','old', 'old', 'completed', \(stamp), NULL, 'user', 'final'),
                ('\(alias)','busy', 'busy', 'inProgress', NULL, NULL, 'user', NULL),
                ('\(alias)','stop', 'stop', 'interrupted', \(stamp), NULL, 'user', 'partial'),
                ('\(alias)','child', 'busy', 'completed', \(stamp), NULL, 'user', 'final'),
                ('\(alias)','bad', 'bad', 'completed', \(stamp), 'error', 'user', 'partial'),
                ('\(alias)','background', NULL, 'completed', \(stamp), NULL, NULL, 'final');
            """)
        let state = home.appendingPathComponent("state_5.sqlite")
        let subtask = UUID().uuidString
        execute("""
            ATTACH DATABASE '\(state.path)' AS s;
            PRAGMA s.journal_mode=WAL;
            CREATE TABLE s.thread_read_receipts(thread_id TEXT PRIMARY KEY, first_unread_turn TEXT,
                revision TEXT NOT NULL, last_published_turn TEXT);
            INSERT INTO s.thread_read_receipts VALUES
                ('\(first)', 'busy', 'v1', 'busy'),
                ('\(second)', NULL, 'v1', 'previous');
            CREATE TABLE s.threads(id TEXT, rollout_path TEXT, name TEXT, title TEXT,
                recency_at_ms INTEGER, recency_at INTEGER, updated_at_ms INTEGER, updated_at INTEGER,
                archived INTEGER DEFAULT 0, thread_source TEXT DEFAULT 'user', agent_role TEXT,
                attached_thread_parent_id TEXT);
            INSERT INTO s.threads(id,rollout_path,name,title,recency_at_ms,archived,attached_thread_parent_id) VALUES
                ('\(first)', 'rollout-\(first)_\(alias).jsonl', '自定义名称','忽略',100,0,NULL),
                ('\(second)', 'rollout-\(second).jsonl', NULL, '第二个会话',300,0,NULL),
                ('\(subtask)', '', '子会话','',500,0,'\(first)'),
                ('\(UUID())', '', '归档','',600,1,NULL);
            """)
        // A clean desktop shutdown can leave a WAL-mode database without
        // either sidecar. Use a checkpointed synthetic index, never user data.
        execute("PRAGMA s.wal_checkpoint(TRUNCATE)")
        let offlineHome = home.appendingPathComponent("中文 #? 100%", isDirectory: true)
        try FileManager.default.createDirectory(at: offlineHome, withIntermediateDirectories: false)
        let offline = CodexIndex(home: offlineHome)
        try FileManager.default.copyItem(at: state, to: offline.file)
        let original = try Data(contentsOf: offline.file)
        precondition(original[18] == 2 && original[19] == 2)
        precondition(offline.recent(pending: [alias: "busy"])?.map(\.id) == [first, second])
        precondition(offline.resolve([.init(thread: alias, turn: "busy")]).first?.thread == first)
        precondition(offline.resolveActivity([alias: .working]) == [first: .working])
        precondition(offline.readTurns([first: "busy", second: "previous"]) == [second: "previous"])
        let after = try Data(contentsOf: offline.file)
        let list = try FileManager.default.contentsOfDirectory(atPath: offlineHome.path)
        precondition(original == after && list == ["state_5.sqlite"])
        print("PASS — closed Codex index, Unicode URL, alias, live state and read receipts with no files changed")
        let index = CodexIndex(home: home)
        precondition(index.resolve([.init(thread: subtask, turn: "subtask")]).isEmpty)
        let recent = index.recent(pending: [:])!
        precondition(recent.map(\.id) == [second, first])
        precondition(recent.map(\.title) == ["第二个会话", "自定义名称"])
        precondition(index.recent(pending: [alias: "turn"])?.first?.id == first)
        var cursor = CompletionCursor(now: Date(timeIntervalSince1970: TimeInterval(stamp-1)))
        precondition(cursor.read(path)?.count == 1 && cursor.read(path) == [])
        var events = [CodexCompletion]()
        var reader: CodexCompletions? = CodexCompletions(home: home) { events.append(contentsOf: $0) }
        weak var weakReader: CodexCompletions?
        weakReader = reader
        reader?.start()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.2))
        execute("""
            BEGIN;
            UPDATE thread_turns SET status='completed',completed_at=\(stamp+1),final_agent_item_id='reply'
                WHERE turn_id='busy';
            INSERT INTO thread_turns VALUES ('\(second)','second','second','completed',\(stamp+1),NULL,'user','final');
            COMMIT;
            """)
        func waitFor(line: UInt = #line, _ condition: () -> Bool) {
            let deadline = Date(timeIntervalSinceNow: 3)
            while !condition() && Date() < deadline {
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.03))
            }
            precondition(condition(), "Timed out waiting for a database event at line \(line)")
        }
        waitFor { !events.isEmpty }
        precondition(events == [CodexCompletion(thread: first, turn: "busy"), CodexCompletion(thread: second, turn: "second")])
        precondition(cursor.read(path)?.first?.thread == alias)
        execute("UPDATE thread_turns SET final_agent_item_id='same task' WHERE turn_id='busy'")
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.65))
        precondition(events.count == 2 && cursor.read(path) == [])
        execute("""
            UPDATE s.thread_read_receipts SET last_published_turn='seen' WHERE thread_id='\(second)';
            INSERT INTO thread_turns VALUES ('\(second)','seen','seen','completed',\(stamp+2),NULL,'user','final');
            """)
        waitFor { events.count == 3 }
        let seen = events.removeLast()
        precondition(seen == CodexCompletion(thread: second, turn: "seen", alreadyRead: true))
        reader = nil
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        precondition(weakReader == nil)
        let suite = "local.nook.test.\(UUID())"
        let prefs = UserDefaults(suiteName: suite)!
        defer { prefs.removePersistentDomain(forName: suite) }
        var requested: URL?
        var result: ((Bool) -> Void)?
        let inbox = CodexInbox(home: home, defaults: prefs) { url, done in
            requested = url
            result = done
        }
        inbox.receive(events)
        precondition(CodexInbox(home: home, defaults: prefs).count == 2)
        let geometry = Geometry(NSScreen.screens[0])
        let store = Store(file: home.appendingPathComponent("tasks.json"))
        let a = Island(geometry: geometry, store: store, media: Media(), inbox: inbox)
        let b = Island(geometry: geometry, store: store, media: Media(), inbox: inbox)
        defer { a.tearDown(); b.tearDown() }
        a.open()
        let board = a.dashboard!
        board.entry.stringValue = "保留草稿"
        board.tabs.codex.performClick(nil)
        let waitUntil = Date(timeIntervalSinceNow: 2)
        while board.chats.isEmpty && Date() < waitUntil {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        }
        precondition(board.page == .codex && board.table.numberOfRows == 2)
        precondition(board.completion.count == 2 && b.surface.capsule.completion.count == 2)
        let rows = board.chats
        let button = board.tableView(board.table, viewFor: nil, row: 1) as! ChatButton
        button.performClick(nil)
        precondition(requested?.absoluteString == "codex://threads/\(first)")
        result?(false)
        precondition(inbox.count == 2)
        a.collapse(animated: false)
        a.open()
        precondition(board.chats.isEmpty && board.page == .todos && board.entry.stringValue == "保留草稿")
        precondition(a.surface.capsule.completion.count == 2)
        inbox.open(rows[1]) { _ in }
        inbox.receive([.init(thread: first, turn: "new")])
        result?(true)
        precondition(inbox.count == 2)
        inbox.open(rows[0]) { _ in }
        result?(true)
        precondition(board.completion.count == 1 && b.surface.capsule.completion.count == 1)
        inbox.open(recent[0]) { _ in }
        result?(true)
        precondition(inbox.count == 1)
        inbox.enabled = false
        precondition(board.completion.count == 0)
        inbox.enabled = true
        precondition(board.completion.count == 1)
        let latest = index.recent(pending: [first: "new"])!.first!
        inbox.open(latest) { _ in }
        result?(true)
        precondition(inbox.count == 0 && CodexInbox(home: home, defaults: prefs).count == 0)
        precondition(board.completion.count == 0 && b.surface.capsule.completion.count == 0)
        // State-only changes must clear the matching check without launching Codex.
        requested = nil
        inbox.receive([seen])
        precondition(inbox.count == 0)
        inbox.receive(events)
        a.open(.codex)
        a.togglePin() // Hold the list open while the test cursor is outside the panel.
        waitFor { board.chats.filter { !$0.pending.isEmpty }.count == 2 }
        precondition(index.readTurns([first: "busy", second: "second"])?.isEmpty == true)
        execute("""
            UPDATE s.thread_read_receipts SET last_published_turn='busy' WHERE thread_id='\(second)';
            UPDATE s.thread_read_receipts SET revision='v2' WHERE thread_id='\(first)';
            """)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.38))
        precondition(inbox.count == 2 && requested == nil)
        execute("UPDATE s.thread_read_receipts SET first_unread_turn=NULL WHERE thread_id='\(first)'")
        waitFor { inbox.count == 1 && board.chats.filter { !$0.pending.isEmpty }.count == 1 }
        precondition(board.chats.first?.id == second && board.completion.count == 1)
        precondition(b.surface.capsule.completion.count == 1 && requested == nil)
        precondition(index.readTurns([alias: "busy"]) == [alias: "busy"])
        precondition(index.readTurns([first: "later", subtask: "busy"])?.isEmpty == true)
        inbox.receive([.init(thread: first, turn: "later")])
        execute("UPDATE s.thread_read_receipts SET last_published_turn='second' WHERE thread_id='\(second)'")
        waitFor { inbox.count == 1 && board.chats.first?.id == first }
        precondition(board.chats.first?.pending[first] == "later")
        execute("UPDATE s.thread_read_receipts SET last_published_turn='later' WHERE thread_id='\(first)'")
        waitFor { inbox.count == 0 && board.chats.allSatisfy { $0.pending.isEmpty } }
        precondition(b.surface.capsule.completion.count == 0 && requested == nil)

        // A receipt can arrive while Nook is closed. Reconcile stored checks on launch.
        var previous: CodexInbox? = CodexInbox(home: home, defaults: prefs)
        weak var released: CodexInbox?
        released = previous
        previous?.receive([.init(thread: first, turn: "offline")])
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.08))
        previous = nil
        waitFor { released == nil }
        execute("UPDATE s.thread_read_receipts SET last_published_turn='offline' WHERE thread_id='\(first)'")
        let restarted = CodexInbox(home: home, defaults: prefs)
        waitFor { restarted.count == 0 }
        precondition(CodexInbox(home: home, defaults: prefs).count == 0)

        // A missing receipt table must leave manual deep links usable.
        execute("DROP TABLE s.thread_read_receipts")
        precondition(index.readTurns([first: "offline"]) == nil)
        inbox.receive([.init(thread: first, turn: "offline")])
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.35))
        precondition(inbox.count == 1)
        inbox.open(index.recent(pending: [first: "offline"])!.first!) { _ in }
        result?(true)
        precondition(inbox.count == 0)
        try testIndexRecovery(offline, expected: second, store: store)
        print("PASS — native Codex read receipts, ID aliases, older reads, live rows, startup and fallback")
        print("PASS — chat IDs, recency, activation, persistence, failed jumps, races and per-chat checks")
        print("PASS — completion events, same-second batch, deduplication, interruptions, subtasks and release")
    }
}
