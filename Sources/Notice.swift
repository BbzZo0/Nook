import AppKit

enum IslandNotice {
    case headphones(String, Int?)
    case disconnected
    case download([URL], staged: Bool = false)
    case system(SystemIssue)
    case shareIssue(String)

    var downloads: [URL] {
        if case .download(let files, _) = self { return files }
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
        case .disconnected: return "未连接蓝牙耳机"
        case .shareIssue(let message): return message
        case .system(let issue): return issue.title
        case .download(let files, let staged):
            if files.count == 1 { return files[0].lastPathComponent }
            return staged ? "\(files.count) 个新项目" : "\(files.count) 个文件已下载"
        case .focusFinished: return "专注结束"
        case .breakFinished: return "休息结束"
        case .screenshot: return "已暂存图片"
        case .agenda(let title, _, _): return title
        }
    }
    var detail: String {
        switch self {
        case .headphones: return "已连接"
        case .disconnected: return "请检查音频输出"
        case .system(let issue): return issue.detail
        case .download(let files, let staged):
            if staged { return "自动暂存  ·  拖出使用或点击保留" }
            return files.count == 1 ? "下载完成  ·  拖出使用或点击暂存" : "拖出全部文件或点击暂存"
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
    let art = NoticeArt(frame: CGRect(x: 15, y: 10, width: 36, height: 36))
    private var leaving = false
    private var revision: UInt = 0
    private var charge: Int?

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        value.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        value.alignment = .right
        addSubview(art)
        [title, subtitle, value, join, download].forEach(addSubview)
        isHidden = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, let parent = superview else { return nil }
        let local = convert(point, from: parent)
        if !download.isHidden { return download.hitTest(local) }
        return join.isHidden ? nil : join.hitTest(local)
    }

    func display(_ message: IslandNotice, animated: Bool, style: IslandPreferences = .init(),
                 preview: Bool = false, replay: Bool = true) {
        let effect = animated ? style.effect(for: message.category) : .still
        revision &+= 1
        let entering = isHidden || leaving || preview
        leaving = false
        layer?.removeAnimation(forKey: "depart")
        isHidden = false
        let play = art.show(message, effect: effect, timing: style.timing, preview: preview, replay: replay)
        download.update(preview ? [] : message.downloads)
        title.lineBreakMode = download.isHidden ? .byTruncatingTail : .byTruncatingMiddle
        title.stringValue = message.title
        subtitle.stringValue = message.detail
        charge = message.charge
        join.setLink(preview ? nil : message.meeting)
        value.stringValue = charge.map { "\($0)%" } ?? ""
        setAccessibilityLabel(message.summary)
        needsLayout = true
        needsDisplay = true
        if play {
            // New events can arrive while another is on screen. Never blank a visible banner.
            let fade = IslandMotion.change("opacity", from: entering ? 0 : 0.75, to: 1)
            fade.duration = (entering ? 0.32 : 0.18) * style.timing
            fade.timingFunction = IslandPreferences.pageCurve
            layer?.add(fade, forKey: "appear")
        } else if effect == .still || !replay { layer?.removeAnimation(forKey: "appear") }
    }

    func stopMotion() {
        art.stop()
        layer?.removeAnimation(forKey: "appear")
        if leaving { dismiss() }
    }

    func dismiss(animated: Bool = false, timing: Double = 1) {
        guard !isHidden else { return }
        // Release action targets immediately, even during the short exit.
        join.setLink(nil)
        download.update([])
        setAccessibilityLabel(nil)
        art.stop()
        layer?.removeAnimation(forKey: "appear")
        if animated, !leaving, let layer, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            leaving = true
            let fade = IslandMotion.change("opacity", from: layer.presentation()?.opacity ?? 1, to: 0)
            fade.duration = 0.13 * timing
            fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            fade.fillMode = .forwards
            fade.isRemovedOnCompletion = false
            CATransaction.begin()
            CATransaction.setCompletionBlock { [weak self, revision] in
                if self?.revision == revision && self?.leaving == true { self?.dismiss() }
            }
            layer.add(fade, forKey: "depart")
            CATransaction.commit()
            return
        }
        leaving = false
        layer?.removeAnimation(forKey: "depart")
        title.stringValue = ""
        subtitle.stringValue = ""
        value.stringValue = ""
        charge = nil
        art.clear()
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
        let circle = NSBezierPath(ovalIn: CGRect(x: 15, y: 10, width: 36, height: 36))
        NSGradient(colors: [.ink(0xFFFFFF, 0.15), .ink(0xFFFFFF, 0.05)])?.draw(in: circle, angle: 90)
        NSColor.ink(0xFFFFFF, 0.12).setStroke()
        circle.lineWidth = 0.65
        circle.stroke()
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
