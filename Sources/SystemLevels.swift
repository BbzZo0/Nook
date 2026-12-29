import AppKit
import AudioToolbox
import CoreAudio

struct SystemLevel: Equatable {
    enum Kind { case volume, brightness }
    let kind: Kind
    let percent: Int
    let muted: Bool
    init?(_ kind: Kind, _ value: Float, muted: Bool = false) {
        guard value.isFinite, (0...1).contains(value) else { return nil }
        self.kind = kind
        self.muted = muted
        self.percent = muted ? 0 : Int((value * 100).rounded())
    }
    var title: String { kind == .brightness ? "亮度" : muted ? "已静音" : "音量" }
    var icon: String {
        if kind == .brightness { return percent < 50 ? "sun.min.fill" : "sun.max.fill" }
        return muted || percent == 0 ? "speaker.slash.fill" : "speaker.wave.\(min(3, 1 + percent/34)).fill"
    }
}

// Optional, read-only, notification-driven. Unsupported displays simply have no subscription.
private enum Brightness {
    typealias Read = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    typealias Observe = @convention(c) (CGDirectDisplayID, UInt32, CFNotificationCallback) -> Int32
    typealias Cancel = @convention(c) (CGDirectDisplayID, UInt32) -> Int32
    static let library = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
    static func resolve<T>(_ name: String, _ type: T.Type) -> T? {
        guard let library, let symbol = dlsym(library, name) else { return nil }
        return unsafeBitCast(symbol, to: type)
    }
    static let read = resolve("DisplayServicesGetBrightness", Read.self)
    static let observe = resolve("DisplayServicesRegisterForBrightnessChangeNotifications", Observe.self)
    static let cancel = resolve("DisplayServicesUnregisterForBrightnessChangeNotifications", Cancel.self)
    static let changed = Notification.Name("NookBrightness")
    static let callback: CFNotificationCallback = { _, _, _, _, _ in
        DispatchQueue.main.async { NotificationCenter.default.post(name: changed, object: nil) }
    }
    static func level(_ id: CGDirectDisplayID) -> SystemLevel? {
        var value: Float = 0
        guard read?(id, &value) == 0 else { return nil }
        return SystemLevel(.brightness, value)
    }
}

