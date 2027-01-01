import AppKit
import CryptoKit

final class LyricLibrary: NSObject {
    static let changed = Notification.Name("NookLyrics")
    private let folder: URL
    private let defaults: UserDefaults?
    private let io = DispatchQueue(label: "Nook.LRC", qos: .utility)
    private var selected: URL?
    private var generation: UInt = 0
    private var network: Task<Void, Never>?
    private var requested: LyricSong?
    private(set) var status: String?
    private(set) var canRetry = false
    private let fetch: (LyricSong) async -> LyricSourceResult
    private var players: Set<LyricPlayer>
    fileprivate private(set) var sheet: LyricSheet?
    private var pending = false
    private let readers = NSHashTable<LyricLine>.weakObjects()

    var enabled: Bool {
        didSet {
            defaults?.set(!enabled, forKey: "hideLyrics")
            reset()
        }
    }
    var bilingual: Bool {
        didSet {
            defaults?.set(!bilingual, forKey: "hideLyricTranslation")
            notify()
        }
    }
    var appleFallback: Bool {
        didSet {
            defaults?.set(appleFallback, forKey: "appleLRCFallback")
            if requested?.player == .apple { reset() }
        }
    }
    func allows(_ player: LyricPlayer) -> Bool { players.contains(player) }
    func allow(_ player: LyricPlayer, _ value: Bool) {
        if value { players.insert(player) } else { players.remove(player) }
        defaults?.set(value, forKey: player.rawValue + "TextLyrics")
        if player == .apple && !value { appleFallback = false }
        if value && !enabled { enabled = true } else { notify() }
    }

    // Only filename hashes and integer tenths of a second. No listening log.
    private struct Adjustment: Codable { let key: String; let tenths: Int }
    private var adjustments: [Adjustment]
    private(set) var tenths = 0
    func canAdjust(_ song: Track) -> Bool {
        enabled && sheet != nil && selected == file(song)
    }

    func adjust(_ amount: Int, for song: Track) {
        guard let selected, sheet != nil, selected == file(song) else { return }
        let key = selected.lastPathComponent
        tenths = min(150, max(-150, amount))
        adjustments.removeAll { $0.key == key }
        if tenths != 0 { adjustments.append(.init(key: key, tenths: tenths)) }
        if adjustments.count > 64 { adjustments.removeFirst() }
        if let defaults, let data = try? JSONEncoder().encode(adjustments) {
            defaults.set(data, forKey: "lyricTiming")
        }
        notify()
    }

    init(folder: URL, defaults: UserDefaults?,
         fetch: @escaping (LyricSong) async -> LyricSourceResult = LyricProviders.fetch) {
        self.fetch = fetch
        self.folder = folder
        self.defaults = defaults
        players = Set(LyricPlayer.allCases.filter { defaults?.bool(forKey: $0.rawValue + "TextLyrics") == true })
        enabled = defaults?.bool(forKey: "hideLyrics") != true
        bilingual = defaults?.bool(forKey: "hideLyricTranslation") != true
        appleFallback = defaults?.bool(forKey: "appleLRCFallback") == true
        adjustments = []
        if let data = defaults?.data(forKey: "lyricTiming"), data.count <= 16384,
           let entries = try? JSONDecoder().decode([Adjustment].self, from: data) {
            adjustments = entries.suffix(64).filter { (-150...150).contains($0.tenths) }
        }
    }

    private func notify() { NotificationCenter.default.post(name: Self.changed, object: self) }

    func close(_ reader: LyricLine) {
        readers.remove(reader)
        if pending && readers.anyObject == nil { clear() }
    }

    deinit { network?.cancel() }

    func file(_ song: Track) -> URL {
        let data = Data((song.title + "\u{0}" + song.subtitle).precomposedStringWithCanonicalMapping.utf8)
        let key = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return folder.appendingPathComponent(key + ".lrc", isDirectory: false)
    }

    func reset() {
        clear()
        notify()
    }

    private func clear() {
        pending = false
        tenths = 0
        network?.cancel()
        network = nil
        requested = nil
        canRetry = false
        status = nil
        selected = nil
        sheet = nil
        generation &+= 1
    }

    func lookup(_ url: URL?, song: LyricSong?, reader: LyricLine) -> LyricSheet? {
        guard enabled, let url else {
            if selected != nil { clear() }
            return nil
        }
        if !readers.contains(reader) { readers.add(reader) }
        var candidate = song.flatMap { allows($0.player) ? $0 : nil }
        if candidate?.player == .apple { candidate?.appleFallback = appleFallback }
        if selected == url, requested == candidate { return sheet }
        clear()
        pending = true
        requested = candidate
        let key = url.lastPathComponent
        tenths = adjustments.first { $0.key == key }?.tenths ?? 0
        selected = url
        let request = generation
        io.async { [weak self] in
            let parsed = (try? Self.read(url)).flatMap { LyricSheet($0) }
            DispatchQueue.main.async { [weak self] in
                guard let self, request == self.generation else { return }
                if let parsed {
                    self.finish(.ready(parsed))
                } else if let candidate {
                    let fetch = self.fetch
                    self.network = Task { @MainActor [weak self] in
                        // Skip transient players and tracks during rapid transport changes.
                        try? await Task.sleep(nanoseconds: 220_000_000)
                        guard !Task.isCancelled else { return }
                        let response = await fetch(candidate)
                        guard !Task.isCancelled, let self, self.generation == request else { return }
                        self.network = nil
                        self.finish(response)
                    }
                } else { self.pending = false }
            }
        }
        return nil
    }

