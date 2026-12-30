import SwiftUI

/// Colours the user can choose for the spider. Obsidian is the original look.
enum SpiderStyle: String, CaseIterable, Identifiable {
    case obsidian, ruby, amber, emerald, sapphire, violet, ghost

    var id: String { rawValue }

    private var tint: (Double, Double, Double)? {
        switch self {
        case .obsidian: return nil
        case .ruby: return (0.92, 0.16, 0.26)
        case .amber: return (0.98, 0.62, 0.10)
        case .emerald: return (0.13, 0.80, 0.46)
        case .sapphire: return (0.20, 0.52, 1.0)
        case .violet: return (0.66, 0.36, 0.98)
        case .ghost: return (0.86, 0.90, 0.97)
        }
    }

    /// Eyes and the mark on the back
    var accent: Color {
        switch self {
        case .ruby: return Color(red: 1.0, green: 0.84, blue: 0.30)
        case .amber, .emerald, .obsidian: return Color(red: 0.87, green: 0.12, blue: 0.25)
        case .sapphire: return Color(red: 1.0, green: 0.62, blue: 0.10)
        case .violet: return Color(red: 0.30, green: 0.95, blue: 0.75)
        case .ghost: return Color(red: 0.95, green: 0.16, blue: 0.30)
        }
    }

    var swatch: Color { tint.map { Color(red: $0.0, green: $0.1, blue: $0.2) } ?? Color(red: 0.09, green: 0.10, blue: 0.14) }

    func title(ru: Bool) -> String {
        switch self {
        case .obsidian: return ru ? "Обсидиан" : "Obsidian"
        case .ruby: return ru ? "Рубин" : "Ruby"
        case .amber: return ru ? "Янтарь" : "Amber"
        case .emerald: return ru ? "Изумруд" : "Emerald"
        case .sapphire: return ru ? "Сапфир" : "Sapphire"
        case .violet: return ru ? "Аметист" : "Violet"
        case .ghost: return ru ? "Призрак" : "Ghost"
        }
    }

    func tinted(_ base: (Double, Double, Double), by amount: Double) -> Color {
        guard let t = tint else { return Color(red: base.0, green: base.1, blue: base.2) }
        let k = 1 - amount
        return Color(red: base.0 * k + t.0 * amount, green: base.1 * k + t.1 * amount, blue: base.2 * k + t.2 * amount)
    }
}

struct PredLegSpec {
    let side: CGFloat
    let hf: CGFloat
    let hs: CGFloat
    let rf: CGFloat
    let rs: CGFloat
    let l1: CGFloat
    let l2: CGFloat
    let grp: Int
}

struct PredLegState {
    let spec: PredLegSpec
    var pos: CGPoint
    var start: CGPoint
    var target: CGPoint
    var stepping: Bool = false
    var stepT: CGFloat = 0
    var lift: CGFloat = 0
}

struct PredSpiderRig {
    var pos: CGPoint
    var vel: CGPoint = .zero
    var heading: CGFloat
    let scale: CGFloat
    var z: CGFloat = 0
    var probe: CGFloat = 0
    var legs: [PredLegState]

    // Approved razor-slender, large predatory proportions (Black Widow / Huntsman silhouette)
    static let specs: [PredLegSpec] = [
        PredLegSpec(side: -1, hf:  7.5, hs: -2.2, rf:  72, rs: -26, l1: 47, l2: 46, grp: 0),
        PredLegSpec(side:  1, hf:  7.5, hs:  2.2, rf:  72, rs:  26, l1: 47, l2: 46, grp: 1),
        PredLegSpec(side: -1, hf:  3.0, hs: -2.8, rf:  26, rs: -66, l1: 44, l2: 43, grp: 1),
        PredLegSpec(side:  1, hf:  3.0, hs:  2.8, rf:  26, rs:  66, l1: 44, l2: 43, grp: 0),
        PredLegSpec(side: -1, hf: -2.0, hs: -2.8, rf: -22, rs: -58, l1: 40, l2: 39, grp: 0),
        PredLegSpec(side:  1, hf: -2.0, hs:  2.8, rf: -22, rs:  58, l1: 40, l2: 39, grp: 1),
        PredLegSpec(side: -1, hf: -6.5, hs: -2.2, rf: -68, rs: -30, l1: 48, l2: 47, grp: 1),
        PredLegSpec(side:  1, hf: -6.5, hs:  2.2, rf: -68, rs:  30, l1: 48, l2: 47, grp: 0),
    ]

