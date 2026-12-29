import SwiftUI

struct SpiderOverlayView: View {
    @ObservedObject var engine: SpiderEngine

    var body: some View {
        TimelineView(.animation) { timeline in
            Canvas { context, _ in
                let now = timeline.date.timeIntervalSinceReferenceDate
                engine.step(now: now)

                guard engine.overlayEnabled else { return }
                let portal = engine.portalPoint

                // 1. Tensioned silk web tethers from portal to active/captured prey nodes
                for node in engine.nodes where node.state == .captured || node.state == .crawling {
                    let col = engine.colorFor(node.type)
                    var path = Path()
                    path.move(to: portal)
                    path.addLine(to: node.pos)
                    context.stroke(
                        path,
                        with: .color(col.opacity(node.state == .crawling ? 0.88 : 0.32)),
                        lineWidth: node.state == .crawling ? 1.8 : 0.95
                    )
                }

                // Cross-web silk connecting captured prey
                let captured = engine.nodes.filter { $0.state == .captured }
                if captured.count >= 2 {
                    var webPath = Path()
                    for idx in 0..<(captured.count - 1) {
                        webPath.move(to: captured[idx].pos)
                        webPath.addLine(to: captured[idx + 1].pos)
                    }
                    context.stroke(webPath, with: .color(.white.opacity(0.14)), lineWidth: 0.75)
                }

                // 2. Impact shockwaves
                for rp in engine.ripples {
                    let rect = CGRect(x: rp.center.x - rp.radius, y: rp.center.y - rp.radius, width: rp.radius * 2, height: rp.radius * 2)
                    context.stroke(Path(ellipseIn: rect), with: .color(rp.color.opacity(max(0, rp.alpha))), lineWidth: 2.0)
                }

                // 3. Portal Iris anchored beneath HUD
                if engine.nestOpen > 0.04 {
                    drawPortal(context: &context, center: portal, now: now)
                }

                // 4. Floating prey target nodes
                for node in engine.nodes {
                    drawNode(context: &context, node: node, now: now)
                }

                // 5. Reeling data packets
                for pk in engine.packets where pk.t >= 0 && pk.t <= 1 {
                    let px = pk.from.x + (pk.to.x - pk.from.x) * pk.t
                    let py = pk.from.y + (pk.to.y - pk.from.y) * pk.t
                    context.fill(Path(ellipseIn: CGRect(x: px - 6, y: py - 6, width: 12, height: 12)), with: .color(pk.color.opacity(0.35)))
                    context.fill(Path(ellipseIn: CGRect(x: px - 2.8, y: py - 2.8, width: 5.6, height: 5.6)), with: .color(.white))
                }

                // 6. Spark particles
                for pt in engine.particles {
                    let a = max(0, min(1, pt.life / pt.maxLife))
                    let r = 2.4 * a + 0.6
                    context.fill(Path(ellipseIn: CGRect(x: pt.pos.x - r, y: pt.pos.y - r, width: r * 2, height: r * 2)), with: .color(pt.color.opacity(a)))
                }

                // 7. Biomechanical Carbon-Obsidian Predator Spider(s)
                for spider in engine.spiders where spider.mode != .hidden {
                    drawPredatorSpider(context: &context, spider: spider, portal: portal, now: now)
                }
            }
        }
        .background(Color.clear)
        .allowsHitTesting(false)
    }

    private func drawPortal(context: inout GraphicsContext, center: CGPoint, now: TimeInterval) {
        let r = 15 + engine.nestOpen * 7
        let rect = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
        context.fill(Path(ellipseIn: rect), with: .color(Color.black.opacity(0.86)))
        context.stroke(Path(ellipseIn: rect), with: .color(Color(red: 1.0, green: 0.17, blue: 0.33).opacity(0.85)), lineWidth: 1.8)

        let rot = now * (engine.isActive ? 3.2 : 0.7)
        for i in 0..<6 {
            let startA = rot + Double(i) * (.pi / 3.0)
            var arc = Path()
            arc.addArc(center: center, radius: r - 4.5, startAngle: .radians(startA), endAngle: .radians(startA + 0.45), clockwise: false)
            context.stroke(arc, with: .color(Color.white.opacity(0.55)), lineWidth: 1.2)
        }
    }