    private func finish(_ response: LyricSourceResult) {
        pending = false
        switch response {
        case .ready(let parsed): sheet = parsed; status = nil
        // No timed text is a normal result. Cache it for this song without
        // inserting a row or inviting a retry on every playback tick.
        case .unavailable, .instrumental, .unmatched: break
        case .permissionDenied: canRetry = true; status = "请在系统设置中允许 Nook 自动化访问音乐"
        case .offline: canRetry = true; status = "歌词加载失败 · 点按重试"
        }
        notify()
    }

    static func read(_ url: URL) throws -> Data {
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard info.isRegularFile == true, let size = info.fileSize, size <= LyricSheet.limit else {
            throw CocoaError(.fileReadTooLarge)
        }
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        return try input.read(upToCount: LyricSheet.limit + 1) ?? Data()
    }

    func replace(_ song: Track, with source: URL?, done: @escaping (String?) -> Void) {
        let destination = file(song)
        io.async { [weak self] in
            do {
                if let source {
                    let data = try Self.read(source)
                    guard LyricSheet(data) != nil else {
                        DispatchQueue.main.async { done("未找到有效的 LRC 时间标签") }
                        return
                    }
                    try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try data.write(to: destination, options: .atomic)
                } else { try FileManager.default.removeItem(at: destination) }
                DispatchQueue.main.async { [weak self] in
                    if source != nil { self?.enabled = true } else { self?.reset() }
                    done(nil)
                }
            } catch { DispatchQueue.main.async { done("无法读写歌词，请检查文件（最大 512 KB）") } }
        }
    }
}

