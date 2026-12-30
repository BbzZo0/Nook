import AppKit
import ImageIO
import PDFKit

extension NookTests {
    static func testPersonalization() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("NookFeatures-" + UUID().uuidString, isDirectory:true)
        try fm.createDirectory(at:folder, withIntermediateDirectories:true)
        let suite = "nook.test." + UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        defer {
            defaults.removePersistentDomain(forName:suite)
            try? fm.removeItem(at:folder)
        }
        let store = Store(file:folder.appendingPathComponent("tasks.json"), defaults:defaults)
        let media = Media()
        let geometry = Geometry(screen:CGRect(x:-26000,y:-25000,width:1470,height:950), menu:33,safe:32,left:645.5,right:645.5)
        let island = Island(geometry:geometry,store:store,media:media,inbox:CodexInbox(home:folder))
        defer { island.tearDown() }
        island.open(.todos)
        island.togglePin()
        let board = island.dashboard!
        let art = CGContext(data:nil,width:32,height:32,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!.makeImage()!
        media.receive(.init(title:"Test song",artist:"Singer",bundle:"invalid.test.player",playing:true,cover:art))
        let song = board.favoriteSong!
        func click(_ count:Int) {
            let cover = board.cover
            let point = cover.convert(CGPoint(x:cover.bounds.midX,y:cover.bounds.midY),to:nil)
            func event(_ type:NSEvent.EventType) -> NSEvent {
                NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:0,windowNumber:island.panel.windowNumber,
                    context:nil,eventNumber:count,clickCount:count,pressure:1)!
            }
            cover.mouseDown(with:event(.leftMouseDown))
            cover.mouseUp(with:event(.leftMouseUp))
        }
        click(1)
        click(2)
        let saved = try store.favorites.read()
        precondition(saved == [song])
        board.favoriteCurrent()
        let again = try SongLibrary(file:store.favorites.file).read()
        precondition(again == [song])
        let menu = NSMenu()
        board.addFavoriteItems(to:menu)
        precondition(menu.item(withTitle:"本机收藏")?.submenu?.items.first?.title == song.label)
        menu.performActionForItem(at:menu.indexOfItem(withTitle:"从本机收藏移除"))
        click(1)
        media.receive(.init(title:"New song",artist:"Singer",bundle:"invalid.test.player",playing:true,cover:art))
        click(2)
        let empty = try store.favorites.read()
        precondition(empty.isEmpty)
        precondition(PlayerFavorite.state("喜欢") == false && PlayerFavorite.state("取消喜欢") == true)
        precondition(PlayerFavorite.state("播放") == nil && PlayerFavorite.state("Like") == false)
        precondition(SavedSong(Track(),source:nil) == nil)
        print("PASS — double-click, duplicate favorites, local removal, player menu states and track race")

        let panel = PreferencesPanel(store:store,media:media)
        panel.select(.toolbar)
        panel.move(2,by:-2)
        precondition(store.appearance.order == [.chats,.tasks,.shelf])
        precondition(board.tabs.codex.frame.minX == 0 && board.tabs.shelf.frame.minX > board.tabs.todos.frame.minX)
        store.appearance.hidden.insert(.tasks)
        precondition(board.tabs.todos.isHidden && board.tabs.frame.width == board.tabs.shelf.frame.width * 2)
        precondition(island.makeOptionsMenu().item(withTitle:"今日待办") != nil)
        var swipe = TabSwipe()
        precondition(swipe.move(x:-60,y:1,phase:.began,eligible:true,from:.codex,order:store.appearance.visible.map(\.page)) == .shelf)
        panel.select(.notifications)
        panel.select(.look)
        var style = store.appearance
        style.expanded = 2
        style.corners = 2
        style.compact = 0
        style.speed = 0
        style.tint = 0
        style.priorities[.meeting] = 2
        style.priorities[.headset] = 0
        board.entry.stringValue = "保留这一行"
        store.appearance = style
        precondition(IslandPreferences.read(defaults) == style)
        island.collapse(animated:false)
        let slot = island.geometry.rect(false)
        precondition(slot.width == 256 && slot.midX == geometry.centerX && slot.maxY == geometry.screen.maxY)
        island.open(.todos)
        let updated = island.dashboard!
        precondition(updated.bounds.width == 456 && updated.entry.stringValue == "保留这一行")
        precondition(island.geometry.bottomRadius == 48 && updated.tabs.codex.frame.minX == 0)
        precondition(updated.more.frame.maxX == updated.bounds.width - updated.tabs.frame.minX)
        precondition(updated.cover.timing == style.timing && island.pinned)
        precondition(updated.completion.frame.maxX <= updated.tabs.frame.maxX)
        island.panel.ignoresMouseEvents = true
        island.panel.orderFrontRegardless()
        if island.panel.onDesktop {
            island.present(.headphones("Buds",77))
            precondition(!updated.showingNotice)
            island.present(.agenda("Meeting","9:00",URL(string:"https://example.com")))
            precondition(updated.join.link != nil)
            island.present(.breakFinished)
            precondition(updated.join.link != nil)
        }
        panel.close()
        defaults.set(Data("{}".utf8),forKey:IslandPreferences.key)
        precondition(IslandPreferences.read(defaults) == IslandPreferences())
        print("PASS — toolbar order, hidden tab access, swipe direction, priority, widths, draft and style persistence")

