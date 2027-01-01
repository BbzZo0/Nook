import AppKit
import UniformTypeIdentifiers

final class ShelfAction: NSMenuItem {
    private let perform: () -> Void
    init(_ title: String, icon: String, perform: @escaping () -> Void) {
        self.perform = perform
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
        image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func run() { perform() }
}

extension Dashboard {
    private func shelfID(row: Int) -> UUID? {
        if page == .shelf, store.files.indices.contains(row) { return store.files[row].id }
        if page == .screenshots, store.clipboard.screenshots.indices.contains(row) {
            return store.clipboard.screenshots[row].id
        }
        return nil
    }

    func preview(row: Int) {
        guard let id = shelfID(row: row) else { return }
        if let panel = store.windows.preview { panel.close(); return }
        preview(id: id)
    }

    private func preview(id: UUID) {
        guard let screen = window?.screen ?? NSScreen.main else { return }
        if let shot = store.clipboard.screenshot(id) {
            store.windows.previewPicture(shot, on: screen)
        } else if let file = store.files.first(where: { $0.id == id }) {
            guard FileManager.default.fileExists(atPath: file.url.path) else {
                notice("原文件已移动或不可用")
                return
            }
            store.windows.previewFile(file.url, on: screen)
        } else { notice("暂存内容已移除") }
    }

    private func sharingItem(_ send: @escaping () -> Void) -> NSMenuItem {
        let action = ShelfAction("隔空投送…", icon: "square.and.arrow.up") {
            DispatchQueue.main.async(execute: send)
        }
        let image = AirDrop.glyph.copy() as? NSImage
        image?.isTemplate = true
        action.image = image
        return action
    }

    func shelfMenu(row: Int) -> NSMenu? {
        guard let id = shelfID(row: row) else { return nil }
        let menu = NSMenu()
        menu.addItem(ShelfAction("快速预览     空格", icon: "eye") { [weak self] in self?.preview(id: id) })
        if page == .screenshots {
            menu.addItem(sharingItem { [weak self] in
                guard let self else { return }
                guard let clip = self.store.clipboard.screenshot(id), let file = ScreenshotExport(clip) else {
                    self.notice("无法导出截图")
                    return
                }
                self.island?.share([file.url], screenshot: file)
            })
            menu.addItem(ShelfAction("提取文字…", icon: "text.viewfinder") { [weak self] in
                guard let self, let screen = self.window?.screen ?? NSScreen.main,
                      let shot = self.store.clipboard.screenshot(id) else { return }
                self.store.windows.recognize(shot, on: screen)
            })
            menu.addItem(ShelfAction("贴到屏幕", icon: "pin") { [weak self] in
                guard let self, let screen = self.window?.screen ?? NSScreen.main,
                      let shot = self.store.clipboard.screenshot(id) else { return }
                self.store.windows.pin(shot, on: screen) { [weak self] in self?.notice($0) }
            })
            menu.addItem(.separator())
            menu.addItem(ShelfAction("复制图片", icon: "doc.on.doc") { [weak self] in
                guard let self else { return }
                self.notice(self.store.clipboard.copy(id) ? "图片已复制" : "复制失败")
            })
        } else {
            let selected = table.selectedRowIndexes
            let rows = selected.contains(row) ? selected : IndexSet(integer: row)
            let items = rows.compactMap { store.files.indices.contains($0) ? store.files[$0] : nil }
            let count = items.count
            if items.contains(where: \.automatic) {
                menu.addItem(ShelfAction("转为手动暂存", icon: "tray.and.arrow.down") { [weak self] in
                    guard let self, items.allSatisfy(self.store.files.contains) else { return }
                    self.store.park(items.map(\.url), reveal: false)
                })
            }
            menu.addItem(sharingItem { [weak self] in
                guard let self else { return }
                guard items.allSatisfy(self.store.files.contains) else {
                    self.notice("暂存列表已更改，请重新选择")
                    return
                }
                self.island?.share(items.map(\.url))
            })
            menu.addItem(ShelfAction("在访达中显示", icon: "folder") { [weak self] in
                guard let url = self?.store.files.first(where: { $0.id == id })?.url else { return }
                NSWorkspace.shared.activateFileViewerSelecting([url])
            })
            menu.addItem(.separator())
            if store.processingFiles {
                menu.addItem(withTitle: "正在处理文件…", action: nil, keyEquivalent: "")
                return menu
            }
            menu.addItem(ShelfAction("将所选 \(count) 项存为工作组…", icon: "folder.badge.plus") { [weak self] in
                self?.nameGroup(items.map(\.url))
            })
            if count == 1, let item = items.first, item.url.pathExtension.lowercased() == "lrc", media.track != Track() {
                let song = media.track
                menu.addItem(ShelfAction("设为当前歌曲的歌词", icon: "text.quote") { [weak self] in
                    self?.island?.setLyrics(song, item.url)
                })
            }
            if count == 1, let item = items.first, FileAction.extractionName(item.url) != nil {
                let extract = ShelfAction("解压到暂存", icon: "archivebox") { [weak self] in
                    self?.performFileAction(.extract, items: items)
                }
                extract.toolTip = "解压到「下载/Nook」并将文件夹放入暂存"
                menu.addItem(extract)
            }
            let zip = count == 1 ? "压缩为 ZIP" : "压缩 \(count) 项为 ZIP"
            menu.addItem(ShelfAction(zip, icon: "doc.zipper") { [weak self] in
                self?.performFileAction(.archive, items: items)
            })
            if count > 1 && items.allSatisfy({ $0.url.pathExtension.lowercased() == "pdf" }) {
                let merge = ShelfAction("合并 \(count) 份 PDF", icon: "doc.on.doc") { [weak self] in
                    self?.performFileAction(.merge, items: items)
                }
                merge.toolTip = "按文件暂存列表从上到下合并"
                menu.addItem(merge)
            }
            if count == 1, let item = items.first {
                if let type = UTType(filenameExtension: item.url.pathExtension), type.conforms(to: .image) {
                    let formats = NSMenu()
                    let title = menu.addItem(withTitle: "转换图片格式", action: nil, keyEquivalent: "")
                    title.image = NSImage(systemSymbolName: "photo", accessibilityDescription: nil)
                    menu.setSubmenu(formats, for: title)
                    for format in ShelfImage.allCases where format.type != type {
                        formats.addItem(ShelfAction(format.rawValue, icon: "photo") { [weak self] in
                            self?.performFileAction(.convert(format), items: items)
                        })
                    }
                }
                menu.addItem(ShelfAction("重命名…", icon: "pencil") { [weak self] in
                    DispatchQueue.main.async { [weak self] in self?.renameFile(item) }
                })
            }
        }
        return menu
    }

