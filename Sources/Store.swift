import Foundation

struct Todo: Identifiable, Codable, Equatable {
    let id: UUID
    var title: String
    var done = false
    var link: ReminderLink?
    // Optional so existing todos.json arrays remain readable.
    var pendingDeletion: Bool?
}

// Room for the most recent batch. Adapted from IslandCore/Activities/Shelf.swift (MIT).
struct ShelfItem: Identifiable, Equatable {
    let id = UUID()
    var url: URL
    var automatic = false
    var name: String { url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent }
}

enum ShelfLogic {
    static let maxItems = 128
    static let automaticLimit = 12

    static func collecting(_ urls: [URL], into items: [ShelfItem]) -> [ShelfItem] {
        let capacity = min(automaticLimit, maxItems - items.lazy.filter { !$0.automatic }.count)
        guard capacity > 0 else { return items }
        var seen = Set(items.map { $0.url.path })
        var added = [ShelfItem]()
        for raw in urls where raw.isFileURL {
            let url = raw.standardizedFileURL
            guard seen.insert(url.path).inserted else { continue }
            added.append(ShelfItem(url: url, automatic: true))
            if added.count == capacity { break }
        }
        guard !added.isEmpty else { return items }
        var slots = capacity - added.count
        return added + items.filter { item in
            guard item.automatic else { return true }
            guard slots > 0 else { return false }
            slots -= 1
            return true
        }
    }
    static func adding(_ urls: [URL], to items: [ShelfItem]) -> [ShelfItem] {
        var seen = Set<String>()
        var result = [ShelfItem]()
        let existing = Dictionary(uniqueKeysWithValues: items.map { ($0.url.path, $0) })
        for raw in urls where raw.isFileURL {
            let url = raw.standardizedFileURL
            guard seen.insert(url.path).inserted else { continue }
            var item = existing[url.path] ?? ShelfItem(url: url)
            item.automatic = false
            result.append(item)
            if result.count == maxItems { break }
        }
        result += items.filter { !seen.contains($0.url.path) }
        while result.count > maxItems, let oldest = result.lastIndex(where: \.automatic) {
            result.remove(at: oldest)
        }
        return Array(result.prefix(maxItems))
    }
}

final class Store: NSObject {
    let focus: FocusClock
    let clipboard: ClipboardHistory
    let windows = ShelfWindows()
    var incomingChanged: (() -> Void)?
    var incoming: IncomingFolder {
        didSet {
            guard incoming != oldValue else { return }
            incoming.save(to: preferences)
            if !incoming.enabled || incoming.url != oldValue.url {
                files.removeAll(where: \.automatic)
            }
            incomingChanged?()
            announce()
        }
    }
    let airDrop = AirDrop()
    let agenda: Agenda
    let bluetooth: BluetoothDevices
    let scenes = SceneHints()
    var smartScenes: Bool {
        didSet {
            preferences?.set(!smartScenes, forKey: "disableSmartScenes")
            if !smartScenes { scenes.clear() }
        }
    }
    private let preferences: UserDefaults?
    var presentPreferences: ((PreferencePage) -> Void)?
    var appearance: IslandPreferences {
        didSet {
            guard oldValue != appearance else { return }
            preferences?.set(try? JSONEncoder().encode(appearance), forKey: IslandPreferences.key)
            NotificationCenter.default.post(name: IslandPreferences.changed, object: self)
        }
    }
    var smartHover: Bool {
        didSet { preferences?.set(!smartHover, forKey: "disableSmartHover") }
    }
    var swipeTabs: Bool {
        didSet { preferences?.set(!swipeTabs, forKey: "disableTabSwipe") }
    }
    var removeAfterDrop: Bool {
        didSet { preferences?.set(!removeAfterDrop, forKey: "keepDroppedFiles") }
    }
    static let chargeChanged = Notification.Name("NookHeadsetCharge")
    var charge: HeadsetCharge? {
        didSet {
            if oldValue != charge { NotificationCenter.default.post(name: Self.chargeChanged, object: self) }
        }
    }
    static let didChange = Notification.Name("NookStoreChanged")
    private(set) var reminders: ReminderSync?
    func connectReminders(using backend: ReminderAccess? = nil) {
        guard reminders == nil else { return }
        reminders = ReminderSync(store: self, defaults: preferences, backend: backend)
    }
    private let file: URL
    lazy var lyrics = LyricLibrary(folder: file.deletingLastPathComponent().appendingPathComponent("Lyrics"),
                                    defaults: preferences)
    lazy var favorites = SongLibrary(file: file.deletingLastPathComponent().appendingPathComponent("favorites.json"))
    lazy var groups = FileGroups(file: file.deletingLastPathComponent().appendingPathComponent("groups.json"))
    // Views on different displays may be hidden during a change. Keep only
    // revision numbers in their render keys, never a second copy of the list.
    private(set) var taskRevision: UInt = 0
    private(set) var fileRevision: UInt = 0
    private(set) var tasks = [Todo]() {
        didSet {
            taskRevision &+= 1
            pending = tasks.lazy.filter { !$0.done }.count
        }
    }
    private(set) var deletions = [Todo]()
    private(set) var files = [ShelfItem]() {
        didSet { fileRevision &+= 1 }
    }
    private(set) var failedToRead = false
    private(set) var pending = 0

