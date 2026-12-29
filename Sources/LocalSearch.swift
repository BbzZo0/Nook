import Foundation

enum SearchScope: String, CaseIterable {
    case all = "全部", files = "文件", groups = "工作组", todos = "待办", text = "剪贴板", shots = "截图"

    var includesGroups: Bool { self == .all || self == .groups }
}

/// Short-lived value snapshots. Swift strings share storage with Store and
/// ClipboardHistory. Neither image data nor thumbnails enter the search worker.
struct SearchDocument {
    let id: UUID
    let scope: SearchScope
    let text: String
    let icon: String

    struct Snapshot {
        let rows: [SearchDocument]
        let groups: [FileGroup]
    }

    static func snapshot(_ store: Store, scope: SearchScope, recognized: [UUID: String]) -> Snapshot {
        var rows: [Self] = []
        if scope == .all || scope == .files {
            for file in store.files {
                rows.append(Self(id: file.id, scope: .files, text: file.name, icon: "doc"))
            }
        }
        if scope == .all || scope == .todos {
            for task in store.tasks {
                rows.append(Self(id: task.id, scope: .todos, text: task.title, icon: task.done ? "checkmark.circle" : "circle"))
            }
        }
        if scope == .all || scope == .text {
            for clip in store.clipboard.items {
                switch clip.value {
                case .link(let link): rows.append(Self(id: clip.id, scope: .text, text: link, icon: "link"))
                case .text(let text): rows.append(Self(id: clip.id, scope: .text, text: text, icon: "doc.on.clipboard"))
                case .image: break
                }
            }
        }
        if scope == .all || scope == .shots {
            for shot in store.clipboard.screenshots {
                if let text = recognized[shot.id], !text.isEmpty {
                    rows.append(Self(id: shot.id, scope: .shots, text: text, icon: "text.viewfinder"))
                }
            }
        }
        // Share the existing arrays, without making one document per saved path.
        return Snapshot(rows: rows, groups: scope.includesGroups ? store.groups.entries : [])
    }
}

struct SearchHit: Equatable {
    let id: UUID
    let scope: SearchScope
    let icon: String
    let title: String
    let rank: Int
}

enum LocalSearch {
    private static let flags: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]

    private static func rank(_ phrase: NSRange, in text: NSString) -> Int {
        switch phrase.location {
        case NSNotFound: return 3
        case 0: return phrase.length == text.length ? 0 : 1
        default: return 2
        }
    }

    private static func match(_ group: FileGroup, query: String, words: [String]) -> SearchHit? {
        let name = group.name as NSString
        let remaining = words.filter { !Task.isCancelled && name.range(of: $0, options: flags).location == NSNotFound }
        guard !Task.isCancelled else { return nil }
        if remaining.isEmpty {
            let score = rank(name.range(of: query, options: flags), in: name)
            return SearchHit(id: group.id, scope: .groups, icon: "folder",
                             title: "\(group.name) · \(group.paths.count) 项", rank: score)
        }
        // All remaining terms must match the same file. Do not probe the file
        // system or expose parent directories, even when a volume is offline.
        for path in group.paths {
            guard !Task.isCancelled else { return nil }
            // Only bridge the basename to UTF-16, even for long non-ASCII paths.
            let bytes = path.utf8
            let file: NSString
            if let slash = bytes.lastIndex(of: UInt8(ascii: "/")), bytes.index(after: slash) < bytes.endIndex {
                file = String(decoding: bytes[bytes.index(after: slash)...], as: UTF8.self) as NSString
            } else {
                file = (path as NSString).lastPathComponent as NSString
            }
            if remaining.allSatisfy({ !Task.isCancelled && file.range(of: $0, options: flags).location != NSNotFound }) {
                return SearchHit(id: group.id, scope: .groups, icon: "folder",
                                 title: "\(group.name) · \(file)", rank: 4)
            }
        }
        return nil
    }

    static func find(_ query: String, in snapshot: SearchDocument.Snapshot) -> [SearchHit] {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let first = words.first else { return [] }
        var buckets = [[SearchHit]](repeating: [], count: 5)
        for row in snapshot.rows {
            guard !Task.isCancelled else { return [] }
            autoreleasepool {
                // Bridge once per row. NSString keeps the search and snippet in
                // UTF-16, without walking a large Swift string for every match.
                let text = row.text as NSString
                let match = text.range(of: first, options: flags)
                guard match.location != NSNotFound,
                      words.dropFirst().allSatisfy({ !Task.isCancelled && text.range(of: $0, options: flags).location != NSNotFound })
                else { return }
                let phrase = words.count == 1 ? match : text.range(of: query, options: flags)
                let score = rank(phrase, in: text)
                let focus = score == 3 ? match.location : phrase.location
                let start = max(0, focus - 6)
                let window = NSRange(location: start, length: min(120, text.length - start))
                let range = text.rangeOfComposedCharacterSequences(for: window)
                let snippet = text.substring(with: range).split(whereSeparator: \.isWhitespace).joined(separator: " ")
                let title = (range.location == 0 ? "" : "…") + snippet
                buckets[score].append(SearchHit(id: row.id, scope: row.scope, icon: row.icon, title: title, rank: score))
            }
        }
        for group in snapshot.groups {
            guard !Task.isCancelled else { return [] }
            autoreleasepool {
                if let hit = match(group, query: query, words: words) { buckets[hit.rank].append(hit) }
            }
        }
        return buckets.flatMap { $0 }
    }
}