    private func renameFile(_ item: ShelfItem) {
        let prompt = NSAlert()
        prompt.messageText = "重命名原文件"
        prompt.informativeText = item.url.deletingLastPathComponent().path
        let field = NSTextField(string: item.name)
        field.frame.size = CGSize(width: 300, height: 24)
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        prompt.accessoryView = field
        prompt.addButton(withTitle: "重命名")
        prompt.addButton(withTitle: "取消")
        prompt.window.initialFirstResponder = field
        prompt.window.level = .popUpMenu
        NSApp.activate()
        DispatchQueue.main.async { [weak field] in
            let stem = item.url.hasDirectoryPath ? item.name : (item.name as NSString).deletingPathExtension
            field?.currentEditor()?.selectedRange = NSRange(location: 0, length: stem.utf16.count)
        }
        guard prompt.runModal() == .alertFirstButtonReturn, item.name != field.stringValue else { return }
        performFileAction(.rename(field.stringValue), items: [item])
    }

    private func performFileAction(_ action: FileAction, items: [ShelfItem]) {
        store.process(action, items: items) { [weak self] result in
            switch result {
            case .success:
                guard let self, self.island?.expanded == true, self.page == .shelf else { return }
                if case .rename = action { self.notice("已重命名") }
                else {
                    self.table.scrollRowToVisible(0)
                    if case .extract = action { self.notice("已解压到暂存") }
                    else { self.notice("已暂存 · 下载/Nook") }
                }
            case .failure(let error):
                let alert = NSAlert()
                alert.messageText = "未能处理文件"
                alert.informativeText = error.localizedDescription
                alert.window.level = .popUpMenu
                NSApp.activate()
                alert.runModal()
            }
        }
    }
}
