import AppKit

enum IslandNotice {
    case headphones(String, Int?)
    case level(SystemLevel)
    case disconnected
    case download([URL])
    case shareIssue(String)

    var downloads: [URL] {
        if case .download(let files) = self { return files }
        return []
    }
    case focusFinished(Int, Int)
    case breakFinished
    case screenshot(CGImage, String)
    case agenda(String, String, URL? = nil)

    var meeting: URL? {
        if case .agenda(_, _, let url) = self { return url }
        return nil
    }

    var title: String {
        switch self {
        case .headphones(let name, _): return name
        case .level(let level): return level.title
        case .disconnected: return "未连接蓝牙耳机"
        case .shareIssue(let message): return message
        case .download(let files): return files.count == 1 ? files[0].lastPathComponent : "\(files.count) 个文件已下载"
        case .focusFinished: return "专注结束"
        case .breakFinished: return "休息结束"
        case .screenshot: return "已暂存图片"
        case .agenda(let title, _, _): return title
        }
    }
    var detail: String {
        switch self {
        case .headphones: return "已连接"
        case .level(let level): return "\(level.percent)%"
        case .disconnected: return "请检查音频输出"
        case .download(let files): return files.count == 1 ? "下载完成  ·  拖出使用或点击暂存" : "拖出全部文件或点击暂存"
        case .shareIssue: return "请检查文件或设备"
        case .focusFinished(let minutes, let rest):
            return rest > 0 ? "已专注 \(minutes) 分钟 · 休息 \(rest) 分钟" : "已专注 \(minutes) 分钟"
        case .breakFinished: return "可以开始下一轮专注了"
        case .screenshot(_, let size): return size + "  ·  悬停查看"
        case .agenda(_, let time, _): return time
        }
    }
    var charge: Int? {
        if case .headphones(_, let level) = self { return level }
        return nil
    }
    var summary: String {
        if let charge { return "\(charge)% · \(title)" }
        return "\(title) · \(detail)"
    }
}

/// A short, non-key presentation in the existing panel. Never covers the notch.
final class NoticeView: Canvas {
    let join = JoinButton()
    let download = DownloadHandle(frame: .zero)
    private let title = label("", 13, .mainInk, .medium)
    private let subtitle = label("", 11, .quietInk)
    private let value = label("", 12, .mainInk, .medium)
    private let bar = LevelBar(frame: .zero)
    var showingLevel: Bool { !isHidden && !bar.isHidden }
    private var glyph: NSImage?
    private var charge: Int?

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        value.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        value.alignment = .right
        [title, subtitle, value, join, download, bar].forEach(addSubview)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, let parent = superview else { return nil }
        let local = convert(point, from: parent)
        if !download.isHidden { return download.hitTest(local) }
        return join.isHidden ? nil : join.hitTest(local)
    }

    func adjust(_ level: SystemLevel, animated: Bool) {
        bar.display(level, animated: animated)
        setAccessibilityLabel(bar.accessibilityLabel())
    }
    func display(_ message: IslandNotice, animated: Bool) {
        bar.isHidden = true
        switch message {
        case .level(let level):
            glyph = nil
            bar.frame = bounds.insetBy(dx: 20, dy: 0)
            bar.display(level, animated: animated)
        case .focusFinished, .breakFinished: glyph = symbol("timer", 18, .mainInk)
        case .headphones, .disconnected: glyph = symbol("headphones", 18, .mainInk)
        case .shareIssue: glyph = symbol("exclamationmark.circle", 18, .mainInk)
        case .download(let files):
            glyph = files.count == 1 ? NSWorkspace.shared.icon(forFile: files[0].path).copy() as? NSImage :
                symbol("doc.on.doc", 16, .mainInk)
            if files.count == 1 { glyph?.size = NSSize(width: 28, height: 28) }
        case .agenda: glyph = symbol("calendar", 18, .mainInk)
        case .screenshot(let preview, _):
            let scale = 30 / CGFloat(max(preview.width, preview.height))
            glyph = NSImage(cgImage: preview, size: .init(width: CGFloat(preview.width) * scale,
                                                         height: CGFloat(preview.height) * scale))
        }
        download.update(message.downloads)
        title.lineBreakMode = download.isHidden ? .byTruncatingTail : .byTruncatingMiddle
        title.isHidden = !bar.isHidden
        subtitle.isHidden = !bar.isHidden
        title.stringValue = message.title
        subtitle.stringValue = message.detail
        charge = message.charge
        join.setLink(message.meeting)
        value.stringValue = charge.map { "\($0)%" } ?? ""
        setAccessibilityLabel(message.summary)
        isHidden = false
        needsLayout = true
        needsDisplay = true
        if animated {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = 0.24
            layer?.add(fade, forKey: "appear")
        }
    }
    func dismiss() {
        join.setLink(nil)
        download.update([])
        title.stringValue = ""
        subtitle.stringValue = ""
        setAccessibilityLabel(nil)
        glyph = nil
        bar.isHidden = true
        isHidden = true
    }
    override func layout() {
        super.layout()
        download.frame = CGRect(x: 0, y: 0, width: bounds.width-14, height: bounds.height)
        let textWidth = bounds.width - 62 - (join.isHidden && download.isHidden ? (charge == nil ? 20 : 97) : 64)
        join.frame = CGRect(x: bounds.width-55, y: 14, width: 39, height: 28)
        title.frame = CGRect(x: 62, y: 11, width: textWidth, height: 18)
        subtitle.frame = CGRect(x: 62, y: 30, width: textWidth, height: 16)
        value.frame = CGRect(x: bounds.width-94, y: 19, width: 44, height: 18)
    }
    override func draw(_ dirtyRect: NSRect) {
        guard bar.isHidden else { return }
        let circle = NSBezierPath(ovalIn: CGRect(x: 15, y: 10, width: 36, height: 36))
        NSGradient(colors: [.ink(0xFFFFFF, 0.15), .ink(0xFFFFFF, 0.05)])?.draw(in: circle, angle: 90)
        NSColor.ink(0xFFFFFF, 0.12).setStroke()
        circle.lineWidth = 0.65
        circle.stroke()
        if let glyph {
            glyph.draw(in: CGRect(x: round(33 - glyph.size.width/2), y: round(28 - glyph.size.height/2),
                                  width: glyph.size.width, height: glyph.size.height), from: .zero,
                       operation: .sourceOver, fraction: 0.94, respectFlipped: true, hints: nil)
        }
        guard let charge else { return }
        let box = CGRect(x: bounds.width-43, y: 22.5, width: 22, height: 11)
        NSColor.ink(0xFFFFFF, 0.52).setStroke()
        NSBezierPath(roundedRect: box, xRadius: 3, yRadius: 3).stroke()
        NSColor.quietInk.setFill()
        NSBezierPath(roundedRect: CGRect(x: box.maxX+1.5, y: 26, width: 1.5, height: 4), xRadius: 1, yRadius: 1).fill()
        (charge <= 15 ? NSColor.ink(0xFFAA61) : NSColor.mainInk).setFill()
        var fill = box.insetBy(dx: 1.5, dy: 1.5)
        fill.size.width *= CGFloat(charge)/100
        if charge > 0 { NSBezierPath(roundedRect: fill, xRadius: 1.5, yRadius: 1.5).fill() }
    }
}
