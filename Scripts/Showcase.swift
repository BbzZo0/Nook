import AppKit
import ImageIO
import QuartzCore

// Generate the documentation from native controls and disposable sample data.
// This is a standalone entry point, never part of the shipped app.
@main struct Showcase {
    static func draw(_ width: Int, _ height: Int, _ body: (CGContext) -> Void) -> CGImage {
        let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        body(c)
        NSGraphicsContext.restoreGraphicsState()
        return c.makeImage()!
    }

    static func save(_ image: CGImage, _ name: String) throws {
        let file = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent(name + ".png")
        let dest = CGImageDestinationCreateWithURL(file as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
    }

    static func artwork() -> CGImage {
        draw(96,96) { c in
            NSGradient(colors: [.ink(0xff7d46),.ink(0xec536d),.ink(0x63367c),.ink(0x14102c)])!.draw(in: CGRect(x:0,y:0,width:96,height:96),angle:90)
            c.setFillColor(NSColor.ink(0xffeba6).cgColor)
            c.fillEllipse(in: CGRect(x:27,y:27,width:42,height:42))
            for i in 0..<6 {
                c.setFillColor(NSColor.ink([0xa8385b,0x912d5e,0x712952,0x542448,0x321937,0x161128][i]).cgColor)
                c.move(to: .zero)
                for x in 0...96 {
                    let y = 43.0-Double(i)*6.0+sin(Double(x)*0.064+Double(i)*1.36)*7
                    c.addLine(to: CGPoint(x:Double(x), y:y))
                }
                c.addLine(to: CGPoint(x:96,y:0))
                c.fillPath()
            }
        }
    }

    static func snapshot(_ host: Island, page: Page?, board: Dashboard) -> CGImage {
        var geometry = host.geometry
        if let page {
            geometry.bodyHeight = Dashboard.height(page, store: host.store)
            board.isHidden = false
            board.show(page)
            board.resumePlayback()
            board.today.update(Calendar.current.date(from: DateComponents(year:2026,month:4,day:21))!)
        } else {
            board.isHidden = true
            host.surface.capsule.levels.show(0x89F351D098)
        }
        let bounds = geometry.rect(page != nil)
        host.panel.setFrame(bounds, display:false)
        let surface = host.surface
        surface.apply(geometry, open:page != nil, animated:false)
        surface.layoutSubtreeIfNeeded()
        host.panel.displayIfNeeded()
        func prepare(_ l: CALayer) {
            if l.delegate is NSView {
                l.contentsScale = 2
                l.setNeedsDisplay()
                l.displayIfNeeded()
            }
            for child in l.sublayers ?? [] { prepare(child) }
        }
        CATransaction.flush()
        let layer = surface.layer!
        prepare(layer)
        return draw(Int(bounds.width)*2,Int(bounds.height)*2) { c in
            c.translateBy(x:0,y:bounds.height*2)
            c.scaleBy(x:2,y:-2)
            layer.render(in:c)
        }
    }

    // The landscape is original vector artwork. The UI comes from real AppKit views.
    static let frame = CGRect(x:0,y:0,width:1600,height:690)
    static let axis: CGFloat = 1100
    static func dusk() -> CGImage {
        draw(Int(frame.width), Int(frame.height)) { c in
            func gradient(_ colors: [Int]) -> NSGradient {
                NSGradient(colors: colors.map { NSColor.ink($0) })!
            }
            gradient([0xffac78,0xd86975,0x73396c,0x35214d,0x101225]).draw(in:frame,angle:90)
            let halo = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  colors: [NSColor.ink(0xff945b,0.87).cgColor, NSColor.ink(0xff7368,0).cgColor] as CFArray,
                                  locations:nil)!
            let sun = CGPoint(x:545,y:205)
            c.drawRadialGradient(halo,startCenter:sun,startRadius:1,endCenter:sun,endRadius:465,options:[])
            c.setFillColor(NSColor.ink(0xffdea1).cgColor)
            c.fillEllipse(in:CGRect(x:sun.x-68,y:sun.y-68,width:136,height:136))
            for i in 1...93 {
                let x = CGFloat(i * 4423 % 1591), y = CGFloat(i * i * 951 % 380 + 310)
                let r = CGFloat(2+i%7)/6
                c.setFillColor(NSColor.ink(0xffedeb,CGFloat(2+i%5)/10).cgColor)
                c.fillEllipse(in:CGRect(x:x,y:y,width:2*r,height:2*r))
            }
            func ridge(_ start:CGFloat, _ curves:[[CGFloat]], _ low:Int, _ high:Int) {
                c.saveGState()
                c.move(to:.zero)
                c.addLine(to:CGPoint(x:0,y:start))
                for v in curves {
                    c.addCurve(to:CGPoint(x:v[4],y:v[5]), control1:CGPoint(x:v[0],y:v[1]),
                               control2:CGPoint(x:v[2],y:v[3]))
                }
                c.addLine(to:CGPoint(x:frame.width,y:0))
                c.closePath()
                let box = c.boundingBoxOfPath
                c.clip()
                gradient([low,high]).draw(in:box,angle:90)
                c.restoreGState()
            }
            ridge(262,[[244,340,425,111,694,205],[1040,322,1140,94,1600,280]],0x832a57,0xf57370)
            ridge(315,[[287,305,442,168,687,141],[1134,107,1321,274,1600,256]],0x6b1e51,0xca4974)
            ridge(264,[[236,193,448,102,727,125],[1067,190,1360,5,1600,164]],0x3f1741,0x9b376e)
            ridge(191,[[310,51,461,148,743,56],[1045,-21,1298,85,1600,204]],0x241334,0x64275c)
            ridge(78,[[330,202,598,17,871,30],[1229,56,1357,129,1600,63]],0x110f23,0x351635)
            let font = NSFont(name:"Baskerville-SemiBold",size:176) ?? .systemFont(ofSize:176)
            let word = NSAttributedString(string:"Nook",attributes:[
                .font:font,.kern:-5,.foregroundColor:NSColor.ink(0xfff6ed)])
            word.draw(at:CGPoint(x:105,y:frame.height-347))
            NSAttributedString(string:"FOR macOS",attributes:[
                .font:NSFont.systemFont(ofSize:26,weight:.medium),.kern:5.2,
                .foregroundColor:NSColor.ink(0xffefe2,0.86)]).draw(at:CGPoint(x:120,y:frame.height-384))
        }
    }

