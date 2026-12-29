import Foundation
import SQLite3

enum CodexActivity: String {
    case working, waiting

    var label: String { self == .waiting ? "等待确认" : "工作中" }

    /// Use explicit status fields and still-open request types only. A slow
    /// command, a gap between events or an unread message is not a request.
    static func read(_ file: URL) -> [String: CodexActivity]? {
        guard let db = readOnlyDatabase(file) else { return nil }
        defer { sqlite3_close(db) }
        let sql = """
            SELECT thread_id, turn_id, status FROM thread_turns
            WHERE completed_at IS NULL AND error_json IS NULL AND first_user_item_id IS NOT NULL
              AND (root_turn_id IS NULL OR root_turn_id = turn_id)
              AND status IN ('inProgress','waitingOnApproval','waitingOnUserInput',
                            'waitingForApproval','waitingForInput','requiresAction')
            ORDER BY rollout_ordinal DESC
            """
        var query: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &query, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(query) }
        let requestSQL = """
            SELECT 1 FROM thread_items WHERE thread_id = ? AND turn_id = ?
              AND completed_at_ms IS NULL AND item_type IN
              ('requestUserInput','userInputRequest','requestApproval','approvalRequest',
               'commandExecutionApproval','fileChangeApproval','permissionsRequest') LIMIT 1
            """
        var requests: OpaquePointer?
        sqlite3_prepare_v2(db, requestSQL, -1, &requests, nil)
        defer { sqlite3_finalize(requests) }
        var result = [String: CodexActivity]()
        while true {
            switch sqlite3_step(query) {
            case SQLITE_ROW:
                guard let id = sqlite3_column_text(query, 0),
                      let status = sqlite3_column_text(query, 2) else { continue }
                let key = String(cString: id)
                if result[key] != nil { continue }
                var waiting = String(cString: status) != "inProgress"
                if !waiting, let requests {
                    sqlite3_reset(requests)
                    sqlite3_bind_value(requests, 1, sqlite3_column_value(query, 0))
                    sqlite3_bind_value(requests, 2, sqlite3_column_value(query, 1))
                    waiting = sqlite3_step(requests) == SQLITE_ROW
                }
                result[key] = waiting ? .waiting : .working
            case SQLITE_DONE: return result
            default: return nil
            }
        }
    }
}
