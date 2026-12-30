import SwiftUI

/// The one drawing of the AliSpi spider: a round body with a mark on its back and tapered, softly bent legs.
/// Whoever moves a spider gives the joints, so it looks the same on the desktop, in Hunt, in the graph and in the intro.
enum SpiderFigure {
    struct Leg {
        var hip: CGPoint
        var knee: CGPoint
        var foot: CGPoint
        var lift: CGFloat = 0
    }

    struct Look {
        var style: SpiderStyle
        /// The surface under the spider; a dark one gets a light edge around the whole figure.
        var onLight: Bool
        var opacity: Double = 1
        /// 0 calm, 1 fangs wide open
        var fangs: CGFloat = 0
        /// Height above the surface: moves the shadow away
        var height: CGFloat = 0
    }

    static func draw(context: inout GraphicsContext, pos: CGPoint, heading: CGFloat, scale sc: CGFloat, legs: [Leg], sec: Double, look: Look) {
        let edge = look.style.tinted((0.80, 0.85, 0.95), by: 0.35)
        let body = look.style.tinted(look.onLight ? (0.055, 0.065, 0.095) : (0.15, 0.175, 0.245), by: 0.62)
        let limb = look.style.tinted(look.onLight ? (0.065, 0.075, 0.105) : (0.18, 0.21, 0.29), by: 0.52)
        let shine = look.style.tinted((0.42, 0.48, 0.62), by: 0.45)
        let breath = 1 + CGFloat(sin(sec * 2.6)) * 0.028

        context.drawLayer { layer in
            layer.opacity = look.opacity

            // One soft shadow under the body and a small touch under every foot that stands
            layer.drawLayer { shade in
                shade.translateBy(x: pos.x + (2 + look.height * 9) * sc, y: pos.y + (4 + look.height * 13) * sc)
                shade.rotate(by: .radians(heading))
                shade.scaleBy(x: 1, y: 0.62)
                let r = (27 + look.height * 6) * sc
                shade.fill(
                    Path(ellipseIn: CGRect(x: -7 * sc - r, y: -r, width: r * 2, height: r * 2)),
                    with: .radialGradient(
                        Gradient(colors: [.black.opacity(look.onLight ? 0.30 : 0.55), .black.opacity(0)]),
                        center: CGPoint(x: -7 * sc, y: 0), startRadius: 3 * sc, endRadius: r
                    )
                )
            }
            for leg in legs where leg.lift < 0.3 {
                let r = 1.7 * sc
                layer.fill(
                    Path(ellipseIn: CGRect(x: leg.foot.x - r, y: leg.foot.y - r * 0.4, width: r * 2, height: r * 1.3)),
                    with: .color(.black.opacity(look.onLight ? 0.12 : 0.30))
                )
            }

            let limbs = legs.map { limbPath($0, sc) }
            let place = CGAffineTransform(translationX: pos.x, y: pos.y).rotated(by: heading).scaledBy(x: sc, y: sc)
            let abdomen = abdomenPath(breath).applying(place)
            let head = headPath.applying(place)
            let mouth = mouthPaths(sec: sec, fangs: look.fangs).map { $0.applying(place) }

            // The edge goes under everything, so it follows the outline of the whole spider
            let edgeColor = GraphicsContext.Shading.color(edge.opacity(look.onLight ? 0.5 : 0.62))
            let edgeWidth = (look.onLight ? 0.8 : 1.15) * sc
            for path in limbs + [abdomen, head] {
                layer.stroke(path, with: edgeColor, style: StrokeStyle(lineWidth: edgeWidth, lineJoin: .round))
            }
            for path in mouth {
                layer.stroke(path, with: edgeColor, style: StrokeStyle(lineWidth: 1.45 * sc + edgeWidth * 0.8, lineCap: .round))
                layer.stroke(path, with: .color(limb), style: StrokeStyle(lineWidth: 1.45 * sc, lineCap: .round))
            }
            for path in limbs { layer.fill(path, with: .color(limb)) }

            func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y).applying(place) }
            // Light always falls from the top left of the screen, whichever way the spider looks
            func lit(_ p: CGPoint, _ d: CGFloat) -> CGPoint { CGPoint(x: p.x - d * sc, y: p.y - d * sc) }
            layer.fill(abdomen, with: .radialGradient(
                Gradient(colors: [shine, body]), center: lit(at(-14, 0), 3.4), startRadius: 0, endRadius: 9.5 * sc))
            layer.fill(head, with: .radialGradient(
                Gradient(colors: [shine, body]), center: lit(at(3.4, 0), 2.0), startRadius: 0, endRadius: 6 * sc))
            layer.fill(markPath.applying(place), with: .color(look.style.accent))