    private func drawNode(context: inout GraphicsContext, node: WebNode, now: TimeInterval) {
        let scale = max(0.01, min(1.0, node.appearT))
        let bob = node.state == .crawling ? 0 : sin(now * 3.0 + Double(node.pulsePhase)) * 2.0
        let center = CGPoint(x: node.pos.x, y: node.pos.y + bob)
        let r: CGFloat = (node.wave == 2 ? 16 : 19) * scale
        let col = engine.colorFor(node.type)

        if node.state == .crawling || node.state == .captured {
            let hr = r + (node.state == .crawling ? 13 : 5)
            context.fill(
                Path(ellipseIn: CGRect(x: center.x - hr, y: center.y - hr, width: hr * 2, height: hr * 2)),
                with: .color(col.opacity(node.state == .crawling ? 0.32 : 0.14))
            )
        }

        let discRect = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
        context.fill(Path(ellipseIn: discRect), with: .color(Color(red: 0.06, green: 0.06, blue: 0.08).opacity(0.92)))
        context.stroke(Path(ellipseIn: discRect), with: .color(col), lineWidth: node.state == .crawling ? 2.5 : 1.5)

        let glyph = Text(node.type.shortGlyph).font(.system(size: 10.5, weight: .bold, design: .monospaced)).foregroundColor(col)
        context.draw(glyph, at: center, anchor: .center)

        let badgeCenter = CGPoint(x: center.x + r * 0.82, y: center.y - r * 0.72)
        context.fill(Path(roundedRect: CGRect(x: badgeCenter.x - 11, y: badgeCenter.y - 7.5, width: 22, height: 15), cornerRadius: 4), with: .color(col))
        context.draw(Text(node.lang).font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundColor(.black), at: badgeCenter, anchor: .center)

        let labelStr = node.state == .crawling
            ? "\(node.lang)→\(engine.targetLang.rawValue.uppercased())"
            : (node.wave == 2 ? "W2·\(node.source)" : node.source)
        let bgRect = CGRect(x: center.x - 46, y: center.y + r + 4, width: 92, height: 16)
        context.fill(Path(roundedRect: bgRect, cornerRadius: 5), with: .color(Color.black.opacity(0.76)))
        context.draw(Text(labelStr).font(.system(size: 9.5, weight: .medium, design: .rounded)).foregroundColor(.white.opacity(0.92)), at: CGPoint(x: center.x, y: center.y + r + 12), anchor: .center)
    }

