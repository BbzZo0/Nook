import AppKit
import AVFoundation

protocol MirrorFeed: AnyObject {
    func start(_ display: @escaping (MirrorState) -> Void)
    func stop()
}

enum MirrorState {
    case asking, denied, unavailable(String), preview(CALayer)
}

/// One short-lived session per explicit open. No microphone, recording output or frame buffers.
final class FrontCamera: NSObject, MirrorFeed {
    private static let worker = DispatchQueue(label: "local.nook.mirror", qos: .userInitiated)
    private var session: AVCaptureSession?
    private var display: ((MirrorState) -> Void)?
    private var cancelled = false

    func start(_ display: @escaping (MirrorState) -> Void) {
        self.display = display
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: prepare()
        case .notDetermined:
            display(.asking)
            AVCaptureDevice.requestAccess(for: .video) { [weak self] allowed in
                DispatchQueue.main.async { [weak self] in
                    guard let self, !self.cancelled else { return }
                    if allowed { self.prepare() } else { self.display?(.denied) }
                }
            }
        default: display(.denied)
        }
    }

    private func prepare() {
        Self.worker.async { [weak self] in
            let devices = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera],
                mediaType: .video, position: .unspecified).devices
            guard let device = devices.first(where: { $0.position == .front }) ??
                    devices.first(where: { $0.position == .unspecified }) else {
                DispatchQueue.main.async { [weak self] in self?.display?(.unavailable("未找到内置摄像头")) }
                return
            }
            let capture = AVCaptureSession()
            guard let input = try? AVCaptureDeviceInput(device: device), capture.canAddInput(input) else {
                DispatchQueue.main.async { [weak self] in self?.display?(.unavailable("摄像头暂时不可用")) }
                return
            }
            capture.addInput(input)
            if capture.canSetSessionPreset(.vga640x480) { capture.sessionPreset = .vga640x480 }
            else if capture.canSetSessionPreset(.medium) { capture.sessionPreset = .medium }
            DispatchQueue.main.async { [weak self] in self?.attach(capture) }
        }
    }

    private func attach(_ capture: AVCaptureSession) {
        guard !cancelled else { return }
        let preview = AVCaptureVideoPreviewLayer(session: capture)
        preview.videoGravity = .resizeAspectFill
        if let link = preview.connection, link.isVideoMirroringSupported {
            link.automaticallyAdjustsVideoMirroring = false
            link.isVideoMirrored = true
        } else {
            preview.setAffineTransform(CGAffineTransform(scaleX: -1, y: 1))
        }
        session = capture
        for name in [AVCaptureSession.runtimeErrorNotification, AVCaptureSession.wasInterruptedNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(interrupted), name: name, object: capture)
        }
        display?(.preview(preview))
        guard !cancelled else { return }
        Self.worker.async {
            capture.startRunning()
            if !capture.isRunning { self.interrupted() }
        }
    }

    @objc private func interrupted() {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.cancelled else { return }
            self.display?(.unavailable("摄像头暂时不可用"))
            self.stop()
        }
    }

    func stop() {
        guard !cancelled else { return }
        cancelled = true
        display = nil
        NotificationCenter.default.removeObserver(self)
        guard let session else { return }
        self.session = nil
        Self.worker.async { if session.isRunning { session.stopRunning() } }
    }
    deinit { stop() }
}