    static func composite(_ wallpaper: CGImage, _ panel: CGImage, compact: CGImage,
                          fraction: CGFloat = 1, alternate: CGImage? = nil, mix: CGFloat = 0) -> CGImage {
        draw(wallpaper.width,wallpaper.height) { c in
            c.draw(wallpaper,in:frame)
            let w = CGFloat(compact.width) + fraction * CGFloat(panel.width - compact.width)
            let h = CGFloat(compact.height) + fraction * CGFloat(panel.height - compact.height)
            let path = CGPath(roundedRect:CGRect(x:axis-w/2,y:frame.height-h,width:w,height:h+76),
                              cornerWidth:24+48*fraction,cornerHeight:24+48*fraction,transform:nil)
            c.saveGState()
            c.setShadow(offset:CGSize(width:0,height:-14),blur:50,color:NSColor.black.withAlphaComponent(0.52).cgColor)
            c.addPath(path)
            c.setFillColor(NSColor.black.cgColor)
            c.fillPath()
            c.restoreGState()
            c.addPath(path)
            c.clip()
            func place(_ image: CGImage, _ alpha: CGFloat) {
                c.setAlpha(alpha)
                c.draw(image, in:CGRect(x:axis-CGFloat(image.width)/2,y:frame.height-CGFloat(image.height),
                                       width:CGFloat(image.width),height:CGFloat(image.height)))
            }
            if fraction < 1 { place(compact,1-fraction) }
            if fraction > 0 { place(panel,fraction) }
            if let alternate { place(alternate,mix) }
        }
    }

    static func main() throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        NSApp.finishLaunching()
        NSApp.appearance = NSAppearance(named: .darkAqua)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("NookShowcase-" + UUID().uuidString)
        try FileManager.default.createDirectory(at:root, withIntermediateDirectories:false)
        defer { try? FileManager.default.removeItem(at:root) }
        let file = root.appendingPathComponent("tasks.json")
        let tasks = ["整理周末的旅行照片", "寄出明信片", "预订周五的车票"].enumerated().map {
            Todo(id:UUID(), title:$0.element, done:$0.offset == 2)
        }
        try JSONEncoder().encode(tasks).write(to:file)
        let store = Store(file:file)
        store.park(["山间日落.heic", "旅行手记.pdf", "冲扫清单.txt"].map { root.appendingPathComponent($0) })
        store.charge = HeadsetCharge(name:"Headphones",level:82)
        let media = Media()
        let g = Geometry(screen:CGRect(x:0,y:0,width:1440,height:900), menu:30,safe:0,left:nil,right:nil)
        let host = Island(geometry:g,store:store,media:media,inbox:CodexInbox(home:root))
        defer { host.tearDown() }
        media.receive(MediaSnapshot(title:"Afterglow",artist:"Dusk Parade",playing:true,cover:artwork(),
                                    time:PlaybackTime(duration:220,elapsed:94)))
        let board = Dashboard(owner:host)
        host.surface.addSubview(board)
        let tasksImage = snapshot(host,page:.todos,board:board)
        let shelfImage = snapshot(host,page:.shelf,board:board)
        let compact = snapshot(host,page:nil,board:board)
        let wallpaper = dusk()
        let hero = composite(wallpaper,tasksImage,compact:compact)
        try save(hero,"Nook")

        // 25 fps during transitions, with time to read each page.
        var sequence = "ffconcat version 1.0\n"
        var index = 0
        func add(_ frame: CGImage, hold: Double = 0.04) throws {
            let name = "frame\(index)"
            try save(frame,name)
            sequence += "file \(name).png\nduration \(hold)\n"
            index += 1
        }
        let shelf = composite(wallpaper,shelfImage,compact:compact)
        let closed = composite(wallpaper,tasksImage,compact:compact,fraction:0)
        try add(hero,hold:2.2)
        for i in 1...5 {
            let t = CGFloat(i)/6
            try add(composite(wallpaper,tasksImage,compact:compact,
                              alternate:shelfImage,mix:t*t*(3-2*t)))
        }
        try add(shelf,hold:2)
        for i in 1...6 {
            try add(composite(wallpaper,shelfImage,compact:compact,fraction:1-pow(CGFloat(i)/7,2)))
        }
        try add(closed,hold:1.2)
        for i in 1...8 {
            try add(composite(wallpaper,tasksImage,compact:compact,fraction:1-pow(1-CGFloat(i)/9,3)))
        }
        try add(hero)
        try sequence.write(to:URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("frames.txt"),
                           atomically:true,encoding:.utf8)
    }
}
