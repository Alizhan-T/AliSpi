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

/// A word on the page that a foot can stand on.
struct Foothold {
    let rect: CGRect
    /// The word is from the query
    let wanted: Bool
}

struct PredLegState {
    let bone: SpiderFigure.Bone
    var pos: CGPoint
    var start: CGPoint
    var target: CGPoint
    var stepping: Bool = false
    var stepT: CGFloat = 0
    var lift: CGFloat = 0
    /// The word under the foot and how long the foot has been on it
    var hold: Int? = nil
    var heldFor: CGFloat = 0
    /// How far the word is from where the foot would stand on empty ground
    var offset: CGFloat = 0
}

struct PredSpiderRig {
    var pos: CGPoint
    var vel: CGPoint = .zero
    var heading: CGFloat
    let scale: CGFloat
    var z: CGFloat = 0
    var probe: CGFloat = 0
    var legs: [PredLegState]

    /// Words under the spider. Empty where there is no text: then feet go where they are comfortable.
    private(set) var footholds: [Foothold] = []

    init(pos: CGPoint, heading: CGFloat, scale: CGFloat) {
        self.pos = pos
        self.heading = heading
        self.scale = scale
        self.legs = SpiderFigure.bones.map { bone in
            let p = Self.l2w(pos, heading, bone.restFwd * scale, bone.restSide * scale)
            return PredLegState(bone: bone, pos: p, start: p, target: p)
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
            let bone = legs[i].bone
            let pt = Self.l2w(p, h, bone.restFwd * scale, bone.restSide * scale)
            legs[i].hold = nil
            legs[i].pos = pt
            legs[i].start = pt
            legs[i].target = pt
            legs[i].stepping = false
            legs[i].stepT = 0
            legs[i].lift = 0
        }
    }

    /// New words, or the same ones after the page has moved: the feet let go of the old places.
    mutating func setFootholds(_ words: [Foothold]) {
        footholds = words
        for i in legs.indices { legs[i].hold = nil }
    }

    /// The nearest free word a leg can reach; words from the query pull stronger.
    private func word(for i: Int, near p: CGPoint) -> (index: Int, point: CGPoint)? {
        let bone = legs[i].bone
        let hip = Self.l2w(pos, heading, bone.hipFwd * scale, bone.hipSide * scale)
        let reach = (bone.l1 + bone.l2) * scale * 0.90
        let taken = Set(legs.indices.filter { $0 != i }.compactMap { legs[$0].hold })
        var best: (index: Int, point: CGPoint)?
        var bestCost: CGFloat = 26 * scale
        for (k, hold) in footholds.enumerated() where !taken.contains(k) {
            let r = hold.rect
            guard abs(r.midY - p.y) < 44 * scale else { continue }
            let inset = min(6, r.width * 0.3)
            let q = CGPoint(x: max(r.minX + inset, min(r.maxX - inset, p.x)), y: r.midY)
            let cost = hypot(q.x - p.x, q.y - p.y) * (hold.wanted ? 0.6 : 1)
            if cost < bestCost, hypot(q.x - hip.x, q.y - hip.y) < reach { bestCost = cost; best = (k, q) }
        }
        return best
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
        let thresh = 17 * scale
        var grpBusy = [false, false]
        for l in legs where l.stepping { grpBusy[l.bone.group] = true }

        for i in legs.indices {
            let bone = legs[i].bone
            let probeF: CGFloat = (i < 2 && probe > 0)
                ? CGFloat(sin(sec * 13 + Double(i) * 2.5)) * 9.5 * scale * probe
                : 0
            let ideal = Self.l2w(pos, heading, bone.restFwd * scale + probeF, bone.restSide * scale)
            let leadX = max(-24 * scale, min(24 * scale, vel.x * 0.052))
            let leadY = max(-24 * scale, min(24 * scale, vel.y * 0.052))

            if legs[i].stepping {
                if legs[i].hold == nil {
                    let tBlend = min(1, dt * 24)
                    legs[i].target.x += (ideal.x + leadX - legs[i].target.x) * tBlend
                    legs[i].target.y += (ideal.y + leadY - legs[i].target.y) * tBlend
                }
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
                legs[i].heldFor += dt
                let err = hypot(legs[i].pos.x - ideal.x, legs[i].pos.y - ideal.y) - legs[i].offset
                if err > thresh * 1.55 || (err > thresh && !grpBusy[1 - bone.group]) {
                    legs[i].stepping = true
                    legs[i].stepT = 0
                    legs[i].start = legs[i].pos
                    let ahead = CGPoint(x: ideal.x + leadX, y: ideal.y + leadY)
                    let found = word(for: i, near: ahead)
                    legs[i].hold = found?.index
                    legs[i].heldFor = 0
                    legs[i].target = found?.point ?? ahead
                    legs[i].offset = found.map { min(12 * scale, hypot($0.point.x - ahead.x, $0.point.y - ahead.y)) } ?? 0
                    grpBusy[bone.group] = true
                }
            }

            // Hard anatomical reach clamp: no leg can EVER stretch or detach behind the spider!
            let hip = Self.l2w(pos, heading, bone.hipFwd * scale, bone.hipSide * scale)
            let maxReach = (bone.l1 + bone.l2) * scale * 0.96
            let rdx = legs[i].pos.x - hip.x
            let rdy = legs[i].pos.y - hip.y
            let rd = hypot(rdx, rdy)
            if rd > maxReach {
                legs[i].pos.x = hip.x + (rdx / rd) * maxReach
                legs[i].pos.y = hip.y + (rdy / rd) * maxReach
                if !legs[i].stepping { legs[i].hold = nil }  // pulled off the word
            }
        }
        return dist
    }
}

extension PredSpiderRig {
    func draw(context: inout GraphicsContext, sec: Double, surface: SpiderFigure.Surface, style: SpiderStyle) {
        SpiderFigure.draw(
            context: &context, pos: pos, heading: heading, scale: scale * (1 + z * 0.16),
            feet: legs.map { SpiderFigure.Foot(bone: $0.bone, pos: $0.pos, lift: $0.lift) }, sec: sec, look: .init(style: style, surface: surface)
        )
    }

    /// Frames around the words the spider stands on: red for words from the query.
    func drawWords(context: inout GraphicsContext, style: SpiderStyle, onLight: Bool) {
        for leg in legs where !leg.stepping {
            guard let k = leg.hold, footholds.indices.contains(k) else { continue }
            let word = footholds[k]
            let show = Double(min(1, leg.heldFor / 0.10))
            let color = word.wanted ? style.accent : style.line(onLight: onLight).opacity(0.62)
            let frame = Path(roundedRect: word.rect.insetBy(dx: -3, dy: -1.5), cornerRadius: 3)
            if word.wanted { context.fill(frame, with: .color(style.accent.opacity(0.14 * show))) }
            context.stroke(frame, with: .color(color.opacity(show)), lineWidth: word.wanted ? 1.4 : 1)
        }
    }
}
