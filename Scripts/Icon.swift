import AppKit

@main
struct Icon {
    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        for n in [16, 32, 128, 256, 512] {
            for scale in 1...2 {
                let size = n * scale
                let bmp = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bmp)
                let width = CGFloat(size)
                let shadow = NSShadow()
                shadow.shadowColor = .ink(0x000000, 0.36)
                shadow.shadowOffset = NSSize(width: 0, height: -width * 0.018)
                shadow.shadowBlurRadius = width * 0.03
                let frame = NSRect(x: 0, y: 0, width: width, height: width).insetBy(dx: width*0.098, dy: width*0.098)
                NSGraphicsContext.saveGraphicsState()
                shadow.set()
                NSColor.black.setFill()
                NSBezierPath(roundedRect: frame, xRadius: frame.width*0.24, yRadius: frame.width*0.24).fill()
                NSGraphicsContext.restoreGraphicsState()
                let body = NSBezierPath(roundedRect: frame, xRadius: frame.width*0.24, yRadius: frame.width*0.24)
                NSGradient(colors: [.ink(0x020202), .ink(0x111111), .ink(0x393939)])?.draw(in: body, angle: 68)
                NSColor.white.withAlphaComponent(0.30).setStroke()
                body.lineWidth = width * 0.007
                body.stroke()
                let inset = frame.insetBy(dx: frame.width*0.135, dy: frame.height*0.359)
                let glass = NSBezierPath(roundedRect: inset, xRadius: inset.height*0.42, yRadius: inset.height*0.42)
                NSGradient(colors: [.ink(0x030303), .ink(0x010101), .ink(0x333333)])?.draw(in: glass, angle: 85)
                NSColor.white.withAlphaComponent(0.72).setStroke()
                glass.lineWidth = width*0.011
                glass.stroke()
                NSGraphicsContext.restoreGraphicsState()
                let suffix = scale == 2 ? "@2x" : ""
                let file = root.appendingPathComponent("icon_\(n)x\(n)\(suffix).png")
                try bmp.representation(using: .png, properties: [:])!.write(to: file)
            }
        }
    }
}
