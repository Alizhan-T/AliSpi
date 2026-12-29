#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

// Renders a crisp 1024x1024 macOS app icon for Arachnid:
// Bold geometric letter "A" with a glowing dark portal inside, and a neon wireframe spider emerging out of it!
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

let cardPath = CGPath(roundedRect: cardRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
ctx.saveGState()
ctx.addPath(cardPath)
ctx.clip()

// 1. Deep obsidian cyber gradient background
let bgColors = [
    CGColor(red: 0.08, green: 0.10, blue: 0.17, alpha: 1.0),
    CGColor(red: 0.025, green: 0.032, blue: 0.065, alpha: 1.0),
] as CFArray
if let grad = CGGradient(colorsSpace: cs, colors: bgColors, locations: [0.0, 1.0]) {
    ctx.drawLinearGradient(grad, start: CGPoint(x: 512, y: 940), end: CGPoint(x: 512, y: 80), options: [])
}

// 2. Subtle radial web behind the letter A
let webCenter = CGPoint(x: 470, y: 495)
ctx.setStrokeColor(CGColor(red: 0.13, green: 0.85, blue: 0.95, alpha: 0.11))
ctx.setLineWidth(3)
for r in [165.0, 290.0, 415.0] as [CGFloat] {
    ctx.strokeEllipse(in: CGRect(x: webCenter.x - r, y: webCenter.y - r, width: r * 2, height: r * 2))
}
for i in 0..<8 {
    let a = CGFloat(i) * (.pi / 4.0)
    ctx.move(to: webCenter)
    ctx.addLine(to: CGPoint(x: webCenter.x + cos(a) * 440, y: webCenter.y + sin(a) * 440))
}
ctx.strokePath()

// 3. Soft neon pink portal glow radiating from inside the A's inner aperture
let portalCenter = CGPoint(x: 470, y: 455)
let portalGlowColors = [
    CGColor(red: 1.0, green: 0.18, blue: 0.48, alpha: 0.42),
    CGColor(red: 0.13, green: 0.85, blue: 0.95, alpha: 0.12),
    CGColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 0.0),
] as CFArray
if let aura = CGGradient(colorsSpace: cs, colors: portalGlowColors, locations: [0.0, 0.45, 1.0]) {
    ctx.drawRadialGradient(aura, startCenter: portalCenter, startRadius: 15, endCenter: portalCenter, endRadius: 340, options: [])
}

// 4. Giant bold architectural letter "A" (high contrast, ultra-readable in Dock!)
// Coordinates in CoreGraphics (origin bottom-left, y grows UP)
let aPath = CGMutablePath()
// Outer silhouette of bold geometric "A" (slightly left of center so spider emerges to top-right!)
aPath.move(to: CGPoint(x: 425, y: 825))   // Top-left apex
aPath.addLine(to: CGPoint(x: 515, y: 825)) // Top-right apex
aPath.addLine(to: CGPoint(x: 745, y: 215)) // Bottom-right outer foot
aPath.addLine(to: CGPoint(x: 625, y: 215)) // Bottom-right inner foot
aPath.addLine(to: CGPoint(x: 572, y: 365)) // Right inner crossbar bottom
aPath.addLine(to: CGPoint(x: 368, y: 365)) // Left inner crossbar bottom
aPath.addLine(to: CGPoint(x: 315, y: 215)) // Bottom-left inner foot
aPath.addLine(to: CGPoint(x: 195, y: 215)) // Bottom-left outer foot
aPath.closeSubpath()

// Inner triangular aperture of "A" (cutout via even-odd fill)
aPath.move(to: CGPoint(x: 470, y: 690))
aPath.addLine(to: CGPoint(x: 398, y: 465))
aPath.addLine(to: CGPoint(x: 542, y: 465))
aPath.closeSubpath()

// Drop shadow under "A"
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 32, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.65))
ctx.addPath(aPath)
ctx.setFillColor(CGColor(red: 0.92, green: 0.95, blue: 1.0, alpha: 1.0))
ctx.fillPath(using: .evenOdd)
ctx.restoreGState()

