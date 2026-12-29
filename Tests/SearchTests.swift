import AppKit

extension NookTests {
    static func testSearch() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("NookSearch-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = Store(file: root.appendingPathComponent("test.json"))
        let clipboard = NSPasteboard.withUniqueName()
        store.clipboard.start(clipboard)
        defer {
            store.clipboard.suspend()
            clipboard.releaseGlobally()
        }
        let payload = String(repeating: "长文本 ", count: 2000) + "周报 CafÉ.pdf"
        let long = Clip(value: .text(payload), preview: "长文本", thumbnail: nil, cost: payload.utf8.count)
        let link = Clip(value: .link("https://example.com/nook"), preview: "link", thumbnail: nil, cost: 24)
        store.clipboard.insert(long)
        store.clipboard.insert(link)
        store.park([root.appendingPathComponent("Nook 周报.pdf"), root.appendingPathComponent("预算.xlsx")])
        precondition(store.save("周报") && store.save("周二发送周报") && store.save("准备 PPT"))
        let rows = SearchDocument.snapshot(store, scope: .all, recognized: [:])
        let results = LocalSearch.find("周报", in: rows)
        precondition(results.count == 4 && results.first?.title == "周报")
        precondition(results.last?.title.contains("周报") == true && results.last!.title.utf8.count < 100)
        precondition(LocalSearch.find("pdf  ＮＯＯＫ", in: rows).first?.scope == .files)
        precondition(LocalSearch.find("cafe 周报", in: rows).first?.id == long.id)
        precondition(LocalSearch.find("EXAMPLE.COM", in: rows).first?.id == link.id)
        precondition(LocalSearch.find("  ", in: rows).isEmpty)
        precondition(LocalSearch.find("周报", in: SearchDocument.snapshot(store, scope: .todos, recognized: [:])).count == 2)
        print("PASS — multi-token and full-width queries, long clipboard bodies, links, ranking and scoped search")

        let island = Island(geometry: Geometry(NSScreen.screens[0]), store: store, media: Media(), inbox: CodexInbox(home: root))
        defer { island.tearDown() }
        func settle(_ predicate: () -> Bool, line: UInt = #line) {
            let end = Date().addingTimeInterval(4)
            while !predicate() && Date() < end { RunLoop.main.run(until: .init(timeIntervalSinceNow: 0.01)) }
            precondition(predicate(), "Search timed out at \(line)")
        }
        precondition(island.makeOptionsMenu().item(withTitle: "全局搜索") != nil)
        island.open(.todos)
        island.togglePin()
        let board = island.dashboard!
        board.entry.stringValue = "保留草稿"
        let height = board.frame.height
        func search(_ keyword: String) {
            let pane = board.search!
            pane.field.stringValue = keyword
            pane.refresh()
        }
        weak var released: SearchPanel?
        weak var session: SearchSession?
        autoreleasepool {
            island.showSearch()
            released = board.search
            session = board.search?.session
            precondition(board.typing && board.search != nil && board.frame.height == 67 + SearchPanel.height)
            search("预算")
            search("周报")
            settle { board.search?.hits.count == 4 }
            let editor = NSTextView()
            editor.setMarkedText("zhou", selectedRange: NSRange(location: 4, length: 0),
                                 replacementRange: NSRange(location: NSNotFound, length: 0))
            precondition(editor.hasMarkedText())
            precondition(!board.search!.control(board.search!.field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))))
            editor.unmarkText()
            board.search?.changeScope(.files)
            settle { board.search?.hits.count == 1 }
            precondition(board.search?.hits.first?.scope == .files)
            board.search?.changeScope(.all)
            settle { board.search?.hits.count == 4 }
            precondition(board.search!.control(board.search!.field, textView: editor, doCommandBy: #selector(NSResponder.moveDown(_:))))
            precondition(board.search!.table.selectedRow == 1)
            search("cafe")
            settle { board.search?.hits.first?.id == long.id }
            let old = board.search!.hits[0]
            store.clipboard.remove(long.id)
            board.openResult(old)
            settle { board.search?.session.matching == false }
            precondition(board.search?.hits.isEmpty == true && clipboard.string(forType: .string) == nil)
            store.clipboard.insert(long)
            settle { board.search?.hits.first?.id == long.id }
            board.search?.accept(0)
            precondition(clipboard.string(forType: .string) == payload && board.search == nil && board.frame.height == height)
            precondition(board.entry.stringValue == "保留草稿")
        }
        settle { released == nil && session == nil }
        island.showSearch()
        search("预算")
        settle { board.search?.hits.count == 1 }
        board.search?.accept(0)
        precondition(board.page == .shelf && board.table.selectedRow == 1)
        island.showSearch()
        search("周二")
        settle { board.search?.hits.count == 1 }
        board.search?.accept(0)
        precondition(board.page == .todos && board.table.selectedRow == 1 && board.entry.stringValue == "保留草稿")

        let original = store.files
        let folder = root.appendingPathComponent("仅限父目录", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let report = folder.appendingPathComponent("Café 方案.pdf")
        let missing = folder.appendingPathComponent("方案插图.png")
        try Data("只在正文中".utf8).write(to: report)
        try Data().write(to: original[0].url)
        let members = [report, missing, original[0].url]
        let groups = store.groups
        precondition(groups.save("方案", urls: [missing]) == nil)
        let direct = groups.entries[0].id
        precondition(groups.save("课程设计", urls: members) == nil)
        let project = groups.entries[0].id
        let snapshot = SearchDocument.snapshot(store, scope: .groups, recognized: [:])
        let matches = LocalSearch.find("方案", in: snapshot)
        precondition(matches.map(\.id) == [direct, project] && matches[0].title == "方案 · 1 项")
        precondition(matches[1].title == "课程设计 · Café 方案.pdf")
        precondition(LocalSearch.find("ｃａｆｅ 课程", in: snapshot).first?.id == project)
        for query in ["仅限父目录", "只在正文中", "Café 插图"] {
            precondition(LocalSearch.find(query, in: snapshot).isEmpty)
        }
        for scope in [SearchScope.files, .todos, .text, .shots] {
            precondition(SearchDocument.snapshot(store, scope: scope, recognized: [:]).groups.isEmpty)
        }
        print("PASS — group names before member matches, one hit per group, combined terms and filename-only matching")

        autoreleasepool {
            island.showSearch()
            let pane = board.search!
            released = pane
            session = pane.session
            search("周报")
            settle { pane.hits.count == 5 }
            precondition(pane.hits.last?.id == project && pane.hits.last?.scope == .groups)
            pane.changeScope(.files)
            settle { pane.hits.count == 1 && pane.hits.first?.scope == .files }
            pane.changeScope(.groups)
            settle { pane.hits.count == 1 && pane.hits.first?.id == project }
            store.clipboard.remove(link.id)
            precondition(!pane.session.matching && pane.hits.first?.id == project)
            search("方案")
            settle { pane.hits.count == 2 }
            let stale = pane.hits[0]
            precondition(groups.remove(direct))
            settle { pane.hits.count == 1 && pane.hits.first?.id == project }
            board.openResult(stale)
            precondition(board.search === pane && store.files == original)
            precondition(groups.save("归档", urls: [original[0].url], replacing: project) == nil)
            settle { !pane.session.matching && pane.hits.isEmpty }
            precondition(groups.save("课程设计", urls: members, replacing: project) == nil)
            settle { pane.hits.first?.id == project }
            search("课程 cafe")
            settle { pane.hits.count == 1 }
            precondition(pane.control(pane.field, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:))))
            settle { store.files.count == original.count + 1 }
            precondition(board.page == .shelf && board.search == nil && store.files.first?.url == report)
            precondition(store.files.dropFirst().elementsEqual(original) && board.entry.stringValue == "保留草稿")
            precondition(clipboard.string(forType: .string) == payload)
        }
        settle { released == nil && session == nil }
        print("PASS — live group refresh, stale hits rejected, Return merges existing files, skips missing and releases search")
        island.showSearch()
        search("周报")
        island.collapse(animated: false)
        precondition(board.search == nil && !board.typing && board.entry.stringValue == "保留草稿")
        print("PASS — live deletion, debounce, selection, copy, locating the original, draft preservation and panel release")
    }
}
