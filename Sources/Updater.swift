import AppKit

/// Each request is bounded and cookie-free. Never follow links supplied by release notes.
final class ReleaseDownload: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let limit: Int
    init(limit: Int) { self.limit = limit }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if totalBytesWritten > limit || totalBytesExpectedToWrite > limit { downloadTask.cancel() }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        let allowed = ["github.com", "release-assets.githubusercontent.com", "objects.githubusercontent.com"]
        completionHandler(request.url?.scheme == "https" && allowed.contains(request.url?.host ?? "") ? request : nil)
    }
    static func get(_ url: URL, limit: Int) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 18
        config.timeoutIntervalForResource = 90
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let (file, response) = try await session.download(from: url, delegate: ReleaseDownload(limit: limit))
        defer { try? FileManager.default.removeItem(at: file) }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let count = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, count > 0, count <= limit
        else { throw UpdateIssue.asset }
        return try Data(contentsOf: file)
    }
    static func latest() async throws -> Release {
        let data = try await get(URL(string: Release.root + ".atom")!, limit: 1024*1024)
        return try Release.newest(data)
    }
}

@MainActor
final class Updater {
    private let defaults = UserDefaults.standard
    private let app = Bundle.main
    private var timer: Timer?
    private var task: Task<Void, Never>?
    private var available: Release?
    private var activity: String?
    private var idleInstall: Timer?
    var changed: (() -> Void)?
    var busy: () -> Bool = { true }
    var idle: () -> Bool = { false }
    private var official: Bool {
        app.bundleIdentifier == Release.bundleID && app.object(forInfoDictionaryKey: "NookLocalBuild") as? Bool != true
    }
    private var automatic: Bool { !defaults.bool(forKey: "disableUpdateChecks") }
    private var autoKey: String { official ? "installIdleUpdates" : "installPublicCopyWhenIdle" }
    private var unattended: Bool { automatic && defaults.bool(forKey: autoKey) }
    private var current: String { app.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }
    private var installParent: URL {
        official ? app.bundleURL.deletingLastPathComponent() :
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
    }

    func addItems(to menu: NSMenu) {
        let name = activity ?? available.map { "安装 Nook \($0.version)…" } ?? "检查更新…"
        let action = ShelfAction(name, icon: "arrow.down.circle") { [weak self] in
            DispatchQueue.main.async { self?.check(manual: true) }
        }
        if activity != nil { action.action = nil }
        action.toolTip = "当前版本 \(current)"
        menu.addItem(action)
        let daily = ShelfAction("每天自动检查更新", icon: "arrow.triangle.2.circlepath") { [weak self] in
            guard let self else { return }
            self.defaults.set(self.automatic, forKey: "disableUpdateChecks")
            self.schedule()
            self.changed?()
        }
        daily.state = automatic ? .on : .off
        menu.addItem(daily)
        if automatic {
            let install = ShelfAction("空闲时自动安装并重启", icon: "moon") { [weak self] in
                guard let self else { return }
                if !self.unattended && !self.official {
                    let alert = NSAlert()
                    alert.messageText = "允许空闲时自动切到新版？"
                    alert.informativeText = "公开版将单独安装到 ~/Applications 并启动。本机开发版会保留，首次运行公开版可能需要重新授权。"
                    alert.addButton(withTitle: "允许")
                    alert.addButton(withTitle: "取消")
                    guard alert.runModal() == .alertFirstButtonReturn else { return }
                }
                self.defaults.set(!self.unattended, forKey: self.autoKey)
                self.scheduleIdleInstall()
                self.changed?()
            }
            install.state = unattended ? .on : .off
            install.toolTip = "仅在收起、没有编辑或暂存内容且无人操作时安装"
            menu.addItem(install)
        }
    }

