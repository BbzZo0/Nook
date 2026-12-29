import Foundation
import CryptoKit
import Darwin

struct Release: Comparable {
    static let root = "https://github.com/BbzZo0/Nook/releases"
    static let bundleID = "local.nook.desktop"
    let version: String
    private let numbers: [Int]
    init?(_ version: String) {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts.allSatisfy({ (1...6).contains($0.utf8.count) && $0.utf8.allSatisfy { (48...57).contains($0) } }) else { return nil }
        let numbers = parts.compactMap { Int($0) }
        guard numbers.count == 3, numbers.map(String.init).joined(separator: ".") == version else { return nil }
        self.version = version
        self.numbers = numbers
    }
    static func < (lhs: Self, rhs: Self) -> Bool { lhs.numbers.lexicographicallyPrecedes(rhs.numbers) }
    var page: URL { URL(string: Self.root + "/tag/v" + version)! }
    static var cpu: String {
        #if arch(arm64)
        return "arm64"
        #else
        return "x86_64"
        #endif
    }
    var zip: URL {
        return URL(string: Self.root + "/download/v\(version)/Nook-\(version)-\(Self.cpu).zip")!
    }

    static func newest(_ data: Data) throws -> Release {
        let feed = Feed()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = feed
        guard parser.parse(), let newest = feed.latest else { throw UpdateIssue.feed }
        return newest
    }

    private final class Feed: NSObject, XMLParserDelegate {
        var latest: Release?
        private var path: [String] = []
        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String]) {
            guard path.count < 12 else { parser.abortParsing(); return }
            path.append(name)
            let prefix = Release.root + "/tag/v"
            guard path == ["feed", "entry", "link"], let link = attributes["href"], link.hasPrefix(prefix),
                  let release = Release(String(link.dropFirst(prefix.count))) else { return }
            if latest.map({ release > $0 }) ?? true { latest = release }
        }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            if !path.isEmpty { path.removeLast() }
        }
    }
}

enum UpdateIssue: LocalizedError {
    case feed, asset, invalid, location, busy, relaunch
    var errorDescription: String? {
        switch self {
        case .feed: return "无法读取 GitHub 发布记录，请稍后重试。"
        case .asset: return "此版本暂未提供适合这台 Mac 的签名更新包。"
        case .invalid: return "签名或版本验证未通过，已停止安装。"
        case .location: return "目标位置不可写或已有其他应用，请检查「应用程序」文件夹。"
        case .busy: return "请等待文件处理完成并保存编辑中的内容，然后重试。"
        case .relaunch: return "新版未能启动，已撤销安装。"
        }
    }
}

struct UpdatePackage {
    let target: Release
    let build: Int
    let publicKey: String

    func verify(bytes: Data, signature: Data) throws {
        guard let raw = Data(base64Encoded: publicKey),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw),
              let text = String(data: signature, encoding: .utf8),
              let sig = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              key.isValidSignature(sig, for: bytes) else { throw UpdateIssue.invalid }
    }

    private func run(_ program: String, _ args: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = args
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw UpdateIssue.invalid }
    }

    // Use a private sibling directory on the installation volume so switching is atomic.
    func prepare(_ data: Data, signature: Data, in parent: URL) throws -> URL {
        try verify(bytes: data, signature: signature)
        let fm = FileManager.default
        let work = parent.appendingPathComponent(".nook-update-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            let archive = work.appendingPathComponent("archive.zip")
            try data.write(to: archive, options: .withoutOverwriting)
            try run("/usr/bin/ditto", ["-x", "-k", archive.path, work.path])
            let app = work.appendingPathComponent("Nook.app", isDirectory: true)
            let info = app.appendingPathComponent("Contents/Info.plist")
            let props = try PropertyListSerialization.propertyList(from: Data(contentsOf: info), format: nil) as? [String: Any]
            guard try app.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false,
                  props?["CFBundleIdentifier"] as? String == Release.bundleID,
                  props?["CFBundleExecutable"] as? String == "Nook",
                  props?["CFBundleShortVersionString"] as? String == target.version,
                  let number = props?["CFBundleVersion"] as? String, let revision = Int(number), revision > build,
                  props?["NookUpdatePublicKey"] as? String == publicKey,
                  fm.isExecutableFile(atPath: app.appendingPathComponent("Contents/MacOS/Nook").path)
            else { throw UpdateIssue.invalid }
            try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
            try run("/usr/bin/codesign", ["--verify", "-a", Release.cpu, app.path])
            try fm.removeItem(at: archive)
            return app
        } catch {
            try? fm.removeItem(at: work)
            throw error
        }
    }

    static func move(_ staged: URL, to destination: URL, replace: Bool) throws {
        // RENAME_EXCL prevents a local development build from clobbering an existing install.
        let result = renamex_np(staged.path, destination.path, UInt32(replace ? RENAME_SWAP : RENAME_EXCL))
        guard result == 0 else { throw UpdateIssue.location }
    }
}
