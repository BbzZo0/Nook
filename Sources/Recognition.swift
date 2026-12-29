import AppKit

/// The helper receives the encoded screenshot through a pipe, never a file.
final class RecognitionJob {
    private let process = Process()
    private var cancelled = false

    func start(_ data: Data, searching: Bool = false, completion: @escaping (String?) -> Void) {
        #if TESTING
        let directory = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        #else
        let directory = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers")
        #endif
        process.executableURL = directory.appendingPathComponent("NookOCR")
        if searching { process.arguments = ["--search"] }
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { completion(nil); return }
        let writer = input.fileHandleForWriting
        _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
        DispatchQueue.global(qos: .userInitiated).async { [weak self, process] in
            try? writer.write(contentsOf: data)
            try? writer.close()
            let result = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let text = process.terminationStatus == 0 ? String(data: result, encoding: .utf8) : nil
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.cancelled else { return }
                completion(text)
            }
        }
    }
    func cancel() {
        cancelled = true
        if process.isRunning { process.terminate() }
    }
    deinit { cancel() }
}

final class RecognitionView: Canvas {
    let result = NSTextView()
    let copy = ActionButton("复制全部文字", "doc.on.doc", 15)
    private let status = label("正在识别文字…", 12, .quietInk)
    private let scroll = NSScrollView()
    private let job = RecognitionJob()

    init(frame: CGRect, data: Data) {
        super.init(frame: frame)
        autoresizingMask = [.width, .height]
        wantsLayer = true
        layer?.backgroundColor = NSColor.ink(0x0D0D0F).cgColor
        result.isEditable = false
        result.isSelectable = true
        result.isRichText = false
        result.drawsBackground = false
        result.font = .systemFont(ofSize: 15)
        result.textColor = .mainInk
        result.textContainerInset = CGSize(width: 10, height: 10)
        result.autoresizingMask = [.width]
        result.textContainer?.widthTracksTextView = true
        result.isVerticallyResizable = true
        result.maxSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        scroll.documentView = result
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.wantsLayer = true
        scroll.layer?.backgroundColor = NSColor.ink(0xFFFFFF, 0.055).cgColor
        scroll.layer?.cornerRadius = 12
        copy.isEnabled = false
        copy.alphaValue = 0.35
        copy.onPress = { [weak self] in
            guard let self, !self.result.string.isEmpty else { return }
            let board = NSPasteboard.general
            board.clearContents()
            self.status.stringValue = board.setString(self.result.string, forType: .string) ? "已复制全部文字" : "复制失败"
        }
        [status, copy, scroll].forEach(addSubview)
        job.start(data) { [weak self] text in
            guard let self else { return }
            self.result.string = text ?? ""
            self.copy.isEnabled = !self.result.string.isEmpty
            self.copy.alphaValue = self.copy.isEnabled ? 1 : 0.35
            self.status.stringValue = text == nil ? "识别失败，请重试" :
                (self.copy.isEnabled ? "可选取文字，或点右侧复制全部" : "未识别到文字")
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    func cancel() { job.cancel() }
    override func layout() {
        super.layout()
        status.frame = CGRect(x: 18, y: 13, width: bounds.width-72, height: 18)
        copy.frame = CGRect(x: bounds.width-47, y: 5, width: 34, height: 34)
        scroll.frame = CGRect(x: 14, y: 44, width: bounds.width-28, height: bounds.height-58)
        result.frame.size.width = scroll.contentSize.width
    }
}