            for side in [-1.0, 1.0] as [CGFloat] {
                let eye = at(7.3, side * 2.15), r = 1.45 * sc
                layer.fill(Path(ellipseIn: CGRect(x: eye.x - r, y: eye.y - r, width: r * 2, height: r * 2)), with: .color(look.style.accent))
                let g = 0.5 * sc
                layer.fill(Path(ellipseIn: CGRect(x: eye.x - r * 0.3 - g, y: eye.y - r * 0.35 - g, width: g * 2, height: g * 2)), with: .color(.white.opacity(0.95)))
            }
        }
    }

    // MARK: - Shapes, looking along +x

    private static func abdomenPath(_ breath: CGFloat) -> Path {
        let w = 9.0 * breath
        var p = Path()
        p.move(to: CGPoint(x: -2.6, y: 0))
        p.addCurve(to: CGPoint(x: -14, y: -w), control1: CGPoint(x: -3.4, y: -5.6), control2: CGPoint(x: -8.2, y: -w))
        p.addCurve(to: CGPoint(x: -27, y: 0), control1: CGPoint(x: -21, y: -w), control2: CGPoint(x: -27, y: -4.4))
        p.addCurve(to: CGPoint(x: -14, y: w), control1: CGPoint(x: -27, y: 4.4), control2: CGPoint(x: -21, y: w))
        p.addCurve(to: CGPoint(x: -2.6, y: 0), control1: CGPoint(x: -8.2, y: w), control2: CGPoint(x: -3.4, y: 5.6))
        p.closeSubpath()
        return p
    }

    private static let headPath: Path = {
        var p = Path()
        p.move(to: CGPoint(x: -3.6, y: 0))
        p.addCurve(to: CGPoint(x: 3, y: -5.2), control1: CGPoint(x: -3.6, y: -3.4), control2: CGPoint(x: -0.8, y: -5.2))
        p.addCurve(to: CGPoint(x: 9.4, y: 0), control1: CGPoint(x: 6.8, y: -5.2), control2: CGPoint(x: 9.4, y: -3.4))
        p.addCurve(to: CGPoint(x: 3, y: 5.2), control1: CGPoint(x: 9.4, y: 3.4), control2: CGPoint(x: 6.8, y: 5.2))
        p.addCurve(to: CGPoint(x: -3.6, y: 0), control1: CGPoint(x: -0.8, y: 5.2), control2: CGPoint(x: -3.6, y: 3.4))
        p.closeSubpath()
        return p
    }()

    /// The hourglass everyone knows from the report and the icon
    private static let markPath: Path = {
        var p = Path()
        p.move(to: CGPoint(x: -7.2, y: 0))
        p.addLine(to: CGPoint(x: -10.8, y: -3.3))
        p.addLine(to: CGPoint(x: -13.8, y: -1.0))
        p.addLine(to: CGPoint(x: -17.8, y: -3.4))
        p.addLine(to: CGPoint(x: -22, y: 0))
        p.addLine(to: CGPoint(x: -17.8, y: 3.4))
        p.addLine(to: CGPoint(x: -13.8, y: 1.0))
        p.addLine(to: CGPoint(x: -10.8, y: 3.3))
        p.closeSubpath()
        return p
    }()

    private static func mouthPaths(sec: Double, fangs: CGFloat) -> [Path] {
        [-1.0, 1.0].map { (side: CGFloat) in
            let tap = CGFloat(sin(sec * 5 + Double(side))) * 0.7
            var p = Path()
            p.move(to: CGPoint(x: 8.0, y: side * 2.4))
            p.addQuadCurve(
                to: CGPoint(x: 13.6 + tap + fangs * 2, y: side * (2.7 + fangs * 2.2)),
                control: CGPoint(x: 11.6, y: side * (4.4 + fangs * 2.6))
            )
            return p
        }
    }

    /// A leg as one tapered shape: thick at the body, a rounded knee, a fine tip.
    private static func limbPath(_ leg: Leg, _ sc: CGFloat) -> Path {
        func mix(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint { CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t) }
        func bezier(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint, _ t: CGFloat) -> CGPoint {
            let ab = mix(a, b, t), bc = mix(b, c, t), cd = mix(c, d, t)
            return mix(mix(ab, bc, t), mix(bc, cd, t), t)
        }
        // Straight out of the body, then one smooth bend over the knee; the tip curves outwards, so the leg stands
        let start = mix(leg.hip, leg.knee, 0.5)
        let over = mix(leg.hip, leg.knee, 1.12)
        let mid = mix(leg.hip, leg.foot, 0.5)
        let low = mix(leg.knee, leg.foot, 0.42)
        let belly = CGPoint(x: low.x + (low.x - mid.x) * 0.22, y: low.y + (low.y - mid.y) * 0.22)
        var line: [CGPoint] = [leg.hip, mix(leg.hip, start, 0.5)]
        for i in 0...13 { line.append(bezier(start, over, belly, leg.foot, CGFloat(i) / 13)) }

        var left: [CGPoint] = [], right: [CGPoint] = []
        for (i, p) in line.enumerated() {
            let a = line[max(0, i - 1)], b = line[min(line.count - 1, i + 1)]
            let len = max(0.001, hypot(b.x - a.x, b.y - a.y))
            let n = CGPoint(x: -(b.y - a.y) / len, y: (b.x - a.x) / len)
            let t = CGFloat(i) / CGFloat(line.count - 1)
            let w = (0.30 + 1.22 * pow(1 - t, 0.8)) * sc
            left.append(CGPoint(x: p.x + n.x * w, y: p.y + n.y * w))
            right.append(CGPoint(x: p.x - n.x * w, y: p.y - n.y * w))
        }
        var path = Path()
        path.addLines(left + right.reversed())
        path.closeSubpath()
        return path
    }
}
