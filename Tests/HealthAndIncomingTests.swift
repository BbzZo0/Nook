import AppKit

extension NookTests {
    static func testHealth() {
        var signals = HealthSignals()
        let start = [UInt32.max-1,5,5,5] as [UInt32]
        precondition(SystemHealthWatch.load(before: start, after: [1,8,7,5]) == 0.75)
        precondition(SystemHealthWatch.load(before: start, after: start) == nil)
        precondition(SystemHealthWatch.ticks()?.count == 4)
        precondition(SystemHealthWatch.disk()?.total ?? 0 > 0)
        precondition(SystemHealthWatch.readApp(pid: getpid(), name: "NookTests")?.footprint ?? 0 > 0)
        for t in stride(from: 0.0, to: 45.0, by: 15.0) {
            precondition(signals.cpu(0.98, since: t, now: t+15) == nil)
        }
        precondition(signals.cpu(0.89, since:45,now:60) == nil)
        for t in stride(from: 60.0, to: 105.0, by: 15.0) {
            precondition(signals.cpu(0.92, since: t, now: t+15) == nil)
        }
        precondition(signals.cpu(0.93, since: 105, now: 120) == .cpu(93))
        precondition(signals.cpu(1, since:120, now:135) == nil)
        precondition(signals.cpu(0.3, since:135, now:150) == nil)
        precondition(signals.cpu(1, since:150, now:350) == nil)
        let gb: UInt64 = 1 << 30
        precondition(signals.disk(free: 12*gb, total:500*gb) == nil)
        precondition(signals.disk(free: 9*gb, total:500*gb) == .disk(9*gb))
        precondition(signals.disk(free: 8*gb, total:500*gb) == nil)
        precondition(signals.disk(free: 20*gb, total:500*gb) == nil)
        precondition(signals.disk(free: 4*gb, total:100*gb) == .disk(4*gb))
        precondition(signals.pressure(.warning, now: 10) == .pressure(critical:false))
        precondition(signals.pressure(.warning, now: 11) == nil)
        precondition(signals.pressure(.critical, now: 12) == .pressure(critical:true))
        precondition(signals.pressure(.normal, now: 20) == nil)
        precondition(signals.pressure(.warning, now: 21) == nil)
        func usage(_ time: Double, _ bytes: UInt64, _ started: UInt64 = 22) -> SystemIssue? {
            signals.applications([.init(pid: 100, started: started, name:"Demo",footprint:bytes)], now: time)
        }
        precondition(usage(0,gb) == nil && usage(60,3*gb) == nil && usage(120,gb) == nil)
        precondition(usage(180,3*gb) == nil && usage(240,3*gb) == .growth("Demo",2*gb))
        precondition(usage(300,4*gb) == nil && usage(360,4*gb,23) == nil && usage(420,4*gb,23) == nil)
        precondition(usage(980,6*gb,23) == nil)
        let warning = IslandNotice.system(.cpu(94))
        precondition(warning.category == .system && warning.detail.contains("94%") && warning.downloads.isEmpty)
        weak var released: SystemHealthWatch?
        autoreleasepool {
            for _ in 0..<100 {
                let watch = SystemHealthWatch { _ in }
                released = watch
            }
        }
        precondition(released == nil)
        print("PASS — live CPU, disk and footprint probes, sustained thresholds, cooldowns, pressure escalation and release")
    }

    static func testIncoming() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("NookIncoming-\(UUID())", isDirectory:true)
        try fm.createDirectory(at:folder,withIntermediateDirectories:true)
        defer { try? fm.removeItem(at:folder) }
        let store = Store(file:folder.appendingPathComponent("fake.json"))
        var config = store.incoming
        precondition(!config.enabled && config.watches(downloadNotices:false).isEmpty)
        config.url = folder
        config.enabled = true
        store.incoming = config
        let plans = config.watches(downloadNotices:true,downloads:folder)
        precondition(plans.count == 1 && plans[0].collect && plans[0].notify)
        precondition(config.watches(downloadNotices:false,downloads:folder) == [.init(folder:folder,collect:true,notify:false)])
        precondition(config.watches(downloadNotices:true).count == 2)
        func url(_ name: String) -> URL { folder.appendingPathComponent(name, isDirectory:false) }
        func write(_ name: String) throws { try Data("Sample".utf8).write(to:url(name)) }
        func advance(_ seconds: Double) { RunLoop.main.run(until: Date(timeIntervalSinceNow:seconds)) }
        func waitFor(_ condition: () -> Bool, line: UInt = #line) {
            let end = Date(timeIntervalSinceNow: 4)
            while !condition() && Date() < end { advance(0.03) }
            precondition(condition(), "Missing event at \(line)")
        }
        try write("existing.txt")
        let watcher = DownloadWatch(folder:folder,delay:0.15,includeLocal:true)
        var names = [String]()
        watcher.onReady = { files in
            names += files.map(\.lastPathComponent)
            store.collect(files)
        }
        watcher.onMissing = { store.forgetMissing($0) }
        precondition(watcher.start())
        advance(0.25)
        try write("existing.txt")
        try write(".hidden")
        try write("~$Draft.docx")
        try write("draft.tmp")
        try Data().write(to:url("empty.pdf"))
        try fm.createSymbolicLink(at:url("alias"),withDestinationURL:url("existing.txt"))
        try write("partial.pdf.crdownload")
        try write("image.png")
        let dir = folder.appendingPathComponent("解压目录",isDirectory:true)
        try fm.createDirectory(at:dir,withIntermediateDirectories:false)
        try write("解压目录/child.txt")
        waitFor { names.count >= 2 }
        precondition(names.sorted() == ["image.png","解压目录"].sorted())
        precondition(store.files.first(where: { $0.name == "解压目录" })?.url.hasDirectoryPath == true)
        try fm.moveItem(at:url("partial.pdf.crdownload"),to:url("partial.pdf"))
        try write("empty.pdf")
        try write("image.png")
        waitFor { names.contains("empty.pdf") && names.contains("partial.pdf") }
        advance(0.5)
        precondition(names.count == 4 && store.files.count == 4)
        precondition(store.files.allSatisfy(\.automatic))
        let id = store.files.first { $0.name == "image.png" }!.id
        store.park([url("image.png")],reveal:false)
        precondition(store.files[0].id == id && !store.files[0].automatic)
        store.transferredAutomatic([url("image.png"),url("empty.pdf")])
        precondition(store.files.count == 3 && fm.fileExists(atPath:url("empty.pdf").path))
        try fm.removeItem(at:url("partial.pdf"))
        waitFor { !store.files.contains(where: { $0.name == "partial.pdf" }) }
        watcher.stop()
        let inputs = (0..<65).map { url("new\($0)") }
        store.collect(inputs)
        precondition(store.files.count == 13 && store.files.contains { $0.id == id })
        store.incoming.enabled = false
        precondition(store.files.count == 1 && store.files[0].id == id && fm.fileExists(atPath:dir.path))
        store.park((0..<128).map { url("p\($0)") })
        let full = store.files
        precondition(ShelfLogic.collecting(inputs,into:full) == full)
        print("PASS — one shared download watch, new exports, rename, extracted folder, old edits, deduplication and manual protection")
    }
}
