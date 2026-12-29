#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

// Renders a crisp 1024x1024 macOS app icon for Arachnid (obsidian squircle + cyber web + neon wireframe spider)
guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_icon.swift <output_png_path>\n", stderr)
    exit(1)
}
let outPath = CommandLine.arguments[1]
let size = 1024
let cs = CGColorSpaceCreateDeviceRGB()

guard let ctx = CGContext(
    data: nil,
    width: size,
    height: size,
    bitsPerComponent: 8,
    bytesPerRow: size * 4,
    space: cs,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else {
    exit(1)
}

let rect = CGRect(x: 0, y: 0, width: size, height: size)
let pad: CGFloat = 86
let cardRect = rect.insetBy(dx: pad, dy: pad)
let radius: CGFloat = 200

// Rounded macOS icon squircle clip
let cardPath = CGPath(roundedRect: cardRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
ctx.saveGState()
ctx.addPath(cardPath)
ctx.clip()

// Deep obsidian radial/linear gradient background
let bgColors = [
    CGColor(red: 0.08, green: 0.10, blue: 0.18, alpha: 1.0),
    CGColor(red: 0.03, green: 0.04, blue: 0.08, alpha: 1.0),
] as CFArray
if let grad = CGGradient(colorsSpace: cs, colors: bgColors, locations: [0.0, 1.0]) {
    ctx.drawLinearGradient(
        grad,
        start: CGPoint(x: 512, y: 940),
        end: CGPoint(x: 512, y: 80),
        options: []
    )
}

// Subtle cyber radar web rings
let center = CGPoint(x: 512, y: 512)
ctx.setStrokeColor(CGColor(red: 0.13, green: 0.85, blue: 0.95, alpha: 0.14))
ctx.setLineWidth(3)
for r in [140.0, 250.0, 360.0] as [CGFloat] {
    ctx.strokeEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
}

// Radial web spokes
for i in 0..<8 {
    let a = CGFloat(i) * (.pi / 4.0)
    ctx.move(to: center)
    ctx.addLine(to: CGPoint(x: center.x + cos(a) * 410, y: center.y + sin(a) * 410))
}
ctx.strokePath()

// Subtle pink aura behind spider
let auraColors = [
    CGColor(red: 1.0, green: 0.18, blue: 0.48, alpha: 0.34),
    CGColor(red: 1.0, green: 0.18, blue: 0.48, alpha: 0.0),
] as CFArray
if let aura = CGGradient(colorsSpace: cs, colors: auraColors, locations: [0.0, 1.0]) {
    ctx.drawRadialGradient(aura, startCenter: center, startRadius: 20, endCenter: center, endRadius: 320, options: [])
}

let neonPink = CGColor(red: 1.0, green: 0.20, blue: 0.50, alpha: 1.0)
let neonCyan = CGColor(red: 0.13, green: 0.85, blue: 0.95, alpha: 1.0)
let neonAmber = CGColor(red: 0.98, green: 0.76, blue: 0.18, alpha: 1.0)
let white = CGColor(red: 1, green: 1, blue: 1, alpha: 1)

// 8 Articulated Neon Wireframe Spider Legs
let legPairs: [(hip: CGPoint, knee: CGPoint, foot: CGPoint)] = [
    // Front pair (reaching up)
    (CGPoint(x: 472, y: 560), CGPoint(x: 335, y: 695), CGPoint(x: 245, y: 815)),
    (CGPoint(x: 552, y: 560), CGPoint(x: 689, y: 695), CGPoint(x: 779, y: 815)),
    // Upper-mid pair
    (CGPoint(x: 462, y: 525), CGPoint(x: 280, y: 605), CGPoint(x: 185, y: 535)),
    (CGPoint(x: 562, y: 525), CGPoint(x: 744, y: 605), CGPoint(x: 839, y: 535)),
    // Lower-mid pair
    (CGPoint(x: 465, y: 485), CGPoint(x: 285, y: 445), CGPoint(x: 200, y: 335)),
    (CGPoint(x: 559, y: 485), CGPoint(x: 739, y: 445), CGPoint(x: 824, y: 335)),
    // Hind pair
    (CGPoint(x: 476, y: 448), CGPoint(x: 350, y: 320), CGPoint(x: 275, y: 195)),
    (CGPoint(x: 548, y: 448), CGPoint(x: 674, y: 320), CGPoint(x: 749, y: 195)),
]

ctx.setLineCap(.round)
ctx.setLineJoin(.round)

for leg in legPairs {
    // Soft glow stroke
    ctx.setStrokeColor(CGColor(red: 1.0, green: 0.18, blue: 0.48, alpha: 0.32))
    ctx.setLineWidth(28)
    ctx.move(to: leg.hip)
    ctx.addLine(to: leg.knee)
    ctx.addLine(to: leg.foot)
    ctx.strokePath()

    // Crisp neon core
    ctx.setStrokeColor(neonPink)
    ctx.setLineWidth(11)
    ctx.move(to: leg.hip)
    ctx.addLine(to: leg.knee)
    ctx.addLine(to: leg.foot)
    ctx.strokePath()

    // Glowing white knee node
    ctx.setFillColor(white)
    ctx.fillEllipse(in: CGRect(x: leg.knee.x - 13, y: leg.knee.y - 13, width: 26, height: 26))

    // Cyan tip node
    ctx.setFillColor(neonCyan)
    ctx.fillEllipse(in: CGRect(x: leg.foot.x - 11, y: leg.foot.y - 11, width: 22, height: 22))
}

// Diamond wireframe abdomen (bottom)
let abd = CGMutablePath()
abd.move(to: CGPoint(x: 512, y: 505))
abd.addLine(to: CGPoint(x: 446, y: 405))
abd.addLine(to: CGPoint(x: 512, y: 275))
abd.addLine(to: CGPoint(x: 578, y: 405))
abd.closeSubpath()

ctx.setFillColor(CGColor(red: 0.04, green: 0.05, blue: 0.10, alpha: 0.94))
ctx.addPath(abd)
ctx.fillPath()
ctx.setStrokeColor(neonPink)
ctx.setLineWidth(12)
ctx.addPath(abd)
ctx.strokePath()

// Inner amber spine
ctx.setStrokeColor(neonAmber)
ctx.setLineWidth(7)
ctx.move(to: CGPoint(x: 512, y: 315))
ctx.addLine(to: CGPoint(x: 512, y: 590))
ctx.strokePath()

// Head circle (top)
let headRect = CGRect(x: 454, y: 510, width: 116, height: 108)
ctx.setFillColor(CGColor(red: 0.05, green: 0.07, blue: 0.12, alpha: 0.96))
ctx.fillEllipse(in: headRect)
ctx.setStrokeColor(neonPink)
ctx.setLineWidth(11)
ctx.strokeEllipse(in: headRect)

// 4 glowing cyber eyes
for (ex, ey, r) in [(490.0, 588.0, 12.0), (534.0, 588.0, 12.0), (470.0, 570.0, 8.0), (554.0, 570.0, 8.0)] as [(CGFloat, CGFloat, CGFloat)] {
    ctx.setFillColor(CGColor(red: 0.13, green: 0.85, blue: 0.95, alpha: 0.45))
    ctx.fillEllipse(in: CGRect(x: ex - r * 1.9, y: ey - r * 1.9, width: r * 3.8, height: r * 3.8))
    ctx.setFillColor(white)
    ctx.fillEllipse(in: CGRect(x: ex - r, y: ey - r, width: r * 2, height: r * 2))
}

ctx.restoreGState()

// Crisp outer hairline border
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.18))
ctx.setLineWidth(6)
ctx.addPath(cardPath)
ctx.strokePath()

guard let image = ctx.makeImage() else { exit(1) }
let rep = NSBitmapImageRep(cgImage: image)
guard let pngData = rep.representation(using: .png, properties: [:]) else { exit(1) }
try pngData.write(to: URL(fileURLWithPath: outPath))
print("✓ Generated icon PNG at \(outPath)")
