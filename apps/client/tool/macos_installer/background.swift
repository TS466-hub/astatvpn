import AppKit

let width = 720
let height = 380

func color(_ rgb: UInt32, alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255,
            green: CGFloat((rgb >> 8) & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: alpha)
}

func surface(_ rgb: UInt32, in rect: NSRect, radius: CGFloat = 0, border: UInt32? = nil) {
    let shape = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    color(rgb).setFill()
    shape.fill()
    if let border {
        color(border).setStroke()
        shape.stroke()
    }
}

func label(_ value: String, x: CGFloat, y: CGFloat, size: CGFloat, tint: UInt32, weight: NSFont.Weight = .regular) {
    let attributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.monospacedSystemFont(ofSize: size, weight: weight),
        .foregroundColor: color(tint),
    ]
    (value as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: attributes)
}

func line(_ start: NSPoint, _ end: NSPoint, tint: UInt32, width: CGFloat = 1) {
    let path = NSBezierPath()
    path.move(to: start)
    path.line(to: end)
    path.lineWidth = width
    path.lineCapStyle = .round
    color(tint).setStroke()
    path.stroke()
}

func arrow(x: CGFloat, y: CGFloat, length: CGFloat, tint: UInt32, down: Bool = false) {
    let start = NSPoint(x: x, y: y)
    let end = NSPoint(x: x + (down ? 0 : length), y: y + (down ? length : 0))
    let wing1 = NSPoint(x: end.x - (down ? 6 : 9), y: end.y - (down ? 9 : 6))
    let wing2 = NSPoint(x: end.x + (down ? 6 : -9), y: end.y + (down ? -9 : 6))
    line(start, end, tint: tint, width: 2)
    line(wing1, end, tint: tint, width: 2)
    line(wing2, end, tint: tint, width: 2)
}

func slot(x: CGFloat, y: CGFloat, tint: UInt32, border: UInt32, width: CGFloat = 144) {
    surface(tint, in: NSRect(x: x - width / 2, y: y - 58, width: width, height: 133), radius: 11, border: border)
    // Finder draws its own dark file names over image backgrounds.
    surface(0xBFC5CF, in: NSRect(x: x - 59, y: y + 39, width: 118, height: 25), radius: 5)
}

func draw(_ style: String, bounds: NSRect) {
    switch style {
    case "terminal":
        surface(0x08090B, in: bounds)
        hands?.draw(in: NSRect(x: 0, y: 144, width: width, height: 295), from: .zero,
                    operation: .screen, fraction: 0.43, respectFlipped: true, hints: nil)
        label("[ ASTAT ]", x: 42, y: 26, size: 13, tint: 0xAAB4C3, weight: .semibold)
        label("Установка AstatVPN", x: 42, y: 53, size: 32, tint: 0xF2F3F4, weight: .bold)
        label("Перетащите AstatVPN в «Программы»", x: 42, y: 103, size: 16, tint: 0xB5BBC7)
        line(NSPoint(x: 42, y: 145), NSPoint(x: 678, y: 145), tint: 0x323740)
        slot(x: 190, y: 244, tint: 0x13161B, border: 0x343D48)
        slot(x: 530, y: 244, tint: 0x13161B, border: 0x343D48)
        arrow(x: 283, y: 244, length: 154, tint: 0xA6C8F9)
    case "orbit":
        surface(0x0A101B, in: bounds)
        surface(0x101B31, in: NSRect(x: 0, y: 0, width: 225, height: 380))
        for offset in [0, 16, 32, 48] {
            let value = CGFloat(offset)
            let ring = NSBezierPath(ovalIn: NSRect(x: -66 + value, y: 141 + value, width: 291 - 2 * value, height: 214 - 2 * value))
            color(offset == 0 ? 0x335384 : 0x223A5C).setStroke()
            ring.stroke()
        }
        surface(0x8FB8FB, in: NSRect(x: 181, y: 181, width: 6, height: 6), radius: 3)
        label("ASTAT VPN", x: 32, y: 38, size: 18, tint: 0xD8E5F8, weight: .semibold)
        label("Установка AstatVPN", x: 259, y: 41, size: 27, tint: 0xF2F5FA, weight: .bold)
        label("Перетащите приложение", x: 259, y: 89, size: 16, tint: 0xB4C1D8)
        label("в папку «Программы»", x: 259, y: 114, size: 16, tint: 0xB4C1D8)
        slot(x: 355, y: 247, tint: 0x142037, border: 0x304569, width: 134)
        slot(x: 601, y: 247, tint: 0x142037, border: 0x304569, width: 134)
        arrow(x: 441, y: 247, length: 74, tint: 0x8FB8FB)
    default:
        surface(0x141414, in: bounds)
        surface(0x202020, in: NSRect(x: 408, y: 0, width: 312, height: 380))
        line(NSPoint(x: 408, y: 0), NSPoint(x: 408, y: 380), tint: 0x393939)
        label("ASTAT", x: 46, y: 42, size: 15, tint: 0xB5B5B5, weight: .semibold)
        label("Установка", x: 46, y: 98, size: 37, tint: 0xF4F4F4, weight: .bold)
        label("AstatVPN", x: 46, y: 143, size: 37, tint: 0xF4F4F4, weight: .bold)
        label("Перетащите AstatVPN", x: 46, y: 219, size: 17, tint: 0xCACACA)
        label("в «Программы»", x: 46, y: 246, size: 17, tint: 0xCACACA)
        slot(x: 564, y: 100, tint: 0x2C2C2C, border: 0x525252, width: 158)
        slot(x: 564, y: 269, tint: 0x2C2C2C, border: 0x525252, width: 158)
        arrow(x: 564, y: 184, length: 22, tint: 0xDADADA, down: true)
    }
}

let style = CommandLine.arguments[1]
let destination = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
let hands: NSImage?
if style == "terminal" {
    let artwork = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../../../app/public/hands-mask.png").standardizedFileURL
    guard let image = NSImage(contentsOf: artwork) else { fatalError("Could not load artwork: \(artwork.path)") }
    hands = image
} else {
    hands = nil
}
let bounds = NSRect(x: 0, y: 0, width: width, height: height)
let image = NSImage(size: bounds.size, flipped: true) { rect in
    draw(style, bounds: rect)
    return true
}

guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width * 2, pixelsHigh: height * 2,
                                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                    bytesPerRow: 0, bitsPerPixel: 0),
      let context = NSGraphicsContext(bitmapImageRep: bitmap),
      let destinationImage = CGImageDestinationCreateWithURL(destination.appendingPathComponent("background.png") as CFURL,
                                                             "public.png" as CFString, 1, nil) else {
    fatalError("Could not create background bitmap")
}
bitmap.size = bounds.size
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = context
context.cgContext.scaleBy(x: 2, y: 2)
image.draw(in: bounds)
NSGraphicsContext.restoreGraphicsState()
CGImageDestinationAddImage(destinationImage, bitmap.cgImage!, [kCGImagePropertyDPIWidth: 144, kCGImagePropertyDPIHeight: 144] as CFDictionary)
guard CGImageDestinationFinalize(destinationImage) else { fatalError("Could not save background bitmap") }
