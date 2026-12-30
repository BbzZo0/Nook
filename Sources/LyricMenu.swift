import AppKit
import UniformTypeIdentifiers

extension Dashboard {
    func toggleLyrics() {
        let library = store.lyrics
        guard lyric.isHidden else { library.enabled = false; return }
        if FileManager.default.fileExists(atPath: library.file(media.track).path) {
            library.enabled = true
        } else if let player = LyricPlayer(bundle: media.sourceID) {
            if library.allows(player) { library.enabled = true }
            else { island?.allowLyrics(player) }
        } else {
            island?.chooseLyrics(media.track)
        }
    }
}

protocol LyricDialogHost: AnyObject {
    var media: Media { get }
    var store: Store { get }
    func withLyricPanel(_ action: () -> NSApplication.ModalResponse) -> NSApplication.ModalResponse
    func showLyricResult(_ message: String)
}

extension Island: LyricDialogHost {
    func showLyricResult(_ message: String) {
        if expanded { dashboard?.notice(message) }
    }
}

extension LyricDialogHost {
    func allowLyrics(_ player: LyricPlayer, fallback: Bool = false) {
        let alert = NSAlert()
        alert.messageText = fallback ? "允许 Apple Music 使用 LRCLIB 补充歌词？" : "开启\(player.name)自动歌词？"
        let detail = fallback ? "仅在本机没有同步歌词时向 lrclib.net 发送当前曲名和歌手，时长只在本机比对。" : player.notice
        alert.informativeText = detail + "仅在展开且没有已导入的 LRC 时使用。可在「… → 设置 → 歌词 → 歌词来源」关闭。"
        alert.addButton(withTitle: "开启")
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "导入本地 LRC…")
        alert.window.level = .popUpMenu
        let song = media.track
        let choice = withLyricPanel { alert.runModal() }
        if choice == .alertFirstButtonReturn {
            if fallback { store.lyrics.appleFallback = true }
            else { store.lyrics.allow(player, true) }
        }
        if choice == .alertThirdButtonReturn && song != Track() { chooseLyrics(song) }
    }

    func chooseLyrics(_ song: Track) {
        let panel = NSOpenPanel()
        panel.title = "为「\(song.title)」选择本地歌词"
        panel.allowedContentTypes = [UTType(filenameExtension: "lrc") ?? .plainText]
        panel.level = .popUpMenu
        NSApp.activate()
        if withLyricPanel({ panel.runModal() }) == .OK, let url = panel.url { setLyrics(song, url) }
    }

    func setLyrics(_ song: Track, _ source: URL?) {
        store.lyrics.replace(song, with: source) { [weak self] error in
            if let error {
                let alert = NSAlert()
                alert.messageText = error
                alert.window.level = .popUpMenu
                alert.runModal()
            } else {
                self?.showLyricResult(source == nil ? "已移除歌词" : "已导入歌词")
            }
        }
    }
}

/// Only instantiated for a track with timed lyrics.
final class LyricTimingView: Canvas {
    private weak var library: LyricLibrary?
    private let song: Track
    private let value = label("", 12, .quietInk)
    private let reset = NSButton(title: "还原", target: nil, action: nil)
    init(library: LyricLibrary, song: Track) {
        self.library = library
        self.song = song
        super.init(frame: NSRect(x: 0, y: 0, width: 232, height: 62))
        value.alignment = .center
        value.frame = NSRect(x: 0, y: 5, width: 232, height: 18)
        addSubview(value)
        let later = NSButton(title: "延后 0.2 秒", target: self, action: #selector(laterLyrics))
        let earlier = NSButton(title: "提前 0.2 秒", target: self, action: #selector(earlierLyrics))
        reset.target = self
        reset.action = #selector(resetLyrics)
        for (index, button) in [later, reset, earlier].enumerated() {
            button.bezelStyle = .rounded
            button.controlSize = .small
            button.frame = CGRect(x: [9, 92, 143][index], y: 26, width: index == 1 ? 48 : 80, height: 26)
            addSubview(button)
        }
        update()
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc func laterLyrics() { change(-2) }
    @objc func earlierLyrics() { change(2) }
    @objc func resetLyrics() { change(0) }
    private func change(_ delta: Int) {
        guard let library else { return }
        library.adjust(delta == 0 ? 0 : library.tenths + delta, for: song)
        update()
    }
    private func update() {
        guard let n = library?.tenths else { return }
        let timing = n == 0 ? "已同步" : (n > 0 ? "提前 " : "延后 ") + String(format: "%.1f 秒", Double(abs(n))/10)
        value.stringValue = "本曲歌词 · " + timing
        reset.isEnabled = n != 0
    }
}
