import Foundation
import SQLite3

func readOnlyDatabase(_ url: URL, immutable: Bool = false) -> OpaquePointer? {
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