    init(file: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Nook/todos.json"), defaults: UserDefaults? = nil, agenda: Agenda? = nil,
         bluetooth: BluetoothDevices = BluetoothDevices()) {
        self.file = file
        self.bluetooth = bluetooth
        smartScenes = defaults?.bool(forKey: "disableSmartScenes") != true
        self.agenda = agenda ?? Agenda(defaults: defaults)
        preferences = defaults
        incoming = IncomingFolder(defaults: defaults)
        appearance = IslandPreferences.read(defaults)
        smartHover = defaults?.bool(forKey: "disableSmartHover") != true
        swipeTabs = defaults?.bool(forKey: "disableTabSwipe") != true
        removeAfterDrop = defaults?.bool(forKey: "keepDroppedFiles") != true
        clipboard = ClipboardHistory(defaults: defaults)
        focus = FocusClock(defaults: defaults)
        super.init()
        bluetooth.onUpdate = { [weak self] snapshot in
            guard let self, let name = charge?.name, let level = snapshot.uniqueLevel(for: name) else { return }
            charge = HeadsetCharge(name: name, level: level)
        }
        do {
            let records = try JSONDecoder().decode([Todo].self, from: Data(contentsOf: file))
            tasks = records.filter { $0.pendingDeletion != true }
            deletions = records.filter { $0.pendingDeletion == true && $0.link != nil }
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            // First run. Don't create a directory until the first real edit.
        } catch {
            failedToRead = true
        }
        pending = tasks.lazy.filter { !$0.done }.count
        if !failedToRead { focus.reconcile(tasks) }
    }

    private func announce(parked: Bool = false) {
        NotificationCenter.default.post(name: Self.didChange, object: self, userInfo: ["parked": parked])
    }

