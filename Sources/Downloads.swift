import Foundation
import CoreServices

/// One stream for all displays. Only events after start are considered.
final class DownloadWatch {
    private final class Context {
        weak var owner: DownloadWatch?
        init(_ owner: DownloadWatch) { self.owner = owner }
    }

    private let folder: URL
    private var stream: FSEventStreamRef?
    private let includeLocal: Bool
    var onMissing: ((URL) -> Void)?
    private var batch: DownloadBatch?
    private let delay: TimeInterval
    var onReady: (([URL]) -> Void)?
    var onDenied: (() -> Void)?

    init(folder: URL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0],
         delay: TimeInterval = 0.7, includeLocal: Bool = false) {
        self.includeLocal = includeLocal
        self.folder = folder.standardizedFileURL.resolvingSymlinksInPath()
        self.delay = delay
    }

    @discardableResult
    func start() -> Bool {
        guard stream == nil else { return true }
        let box = Context(self)
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(box).toOpaque(),
            retain: { _ = Unmanaged<Context>.fromOpaque($0!).retain(); return $0 },
            release: { Unmanaged<Context>.fromOpaque($0!).release() }, copyDescription: nil)
        let options = kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagUseExtendedData |
            kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer
        let source = withExtendedLifetime(box) {
            FSEventStreamCreate(nil, { _, info, count, paths, flags, _ in
                guard let info, let batch = Unmanaged<Context>.fromOpaque(info).takeUnretainedValue().owner?.batch else { return }
                let records = unsafeBitCast(paths, to: NSArray.self)
                var touched = Set<Substring>()
                for i in 0..<count {
                    guard let record = records[i] as? [String: Any], let path = record["path"] as? String else { continue }
                    batch.event(path: path, flags: flags[i], fileID: (record["fileID"] as? NSNumber)?.uint64Value,
                                touched: &touched)
                }
            }, &context, [folder.path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
               0.18, FSEventStreamCreateFlags(options))
        }
        guard let source else { return false }
        stream = source
        let collector = DownloadBatch(folder: folder, delay: delay, includeLocal: includeLocal)
        collector.missing = { [weak self, weak collector] url in
            guard let self, let collector, self.batch === collector else { return }
            self.onMissing?(url)
        }
        collector.deliver = { [weak self, weak collector] urls in
            guard let self, let collector, self.batch === collector else { return }
            if let urls { self.onReady?(urls) }
            else { self.stop(); self.onDenied?() }
        }
        batch = collector
        collector.verifyAccess()
        FSEventStreamSetDispatchQueue(source, .main)
        guard FSEventStreamStart(source) else {
            FSEventStreamInvalidate(source)
            FSEventStreamRelease(source)
            stream = nil
            batch = nil
            return false
        }
        return true
    }

    func stop() {
        batch = nil
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }
    deinit { stop() }
}

final class DownloadBatch {
    private struct Stamp: Equatable {
        let inode: UInt64
        let birth: Int
        let nanos: Int
        let size: Int64
        let modified: Int
        let fraction: Int
    }
    private struct Pending {
        var last: Stamp?
        var attempts = 0
        var due: TimeInterval
    }
    private let folder: URL
    private let prefix: String
    private let includeLocal: Bool
    var missing: ((URL) -> Void)?
    private let started = clock_gettime_nsec_np(CLOCK_REALTIME)
    private let delay: TimeInterval
    private let queue = DispatchQueue(label: "local.nook.downloads", qos: .utility)
    private var timer: DispatchWorkItem?
    private var pending = [URL: Pending]()
    private var partial = [URL: TimeInterval]()
    private var partialIDs = [UInt64: TimeInterval]()
    private var recent = [URL: TimeInterval]()
    private var delivered = [Stamp]()
    private static let temporary: Set<String> = ["download", "crdownload", "part", "partial"]
    private static let ignore: Set<String> = ["tmp", "temp", "opdownload", "aria2", "filepart", "icloud", "swp"]
    var deliver: (([URL]?) -> Void)?

