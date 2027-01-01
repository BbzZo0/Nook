import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = Store(defaults: .standard)
    private var downloads = [DownloadWatch]()
    private var health: SystemHealthWatch?
    private var pendingHealth = [(issue: SystemIssue, time: TimeInterval)]()
    private var healthRetry: DispatchWorkItem?
    private var lastHealthAlert = [String: TimeInterval]()
    private var deferredDownloads = DeferredDownloads()
    private var downloadNotices: Bool { !UserDefaults.standard.bool(forKey: "disableDownloads") }
    private let updater = Updater()
    private var preferencesPanel: PreferencesPanel?
    private var shortcutEnabled = !UserDefaults.standard.bool(forKey: "disableSearchShortcut")
    private var shortcutUnavailable = false
    private lazy var searchShortcut = SystemShortcut(.search) { [weak self] in self?.toggleSearch() }
    private lazy var quitShortcut = SystemShortcut(.hoverQuit) { [weak self] in self?.quitIfHovered() }
    private var quitting = false
    private var headphones: Headphones?
    private var persistentCharge: Bool { !UserDefaults.standard.bool(forKey: "disableCharge") }
    private var headphoneAlerts: Bool { !UserDefaults.standard.bool(forKey: "disableHeadphones") }
    let media = Media()
    private let rhythm = Rhythm()
    private var islands = [CGDirectDisplayID: Island]()
    private lazy var menuPointer = MenuBarPointer { [weak self] point, option, buttons in
        guard let self else { return }
        for island in self.islands.values where !island.expanded && island.geometry.notched {
            island.trackMenuPointer(at: point, option: option, buttons: buttons)
        }
    }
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
        media.keyAccess = MediaKeyAccess { [weak self] in self?.offerMediaRestart() }
        store.presentPreferences = { [weak self] page in self?.showPreferences(page) }
        store.incomingChanged = { [weak self] in self?.refreshIncoming() }
        NotificationCenter.default.addObserver(self, selector: #selector(configureHealth),
            name: IslandPreferences.changed, object: store)
        NotificationCenter.default.addObserver(self, selector: #selector(syncMenuPointer),
            name: IslandPreferences.changed, object: store)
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
        menuPointer.stop()
        quitShortcut.stop()
        searchShortcut.stop()
        islands.values.forEach { $0.dashboard?.lyric.stop() }
        stopDownloads()
        configureHealth()
        configureHeadphones()
        closeMirrors()
        store.clipboard.suspend()
        media.stop()
    }
    @objc private func closeMirrors() {
        islands.values.forEach {
            $0.endMenuClearance(animated: false)
            $0.dashboard?.endSearch(restoreFocus: false)
            $0.dismissMirror()
        }
    }
    @objc func woke() {
        asleep = false
        store.clipboard.start(.general)
        store.reminders?.run()
        syncScreens()
        store.focus.refresh()
        store.agenda.refresh(pull: true)
    }

    @objc private func syncMenuPointer() {
        guard visible, !asleep, store.appearance.avoidsMenuBar,
              islands.values.contains(where: { $0.geometry.notched && $0.panel.onDesktop }) else {
            menuPointer.stop()
            return
        }
        menuPointer.start()
        for island in islands.values where !island.expanded && island.geometry.notched {
            island.trackMenuPointer(at: NSEvent.mouseLocation, option: NSEvent.modifierFlags.contains(.option),
                                    buttons: NSEvent.pressedMouseButtons)
        }
    }

    // Suspend media on full-screen Spaces, but keep the directory event
    // stream alive. There may be no ordinary desktop at download time.
    @objc private func spaceChanged() {
        var active = false
        for island in islands.values {
            island.refreshQuitHover()
            island.refreshAmbient()
            island.dashboard?.progress.active = island.expanded && island.panel.onDesktop && island.dashboard?.search == nil
            if island.panel.onDesktop && island.expanded { island.dashboard?.lyric.sync() }
            else { island.dashboard?.lyric.stop() }
            island.syncDevices()
            if island.panel.onDesktop {
                active = true
            } else {
                island.endMenuClearance(animated: false)
                island.dashboard?.endSearch(restoreFocus: false)
                island.dismissMirror()
                if visible && !asleep { deferredDownloads.append(island.takePendingDownloads()) }
                if !island.pinned && !island.draggingOut && !island.dropping {
                    island.collapse(animated: false)
                }
            }
        }
        syncShortcut(active: active)
        syncMenuPointer()
        syncHoverQuit()
        configureHealth()
        if visible && !asleep && (downloadNotices || store.incoming.enabled) {
            if downloads.isEmpty { startDownloads() }
            showDownloadsIfPossible()
        } else {
            stopDownloads()
        }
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

    private func refreshIncoming() {
        stopDownloads()
        if visible && !asleep { startDownloads() }
    }

    private func startDownloads() {
        for plan in store.incoming.watches(downloadNotices: downloadNotices) {
            let watch = DownloadWatch(folder: plan.folder, includeLocal: plan.collect)
            watch.onReady = { [weak self] files in
                guard let self, !self.asleep, self.visible else { return }
                let items = plan.collect ? files.filter { file in
                    file.path != FileAction.destination.path &&
                        !self.store.files.contains(where: { $0.url.path == file.path })
                } : files
                guard !items.isEmpty else { return }
                if plan.collect { self.store.collect(items) }
                if plan.notify {
                    self.deferredDownloads.append(items)
                    self.showDownloadsIfPossible()
                }
            }
            watch.onMissing = { [weak self] in self?.store.forgetMissing($0) }
            watch.onDenied = { [weak self, weak watch] in
                guard let self, let watch, self.downloads.contains(where: { $0 === watch }) else { return }
                self.downloadsUnavailable(plan)
            }
            downloads.append(watch)
            if !watch.start() {
                DispatchQueue.main.async { [weak watch] in watch?.onDenied?() }
            }
        }
    }

    private func showDownloadsIfPossible() {
        guard !deferredDownloads.files.isEmpty, visible, !asleep else { return }
        let pointer = NSEvent.mouseLocation
        let available = islands.values.filter { $0.panel.onDesktop }
        guard let target = available.first(where: { $0.geometry.screen.contains(pointer) }) ?? available.first else { return }
        target.offerDownloads(deferredDownloads.take())
    }

    private func downloadsUnavailable(_ plan: IncomingFolder.Watch) {
        if plan.folder.path == IncomingFolder.downloads.path {
            UserDefaults.standard.set(true, forKey: "disableDownloads")
        }
        if plan.collect { store.incoming.enabled = false }
        else { refreshIncoming() }
        makeMenu()
        let name = plan.folder.path == IncomingFolder.downloads.path ? "下载" : plan.folder.lastPathComponent
        present(.shareIssue("请检查「\(name)」访问权限"))
    }

    private func stopDownloads() {
        downloads.forEach { $0.stop() }
        downloads.removeAll()
        deferredDownloads = DeferredDownloads()
        islands.values.forEach { $0.cancelDownloads() }
    }

    @objc private func configureHealth() {
        guard visible, !asleep, store.appearance.priority(.system) > 0,
              islands.values.contains(where: { $0.panel.onDesktop }) else {
            health = nil
            pendingHealth.removeAll()
            healthRetry?.cancel()
            healthRetry = nil
            return
        }
        guard health == nil else { return }
        health = SystemHealthWatch { [weak self] issue in
            guard let self else { return }
            let now = ProcessInfo.processInfo.systemUptime
            if let last = self.lastHealthAlert[issue.cooldownKey], now-last < 300 { return }
            if self.pendingHealth.count >= 4 { self.pendingHealth.removeFirst() }
            self.pendingHealth.append((issue, now))
            self.showHealthIfPossible()
        }
    }

    private func showHealthIfPossible() {
        guard healthRetry == nil else { return }
        let now = ProcessInfo.processInfo.systemUptime
        pendingHealth.removeAll { now-$0.time > 60 }
        guard !pendingHealth.isEmpty else { return }
        let available = islands.values.filter { $0.canPresentHealth }
        if let island = available.first(where: { $0.geometry.screen.contains(NSEvent.mouseLocation) }) ?? available.first {
            let issue = pendingHealth.removeFirst().issue
            lastHealthAlert[issue.cooldownKey] = now
            island.present(.system(issue))
        }
        guard !pendingHealth.isEmpty else { return }
        let retry = DispatchWorkItem { [weak self] in
            self?.healthRetry = nil
            self?.showHealthIfPossible()
        }
        healthRetry = retry
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: retry)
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
            geometry.style = previous[id]?.geometry.style ?? store.appearance
            geometry.bodyHeight = previous[id]?.geometry.bodyHeight ?? geometry.bodyHeight
            let old = previous.removeValue(forKey: id)
            let island: Island
            if let old, old.geometry == geometry { island = old }
            else {
                old?.tearDown()
                island = Island(geometry: geometry, store: store, media: media, inbox: inbox)
                island.quitHoverChanged = { [weak self] in self?.syncHoverQuit() }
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

    private func offerMediaRestart() {
        guard !quitting else { return }
        let alert = NSAlert()
        alert.messageText = "辅助功能已授权，请重启 Nook"
        let busy = store.processingFiles
        alert.informativeText = busy
            ? "请在文件处理完成后重启 Nook，让系统媒体键权限完整生效。"
            : "重启后再使用系统媒体键切歌。临时暂存、剪贴板历史和未提交的草稿会清空，原文件和工作组会保留。"
        if !busy { alert.addButton(withTitle: "立即重启") }
        alert.addButton(withTitle: busy ? "知道了" : "稍后")
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn, !busy, !store.processingFiles, !quitting else { return }
        // Release exclusive shortcuts before the replacement starts registering them.
        quitting = true
        searchShortcut.stop()
        quitShortcut.stop()
        let launch = NSWorkspace.OpenConfiguration()
        launch.activates = false
        launch.createsNewApplicationInstance = true
        Task { [weak self] in
            guard let self else { return }
            let next = try? await NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: launch)
            if let next, next.processIdentifier != ProcessInfo.processInfo.processIdentifier,
               next.bundleIdentifier == Bundle.main.bundleIdentifier, !next.isTerminated {
                NSApp.terminate(nil)
                return
            }
            quitting = false
            syncShortcut(active: islands.values.contains { $0.panel.onDesktop })
            syncHoverQuit()
            let failure = NSAlert()
            failure.messageText = "无法自动重启 Nook"
            failure.informativeText = "当前窗口已保留。请从菜单栏退出 Nook，再重新打开。"
            failure.runModal()
        }
    }

    @objc private func preferences() { showPreferences(.look) }
    private func showPreferences(_ page: PreferencePage) {
        if preferencesPanel == nil {
            let panel = PreferencesPanel(store: store, media: media)
            panel.onClose = { [weak self] in self?.preferencesPanel = nil }
            preferencesPanel = panel
        }
        preferencesPanel?.present(page)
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
        add("设置…", #selector(preferences), ",")
        menu.items.last?.image = NSImage(systemSymbolName: "slider.horizontal.3", accessibilityDescription: nil)
        add("下载完成提醒", #selector(toggleDownloads))
        menu.items.last?.state = downloadNotices ? .on : .off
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
        add("展开时显示耳机电量", #selector(toggleCharge))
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
    // A nonactivating panel leaves the keyboard with the foreground application.
    // Claim ⌘Q only while the pointer is on a visible island, even when pinned.
    private var canQuitFromHover: Bool {
        visible && !asleep && !quitting && islands.values.contains {
            $0.quitHovered && $0.canQuitFromHover(at: NSEvent.mouseLocation)
        }
    }

    private func syncHoverQuit() {
        if canQuitFromHover { quitShortcut.start() }
        else { quitShortcut.stop() }
    }

    private func quitIfHovered() {
        // The cursor may already have left while the key was queued.
        guard canQuitFromHover else { quitShortcut.stop(); return }
        NSApp.terminate(nil)
    }

    private func syncShortcut(active: Bool) {
        let unavailable: Bool
        if visible && active && !asleep && !quitting && shortcutEnabled {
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
        refreshIncoming()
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
        quitting = true
        quitShortcut.stop()
        guard store.processingFiles else { return .terminateNow }
        store.afterFileWork = { sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        menuPointer.stop()
        media.keyAccess?.cancel()
        preferencesPanel?.close()
        searchShortcut.stop()
        updater.stop()
        health = nil
        healthRetry?.cancel()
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
