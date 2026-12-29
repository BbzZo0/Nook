import AppKit

/// A temporary form on the agenda page. Nothing is written until Save.
final class AgendaEditor: Canvas, NSTextFieldDelegate {
    final class Field: NSTextField {
        override var needsPanelToBecomeKey: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    final class Command: ActionButton {
        private let caption: String
        private let primary: Bool
        private let destructive: Bool
        init(_ caption: String, primary: Bool = false, destructive: Bool = false) {
            self.caption = caption
            self.primary = primary
            self.destructive = destructive
            super.init(caption)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func draw(_ dirtyRect: NSRect) {
            if primary {
                NSColor.ink(0xFFFFFF, isHighlighted ? 0.70 : 0.91).setFill()
                NSBezierPath(roundedRect: bounds, xRadius: bounds.midY, yRadius: bounds.midY).fill()
            }
            super.draw(dirtyRect)
            let word = NSAttributedString(string: caption, attributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: .medium),
                .foregroundColor: destructive ? NSColor.ink(0xFF807A) : (primary ? NSColor.black : NSColor.quietInk)
            ])
            word.draw(at: CGPoint(x: round(bounds.midX-word.size().width/2), y: round(bounds.midY-word.size().height/2)))
        }
    }

    private weak var owner: Dashboard?
    private let heading = label("新建日程", 14, .mainInk, .medium)
    let save = Command("保存", primary: true)
    let cancel = Command("取消")
    let title = Field()
    let place = Field()
    let day = NSDatePicker()
    let start = NSDatePicker()
    let end = NSDatePicker()
    let allDay = ActionButton("全天")
    private let whole = label("全天", 12, .quietInk)
    private let from = label("开始", 12, .quietInk)
    private let to = label("结束", 12, .quietInk)
    private let destination = ActionButton("选择日历")
    private let calendarName = label("", 12, .mainInk)
    private let calendarIcon = NSImageView()
    private let chevron = NSImageView()
    private var targets = [AgendaTarget]()
    private(set) var targetID: String?
    private(set) var saving = false
    private(set) var choosing = false
    private var adjustedEnd = false
    private var isAllDay = false
    private var schedule: [NSView] { [from, start, to, end] }
    private var bottom: CGFloat { isAllDay ? 157 : 193 }
    var bodyHeight: CGFloat { frame.maxY + 18 }

    init(owner: Dashboard, now: Date = Date()) {
        self.owner = owner
        let w = owner.bounds.width - 40
        super.init(frame: CGRect(x: 20, y: 122, width: w, height: 229))
        func put(_ view: NSView, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) {
            view.frame = CGRect(x: x, y: y, width: width, height: height)
            addSubview(view)
        }
        put(heading, 4, 7, w - 120, 20)
        put(cancel, w - 105, 2, 47, 28)
        put(save, w - 52, 2, 52, 28)
        save.toolTip = "保存到日历  ⌘↩"
        cancel.onPress = { [weak self] in self?.discard() }
        save.onPress = { [weak self] in self?.submit() }

        for (field, hint, y) in [(title, "日程标题", 48), (place, "地点（选填）", 82)] {
            field.isBordered = false
            field.isBezeled = false
            field.focusRingType = .none
            field.drawsBackground = false
            field.font = .systemFont(ofSize: field === title ? 14 : 13, weight: field === title ? .medium : .regular)
            field.textColor = .mainInk
            field.usesSingleLineMode = true
            field.cell?.isScrollable = true
            field.placeholderAttributedString = NSAttributedString(string: hint, attributes: [.foregroundColor: NSColor.quietInk])
            field.setAccessibilityLabel(hint)
            field.delegate = self
            field.unregisterDraggedTypes()
            put(field, 12, CGFloat(y), w-24, 20)
        }
        let cal = Calendar.current
        let minute = NewEvent.minutes(now)
        let suggested = min(1439, minute >= 1410 ? minute+1 : (minute/30+1)*30)
        let next = cal.date(bySettingHour: suggested/60, minute: suggested%60, second: 0, of: now) ?? now
        for (picker, name) in [(day, "日期"), (start, "开始时间"), (end, "结束时间")] {
            picker.datePickerStyle = .textFieldAndStepper
            picker.datePickerElements = picker === day ? .yearMonthDay : .hourMinute
            picker.locale = Locale(identifier: "zh_CN")
            picker.calendar = cal
            picker.dateValue = picker === day ? now : (picker === start ? next : next.addingTimeInterval(3600))
            picker.isBordered = false
            picker.isBezeled = false
            picker.drawsBackground = false
            picker.focusRingType = .none
            picker.textColor = .mainInk
            picker.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
            picker.setAccessibilityLabel(name)
            picker.target = self
            picker.action = #selector(changeTime(_:))
        }
        put(day, 10, 125, 144, 24)
        put(whole, w-65, 128, 32, 18)
        put(allDay, w-36, 121, 30, 30)
        allDay.onPress = { [weak self] in
            guard let self, !self.saving else { return }
            self.isAllDay.toggle()
            self.updateTimes()
            self.owner?.reload()
        }
        put(from, 13, 164, 38, 18)
        put(start, 52, 161, 102, 24)
        put(to, w/2+13, 164, 60, 18)
        put(end, w-100, 161, 92, 24)
        calendarName.lineBreakMode = .byTruncatingMiddle
        calendarIcon.image = symbol("calendar", 13, .quietInk)
        chevron.image = symbol("chevron.up.chevron.down", 10, .quietInk)
        put(calendarIcon, 10, 0, 20, 18)
        put(calendarName, 38, 0, w-79, 18)
        put(chevron, w-28, 0, 16, 18)
        put(destination, 3, 0, w-6, 30)
        destination.onPress = { [weak self] in self?.chooseCalendar() }
        title.nextKeyView = place
        place.nextKeyView = day
        day.nextKeyView = start
        start.nextKeyView = end
        end.nextKeyView = title
        updateTimes()
        updateCalendars(owner.store.agenda.targets, initial: true)
    }
    required init?(coder: NSCoder) { fatalError() }

