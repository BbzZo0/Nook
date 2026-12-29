import AppKit

/// Retain the system picker and any temporary screenshot only until its
/// delegate reports completion. The recipient is always selected in macOS.
final class AirDrop: NSObject, NSSharingServiceDelegate {
    var launch: (NSSharingService, [NSURL]) -> Void = { service, items in
        NSApp.activate()
        service.perform(withItems: items)
    }
    private var active: NSSharingService?
    private var export: ScreenshotExport?
    private var report: ((String) -> Void)?

    static let glyph = NSImage(size: .init(width: 18, height: 18), flipped: false) { _ in
        let center = CGPoint(x: 9, y: 9.5)
        NSColor.white.setStroke()
        NSColor.white.setFill()
        for radius: CGFloat in [3, 5.45, 7.9] {
            let arc = NSBezierPath()
            arc.appendArc(withCenter: center, radius: radius, startAngle: -53, endAngle: 233)
            arc.lineWidth = 1.25
            arc.lineCapStyle = .round
            arc.stroke()
        }
        let arrow = NSBezierPath()
        arrow.move(to: CGPoint(x: 9, y: 8.8))
        arrow.line(to: CGPoint(x: 13.2, y: 1))
        arrow.line(to: CGPoint(x: 4.8, y: 1))
        arrow.close()
        arrow.fill()
        return true
    }

    func send(_ urls: [URL], screenshot: ScreenshotExport? = nil, failed: @escaping (String) -> Void) {
        guard active == nil else { failed("请先完成当前投送"); return }
        guard !urls.isEmpty, urls.allSatisfy({ $0.isFileURL && FileManager.default.fileExists(atPath: $0.path) }) else {
            failed("文件已移动或不可用")
            return
        }
        let items = urls.map { $0 as NSURL }
        guard let service = NSSharingService(named: .sendViaAirDrop), service.canPerform(withItems: items)
        else { failed("此项暂时无法隔空投送"); return }
        active = service
        export = screenshot
        report = failed
        service.delegate = self
        launch(service, items)
    }

    private func finish(_ service: NSSharingService, error: Error?) {
        guard active === service else { return }
        service.delegate = nil
        active = nil
        export?.expire()
        export = nil
        let handler = report
        report = nil
        if let error, (error as NSError).code != NSUserCancelledError {
            handler?("投送未完成，请重试")
        }
    }

    func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
        finish(sharingService, error: nil)
    }

    func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: Error) {
        finish(sharingService, error: error)
    }
}