    /// Biomechanical obsidian-carbon predator arachnid with tapered armored razor legs, opening fangs, and 6 hunter eyes.
    private func drawPredatorSpider(context: inout GraphicsContext, spider: SpiderEntity, portal: CGPoint, now: TimeInterval) {
        let s = spider.scale
        let accent = spider.accentColor

        // Subtle silk dragline back to portal
        let tail = spider.localToWorld(fwd: -22 * s, side: 0)
        var dragline = Path()
        dragline.move(to: portal)
        dragline.addQuadCurve(to: tail, control: CGPoint(x: (portal.x + tail.x) * 0.5, y: (portal.y + tail.y) * 0.5 + 16))
        context.stroke(dragline, with: .color(.white.opacity(0.18)), style: StrokeStyle(lineWidth: 0.9, dash: [3, 5]))

        // Lethal extraction laser/arc when tearing data out of prey node
        if spider.mode == .chewing,
           let tid = spider.targetNodeId,
           let target = engine.nodes.first(where: { $0.id == tid }) {
            let fangMid = spider.localToWorld(fwd: 16 * s, side: 0)
            var beam = Path()
            beam.move(to: fangMid)
            beam.addLine(to: target.pos)
            context.stroke(beam, with: .color(accent.opacity(0.45)), lineWidth: 6.5)
            context.stroke(beam, with: .color(Color(red: 1.0, green: 0.78, blue: 0.16)), lineWidth: 2.2)
            context.stroke(beam, with: .color(.white), lineWidth: 0.9)
        }

        // 8 Tapered Armored Predator Legs (thick obsidian femur -> crimson knee joint -> needle-sharp blade claw)
        for leg in spider.legs {
            let hip = spider.localToWorld(fwd: leg.cfg.hipFwd * s, side: leg.cfg.hipSide * s)
            let foot = leg.pos
            let l1 = leg.cfg.l1 * s
            let l2 = leg.cfg.l2 * s

            let dx = foot.x - hip.x
            let dy = foot.y - hip.y
            let d = min(max(hypot(dx, dy), 5), l1 + l2 - 0.5)
            let baseAng = atan2(dy, dx)
            let cosA = min(1, max(-1, (l1 * l1 + d * d - l2 * l2) / (2 * l1 * d)))
            let alpha = acos(cosA)

            let bendDir: CGFloat = leg.cfg.idx < 2 ? -leg.cfg.side : leg.cfg.side
            let kneeAng = baseAng + bendDir * alpha * 0.58
            let knee = CGPoint(
                x: hip.x + cos(kneeAng) * (l1 * 0.94),
                y: hip.y + sin(kneeAng) * (l1 * 0.94) - 7.5 * s - leg.lift * 0.75
            )
            let liftedFoot = CGPoint(x: foot.x, y: foot.y - leg.lift)

            // Realistic grounded shadow over real macOS windows
            var shadow = Path()
            shadow.move(to: CGPoint(x: hip.x, y: hip.y + 7 * s))
            shadow.addLine(to: CGPoint(x: knee.x, y: knee.y + 11 * s))
            shadow.addLine(to: CGPoint(x: foot.x, y: foot.y + 2 * s))
            context.stroke(shadow, with: .color(.black.opacity(0.42)), style: StrokeStyle(lineWidth: 3.4 * s, lineCap: .round, lineJoin: .round))

            // Tapered armored FEMUR polygon (thick near hip/knee, razor sleek!)
            let femurPoly = taperedSegment(from: hip, to: knee, startHalfWidth: 2.8 * s, endHalfWidth: 2.1 * s)
            context.fill(femurPoly, with: .color(Color(red: 0.08, green: 0.09, blue: 0.12)))
            context.stroke(femurPoly, with: .color(accent.opacity(0.75)), lineWidth: 0.9 * s)

            // Inner glowing crimson hydraulic vein on femur
            var vein = Path()
            vein.move(to: hip)
            vein.addLine(to: knee)
            context.stroke(vein, with: .color(accent.opacity(0.5)), lineWidth: 1.0 * s)

            // Tapered blade TIBIA/TARSUS claw (sharp needle tip!)
            let tibiaPoly = taperedSegment(from: knee, to: liftedFoot, startHalfWidth: 2.0 * s, endHalfWidth: 0.35 * s)
            context.fill(tibiaPoly, with: .color(Color(red: 0.11, green: 0.12, blue: 0.16)))
            context.stroke(tibiaPoly, with: .color(Color.white.opacity(0.48)), lineWidth: 0.7 * s)

            // Armored crimson patella knee spike
            let kr = 2.4 * s
            context.fill(Path(ellipseIn: CGRect(x: knee.x - kr, y: knee.y - kr, width: kr * 2, height: kr * 2)), with: .color(accent))
            context.fill(Path(ellipseIn: CGRect(x: knee.x - kr * 0.45, y: knee.y - kr * 0.45, width: kr * 0.9, height: kr * 0.9)), with: .color(.white))
        }

        // Armored Predator Body in local rotated space
        context.drawLayer { layerCtx in
            layerCtx.translateBy(x: spider.pos.x, y: spider.pos.y)
            layerCtx.rotate(by: .radians(spider.angle))

            let breath = sin(spider.bobPhase) * 0.7 * s
            let flare = spider.fangFlare

            // Ground body shadow
            layerCtx.fill(
                Path(ellipseIn: CGRect(x: -24 * s, y: -7 * s, width: 34 * s, height: 22 * s)),
                with: .color(.black.opacity(0.48))
            )

            // Serrated Predator Chelicerae / Fangs (flare open before lunging & snap when chewing!)
            for side in [-1.0, 1.0] as [CGFloat] {
                var fang = Path()
                let spread = (2.5 + flare * 7.5) * s
                fang.move(to: CGPoint(x: 9 * s, y: side * 3.2 * s))
                fang.addQuadCurve(
                    to: CGPoint(x: (19 + flare * 4) * s, y: side * (2.2 + flare * 2.5) * s),
                    control: CGPoint(x: 15 * s, y: side * (4.2 + spread * 0.85))
                )
                fang.addQuadCurve(
                    to: CGPoint(x: 10.5 * s, y: side * 1.4 * s),
                    control: CGPoint(x: 14 * s, y: side * (2.2 + spread * 0.3))
                )
                fang.closeSubpath()
                layerCtx.fill(fang, with: .color(Color(red: 0.14, green: 0.15, blue: 0.2)))
                layerCtx.stroke(fang, with: .color(accent), lineWidth: 1.2 * s)
            }

            // Sculpted Black-Widow Armored Abdomen (faceted predator carapace)
            var abd = Path()
            abd.move(to: CGPoint(x: -3 * s, y: 0))
            abd.addLine(to: CGPoint(x: (-8.5 - breath * 0.2) * s, y: (-9.2 - breath * 0.25) * s))
            abd.addLine(to: CGPoint(x: (-17.5 - breath * 0.4) * s, y: (-6.5 - breath * 0.15) * s))
            abd.addLine(to: CGPoint(x: (-23.5 - breath * 0.5) * s, y: 0))
            abd.addLine(to: CGPoint(x: (-17.5 - breath * 0.4) * s, y: (6.5 + breath * 0.15) * s))
            abd.addLine(to: CGPoint(x: (-8.5 - breath * 0.2) * s, y: (9.2 + breath * 0.25) * s))
            abd.closeSubpath()

            layerCtx.fill(abd, with: .color(Color(red: 0.05, green: 0.055, blue: 0.08)))
            layerCtx.stroke(abd, with: .color(Color.white.opacity(0.28)), lineWidth: 1.1 * s)

            // Pulsing Crimson Predator Hourglass Core on Abdomen
            let corePulse = 0.65 + 0.35 * sin(now * 6.0)
            var hourglass = Path()
            hourglass.move(to: CGPoint(x: -8 * s, y: -3.8 * s))
            hourglass.addLine(to: CGPoint(x: -13 * s, y: 0))
            hourglass.addLine(to: CGPoint(x: -8 * s, y: 3.8 * s))
            hourglass.addLine(to: CGPoint(x: -18 * s, y: 3.4 * s))
            hourglass.addLine(to: CGPoint(x: -13.5 * s, y: 0))
            hourglass.addLine(to: CGPoint(x: -18 * s, y: -3.4 * s))
            hourglass.closeSubpath()
            layerCtx.fill(hourglass, with: .color(accent.opacity(corePulse)))

            // Armored Angular Cephalothorax (Hunter Head)
            var head = Path()
            head.move(to: CGPoint(x: 12 * s, y: 0))
            head.addLine(to: CGPoint(x: 8.5 * s, y: -6.2 * s))
            head.addLine(to: CGPoint(x: -2.5 * s, y: -7.2 * s))
            head.addLine(to: CGPoint(x: -4.5 * s, y: 0))
            head.addLine(to: CGPoint(x: -2.5 * s, y: 7.2 * s))
            head.addLine(to: CGPoint(x: 8.5 * s, y: 6.2 * s))
            head.closeSubpath()
            layerCtx.fill(head, with: .color(Color(red: 0.07, green: 0.08, blue: 0.11)))
            layerCtx.stroke(head, with: .color(accent.opacity(0.85)), lineWidth: 1.2 * s)

            // 6 Glowing Predator Hunter Eyes (2 large crimson primary eyes + 4 side ambush eyes)
            let eyeCol = spider.mode == .lunging || spider.mode == .chewing
                ? Color(red: 1.0, green: 0.78, blue: 0.12)
                : accent
            let eyes: [(CGFloat, CGFloat, CGFloat)] = [
                (9.6, -2.3, 1.85),
                (9.6,  2.3, 1.85),
                (7.8, -4.7, 1.15),
                (7.8,  4.7, 1.15),
                (5.4, -5.6, 0.90),
                (5.4,  5.6, 0.90)
            ]
            for (ex, ey, er) in eyes {
                let glow = CGRect(x: (ex - er * 2.2) * s, y: (ey - er * 2.2) * s, width: er * 4.4 * s, height: er * 4.4 * s)
                layerCtx.fill(Path(ellipseIn: glow), with: .color(eyeCol.opacity(0.45)))
                let dot = CGRect(x: (ex - er) * s, y: (ey - er) * s, width: er * 2 * s, height: er * 2 * s)
                layerCtx.fill(Path(ellipseIn: dot), with: .color(eyeCol))
                let glint = CGRect(x: (ex - er * 0.35) * s, y: (ey - er * 0.35) * s, width: er * 0.7 * s, height: er * 0.7 * s)
                layerCtx.fill(Path(ellipseIn: glint), with: .color(.white))
            }
        }
    }

    private func taperedSegment(from a: CGPoint, to b: CGPoint, startHalfWidth w1: CGFloat, endHalfWidth w2: CGFloat) -> Path {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let len = max(0.001, hypot(dx, dy))
        let nx = -dy / len
        let ny = dx / len

        var p = Path()
        p.move(to: CGPoint(x: a.x + nx * w1, y: a.y + ny * w1))
        p.addLine(to: CGPoint(x: b.x + nx * w2, y: b.y + ny * w2))
        p.addLine(to: CGPoint(x: b.x - nx * w2, y: b.y - ny * w2))
        p.addLine(to: CGPoint(x: a.x - nx * w1, y: a.y - ny * w1))
        p.closeSubpath()
        return p
    }
}
