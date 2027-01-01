import AppKit

/// A transient file source, shared by the compact notification and the
/// expanded player row. Clicking parks references; dragging exports URLs.
final class DownloadHandle: Canvas, NSDraggingSource {
    weak var island: Island?
    private(set) var urls = [URL]()
    let airDrop = ActionButton("隔空投送", nil)
    private var pressed: CGPoint?
    var busy: Bool { pressed != nil || airDrop.isHighlighted }

    override init(frame: NSRect) {
        super.init(frame: frame)
        isHidden = true
        airDrop.image = AirDrop.glyph
        airDrop.iconOpacity = 0.85
        airDrop.onPress = { [weak self] in
            guard let self, let island = self.island, !self.urls.isEmpty else { return }
            let items = self.urls
            island.hideDownload()
            island.share(items)
        }
        addSubview(airDrop)
        setAccessibilityRole(.button)
    }
    required init?(coder: NSCoder) { fatalError() }

    func update(_ files: [URL]) {
        guard urls != files else { return }
        pressed = nil
        urls = files
        isHidden = files.isEmpty
        let parked = island?.store.files.contains { $0.automatic && files.contains($0.url) } == true
        let hint = isHidden ? nil : files.prefix(4).map(\.lastPathComponent).joined(separator: "\n") +
            (parked ? "\n拖出使用，点击转为手动暂存" : "\n拖出使用，点击加入暂存")
        toolTip = hint
        setAccessibilityLabel(hint)
        setAccessibilityElement(!isHidden)
        window?.invalidateCursorRects(for: self)
    }

    override func layout() {
        super.layout()
        let width: CGFloat = bounds.height > 32 ? 36 : 28
        airDrop.frame = CGRect(x: bounds.width-width, y: (bounds.height-min(32,bounds.height))/2,
                               width: width, height: min(32,bounds.height))
    }

    override func resetCursorRects() {
        if !isHidden { addCursorRect(CGRect(x: 0,y: 0,width: max(0,airDrop.frame.minX), height: bounds.height), cursor: .openHand) }
    }
    override func mouseDown(with event: NSEvent) {
        guard !event.modifierFlags.contains(.control) else { super.mouseDown(with: event); return }
        pressed = event.locationInWindow
    }
    override func mouseUp(with event: NSEvent) {
        guard pressed != nil else { return }
        pressed = nil
        if bounds.contains(convert(event.locationInWindow, from: nil)) { park() }
    }
    override func accessibilityPerformPress() -> Bool { park() }

    @discardableResult private func park() -> Bool {
        guard let island else { return false }
        let files = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
        island.hideDownload()
        guard !files.isEmpty else { island.present(.shareIssue("文件已移动或不可用")); return false }
        island.store.park(files)
        island.open(.shelf)
        return true
    }

    func dragItems(at point: CGPoint) -> [NSDraggingItem] {
        urls.compactMap { url in
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            let drag = NSDraggingItem(pasteboardWriter: url as NSURL)
            drag.setDraggingFrame(.init(x: point.x-16, y: point.y-16, width: 32, height: 32),
                                  contents: NSWorkspace.shared.icon(forFile: url.path))
            return drag
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let p = event.locationInWindow
        guard let pressed, hypot(p.x-pressed.x, p.y-pressed.y) >= 3 else { return }
        self.pressed = nil
        let items = dragItems(at: convert(p, from: nil))
        guard !items.isEmpty else { return }
        island?.draggingOut = true
        let session = beginDraggingSession(with: items, event: event, source: self)
        session.draggingFormation = .stack
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy, .link, .generic] : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        island?.draggingOut = false
        if !operation.intersection([.copy,.link,.generic]).isEmpty {
            island?.store.transferredAutomatic(urls)
            island?.hideDownload()
        }
        island?.checkLeave()
    }
}
