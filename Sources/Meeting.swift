import AppKit

/// Only keep the invitation URL. Event notes stay on the EventKit queue.
enum Meeting {
    private static let links = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    static func invitation(url: URL?, location: String?, notes: String?) -> URL? {
        if let url, supported(url) { return url }
        for text in [location, notes].compactMap({ $0 }) where text.localizedCaseInsensitiveContains("https://") {
            let range = NSRange(text.startIndex..., in: text)
            var match: URL?
            links?.enumerateMatches(in: text, range: range) { item, _, stop in
                if let link = item?.url, supported(link) { match = link; stop.pointee = true }
            }
            if let match { return match }
        }
        return nil
    }

    static func supported(_ link: URL) -> Bool {
        guard let parts = URLComponents(url: link, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "https", parts.user == nil, parts.password == nil,
              parts.port == nil || parts.port == 443, let host = parts.host?.lowercased() else { return false }
        let path = parts.path.lowercased()
        func matches(_ domain: String, _ paths: [String]) -> Bool {
            (host == domain || host.hasSuffix("." + domain)) &&
            paths.contains { path.hasPrefix($0) && path.count > $0.count }
        }
        return matches("zoom.us", ["/j/", "/my/", "/s/", "/w/", "/wc/"]) ||
            matches("zoom.com", ["/j/", "/my/", "/wc/"]) ||
            matches("zoom.com.cn", ["/j/", "/my/"]) ||
            matches("meet.google.com", ["/"]) ||
            matches("teams.microsoft.com", ["/l/meetup-join/", "/meet/"]) ||
            matches("teams.live.com", ["/meet/", "/l/meetup-join/"]) ||
            matches("meeting.tencent.com", ["/dm/", "/d/", "/s/", "/join/"]) ||
            matches("voovmeeting.com", ["/dm/", "/d/", "/s/"]) ||
            matches("feishu.cn", ["/j/", "/vc/"]) || matches("larksuite.com", ["/j/", "/vc/"]) ||
            matches("meeting.dingtalk.com", ["/"]) || matches("webex.com", ["/meet/", "/join/"]) ||
            ((host == "webex.com" || host.hasSuffix(".webex.com")) && path.contains("/j.php") && parts.query != nil) ||
            (host == "facetime.apple.com" && path == "/join" && parts.query != nil) || matches("meet.jit.si", ["/"])
    }

    @discardableResult
    static func open(_ link: URL, using launch: (URL) -> Bool = NSWorkspace.shared.open) -> Bool {
        supported(link) && launch(link)
    }
}

final class JoinButton: ActionButton {
    private(set) var link: URL?
    init() {
        super.init("加入会议", "video.fill", 13)
        isHidden = true
        onPress = { [weak self] in
            guard let url = self?.link else { return }
            if !Meeting.open(url) { NSSound.beep() }
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    func setLink(_ url: URL?) {
        link = url
        isHidden = url == nil
        toolTip = url?.host.map { "加入会议 · " + $0 }
        setAccessibilityLabel(toolTip)
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds, xRadius: bounds.midY, yRadius: bounds.midY)
        NSGradient(colors: [.ink(0xFFFFFF,0.17), .ink(0xFFFFFF,0.071)])?.draw(in: path, angle: 90)
        super.draw(dirtyRect)
    }
}