    init(folder: URL, delay: TimeInterval, includeLocal: Bool = false) {
        self.includeLocal = includeLocal
        self.folder = folder
        // FSEvents reports the physical path, including /private for /var aliases.
        if let physical = realpath(folder.path, nil) {
            prefix = String(cString: physical) + "/"
            free(physical)
        } else {
            prefix = folder.path + "/"
        }
        self.delay = delay
    }

    // A file-event stream alone can succeed while macOS withholds file access.
    // Open the directory once on the worker without listing any existing files.
    func verifyAccess() {
        queue.async { [weak self] in
            guard let self else { return }
            let fd = open(self.folder.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
            if fd >= 0 { close(fd) }
            else { DispatchQueue.main.async { [weak self] in self?.deliver?(nil) } }
        }
    }

    func event(path: String, flags: FSEventStreamEventFlags, fileID: UInt64?, touched: inout Set<Substring>) {
        guard path.hasPrefix(prefix) else { return }
        let name = path.dropFirst(prefix.count)
        guard !name.isEmpty, name.first != ".", !name.hasSuffix("~"), !name.hasPrefix("~$") else { return }
        if let slash = name.firstIndex(of: "/") {
            // Writes inside a newly unpacked directory extend its settling time.
            // Never import its individual children or enumerate existing folders.
            guard includeLocal, touched.count < 128, touched.insert(name[..<slash]).inserted else { return }
            let root = folder.appendingPathComponent(String(name[..<slash]), isDirectory: false)
            queue.async { [weak self] in
                guard let self, self.pending[root] != nil else { return }
                self.schedule(root, at: ProcessInfo.processInfo.systemUptime + self.delay)
            }
            return
        }
        let url = folder.appendingPathComponent(String(name), isDirectory: false)
        let ext = url.pathExtension.lowercased()
        guard !Self.ignore.contains(ext) else { return }
        if includeLocal && ["bak", "backup", "swo", "lock", "writing", "incomplete"].contains(ext) { return }
        let created = flags & UInt32(kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemRenamed) != 0
        let updated = flags & UInt32(kFSEventStreamEventFlagItemXattrMod | kFSEventStreamEventFlagItemModified) != 0
        queue.async { [weak self] in
            guard let self else { return }
            let now = ProcessInfo.processInfo.systemUptime
            if Self.temporary.contains(ext) {
                // Save As can rename an unrelated temporary name to the final
                // filename. The file ID survives a rename within this folder.
                if let fileID, fileID != 0 {
                    if self.partialIDs.count >= 128 { self.partialIDs.removeAll(keepingCapacity: true) }
                    self.partialIDs[fileID] = now
                }
                let target = url.deletingPathExtension()
                if self.partial.count >= 128 { self.partial.removeAll(keepingCapacity: true) }
                self.partial[target] = now
                if !created && flags & UInt32(kFSEventStreamEventFlagItemRemoved) == 0 { return }
                self.schedule(target, at: now + self.delay)
            } else if created || self.pending[url] != nil ||
                        (self.includeLocal && flags & UInt32(kFSEventStreamEventFlagItemRemoved) != 0) ||
                        (updated && (self.recent[url].map { now-$0 < 60 } == true || self.newFile(url))) {
                // Edge may publish quarantine / source metadata or fill an
                // empty placeholder after the initial stability checks expire.
                if created {
                    if self.recent.count >= 128 { self.recent.removeAll(keepingCapacity: true) }
                    self.recent[url] = now
                }
                self.schedule(url, at: now + self.delay)
            }
        }
    }

    // A coalesced stream can report only a final write or xattr change.
    // Do not mistake edits to files predating this watcher for new downloads.
    private func newFile(_ url: URL) -> Bool {
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return false }
        let birth = UInt64(max(0, info.st_birthtimespec.tv_sec)) * 1_000_000_000 + UInt64(info.st_birthtimespec.tv_nsec)
        return birth >= started
    }

    private func schedule(_ url: URL, at time: TimeInterval) {
        guard pending.count < 128 || pending[url] != nil else { return }
        pending[url] = Pending(due: time)
        if timer == nil { arm() }
    }