        let pic = folder.appendingPathComponent("photo.png")
        let pdf = folder.appendingPathComponent("sample.pdf")
        let pdf2 = folder.appendingPathComponent("two.PDF")
        let zip = folder.appendingPathComponent("sample.zip")
        let vid = folder.appendingPathComponent("v.MOV")
        let link = URL(string:"https://example.org/docs?q=1#top")!
        let output = folder.appendingPathComponent("result",isDirectory:true)
        precondition(QuickDrop.kind([pic]) == .image && QuickDrop.kind([zip]) == .archive)
        precondition(QuickDrop.kind([pdf]) == .pdf && QuickDrop.kind([pdf,pdf2]) == .pdfs)
        precondition(QuickDrop.kind([vid]) == .video && QuickDrop.kind([pic,pdf]) == .files)
        precondition(QuickDrop.kind([link]) == .link && QuickDrop.kind([URL(string:"javascript:void(0)")!]) == nil)
        precondition(!QuickDrop.isWeb(URL(string:"https://user:pass@example.com")!))
        precondition(!QuickDrop.validPrefix("../bad") && !QuickDrop.validPrefix(".hidden"))
        let pb = NSPasteboard.withUniqueName()
        defer { pb.releaseGlobally() }
        pb.setString(link.absoluteString,forType:.string)
        precondition(QuickDrop.read(pb) == [link])
        pb.clearContents()
        pb.writeObjects([pic as NSURL,pdf as NSURL])
        precondition(QuickDrop.read(pb) == [pic,pdf])
        if island.protectDropEditor {
            island.beginDrop(.image)
            precondition(updated.page == .todos && !updated.empty.dropping)
            island.finishDrop([])
            precondition(updated.entry.stringValue == "保留这一行")
        }
        updated.endFocus()
        island.beginDrop(.image)
        let target = updated.empty
        let pt = target.convert(.init(x:target.toolsRect.midX,y:target.toolsRect.midY),to:nil)
        let center = target.convert(.init(x:target.bounds.midX,y:target.bounds.midY),to:nil)
        precondition(!target.highlight(at:pt) && target.targetingTools && !target.targetingAirDrop)
        precondition(!target.highlight(at:center) && !target.targetingTools)
        island.finishDrop([])
        precondition(!target.dropping && target.suggestion == nil && updated.page == .todos)
        precondition(updated.quickMenu([pic]).item(withTitle:"移除背景 · PNG") != nil)
        precondition(updated.quickMenu([pdf,pdf2]).item(withTitle:"按拖入顺序合并 PDF") != nil)
        precondition(updated.quickMenu([vid]).item(withTitle:"提取音频 · M4A") != nil)
        print("PASS — file and web pasteboards, content-specific menu, distinct smart drop zones and cancel")

        let png = NSBitmapImageRep(cgImage:art).representation(using:.png,properties:[:])!
        try png.write(to:pic)
        let jpeg = try FileAction.transform(.small).run([pic],folder:output)
        precondition(CGImageSourceCreateWithURL(jpeg as CFURL,nil) != nil)
        let doc = PDFDocument()
        for index in 0..<2 { doc.insert(PDFPage(),at:index) }
        precondition(doc.write(to:pdf))
        let parts = try FileAction.transform(.split).run([pdf],folder:output)
        for name in ["001.pdf","002.pdf"] { precondition(PDFDocument(url:parts.appendingPathComponent(name))?.pageCount == 1) }
        let copies = try FileAction.numbered("资料").run([pic,pdf],folder:output)
        let original = try Data(contentsOf:pic)
        let copy = try Data(contentsOf:copies.appendingPathComponent("资料-001.png"))
        precondition(original == png && copy == original && fm.fileExists(atPath:copies.appendingPathComponent("资料-002.pdf").path))
        let web = try FileAction.link(link,qr:false).run([link],folder:output)
        let plist = try PropertyListSerialization.propertyList(from:Data(contentsOf:web),options:[],format:nil) as! [String:String]
        precondition(plist["URL"] == link.absoluteString)
        let qr = try FileAction.link(link,qr:true).run([link],folder:output)
        precondition(CGImageSourceCreateWithURL(qr as CFURL,nil) != nil)
        var result: URL?
        store.processDrop(.convert(.jpeg),urls:[pic],folder:output) { result = try? $0.get() }
        let deadline = Date().addingTimeInterval(4)
        while store.processingFiles && Date() < deadline { RunLoop.main.run(until:.init(timeIntervalSinceNow:0.015)) }
        precondition(result != nil && store.files.map(\.url) == [result!])
        let entries = try fm.contentsOfDirectory(atPath:output.path)
        precondition(!entries.contains(where: { $0.hasPrefix(".nook-") }))
        print("PASS — real JPEG, PDF page split, numbered copies, QR and web shortcuts, only output enters shelf")
    }
}
