import AppKit
import UniformTypeIdentifiers
import ImageIO

enum QuickTransform: String {
    case small, cutout, split, flatten, audio, gif, video, qr
    var suffix: String {
        switch self {
        case .small, .flatten, .video: return "精简"
        case .cutout: return "主体"
        case .split: return "分页"
        case .audio: return "音频"
        case .gif: return "动图"
        case .qr: return "二维码"
        }
    }
    var ext: String {
        switch self {
        case .small: return "jpg"
        case .cutout, .qr: return "png"
        case .split: return ""
        case .flatten: return "pdf"
        case .audio: return "m4a"
        case .gif: return "gif"
        case .video: return "mp4"
        }
    }

    func run(_ input: URL, to output: URL) throws {
        #if TESTING
        let helpers = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        #else
        let helpers = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers")
        #endif
        let process = Process()
        let errorPipe = Pipe()
        process.executableURL = helpers.appendingPathComponent("NookTransform")
        process.arguments = [rawValue, input.path, output.path]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errorPipe
        try process.run()
        let data = errorPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 && FileManager.default.fileExists(atPath: output.path) else {
            let lines = String(decoding: data.suffix(512), as: UTF8.self).split(separator: "\n")
            let message = lines.last { $0.hasPrefix("Nook: ") }
            throw FileIssue(message.map { String($0.dropFirst(6).prefix(60)) } ?? "此文件暂时无法处理")
        }
    }
}

enum QuickDrop: Equatable {
    case image, pdf, pdfs, archive, video, files, single, link

    var label: String {
        switch self {
        case .image: return "图片处理"
        case .pdf, .pdfs: return "PDF 处理"
        case .archive: return "解压预览"
        case .video: return "视频处理"
        case .files: return "批量处理"
        case .single: return "快捷操作"
        case .link: return "二维码"
        }
    }
    var icon: String {
        switch self {
        case .image: return "photo"
        case .pdf, .pdfs: return "doc.richtext"
        case .archive: return "archivebox"
        case .video: return "film"
        case .files: return "square.stack"
        case .single: return "wand.and.stars"
        case .link: return "qrcode"
        }
    }
    static func validPrefix(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count < 140 && !value.hasPrefix(".") &&
        value.rangeOfCharacter(from: .controlCharacters.union(CharacterSet(charactersIn: "/:"))) == nil
    }
    static func isWeb(_ url: URL) -> Bool {
        ["http","https"].contains(url.scheme?.lowercased() ?? "") && url.host?.isEmpty == false &&
            url.user == nil && url.password == nil && url.absoluteString.utf8.count <= 8192
    }
    static func read(_ board: NSPasteboard) -> [URL] {
        let files = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if !files.isEmpty { return files }
        guard let value = board.string(forType: .URL) ?? board.string(forType: .string),
              value.rangeOfCharacter(from: .whitespacesAndNewlines) == nil, let url = URL(string: value),
              isWeb(url) else { return [] }
        return [url]
    }
    static func kind(_ urls: [URL]) -> QuickDrop? {
        guard let first = urls.first, urls.count <= ShelfLogic.maxItems else { return nil }
        if urls.count == 1 && isWeb(first) { return .link }
        guard urls.allSatisfy(\.isFileURL) else { return nil }
        if urls.count > 1 { return urls.allSatisfy { !$0.hasDirectoryPath && $0.pathExtension.lowercased() == "pdf" } ? .pdfs : .files }
        guard !first.hasDirectoryPath else { return .single }
        if FileAction.extractionName(first) != nil { return .archive }
        if let type = UTType(filenameExtension: first.pathExtension) {
            if type.conforms(to: .image) { return .image }
            if type.conforms(to: .movie) { return .video }
            if type.conforms(to: .pdf) { return .pdf }
        }
        return .single
    }
}