final class SystemLevels: NSObject {
    private let system = AudioObjectID(kAudioObjectSystemObject)
    private var device: AudioDeviceID = 0
    private var audio = [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)]()
    private(set) var lastVolume: SystemLevel?
    private(set) var displays = [CGDirectDisplayID: SystemLevel]()
    private var active = false
    var onChange: ((SystemLevel, CGDirectDisplayID?) -> Void)?

    func start(_ screens: Set<CGDirectDisplayID>) {
        if !active {
            active = true
            NotificationCenter.default.addObserver(self, selector: #selector(brightnessChanged), name: Brightness.changed, object: nil)
            watch(system, outputAddress) { [weak self] in self?.bind() }
            bind()
        }
        for id in displays.keys where !screens.contains(id) {
            _ = Brightness.cancel?(id, id)
            displays[id] = nil
        }
        for id in screens where displays[id] == nil {
            guard Brightness.cancel != nil, let level = Brightness.level(id),
                  Brightness.observe?(id, id, Brightness.callback) == 0 else { continue }
            displays[id] = level
        }
    }

    @objc private func brightnessChanged() {
        for (id, old) in displays {
            guard let level = Brightness.level(id), level != old else { continue }
            displays[id] = level
            onChange?(level, id)
        }
    }

    private var outputAddress: AudioObjectPropertyAddress {
        .init(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
    }
    private func address(_ selector: UInt32, _ channel: UInt32 = 0) -> AudioObjectPropertyAddress {
        .init(mSelector: selector, mScope: kAudioDevicePropertyScopeOutput, mElement: channel)
    }
    private func read(_ id: AudioObjectID, _ property: AudioObjectPropertyAddress) -> UInt32? {
        var property = property, value: UInt32 = 0, size: UInt32 = 4
        guard id != 0, AudioObjectHasProperty(id, &property),
              AudioObjectGetPropertyData(id, &property, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }
    private func watch(_ id: AudioObjectID, _ property: AudioObjectPropertyAddress, change: @escaping () -> Void) {
        var property = property
        let callback: AudioObjectPropertyListenerBlock = { _, _ in change() }
        if AudioObjectHasProperty(id, &property),
           AudioObjectAddPropertyListenerBlock(id, &property, DispatchQueue.main, callback) == noErr {
            audio.append((id, property, callback))
        }
    }
    private func unwatch(keepSystem: Bool) {
        audio.removeAll { object, original, block in
            guard object != system || !keepSystem else { return false }
            var property = original
            AudioObjectRemovePropertyListenerBlock(object, &property, DispatchQueue.main, block)
            return true
        }
    }
    private var volumeKeys: [AudioObjectPropertyAddress] {
        [address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume), address(kAudioDevicePropertyVolumeScalar),
         address(kAudioDevicePropertyVolumeScalar, 1), address(kAudioDevicePropertyVolumeScalar, 2)]
    }
    private func volume() -> SystemLevel? {
        let mute = read(device, address(kAudioDevicePropertyMute)) == 1
        for property in volumeKeys {
            if let bits = read(device, property),
               let level = SystemLevel(.volume, Float(bitPattern: bits), muted: mute) { return level }
        }
        return nil
    }
    private func bind() {
        guard active else { return }
        unwatch(keepSystem: true)
        device = read(system, outputAddress) ?? 0
        lastVolume = volume()
        guard device != 0 else { return }
        for key in volumeKeys + [address(kAudioDevicePropertyMute)] {
            watch(device, key) { [weak self] in
                guard let self, self.active, let level = self.volume(), level != self.lastVolume else { return }
                self.lastVolume = level
                self.onChange?(level, nil)
            }
        }
    }
    func stop() {
        guard active else { return }
        active = false
        NotificationCenter.default.removeObserver(self)
        for id in displays.keys { _ = Brightness.cancel?(id, id) }
        displays.removeAll()
        unwatch(keepSystem: false)
        lastVolume = nil
    }
    deinit { stop() }
}

final class LevelBar: Canvas {
    private var icon: NSImage?
    private let value = label("", 11, .mainInk, .medium)
    private let rail = CALayer()
    private let fill = CALayer()
    private var previous: SystemLevel?
    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        isHidden = true
        value.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        value.alignment = .right
        rail.backgroundColor = NSColor.ink(0xffffff, 0.19).cgColor
        rail.cornerRadius = 2
        rail.masksToBounds = true
        fill.backgroundColor = NSColor.mainInk.cgColor
        fill.cornerRadius = 2
        fill.anchorPoint = CGPoint(x: 0, y: 0.5)
        rail.addSublayer(fill)
        layer?.addSublayer(rail)
        addSubview(value)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        guard let icon else { return }
        let center: CGFloat = bounds.height > 24 ? 12 : 9
        let rect = CGRect(x: round(center - icon.size.width/2), y: round(bounds.midY - icon.size.height/2),
                          width: icon.size.width, height: icon.size.height)
        icon.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
    func display(_ level: SystemLevel, animated: Bool) {
        let same = !isHidden && previous?.kind == level.kind
        let small = bounds.height <= 24
        let left: CGFloat = small ? 23 : 34
        let w = max(0, bounds.width - left - (small ? 39 : 48))
        if previous?.icon != level.icon {
            icon = symbol(level.icon, small ? 11 : 17, .mainInk)
            needsDisplay = true
        }
        value.frame = CGRect(x: bounds.width-40, y: bounds.midY-8, width: 40, height: 16)
        value.stringValue = "\(level.percent)%"
        setAccessibilityLabel("\(level.title) \(value.stringValue)")
        let from = same ? (fill.presentation() ?? fill).bounds.width : 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        rail.frame = CGRect(x: left, y: bounds.midY-2, width: w, height: 4)
        fill.position = CGPoint(x: 0, y: 2)
        fill.bounds = CGRect(x: 0, y: 0, width: w*CGFloat(level.percent)/100, height: 4)
        fill.removeAnimation(forKey: "level")
        if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let change = CABasicAnimation(keyPath: "bounds.size.width")
            change.fromValue = from
            change.toValue = fill.bounds.width
            change.duration = same ? 0.115 : 0.19
            change.timingFunction = CAMediaTimingFunction(name: .easeOut)
            fill.add(change, forKey: "level")
        }
        CATransaction.commit()
        previous = level
        isHidden = false
    }
}
