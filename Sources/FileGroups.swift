import AppKit

/// Only explicit saves persist. A group is a list of paths, never a second copy of the files.
struct FileGroup: Codable, Equatable {
    let id: UUID
    var name: String
    var paths: [String]

    func available() -> [URL] {
        paths.compactMap { FileManager.default.fileExists(atPath: $0) ? URL(fileURLWithPath: $0) : nil }
    }

    static func merging(_ available: [URL], into shelf: [ShelfItem]) -> [URL] {
        var seen = Set(shelf.map { $0.url.path })
        return available.filter { seen.insert($0.path).inserted }.prefix(ShelfLogic.maxItems - shelf.count).map { $0 }
    }
}

final class FileGroups {
    static let warning = Notification.Name("NookGroupWarning")
    static let changed = Notification.Name("NookFileGroupsChanged")
    private let file: URL
    private(set) var entries: [FileGroup] = []
    private(set) var unreadable = false
    init(file: URL) {
        self.file = file
        do {
            let groups = try JSONDecoder().decode([FileGroup].self, from: Data(contentsOf: file))
            guard groups.count <= 32, Set(groups.map(\.id)).count == groups.count,
                  groups.allSatisfy({ !$0.paths.isEmpty && $0.paths.count <= ShelfLogic.maxItems &&
                      $0.paths.allSatisfy { $0.hasPrefix("/") } }) else { unreadable = true; return }
            entries = groups
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile { }
        catch { unreadable = true }
    }

    @discardableResult private func write(_ groups: [FileGroup]) -> Bool {
        guard !unreadable else { return false }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(groups).write(to: file, options: .atomic)
            entries = groups
            NotificationCenter.default.post(name: Self.changed, object: self)
            return true
        } catch { return false }
    }

    func save(_ name: String, urls: [URL], replacing id: UUID? = nil) -> String? {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.count <= 48 else { return "名称需为 1–48 个字" }
        guard !entries.contains(where: { $0.id != id && $0.name.localizedCaseInsensitiveCompare(title) == .orderedSame })
        else { return "工作组名称已存在" }
        guard entries.count < 32 || id != nil else { return "最多保存 32 组" }
        if let id, !entries.contains(where: { $0.id == id }) { return "工作组已移除" }
        let paths = ShelfLogic.adding(urls, to: []).map { $0.url.path }
        guard !paths.isEmpty else { return "请先暂存文件" }
        var next = entries.filter { $0.id != id }
        next.insert(FileGroup(id: id ?? UUID(), name: title, paths: paths), at: 0)
        return write(next) ? nil : "无法保存工作组"
    }

    func remove(_ id: UUID) -> Bool { write(entries.filter { $0.id != id }) }

    func moved(from old: URL, to new: URL) -> Bool {
        var next = entries
        for index in next.indices {
            var seen = Set<String>()
            next[index].paths = next[index].paths.map { path in
                guard path == old.path || path.hasPrefix(old.path + "/") else { return path }
                return new.path + path.dropFirst(old.path.count)
            }.filter { seen.insert($0).inserted }
        }
        return next == entries || write(next)
    }
}

extension Dashboard {
    func groupMenu() -> NSMenu {
        let menu = NSMenu()
        let groups = store.groups
        if groups.unreadable {
            menu.addItem(withTitle: "工作组无法读取，已保留原记录", action: nil, keyEquivalent: "")
            return menu
        }
        let files = store.files.map(\.url)
        if !files.isEmpty {
            menu.addItem(ShelfAction("将全部 \(files.count) 项存为工作组…", icon: "folder.badge.plus") { [weak self] in
                self?.nameGroup(files)
            })
        } else { menu.addItem(withTitle: "暂存文件后可新建工作组", action: nil, keyEquivalent: "") }
        if !groups.entries.isEmpty { menu.addItem(.separator()) }
        for group in groups.entries {
            let sub = NSMenu()
            let item = menu.addItem(withTitle: "\(group.name)   ·   \(group.paths.count)", action: nil, keyEquivalent: "")
            menu.setSubmenu(sub, for: item)
            sub.addItem(ShelfAction("放入暂存", icon: "tray.and.arrow.down") { [weak self] in
                self?.restore(group)
            })
            sub.addItem(ShelfAction("重命名…", icon: "pencil") { [weak self] in
                self?.nameGroup(group.paths.map { URL(fileURLWithPath: $0, isDirectory: false) }, group)
            })
            if !files.isEmpty {
                sub.addItem(ShelfAction("用当前 \(files.count) 项替换…", icon: "arrow.triangle.2.circlepath") { [weak self] in
                    self?.changeGroup(group, files: files)
                })
            }
            sub.addItem(ShelfAction("删除工作组…", icon: "trash") { [weak self] in self?.changeGroup(group, files: nil) })
        }
        return menu
    }

    func restore(_ group: FileGroup) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let available = group.available()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.store.groups.entries.contains(group) else { return }
                let add = FileGroup.merging(available, into: self.store.files)
                // Both entry points already opened the shelf. A second navigation
                // would drop keyboard focus or interrupt a subsequent search.
                if !add.isEmpty { self.store.park(add, reveal: false) }
                let missing = group.paths.count - available.count
                let full = self.store.files.count == ShelfLogic.maxItems && available.contains { url in
                    !self.store.files.contains { $0.url.path == url.path }
                }
                self.notice(full ? "暂存已满，部分未加入" : missing > 0 ? "\(missing) 项不可用" :
                    add.isEmpty ? "文件已在暂存中" : "已加入 \(add.count) 项")
            }
        }
    }

    func nameGroup(_ urls: [URL], _ group: FileGroup? = nil) {
        let alert = NSAlert()
        alert.messageText = group == nil ? "新建文件工作组" : "重命名工作组"
        alert.informativeText = "在本机保存 \(urls.count) 项的路径，不复制文件。"
        let field = NSTextField(string: group?.name ?? "")
        field.placeholderString = "工作组名称"
        field.frame.size = .init(width: 280, height: 24)
        field.usesSingleLineMode = true
        alert.accessoryView = field
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")
        alert.window.initialFirstResponder = field
        alert.window.level = .popUpMenu
        NSApp.activate()
        while alert.runModal() == .alertFirstButtonReturn {
            if let error = store.groups.save(field.stringValue, urls: urls, replacing: group?.id) {
                alert.informativeText = error
            } else { notice("工作组已保存"); break }
        }
    }

    private func changeGroup(_ group: FileGroup, files: [URL]?) {
        let alert = NSAlert()
        let action = files == nil ? "删除" : "替换"
        alert.messageText = "\(action)工作组「\(group.name)」？"
        alert.informativeText = "仅更新工作组记录，原文件和当前暂存均保留。"
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: action)
        alert.window.level = .popUpMenu
        NSApp.activate()
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        if let files { notice(store.groups.save(group.name, urls: files, replacing: group.id) ?? "工作组已更新") }
        else { notice(store.groups.remove(group.id) ? "工作组已删除" : "删除失败") }
    }
}