    init(pos: CGPoint, heading: CGFloat, scale: CGFloat) {
        self.pos = pos
        self.heading = heading
        self.scale = scale
        self.legs = Self.specs.map { sp in
            let p = Self.l2w(pos, heading, sp.rf * scale, sp.rs * scale)
            return PredLegState(spec: sp, pos: p, start: p, target: p)
        }
    }

    static func l2w(_ p: CGPoint, _ h: CGFloat, _ fwd: CGFloat, _ side: CGFloat) -> CGPoint {
        let c = cos(h), s = sin(h)
        return CGPoint(x: p.x + c * fwd - s * side, y: p.y + s * fwd + c * side)
    }

    mutating func teleport(to p: CGPoint, heading h: CGFloat) {
        pos = p
        heading = h
        vel = .zero
        for i in legs.indices {
            let sp = legs[i].spec
            let pt = Self.l2w(p, h, sp.rf * scale, sp.rs * scale)
            legs[i].pos = pt
            legs[i].start = pt
            legs[i].target = pt
            legs[i].stepping = false
            legs[i].stepT = 0
            legs[i].lift = 0
        }
    }

    @discardableResult
    mutating func moveTo(_ tx: CGFloat, _ ty: CGFloat, maxSpeed: CGFloat, dt: CGFloat, sec: Double, zTarget: CGFloat = 0, lookAt: CGPoint? = nil) -> CGFloat {
        let dx = tx - pos.x
        let dy = ty - pos.y
        let dist = hypot(dx, dy)
        let desiredSpeed = min(maxSpeed, dist * 8.5)
        let ux: CGFloat = dist > 0.5 ? dx / dist : 0
        let uy: CGFloat = dist > 0.5 ? dy / dist : 0
        let blend = min(1, dt * 16)
        vel.x += (ux * desiredSpeed - vel.x) * blend
        vel.y += (uy * desiredSpeed - vel.y) * blend
        pos.x += vel.x * dt
        pos.y += vel.y * dt
        z += (zTarget - z) * min(1, dt * 10)

        let spd = hypot(vel.x, vel.y)
        var desiredH = heading
        if let look = lookAt {
            desiredH = atan2(look.y - pos.y, look.x - pos.x)
        } else if spd > 14 {
            desiredH = atan2(vel.y, vel.x)
        }
        var dh = desiredH - heading
        while dh > .pi { dh -= .pi * 2 }
        while dh < -.pi { dh += .pi * 2 }
        heading += dh * min(1, dt * 14)

        let stepDur = max(0.044, min(0.094, 0.086 - spd * 0.00004))
        let thresh = 23 * scale
        var grpBusy = [false, false]
        for l in legs where l.stepping { grpBusy[l.spec.grp] = true }

        for i in legs.indices {
            let sp = legs[i].spec
            let probeF: CGFloat = (i < 2 && probe > 0)
                ? CGFloat(sin(sec * 13 + Double(i) * 2.5)) * 9.5 * scale * probe
                : 0
            let ideal = Self.l2w(pos, heading, sp.rf * scale + probeF, sp.rs * scale)
            let leadX = max(-24 * scale, min(24 * scale, vel.x * 0.052))
            let leadY = max(-24 * scale, min(24 * scale, vel.y * 0.052))

            if legs[i].stepping {
                let tBlend = min(1, dt * 24)
                legs[i].target.x += (ideal.x + leadX - legs[i].target.x) * tBlend
                legs[i].target.y += (ideal.y + leadY - legs[i].target.y) * tBlend
                legs[i].stepT += dt / stepDur
                let k = min(1, legs[i].stepT)
                let e = k * k * (3 - 2 * k)
                legs[i].pos.x = legs[i].start.x + (legs[i].target.x - legs[i].start.x) * e
                legs[i].pos.y = legs[i].start.y + (legs[i].target.y - legs[i].start.y) * e
                legs[i].lift = sin(k * .pi)
                if legs[i].stepT >= 1 {
                    legs[i].stepping = false
                    legs[i].lift = 0
                    legs[i].pos = legs[i].target
                }
            } else {
                let err = hypot(legs[i].pos.x - ideal.x, legs[i].pos.y - ideal.y)
                if err > thresh * 1.55 || (err > thresh && !grpBusy[1 - sp.grp]) {
                    legs[i].stepping = true
                    legs[i].stepT = 0
                    legs[i].start = legs[i].pos
                    legs[i].target = CGPoint(x: ideal.x + leadX, y: ideal.y + leadY)
                    grpBusy[sp.grp] = true
                }
            }

            // Hard anatomical reach clamp: no leg can EVER stretch or detach behind the spider!
            let hip = Self.l2w(pos, heading, sp.hf * scale, sp.hs * scale)
            let maxReach = (sp.l1 + sp.l2) * scale * 0.94
            let rdx = legs[i].pos.x - hip.x
            let rdy = legs[i].pos.y - hip.y
            let rd = hypot(rdx, rdy)
            if rd > maxReach {
                legs[i].pos.x = hip.x + (rdx / rd) * maxReach
                legs[i].pos.y = hip.y + (rdy / rd) * maxReach
            }
        }
        return dist
    }
}

