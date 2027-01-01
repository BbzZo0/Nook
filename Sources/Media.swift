import AppKit
import Darwin

enum Transport: Int32, CaseIterable {
    case previous = 5, toggle = 2, next = 4
    var keyCode: Int32 {
        switch self { case .previous: 18; case .toggle: 16; case .next: 17 }
    }

}

struct Track: Equatable {
    var title = "音乐"
    var subtitle = ""
    var playing: Bool?
}

// Optional system transport. Resolve at runtime so changes in MediaRemote do not
// block the app from starting. No helper, entitlement workaround or audio capture.
private enum Remote {
    typealias Send = @convention(c) (Int32, CFDictionary?) -> Bool
    typealias Seek = @convention(c) (Double) -> Void
    static let handle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY)
    static let send: Send? = {
        guard let handle, let fn = dlsym(handle, "MRMediaRemoteSendCommand") else { return nil }
        return unsafeBitCast(fn, to: Send.self)
    }()
    static let seek: Seek? = {
        guard let handle, let fn = dlsym(handle, "MRMediaRemoteSetElapsedTime") else { return nil }
        return unsafeBitCast(fn, to: Seek.self)
    }()

    static func object(_ receiver: AnyObject?, _ method: String) -> AnyObject? {
        let sel = NSSelectorFromString(method)
        guard let receiver, let cls = object_getClass(receiver),
              let fn = class_getInstanceMethod(cls, sel), method_getNumberOfArguments(fn) == 2,
              let encoding = method_getTypeEncoding(fn), encoding.pointee == 64 else { return nil }
        return receiver.perform(sel)?.takeUnretainedValue()
    }

    static func current() -> (String?, String?, [String: Any]?) {
        guard handle != nil, let request = NSClassFromString("MRNowPlayingRequest") as? NSObject.Type else {
            return (nil, nil, nil)
        }
        let client = object(object(request, "localNowPlayingPlayerPath"), "client")
        let app = object(client, "displayName") as? String
        let id = object(client, "bundleIdentifier") as? String
        let info = object(object(request, "localNowPlayingItem"), "nowPlayingInfo") as? [String: Any]
        return (app, id, info)
    }
}

// The media-key fallback is based on Island/Services/Media/SystemMediaProvider (MIT).
enum SystemKeys {
    static func events(_ key: Transport) -> [CGEvent] {
        [0xA00, 0xB00].compactMap { state in
            let flags = NSEvent.ModifierFlags(rawValue: UInt(state))
            return NSEvent.otherEvent(with: .systemDefined, location: .zero,
                modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                subtype: 8, data1: Int(key.keyCode << 16) | state, data2: -1)?.cgEvent
        }
    }

    fileprivate static func post(_ key: Transport) -> Bool {
        let pair = events(key)
        guard pair.count == 2 else { return false }
        pair.forEach { $0.post(tap: .cghidEventTap) }
        return true
    }
}

