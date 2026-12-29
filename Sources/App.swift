import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = Store(defaults: .standard)
    private var downloads: DownloadWatch?
    private var deferredDownloads = DeferredDownloads()
    private var downloadNotices: Bool { !UserDefaults.standard.bool(forKey: "disableDownloads") }
    private let updater = Updater()
    private var shortcutEnabled = !UserDefaults.standard.bool(forKey: "disableSearchShortcut")
    private var shortcutUnavailable = false
    private lazy var searchShortcut = SearchShortcut { [weak self] in self?.toggleSearch() }
    private let levels = SystemLevels()
    private var showsLevels: Bool { !UserDefaults.standard.bool(forKey: "disableSystemLevels") }
    private var headphones: Headphones?
    private var persistentCharge: Bool { !UserDefaults.standard.bool(forKey: "disableCharge") }
    private var headphoneAlerts: Bool { !UserDefaults.standard.bool(forKey: "disableHeadphones") }
    let media = Media()
    private let rhythm = Rhythm()
    private var islands = [CGDirectDisplayID: Island]()
    private var statusItem: NSStatusItem?
    private var visible = true
    private var asleep = false
    private var monitor: CodexCompletions?
    private let inbox = CodexInbox(defaults: .standard)
    private var alertsEnabled: Bool { !UserDefaults.standard.bool(forKey: "disableCodexAlerts") }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "capsule.inset.filled", accessibilityDescription: "Nook 灵动岛")
            ?? NSImage(systemSymbolName: "capsule.fill", accessibilityDescription: "Nook 灵动岛")
        item.button?.toolTip = "Nook 灵动岛"
        statusItem = item
        updater.changed = { [weak self] in self?.makeMenu() }
        updater.busy = { [weak self] in
            guard let self else { return true }
            return self.store.processingFiles || self.islands.values.contains {
                $0.draggingOut || $0.dropping || $0.dashboard?.typing == true ||
                $0.dashboard?.entry.stringValue.isEmpty == false
            }
        }
        updater.idle = { [weak self] in
            guard let self else { return false }
            return self.visible && !self.asleep && NSApp.modalWindow == nil &&
                !self.store.focus.active && !self.store.windows.hasPins && self.store.windows.preview == nil &&
                self.store.files.isEmpty && self.store.clipboard.items.isEmpty && self.store.clipboard.screenshots.isEmpty &&
                self.islands.values.allSatisfy { !$0.expanded && !$0.surface.hasDownload && !$0.surface.hasMeeting }
        }
        updater.schedule()
        makeMenu()
        store.connectReminders()
        store.focus.onFinish = { [weak self] in self?.present($0) }
        store.agenda.onNotice = { [weak self] in self?.present($0) }
        store.clipboard.onScreenshot = { [weak self] clip in
            guard let self, self.visible, !self.asleep else { return }
            if self.store.smartScenes && !self.islands.values.contains(where: {
                $0.expanded && $0.panel.onDesktop && $0.dashboard?.page == .screenshots
            }) { self.store.scenes.copied(clip) }
            guard self.store.clipboard.showPreview, let thumb = clip.thumbnail else { return }
            self.islands.values.first { $0.geometry.screen.contains(NSEvent.mouseLocation) }?
                .present(.screenshot(thumb, clip.preview))
        }
        store.clipboard.start(.general)
        rhythm.onLevel = { [weak self] value in
            guard let self else { return }
            for island in self.islands.values where island.canShowLevels {
                island.surface.capsule.levels.show(value)
            }
        }
        levels.onChange = { [weak self] level, display in
            guard let self, self.visible, !self.asleep, self.showsLevels else { return }
            if let display { self.islands[display]?.present(.level(level)); return }
            let targets = self.islands.values.filter { $0.panel.onDesktop }
            let island = targets.first { $0.geometry.screen.contains(NSEvent.mouseLocation) } ?? targets.first
            island?.present(.level(level))
        }
        configureAlerts()
        syncScreens()
        store.agenda.refresh(pull: true)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(spaceChanged),
            name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(sleeping),
            name: NSWorkspace.willSleepNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(woke),
            name: NSWorkspace.didWakeNotification, object: nil)
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(closeMirrors), name: name, object: nil)
        }
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) { syncScreens() }

    @objc func sleeping() {
        asleep = true
        searchShortcut.stop()
        levels.stop()
        islands.values.forEach { $0.dashboard?.lyric.stop() }
        stopDownloads()
        configureHeadphones()
        closeMirrors()
        store.clipboard.suspend()
        media.stop()
    }
    @objc private func closeMirrors() {
        islands.values.forEach { $0.dashboard?.endSearch(restoreFocus: false); $0.dismissMirror() }
    }
    @objc func woke() {
        asleep = false
        store.clipboard.start(.general)
        store.reminders?.run()
        syncScreens()
        store.focus.refresh()
        store.agenda.refresh(pull: true)
    }

    // Suspend media on full-screen Spaces, but keep the directory event
    // stream alive. There may be no ordinary desktop at download time.
    @objc private func spaceChanged() {
        var active = false
        for island in islands.values {
            island.dashboard?.progress.active = island.expanded && island.panel.onDesktop && island.dashboard?.search == nil
            if island.panel.onDesktop && island.expanded { island.dashboard?.lyric.sync() }
            else { island.dashboard?.lyric.stop() }
            island.syncDevices()
            if island.panel.onDesktop {
                active = true
            } else {
                island.dashboard?.endSearch(restoreFocus: false)
                island.dismissMirror()
                if visible && !asleep { deferredDownloads.append(island.takePendingDownloads()) }
                if !island.pinned && !island.draggingOut && !island.dropping {
                    island.collapse(animated: false)
                }
            }
        }
        syncShortcut(active: active)
        if visible && !asleep && downloadNotices {
            if downloads == nil { startDownloads() }
            showDownloadsIfPossible()
        } else {
            stopDownloads()
        }
        if visible && active && !asleep && showsLevels { levels.start(Set(islands.keys)) }
        else { levels.stop() }
        if visible && active && !asleep {
            if headphones == nil && (persistentCharge || headphoneAlerts) { configureHeadphones() }
            media.start()
        } else {
            headphones = nil
            store.charge = nil
            media.stop()
        }
        syncRhythm()
    }

    private func syncRhythm() {
        let expanded = visible && !asleep && islands.values.contains {
            $0.expanded && $0.panel.onDesktop && $0.panel.occlusionState.contains(.visible)
        }
        headphones?.setExpanded(expanded)
        store.focus.showSeconds(expanded)
        let player = visible && !asleep && inbox.count == 0 ? media.playingPID : nil
        rhythm.follow(player, bundle: media.sourceID, showing: islands.values.contains { $0.canShowLevels },
                      enabled: media.rhythmEnabled)
    }

    private func present(_ notice: IslandNotice) {
        guard visible, !asleep else { return }
        for island in islands.values { island.present(notice) }
    }

    private func startDownloads() {
        let watch = DownloadWatch()
        watch.onReady = { [weak self] files in
            guard let self, !self.asleep, self.visible, self.downloadNotices else { return }
            self.deferredDownloads.append(files)
            self.showDownloadsIfPossible()
        }
        watch.onDenied = { [weak self] in self?.downloadsUnavailable() }
        guard watch.start() else { downloadsUnavailable(); return }
        downloads = watch
    }

    private func showDownloadsIfPossible() {
        guard !deferredDownloads.files.isEmpty, visible, !asleep else { return }
        let pointer = NSEvent.mouseLocation
        let available = islands.values.filter { $0.panel.onDesktop }
        guard let target = available.first(where: { $0.geometry.screen.contains(pointer) }) ?? available.first else { return }
        target.offerDownloads(deferredDownloads.take())
    }

    private func downloadsUnavailable() {
        UserDefaults.standard.set(true, forKey: "disableDownloads")
        stopDownloads()
        makeMenu()
        present(.shareIssue("请允许访问「下载」文件夹"))
    }

    private func stopDownloads() {
        downloads?.stop()
        downloads = nil
        deferredDownloads = DeferredDownloads()
        islands.values.forEach { $0.cancelDownloads() }
    }

    private func configureHeadphones() {
        headphones = nil
        store.charge = nil
        guard visible, !asleep, headphoneAlerts || persistentCharge,
              islands.values.contains(where: { $0.panel.onDesktop }) else { return }
        let observer = Headphones(persistent: persistentCharge, alerts: headphoneAlerts)
        observer.onCharge = { [weak self, weak observer] in
            guard let self, let observer, self.headphones === observer else { return }
            self.store.charge = $0
        }
        observer.onNotice = { [weak self] in self?.present($0) }
        headphones = observer
        observer.start()
        observer.setExpanded(islands.values.contains { $0.expanded && $0.panel.onDesktop })
    }

    private func configureAlerts() {
        monitor = nil
        inbox.enabled = alertsEnabled
        guard alertsEnabled else { return }
        monitor = CodexCompletions { [weak self] events in self?.inbox.receive(events) }
        monitor?.onActivity = { [weak self] in self?.inbox.updateActivity($0) }
        monitor?.start()
    }

    func syncScreens() {
        var previous = islands
        islands.removeAll(keepingCapacity: true)
        for screen in NSScreen.screens {
            guard let id = screen.deviceDescription[.init("NSScreenNumber")] as? CGDirectDisplayID else { continue }
            var geometry = Geometry(screen)
            geometry.bodyHeight = previous[id]?.geometry.bodyHeight ?? geometry.bodyHeight
            let old = previous.removeValue(forKey: id)
            let island: Island
            if let old, old.geometry == geometry { island = old }
            else {
                old?.tearDown()
                island = Island(geometry: geometry, store: store, media: media, inbox: inbox)
                island.levelsChanged = { [weak self] in
                    self?.syncRhythm()
                    // AppKit can update window visibility after the Space notification.
                    self?.showDownloadsIfPossible()
                }
                if !store.files.isEmpty { island.revealShelf() }
            }
            islands[id] = island
            if visible { island.display() }
        }
        previous.values.forEach { $0.tearDown() }
        spaceChanged()
    }

    private func makeMenu() {
        let menu = NSMenu()
        func add(_ name: String, _ selector: Selector, _ key: String = "") {
            menu.addItem(withTitle: name, action: selector, keyEquivalent: key).target = self
        }
        add("全局搜索", #selector(openSearch))
        menu.items.last?.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
        add("新建待办", #selector(newTask), "n")
        add("今日日程", #selector(agenda))
        add("查看暂存", #selector(files))
        add("蓝牙设备", #selector(devices))
        add("智能截图暂存", #selector(screenshots))
        add("剪贴板历史", #selector(clips))
        add("番茄钟与今日统计", #selector(timerSettings))
        menu.addItem(.separator())
        add("下载完成提醒", #selector(toggleDownloads))
        menu.items.last?.state = downloadNotices ? .on : .off
        add("音量与亮度动画", #selector(toggleLevels))
        menu.items.last?.state = showsLevels ? .on : .off
        add(shortcutUnavailable ? "搜索快捷键 ⇧⌘空格（不可用）" : "搜索快捷键 ⇧⌘空格", #selector(toggleShortcut))
        menu.items.last?.state = shortcutEnabled ? .on : .off
        add("智能防误触", #selector(toggleHover))
        menu.items.last?.state = store.smartHover ? .on : .off
        add("双指横滑切换主标签", #selector(toggleSwipe))
        menu.items.last?.state = store.swipeTabs ? .on : .off
        add("智能场景切换", #selector(toggleScenes))
        menu.items.last?.state = store.smartScenes ? .on : .off
        add("Codex 状态与完成提醒", #selector(toggleAlerts))
        menu.items.last?.state = alertsEnabled ? .on : .off
        add("蓝牙耳机连接提醒", #selector(toggleHeadphones))
        menu.items.last?.state = headphoneAlerts ? .on : .off
        add("常驻耳机电量", #selector(toggleCharge))
        menu.items.last?.state = persistentCharge ? .on : .off
        if (headphoneAlerts || persistentCharge) && visible { add("查看耳机电量", #selector(showBattery)) }
        add(visible ? "隐藏灵动岛" : "显示灵动岛", #selector(toggle))
        menu.addItem(.separator())
        updater.addItems(to: menu)
        menu.addItem(.separator())
        menu.addItem(withTitle: "退出 Nook", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem?.menu = menu
    }

    private func here() -> Island? {
        if !visible { toggle() }
        let target = islands.values.first { $0.geometry.screen.contains(NSEvent.mouseLocation) } ?? islands.values.first
        return target?.panel.onDesktop == true ? target : nil
    }
    @objc func newTask() { here()?.newTodo() }
    @objc private func openSearch() { here()?.showSearch() }
    private func toggleSearch() {
        guard visible, !asleep else { return }
        if let active = islands.values.first(where: { $0.dashboard?.search != nil }) {
            active.dashboard?.endSearch()
        } else { openSearch() }
    }
    private func syncShortcut(active: Bool) {
        let unavailable: Bool
        if visible && active && !asleep && shortcutEnabled {
            unavailable = !searchShortcut.start()
        } else {
            searchShortcut.stop()
            unavailable = false
        }
        if shortcutUnavailable != unavailable { shortcutUnavailable = unavailable; makeMenu() }
    }
    @objc private func toggleShortcut() {
        shortcutEnabled.toggle()
        UserDefaults.standard.set(!shortcutEnabled, forKey: "disableSearchShortcut")
        syncShortcut(active: islands.values.contains { $0.panel.onDesktop })
        makeMenu()
    }
    @objc private func devices() { here()?.open(.devices) }
    @objc private func toggleScenes() {
        store.smartScenes.toggle()
        inbox.clearSuggestion()
        makeMenu()
    }
    @objc private func agenda() { here()?.open(.agenda) }
    @objc func files() { here()?.open(.shelf) }
    @objc private func screenshots() { here()?.open(.screenshots) }
    @objc private func clips() { here()?.open(.clipboard) }
    @objc private func timerSettings() { here()?.open(.timer) }
    @objc private func toggleDownloads() {
        UserDefaults.standard.set(downloadNotices, forKey: "disableDownloads")
        if downloadNotices { spaceChanged() } else { stopDownloads() }
        makeMenu()
    }
    @objc private func toggleLevels() {
        UserDefaults.standard.set(showsLevels, forKey: "disableSystemLevels")
        spaceChanged()
        makeMenu()
    }
    @objc private func toggleHover() {
        store.smartHover.toggle()
        makeMenu()
    }
    @objc private func toggleSwipe() {
        store.swipeTabs.toggle()
        makeMenu()
    }
    @objc private func toggleHeadphones() {
        UserDefaults.standard.set(headphoneAlerts, forKey: "disableHeadphones")
        configureHeadphones()
        makeMenu()
    }
    @objc private func toggleCharge() {
        UserDefaults.standard.set(persistentCharge, forKey: "disableCharge")
        configureHeadphones()
        makeMenu()
    }
    @objc private func showBattery() { headphones?.showCurrent() }
    @objc private func toggleAlerts() {
        UserDefaults.standard.set(alertsEnabled, forKey: "disableCodexAlerts")
        configureAlerts()
        makeMenu()
    }
    @objc func toggle() {
        visible.toggle()
        store.windows.setHidden(!visible)
        for island in islands.values {
            if visible { island.display() }
            else {
                island.collapse(animated: false)
                island.panel.orderOut(nil)
            }
        }
        spaceChanged()
        makeMenu()
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        here()?.open()
        return true
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard store.processingFiles else { return .terminateNow }
        store.afterFileWork = { sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        searchShortcut.stop()
        updater.stop()
        levels.stop()
        stopDownloads()
        store.windows.closeAll()
        store.clipboard.suspend()
        headphones = nil
        NotificationCenter.default.removeObserver(self)
        monitor = nil
        rhythm.follow(nil, bundle: nil)
        media.stop()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        islands.values.forEach { $0.tearDown() }
        if let item = statusItem { NSStatusBar.system.removeStatusItem(item) }
    }
}

#if !TESTING
@main
struct Nook {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
#endif
