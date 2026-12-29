import AppKit
import ImageIO
import Quartz

/// The screenshot itself stays in memory. The preview and each pinned window keep
/// one bounded raster instead of decoding a large original every time it resizes.
enum Picture {
    static let queue = DispatchQueue(label: "local.nook.picture", qos: .userInitiated)
    static func decode(_ data: Data, maxEdge: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData,
                  [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxEdge,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary)
    }

    static func load(_ data: Data, maxEdge: Int, done: @escaping (CGImage?) -> Void) {
        queue.async {
            let picture = autoreleasepool { decode(data, maxEdge: maxEdge) }
            DispatchQueue.main.async { done(picture) }
        }
    }

    static func fit(_ size: CGSize, into box: CGSize) -> CGSize {
        let scale = min(box.width/max(1, size.width), box.height/max(1, size.height))
        return CGSize(width: max(1, round(size.width * scale)), height: max(1, round(size.height * scale)))
    }
}

final class FloatingPicture: Canvas {
    let closeButton = ActionButton("关闭贴图", "xmark", 11)
    private var tracking: NSTrackingArea?
    private let imageLayer = CALayer()
    private var original = CGSize.zero

    init(image: CGImage, size: CGSize) {
        super.init(frame: CGRect(origin: .zero, size: size))
        original = size
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.masksToBounds = true
        layer?.borderColor = NSColor.ink(0xFFFFFF, 0.23).cgColor
        layer?.borderWidth = 0.5
        layer?.backgroundColor = NSColor.black.cgColor
        imageLayer.contents = image
        imageLayer.contentsGravity = .resizeAspect
        imageLayer.frame = bounds
        imageLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        layer?.addSublayer(imageLayer)
        closeButton.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.70).cgColor
        closeButton.layer?.cornerRadius = 11
        closeButton.isHidden = true
        closeButton.onPress = { [weak self] in self?.window?.close() }
        addSubview(closeButton)
        toolTip = "拖动移动 · 滚动缩放 · ⌥ 滚动调透明度 · 双击复原 · 右键更多"
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        closeButton.frame = CGRect(x: max(0, bounds.width-28), y: 6, width: 22, height: 22)
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard tracking == nil else { return }
        let area = NSTrackingArea(rect: .zero, options: [.activeAlways,.inVisibleRect,.mouseEnteredAndExited],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }
    override func mouseEntered(with event: NSEvent) { closeButton.isHidden = false }
    override func mouseExited(with event: NSEvent) { closeButton.isHidden = true }
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { reset() }
        else { window?.performDrag(with: event) }
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func scrollWheel(with event: NSEvent) {
        guard event.momentumPhase.isEmpty else { return }
        let amount = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.004 : 0.08)
        if event.modifierFlags.contains(.option), let window {
            window.alphaValue = max(0.2, min(1, window.alphaValue + amount))
        } else { resize(by: exp(amount)) }
    }
    override func magnify(with event: NSEvent) { resize(by: 1 + event.magnification) }

    func resize(by multiplier: CGFloat) {
        guard let window else { return }
        let area = (window.screen ?? NSScreen.main)?.visibleFrame ?? window.frame
        let maximum = Picture.fit(original, into: area.size)
        let maxEdge = max(maximum.width, maximum.height)
        let edge = min(maxEdge, max(110, max(window.frame.width, window.frame.height) * multiplier))
        let size = Picture.fit(original, into: CGSize(width: edge, height: edge))
        var rect = CGRect(x: window.frame.midX-size.width/2, y: window.frame.midY-size.height/2, width: size.width, height: size.height)
        rect.origin.x = max(area.minX, min(rect.minX, area.maxX-size.width))
        rect.origin.y = max(area.minY, min(rect.minY, area.maxY-size.height))
        window.setFrame(rect.integral, display: true)
    }
    @objc private func reset() {
        window?.alphaValue = 1
        resize(by: max(original.width, original.height)/max(1, max(bounds.width, bounds.height)))
    }
    @objc private func setOpacity(_ sender: NSMenuItem) { window?.alphaValue = CGFloat(sender.tag)/100 }
    @objc private func closePicture() { window?.close() }
    override func rightMouseDown(with event: NSEvent) {
        let menu = NSMenu()
        for percent in [100, 75, 50, 25] {
            let item = menu.addItem(withTitle: "不透明度  \(percent)%", action: #selector(setOpacity(_:)), keyEquivalent: "")
            item.target = self
            item.tag = percent
            item.state = Int(round((window?.alphaValue ?? 1)*100)) == percent ? .on : .off
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "恢复大小和透明度", action: #selector(reset), keyEquivalent: "").target = self
        menu.addItem(withTitle: "关闭贴图", action: #selector(closePicture), keyEquivalent: "").target = self
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
}

final class ShelfPanel: NSPanel {
    var isQuickPreview = false
    var pinnedID: UUID?
    override var canBecomeKey: Bool { pinnedID == nil }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.modifierFlags.intersection([.command,.control,.option,.shift]).isEmpty,
           event.keyCode == 53 || (isQuickPreview && event.keyCode == 49) {
            if !event.isARepeat { close() }
            return
        }
        super.sendEvent(event)
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command {
            if event.charactersIgnoringModifiers == "w" { close(); return true }
            if let view = firstResponder as? NSTextView {
                if event.charactersIgnoringModifiers == "c" { view.copy(nil); return true }
                if event.charactersIgnoringModifiers == "a" { view.selectAll(nil); return true }
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

final class ShelfWindows: NSObject, NSWindowDelegate {
    private(set) var preview: ShelfPanel?
    private(set) var recognition: ShelfPanel?
    private(set) var pinned = [UUID: ShelfPanel]()
    private var pending = Set<UUID>()
    private var hidden = false
    private var revision = 0
    var hasPins: Bool { !pinned.isEmpty || !pending.isEmpty }

    private func present(_ panel: ShelfPanel) {
        #if !TESTING
        if panel.pinnedID == nil { panel.makeKeyAndOrderFront(nil) }
        else { panel.orderFrontRegardless() }
        #endif
    }

    private func window(_ size: CGSize, on screen: NSScreen, title: String, pin: UUID? = nil) -> ShelfPanel {
        let area = screen.visibleFrame
        let w = min(size.width, area.width), h = min(size.height, area.height)
        let offset = pin == nil ? 0 : CGFloat(pinned.count % 6) * 20
        let frame = CGRect(x: min(area.maxX-w, area.midX-w/2+offset),
                           y: max(area.minY, area.midY-h/2-offset), width: w, height: h)
        let style: NSWindow.StyleMask = pin == nil
            ? [.nonactivatingPanel, .titled, .closable, .resizable] : [.nonactivatingPanel, .borderless]
        let panel = ShelfPanel(contentRect: frame, styleMask: style, backing: .buffered, defer: false)
        panel.pinnedID = pin
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.title = title
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.isOpaque = false
        panel.backgroundColor = pin == nil ? .ink(0x0D0D0F) : .clear
        panel.collectionBehavior = [.transient, .fullScreenNone, .fullScreenDisallowsTiling]
        if pin != nil { panel.collectionBehavior.insert(.canJoinAllSpaces) }
        else { panel.contentMinSize = CGSize(width: 310, height: 180) }
        return panel
    }

    func pin(_ shot: Clip, on screen: NSScreen, failure: @escaping (String) -> Void) {
        let id = shot.id
        if let existing = pinned[id] { present(existing); return }
        guard case .image(let data, _) = shot.value, !pending.contains(id) else { return }
        let ticket = revision
        pending.insert(id)
        Picture.load(data, maxEdge: 1600) { [weak self] picture in
            guard let self, ticket == self.revision, self.pending.remove(id) != nil else { return }
            guard let picture else { failure("图片无法打开"); return }
            let screen = NSScreen.screens.contains(screen) ? screen : (NSScreen.main ?? screen)
            let area = screen.visibleFrame
            let edge = min(460, max(220, CGFloat(max(picture.width, picture.height)) / screen.backingScaleFactor))
            let box = CGSize(width: min(area.width*0.55, edge), height: min(area.height*0.55, edge))
            let size = Picture.fit(CGSize(width: picture.width, height: picture.height), into: box)
            let panel = self.window(size, on: screen, title: "Nook 贴图", pin: id)
            panel.contentView = FloatingPicture(image: picture, size: size)
            self.pinned[id] = panel
            if !self.hidden { self.present(panel) }
        }
    }

    func recognize(_ shot: Clip, on screen: NSScreen) {
        guard case .image(let data, _) = shot.value else { return }
        recognition?.close()
        let panel = window(CGSize(width: 470, height: 324), on: screen, title: "提取文字")
        recognition = panel
        let content = RecognitionView(frame: panel.contentView!.bounds, data: data)
        panel.contentView = content
        present(panel)
        panel.makeFirstResponder(content.result)
    }

    func previewFile(_ url: URL, on screen: NSScreen) {
        preview?.close()
        let panel = window(CGSize(width: min(760,screen.visibleFrame.width*0.75),
                                  height: min(570,screen.visibleFrame.height*0.7)), on: screen,
                           title: url.lastPathComponent)
        panel.isQuickPreview = true
        preview = panel
        let view = QLPreviewView(frame: panel.contentView!.bounds, style: .normal)!
        view.autoresizingMask = [.width,.height]
        view.autostarts = false
        panel.contentView = view
        view.previewItem = url as NSURL
        present(panel)
    }

    func previewPicture(_ shot: Clip, on screen: NSScreen) {
        guard case .image(let data, _) = shot.value else { return }
        preview?.close()
        let area = screen.visibleFrame
        let panel = window(CGSize(width: min(area.width*0.7, 810), height: min(area.height*0.7, 540)),
                           on: screen, title: "截图  ·  " + shot.preview)
        panel.isQuickPreview = true
        preview = panel
        let view = NSImageView(frame: panel.contentView!.bounds)
        view.autoresizingMask = [.width,.height]
        view.imageScaling = .scaleProportionallyUpOrDown
        if let thumb = shot.thumbnail { view.image = NSImage(cgImage: thumb, size: .zero) }
        panel.contentView = view
        present(panel)
        Picture.load(data, maxEdge: 2400) { [weak view] image in
            if let image { view?.image = NSImage(cgImage: image, size: .zero) }
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard let panel = notification.object as? ShelfPanel else { return }
        panel.delegate = nil
        if panel === preview {
            (panel.contentView as? QLPreviewView)?.close()
            preview = nil
        } else if panel === recognition {
            (panel.contentView as? RecognitionView)?.cancel()
            recognition = nil
        } else if let id = panel.pinnedID { pinned[id] = nil }
    }

    func setHidden(_ value: Bool) {
        hidden = value
        if value { preview?.close(); recognition?.close() }
        for panel in pinned.values {
            if value { panel.orderOut(nil) } else { present(panel) }
        }
    }

    func closePins() {
        revision &+= 1
        pending.removeAll()
        for panel in Array(pinned.values) { panel.close() }
    }
    func closeAll() { preview?.close(); recognition?.close(); closePins() }
}
