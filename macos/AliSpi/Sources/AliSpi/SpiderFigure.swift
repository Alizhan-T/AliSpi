import SwiftUI

/// The one drawing of the AliSpi spider: thin straight lines, three-part legs with a dot on every joint, a narrow faceted body.
/// Whoever moves a spider gives the joints, so it looks the same on the desktop, in Hunt, in the graph and in the intro.
enum SpiderFigure {
    struct Leg {
        var hip: CGPoint
        var knee: CGPoint
        var foot: CGPoint
        var lift: CGFloat = 0
    }

    enum Build { case line, blade }

    struct Look {
        var style: SpiderStyle
        /// The surface under the spider: ink on light, silver on dark.
        var onLight: Bool
        var build: Build = .line
        var opacity: Double = 1
    }

    static func draw(context: inout GraphicsContext, pos: CGPoint, heading: CGFloat, scale sc: CGFloat, legs: [Leg], sec: Double, look: Look) {
        let ink = look.style.line(onLight: look.onLight)
        let fill = look.onLight ? Color(red: 0.055, green: 0.065, blue: 0.095) : Color(red: 0.07, green: 0.085, blue: 0.12)
        let accent = look.style.accent
        let joint = StrokeStyle(lineWidth: 1.0 * sc, lineCap: .round, lineJoin: .miter)

        context.drawLayer { layer in
            layer.opacity = look.opacity
            let place = CGAffineTransform(translationX: pos.x, y: pos.y).rotated(by: heading).scaledBy(x: sc, y: sc)

            for leg in legs {
                let p = joints(leg, sc)
                switch look.build {
                case .line:
                    var upper = Path(); upper.addLines([p[0], p[1], p[2]])
                    var lower = Path(); lower.addLines([p[2], p[3]])
                    layer.stroke(upper, with: .color(ink), style: StrokeStyle(lineWidth: 1.15 * sc, lineCap: .round, lineJoin: .round))
                    layer.stroke(lower, with: .color(ink), style: StrokeStyle(lineWidth: 0.85 * sc, lineCap: .round))
                case .blade:
                    let shape = blade(p, sc)
                    if !look.onLight { layer.stroke(shape, with: .color(ink.opacity(0.85)), style: StrokeStyle(lineWidth: 0.9 * sc, lineJoin: .round)) }
                    layer.fill(shape, with: .color(look.onLight ? ink : fill))
                }
                for (i, r) in [(1, 1.25), (2, 1.05), (3, 0.95)] as [(Int, CGFloat)] {
                    if look.build == .blade && i == 3 { continue }
                    layer.fill(Path(ellipseIn: CGRect(x: p[i].x - r * sc, y: p[i].y - r * sc, width: r * 2 * sc, height: r * 2 * sc)), with: .color(accent))
                }
            }

            for shape in [abdomen, head] {
                let path = shape.applying(place)
                layer.fill(path, with: .color(fill))
                layer.stroke(path, with: .color(ink), style: joint)
            }
            for side in [-1.0, 1.0] as [CGFloat] {
                var fang = Path()
                fang.addLines([CGPoint(x: 9.4, y: side * 1.5), CGPoint(x: 13.4, y: side * 2.7), CGPoint(x: 16.4, y: side * 1.3)])
                layer.stroke(fang.applying(place), with: .color(ink), style: StrokeStyle(lineWidth: 0.85 * sc, lineCap: .round, lineJoin: .round))
                let eye = CGPoint(x: 7.4, y: side * 1.35).applying(place), r = 0.8 * sc
                layer.fill(Path(ellipseIn: CGRect(x: eye.x - r, y: eye.y - r, width: r * 2, height: r * 2)), with: .color(accent))
            }
            layer.fill(mark.applying(place), with: .color(accent))
        }
    }

    // MARK: - Shapes, looking along +x

    private static func polygon(_ half: [(CGFloat, CGFloat)]) -> Path {
        var p = Path()
        p.addLines(half.map { CGPoint(x: $0.0, y: -$0.1) } + half.reversed().map { CGPoint(x: $0.0, y: $0.1) })
        p.closeSubpath()
        return p
    }

    private static let abdomen = polygon([(-3.2, 1.0), (-8.0, 3.7), (-15.5, 4.1), (-27, 0)])
    private static let head = polygon([(9.6, 1.5), (5.2, 3.1), (-0.6, 2.7), (-3.2, 1.0)])
    private static let mark = polygon([(-8.2, 0), (-11.2, 1.35), (-13.4, 0.45), (-16.2, 1.35), (-20.4, 0)])

    /// Hip, two joints and the foot: the second bend is what makes a leg look like a leg and not like a stick.
    private static func joints(_ leg: Leg, _ sc: CGFloat) -> [CGPoint] {
        func mix(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint { CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t) }
        let low = mix(leg.knee, leg.foot, 0.46), mid = mix(leg.hip, leg.foot, 0.5)
        let len = max(0.001, hypot(low.x - mid.x, low.y - mid.y))
        let out = CGPoint(x: low.x + (low.x - mid.x) / len * 4.2 * sc, y: low.y + (low.y - mid.y) / len * 4.2 * sc)
        return [leg.hip, mix(leg.hip, leg.knee, 0.90), out, leg.foot]
    }

    private static func blade(_ p: [CGPoint], _ sc: CGFloat) -> Path {
        let widths: [CGFloat] = [1.25, 1.0, 0.68, 0.12]
        var left: [CGPoint] = [], right: [CGPoint] = []
        for i in p.indices {
            let a = p[max(0, i - 1)], b = p[min(p.count - 1, i + 1)]
            let len = max(0.001, hypot(b.x - a.x, b.y - a.y)), w = widths[i] * sc
            left.append(CGPoint(x: p[i].x - (b.y - a.y) / len * w, y: p[i].y + (b.x - a.x) / len * w))
            right.append(CGPoint(x: p[i].x + (b.y - a.y) / len * w, y: p[i].y - (b.x - a.x) / len * w))
        }
        var path = Path()
        path.addLines(left + right.reversed())
        path.closeSubpath()
        return path
    }
}

extension SpiderStyle {
    /// The colour of the lines themselves
    func line(onLight: Bool) -> Color {
        onLight ? tinted((0.055, 0.065, 0.095), by: 0.72) : tinted((0.80, 0.86, 0.95), by: 0.86)
    }
}
