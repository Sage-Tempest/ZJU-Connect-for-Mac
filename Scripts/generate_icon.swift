import AppKit
import CoreGraphics

let args = CommandLine.arguments
guard args.count >= 2 else {
    fputs("Usage: swift generate_icon.swift <output_png_path> [source_image_path]\n", stderr)
    exit(1)
}
let outPath = args[1]
let sourceImagePath: String? = args.count >= 3 ? args[2] : nil
let size: CGFloat = 1024

guard let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: Int(size),
    pixelsHigh: Int(size),
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
) else {
    fputs("Failed to create bitmap\n", stderr)
    exit(1)
}

NSGraphicsContext.saveGraphicsState()
let gfxCtx = NSGraphicsContext(bitmapImageRep: rep)
NSGraphicsContext.current = gfxCtx
gfxCtx?.imageInterpolation = .high

let fullRect = NSRect(x: 0, y: 0, width: size, height: size)
NSColor.clear.setFill()
fullRect.fill()

// macOS Big Sur / Tahoe standard app icon squircle metrics (1024x1024 canvas, 832x832 artwork, 186pt radius)
let inset: CGFloat = 96
let cardRect = NSRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
let radius: CGFloat = 186
let cardPath = NSBezierPath(roundedRect: cardRect, xRadius: radius, yRadius: radius)

// Standard subtle macOS icon drop shadow
let shadow = NSShadow()
shadow.shadowColor = NSColor(calibratedWhite: 0, alpha: 0.30)
shadow.shadowOffset = NSSize(width: 0, height: -16)
shadow.shadowBlurRadius = 28
shadow.set()

NSColor(calibratedRed: 0.14, green: 0.22, blue: 0.56, alpha: 1.0).setFill()
cardPath.fill()

// Reset shadow before drawing clipped artwork
let noShadow = NSShadow()
noShadow.set()

if let srcPath = sourceImagePath, let srcImage = NSImage(contentsOfFile: srcPath) {
    NSGraphicsContext.saveGraphicsState()
    cardPath.addClip()

    // Aspect-fill into the squircle cleanly
    let imgSize = srcImage.size
    let scale = max(cardRect.width / max(1, imgSize.width), cardRect.height / max(1, imgSize.height))
    let drawW = imgSize.width * scale
    let drawH = imgSize.height * scale
    let drawRect = NSRect(
        x: cardRect.midX - drawW / 2.0,
        y: cardRect.midY - drawH / 2.0,
        width: drawW,
        height: drawH
    )
    srcImage.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
    NSGraphicsContext.restoreGraphicsState()

    // Subtle Liquid Glass specular rim around the squircle edge
    NSGraphicsContext.saveGraphicsState()
    cardPath.addClip()
    let rimPath = NSBezierPath(roundedRect: cardRect.insetBy(dx: 3, dy: 3), xRadius: radius - 3, yRadius: radius - 3)
    NSColor(calibratedWhite: 1.0, alpha: 0.32).setStroke()
    rimPath.lineWidth = 6
    rimPath.stroke()
    NSGraphicsContext.restoreGraphicsState()
} else {
    // Fallback gradient + symbol if source image is missing
    let gradient = NSGradient(colors: [
        NSColor(calibratedRed: 0.01, green: 0.22, blue: 0.52, alpha: 1.0),
        NSColor(calibratedRed: 0.04, green: 0.44, blue: 0.80, alpha: 1.0),
        NSColor(calibratedRed: 0.09, green: 0.58, blue: 0.88, alpha: 1.0)
    ])!
    gradient.draw(in: cardPath, angle: -45)
}

NSGraphicsContext.restoreGraphicsState()

guard let pngData = rep.representation(using: .png, properties: [:]) else {
    fputs("Failed to encode PNG\n", stderr)
    exit(1)
}
try pngData.write(to: URL(fileURLWithPath: outPath))
print("Generated icon PNG at \(outPath)")
