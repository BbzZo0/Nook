import Foundation
import SQLite3

// Resolve a numeric track ID locally. Never send a search query, read credentials,
// or select tracks other than the one identified by the system player.
extension LyricSong {
    static let netEaseBundleID = "com.netease.163music"
    static var database: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
            "Library/Containers/com.netease.163music/Data/Documents/storage/sqlite_storage.sqlite3", isDirectory: false)
    }

    private struct Artist: Decodable { let name: String }

    func identifier(in file: URL = Self.database) -> Int64? {
        // No journal files or writes to the player's container. Reject malformed, missing or ambiguous matches.
        guard player == .netEase, let db = readOnlyDatabase(file, immutable: true) else { return nil }
        defer { sqlite3_close(db) }
        sqlite3_limit(db, SQLITE_LIMIT_LENGTH, 2 * 1024 * 1024)
        for table in ["historyTracks", "dbTrack"] {
            guard !Task.isCancelled else { return nil }
            let sql = """
                SELECT id, json_extract(jsonStr,'$.duration'), json_extract(jsonStr,'$.artists')
                FROM \(table) WHERE json_extract(jsonStr,'$.name') = ? COLLATE NOCASE LIMIT 32
                """
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { continue }
            defer { sqlite3_finalize(statement) }
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            guard sqlite3_bind_text(statement, 1, title, -1, transient) == SQLITE_OK else { return nil }
            var result: Int64?
            var count = 0
            while true {
                let step = sqlite3_step(statement)
                if step == SQLITE_DONE { break }
                guard step == SQLITE_ROW, !Task.isCancelled else { return nil }
                count += 1
                guard let raw = sqlite3_column_text(statement, 0), let id = Int64(String(cString: raw)), id > 0,
                      abs(sqlite3_column_double(statement, 1)/1000 - duration) <= 2,
                      let bytes = sqlite3_column_text(statement, 2), sqlite3_column_bytes(statement, 2) <= 65536 else { continue }
                let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 2)))
                guard let artists = try? JSONDecoder().decode([Artist].self, from: data),
                      matches(title: title, artist: artists.map(\.name).joined(separator: "/")) else { continue }
                if let result, result != id { return nil }
                result = id
            }
            guard count < 32 else { return nil }
            if let result { return result }
        }
        return nil
    }
}

/// Opt-in text metadata only. Keep the current sheet in memory, never in an HTTP or disk cache.
enum NetEaseLyrics {
    private struct Response: Decodable {
        struct Text: Decodable { let lyric: String? }
        let code: Int
        let lrc, tlyric: Text?
        let nolyric: Bool?
    }

    static func parse(_ data: Data) -> LyricSourceResult {
        guard data.count <= 1024 * 1024,
              let response = try? JSONDecoder().decode(Response.self, from: data),
              response.code == 200 else { return .unavailable }
        if response.nolyric == true { return .instrumental }
        guard let line = response.lrc?.lyric,
              let sheet = LyricSheet(Data(line.utf8), translation: response.tlyric?.lyric.map { Data($0.utf8) }) else { return .unavailable }
        // Some instrumental tracks contain a timed service message instead of nolyric.
        if sheet.lines.allSatisfy({ $0.text.isEmpty || $0.text == "纯音乐，请欣赏" || $0.text == "纯音乐,请欣赏" }) {
            return .instrumental
        }
        return .ready(sheet)
    }

    static func request(_ id: Int64) -> URLRequest? {
        guard id > 0, let url = URL(string: "https://music.163.com/api/song/lyric?id=\(id)&lv=-1&tv=-1&kv=1") else { return nil }
        var query = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 7)
        query.setValue("application/json", forHTTPHeaderField: "Accept")
        query.httpShouldHandleCookies = false
        return query
    }
}