/// One deadline per line. No repeating animation or polling while paused or hidden.
final class LyricLine: Canvas {
    private let text = label("", 13, .mainInk, .medium)
    private var song: Track?
    private var key: URL?
    private var job: Timer?
    private var translation: NSTextField?
    private(set) var preferredHeight: CGFloat = 26
    private var retry = false
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override func mouseDown(with event: NSEvent) {
        if retry { owner?.store.lyrics.reset() }
        else { openOptions() }
    }
    override func rightMouseDown(with event: NSEvent) { openOptions() }
    private func openOptions() {
        owner?.store.presentPreferences?(.lyrics)
    }
    var isVisibleForTiming: (IslandPanel) -> Bool = { $0.onDesktop && $0.occlusionState.contains(.visible) }
    private(set) var hasSheet = false
    weak var owner: Dashboard?
    override init(frame: NSRect) {
        super.init(frame: frame)
        text.alignment = .center
        text.allowsExpansionToolTips = false
        text.wantsLayer = true
        addSubview(text)
        isHidden = true
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { job?.invalidate() }
    override func layout() {
        super.layout()
        let two = translation?.isHidden == false
        text.frame = NSRect(x: 0, y: two ? 1 : floor((bounds.height-18)/2), width: bounds.width, height: 18)
        if two { translation?.frame = NSRect(x: 0, y: 21, width: bounds.width, height: 17) }
    }

    private var showingCue = false
    private var departing: CALayer?

    private func clearLineMotion() {
        departing?.removeFromSuperlayer()
        departing = nil
        text.layer?.removeAnimation(forKey: "line")
        translation?.layer?.removeAnimation(forKey: "line")
    }

    private func liftPreviousLine(duration: Double) {
        guard let layer else { return }
        let previous = CALayer()
        previous.frame = bounds
        previous.opacity = 0
        for case let field? in [text, translation] where !field.isHidden && !field.stringValue.isEmpty {
            let copy = CATextLayer()
            copy.string = field.attributedStringValue
            copy.alignmentMode = .center
            copy.truncationMode = .end
            copy.contentsScale = window?.backingScaleFactor ?? 2
            copy.frame = field.frame
            previous.addSublayer(copy)
        }
        departing = previous
        layer.addSublayer(previous)
        let exit = IslandMotion.group([
            IslandMotion.change("opacity", from: 1, to: 0),
            IslandMotion.change("transform.translation.y", from: 0, to: -5)
        ], duration: duration, curve: .init(name: .easeOut))
        CATransaction.setCompletionBlock { [weak self, weak previous] in
            guard let self, let previous, self.departing === previous else { return }
            previous.removeFromSuperlayer()
            self.departing = nil
        }
        previous.add(exit, forKey: "exit")
    }

    private func render(_ line: String, translation second: String?, active: Bool, animated: Bool = true) {
        if !animated { clearLineMotion() }
        guard text.stringValue != line || (translation?.stringValue ?? "") != (second ?? "") ||
                showingCue != active else { return }
        let animate = animated && active && showingCue && text.stringValue != line &&
            !isHiddenOrHasHiddenAncestor && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion &&
            owner?.island.map { isVisibleForTiming($0.panel) } == true
        let timing = owner?.store.appearance.timing ?? 1
        showingCue = active
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        clearLineMotion()
        if animate { liftPreviousLine(duration: 0.155 * timing) }
        if second != nil && translation == nil {
            let field = label("", 11.5, .quietInk, .regular)
            field.alignment = .center
            field.allowsExpansionToolTips = false
            field.wantsLayer = true
            addSubview(field)
            translation = field
        }
        text.textColor = active ? .mainInk : .quietInk
        text.stringValue = line
        translation?.stringValue = second ?? ""
        translation?.isHidden = second == nil
        needsLayout = true
        if animate {
            let enter = IslandMotion.group([
                IslandMotion.change("opacity", from: 0, to: 1),
                IslandMotion.change("transform.translation.y", from: 5, to: 0)
            ], duration: 0.245 * timing)
            text.layer?.add(enter, forKey: "line")
            if second != nil { translation?.layer?.add(enter, forKey: "line") }
        }
    }

    private func stopTimer() { job?.invalidate(); job = nil }
    func stop() { stopTimer(); clearLineMotion() }

    // Dragging never reopens a file, performs a lookup, or advances playback.
    // Sample only the current in-memory sheet, including this song's timing offset.
    @discardableResult
    func previewPosition() -> Bool {
        guard !isHidden, let owner, let seconds = owner.progress.preview,
              let sheet = owner.store.lyrics.sheet else { return false }
        stop()
        let library = owner.store.lyrics
        let clock = PlaybackTime(duration: owner.media.time.duration, elapsed: seconds)
        let cue = sheet.cue(clock, advance: Double(library.tenths) / 10)
        render(cue.text.isEmpty ? "···" : cue.text, translation: library.bilingual ? cue.translation : nil,
               active: !cue.text.isEmpty, animated: false)
        return true
    }

    func sync() {
        guard let owner, owner.island?.expanded == true, !owner.isHidden else { stop(); return }
        let track = owner.media.track
        let library = owner.store.lyrics
        let changed = song?.title != track.title || song?.subtitle != track.subtitle
        if changed {
            showingCue = false
            clearLineMotion()
            song = track
            key = track == Track() ? nil : library.file(track)
        }
        let player = LyricPlayer(bundle: owner.media.sourceID)
        let automatic = library.enabled && player.map(library.allows) == true
        let candidate = automatic && owner.media.hasLyricMetadata && owner.media.time.available
            ? LyricSong(track: track, source: owner.media.sourceID, duration: owner.media.time.duration) : nil
        let sheet = library.lookup(key, song: candidate, reader: self)
        hasSheet = sheet != nil
        // Reserve space only after receiving timed lyrics or an actionable error.
        let show = key != nil && (hasSheet || (automatic && library.status != nil))
        let two = library.bilingual && sheet?.isBilingual == true
        let height: CGFloat = two ? 46 : 26
        let resize = isHidden == show || preferredHeight != height
        if resize, (show || !isHidden), owner.deferLyricResize() {
            if changed || !show {
                stopTimer()
                render("", translation: nil, active: false, animated: false)
            }
            return
        }
        owner.cancelLyricResize()
        if resize {
            isHidden = !show
            preferredHeight = height
            owner.fitLyrics()
        }
        let button = owner.lyricButton
        let hint = show ? "隐藏实时歌词" : "显示实时歌词"
        if button.toolTip != hint {
            button.image = symbol("quote.bubble", 13, show ? .mainInk : .quietInk, show ? .semibold : .regular)
            button.toolTip = hint
            button.setAccessibilityLabel(hint)
            button.setAccessibilitySelected(show)
        }
        retry = show && !hasSheet && library.canRetry
        guard show else {
            stop()
            if !text.stringValue.isEmpty {
                render("", translation: nil, active: false, animated: false)
            }
            return
        }
        if previewPosition() { return }
        let cue = sheet?.cue(owner.media.time, advance: Double(library.tenths) / 10)
        let prompt = library.status ?? ""
        render(cue.map { $0.text.isEmpty ? "···" : $0.text } ?? prompt,
               translation: two ? cue?.translation : nil, active: cue?.text.isEmpty == false)
        guard let delay = cue?.delay, delay.isFinite, track.playing != false,
              let panel = owner.island?.panel, isVisibleForTiming(panel) else { stopTimer(); return }
        if let job, job.isValid, abs(job.fireDate.timeIntervalSinceNow - delay) < 0.01 { return }
        stopTimer()
        let next = Timer(timeInterval: max(0.016, delay), repeats: false) { [weak self] _ in
            self?.job = nil
            self?.sync()
        }
        next.tolerance = 0.015
        job = next
        RunLoop.main.add(next, forMode: .common)
    }
}
