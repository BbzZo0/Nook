import AppKit

struct SavedSong: Codable, Equatable {
    let title: String
    let artist: String
    let source: String
    var label: String { artist.isEmpty ? title : "\(title) · \(artist)" }

    init?(_ track: Track, source: String?) {
        let title = track.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard track != Track(), !title.isEmpty, title.utf8.count <= 768, track.subtitle.utf8.count <= 768 else { return nil }
        self.title = title
        artist = track.subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
        self.source = source ?? ""
    }
}

/// No playback history, artwork or credentials. Read only on an explicit action.
final class SongLibrary {
    let file: URL
    var busy = false
    init(file: URL) { self.file = file }
    func read() throws -> [SavedSong] {
        do {
            return try JSONDecoder().decode([SavedSong].self, from: Data(contentsOf: file, options: .mappedIfSafe))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile { return [] }
    }

    func set(_ song: SavedSong, saved: Bool) throws {
        var songs = try read()
        guard songs.contains(song) != saved else { return }
        if saved { songs.insert(song, at: 0) } else { songs.removeAll { $0 == song } }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(songs).write(to: file, options: .atomic)
    }
}

enum PlayerFavorite {
    enum Result: Equatable { case confirmed, denied, unavailable, changed, uncertain }
    static func state(_ name: String) -> Bool? {
        switch name.lowercased() {
        case "喜欢", "喜欢歌曲", "喜欢这首歌", "like", "like song", "love": return false
        case "取消喜欢", "取消喜欢歌曲", "取消喜欢这首歌", "unlike", "unlike song", "unlove": return true
        default: return nil
        }
    }

    // Target only the running player's Controls menu. Never post a global keystroke.
    static func netEase(pid: pid_t, desired: Bool, valid: () -> Bool) -> Result {
        guard AXIsProcessTrusted() else { return .denied }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.45)
        func read(_ item: AXUIElement, _ key: String) -> CFTypeRef? {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(item, key as CFString, &value) == .success else { return nil }
            return value
        }
        func children(_ item: AXUIElement) -> [AXUIElement] { read(item, "AXChildren") as? [AXUIElement] ?? [] }
        func title(_ item: AXUIElement) -> String { read(item, "AXTitle") as? String ?? "" }
        guard let bar = read(app, "AXMenuBar"), CFGetTypeID(bar) == AXUIElementGetTypeID(),
              let controls = children(bar as! AXUIElement).first(where: { ["控制","Controls","Playback"].contains(title($0)) }),
              let menu = children(controls).first else { return .unavailable }
        func likeItem() -> AXUIElement? { children(menu).first { state(title($0)) != nil } }
        guard let item = likeItem(), let current = state(title(item)), read(item, "AXEnabled") as? Bool == true else { return .unavailable }
        guard valid() else { return .changed }
        if current == desired { return .confirmed }
        guard state(title(item)) == current, valid() else { return .changed }
        guard AXUIElementPerformAction(item, kAXPressAction as CFString) == .success else { return .uncertain }
        for delay in [0.12, 0.28, 0.5] {
            Thread.sleep(forTimeInterval: delay)
            guard valid() else { return .changed }
            if let updated = likeItem(), state(title(updated)) == desired { return .confirmed }
        }
        return .uncertain
    }
}

// The standalone settings window remains usable after the island collapses.
protocol FavoriteHost: AnyObject {
    var media: Media { get }
    var store: Store { get }
    var canShowFavorites: Bool { get }
    func presentFavoriteMenu(_ menu: NSMenu)
    func showFavoriteResult(_ message: String, heart: Bool)
}

extension Dashboard: FavoriteHost {
    var canShowFavorites: Bool { island?.expanded == true && island?.menuActive == false }
    func presentFavoriteMenu(_ menu: NSMenu) {
        island?.showAnchoredMenu(menu, anchor: cover.image == nil ? more : cover)
    }
    func showFavoriteResult(_ message: String, heart: Bool) {
        if !showingNotice && !progress.isScrubbing { notice(message) }
        if heart { cover.showHeart() }
    }
}

extension FavoriteHost {
    var favoriteSong: SavedSong? { media.hasSongTitle ? SavedSong(media.track, source: media.sourceID) : nil }
    private var nativeFavoriteName: String? {
        switch LyricPlayer(bundle: media.sourceID) {
        case .netEase: return "网易云音乐"
        case .apple: return "Apple Music"
        default: return nil
        }
    }

