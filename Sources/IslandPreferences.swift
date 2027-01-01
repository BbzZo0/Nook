import Foundation
import QuartzCore

enum ToolbarItem: String, Codable, CaseIterable {
    case tasks, shelf, chats
    var page: Page {
        switch self { case .tasks: return .todos; case .shelf: return .shelf; case .chats: return .codex }
    }
    var title: String {
        switch self { case .tasks: return "今日待办"; case .shelf: return "文件暂存"; case .chats: return "Codex 会话" }
    }
    var icon: String {
        switch self { case .tasks: return "checklist"; case .shelf: return "tray.full"; case .chats: return "terminal" }
    }
}

enum NoticeKind: String, Codable, CaseIterable {
    case focus, meeting, headset, image, download, system
    var title: String {
        switch self {
        case .focus: return "专注与休息"
        case .meeting: return "日程与会议"
        case .headset: return "蓝牙耳机"
        case .image: return "截图预览"
        case .download: return "下载与新文件"
        case .system: return "系统异常"
        }
    }
    var symbol: String {
        switch self {
        case .focus: return "timer"
        case .meeting: return "calendar"
        case .headset: return "headphones"
        case .image: return "photo"
        case .download: return "arrow.down.circle"
        case .system: return "waveform.path.ecg"
        }
    }
}
extension IslandNotice {
    var category: NoticeKind? {
        switch self {
        case .headphones, .disconnected: return .headset
        case .focusFinished, .breakFinished: return .focus
        case .agenda: return .meeting
        case .screenshot: return .image
        case .download: return .download
        case .system: return .system
        case .shareIssue: return nil
        }
    }
}

// Codex has a persistent unread indicator, independent of banner priority.
enum NoticeEvent: Equatable {
    case banner(NoticeKind), codex
    static let all = NoticeKind.allCases.map(Self.banner) + [.codex]
    var key: String {
        switch self { case .banner(let kind): return kind.rawValue; case .codex: return "codex" }
    }
    var title: String {
        switch self { case .banner(let kind): return kind.title; case .codex: return "Codex 完成" }
    }
    var symbol: String {
        switch self { case .banner(let kind): return kind.symbol; case .codex: return "terminal" }
    }
    var signature: String {
        switch self {
        case .banner(.focus): return "光晕"
        case .banner(.meeting): return "翻页"
        case .banner(.headset): return "描边"
        case .banner(.image): return "显影"
        case .banner(.download): return "落入"
        case .banner(.system): return "呼吸"
        case .codex: return "日出"
        }
    }
}

enum NoticeEffect: Int, Codable { case still, fade, signature }

struct IslandPreferences: Codable, Equatable {
    static let changed = Notification.Name("NookIslandPreferences")
    static let key = "islandPreferences.v1"
    var compact = 1
    var expanded = 0
    var corners = 1
    var tint = 2
    var speed = 1
    // Optional so previous preferences decode without resetting other choices.
    var ambientMotion: Bool?
    var menuClearance: Bool?
    var avoidsMenuBar: Bool { menuClearance != false }
    var breathes: Bool { tint > 0 && ambientMotion != false }
    var order = ToolbarItem.allCases
    var hidden = Set<ToolbarItem>()
    var priorities: [NoticeKind:Int] = [:]
    var noticeEffects: [String:NoticeEffect]?
    func effect(for event: NoticeEvent) -> NoticeEffect { noticeEffects?[event.key] ?? .signature }
    func effect(for category: NoticeKind?) -> NoticeEffect {
        category.map { effect(for: .banner($0)) } ?? .fade
    }
    mutating func setEffect(_ effect: NoticeEffect, for event: NoticeEvent) {
        var values = noticeEffects ?? [:]
        values[event.key] = effect == .signature ? nil : effect
        noticeEffects = values.isEmpty ? nil : values
    }
    var visible: [ToolbarItem] { order.filter { !hidden.contains($0) } }
    // Keep the same side margins around the hardware cutout at every width.
    var compactSide: CGFloat { [38, 44, 56][compact] }
    func compactWidth(cutout: CGFloat) -> CGFloat {
        (cutout > 0 ? cutout : 68) + 2 * compactSide
    }
    var width: CGFloat { [392,424,456][expanded] }
    var radius: CGFloat { [22,36,48][corners] }
    var smallRadius: CGFloat { [7,12,15][corners] }
    var saturation: CGFloat { [0,0.55,1,1.55][tint] }
    var timing: Double { [0.72,1,1.38][speed] }
    // Keep the settings preview and the actual window on the same clock.
    var openingDuration: CFTimeInterval { 0.40 * timing }
    var closingDuration: CFTimeInterval { 0.36 * timing }
    var pageDuration: CFTimeInterval { 0.26 * timing }
    static let pageCurve = CAMediaTimingFunction(controlPoints: 0.26, 0.36, 0.27, 1)
    static let openingCurve = CAMediaTimingFunction(controlPoints: 0.30, 0.06, 0.24, 1)
    static let closingCurve = CAMediaTimingFunction(controlPoints: 0.32, 0.05, 0.27, 1)
    func priority(_ category: NoticeKind) -> Int { priorities[category] ?? 1 }

    static func read(_ defaults: UserDefaults?) -> Self {
        guard let data = defaults?.data(forKey: key), let p = try? JSONDecoder().decode(Self.self, from: data),
              [p.compact,p.expanded,p.corners,p.speed].allSatisfy({ (0...2).contains($0) }),
              (0...3).contains(p.tint), p.order.count == ToolbarItem.allCases.count,
              Set(p.order) == Set(ToolbarItem.allCases), !p.visible.isEmpty,
              p.priorities.values.allSatisfy({ (0...2).contains($0) }) else { return Self() }
        return p
    }
}
