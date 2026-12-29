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

extension Island {
    func allowLyrics(_ player: LyricPlayer, fallback: Bool = false) {
        let alert = NSAlert()
        alert.messageText = fallback ? "允许 Apple Music 使用 LRCLIB 补充歌词？" : "开启\(player.name)自动歌词？"
        let detail = fallback ? "仅在本机没有同步歌词时向 lrclib.net 发送当前曲名和歌手，时长只在本机比对。" : player.notice
        alert.informativeText = detail + "仅在展开且没有已导入的 LRC 时使用。可在「… → 实时歌词 → 歌词来源」关闭。"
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

    func lyricMenu() -> NSMenu {
        let menu = NSMenu()
        let toggle = ShelfAction("显示实时歌词", icon: "text.quote") { [weak self] in self?.store.lyrics.enabled.toggle() }
        toggle.state = store.lyrics.enabled ? .on : .off
        menu.addItem(toggle)
        let library = store.lyrics
        let bilingual = ShelfAction("显示双语歌词", icon: "captions.bubble") { [weak library] in
            library?.bilingual.toggle()
        }
        bilingual.state = library.bilingual ? .on : .off
        menu.addItem(bilingual)
        let sources = NSMenu()
        for player in LyricPlayer.allCases {
            let item = ShelfAction(player.name, icon: player == .browser ? "globe" : "music.note") { [weak self] in
                guard let self else { return }
                if store.lyrics.allows(player) { store.lyrics.allow(player, false) }
                else { allowLyrics(player) }
            }
            item.state = library.allows(player) ? .on : .off
            sources.addItem(item)
            if player == .apple && library.allows(.apple) {
                let extra = ShelfAction("本机缺词时使用 LRCLIB", icon: "text.badge.plus") { [weak self] in
                    guard let self else { return }
                    if store.lyrics.appleFallback { store.lyrics.appleFallback = false }
                    else { allowLyrics(.apple, fallback: true) }
                }
                extra.indentationLevel = 1
                extra.state = library.appleFallback ? .on : .off
                sources.addItem(extra)
            }
        }
        menu.setSubmenu(sources, for: menu.addItem(withTitle: "歌词来源", action: nil, keyEquivalent: ""))
        let song = media.track
        if dashboard?.lyric.hasSheet == true, library.enabled {
            menu.addItem(.separator())
            let timing = NSMenuItem()
            timing.view = LyricTimingView(library: library, song: song)
            menu.addItem(timing)
        }
        menu.addItem(.separator())

        guard song != Track() else {
            menu.addItem(withTitle: "播放歌曲后可导入 LRC", action: nil, keyEquivalent: "")
            return menu
        }
        let exists = FileManager.default.fileExists(atPath: store.lyrics.file(song).path)
        menu.addItem(ShelfAction(exists ? "替换当前歌曲的 LRC…" : "导入当前歌曲的 LRC…", icon: "doc.badge.plus") { [weak self] in
            self?.chooseLyrics(song)
        })
        if exists {
            menu.addItem(ShelfAction("移除当前歌词副本", icon: "trash") { [weak self] in self?.setLyrics(song, nil) })
        }
        return menu
    }

    func setLyrics(_ song: Track, _ source: URL?) {
        store.lyrics.replace(song, with: source) { [weak self] error in
            if let error {
                let alert = NSAlert()
                alert.messageText = error
                alert.window.level = .popUpMenu
                alert.runModal()
            } else if self?.expanded == true {
                self?.dashboard?.notice(source == nil ? "已移除歌词" : "已导入歌词")
            }
        }
    }
}

/// Keep the menu open for repeated adjustments. Allocated only on demand.
final class LyricTimingView: Canvas {
    private weak var library: LyricLibrary?
    private let song: Track
    private let value = label("", 12, .secondaryLabelColor)
    private let reset = NSButton(title: "还原", target: nil, action: nil)
    init(library: LyricLibrary, song: Track) {
        self.library = library
        self.song = song
        super.init(frame: NSRect(x: 0, y: 0, width: 232, height: 62))
        value.frame = NSRect(x: 16, y: 4, width: 204, height: 18)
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