final class MirrorView: Canvas {
    private static weak var current: MirrorView?
    private weak var island: Island?
    private var feed: MirrorFeed?
    private(set) var waitingForAccess = false
    let lens = NSView()
    private let status = label("正在打开摄像头…", 12, .quietInk)
    private let settings = NSButton(title: "打开相机权限设置", target: nil, action: nil)
    private var preview: CALayer?
    private(set) var zoom: CGFloat = 1
    private let scaleLabel = label("", 11, .mainInk, .medium)
    private var hideScale: DispatchWorkItem?

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 228, height: 228))
        wantsLayer = true
        lens.frame = bounds.insetBy(dx: 2, dy: 2)
        lens.wantsLayer = true
        lens.layer?.cornerRadius = lens.bounds.midX
        lens.layer?.masksToBounds = true
        lens.layer?.backgroundColor = NSColor.ink(0x101011).cgColor
        lens.setAccessibilityLabel("前置摄像头镜像画面")
        addSubview(lens)
        status.alignment = .center
        status.frame = CGRect(x: 14, y: 104, width: 200, height: 20)
        settings.frame = CGRect(x: 40, y: 118, width: 148, height: 28)
        settings.controlSize = .small
        settings.bezelStyle = .rounded
        settings.target = self
        settings.action = #selector(openSettings)
        settings.isHidden = true
        addSubview(status)
        addSubview(settings)
        scaleLabel.frame = CGRect(x: 90, y: 183, width: 48, height: 21)
        scaleLabel.alignment = .center
        scaleLabel.wantsLayer = true
        scaleLabel.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.62).cgColor
        scaleLabel.layer?.cornerRadius = 10
        scaleLabel.isHidden = true
        addSubview(scaleLabel)
        lens.toolTip = "滚动或双指捏合缩放，双击恢复"
    }
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit != nil && preview != nil ? self : hit
    }
    override func scrollWheel(with event: NSEvent) {
        guard event.momentumPhase.isEmpty else { return }
        let step = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.006 : 0.10)
        setZoom(zoom * exp(step))
    }
    override func magnify(with event: NSEvent) { setZoom(zoom * (1 + event.magnification)) }
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { setZoom(1) }
    }
    func setZoom(_ scale: CGFloat) {
        guard let preview else { return }
        zoom = min(3, max(1, scale))
        // Resize the centered preview inside the round mask, preserving mirroring.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        preview.bounds.size = CGSize(width: lens.bounds.width * zoom, height: lens.bounds.height * zoom)
        CATransaction.commit()
        scaleLabel.stringValue = String(format: "%.1f×", Double(zoom))
        scaleLabel.isHidden = false
        hideScale?.cancel()
        let job = DispatchWorkItem { [weak self] in self?.scaleLabel.isHidden = true }
        hideScale = job
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.85, execute: job)
    }

    override func draw(_ dirtyRect: NSRect) {
        let rim = NSBezierPath(ovalIn: bounds)
        NSGradient(colors: [.ink(0xFFFFFF, 0.46), .ink(0xFFFFFF, 0.07),
                            .ink(0xFFFFFF, 0.15), .ink(0xFFFFFF, 0.36)])?.draw(in: rim, angle: 56)
    }

    @objc private func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
            NSWorkspace.shared.open(url)
        }
    }

    func start(in island: Island?) {
        guard let island, island.mirrorVisible else { return }
        Self.current?.island?.dismissMirror()
        Self.current = self
        self.island = island
        let camera = island.makeMirrorFeed()
        feed = camera
        camera.start { [weak self] state in
            guard let self, self.feed != nil else { return }
            guard self.island?.mirrorVisible == true else { self.stop(); return }
            self.update(state)
        }
    }

    private func update(_ state: MirrorState) {
        let wasWaiting = waitingForAccess
        waitingForAccess = false
        preview?.removeFromSuperlayer()
        preview = nil
        status.isHidden = false
        switch state {
        case .asking:
            waitingForAccess = true
            status.stringValue = "请允许 Nook 使用相机"
        case .denied:
            status.stringValue = "未获得相机权限"
            status.frame.origin.y = 87
            settings.isHidden = false
        case .unavailable(let reason):
            status.stringValue = reason
        case .preview(let layer):
            status.isHidden = true
            layer.bounds = lens.bounds
            layer.position = CGPoint(x: lens.bounds.midX, y: lens.bounds.midY)
            lens.layer?.addSublayer(layer)
            preview = layer
        }
        if wasWaiting { island?.checkLeave() }
    }

    func stop() {
        if Self.current === self { Self.current = nil }
        hideScale?.cancel()
        scaleLabel.isHidden = true
        zoom = 1
        waitingForAccess = false
        preview?.removeFromSuperlayer()
        preview = nil
        feed?.stop()
        feed = nil
    }
    deinit { stop() }
}
