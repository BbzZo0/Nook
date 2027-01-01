import AppKit
import ApplicationServices

/// Shared by all displays. Only a deliberate playback or settings action can
/// request access. Never queue an old transport command across a permission change.
final class MediaKeyAccess {
    enum Status { case blocked, needsRestart, ready }
    private let status: () -> Status
    private let request: () -> Bool
    private let openSettings: () -> Void
    private let granted: () -> Void
    private var requested = false
    private var awaitingGrant = false
    private var presenting = false
    private var lastOpen: TimeInterval = -.infinity
    private var deadline: TimeInterval = 0
    private var timer: Timer?
    private var settingsObserver: NSObjectProtocol?
    var watching: Bool { timer != nil }

    init(status: @escaping () -> Status = {
        if CGPreflightPostEventAccess() { return .ready }
        // Accessibility can reflect the new grant before this process can post.
        return AXIsProcessTrusted() ? .needsRestart : .blocked
    }, request: @escaping () -> Bool = { CGRequestPostEventAccess() },
         openSettings: @escaping () -> Void = MediaKeyAccess.showSettings,
         granted: @escaping () -> Void) {
        self.status = status
        self.request = request
        self.openSettings = openSettings
        self.granted = granted
    }

    deinit { cancel() }

    func authorize() -> Bool {
        guard !presenting else { return false }
        let access = status()
        if access == .ready && !awaitingGrant { return true }
        if access != .blocked {
            showRestart()
            return false
        }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastOpen >= 1.5 else { return false }
        lastOpen = now
        awaitingGrant = true
        if !requested {
            requested = true
            if request() || status() != .blocked {
                showRestart()
                return false
            }
        }
        // The OS may suppress a previously dismissed prompt. The settings
        // pane is still reachable on a later deliberate attempt.
        openSettings()
        deadline = ProcessInfo.processInfo.systemUptime + 120
        if settingsObserver == nil {
            // If the user spends longer in Settings, check once on return
            // rather than leaving a repeating timer running indefinitely.
            settingsObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didDeactivateApplicationNotification, object: nil, queue: .main
            ) { [weak self] notification in
                let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                if app?.bundleIdentifier == "com.apple.systempreferences" { self?.check() }
            }
        }
        if timer == nil {
            let watch = Timer(timeInterval: 0.8, repeats: true) { [weak self] _ in self?.check() }
            watch.tolerance = 0.2
            timer = watch
            RunLoop.main.add(watch, forMode: .common)
        }
        return false
    }

    func check(now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard awaitingGrant else { return }
        if status() != .blocked { showRestart() }
        else if now >= deadline { stopWatching() }
    }

    private func showRestart() {
        cancel()
        presenting = true
        granted()
        presenting = false
    }

    private func stopWatching() {
        timer?.invalidate()
        timer = nil
    }

    func cancel() {
        stopWatching()
        if let settingsObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(settingsObserver)
            self.settingsObserver = nil
        }
        awaitingGrant = false
        lastOpen = -.infinity
    }

    private static func showSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"),
           NSWorkspace.shared.open(url) { return }
        let alert = NSAlert()
        alert.messageText = "允许 Nook 使用系统媒体键"
        alert.informativeText = "请打开「系统设置 → 隐私与安全性 → 辅助功能」，开启 Nook。若列表里没有 Nook，点「＋」添加当前应用。"
        alert.addButton(withTitle: "在访达中显示 Nook")
        alert.addButton(withTitle: "稍后")
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
        }
    }
}