final class Media: NSObject {
    static let didChange = Notification.Name("NookMediaChange")
    static let timeChanged = Notification.Name("NookPlaybackTime")
    static let keyMode = "preferMediaKeys"
    var keyAccess: MediaKeyAccess?
    private let worker = DispatchQueue(label: "local.nook.media", qos: .userInitiated)
    private var queued: DispatchWorkItem?
    // The player can report paused or unknown between two playing tracks.
    // Stabilize just the center button, leaving the clock, transport and audio live.
    private(set) var controlPlaying: Bool?
    private var pauseCheck: DispatchWorkItem?
    private var skipUntil: TimeInterval = 0
    private var pauseIntentUntil: TimeInterval = 0
    private var observedTracks = [String: Track]()
    private var reading = false
    private var retry = false
    private var feed: ArtworkFeed?
    private var playerPID: pid_t?
    /// Resolve only on press. Browser media may come from a helper PID,
    /// in which case the reported parent bundle owns the visible windows.
    func runningPlayer() -> NSRunningApplication? {
        func visible(_ app: NSRunningApplication) -> Bool {
            !app.isTerminated && app.activationPolicy == .regular && app != .current
        }
        if let pid = playerPID, let app = NSRunningApplication(processIdentifier: pid),
           visible(app), sourceID == nil || app.bundleIdentifier == sourceID { return app }
        guard let sourceID, !sourceID.isEmpty else { return nil }
        let matches = NSRunningApplication.runningApplications(withBundleIdentifier: sourceID).filter(visible)
        return matches.count == 1 ? matches.first : nil
    }
    // The nonactivating island is normally in the background. Ask Launch
    // Services to reopen the existing app, including a hidden or closed window.
    var activatePlayer: (NSRunningApplication, @escaping (Bool) -> Void) -> Void = { player, done in
        guard !player.isTerminated else { done(false); return }
        if NSApp.isActive { NSApp.yieldActivation(to: player) }
        if player.isHidden { player.unhide() }
        guard let url = player.bundleURL else { done(player.activate(options: [])); return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        config.createsNewApplicationInstance = false
        config.promptsUserIfNeeded = false
        NSWorkspace.shared.openApplication(at: url, configuration: config) { running, error in
            DispatchQueue.main.async {
                if error == nil, running?.processIdentifier == player.processIdentifier {
                    done(true)
                } else {
                    done(!player.isTerminated && player.activate(options: []))
                }
            }
        }
    }

    var rhythmEnabled: Bool {
        get { !UserDefaults.standard.bool(forKey: "disableRhythm") }
        set {
            UserDefaults.standard.set(!newValue, forKey: "disableRhythm")
            NotificationCenter.default.post(name: Self.didChange, object: self)
        }
    }
    var playingPID: pid_t? {
        track.playing == true && feed?.active == true && rhythmEnabled ? playerPID : nil
    }
    private(set) var artwork: CGImage?
    private(set) var artworkBackwards = false
    private var previousUntil: TimeInterval = 0
    private var coverExpiry: DispatchWorkItem?
    private(set) var tint: NSColor?
    private(set) var track = Track()
    private(set) var time = PlaybackTime()
    private(set) var itemRevision: UInt = 0
    func start() {
        guard feed == nil else { return }
        let input = ArtworkFeed()
        feed = input
        input.onSnapshot = { [weak self] in self?.receive($0) }
        input.disconnected = { [weak self] in
            self?.receive(MediaSnapshot(), allowCoverDelay: false)
            self?.refresh()
        }
        input.start()
        if !input.active { refresh() }
    }

    func stop() {
        feed?.stop()
        feed = nil
        let heldDuringGap = pauseCheck != nil && track == Track()
        pauseCheck?.cancel()
        pauseCheck = nil
        skipUntil = 0
        previousUntil = 0
        pauseIntentUntil = 0
        controlPlaying = nil
        receive(MediaSnapshot(), allowCoverDelay: false)
        if heldDuringGap { NotificationCenter.default.post(name: Self.didChange, object: self) }
    }

    // A title and its artwork can arrive in separate player notifications.
    // Bridge a short gap once, without delaying playback or extending it on ticks.
    private func updateCover(_ next: CGImage?, allowDelay: Bool) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        if next == nil, artwork != nil, allowDelay, track.playing == true || now < skipUntil || coverExpiry != nil {
            if coverExpiry == nil {
                let expiry = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.coverExpiry = nil
                    self.artwork = nil
                    self.tint = nil
                    NotificationCenter.default.post(name: Self.didChange, object: self)
                }
                coverExpiry = expiry
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.32, execute: expiry)
            }
            return false
        }
        coverExpiry?.cancel()
        coverExpiry = nil
        guard artwork !== next else { return false }
        artworkBackwards = now < previousUntil
        previousUntil = 0
        artwork = next
        tint = next.flatMap(CoverTint.color)
        return true
    }

    func receive(_ info: MediaSnapshot, allowCoverDelay: Bool = true) {
        let playerChanged = playerPID != info.pid || sourceID != (info.parent ?? info.bundle)
        let switchingPlayers = playerChanged && playerPID != nil && info.pid != nil
        let hadArtist = hasLyricMetadata
        hasSongTitle = info.title?.isEmpty == false
        hasLyricMetadata = info.artist?.isEmpty == false && hasSongTitle
        sourceID = info.parent ?? info.bundle
        playerPID = info.pid
        let coverChanged = updateCover(info.cover, allowDelay: allowCoverDelay && !switchingPlayers)
        func sourceName() -> String? {
            info.pid.flatMap { NSRunningApplication(processIdentifier: $0)?.localizedName }
        }
        let value: Track
        if let title = info.title, !title.isEmpty {
            value = Track(title: title, subtitle: info.artist ?? sourceName() ?? "", playing: info.playing)
        } else if let source = sourceName() {
            value = Track(title: source, subtitle: "", playing: info.playing)
        } else {
            value = Track()
        }
        let changed = playerChanged || track.title != value.title || track.subtitle != value.subtitle
        if changed { itemRevision &+= 1 }
        let clockChanged = time != info.time
        time = info.time
        publish(value, force: coverChanged || playerChanged || hadArtist != hasLyricMetadata)
        if changed || clockChanged { NotificationCenter.default.post(name: Self.timeChanged, object: self) }
    }

    @discardableResult
    func seek(to seconds: TimeInterval, revision: UInt) -> Bool {
        guard revision == itemRevision, time.seekable, seconds.isFinite, let seek = Remote.seek else { return false }
        let target = min(time.duration, max(0, seconds))
        // One nonblocking command per release. The next player timestamp
        // reconciles this immediate local update across all visible panels.
        seek(target)
        time.elapsed = target
        time.timestamp = Date().timeIntervalSince1970
        NotificationCenter.default.post(name: Self.timeChanged, object: self)
        return true
    }

    private(set) var sourceID: String?
    private(set) var hasSongTitle = false
    private(set) var hasLyricMetadata = false

    override init() {
        super.init()
        for name in ["com.apple.Music.playerInfo", "com.spotify.client.PlaybackStateChanged"] {
            DistributedNotificationCenter.default().addObserver(self, selector: #selector(changed(_:)),
                name: .init(name), object: nil)
        }
    }

    deinit {
        queued?.cancel()
        pauseCheck?.cancel()
        coverExpiry?.cancel()
        DistributedNotificationCenter.default().removeObserver(self)
    }

    @objc private func changed(_ event: Notification) {
        guard feed?.active != true else { return }
        let id = event.name.rawValue.hasPrefix("com.apple.") ? "com.apple.Music" : "com.spotify.client"
        let data = event.userInfo
        let state = data?["Player State"] as? String
        if state == "Stopped" { observedTracks[id] = nil }
        else if let name = data?["Name"] as? String, !name.isEmpty {
            let artist = data?["Artist"] as? String
            observedTracks[id] = Track(title: name, subtitle: artist ?? (id == "com.apple.Music" ? "音乐" : "Spotify"),
                                        playing: state == "Playing")
        }
        if sourceID == id {
            hasSongTitle = observedTracks[id] != nil
            if let current = observedTracks[id] { publish(current) }
        }
    }

    private func publish(_ value: Track, force: Bool = false) {
        guard force || track != value else { return }
        let changed = track.title != value.title || track.subtitle != value.subtitle
        track = value
        updateControl(changed: changed)
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    func noteTransport(_ action: Transport) {
        let now = ProcessInfo.processInfo.systemUptime
        if action == .toggle {
            skipUntil = 0
            pauseIntentUntil = controlPlaying == true ? now + 1.2 : 0
            if pauseCheck != nil && track.playing == false {
                updateControl(changed: false)
                NotificationCenter.default.post(name: Self.didChange, object: self)
            }
        } else {
            pauseIntentUntil = 0
            skipUntil = now + 1.1
            previousUntil = action == .previous ? skipUntil : 0
            if pauseCheck != nil { waitForPlayback(until: skipUntil) }
        }
    }

    private func updateControl(changed: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        let explicitPause = pauseIntentUntil > now && track.playing == false
        if changed && controlPlaying == true && !explicitPause {
            skipUntil = max(skipUntil, now + 0.8)
        }
        if controlPlaying == true && track.playing != true && !explicitPause {
            // A pause may arrive before the new title, including automatic
            // advances or track changes from a keyboard, headset or another app.
            if pauseCheck == nil || changed {
                let settle = now + (track.playing == nil ? 0.55 : 0.32)
                waitForPlayback(until: max(skipUntil, settle))
            }
            return
        }
        pauseCheck?.cancel()
        pauseCheck = nil
        if explicitPause { pauseIntentUntil = 0 }
        controlPlaying = track.playing
    }

    private func waitForPlayback(until deadline: TimeInterval) {
        pauseCheck?.cancel()
        let check = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pauseCheck = nil
            guard self.controlPlaying != self.track.playing else { return }
            self.controlPlaying = self.track.playing
            NotificationCenter.default.post(name: Self.didChange, object: self)
        }
        pauseCheck = check
        let delay = max(0, deadline - ProcessInfo.processInfo.systemUptime)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: check)
    }

    func refresh() {
        guard feed?.active != true else { return }
        guard !reading else { retry = true; return }
        reading = true
        worker.async { [weak self] in
            let (app, id, data) = Remote.current()
            let title = data?["kMRMediaRemoteNowPlayingInfoTitle"] as? String
            let artist = data?["kMRMediaRemoteNowPlayingInfoArtist"] as? String
            let rate = data?["kMRMediaRemoteNowPlayingInfoPlaybackRate"] as? NSNumber
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.reading = false
                guard self.feed?.active != true else { self.retry = false; return }
                self.sourceID = id
                self.hasSongTitle = title?.isEmpty == false || id.flatMap { self.observedTracks[$0] } != nil
                let name = id == "com.netease.163music" ? "网易云音乐" : app
                if let title, !title.isEmpty {
                    self.publish(Track(title: title, subtitle: artist ?? name ?? "系统播放器",
                                       playing: rate.map { $0.doubleValue > 0 }))
                } else if let id, let entry = self.observedTracks[id] {
                    self.publish(entry)
                } else if let name, !name.isEmpty {
                    self.publish(Track(title: name, subtitle: ""))
                } else { self.publish(Track()) }
                if self.retry { self.retry = false; self.refresh() }
            }
        }
    }

    func selectMediaKeys(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: Self.keyMode)
        if enabled { _ = keyAccess?.authorize() }
        else { keyAccess?.cancel() }
    }

    private func sendKey(_ action: Transport, failed: () -> Void) {
        guard keyAccess?.authorize() == true else { return }
        guard SystemKeys.post(action) else { failed(); return }
        noteTransport(action)
        scheduleRefresh()
    }

    func send(_ action: Transport, failed: @escaping () -> Void) {
        if UserDefaults.standard.bool(forKey: Self.keyMode) {
            sendKey(action, failed: failed)
            return
        }
        noteTransport(action)
        worker.async { [weak self] in
            let sent = Remote.send?(action.rawValue, nil) == true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if !sent { self.sendKey(action, failed: failed) }
                else { self.scheduleRefresh() }
            }
        }
    }

    private func scheduleRefresh() {
        guard feed?.active != true else { return }
        queued?.cancel()
        let job = DispatchWorkItem { [weak self] in self?.refresh() }
        queued = job
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: job)
    }
}
