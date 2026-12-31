#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

// Renders a crisp 1024x1024 macOS app icon for AliSpi:
// a bold letter "A" and the spider of the app on it, dark on the letter and silver outside.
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

// 1. Dark background
let bgColors = [
    CGColor(red: 0.08, green: 0.10, blue: 0.17, alpha: 1.0),
    CGColor(red: 0.025, green: 0.032, blue: 0.065, alpha: 1.0),
] as CFArray
if let grad = CGGradient(colorsSpace: cs, colors: bgColors, locations: [0.0, 1.0]) {
    ctx.drawLinearGradient(grad, start: CGPoint(x: 512, y: 940), end: CGPoint(x: 512, y: 80), options: [])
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

// The spider of the app: ink where it crosses the letter, silver outside of it
let legs: [[CGPoint]] = [[CGPoint(x: 2.40, y: 6.40),CGPoint(x: 7.64, y: 41.56),CGPoint(x: 25.91, y: 54.96),CGPoint(x: 46.00, y: 57.00)],[CGPoint(x: -2.40, y: 6.40),CGPoint(x: -6.11, y: 41.76),CGPoint(x: -24.79, y: 50.49),CGPoint(x: -46.00, y: 47.00)],[CGPoint(x: 2.80, y: 3.40),CGPoint(x: 28.81, y: 26.97),CGPoint(x: 50.36, y: 23.18),CGPoint(x: 66.00, y: 9.00)],[CGPoint(x: -2.80, y: 3.40),CGPoint(x: -25.88, y: 29.84),CGPoint(x: -48.23, y: 29.81),CGPoint(x: -66.00, y: 19.00)],[CGPoint(x: 2.60, y: 0.20),CGPoint(x: 36.08, y: 12.14),CGPoint(x: 53.84, y: -0.65),CGPoint(x: 62.00, y: -21.00)],[CGPoint(x: -2.60, y: 0.20),CGPoint(x: -37.92, y: 4.25),CGPoint(x: -55.24, y: -10.91),CGPoint(x: -62.00, y: -31.00)],[CGPoint(x: 1.60, y: -2.40),CGPoint(x: 36.62, y: -22.74),CGPoint(x: 44.51, y: -48.00),CGPoint(x: 41.00, y: -71.00)],[CGPoint(x: -1.60, y: -2.40),CGPoint(x: -40.44, y: -13.88),CGPoint(x: -47.14, y: -37.10),CGPoint(x: -41.00, y: -61.00)]]
func outline(_ half: [(CGFloat, CGFloat)]) -> CGPath {
    let p = CGMutablePath()
    p.addLines(between: half.map { CGPoint(x: -$0.1, y: $0.0) } + half.reversed().map { CGPoint(x: $0.1, y: $0.0) })
    p.closeSubpath()
    return p
}
let red = CGColor(red: 0.90, green: 0.10, blue: 0.24, alpha: 1)
func drawSpider(_ ink: CGColor, _ shell: CGColor) {
    ctx.saveGState()
    ctx.translateBy(x: 585, y: 505); ctx.rotate(by: -0.5); ctx.scaleBy(x: 4.3, y: 4.3)
    ctx.setLineCap(.round); ctx.setLineJoin(.round); ctx.setStrokeColor(ink); ctx.setLineWidth(3.0)
    for l in legs { ctx.addLines(between: l); ctx.strokePath() }
    ctx.setLineWidth(2.6 * 0.8)
    for side in [-1.0, 1.0] as [CGFloat] { ctx.addLines(between: [CGPoint(x: side * 1.7, y: 9.4), CGPoint(x: side * 3.2, y: 13.6), CGPoint(x: side * 1.5, y: 17)]); ctx.strokePath() }
    ctx.setFillColor(red)
    for l in legs { for (p, r) in [(l[1], 2.5), (l[2], 2.2), (l[3], 1.9)] as [(CGPoint, CGFloat)] { ctx.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)) } }
    ctx.setLineJoin(.miter)
    for half in [[(-3.2, 1.4), (-8, 5.0), (-15.5, 5.8), (-29, 0)], [(10, 2.1), (5.2, 4.2), (-0.6, 3.6), (-3.2, 1.4)]] as [[(CGFloat, CGFloat)]] {
        ctx.addPath(outline(half)); ctx.setFillColor(shell); ctx.setStrokeColor(ink); ctx.setLineWidth(1.5); ctx.drawPath(using: .fillStroke)
    }
    ctx.setFillColor(red); ctx.addPath(outline([(-7.4, 0), (-11.2, 2.3), (-13.4, 0.9), (-16.6, 2.3), (-22.6, 0)])); ctx.fillPath()
    ctx.restoreGState()
}
let ink = CGColor(red: 0.05, green: 0.06, blue: 0.09, alpha: 1), silver = CGColor(red: 0.84, green: 0.89, blue: 0.97, alpha: 1)
drawSpider(silver, ink)
ctx.saveGState(); ctx.addPath(aPath); ctx.clip(using: .evenOdd); 
ctx.setFillColor(CGColor(red: 0.95, green: 0.97, blue: 1, alpha: 1)); ctx.fill(rect)
drawSpider(ink, ink)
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
