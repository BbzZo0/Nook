import Foundation

/// Pass only values between the EventKit queue and the island.
struct AgendaTarget: Equatable {
    let id: String
    let name: String
    let account: String
    let isDefault: Bool
    var label: String { account.isEmpty ? name : "\(name)  ·  \(account)" }
}

enum AgendaError: String, Error {
    case title = "请填写日程标题"
    case dates = "请检查开始和结束时间"
    case calendar = "请选择可写的日历"
    case access = "请在系统设置中允许访问日历"
    case failed = "保存失败，请检查日历后重试"
    case changed = "日程已变更，请重新确认"
    case readOnly = "此日历不允许删除"
    case removeFailed = "删除失败，请检查日历后重试"
    case removing = "正在删除日程"
}

struct NewEvent {
    let title: String
    let location: String
    let target: String
    let start: Date
    let end: Date
    let allDay: Bool

    /// A clock earlier than the start means the next day, as shown in the editor.
    static func minutes(_ value: Date, in calendar: Calendar = .current) -> Int {
        calendar.component(.hour, from: value)*60 + calendar.component(.minute, from: value)
    }

    init(title: String, location: String, target: String?, day: Date, from: Date, to: Date,
         allDay: Bool, calendar: Calendar = .current) throws {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw AgendaError.title }
        guard let target, !target.isEmpty else { throw AgendaError.calendar }
        self.title = clean
        self.location = location.trimmingCharacters(in: .whitespacesAndNewlines)
        self.target = target
        self.allDay = allDay
        guard let interval = calendar.dateInterval(of: .day, for: day) else { throw AgendaError.dates }
        if allDay {
            start = interval.start
            end = interval.end
            return
        }
        let a = Self.minutes(from, in: calendar), b = Self.minutes(to, in: calendar)
        func combine(_ minutes: Int, _ date: Date) throws -> Date {
            guard let result = calendar.date(bySettingHour: minutes/60, minute: minutes%60, second: 0,
                                             of: date, matchingPolicy: .strict),
                  calendar.isDate(result, inSameDayAs: date) else { throw AgendaError.dates }
            return result
        }
        start = try combine(a, interval.start)
        end = try combine(b, b < a ? interval.end : interval.start)
        guard end > start else { throw AgendaError.dates }
    }
}