    private func arm() {
        guard let next = pending.values.map(\.due).min() else { return }
        let job = DispatchWorkItem { [weak self] in self?.check() }
        timer = job
        queue.asyncAfter(deadline: .now() + max(0, next-ProcessInfo.processInfo.systemUptime), execute: job)
    }

    private func check() {
        timer = nil
        let now = ProcessInfo.processInfo.systemUptime
        var ready = [URL]()
        for (url, var candidate) in pending where candidate.due <= now + 0.01 {
            pending[url] = nil
            var info = stat()
            guard lstat(url.path, &info) == 0 else {
                if errno == EACCES || errno == EPERM {
                    DispatchQueue.main.async { [weak self] in self?.deliver?(nil) }
                    return
                } else if includeLocal && errno == ENOENT {
                    DispatchQueue.main.async { [weak self] in self?.missing?(url) }
                }
                continue
            }
            let directory = info.st_mode & S_IFMT == S_IFDIR
            guard (includeLocal && directory) || (info.st_mode & S_IFMT == S_IFREG && info.st_size > 0) else { continue }
            // SinceNow can still include buffered events from just before startup.
            let changed = UInt64(max(0, info.st_ctimespec.tv_sec)) * 1_000_000_000 + UInt64(info.st_ctimespec.tv_nsec)
            guard changed >= started else { continue }
            let stamp = Stamp(inode: info.st_ino, birth: info.st_birthtimespec.tv_sec,
                              nanos: info.st_birthtimespec.tv_nsec, size: info.st_size,
                              modified: info.st_mtimespec.tv_sec, fraction: info.st_mtimespec.tv_nsec)
            guard !delivered.contains(where: { previous in
                if !includeLocal { return previous == stamp }
                return previous.inode == stamp.inode && previous.birth == stamp.birth && previous.nanos == stamp.nanos
            }) else { continue }
            if Self.temporary.contains(where: { FileManager.default.fileExists(atPath: url.appendingPathExtension($0).path) }) {
                continue // The final rename or removal of the sidecar will wake us.
            }
            let fromPartial = partial[url].map { now-$0 < 60 } == true ||
                              partialIDs[info.st_ino].map { now-$0 < 60 } == true
            let birth = UInt64(max(0, stamp.birth)) * 1_000_000_000 + UInt64(stamp.nanos)
            // Created flags can include events buffered before the watch began.
            // A later edit must not import that pre-existing local file.
            let local = includeLocal && birth >= started
            let tagged = !local && !fromPartial && !directory && ["com.apple.metadata:kMDItemWhereFroms", "com.apple.metadata:kMDItemDownloadedDate",
                          "com.apple.quarantine"].contains { (key: String) in getxattr(url.path, key, nil, 0, 0, XATTR_NOFOLLOW) > 0 }
            if candidate.last == stamp && (local || fromPartial || tagged) {
                partial.removeValue(forKey: url)
                partialIDs.removeValue(forKey: info.st_ino)
                recent.removeValue(forKey: url)
                if delivered.count >= 128 { delivered.removeFirst() }
                delivered.append(stamp)
                ready.append(directory ? URL(fileURLWithPath: url.path, isDirectory: true) : url)
            } else if candidate.attempts < 3 {
                candidate.attempts += 1
                candidate.last = stamp
                candidate.due = now + delay
                pending[url] = candidate
            }
        }
        if !ready.isEmpty {
            let items = ready.sorted { $0.lastPathComponent < $1.lastPathComponent }
            DispatchQueue.main.async { [weak self] in self?.deliver?(items) }
        }
        arm()
    }
}

/// Only retain references while no desktop can show the download banner.
struct DeferredDownloads {
    private(set) var files = [URL]()
    mutating func append(_ urls: [URL]) {
        for url in urls {
            files.removeAll { $0 == url }
            files.append(url)
            if files.count > 128 { files.removeFirst() }
        }
    }
    mutating func take() -> [URL] {
        defer { files.removeAll() }
        return files.filter { file in
            var info = stat()
            guard lstat(file.path, &info) == 0 else { return false }
            return info.st_mode & S_IFMT == (file.hasDirectoryPath ? S_IFDIR : S_IFREG)
        }
    }
}