    func schedule() {
        timer?.invalidate()
        timer = nil
        scheduleIdleInstall()
        guard automatic else { return }
        let previous = defaults.double(forKey: "lastReleaseCheck")
        let delay = min(86400, max(15, previous + 86400 - Date().timeIntervalSince1970))
        timer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.check(manual: false) }
        }
        timer?.tolerance = min(delay/10, 300)
    }

    // A busy Mac at check time must not force another network check just to retry.
    private func scheduleIdleInstall() {
        idleInstall?.invalidate()
        idleInstall = nil
        guard unattended, available != nil else { return }
        idleInstall = Timer.scheduledTimer(withTimeInterval: 900, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.task == nil, self.unattended, let release = self.available else { return }
                guard self.canInstallSilently, !self.busy() else { self.scheduleIdleInstall(); return }
                self.task = Task {
                    defer { self.task = nil; self.activity = nil; self.changed?() }
                    do { try await self.install(release, manual: false) }
                    catch UpdateIssue.busy { self.scheduleIdleInstall() }
                    catch { /* Retry unavailable or invalid assets on the next daily check. */ }
                }
            }
        }
        idleInstall?.tolerance = 60
    }

    func stop() { timer?.invalidate(); idleInstall?.invalidate(); task?.cancel() }

    private func check(manual: Bool) {
        guard task == nil else { return }
        idleInstall?.invalidate()
        task = Task { [weak self] in
            guard let self else { return }
            defer { self.task = nil; self.activity = nil; self.schedule(); self.changed?() }
            do {
                self.activity = "正在检查更新…"
                self.changed?()
                self.defaults.set(Date().timeIntervalSince1970, forKey: "lastReleaseCheck")
                let version = try await ReleaseDownload.latest()
                try Task.checkCancellation()
                guard let running = Release(self.current) else { throw UpdateIssue.invalid }
                self.available = version > running ? version : nil
                guard self.available != nil else {
                    if manual { self.message("当前为 Nook \(self.current)", "暂时没有更高版本。") }
                    return
                }
                if manual {
                    guard !self.busy() else { throw UpdateIssue.busy }
                    guard self.confirm(version) else { return }
                } else { return }
                try await self.install(version, manual: true)
            } catch {
                if manual && !Task.isCancelled {
                    self.message("未能更新 Nook", error.localizedDescription, release: self.available)
                }
            }
        }
    }

    private var canInstallSilently: Bool {
        let input: [CGEventType] = [.keyDown, .leftMouseDown, .rightMouseDown, .mouseMoved, .scrollWheel, .leftMouseDragged]
        return unattended && idle() && input.allSatisfy {
            CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) >= 60
        }
    }

    private func confirm(_ release: Release) -> Bool {
        let alert = NSAlert()
        alert.messageText = "从 Nook \(current) 更新到 \(release.version)？"
        let location = official ? "验证通过后将替换此应用。" :
            "这是本机开发版。公开版将单独安装到 ~/Applications，保留开发版，首次启动可能需要重新授权。"
        alert.informativeText = "\(location)\n重启将清空临时文件列表和剪贴板历史，原文件和工作组会保留。"
        alert.addButton(withTitle: "下载并重启")
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "发布说明")
        let choice = alert.runModal()
        if choice == .alertThirdButtonReturn { NSWorkspace.shared.open(release.page) }
        return choice == .alertFirstButtonReturn
    }

    private func message(_ title: String, _ detail: String, release: Release? = nil) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: "好")
        if release != nil { alert.addButton(withTitle: "查看发布页") }
        if alert.runModal() == .alertSecondButtonReturn, let release { NSWorkspace.shared.open(release.page) }
    }

    private func install(_ release: Release, manual: Bool) async throws {
        guard let key = app.object(forInfoDictionaryKey: "NookUpdatePublicKey") as? String,
              let build = app.object(forInfoDictionaryKey: "CFBundleVersion") as? String, let number = Int(build)
        else { throw UpdateIssue.invalid }
        let parent = installParent
        let dest = official ? app.bundleURL : parent.appendingPathComponent("Nook.app", isDirectory: true)
        let fm = FileManager.default
        if !official { try fm.createDirectory(at: parent, withIntermediateDirectories: true) }
        guard fm.isWritableFile(atPath: parent.path), official || !fm.fileExists(atPath: dest.path),
              !dest.path.contains("/AppTranslocation/") else { throw UpdateIssue.location }
        activity = "正在下载 Nook \(release.version)…"
        changed?()
        let signature = try await ReleaseDownload.get(release.zip.appendingPathExtension("sig"), limit: 256)
        let data = try await ReleaseDownload.get(release.zip, limit: 32*1024*1024)
        try Task.checkCancellation()
        activity = "正在验证更新…"
        changed?()
        let package = UpdatePackage(target: release, build: number, publicKey: key)
        let staged = try await Task.detached(priority: .utility) {
            try package.prepare(data, signature: signature, in: parent)
        }.value
        var cleanup = true
        defer { if cleanup { try? fm.removeItem(at: staged.deletingLastPathComponent()) } }
        try Task.checkCancellation()
        guard !busy(), manual || canInstallSilently else { throw UpdateIssue.busy }
        try UpdatePackage.move(staged, to: dest, replace: official)
        let launch = NSWorkspace.OpenConfiguration()
        launch.activates = false
        launch.createsNewApplicationInstance = true
        launch.promptsUserIfNeeded = manual
        do {
            let next = try await NSWorkspace.shared.openApplication(at: dest, configuration: launch)
            guard next.processIdentifier != ProcessInfo.processInfo.processIdentifier,
                  next.bundleIdentifier == Release.bundleID, !next.isTerminated else { throw UpdateIssue.relaunch }
        } catch {
            // If rollback itself fails, preserve the old app for recovery.
            cleanup = false
            if official { try UpdatePackage.move(staged, to: dest, replace: true) }
            else { try UpdatePackage.move(dest, to: staged, replace: false) }
            cleanup = true
            throw UpdateIssue.relaunch
        }
        DispatchQueue.main.async { NSApp.terminate(nil) }
    }
}
