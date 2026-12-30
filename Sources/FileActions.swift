import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

enum ShelfImage: String, CaseIterable {
    case png = "PNG", jpeg = "JPEG", heic = "HEIC"
    var type: UTType {
        switch self {
        case .png: return .png
        case .jpeg: return .jpeg
        case .heic: return .heic
        }
    }
    var suffix: String { type.preferredFilenameExtension ?? rawValue.lowercased() }
}

struct FileIssue: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

enum FileAction {
    case archive, extract, merge, convert(ShelfImage), rename(String)
    case transform(QuickTransform), numbered(String), link(URL, qr: Bool)

    static func extractionName(_ url: URL) -> String? {
        let suffixes = [".tar.bz2", ".tar.gz", ".tar.xz", ".zip", ".7z", ".rar", ".tar", ".tgz", ".tbz", ".tbz2", ".txz"]
        let name = url.lastPathComponent
        guard !url.hasDirectoryPath, let suffix = suffixes.first(where: { name.lowercased().hasSuffix($0) }) else { return nil }
        let stem = String(name.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        if stem.isEmpty || stem.hasPrefix(".") { return "解压文件" }
        // Keep a result such as "Tool.app.zip" a browsable folder in Finder.
        if let type = UTType(filenameExtension: (stem as NSString).pathExtension), type.conforms(to: .package) {
            return stem + " 解压"
        }
        return stem
    }

    static var destination: URL {
        FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Nook", isDirectory: true)
    }

    // The staging folder lives on the output volume. An exclusive rename publishes
    // the complete file atomically and won't replace an existing file or symlink.
    private static func move(_ source: URL, to destination: URL) throws -> Bool {
        if renamex_np(source.path, destination.path, UInt32(RENAME_EXCL)) == 0 { return true }
        let code = errno
        if code == EEXIST { return false }
        throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
    }

    func run(_ urls: [URL], folder: URL = FileAction.destination) throws -> URL {
        let fm = FileManager.default
        if case let .link(url, qr) = self { return try Self.saveLink(url, qr: qr, folder: folder) }
        guard let first = urls.first, urls.allSatisfy({ $0.isFileURL && !$0.lastPathComponent.isEmpty &&
            $0.path != "/" && fm.fileExists(atPath: $0.path) }) else { throw FileIssue("原文件已移动或不可用") }
        let stem = first.deletingPathExtension().lastPathComponent
        let output: (name: String, ext: String)
        switch self {
        case .link: preconditionFailure()
        case .numbered(let prefix):
            guard QuickDrop.validPrefix(prefix), (2...ShelfLogic.maxItems).contains(urls.count),
                  try urls.allSatisfy({ try $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true })
            else { throw FileIssue("请使用有效的名称，并且只选择普通文件") }
            output = (prefix, "")
        case .transform(let task):
            guard urls.count == 1 else { throw FileIssue("请只选择一个文件") }
            output = (stem + " " + task.suffix, task.ext)
        case .rename(let name):
            guard urls.count == 1, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  name != ".", name != "..", !name.contains("/"), !name.contains(":"),
                  name.rangeOfCharacter(from: .controlCharacters) == nil else { throw FileIssue("请输入有效的文件名") }
            if name == first.lastPathComponent { return first }
            let target = first.deletingLastPathComponent().appendingPathComponent(name, isDirectory: first.hasDirectoryPath)
            guard try Self.move(first, to: target) else { throw FileIssue("已有同名文件，请换一个名称") }
            return target
        case .extract:
            guard urls.count == 1, let name = Self.extractionName(first) else { throw FileIssue("请选中一个支持的压缩包") }
            output = (name, "")
        case .archive:
            let dest = folder.standardizedFileURL.resolvingSymlinksInPath().path + "/"
            for url in urls {
                let path = url.standardizedFileURL.resolvingSymlinksInPath().path + "/"
                guard !dest.lowercased().hasPrefix(path.lowercased()) else {
                    throw FileIssue("选中的目录包含输出位置「下载/Nook」，请改选其中的文件")
                }
            }
            output = (urls.count == 1 ? first.lastPathComponent : "归档", "zip")
        case .merge:
            guard urls.count >= 2 else { throw FileIssue("至少需要两份 PDF") }
            output = (stem + " 合并", "pdf")
        case .convert(let kind):
            guard urls.count == 1 else { throw FileIssue("请先选中一张图片") }
            output = (stem, kind.suffix)
        }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let stage = folder.appendingPathComponent(".nook-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: stage) }
        let directory = output.ext.isEmpty
        let ext = directory ? "" : "." + output.ext
        var result = stage.appendingPathComponent("output" + ext, isDirectory: directory)
        switch self {
        case .link: preconditionFailure()
        case .numbered(let prefix):
            try fm.createDirectory(at: result, withIntermediateDirectories: false)
            for (index, file) in urls.enumerated() {
                var target = result.appendingPathComponent(prefix + String(format: "-%03d", index + 1))
                if !file.pathExtension.isEmpty { target.appendPathExtension(file.pathExtension) }
                try fm.copyItem(at: file, to: target)
            }
        case .transform(let task): try task.run(first, to: result)
        case .archive: try Self.compress(urls, into: result)
        case .extract:
            try Self.unpack(first, into: result)
            // Avoid a second, redundant "Folder/Folder" for archives made from one folder.
            let names = try fm.contentsOfDirectory(atPath: result.path)
            if names == [output.name] {
                let child = result.appendingPathComponent(output.name)
                if try child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true { result = child }
            }
        case .merge: try Self.combine(urls, into: result)
        case .convert(let format): try Self.convertImage(first, format, into: result)
        case .rename: preconditionFailure()
        }
        return try Self.publish(result, name: output.name, ext: ext, folder: folder)
    }

    private static func saveLink(_ url: URL, qr: Bool, folder: URL) throws -> URL {
        guard QuickDrop.isWeb(url) else { throw FileIssue("请使用网页链接") }
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let stage = folder.appendingPathComponent(".nook-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: stage) }
        let result = stage.appendingPathComponent(qr ? "link.png" : "link.webloc")
        if qr {
            let input = stage.appendingPathComponent("url.txt")
            try Data(url.absoluteString.utf8).write(to: input)
            try QuickTransform.qr.run(input, to: result)
        } else {
            try PropertyListSerialization.data(fromPropertyList: ["URL":url.absoluteString], format: .xml, options: 0).write(to: result)
        }
        return try publish(result, name: qr ? "网页二维码" : "稍后阅读", ext: qr ? ".png" : ".webloc", folder: folder)
    }

    private static func publish(_ result: URL, name: String, ext: String, folder: URL) throws -> URL {
        for i in 1...10000 {
            let suffix = i == 1 ? "" : " \(i)"
            let target = folder.appendingPathComponent(name + suffix + ext, isDirectory: ext.isEmpty)
            if try Self.move(result, to: target) { return target }
        }
        throw FileIssue("同名文件过多，请整理「下载/Nook」")
    }

    private static func unpack(_ input: URL, into result: URL) throws {
        #if TESTING
        let helpers = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        #else
        let helpers = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers")
        #endif
        let process = Process()
        process.executableURL = helpers.appendingPathComponent("NookUnpack")
        process.arguments = [input.path, result.path]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.environment = ["LANG": "en_US.UTF-8", "PATH": "/usr/bin:/bin"]
        try process.run()
        process.waitUntilExit()
        guard process.terminationReason == .exit else { throw FileIssue("解压中断，未保留不完整的文件") }
        switch process.terminationStatus {
        case 0: return
        case 2: throw FileIssue("压缩包中包含不安全路径、链接或特殊文件，已停止解压")
        case 3: throw FileIssue("快速解压最多支持 2 万项，解压后总大小不超过 4 GiB")
        case 4: throw FileIssue("暂不支持加密压缩包，请使用支持密码的解压工具")
        case 5: throw FileIssue("无法读取或写入文件，请检查文件权限和可用空间")
        case 6: throw FileIssue("压缩包中有重名文件，已停止解压以免覆盖")
        default: throw FileIssue("压缩包为空、损坏或使用了不支持的格式")
        }
    }

    private static func compress(_ urls: [URL], into result: URL) throws {
        guard Set(urls.map { $0.lastPathComponent.lowercased() }).count == urls.count else {
            throw FileIssue("选中的文件同名，请先重命名以免压缩时相互覆盖")
        }
        for (parent, files) in Dictionary(grouping: urls, by: { $0.deletingLastPathComponent() }) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
            process.currentDirectoryURL = parent
            process.environment = ["LANG": "en_US.UTF-8"]
            // Arguments are literal relative paths. Store symlinks without following them.
            process.arguments = ["-r", "-y", "-q", "-nw", "-MM", result.path, "--"] + files.map { "./" + $0.lastPathComponent }
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw FileIssue("压缩失败，请检查文件权限和可用空间") }
        }
    }

    // PDFKit's URL initializer leaks its CGDataProvider on invalid inputs on
    // some systems. Own the provider during validation, including failure.
    private static func readablePDF(_ url: URL) -> Int? {
        guard let source = CGDataProvider(url: url as CFURL),
              let document = CGPDFDocument(source), !document.isEncrypted, document.numberOfPages > 0
        else { return nil }
        return document.numberOfPages
    }

    private static func combine(_ urls: [URL], into result: URL) throws {
        let combined = PDFDocument()
        var inputs = [PDFDocument]()
        for url in urls {
            guard let count = readablePDF(url), let pdf = PDFDocument(url: url),
                  !pdf.isEncrypted, pdf.pageCount == count else {
                throw FileIssue("无法合并加密或无效的 PDF · " + url.lastPathComponent)
            }
            inputs.append(pdf)
            for i in 0..<pdf.pageCount {
                guard let page = pdf.page(at: i) else { throw FileIssue("无法读取 PDF 页面") }
                combined.insert(page, at: combined.pageCount)
            }
        }
        guard withExtendedLifetime(inputs, { combined.write(to: result) }),
              readablePDF(result) == combined.pageCount else { throw FileIssue("PDF 合并失败") }
    }

    private static func convertImage(_ url: URL, _ format: ShelfImage, into result: URL) throws {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) == 1,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0 else {
            throw FileIssue("请使用可读的单帧图片")
        }
        guard w <= 32_000_000 / h else { throw FileIssue("图片过大，暂不转换超过 3200 万像素的图片") }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: max(w, h),
            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true
        ]
        guard var image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let dest = CGImageDestinationCreateWithURL(result as CFURL, format.type.identifier as CFString, 1, nil)
        else { throw FileIssue("无法读取图片或创建新文件") }
        if format == .jpeg && ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo) {
            let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
            guard let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                         bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
                else { throw FileIssue("无法处理透明背景") }
            ctx.setFillColor(gray: 1, alpha: 1)
            ctx.fill(rect)
            ctx.draw(image, in: rect)
            guard let flattened = ctx.makeImage() else { throw FileIssue("无法处理透明背景") }
            image = flattened
        }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw FileIssue("转换失败，请尝试其他图片格式") }
    }
}