    // A failed read never turns into an empty-list overwrite. Commit in memory only after saving.
    @discardableResult
    private func commit(_ values: [Todo], deleting: [Todo]? = nil, fromSystem: Bool = false) -> Bool {
        guard !failedToRead else { return false }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let queue = deleting ?? deletions
            try JSONEncoder().encode(values + queue).write(to: file, options: .atomic)
            deletions = queue
            tasks = values
            focus.reconcile(values)
            announce()
            if !fromSystem { reminders?.run() }
            return true
        } catch { return false }
    }

    @discardableResult
    func save(_ title: String, editing id: UUID? = nil) -> Bool {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return false }
        var updated = tasks
        if let id {
            guard let i = updated.firstIndex(where: { $0.id == id }) else { return false }
            updated[i].title = clean
        } else {
            updated.insert(Todo(id: UUID(), title: clean), at: 0)
        }
        return commit(updated)
    }

    @discardableResult
    func toggle(_ id: UUID) -> Bool {
        var updated = tasks
        guard let i = updated.firstIndex(where: { $0.id == id }) else { return false }
        var value = updated.remove(at: i)
        value.done.toggle()
        if value.done { updated.append(value) } else { updated.insert(value, at: 0) }
        return commit(updated)
    }

    @discardableResult
    func delete(_ id: UUID) -> Bool {
        guard var item = tasks.first(where: { $0.id == id }) else { return false }
        var queue = deletions
        if let reminders, reminders.enabled, item.link != nil || reminders.creating.contains(id) {
            item.pendingDeletion = true
            queue.append(item)
        }
        return commit(tasks.filter { $0.id != id }, deleting: queue)
    }

    func finishSync(_ changes: [UUID: (original: Todo, result: Todo)], removed: Set<UUID>) -> Bool {
        let items = ReminderMerge.applying(changes, to: tasks)
        // A deletion can race the initial save. Carry its newly assigned ID
        // straight into the delete queue without reviving the on-screen task.
        let queue = ReminderMerge.applying(changes, to: deletions).filter {
            !removed.contains($0.id) && $0.link != nil
        }
        if items == tasks && queue == deletions { return true }
        return commit(items, deleting: queue, fromSystem: true)
    }

    private(set) var processingFiles = false
    var afterFileWork: (() -> Void)?

    func process(_ action: FileAction, items: [ShelfItem], folder: URL = FileAction.destination,
                 done: @escaping (Result<URL, Error>) -> Void) {
        guard !processingFiles, !items.isEmpty, items.allSatisfy(files.contains) else {
            done(.failure(FileIssue("文件正在处理或已移出暂存")))
            return
        }
        runAction(action, urls: items.map(\.url), folder: folder, done: done)
    }

    func processDrop(_ action: FileAction, urls: [URL], folder: URL = FileAction.destination,
                     done: @escaping (Result<URL, Error>) -> Void) {
        guard !processingFiles, !urls.isEmpty else { done(.failure(FileIssue("请等待当前处理完成"))); return }
        if case .rename = action { done(.failure(FileIssue("请先暂存文件再重命名"))); return }
        runAction(action, urls: urls, folder: folder, done: done)
    }

    private func runAction(_ action: FileAction, urls: [URL], folder: URL,
                           done: @escaping (Result<URL, Error>) -> Void) {
        processingFiles = true
        announce()
        DispatchQueue.global(qos: .utility).async { [self] in
            let result = Result { try autoreleasepool { try action.run(urls, folder: folder) } }
            DispatchQueue.main.async { [self] in
                processingFiles = false
                if case .success(let output) = result {
                    if case .rename = action { updatePaths(from: urls[0], to: output) }
                    else { files = ShelfLogic.adding([output], to: files) }
                }
                announce()
                done(result)
                let finish = afterFileWork
                afterFileWork = nil
                finish?()
            }
        }
    }

    private func updatePaths(from old: URL, to new: URL) {
        if !groups.moved(from: old, to: new) {
            NotificationCenter.default.post(name: FileGroups.warning, object: self,
                                            userInfo: ["message": "工作组路径更新失败"])
        }
        let prefix = old.path + "/"
        // Preserve identities for active drags. A folder rename also moves its children.
        var seen = Set<String>()
        files = files.compactMap { value in
            var item = value
            if value.url.path == old.path { item.url = new }
            else if value.url.path.hasPrefix(prefix) {
                item.url = new.appendingPathComponent(String(value.url.path.dropFirst(prefix.count)),
                                                       isDirectory: value.url.hasDirectoryPath)
            }
            return seen.insert(item.url.path).inserted ? item : nil
        }
    }

    func collect(_ urls: [URL]) {
        guard incoming.enabled else { return }
        let next = ShelfLogic.collecting(urls, into: files)
        if files != next { files = next; announce() }
    }

    func forgetMissing(_ url: URL) {
        if let item = files.first(where: { $0.automatic && $0.url.path == url.path }) {
            removeFile(item.id)
        }
    }

    func transferredAutomatic(_ urls: [URL]) {
        let paths = Set(urls.map(\.path))
        let ids = files.filter { $0.automatic && paths.contains($0.url.path) }.map(\.id)
        finishTransfer(Set(ids), accepted: true)
    }

    func park(_ urls: [URL], reveal: Bool = true) {
        files = ShelfLogic.adding(urls, to: files)
        announce(parked: reveal)
    }

    func removeFile(_ id: UUID) {
        files.removeAll { $0.id == id }
        announce()
    }

    func finishTransfer(_ ids: Set<UUID>, accepted: Bool) {
        guard accepted, removeAfterDrop, !ids.isEmpty else { return }
        let count = files.count
        files.removeAll { ids.contains($0.id) }
        if count != files.count { announce() }
    }

    func emptyShelf() {
        files.removeAll()
        announce()
    }
}
