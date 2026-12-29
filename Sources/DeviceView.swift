import AppKit

final class DeviceBar: Canvas {
    let title = label("蓝牙设备", 13, .mainInk, .medium)
    let count = label("", 11, .quietInk)
    let outputs = ActionButton("切换声音输出", "airplayaudio", 15, .quietInk)
    let refresh = ActionButton("刷新蓝牙设备", "arrow.clockwise", 13, .quietInk)
    let settings = ActionButton("打开蓝牙设置", "gearshape", 15, .quietInk)
    let close = ActionButton("关闭蓝牙设备", "xmark", 11, .quietInk)

    init(owner: Dashboard) {
        let width = owner.bounds.width - 40
        super.init(frame: .init(x: 20, y: 122, width: width, height: 32))
        title.frame = .init(x: 4, y: 7, width: 61, height: 19)
        count.frame = .init(x: 69, y: 9, width: width - 208, height: 16)
        close.frame = .init(x: width-30, y: 1, width: 30, height: 30)
        settings.frame = close.frame.offsetBy(dx: -33, dy: 0)
        refresh.frame = settings.frame.offsetBy(dx: -33, dy: 0)
        outputs.frame = refresh.frame.offsetBy(dx: -33, dy: 0)
        outputs.onPress = { [weak owner, weak outputs] in
            if let outputs { owner?.chooseOutput(from: outputs) }
        }
        close.onPress = { [weak owner] in owner?.closeDevices() }
        refresh.onPress = { [weak owner] in owner?.store.bluetooth.refresh() }
        settings.onPress = {
            if let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings"),
               !NSWorkspace.shared.open(url) { NSSound.beep() }
        }
        [title, count, outputs, refresh, settings, close].forEach(addSubview)
    }
    required init?(coder: NSCoder) { fatalError() }

    func update(_ model: BluetoothDevices) {
        refresh.isEnabled = !model.loading
        refresh.iconOpacity = model.loading ? 0.38 : 1
        if model.loading { count.stringValue = model.snapshot == nil ? "" : "正在刷新…" }
        else if let info = model.snapshot, info.powered { count.stringValue = "\(info.connectedCount) 台已连接" }
        else { count.stringValue = "" }
    }
}

final class DeviceRow: NSTableCellView {
    static let height: CGFloat = 46
    private let accessory: BluetoothAccessory

    init(_ device: BluetoothAccessory, width: CGFloat) {
        accessory = device
        super.init(frame: .init(x: 0, y: 0, width: width, height: Self.height))
        let icon = NSImageView(frame: CGRect(x: 5, y: 10, width: 27, height: 26))
        icon.image = symbol(device.kind.symbolName, 17, device.connected ? .mainInk : .quietInk, .regular)
            ?? symbol("antenna.radiowaves.left.and.right", 16, .quietInk)
        icon.imageScaling = .scaleNone
        let title = label(device.name, 13, device.connected ? .mainInk : .quietInk, .medium)
        let detail = label(device.detail, 11, .quietInk)
        let space = width - (device.level == nil ? 47 : 121)
        title.frame = CGRect(x: 42, y: 23, width: space, height: 18)
        detail.frame = CGRect(x: 42, y: 5, width: space, height: 16)
        [icon, title, detail].forEach(addSubview)
        var description = device.name + " · " + device.detail
        if let level = device.level {
            let value = label("\(level)%", 12, level <= 15 ? .ink(0xFFAA61) : .mainInk)
            value.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            value.alignment = .right
            value.frame = CGRect(x: width-76, y: 14, width: 43, height: 18)
            addSubview(value)
            description += " · \(level)%"
        }
        toolTip = description
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(description)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let level = accessory.level else { return }
        let box = CGRect(x: bounds.width-27.5, y: bounds.midY-5, width: 20, height: 10)
        NSColor.ink(0xFFFFFF, 0.42).setStroke()
        NSBezierPath(roundedRect: box, xRadius: 3, yRadius: 3).stroke()
        NSColor.ink(0xFFFFFF, 0.42).setFill()
        NSBezierPath(roundedRect: CGRect(x: box.maxX+1.5, y: box.midY-2, width: 1.5, height: 4),
                     xRadius: 0.75, yRadius: 0.75).fill()
        guard level > 0 else { return }
        var fill = box.insetBy(dx: 1.5, dy: 1.5)
        fill.size.width = max(1, fill.width * CGFloat(level) / 100)
        (level <= 15 ? NSColor.ink(0xFFAA61) : NSColor.ink(0xFFFFFF, 0.86)).setFill()
        NSBezierPath(roundedRect: fill, xRadius: 1.5, yRadius: 1.5).fill()
    }
}