extension Dashboard {
    func quickMenu(_ urls: [URL]) -> NSMenu {
        let menu = NSMenu()
        guard let first = urls.first, let kind = QuickDrop.kind(urls) else { return menu }
        menu.addItem(.sectionHeader(title: urls.count == 1 ? String(first.lastPathComponent.prefix(38)) : "已选 \(urls.count) 项 · 按拖入顺序"))
        func add(_ title: String, _ icon: String, _ task: FileAction, note: String? = nil) {
            let item = ShelfAction(title, icon: icon) { [weak self] in self?.runDrop(task, urls) }
            item.toolTip = note ?? "副本存到「下载/Nook」并加入暂存，原件保留"
            menu.addItem(item)
        }
        if store.processingFiles {
            menu.addItem(.sectionHeader(title: "文件处理中，请稍后再试"))
        } else {
            switch kind {
            case .image:
                add("压缩为 JPEG · 最长边 2048", "arrow.down.right.and.arrow.up.left", .transform(.small))
                add("移除背景 · PNG", "person.crop.rectangle", .transform(.cutout))
                menu.addItem(ShelfAction("提取文字…", icon:"text.viewfinder") { [weak self] in self?.recognizeFile(first) })
                let type = UTType(filenameExtension: first.pathExtension)
                for format in ShelfImage.allCases where format.type != type {
                    add("转换为 " + format.rawValue, "photo", .convert(format))
                }
            case .pdf:
                add("按页拆分", "rectangle.split.2x1", .transform(.split))
                add("压缩为图片版 PDF", "doc.richtext", .transform(.flatten), note: "副本仅保留页面图像，文字不可选中。原件保留。")
            case .pdfs: add("按拖入顺序合并 PDF", "doc.on.doc", .merge)
            case .archive: add("解压到暂存", "archivebox", .extract)
            case .video:
                add("提取音频 · M4A", "waveform", .transform(.audio))
                add("压缩为 MP4", "video", .transform(.video))
                add("转为 GIF · 前 5 秒", "film", .transform(.gif))
            default: break
            }
            if urls.count > 1 && !urls.contains(where: \.hasDirectoryPath) {
                menu.addItem(ShelfAction("批量重命名副本…", icon: "pencil") { [weak self] in self?.numberCopies(urls) })
            }
            if kind != .archive { add("压缩为 ZIP", "doc.zipper", .archive) }
            menu.addItem(.separator())
        }
        if urls.count == 1 {
            menu.addItem(ShelfAction("快速预览", icon: "eye") { [weak self] in
                guard let self, let screen = window?.screen else { return }
                store.windows.previewFile(first, on: screen)
            })
        }
        menu.addItem(ShelfAction("存为工作组…", icon: "folder.badge.plus") { [weak self] in self?.nameGroup(urls) })
        menu.addItem(ShelfAction("仅暂存原件", icon: "tray.and.arrow.down") { [weak self] in self?.store.park(urls) })
        return menu
    }

    private func recognizeFile(_ url: URL) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let data: Data? = autoreleasepool {
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                      let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                        kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: 3200] as CFDictionary) else { return nil }
                let bytes = NSMutableData()
                guard let target = CGImageDestinationCreateWithData(bytes, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
                CGImageDestinationAddImage(target, thumb, [kCGImageDestinationLossyCompressionQuality:0.88] as CFDictionary)
                guard CGImageDestinationFinalize(target), bytes.length <= 8*1024*1024 else { return nil }
                return bytes as Data
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, let screen = window?.screen else { return }
                guard let data else { notice("图片过大或无法读取"); return }
                store.windows.recognize(Clip(value:.image(data, .init("public.jpeg")), preview:"", thumbnail:nil, cost:data.count), on:screen)
            }
        }
    }

    private func numberCopies(_ urls: [URL]) {
        let alert = NSAlert()
        alert.messageText = "批量重命名副本"
        alert.informativeText = "按拖入顺序编号，例如「资料-001.pdf」。原文件不变。"
        let field = NSTextField(string: "资料")
        field.frame = CGRect(x: 0, y: 0, width: 270, height: 24)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.window.level = .popUpMenu
        alert.addButton(withTitle: "生成副本")
        alert.addButton(withTitle: "取消")
        NSApp.activate()
        guard island?.withLyricPanel({ alert.runModal() }) == .alertFirstButtonReturn else { return }
        runDrop(.numbered(field.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)), urls)
    }

    func runDrop(_ task: FileAction, _ urls: [URL]) {
        notice("正在处理…")
        store.processDrop(task, urls: urls) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let url):
                if island?.expanded == true {
                    if page == .shelf { table.scrollRowToVisible(0) }
                    notice("已暂存 · " + url.lastPathComponent)
                } else { island?.present(.download([url])) }
            case .failure(let error):
                if island?.expanded == true { notice(error.localizedDescription) }
                else { island?.present(.shareIssue(error.localizedDescription)) }
            }
        }
    }
}
