#!/usr/bin/env swift
//
// Renders the Steady Up app icon: original geometric ascending progression bars + upward arrow
// on the app's indigo→violet gradient.
//
//   swift tools/generate_icon.swift
//
import AppKit
import Foundation

let size: CGFloat = 1024

// Draw into an explicit 1024×1024 bitmap. `NSImage.lockFocus()` alone inherits the display's
// backing scale, which silently produces a 2048px file on a Retina Mac — the icon slot demands
// exactly 1024.
let bitmap = NSBitmapImageRep(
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
)!
bitmap.size = NSSize(width: size, height: size)

NSGraphicsContext.saveGraphicsState()
let ctx = NSGraphicsContext(bitmapImageRep: bitmap)!
NSGraphicsContext.current = ctx
let cg = ctx.cgContext

// The app's identity: indigo → violet diagonal gradient.
let gradient = NSGradient(
    starting: NSColor(srgbRed: 0.372, green: 0.329, blue: 0.980, alpha: 1),   // #5F54FA
    ending: NSColor(srgbRed: 0.596, green: 0.345, blue: 0.941, alpha: 1)      // #9858F0
)!
gradient.draw(in: NSRect(x: 0, y: 0, width: size, height: size), angle: -60)

// Subtle radial highlight near top-center for depth.
let colorSpace = CGColorSpaceCreateDeviceRGB()
let glowColors = [
    CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.16),
    CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.0),
] as CFArray
if let radial = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0]) {
    cg.drawRadialGradient(
        radial,
        startCenter: CGPoint(x: size * 0.5, y: size * 0.78),
        startRadius: 0,
        endCenter: CGPoint(x: size * 0.5, y: size * 0.78),
        endRadius: size * 0.55,
        options: []
    )
}

// Geometric motif: three ascending rounded progression bars (double-progression staircase)
// paired with a crisp rising arrow sweeping above them.
// Apple's icon grid keeps key glyphs comfortably within the central ~62% of the canvas.
let baseY: CGFloat = 204
let barWidth: CGFloat = 132
let barGap: CGFloat = 68
let totalWidth = barWidth * 3 + barGap * 2
let startX = (size - totalWidth) / 2
let cornerRadius: CGFloat = 34

let barHeights: [CGFloat] = [190, 325, 460]
let barAlphas: [CGFloat] = [0.78, 0.90, 1.0]

// Soft drop shadow behind foreground bars + arrow.
cg.saveGState()
cg.setShadow(
    offset: CGSize(width: 0, height: -14),
    blur: 28,
    color: CGColor(srgbRed: 0.12, green: 0.08, blue: 0.38, alpha: 0.28)
)

for (i, h) in barHeights.enumerated() {
    let x = startX + CGFloat(i) * (barWidth + barGap)
    let rect = CGRect(x: x, y: baseY, width: barWidth, height: h)
    let path = NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius)
    NSColor(white: 1.0, alpha: barAlphas[i]).setFill()
    path.fill()
}

// Rising trend arrow above the bars (from left bar top-left up to right bar top-center).
let arrowLine = NSBezierPath()
arrowLine.lineWidth = 44
arrowLine.lineCapStyle = .round
arrowLine.lineJoinStyle = .round

let pStart = CGPoint(x: startX + barWidth * 0.42, y: baseY + barHeights[0] + 132)
let pEnd = CGPoint(x: startX + totalWidth - barWidth * 0.42, y: baseY + barHeights[2] + 148)
arrowLine.move(to: pStart)
arrowLine.line(to: pEnd)

NSColor.white.setStroke()
arrowLine.stroke()

// Arrowhead at pEnd aligned with the shaft angle.
let angle = atan2(pEnd.y - pStart.y, pEnd.x - pStart.x)
let headLength: CGFloat = 86
let spread: CGFloat = .pi / 5.2

let headPath = NSBezierPath()
headPath.lineWidth = 44
headPath.lineCapStyle = .round
headPath.lineJoinStyle = .round

let leftWing = CGPoint(
    x: pEnd.x - headLength * cos(angle - spread),
    y: pEnd.y - headLength * sin(angle - spread)
)
let rightWing = CGPoint(
    x: pEnd.x - headLength * cos(angle + spread),
    y: pEnd.y - headLength * sin(angle + spread)
)
headPath.move(to: leftWing)
headPath.line(to: pEnd)
headPath.line(to: rightWing)
headPath.stroke()

cg.restoreGState()
NSGraphicsContext.restoreGraphicsState()

guard let png = bitmap.representation(using: .png, properties: [:]) else {
    fputs("Failed to encode PNG\n", stderr)
    exit(1)
}

let out = "Resources/Assets.xcassets/AppIcon.appiconset/icon-1024.png"
try png.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")