    func focusTitle() {
        window?.makeKey()
        window?.makeFirstResponder(title)
    }

    @objc private func changeTime(_ picker: NSDatePicker) {
        if picker === end { adjustedEnd = true }
        if picker === start && !adjustedEnd { end.dateValue = start.dateValue.addingTimeInterval(3600) }
        updateTimes()
    }

    private func updateTimes() {
        for view in schedule { view.isHidden = isAllDay }
        day.nextKeyView = isAllDay ? title : start
        allDay.setAccessibilitySelected(isAllDay)
        allDay.image = symbol(isAllDay ? "checkmark.circle" : "circle", 15, isAllDay ? .mainInk : .quietInk)
        to.stringValue = NewEvent.minutes(end.dateValue) < NewEvent.minutes(start.dateValue) ? "次日结束" : "结束"
        for view in [calendarIcon, calendarName, chevron] { view.frame.origin.y = bottom + 9 }
        destination.frame.origin.y = bottom + 3
        frame.size.height = bottom + 36
        needsDisplay = true
    }

    func updateCalendars(_ choices: [AgendaTarget], initial: Bool = false) {
        guard initial || choices != targets else { return }
        targets = choices
        let preferred = choices.first(where: \.isDefault) ?? (choices.count == 1 ? choices.first : nil)
        if initial { targetID = preferred?.id }
        if !choices.contains(where: { $0.id == targetID }) { targetID = nil }
        updateSelection()
    }

    private func updateSelection() {
        let name = targets.first { $0.id == targetID }?.label
        calendarName.stringValue = name ?? (targets.isEmpty ? "请先在系统日历中添加可写日历" : "请选择日历")
        destination.toolTip = calendarName.stringValue
        destination.setAccessibilityValue(calendarName.stringValue)
        destination.isEnabled = !targets.isEmpty && !saving
        chevron.isHidden = targets.isEmpty
    }

    private func chooseCalendar() {
        guard !saving, !targets.isEmpty else { return }
        let menu = NSMenu()
        for target in targets {
            let item = menu.addItem(withTitle: target.label, action: #selector(selectCalendar(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = target.id
            item.state = target.id == targetID ? .on : .off
        }
        choosing = true
        menu.popUp(positioning: nil, at: CGPoint(x: 6, y: bottom+34), in: self)
        choosing = false
        owner?.island?.checkLeave()
    }
    @objc func selectCalendar(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String, targets.contains(where: { $0.id == id }) else { return }
        targetID = id
        updateSelection()
    }

    func discard() {
        guard !saving else { return }
        owner?.finishAgendaEditor()
    }

    private func setSaving(_ value: Bool) {
        saving = value
        for control: NSControl in [title, place, day, start, end, allDay, cancel, save] { control.isEnabled = !value }
        updateSelection()
        save.alphaValue = value ? 0.48 : 1
        heading.stringValue = value ? "正在保存…" : "新建日程"
    }

    func submit() {
        guard !saving, let owner, owner.editingAgenda else { return }
        guard window?.makeFirstResponder(nil) != false else { return }
        updateTimes()
        let draft: NewEvent
        do {
            draft = try NewEvent(title: title.stringValue, location: place.stringValue, target: targetID,
                                 day: day.dateValue, from: start.dateValue, to: end.dateValue, allDay: isAllDay)
        } catch {
            owner.notice((error as? AgendaError ?? .failed).rawValue)
            if error as? AgendaError == .title { focusTitle() }
            return
        }
        setSaving(true)
        owner.store.agenda.add(draft) { [weak self] result in
            guard let self, let owner = self.owner, owner.agendaEditor === self else { return }
            self.setSaving(false)
            switch result {
            case .success(let id):
                let today = Calendar.current.isDateInToday(draft.start)
                owner.finishAgendaEditor(saved: today ? id : nil)
                let date = draft.start.formatted(.dateTime.year().month().day().locale(Locale(identifier: "zh_CN")))
                owner.notice(today ? "已添加到日历" : "已添加到日历 · " + date)
            case .failure(let error):
                owner.notice(error.rawValue)
            }
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.cancelOperation(_:)) { discard(); return true }
        if selector == #selector(NSResponder.insertNewline(_:)) {
            window?.makeFirstResponder(control === title ? place : day)
            return true
        }
        return false
    }

    override func draw(_ dirtyRect: NSRect) {
        EntryBox.drawPane(in: CGRect(x: 0, y: 40, width: bounds.width, height: 69))
        EntryBox.drawPane(in: CGRect(x: 0, y: 118, width: bounds.width, height: bounds.height-118))
        NSColor.ink(0xFFFFFF, 0.09).setFill()
        for y in [74, bottom-1] { CGRect(x: 13, y: y, width: bounds.width-26, height: 0.75).fill() }
        if !isAllDay {
            CGRect(x: 13, y: 154, width: bounds.width-26, height: 0.75).fill()
            CGRect(x: bounds.midX, y: 164, width: 0.75, height: 17).fill()
        }
    }
}
