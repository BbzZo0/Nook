import AppKit
import PDFKit
import ImageIO

extension NookTests {
    static func testActions() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("NookAction-\(UUID())", isDirectory: true)
        let output = root.appendingPathComponent("out", isDirectory: true)
        let folder = root.appendingPathComponent("资料", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let one = folder.appendingPathComponent("-[a]* 演示.txt")
        let two = root.appendingPathComponent("second.txt")
        let same = root.appendingPathComponent(one.lastPathComponent)
        try Data("alpha".utf8).write(to: one)
        try Data("beta".utf8).write(to: two)
        try Data("sample".utf8).write(to: same)
        func rejected(_ action: FileAction, _ items: [URL], line: UInt = #line) {
            do {
                _ = try action.run(items, folder: output)
                preconditionFailure("Unexpected file action at \(line)")
            } catch {}
        }
        rejected(.rename("../foo"), [two])
        rejected(.rename(".."), [two])
        rejected(.rename(one.lastPathComponent), [two])
        rejected(.archive, [root])
        rejected(.archive, [one, same])
        rejected(.convert(.png), [two])
        rejected(.merge, [one,two])
        let broken = root.appendingPathComponent("broken.pdf")
        try Data("%PDF-1.7\nIncomplete file".utf8).write(to: broken)
        rejected(.merge, [broken, broken])
        let beta = try String(contentsOf: two, encoding: .utf8)
        precondition(beta == "beta")
        let zip = try FileAction.archive.run([one,two], folder: output)
        let zip2 = try FileAction.archive.run([one,two], folder: output)
        precondition(zip.lastPathComponent == "归档.zip" && zip2.lastPathComponent == "归档 2.zip")
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath:"/usr/bin/unzip")
        let pipe = Pipe()
        unzip.standardOutput = pipe
        unzip.arguments = ["-p", zip.path]
        try unzip.run()
        let unzipped = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        unzip.waitUntilExit()
        precondition(unzip.terminationStatus == 0 && ["alphabeta","betaalpha"].contains(unzipped))
        let folderZip = try FileAction.archive.run([folder], folder: output)
        let originalZip = try Data(contentsOf: zip)
        let unpacked = try FileAction.extract.run([zip], folder: output)
        let duplicate = try FileAction.extract.run([zip], folder: output)
        let nested = try FileAction.extract.run([folderZip], folder: output)
        precondition(unpacked.hasDirectoryPath && unpacked.lastPathComponent == "归档" && duplicate.lastPathComponent == "归档 2")
        for dir in [unpacked, duplicate, nested] {
            let text = try String(contentsOf: dir.appendingPathComponent(one.lastPathComponent), encoding: .utf8)
            precondition(text == "alpha")
        }
        let preserved = try Data(contentsOf: zip)
        precondition(preserved == originalZip && fm.fileExists(atPath: unpacked.appendingPathComponent("second.txt").path))
        let invalid = root.appendingPathComponent("broken.zip")
        try Data("Not an archive".utf8).write(to: invalid)
        rejected(.extract, [invalid])
        try originalZip.dropLast(40).write(to: invalid)
        rejected(.extract, [invalid])
        let legacyFile = root.appendingPathComponent("abcd.txt")
        try Data("legacy".utf8).write(to: legacyFile)
        let legacyZip = try FileAction.archive.run([legacyFile], folder: output)
        var legacyBytes = try Data(contentsOf: legacyZip)
        while let range = legacyBytes.range(of: Data("abcd.txt".utf8)) {
            legacyBytes.replaceSubrange(range, with: Data([0xce,0xc4,0xbc,0xfe]) + Data(".txt".utf8))
        }
        try legacyBytes.write(to: legacyZip)
        let decoded = try FileAction.extract.run([legacyZip], folder: output)
        precondition(fm.fileExists(atPath: decoded.appendingPathComponent("文件.txt").path))
        rejected(.extract, [zip,zip2])
        rejected(.extract, [one])
        let link = root.appendingPathComponent("shortcut")
        try fm.createSymbolicLink(at: link, withDestinationURL: one)
        let linked = try FileAction.archive.run([two,link], folder: output)
        let itemsBefore = try fm.contentsOfDirectory(atPath: output.path).sorted()
        rejected(.extract, [linked])
        let itemsAfter = try fm.contentsOfDirectory(atPath: output.path).sorted()
        precondition(itemsBefore == itemsAfter)
        for suffix in ["tar.gz", "ZIP", "rar", "7Z", "tar", "tgz", "tar.xz", "tar.bz2"] {
            precondition(FileAction.extractionName(root.appendingPathComponent("资料." + suffix)) == "资料")
        }
        print("PASS — ZIP extraction, GBK/UTF-8, folder flattening, collision numbering, invalid archives, links and rollback")
        let pic = root.appendingPathComponent("photo.png")
        let pixels = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 320, pixelsHigh: 144,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)!
        let bytes = pixels.representation(using: .png, properties: [:])!
        try bytes.write(to: pic)
        for format in ShelfImage.allCases {
            let converted = try FileAction.convert(format).run([pic], folder: output)
            let source = CGImageSourceCreateWithURL(converted as CFURL, nil)!
            let image = CGImageSourceCreateImageAtIndex(source,0,nil)!
            precondition(CGImageSourceGetType(source) as String? == format.type.identifier)
            precondition(image.width == 320 && image.height == 144)
        }
        let original = try Data(contentsOf: pic)
        precondition(original == bytes)
        func pdf(_ name: String, _ widths: [CGFloat]) -> URL {
            let url = root.appendingPathComponent(name)
            let doc = PDFDocument()
            for w in widths {
                let page = PDFPage()
                page.setBounds(CGRect(x:0, y:0, width:w, height:400), for:.mediaBox)
                doc.insert(page, at: doc.pageCount)
            }
            precondition(doc.write(to:url))
            return url
        }
        let first = pdf("B.pdf", [242, 309]), second = pdf("A.PDF", [104])
        let merged = try FileAction.merge.run([first,second], folder: output)
        let result = PDFDocument(url:merged)!
        precondition(result.pageCount == 3 && (0..<3).map { result.page(at:$0)!.bounds(for:.mediaBox).width } == [242,309,104])
        let contents = try fm.contentsOfDirectory(atPath: output.path)
        precondition(!contents.contains { $0.hasPrefix(".nook-") })
        print("PASS — real ZIP with literal names across folders, PNG/JPEG/HEIC, PDF order, safe collisions and cleanup")

        let store = Store(file: root.appendingPathComponent("todo.json"))
        store.park([folder,one,first,second,pic])
        let folderItem = store.files[0]
        var renamed: URL?
        store.process(.rename("新资料"), items: [folderItem], folder: output) { response in renamed = try? response.get() }
        precondition(store.processingFiles)
        let deadline = Date(timeIntervalSinceNow: 3)
        while store.processingFiles && Date() < deadline { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)) }
        precondition(renamed != nil && store.files[0].id == folderItem.id && store.files[0].url == renamed)
        precondition(store.files[1].url.deletingLastPathComponent() == renamed && fm.fileExists(atPath: store.files[1].url.path))

        let media = Media()
        let geometry = Geometry(screen: NSScreen.screens[0].frame, menu: 30, safe: 34, left: nil, right: nil)
        let island = Island(geometry: geometry, store: store, media: media, inbox: CodexInbox(home: root))
        defer { island.tearDown() }
        island.open(.shelf)
        let board = island.dashboard!
        board.table.selectRowIndexes(IndexSet([2,3]), byExtendingSelection:false)
        precondition(board.shelfMenu(row:2)?.item(withTitle:"合并 2 份 PDF") != nil)
        precondition(board.shelfMenu(row:4)?.item(withTitle:"转换图片格式")?.submenu?.items.count == 2)
        precondition(board.shelfMenu(row:1)?.item(withTitle:"重命名…") != nil)

        precondition(board.shelfMenu(row:1)?.item(withTitle:"解压到暂存") == nil)
        store.park([zip,zip2])
        let menu = board.shelfMenu(row:0)!
        precondition(menu.item(withTitle:"解压到暂存") != nil && menu.item(withTitle:"压缩为 ZIP") != nil)
        board.table.selectRowIndexes(IndexSet([0,1]), byExtendingSelection:false)
        precondition(board.shelfMenu(row:1)?.item(withTitle:"解压到暂存") == nil)
        var expanded: URL?
        store.process(.extract, items: [store.files[0]], folder: output) { result in expanded = try? result.get() }
        let finish = Date(timeIntervalSinceNow: 5)
        while store.processingFiles && Date() < finish { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
        precondition(expanded?.hasDirectoryPath == true && store.files.first?.url == expanded && store.files[1].url == zip)
        print("PASS — extraction menu, background completion, new folder on top and original archive retained")

        func profile(_ devices: [[String:Any]]) throws -> Int? {
            let data = try JSONSerialization.data(withJSONObject: ["SPBluetoothDataType": [
                ["device_connected": devices, "device_not_connected": [["Buds":["device_batteryLevelMain":"55%"]]]]
            ]])
            return BluetoothOutput.profileLevel(for:"Buds", data:data)
        }
        let buds = ["Buds":["device_batteryLevelMain":"78%"]]
        let main = try profile([buds]), both = try profile([buds,buds]), none = try profile([])
        let pair = try profile([["Buds":["device_batteryLevelLeft":"28 %","device_batteryLevelRight":"36%","device_batteryLevelCase":"80%"]]])
        let over = try profile([["Buds":["device_batteryLevel":"125%"]]])
        precondition(main == 78 && both == nil && none == nil && pair == 28 && over == nil)
        let device = BluetoothOutput(name:"Buds",uid:"test")
        let live = try JSONSerialization.data(withJSONObject: ["SPBluetoothDataType": [
            ["device_connected": [["Buds": ["device_batteryLevelMain": "60%"]]]]
        ]])
        let cached = Data("-Buds (id=123)  70%; discharging present: true".utf8)
        precondition(device.battery(accessories: { fatalError() }, report: { path, _ in path.hasSuffix("pmset") ? cached : live }) == 60)
        precondition(device.battery(accessories: { AccessoryPower([]) }, report: { path, _ in path.hasSuffix("pmset") ? cached : nil }) == 70)
        var attached: [BluetoothOutput]? = [device]
        var reads = 0
        var seconds: TimeInterval = 1
        var level: Int? = 78
        var monitor: Headphones? = Headphones(uptime: { seconds }, outputs: { attached },
                                            readLevel: { _ in reads += 1; return level })
        weak var weakMonitor: Headphones?
        weakMonitor = monitor
        var notifications = 0
        monitor?.onCharge = { store.charge = $0 }
        monitor?.onNotice = { _ in notifications += 1 }
        func checkDevices(_ list: [BluetoothOutput]?, _ expected: Int?, line: UInt = #line) {
            attached = list
            let target = notifications+1
            monitor?.showCurrent()
            let timeout = Date(timeIntervalSinceNow: 2)
            while notifications < target && Date() < timeout { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
            precondition(notifications == target && store.charge?.level == expected, "Device reading at \(line)")
        }
        checkDevices(attached,78)
        checkDevices([device, BluetoothOutput(name:"Buds",uid:"another")],nil)
        checkDevices([],nil)
        checkDevices([device],78)
        precondition(reads == 2)
        seconds = 11
        level = 60
        monitor?.setExpanded(true)
        let end = Date().addingTimeInterval(2)
        while store.charge?.level != 60 && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        precondition(reads == 3 && store.charge?.level == 60)
        monitor?.setExpanded(false)
        monitor?.setExpanded(true)
        level = 78
        checkDevices([device],78)
        precondition(reads == 4 && notifications == 5)
        print("PASS — Bluetooth 60 over cached 70, fallback, silent refresh on expand and cooldown")
        level = nil
        seconds = 71
        checkDevices([device], 78)
        checkDevices(nil, 78)
        store.charge = HeadsetCharge(name: device.name, level: 65)
        checkDevices([device], 65)
        seconds = 192
        checkDevices([device], nil)
        level = 50
        checkDevices([device], 50)
        level = nil
        checkDevices([BluetoothOutput(name: "Buds", uid: "new")], nil)
        level = 78
        checkDevices([device], 78)
        checkDevices([], nil)
        checkDevices([device], 78)
        print("PASS — temporary battery and route loss, newer page reading, expiry, UID replacement and disconnect")
        monitor = nil
        precondition(weakMonitor == nil)
        island.surface.layoutSubtreeIfNeeded()
        let compact = island.surface.capsule
        precondition(board.chargeBadge.charge?.level == 78 && !board.chargeBadge.isHidden)
        precondition(!compact.subviews.contains { $0 is ChargeView })
        precondition(compact.levels.frame.midX + compact.cover.frame.midX == compact.bounds.width)
        let small = Picture.decode(bytes, maxEdge:96)!
        media.receive(MediaSnapshot(title:"Track", artist:"演示", playing:true, cover:small))
        precondition(board.cover.image === small && compact.cover.image === small)
        precondition(board.cover.frame.width == 46 && board.cover.hitTest(board.cover.frame.origin) == nil)
        let badge = board.chargeBadge.frame
        board.notice("示例.zip", files: [zip])
        precondition(!board.chargeBadge.isHidden && board.download.frame.maxX < badge.minX && board.download.frame.width > 80)
        board.hideDownload()
        board.notice("会议", meeting: URL(string: "https://meet.google.com/abc-defg-hij"))
        precondition(!board.chargeBadge.isHidden && board.join.frame.maxX < badge.minX && board.chargeBadge.frame == badge)
        board.notice("完成")
        precondition(compact.cover.hitTest(compact.cover.frame.origin) == nil)
        precondition(!board.tabs.isHidden && !board.scroll.isHidden && !board.playback.isHidden && !board.progress.isHidden)
        store.charge = nil
        precondition(board.chargeBadge.isHidden && compact.cover.image === small)
        precondition(compact.levels.isHidden == !media.rhythmEnabled)
        island.collapse(animated:false)
        print("PASS — async rename, menu selection, headset samples, mirrored slots, inactive compact cover while open and rounded corners")

        let zoom = URL(string:"https://us02web.zoom.us/j/123456?pwd=Example")!
        let meet = URL(string:"https://meeting.tencent.com/dm/Room")!
        precondition(Meeting.invitation(url: zoom, location:meet.absoluteString, notes:nil) == zoom)
        precondition(Meeting.invitation(url:nil, location:nil, notes:"会议链接： \(meet.absoluteString)\n加入即可") == meet)
        precondition(Meeting.invitation(url:nil, location:"会议室", notes:"Link \(zoom.absoluteString)") == zoom)
        for string in ["https://meet.google.com/aaa-bbbb-ccc","https://teams.microsoft.com/l/meetup-join/19%3aexample","https://vc.feishu.cn/j/12345"] {
            precondition(Meeting.supported(URL(string:string)!))
        }
        var launches = [URL]()
        for string in ["https://zoom.us.example.org/j/123", "https://notzoom.us/j/123", "file:///tmp/link", "https://abc@zoom.us/j/1", "http://zoom.us/j/1", "https://zoom.us/account"] {
            precondition(!Meeting.open(URL(string:string)!) { launches.append($0); return true })
        }
        precondition(launches.isEmpty && Meeting.open(zoom) { launches.append($0); return true } && launches == [zoom])
        island.panel.setFrame(geometry.noticeRect, display: false)
        let host = island.surface
        host.apply(geometry, open:false, animated:false, notice:.agenda("设计评审", "5 分钟后", meet))
        host.layoutSubtreeIfNeeded()
        let banner = host.subviews.compactMap { $0 as? NoticeView }.first!
        let point = banner.join.convert(CGPoint(x:19, y:14), to:nil)
        let hit = host.hitTest(point)
        precondition(banner.join.link == meet && hit === banner.join)
        banner.dismiss()
        precondition(banner.join.link == nil)
        var event = FixtureAgenda().event("线上",Date())
        event.meeting = zoom
        let row = AgendaRow(event,width:350)
        precondition(row.join.link == zoom)
        board.notice("周会", meeting:zoom)
        precondition(board.join.link == zoom)
        board.notice("已完成")
        precondition(board.join.link == nil)
        print("PASS — meeting invitations, host filtering, button hit testing and launch routing without joining")
    }
}