// Metallic silver-white to cool cyan gradient fill inside "A"
ctx.saveGState()
ctx.addPath(aPath)
ctx.clip(using: .evenOdd)
let letterColors = [
    CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0),
    CGColor(red: 0.80, green: 0.88, blue: 0.96, alpha: 1.0),
    CGColor(red: 0.58, green: 0.70, blue: 0.86, alpha: 1.0),
] as CFArray
if let lGrad = CGGradient(colorsSpace: cs, colors: letterColors, locations: [0.0, 0.55, 1.0]) {
    ctx.drawLinearGradient(lGrad, start: CGPoint(x: 320, y: 830), end: CGPoint(x: 620, y: 210), options: [])
}
ctx.restoreGState()

// Glowing inner portal core tucked cleanly under the A's crossbar (where the spider climbs OUT from!)
let hatchCenter = CGPoint(x: 470, y: 342)
ctx.setFillColor(CGColor(red: 0.02, green: 0.025, blue: 0.05, alpha: 0.94))
ctx.fillEllipse(in: CGRect(x: hatchCenter.x - 58, y: hatchCenter.y - 36, width: 116, height: 72))
ctx.setStrokeColor(CGColor(red: 1.0, green: 0.18, blue: 0.48, alpha: 0.9))
ctx.setLineWidth(5)
ctx.strokeEllipse(in: CGRect(x: hatchCenter.x - 58, y: hatchCenter.y - 36, width: 116, height: 72))

// 5. Neon Wireframe Spider LITERALLY CRAWLING OUT OF THE LETTER "A" (angled up-right!)
let neonPink = CGColor(red: 1.0, green: 0.18, blue: 0.48, alpha: 1.0)
let neonCyan = CGColor(red: 0.13, green: 0.85, blue: 0.95, alpha: 1.0)
let neonAmber = CGColor(red: 0.98, green: 0.76, blue: 0.18, alpha: 1.0)
let white = CGColor(red: 1, green: 1, blue: 1, alpha: 1)

// Spider centered right as it emerges over the right leg & crossbar of "A"
ctx.saveGState()
ctx.translateBy(x: 590, y: 492)
ctx.scaleBy(x: 0.84, y: 0.84)
ctx.rotate(by: -0.58) // Angled boldly climbing out toward upper-right!

// Drop shadow of spider over the letter "A"
ctx.setShadow(offset: CGSize(width: 4, height: -10), blur: 18, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.75))

// Silk dragline trailing from spider abdomen back into the A's inner portal!
ctx.setStrokeColor(CGColor(red: 0.13, green: 0.85, blue: 0.95, alpha: 0.8))
ctx.setLineWidth(6)
ctx.setLineDash(phase: 0, lengths: [14, 14])
ctx.move(to: CGPoint(x: 0, y: -130))
ctx.addLine(to: CGPoint(x: 0, y: -260))
ctx.strokePath()
ctx.setLineDash(phase: 0, lengths: [])

// 8 articulated wireframe spider legs gripping onto & reaching off the "A"
let legs: [(hip: CGPoint, knee: CGPoint, foot: CGPoint)] = [
    // Front pair (reaching forward/outward)
    (CGPoint(x: -32, y: 44),  CGPoint(x: -145, y: 155), CGPoint(x: -215, y: 265)),
    (CGPoint(x:  32, y: 44),  CGPoint(x:  145, y: 155), CGPoint(x:  215, y: 265)),
    // Mid-front pair (gripping the A edges)
    (CGPoint(x: -38, y: 16),  CGPoint(x: -185, y: 78),  CGPoint(x: -265, y: 15)),
    (CGPoint(x:  38, y: 16),  CGPoint(x:  185, y: 78),  CGPoint(x:  265, y: 15)),
    // Mid-rear pair
    (CGPoint(x: -36, y: -14), CGPoint(x: -175, y: -48), CGPoint(x: -255, y: -145)),
    (CGPoint(x:  36, y: -14), CGPoint(x:  175, y: -48), CGPoint(x:  255, y: -145)),
    // Rear pair (pushing off the portal inside the A)
    (CGPoint(x: -28, y: -42), CGPoint(x: -125, y: -145), CGPoint(x: -185, y: -245)),
    (CGPoint(x:  28, y: -42), CGPoint(x:  125, y: -145), CGPoint(x:  185, y: -245)),
]

