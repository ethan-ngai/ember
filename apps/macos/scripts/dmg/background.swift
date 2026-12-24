// Draws the background of the disk image window, at 1x and 2x in one TIFF:
//
//   swift background.swift <output.tiff>
//
// Light, although Ember is dark: Finder writes the names of the icons on top in black, also in dark mode.
import AppKit

// Has to match the window and the icons in settings.py.
let size = CGSize(width: 660, height: 400)
let iconY: CGFloat = 192
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func draw(in context: CGContext) {
    // From the top left, like Finder's coordinates.
    context.translateBy(x: 0, y: size.height)
    context.scaleBy(x: 1, y: -1)

    context.setFillColor(color(0xf7f5f4))
    context.fill(CGRect(origin: .zero, size: size))

    // The arrow fades in towards its tip.
    let left: CGFloat = 285, right: CGFloat = 375, head: CGFloat = 13
    let arrow = CGMutablePath()
    arrow.move(to: CGPoint(x: left, y: iconY))
    arrow.addLine(to: CGPoint(x: right, y: iconY))
    arrow.move(to: CGPoint(x: right - head, y: iconY - head))
    arrow.addLine(to: CGPoint(x: right, y: iconY))
    arrow.addLine(to: CGPoint(x: right - head, y: iconY + head))
    let stroke = arrow.copy(strokingWithWidth: 4, lineCap: .round, lineJoin: .round, miterLimit: 10)
    context.saveGState()
    context.addPath(stroke)
    context.clip()
    context.drawLinearGradient(
        CGGradient(colorsSpace: space, colors: [color(0xff6b29, 0), color(0xff6b29)] as CFArray, locations: [0, 0.6])!,
        start: CGPoint(x: left, y: 0), end: CGPoint(x: right, y: 0), options: .drawsAfterEndLocation)
    context.restoreGState()

    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
    let title = NSAttributedString(string: "Drag Ember into Applications", attributes: [
        .font: NSFont.systemFont(ofSize: 20, weight: .semibold), .foregroundColor: NSColor(cgColor: color(0x1d1c1b))!,
    ])
    title.draw(at: CGPoint(x: (size.width - title.size().width) / 2, y: 50))
}

let image = NSImage(size: size)
for scale in [1, 2] {
    let width = Int(size.width) * scale, height = Int(size.height) * scale
    let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
    draw(in: context)
    let bitmap = NSBitmapImageRep(cgImage: context.makeImage()!)
    bitmap.size = size
    image.addRepresentation(bitmap)
}
try image.tiffRepresentation(using: .lzw, factor: 0)!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
