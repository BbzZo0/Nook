import AppKit

// Shared by the app and the standalone icon generator.
extension NSColor {
    static func ink(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: alpha)
    }
    static let mainInk = ink(0xF5F5F5)
    static let quietInk = ink(0xFFFFFF, 0.62)
}
