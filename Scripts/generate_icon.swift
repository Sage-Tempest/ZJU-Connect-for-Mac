import AppKit
import CoreGraphics

let args = CommandLine.arguments
guard args.count >= 2 else {
    fputs("Usage: swift generate_icon.swift <output_png_path>\n", stderr)
    exit(1)
}
let outPath = args[1]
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
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

let fullRect = NSRect(x: 0, y: 0, width: size, height: size)
NSColor.clear.setFill()
fullRect.fill()

// macOS Big Sur+ icon inset & rounded squircle
let inset: CGFloat = 96
let cardRect = NSRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
let radius: CGFloat = 185
let cardPath = NSBezierPath(roundedRect: cardRect, xRadius: radius, yRadius: radius)

// Subtle drop shadow
let shadow = NSShadow()
shadow.shadowColor = NSColor(calibratedWhite: 0, alpha: 0.28)
shadow.shadowOffset = NSSize(width: 0, height: -18)
shadow.shadowBlurRadius = 32
shadow.set()

// Deep ZJU Blue Gradient
let gradient = NSGradient(colors: [
    NSColor(calibratedRed: 0.01, green: 0.22, blue: 0.52, alpha: 1.0),
    NSColor(calibratedRed: 0.04, green: 0.44, blue: 0.80, alpha: 1.0),
    NSColor(calibratedRed: 0.09, green: 0.58, blue: 0.88, alpha: 1.0)
])!
gradient.draw(in: cardPath, angle: -45)

// Reset shadow for inner artwork
let noShadow = NSShadow()
noShadow.set()

// Subtle inner highlight border
NSColor(calibratedWhite: 1.0, alpha: 0.22).setStroke()
cardPath.lineWidth = 6
cardPath.stroke()

// Draw crisp geometric globe/network + shield badge using SF Symbol
let symbolConfig = NSImage.SymbolConfiguration(pointSize: 420, weight: .medium)
if let symbol = NSImage(systemSymbolName: "network.badge.shield.half.filled", accessibilityDescription: nil)?
    .withSymbolConfiguration(symbolConfig) {
    let tinted = NSImage(size: symbol.size)
    tinted.lockFocus()
    NSColor.white.set()
    let symRect = NSRect(origin: .zero, size: symbol.size)
    symbol.draw(in: symRect, from: .zero, operation: .sourceOver, fraction: 1.0)
    symRect.fill(using: .sourceAtop)
    tinted.unlockFocus()

    let targetW = tinted.size.width
    let targetH = tinted.size.height
    let drawRect = NSRect(
        x: (size - targetW) / 2.0,
        y: (size - targetH) / 2.0 + 36,
        width: targetW,
        height: targetH
    )
    tinted.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 0.96)
}

// Small subtle "ZJU" badge at bottom of card
let attrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 92, weight: .bold),
    .foregroundColor: NSColor(calibratedWhite: 1.0, alpha: 0.92),
    .kern: 10
]
let title = NSAttributedString(string: "ZJU", attributes: attrs)
let textSize = title.size()
title.draw(at: NSPoint(x: (size - textSize.width) / 2.0, y: inset + 68))

NSGraphicsContext.restoreGraphicsState()

guard let pngData = rep.representation(using: .png, properties: [:]) else {
    fputs("Failed to encode PNG\n", stderr)
    exit(1)
}
try pngData.write(to: URL(fileURLWithPath: outPath))
print("Generated icon PNG at \(outPath)")