/// The one place that draws the slender predatory spider inside the window.
enum SpiderRenderer {
    static func draw(context: inout GraphicsContext, spider: PredSpiderRig, sec: Double, onLightSurface: Bool, style: SpiderStyle, lift: Double = 0) {
        let sc = spider.scale * (1 + spider.z * 0.16)
        let px = spider.pos.x
        let py = spider.pos.y
        let z = spider.z

        // Precompute clamped anatomical joints once
        struct JointGeom {
            let l: PredLegState
            let hip: CGPoint
            let knee: CGPoint
            let ankle: CGPoint
            let foot: CGPoint
        }

        let geoms: [JointGeom] = spider.legs.map { l in
            let sp = l.spec
            let hip = PredSpiderRig.l2w(spider.pos, spider.heading, sp.hf * sc, sp.hs * sc)
            var foot = l.pos
            let maxR = (sp.l1 + sp.l2) * sc * 0.96
            let rdx = foot.x - hip.x, rdy = foot.y - hip.y
            let rd = hypot(rdx, rdy)
            if rd > maxR {
                foot = CGPoint(x: hip.x + (rdx / rd) * maxR, y: hip.y + (rdy / rd) * maxR)
            }
            let knee = solve2Bone(hip: hip, foot: foot, l1: sp.l1 * sc, l2: sp.l2 * sc, bendSign: -sp.side)
            let ankle = CGPoint(
                x: knee.x + (foot.x - knee.x) * 0.60,
                y: knee.y + (foot.y - knee.y) * 0.60 - 3.0 * sc
            )
            return JointGeom(l: l, hip: hip, knee: knee, ankle: ankle, foot: foot)
        }

        // 1. Tight subtle contact shadows (never looks like extra legs!)
        let shX = (2.8 + z * 14) * sc
        let shY = (4.6 + z * 18) * sc
        let shAlpha: Double = onLightSurface ? 0.11 : 0.36

        for g in geoms {
            let fo = (g.l.lift * 3.5 + z * 12) * sc
            let ko = (4.8 + g.l.lift * 3.5 + z * 14) * sc
            var sh = Path()
            sh.move(to: CGPoint(x: g.hip.x + shX * 0.6, y: g.hip.y + shY * 0.6))
            sh.addLine(to: CGPoint(x: g.knee.x + ko * 0.45, y: g.knee.y + ko * 0.65))
            sh.addLine(to: CGPoint(x: g.foot.x + fo * 0.45, y: g.foot.y + fo * 0.65))
            context.stroke(
                sh,
                with: .color(.black.opacity(shAlpha * (1 - Double(g.l.lift) * 0.45))),
                style: StrokeStyle(lineWidth: (1.15 + z * 0.9) * sc, lineCap: .round, lineJoin: .round)
            )
        }

        context.drawLayer { layer in
            layer.translateBy(x: px + shX, y: py + shY)
            layer.rotate(by: .radians(spider.heading))
            let sw = (14.5 + z * 4) * sc
            let sh = (4.3 + z * 1.5) * sc
            layer.fill(
                Path(ellipseIn: CGRect(x: -6 * sc - sw, y: -sh, width: sw * 2, height: sh * 2)),
                with: .color(.black.opacity(onLightSurface ? 0.14 : 0.42))
            )
        }

        // 2. 8 Razor-slender predatory articulated legs
        let rimAlpha: Double = onLightSurface ? 0.24 : 0.62
        // `lift` makes a dark spider stand out on a dark background
        func lifted(_ c: (Double, Double, Double)) -> (Double, Double, Double) {
            (c.0 + (0.62 - c.0) * lift, c.1 + (0.68 - c.1) * lift, c.2 + (0.80 - c.2) * lift)
        }
        let legMain = style.tinted(lifted(onLightSurface ? (0.047, 0.055, 0.078) : (0.078, 0.098, 0.141)), by: 0.55)
        let legSub = style.tinted(lifted(onLightSurface ? (0.031, 0.039, 0.059) : (0.063, 0.078, 0.118)), by: 0.48)
        let rimColor = style.tinted((0.87, 0.91, 0.98), by: 0.55)

        for g in geoms {
            var femur = Path()
            femur.move(to: g.hip); femur.addLine(to: g.knee)
            context.stroke(femur, with: .color(legMain), style: StrokeStyle(lineWidth: 1.75 * sc, lineCap: .round))
            context.stroke(femur, with: .color(rimColor.opacity(rimAlpha)), style: StrokeStyle(lineWidth: 0.50 * sc, lineCap: .round))

            context.fill(
                Path(ellipseIn: CGRect(x: g.knee.x - 1.05 * sc, y: g.knee.y - 1.05 * sc, width: 2.1 * sc, height: 2.1 * sc)),
                with: .color(onLightSurface ? Color(red: 0.11, green: 0.125, blue: 0.176) : Color(red: 0.173, green: 0.208, blue: 0.29))
            )
            context.fill(
                Path(ellipseIn: CGRect(x: g.knee.x - 0.61 * sc, y: g.knee.y - 0.61 * sc, width: 0.72 * sc, height: 0.72 * sc)),
                with: .color(.white.opacity(rimAlpha + 0.14))
            )

            var tibia = Path()
            tibia.move(to: g.knee); tibia.addLine(to: g.ankle)
            context.stroke(tibia, with: .color(legSub), style: StrokeStyle(lineWidth: 1.02 * sc, lineCap: .round))
            context.stroke(tibia, with: .color(rimColor.opacity(rimAlpha * 0.72)), style: StrokeStyle(lineWidth: 0.34 * sc, lineCap: .round))

            var tarsus = Path()
            tarsus.move(to: g.ankle); tarsus.addLine(to: g.foot)
            context.stroke(tarsus, with: .color(Color(red: 0.02, green: 0.024, blue: 0.035)), style: StrokeStyle(lineWidth: 0.56 * sc, lineCap: .round))
        }

        // 3. Sleek narrow predatory obsidian body (teardrop abdomen + narrow waist + fangs + ruby eyes)
        context.drawLayer { layer in
            layer.translateBy(x: px, y: py)
            layer.rotate(by: .radians(spider.heading))

            let breathe = 1.0 + CGFloat(sin(sec * 4.2)) * 0.022
            let palpTwitch = CGFloat(sin(sec * 14.0)) * 1.1 * sc
            let palpCol = onLightSurface ? Color(red: 0.07, green: 0.082, blue: 0.118) : Color(red: 0.15, green: 0.185, blue: 0.26)

            for s in [-1.0, 1.0] as [CGFloat] {
                var palp = Path()
                palp.move(to: CGPoint(x: 8.5 * sc, y: s * 1.7 * sc))
                palp.addQuadCurve(
                    to: CGPoint(x: 22.0 * sc, y: s * 1.2 * sc),
                    control: CGPoint(x: 16.5 * sc, y: s * (4.6 * sc + palpTwitch * s))
                )
                layer.stroke(palp, with: .color(palpCol), style: StrokeStyle(lineWidth: 1.05 * sc, lineCap: .round))

                var fang = Path()
                fang.move(to: CGPoint(x: 9.5 * sc, y: s * 1.1 * sc))
                fang.addQuadCurve(
                    to: CGPoint(x: 14.5 * sc, y: s * 0.45 * sc),
                    control: CGPoint(x: 13.2 * sc, y: s * 2.1 * sc)
                )
                layer.stroke(fang, with: .color(palpCol), style: StrokeStyle(lineWidth: 1.25 * sc, lineCap: .round))
            }

            // Razor-thin waist
            var waist = Path()
            waist.move(to: CGPoint(x: -2.5 * sc, y: 0))
            waist.addLine(to: CGPoint(x: -4.8 * sc, y: 0))
            layer.stroke(waist, with: .color(Color(red: 0.043, green: 0.051, blue: 0.075)), lineWidth: 1.4 * sc)

            // Pointed teardrop abdomen
            var abd = Path()
            abd.move(to: CGPoint(x: -4.5 * sc, y: 0))
            abd.addCurve(
                to: CGPoint(x: -24.5 * sc, y: 0),
                control1: CGPoint(x: -6.2 * sc, y: -4.2 * sc * breathe),
                control2: CGPoint(x: -16.8 * sc, y: -4.6 * sc * breathe)
            )
            abd.addCurve(
                to: CGPoint(x: -4.5 * sc, y: 0),
                control1: CGPoint(x: -16.8 * sc, y: 4.6 * sc * breathe),
                control2: CGPoint(x: -6.2 * sc, y: 4.2 * sc * breathe)
            )
            abd.closeSubpath()
            let abdGrad = Gradient(colors: [
                style.tinted(onLightSurface ? (0.24, 0.28, 0.36) : (0.39, 0.44, 0.57), by: 0.6),
                onLightSurface ? Color(red: 0.063, green: 0.075, blue: 0.106) : Color(red: 0.094, green: 0.118, blue: 0.169),
                Color(red: 0.016, green: 0.020, blue: 0.031),
            ])
            layer.fill(abd, with: .radialGradient(abdGrad, center: CGPoint(x: -10.5 * sc, y: -1.6 * sc), startRadius: 0.6 * sc, endRadius: 12.5 * sc))
            layer.stroke(abd, with: .color(rimColor.opacity(onLightSurface ? 0.22 : 0.52)), lineWidth: 0.62 * sc)

            // Narrow crimson hourglass slit
            var hg = Path()
            hg.move(to: CGPoint(x: -19.2 * sc, y: 0))
            hg.addLine(to: CGPoint(x: -14.2 * sc, y: -1.15 * sc))
            hg.addLine(to: CGPoint(x: -12.2 * sc, y: -0.35 * sc))
            hg.addLine(to: CGPoint(x: -9.4 * sc, y: -1.05 * sc))
            hg.addLine(to: CGPoint(x: -7.2 * sc, y: 0))
            hg.addLine(to: CGPoint(x: -9.4 * sc, y: 1.05 * sc))
            hg.addLine(to: CGPoint(x: -12.2 * sc, y: 0.35 * sc))
            hg.addLine(to: CGPoint(x: -14.2 * sc, y: 1.15 * sc))
            hg.closeSubpath()
            layer.fill(hg, with: .color(style.accent))

            // Narrow angular armored cephalothorax
            var ceph = Path()
            ceph.move(to: CGPoint(x: 10.5 * sc, y: 0))
            ceph.addCurve(
                to: CGPoint(x: -3.2 * sc, y: 0),
                control1: CGPoint(x: 9.0 * sc, y: -3.2 * sc),
                control2: CGPoint(x: 1.0 * sc, y: -3.7 * sc)
            )
            ceph.addCurve(
                to: CGPoint(x: 10.5 * sc, y: 0),
                control1: CGPoint(x: 1.0 * sc, y: 3.7 * sc),
                control2: CGPoint(x: 9.0 * sc, y: 3.2 * sc)
            )
            ceph.closeSubpath()
            let cephGrad = Gradient(colors: [
                style.tinted(onLightSurface ? (0.28, 0.32, 0.41) : (0.42, 0.486, 0.62), by: 0.6),
                onLightSurface ? Color(red: 0.07, green: 0.082, blue: 0.122) : Color(red: 0.106, green: 0.13, blue: 0.188),
                Color(red: 0.02, green: 0.024, blue: 0.039),
            ])
            layer.fill(ceph, with: .radialGradient(cephGrad, center: CGPoint(x: 4.5 * sc, y: -1.4 * sc), startRadius: 0.5 * sc, endRadius: 7.2 * sc))
            layer.stroke(ceph, with: .color(rimColor.opacity(onLightSurface ? 0.24 : 0.55)), lineWidth: 0.62 * sc)

            // 6 sharp wet-ruby hunter eyes
            for s in [-1.0, 1.0] as [CGFloat] {
                layer.fill(
                    Path(ellipseIn: CGRect(x: (8.6 - 0.92) * sc, y: (s * 1.15 - 0.92) * sc, width: 1.84 * sc, height: 1.84 * sc)),
                    with: .color(style.accent)
                )
                layer.fill(
                    Path(ellipseIn: CGRect(x: (8.85 - 0.34) * sc, y: (s * 1.02 - 0.34) * sc, width: 0.68 * sc, height: 0.68 * sc)),
                    with: .color(.white)
                )
                layer.fill(
                    Path(ellipseIn: CGRect(x: (7.1 - 0.52) * sc, y: (s * 2.15 - 0.52) * sc, width: 1.04 * sc, height: 1.04 * sc)),
                    with: .color(style.accent.opacity(0.8))
                )
                layer.fill(
                    Path(ellipseIn: CGRect(x: (5.6 - 0.36) * sc, y: (s * 2.55 - 0.36) * sc, width: 0.72 * sc, height: 0.72 * sc)),
                    with: .color(rimColor.opacity(0.72))
                )
            }
        }
    }

    private static func solve2Bone(hip: CGPoint, foot: CGPoint, l1: CGFloat, l2: CGFloat, bendSign: CGFloat) -> CGPoint {
        let dx = foot.x - hip.x, dy = foot.y - hip.y
        let d = max(4, min(l1 + l2 - 0.3, hypot(dx, dy)))
        let base = atan2(dy, dx)
        let cosA = max(-1, min(1, (l1 * l1 + d * d - l2 * l2) / (2 * l1 * d)))
        let ang = base + bendSign * acos(cosA)
        return CGPoint(x: hip.x + cos(ang) * l1, y: hip.y + sin(ang) * l1)
    }
}
