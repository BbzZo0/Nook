import AppKit

/// Keep only the thumbnail in the view. Resolve the full image by ID when copying or dragging.
final class ScreenshotRow: NSTableCellView {
    static let height: CGFloat = 54
    let copyButton = RowButton("复制图片", "doc.on.doc", 13, .quietInk)
    let remove = RowButton("从截图暂存移除", "xmark", 10, .quietInk)
    private let thumb = NSImageView()
    private let title = label("", 13, .mainInk, .medium)
    private let details = label("", 11, .quietInk)
    private static let time: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    init(width: CGFloat) {
        super.init(frame: CGRect(x: 0, y: 0, width: width, height: Self.height))
        identifier = .init("screenshot")
        [thumb, title, details, copyButton, remove].forEach(addSubview)
        thumb.wantsLayer = true
        thumb.layer?.cornerRadius = 6
        thumb.layer?.masksToBounds = true
        thumb.layer?.borderWidth = 0.5
        thumb.layer?.borderColor = NSColor.ink(0xFFFFFF, 0.16).cgColor
        thumb.layer?.backgroundColor = NSColor.ink(0xFFFFFF, 0.06).cgColor
        thumb.imageScaling = .scaleProportionallyUpOrDown
        copyButton.toolTip = "复制图片"
        remove.toolTip = "移除此张图片"
        toolTip = "空格预览 · 右键提取文字或贴屏 · 拖动发送"
    }

    func clearPreview() {
        thumb.image = nil
        title.stringValue = ""
        details.stringValue = ""
        setAccessibilityLabel(nil)
        copyButton.resetAction()
        remove.resetAction()
    }

    func configure(_ clip: Clip, owner: Dashboard) {
        thumb.image = clip.thumbnail.map { NSImage(cgImage: $0, size: .zero) }
        title.stringValue = Self.time.string(from: clip.captured)
        details.stringValue = [clip.preview, clip.imageExtension?.uppercased()].compactMap { $0 }.joined(separator: "  ·  ")
        let id = clip.id
        copyButton.onPress = { [weak owner] in
            guard let owner else { return }
            owner.notice(owner.store.clipboard.copy(id) ? "图片已复制" : "复制失败")
        }
        remove.onPress = { [weak owner] in owner?.store.clipboard.remove(id) }
        setAccessibilityLabel("截图 " + title.stringValue + " " + details.stringValue)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        thumb.frame = CGRect(x: 5, y: 6, width: 72, height: 42)
        title.frame = CGRect(x: 90, y: 27, width: bounds.width-165, height: 18)
        details.frame = CGRect(x: 90, y: 9, width: bounds.width-165, height: 16)
        remove.frame = CGRect(x: bounds.width-34, y: 13, width: 28, height: 28)
        copyButton.frame = remove.frame.offsetBy(dx: -30, dy: 0)
    }
}

/// Some drop targets require a file URL. Only create one for a drag, never on capture.
/// A receiver may open the URL asynchronously after reporting a successful drop.
final class ScreenshotExport: NSObject {
    let id: UUID
    let url: URL
    private var expired = false

    init?(_ clip: Clip) {
        guard case .image(let data, _) = clip.value, let suffix = clip.imageExtension else { return nil }
        id = clip.id
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Nook-\(UUID())", isDirectory: true)
        url = folder.appendingPathComponent("截图-\(clip.id.uuidString.prefix(8)).\(suffix)")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
        } catch { return nil }
        do {
            try data.write(to: url, options: .withoutOverwriting)
        } catch {
            rmdir(folder.path)
            return nil
        }
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(expire),
            name: NSApplication.willTerminateNotification, object: nil)
    }

    func finish(accepted: Bool) {
        if accepted {
            DispatchQueue.main.asyncAfter(deadline: .now() + 600) { self.expire() }
        } else { expire() }
    }

    @objc func expire() {
        guard !expired else { return }
        expired = true
        NotificationCenter.default.removeObserver(self)
        unlink(url.path)
        rmdir(url.deletingLastPathComponent().path)
    }
    deinit { expire() }
}
