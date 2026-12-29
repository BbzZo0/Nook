import Foundation

/// Each source has its own consent and a fixed destination. Unknown apps stay local.
enum LyricPlayer: String, CaseIterable {
    case netEase, qq, kugou, apple, spotify, browser

    init?(bundle: String?) {
        switch bundle?.lowercased() {
        case "com.netease.163music": self = .netEase
        case "com.tencent.qqmusicmac", "com.tencent.qqmusic": self = .qq
        case "com.kugou.mac.music", "com.kugou.kugoumusic", "com.kugou.kugoumusicmac": self = .kugou
        case "com.apple.music": self = .apple
        case "com.spotify.client": self = .spotify
        case "com.apple.safari", "com.google.chrome", "com.microsoft.edgemac",
             "org.mozilla.firefox", "company.thebrowser.browser", "com.brave.browser": self = .browser
        default: return nil
        }
    }

    var name: String {
        switch self {
        case .netEase: return "网易云音乐"
        case .qq: return "QQ 音乐"
        case .kugou: return "酷狗音乐"
        case .apple: return "Apple Music · 本机"
        case .spotify: return "Spotify · LRCLIB"
        case .browser: return "浏览器 · LRCLIB"
        }
    }

    var notice: String {
        switch self {
        case .netEase:
            return "在本机匹配当前歌曲，只向网易云发送歌曲编号以获取文字歌词。不上传歌名、歌手或播放记录。"
        case .qq, .kugou:
            return "仅向\(name)发送当前曲名和歌手，按返回的编号请求文字歌词。时长只在本机比对。"
        case .apple:
            return "允许 Nook 通过系统「自动化」读取“音乐”中当前曲目的名称、歌手、时长和歌词。仅显示带时间标签的歌词，不联网。"
        case .spotify:
            return "使用独立歌词库 LRCLIB。会向 lrclib.net 发送 Spotify 当前歌曲的曲名和歌手，时长只在本机比对。"
        case .browser:
            return "会向独立歌词库 lrclib.net 发送浏览器上报的媒体标题和作者，可能包括视频和隐私窗口的内容。时长只在本机比对。"
        }
    }
}

struct LyricSong: Equatable {
    let player: LyricPlayer
    let title: String
    let artist: String
    let duration: Double
    var appleFallback = false

    init?(track: Track, source: String?, duration: Double) {
        guard let player = LyricPlayer(bundle: source), duration.isFinite, duration > 0 else { return nil }
        for field in [track.title, track.subtitle] {
            guard field.utf8.count <= 512, !field.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !field.contains("://"), !field.hasPrefix("/"), !field.hasPrefix("~/"),
                  field.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        }
        self.player = player
        title = track.title
        artist = track.subtitle
        self.duration = duration
    }

    private func normalize(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
    }

    func matches(title name: String, artist singer: String, seconds: Double? = nil) -> Bool {
        func artists(_ input: String) -> [String] {
            normalize(input).replacingOccurrences(of: " feat. ", with: "/")
                .components(separatedBy: CharacterSet(charactersIn: "/、,&，"))
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.sorted()
        }
        if let seconds, !(abs(seconds - duration) <= 2) { return false }
        return normalize(name) == normalize(title) && artists(singer) == artists(artist)
    }
}

enum LyricSourceResult {
    case ready(LyricSheet)
    case unmatched, instrumental, unavailable, offline, permissionDenied
}