/// Owned by the search panel only. Delayed work holds no screenshots.
final class SearchSession: NSObject {
    let store: Store
    private var work: Task<Void, Never>?
    private var delayedScan: DispatchWorkItem?
    private var scan: RecognitionJob?
    private var scanning: UUID?
    private var recognized = [UUID: String]()
    private var failed = Set<UUID>()
    private var stopped = false
    private(set) var query = ""
    private(set) var scope = SearchScope.all
    private(set) var hits = [SearchHit]()
    private(set) var matching = false
    var changed: (() -> Void)?

    init(_ store: Store) {
        self.store = store
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(dataChanged), name: Store.didChange, object: store)
        NotificationCenter.default.addObserver(self, selector: #selector(dataChanged), name: ClipboardHistory.changed, object: store.clipboard)
        NotificationCenter.default.addObserver(self, selector: #selector(groupsChanged), name: FileGroups.changed, object: nil)
    }

    @objc private func groupsChanged(_ event: Notification) {
        guard !query.isEmpty, scope.includesGroups, event.object as? FileGroups === store.groups else { return }
        run(delay: 0, clear: true)
    }

    private var includesImages: Bool { !query.isEmpty && (scope == .all || scope == .shots) }
    var scanStatus: String? {
        guard includesImages else { return nil }
        let total = store.clipboard.screenshots.count
        if recognized.count < total { return "识别截图 \(recognized.count + 1)/\(total)" }
        return failed.isEmpty ? nil : "\(failed.count) 张识别失败"
    }

    @objc private func dataChanged() {
        let ids = Set(store.clipboard.screenshots.map(\.id))
        recognized = recognized.filter { ids.contains($0.key) }
        failed.formIntersection(ids)
        if let scanning, !ids.contains(scanning) { cancelScan() }
        // FileGroups.changed covers every edit to the saved list. Clipboard
        // and to-do updates must not restart a group-only query.
        guard !query.isEmpty, scope != .groups else { return }
        run(delay: 0, clear: true)
        scheduleScan(after: 0.35)
    }

    func update(_ value: String, scope: SearchScope, immediate: Bool = false) {
        guard !stopped else { return }
        query = value.trimmingCharacters(in: .whitespacesAndNewlines)
        self.scope = scope
        if !includesImages { cancelScan() }
        run(delay: immediate ? 0 : 80_000_000, clear: true)
        scheduleScan(after: scope == .shots ? 0.2 : 0.85)
    }

    private func run(delay: UInt64, clear: Bool, imagesOnly: Bool = false) {
        work?.cancel()
        work = nil
        if clear { hits.removeAll() }
        matching = !query.isEmpty
        if clear { changed?() }
        guard matching, !stopped else { return }
        // Take the snapshot after the debounce, on the main queue. No
        // main-thread substring scans even for a full 2 MiB clipboard.
        work = Task { @MainActor [weak self] in
            if delay > 0 { try? await Task.sleep(nanoseconds: delay) }
            guard !Task.isCancelled, let job = self?.makeWorker(imagesOnly: imagesOnly) else { return }
            let result = await withTaskCancellationHandler(operation: { await job.value },
                                                            onCancel: { job.cancel() })
            guard !Task.isCancelled, let self, !self.stopped else { return }
            self.work = nil
            if imagesOnly {
                // OCR may finish one shot at a time. Do not scan the 2 MiB
                // clipboard again after each shot. Preserve ties in source order.
                self.hits.removeAll { $0.scope == .shots }
                self.hits.append(contentsOf: result)
                self.hits.sort { $0.rank < $1.rank }
            } else { self.hits = result }
            self.matching = false
            self.changed?()
        }
    }

    private func makeWorker(imagesOnly: Bool) -> Task<[SearchHit], Never> {
        let snapshot = SearchDocument.snapshot(store, scope: imagesOnly ? .shots : scope, recognized: recognized)
        let text = query
        return Task.detached(priority: .userInitiated) { LocalSearch.find(text, in: snapshot) }
    }

    private func scheduleScan(after delay: Double) {
        delayedScan?.cancel()
        delayedScan = nil
        guard includesImages, !stopped, scan == nil, recognized.count < store.clipboard.screenshots.count else { return }
        let item = DispatchWorkItem { [weak self] in self?.scanNext() }
        delayedScan = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func scanNext() {
        delayedScan = nil
        guard !stopped, includesImages, scan == nil,
              let shot = store.clipboard.screenshots.first(where: { recognized[$0.id] == nil }),
              case .image(let data, _) = shot.value else { return }
        let id = shot.id
        let job = RecognitionJob()
        scan = job
        scanning = id
        job.start(data, searching: true) { [weak self, weak job] text in
            guard let self, let job, self.scan === job, !self.stopped else { return }
            self.scan = nil
            self.scanning = nil
            if self.store.clipboard.screenshot(id) != nil {
                if text == nil { self.failed.insert(id) }
                self.recognized[id] = String(decoding: (text ?? "").utf8.prefix(32 * 1024), as: UTF8.self)
                self.run(delay: 0, clear: false, imagesOnly: !self.matching && self.scope == .all)
            }
            self.scheduleScan(after: 0.12)
        }
    }

    private func cancelScan() {
        delayedScan?.cancel()
        delayedScan = nil
        scan?.cancel()
        scan = nil
        scanning = nil
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        NotificationCenter.default.removeObserver(self)
        work?.cancel()
        work = nil
        cancelScan()
        changed = nil
        recognized.removeAll()
        failed.removeAll()
        hits.removeAll()
        query = ""
    }

    deinit { stop() }
}
