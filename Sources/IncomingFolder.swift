import Foundation

struct IncomingFolder: Equatable {
    static let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        .standardizedFileURL.resolvingSymlinksInPath()
    var url: URL
    var enabled: Bool

    init(defaults: UserDefaults?) {
        if let path = defaults?.string(forKey: "incomingFolder"), path.hasPrefix("/"), path != "/" {
            url = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
        } else {
            url = Self.downloads
        }
        enabled = defaults?.bool(forKey: "autoShelfEnabled") == true
    }

    var name: String { url.path == Self.downloads.path ? "下载" : url.lastPathComponent }

    func save(to defaults: UserDefaults?) {
        defaults?.set(enabled, forKey: "autoShelfEnabled")
        if url.path == Self.downloads.path { defaults?.removeObject(forKey: "incomingFolder") }
        else { defaults?.set(url.path, forKey: "incomingFolder") }
    }

    struct Watch: Equatable {
        let folder: URL
        let collect: Bool
        let notify: Bool
    }

    // One collector for Downloads, even when both features are on.
    func watches(downloadNotices: Bool, downloads: URL = Self.downloads) -> [Watch] {
        var result = [Watch]()
        let shared = enabled && url.path == downloads.path
        if downloadNotices || shared {
            result.append(Watch(folder: downloads, collect: shared, notify: downloadNotices))
        }
        if enabled && !shared { result.append(Watch(folder: url, collect: true, notify: true)) }
        return result
    }
}