    func favoriteCurrent(saved: Bool = true) {
        guard let song = favoriteSong, !store.favorites.busy else { return }
        guard let name = nativeFavoriteName else { saveLocal(song, saved: saved); return }
        let revision = media.itemRevision
        guard let app = media.runningPlayer(), app.bundleIdentifier == media.sourceID else {
            offerLocal(song, name: name, reason: .unavailable, saved: saved)
            return
        }
        let pid = app.processIdentifier
        let apple = LyricSong(track: media.track, source: media.sourceID, duration: media.time.duration)
        let library = store.favorites
        library.busy = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let valid = { [weak self] in
                DispatchQueue.main.sync {
                    self?.media.itemRevision == revision && self?.favoriteSong == song &&
                    self?.media.runningPlayer()?.processIdentifier == pid
                }
            }
            let result: PlayerFavorite.Result
            if song.source == LyricSong.netEaseBundleID {
                result = PlayerFavorite.netEase(pid: pid, desired: saved, valid: valid)
            } else if let apple, apple.player == .apple, valid() {
                result = AppleMusicLyrics.favorite(apple, pid: pid, desired: saved, valid: valid)
            } else { result = .unavailable }
            DispatchQueue.main.async { [weak self] in
                library.busy = false
                guard let self, media.itemRevision == revision, favoriteSong == song, canShowFavorites else { return }
                if result == .confirmed { favoriteFeedback(name, saved: saved) }
                else if result != .changed { offerLocal(song, name: name, reason: result, saved: saved) }
            }
        }
    }

    private func offerLocal(_ song: SavedSong, name: String, reason: PlayerFavorite.Result, saved: Bool) {
        guard canShowFavorites else { return }
        let menu = NSMenu()
        let access = name == "网易云音乐" ? "辅助功能" : "自动化"
        let message = reason == .denied ? "\(name) 需要「\(access)」权限" :
            (reason == .uncertain ? "请在\(name)中确认结果" : "当前无法操作\(name)")
        menu.addItem(.sectionHeader(title: message))
        if saved {
            menu.addItem(ShelfAction("仅收藏到 Nook 本机", icon: "heart") { [weak self] in self?.saveLocal(song, saved: true) })
        }
        if reason == .denied {
            menu.addItem(ShelfAction("打开\(access)设置…", icon: "lock.shield") {
                let pane = name == "网易云音乐" ? "Accessibility" : "Automation"
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + pane) {
                    NSWorkspace.shared.open(url)
                }
            })
        }
        menu.addItem(ShelfAction("取消", icon: "xmark") {})
        presentFavoriteMenu(menu)
    }

    private func favoriteFeedback(_ source: String, saved: Bool) {
        showFavoriteResult((saved ? "已喜欢 · " : "已取消喜欢 · ") + source, heart: saved)
    }

    private func saveLocal(_ song: SavedSong, saved: Bool) {
        do {
            try store.favorites.set(song, saved: saved)
            if favoriteSong == song { favoriteFeedback("Nook 本机", saved: saved) }
            else { showFavoriteResult(saved ? "已收藏到 Nook" : "已从本机收藏移除", heart: false) }
        } catch { showFavoriteResult("无法读写本机收藏", heart: false) }
    }

    func addFavoriteItems(to menu: NSMenu) {
        let revision = media.itemRevision
        let songs = try? store.favorites.read()
        if let song = favoriteSong {
            if let name = nativeFavoriteName {
                for save in [true, false] {
                    let title = save ? "在\(name)中喜欢" : "在\(name)中取消喜欢"
                    menu.addItem(ShelfAction(title, icon: save ? "heart" : "heart.slash") { [weak self] in
                        guard let self, revision == media.itemRevision, favoriteSong == song else { return }
                        favoriteCurrent(saved: save)
                    })
                }
            }
            let has = songs?.contains(song) == true
            menu.addItem(ShelfAction(has ? "从本机收藏移除" : "收藏到 Nook 本机", icon: has ? "heart.fill" : "heart") { [weak self] in
                self?.saveLocal(song, saved: !has)
            })
        }
        let list = menu.addItem(withTitle: "本机收藏", action: nil, keyEquivalent: "")
        list.image = NSImage(systemSymbolName: "music.note.list", accessibilityDescription: nil)
        guard let songs else {
            let message = NSMenu()
            message.addItem(.sectionHeader(title: "无法读取本机收藏"))
            menu.setSubmenu(message, for: list)
            return
        }
        let submenu = SavedSongsMenu(songs[...]) { [weak self] in self?.saveLocal($0, saved: false) }
        submenu.menuNeedsUpdate(submenu)
        menu.setSubmenu(submenu, for: list)
    }
}

// Build only the pages the user opens. Submenus share one immutable snapshot.
private final class SavedSongsMenu: NSMenu, NSMenuDelegate {
    private let songs: ArraySlice<SavedSong>
    private let removeSong: (SavedSong) -> Void

    init(_ songs: ArraySlice<SavedSong>, remove: @escaping (SavedSong) -> Void) {
        self.songs = songs
        self.removeSong = remove
        super.init(title: "")
        delegate = self
    }
    required init(coder: NSCoder) { fatalError() }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard numberOfItems == 0 else { return }
        if songs.isEmpty { addItem(.sectionHeader(title: "暂无本机收藏")) }
        for song in songs.prefix(24) {
            let entry = addItem(withTitle: String(song.label.prefix(64)), action: nil, keyEquivalent: "")
            entry.toolTip = song.label
            let actions = NSMenu()
            setSubmenu(actions, for: entry)
            actions.addItem(ShelfAction("复制歌名与歌手", icon: "doc.on.doc") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(song.label, forType: .string)
            })
            actions.addItem(ShelfAction("移除本机收藏", icon: "heart.slash") { [removeSong] in
                removeSong(song)
            })
        }
        if songs.count > 24 {
            let more = addItem(withTitle: "更早的收藏", action: nil, keyEquivalent: "")
            setSubmenu(SavedSongsMenu(songs.dropFirst(24), remove: removeSong), for: more)
        }
    }
}
