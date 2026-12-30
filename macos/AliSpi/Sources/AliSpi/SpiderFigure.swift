import SwiftUI

/// The one drawing of the AliSpi spider: thin straight lines, three-part legs with a dot on every joint, a narrow faceted body.
/// Whoever moves a spider gives the feet, so it looks the same on the desktop, in Hunt, in the graph and in the intro.
enum SpiderFigure {
    struct Bone {
        let side: CGFloat  // -1 left, +1 right
        let pair: Int      // 0 front ... 3 back
        let hipFwd: CGFloat
        let hipSide: CGFloat
        let restFwd: CGFloat
        let restSide: CGFloat
        let l1: CGFloat
        let l2: CGFloat
        let group: Int     // the two groups step in turn
    }

    /// Eight legs spread like a fan, so they never cross.
    static let bones: [Bone] = {
        let half: [(hf: CGFloat, hs: CGFloat, rf: CGFloat, rs: CGFloat, l1: CGFloat, l2: CGFloat)] = [
            (6.4, 2.4, 52, 46, 39.5, 39.5), (3.4, 2.8, 14, 66, 39, 40), (0.2, 2.6, -26, 62, 39.5, 41), (-2.4, 1.6, -66, 41, 45, 46),
        ]
        return half.enumerated().flatMap { i, b in
            [-1.0, 1.0].map { (side: CGFloat) in
                Bone(side: side, pair: i, hipFwd: b.hf, hipSide: b.hs * side, restFwd: b.rf, restSide: b.rs * side,
                     l1: b.l1, l2: b.l2, group: (i == 0 || i == 2) == (side < 0) ? 0 : 1)
            }
        }
    }()

    struct Foot {
        var bone: Bone
        var pos: CGPoint
        var lift: CGFloat = 0  // 0 on the ground, 1 at the top of a step
    }

    enum Surface { case light, dark, unknown }

    struct Look {
        var style: SpiderStyle
        /// Ink on light, silver on dark. On the desktop, where anything can be below, silver with a dark edge.
        var surface: Surface
        var opacity: Double = 1
        var fangs: CGFloat = 0  // 0 closed, 1 wide open
    }

    static func draw(context: inout GraphicsContext, pos: CGPoint, heading: CGFloat, scale sc: CGFloat, feet: [Foot], sec: Double, look: Look) {
        let ink = look.style.line(onLight: look.surface == .light)
        let shell = Color(red: 0.055, green: 0.067, blue: 0.098)
        let edge = look.surface == .light ? Color.white.opacity(0.75) : Color(red: 0.02, green: 0.026, blue: 0.04).opacity(look.surface == .unknown ? 0.85 : 0.65)
        let place = CGAffineTransform(translationX: pos.x, y: pos.y).rotated(by: heading).scaledBy(x: sc, y: sc)
        let legs = feet.map { joints($0, place, sc) }

        context.drawLayer { layer in
            layer.opacity = look.opacity

            // The edge keeps the lines apart from the text and pictures below
            for p in legs {
                var leg = Path(); leg.addLines(p)
                layer.stroke(leg, with: .color(edge), style: StrokeStyle(lineWidth: 2.7 * sc, lineCap: .round, lineJoin: .round))
            }
            for p in legs {
                var upper = Path(); upper.addLines([p[0], p[1], p[2]])
                var lower = Path(); lower.addLines([p[2], p[3]])
                layer.stroke(upper, with: .color(ink), style: StrokeStyle(lineWidth: 1.15 * sc, lineCap: .round, lineJoin: .round))
                layer.stroke(lower, with: .color(ink), style: StrokeStyle(lineWidth: 0.85 * sc, lineCap: .round))
                for (i, r) in [(1, 1.25), (2, 1.05), (3, 0.95)] as [(Int, CGFloat)] {
                    layer.fill(dot(p[i], r * sc), with: .color(look.style.accent))
                }
            }

            for side in [-1.0, 1.0] as [CGFloat] {
                let tap = CGFloat(sin(sec * 5 + Double(side))) * 0.4
                var fang = Path()
                fang.addLines([
                    CGPoint(x: 9.4, y: side * 1.5),
                    CGPoint(x: 13.4 + tap, y: side * (2.7 + look.fangs * 2.4)),
                    CGPoint(x: 16.4 + tap + look.fangs, y: side * (1.3 + look.fangs * 2.8)),
                ])
                layer.stroke(fang.applying(place), with: .color(ink), style: StrokeStyle(lineWidth: 0.85 * sc, lineCap: .round, lineJoin: .round))
            }
            for shape in [abdomen, head] {
                let path = shape.applying(place)
                layer.stroke(path, with: .color(edge), style: StrokeStyle(lineWidth: 2.6 * sc, lineJoin: .miter))
                layer.fill(path, with: .color(shell))
                layer.stroke(path, with: .color(ink), style: StrokeStyle(lineWidth: 1.0 * sc, lineJoin: .miter))
            }
            for side in [-1.0, 1.0] as [CGFloat] {
                layer.fill(dot(CGPoint(x: 7.4, y: side * 1.35).applying(place), 0.8 * sc), with: .color(look.style.accent))
            }
            layer.fill(mark.applying(place), with: .color(look.style.accent))
        }
    }

    // MARK: - Shapes, looking along +x

    private static func dot(_ p: CGPoint, _ r: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
    }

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
    private static func joints(_ foot: Foot, _ place: CGAffineTransform, _ sc: CGFloat) -> [CGPoint] {
        func mix(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint { CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t) }
        let bone = foot.bone
        let hip = CGPoint(x: bone.hipFwd, y: bone.hipSide).applying(place)
        let l1 = bone.l1 * sc, l2 = bone.l2 * sc
        var end = CGPoint(x: foot.pos.x, y: foot.pos.y - foot.lift * 4 * sc)
        var dx = end.x - hip.x, dy = end.y - hip.y
        let far = max(0.001, hypot(dx, dy)), reach = (l1 + l2) * 0.97
        if far > reach {
            dx *= reach / far; dy *= reach / far
            end = CGPoint(x: hip.x + dx, y: hip.y + dy)
        }
        let d = max(4 * sc, min(far, reach))
        let bend = acos(max(-1, min(1, (l1 * l1 + d * d - l2 * l2) / (2 * l1 * d))))
        let angle = atan2(dy, dx) - bone.side * bend  // knees always point forward
        let knee = CGPoint(x: hip.x + cos(angle) * l1, y: hip.y + sin(angle) * l1)

        let low = mix(knee, end, 0.46), mid = mix(hip, end, 0.5)
        let len = max(0.001, hypot(low.x - mid.x, low.y - mid.y))
        let out = min(4.2 * sc, len * 0.5)
        return [hip, mix(hip, knee, 0.90), CGPoint(x: low.x + (low.x - mid.x) / len * out, y: low.y + (low.y - mid.y) / len * out), end]
    }
}

extension SpiderStyle {
    /// The colour of the lines themselves
    func line(onLight: Bool) -> Color {
        onLight ? tinted((0.055, 0.065, 0.095), by: 0.72) : tinted((0.80, 0.86, 0.95), by: 0.86)
    }

    /// The colour chosen in Options, for places without the engine
    static var saved: SpiderStyle { UserDefaults.standard.string(forKey: "spiderStyle").flatMap(SpiderStyle.init(rawValue:)) ?? .obsidian }
}
