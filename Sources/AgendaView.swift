import AppKit

final class AgendaBar: Canvas {
    let date = label("", 13, .mainInk, .medium)
    let refresh = ActionButton("刷新日历", "arrow.clockwise", 13, .quietInk)
    let add = ActionButton("新建日程", "plus", 15)
    let bell = ActionButton("日程提醒")
    let close = ActionButton("关闭日程", "xmark", 11, .quietInk)
    let settings = ActionButton("打开日历权限设置", "gearshape", 15, .quietInk)
    private static let day: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日  EEEE"
        return formatter
    }()
    init(owner: Dashboard) {
        let w = owner.bounds.width - 40
        super.init(frame: CGRect(x: 20, y: 122, width: w, height: 32))
        date.frame = CGRect(x: 4, y: 7, width: w-138, height: 19)
        close.frame = CGRect(x: w-30, y: 1, width: 30, height: 30)
        bell.frame = close.frame.offsetBy(dx: -32, dy: 0)
        add.frame = bell.frame.offsetBy(dx: -32, dy: 0)
        refresh.frame = add.frame.offsetBy(dx: -32, dy: 0)
        refresh.onPress = { [weak owner] in
            owner?.store.agenda.refresh(pull: true)
            owner?.notice("正在刷新日历")
        }
        add.onPress = { [weak owner] in owner?.newAgendaEvent() }
        settings.frame = bell.frame
        close.onPress = { [weak owner] in owner?.show(.todos) }
        bell.onPress = { [weak owner] in
            guard let owner else { return }
            owner.store.agenda.alerts.toggle()
            owner.notice(owner.store.agenda.alerts ? "日程提前 5 分钟提醒" : "日程提醒已关闭")
        }
        settings.onPress = {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
                NSWorkspace.shared.open(url)
            }
        }
        [date, refresh, add, bell, settings, close].forEach(addSubview)
    }
    required init?(coder: NSCoder) { fatalError() }
    func update(_ agenda: Agenda) {
        date.stringValue = Self.day.string(from: Date()) + (agenda.entries.isEmpty ? "" : "   ·   \(agenda.entries.count) 项")
        settings.isHidden = agenda.state != .denied
        bell.isHidden = !settings.isHidden
        bell.isEnabled = agenda.state == .ready
        add.isHidden = agenda.state != .ready
        refresh.isHidden = add.isHidden
        bell.image = symbol(agenda.alerts ? "bell" : "bell.slash", 14, .quietInk)
        bell.toolTip = agenda.alerts ? "关闭提前 5 分钟提醒" : "开启提前 5 分钟提醒"
        bell.setAccessibilityLabel(bell.toolTip)
    }
}

final class AgendaRow: NSTableCellView {
    let join = JoinButton()
    let remove = ActionButton("从日历删除", "trash", 12, .quietInk)
    let confirm = AgendaEditor.Command("删除", destructive: true)
    let cancel = AgendaEditor.Command("取消")
    static let height: CGFloat = 48
    private let time = label("", 12, .quietInk)
    private let title = label("", 13, .mainInk, .medium)
    private let detail = label("", 11, .quietInk)
    private let bar = NSView()

    init(_ event: AgendaEntry, width: CGFloat, owner: Dashboard? = nil) {
        super.init(frame: CGRect(x: 0, y: 0, width: width, height: Self.height))
        let now = Date()
        let live = !event.allDay && event.start <= now && now < event.end
        let past = !event.allDay && now >= event.end
        bar.wantsLayer = true
        bar.layer?.cornerRadius = 1.5
        bar.layer?.backgroundColor = event.color ?? NSColor.quietInk.cgColor
        time.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        time.stringValue = event.time
        if live { time.textColor = .ink(0x9BDACE) }
        title.stringValue = event.title
        let next = !Calendar.current.isDate(event.start, inSameDayAs: event.end)
        let end = event.allDay ? "" : (next ? "次日 " : "") + AgendaEntry.clock.string(from: event.end) + " 结束"
        let location = event.location.isEmpty || (event.meeting != nil && event.location.contains("https://"))
            ? event.calendar : event.location
        let info = [live ? "进行中" : "", end, location]
        detail.stringValue = info.filter { !$0.isEmpty }.joined(separator: "  ·  ")
        if past { alphaValue = 0.54 }
        toolTip = [event.title, event.location, event.calendar].filter { !$0.isEmpty }.joined(separator: "\n")
        let link = past ? nil : event.meeting
        join.setLink(link)
        remove.isHidden = event.removal == nil || owner == nil
        confirm.isHidden = true
        cancel.isHidden = true
        [time, bar, title, detail, join, remove, confirm, cancel].forEach(addSubview)
        guard !remove.isHidden, let owner, let removal = event.removal else { return }
        let normal = detail.stringValue
        remove.setAccessibilityLabel("删除日程 " + event.title)
        remove.onPress = { [weak self] in
            guard let self else { return }
            self.remove.isHidden = true
            self.join.setLink(nil)
            self.confirm.isHidden = false
            self.cancel.isHidden = false
            self.detail.stringValue = removal.hasAttendees ? "删除本次可能通知参与者" : "从系统日历删除这一次？"
            self.needsLayout = true
        }
        cancel.onPress = { [weak self] in
            guard let self else { return }
            self.remove.isHidden = false
            self.join.setLink(link)
            self.confirm.isHidden = true
            self.cancel.isHidden = true
            self.detail.stringValue = normal
            self.needsLayout = true
        }
        confirm.onPress = { [weak self, weak owner] in
            guard let self, !self.confirm.isHidden, let owner, owner.page == .agenda else { return }
            self.confirm.isHidden = true
            self.cancel.isHidden = true
            self.detail.stringValue = "正在删除…"
            owner.store.agenda.remove(event) { [weak self, weak owner] result in
                guard let owner, owner.page == .agenda else { return }
                switch result {
                case .success: owner.notice("已从日历删除")
                case .failure(let error):
                    self?.cancel.onPress?()
                    owner.notice(error.rawValue)
                }
            }
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        time.frame = CGRect(x: 4, y: 15, width: 49, height: 18)
        bar.frame = CGRect(x: 56, y: 9, width: 3, height: 30)
        let right = bounds.width - 2
        remove.frame = CGRect(x: right-30, y: 9, width: 30, height: 30)
        // Keep the destructive action away from the original click position.
        cancel.frame = CGRect(x: right-46, y: 10, width: 46, height: 28)
        confirm.frame = cancel.frame.offsetBy(dx: -48, dy: 0)
        let trailing = remove.isHidden ? right : remove.frame.minX-3
        join.frame = CGRect(x: trailing-37, y: 10, width: 37, height: 28)
        let limit = !confirm.isHidden ? confirm.frame.minX : (join.isHidden ? trailing : join.frame.minX)
        let available = max(0, limit-76)
        title.frame = CGRect(x: 71, y: 24, width: available, height: 18)
        detail.frame = CGRect(x: 71, y: 7, width: available, height: 16)
    }
}