ctx.setLineCap(.round)
ctx.setLineJoin(.round)

for leg in legs {
    // Neon outer glow
    ctx.setStrokeColor(CGColor(red: 1.0, green: 0.18, blue: 0.48, alpha: 0.42))
    ctx.setLineWidth(20)
    ctx.move(to: leg.hip)
    ctx.addLine(to: leg.knee)
    ctx.addLine(to: leg.foot)
    ctx.strokePath()

    // Sharp hot-pink wireframe leg
    ctx.setStrokeColor(neonPink)
    ctx.setLineWidth(9)
    ctx.move(to: leg.hip)
    ctx.addLine(to: leg.knee)
    ctx.addLine(to: leg.foot)
    ctx.strokePath()

    // White knee node
    ctx.setFillColor(white)
    ctx.fillEllipse(in: CGRect(x: leg.knee.x - 11, y: leg.knee.y - 11, width: 22, height: 22))

    // Cyan tarsus tip node
    ctx.setFillColor(neonCyan)
    ctx.fillEllipse(in: CGRect(x: leg.foot.x - 9, y: leg.foot.y - 9, width: 18, height: 18))
}

// Wireframe diamond abdomen
let abd = CGMutablePath()
abd.move(to: CGPoint(x: 0, y: 12))
abd.addLine(to: CGPoint(x: -54, y: -66))
abd.addLine(to: CGPoint(x: 0, y: -158))
abd.addLine(to: CGPoint(x: 54, y: -66))
abd.closeSubpath()

ctx.setFillColor(CGColor(red: 0.04, green: 0.05, blue: 0.10, alpha: 0.96))
ctx.addPath(abd)
ctx.fillPath()
ctx.setStrokeColor(neonPink)
ctx.setLineWidth(11)
ctx.addPath(abd)
ctx.strokePath()

// Amber cyber spine
ctx.setStrokeColor(neonAmber)
ctx.setLineWidth(7)
ctx.move(to: CGPoint(x: 0, y: -130))
ctx.addLine(to: CGPoint(x: 0, y: 78))
ctx.strokePath()

// Wireframe head
let headRect = CGRect(x: -46, y: 12, width: 92, height: 86)
ctx.setFillColor(CGColor(red: 0.05, green: 0.07, blue: 0.12, alpha: 0.98))
ctx.fillEllipse(in: headRect)
ctx.setStrokeColor(neonPink)
ctx.setLineWidth(10)
ctx.strokeEllipse(in: headRect)

// 4 glowing spider eyes
for (ex, ey, r) in [(-18.0, 74.0, 10.0), (18.0, 74.0, 10.0), (-34.0, 60.0, 6.5), (34.0, 60.0, 6.5)] as [(CGFloat, CGFloat, CGFloat)] {
    ctx.setFillColor(CGColor(red: 0.13, green: 0.85, blue: 0.95, alpha: 0.5))
    ctx.fillEllipse(in: CGRect(x: ex - r * 1.9, y: ey - r * 1.9, width: r * 3.8, height: r * 3.8))
    ctx.setFillColor(white)
    ctx.fillEllipse(in: CGRect(x: ex - r, y: ey - r, width: r * 2, height: r * 2))
}

ctx.restoreGState()
ctx.restoreGState()

// Crisp macOS hairline outer border
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.18))
ctx.setLineWidth(6)
ctx.addPath(cardPath)
ctx.strokePath()

guard let image = ctx.makeImage() else { exit(1) }
let rep = NSBitmapImageRep(cgImage: image)
guard let pngData = rep.representation(using: .png, properties: [:]) else { exit(1) }
try pngData.write(to: URL(fileURLWithPath: outPath))
print("✓ Generated Letter-A Spider icon PNG at \(outPath)")
