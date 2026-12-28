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

                // 1. Laser-silk threads from portal to crawling/captured nodes
                for node in engine.nodes where node.state == .captured || node.state == .crawling {
                    let col = engine.colorFor(node.type)
                    var path = Path()
                    path.move(to: portal)
                    path.addLine(to: node.pos)
                    context.stroke(
                        path,
                        with: .color(col.opacity(node.state == .crawling ? 0.85 : 0.35)),
                        lineWidth: node.state == .crawling ? 1.8 : 1.0
                    )
                }

                // Cross-web constellation edges
                let captured = engine.nodes.filter { $0.state == .captured }
                if captured.count >= 2 {
                    var webPath = Path()
                    for idx in 0..<(captured.count - 1) {
                        webPath.move(to: captured[idx].pos)
                        webPath.addLine(to: captured[idx + 1].pos)
                    }
                    context.stroke(webPath, with: .color(Color.white.opacity(0.14)), lineWidth: 0.8)
                }

                // 2. Shockwave ripples
                for rp in engine.ripples {
                    let rect = CGRect(x: rp.center.x - rp.radius, y: rp.center.y - rp.radius, width: rp.radius * 2, height: rp.radius * 2)
                    context.stroke(Path(ellipseIn: rect), with: .color(rp.color.opacity(max(0, rp.alpha))), lineWidth: 1.8)
                }

                // 3. Portal Iris anchored beneath HUD
                if engine.nestOpen > 0.04 {
                    drawPortal(context: &context, center: portal, now: now)
                }

                // 4. Discovered Web Nodes
                for node in engine.nodes {
                    drawNode(context: &context, node: node, now: now)
                }

                // 5. Reeling data packets
                for pk in engine.packets where pk.t >= 0 && pk.t <= 1 {
                    let px = pk.from.x + (pk.to.x - pk.from.x) * pk.t
                    let py = pk.from.y + (pk.to.y - pk.from.y) * pk.t
                    context.fill(Path(ellipseIn: CGRect(x: px - 6, y: py - 6, width: 12, height: 12)), with: .color(pk.color.opacity(0.32)))
                    context.fill(Path(ellipseIn: CGRect(x: px - 3, y: py - 3, width: 6, height: 6)), with: .color(.white))
                }

                // 6. Spark particles
                for pt in engine.particles {
                    let a = max(0, min(1, pt.life / pt.maxLife))
                    let r = 2.2 * a + 0.7
                    context.fill(Path(ellipseIn: CGRect(x: pt.pos.x - r, y: pt.pos.y - r, width: r * 2, height: r * 2)), with: .color(pt.color.opacity(a)))
                }

                // 7. Wireframe Neon IK Spider(s)
                for spider in engine.spiders where spider.mode != .hidden {
                    drawWireframeSpider(context: &context, spider: spider, portal: portal)
                }
            }
        }
        .background(Color.clear)
        .allowsHitTesting(false)
    }

    private func drawPortal(context: inout GraphicsContext, center: CGPoint, now: TimeInterval) {
        let r = 16 + engine.nestOpen * 6
        let rect = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
        context.fill(Path(ellipseIn: rect), with: .color(Color(red: 0.03, green: 0.04, blue: 0.07).opacity(0.86)))
        context.stroke(Path(ellipseIn: rect), with: .color(Color(red: 1.0, green: 0.18, blue: 0.48).opacity(0.85)), lineWidth: 1.8)

        let rot = now * (engine.isActive ? 2.8 : 0.7)
        for i in 0..<6 {
            let startA = rot + Double(i) * (.pi / 3.0)
            var arc = Path()
            arc.addArc(center: center, radius: r - 4.5, startAngle: .radians(startA), endAngle: .radians(startA + 0.5), clockwise: false)
            context.stroke(arc, with: .color(Color(red: 0.13, green: 0.85, blue: 0.95).opacity(0.75)), lineWidth: 1.3)
        }
    }

    private func drawNode(context: inout GraphicsContext, node: WebNode, now: TimeInterval) {
        let scale = max(0.01, min(1.0, node.appearT))
        let bob = sin(now * 3.0 + Double(node.pulsePhase)) * 2.0
        let center = CGPoint(x: node.pos.x, y: node.pos.y + bob)
        let r: CGFloat = (node.wave == 2 ? 16 : 19) * scale
        let col = engine.colorFor(node.type)

        if node.state == .crawling || node.state == .captured {
            let hr = r + (node.state == .crawling ? 12 : 5)
            context.fill(
                Path(ellipseIn: CGRect(x: center.x - hr, y: center.y - hr, width: hr * 2, height: hr * 2)),
                with: .color(col.opacity(node.state == .crawling ? 0.28 : 0.14))
            )
        }

        let discRect = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
        context.fill(Path(ellipseIn: discRect), with: .color(Color(red: 0.04, green: 0.05, blue: 0.09).opacity(0.92)))
        context.stroke(Path(ellipseIn: discRect), with: .color(col), lineWidth: node.state == .crawling ? 2.4 : 1.5)

        let glyph = Text(node.type.shortGlyph).font(.system(size: 10.5, weight: .bold, design: .monospaced)).foregroundColor(col)
        context.draw(glyph, at: center, anchor: .center)

        // Language pill
        let badgeCenter = CGPoint(x: center.x + r * 0.82, y: center.y - r * 0.72)
        context.fill(Path(roundedRect: CGRect(x: badgeCenter.x - 11, y: badgeCenter.y - 7.5, width: 22, height: 15), cornerRadius: 4), with: .color(col))
        context.draw(Text(node.lang).font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundColor(.black), at: badgeCenter, anchor: .center)

        // Highlight tag below
        let labelStr = node.state == .crawling
            ? "\(node.lang)→\(engine.targetLang.rawValue.uppercased())"
            : (node.wave == 2 ? "W2·\(node.source)" : node.source)
        let bgRect = CGRect(x: center.x - 46, y: center.y + r + 4, width: 92, height: 16)
        context.fill(Path(roundedRect: bgRect, cornerRadius: 4), with: .color(Color.black.opacity(0.78)))
        context.draw(Text(labelStr).font(.system(size: 9.5, weight: .medium, design: .monospaced)).foregroundColor(.white.opacity(0.92)), at: CGPoint(x: center.x, y: center.y + r + 12), anchor: .center)
    }

    /// Razor-thin neon wireframe IK spider matching the cyber-terminal aesthetic
    private func drawWireframeSpider(context: inout GraphicsContext, spider: SpiderEntity, portal: CGPoint) {
        let s = spider.scale
        let neon = spider.accentColor

        // Subtle dragline silk back to portal
        let tail = spider.localToWorld(fwd: -13 * s, side: 0)
        var dragline = Path()
        dragline.move(to: portal)
        dragline.addQuadCurve(to: tail, control: CGPoint(x: (portal.x + tail.x) * 0.5, y: (portal.y + tail.y) * 0.5 + 14))
        context.stroke(dragline, with: .color(neon.opacity(0.22)), style: StrokeStyle(lineWidth: 0.9, dash: [3, 5]))

        // Laser-scanner beam when chewing/highlighting a target node
        if spider.mode == .chewing,
           let tid = spider.targetNodeId,
           let target = engine.nodes.first(where: { $0.id == tid }) {
            let headTip = spider.localToWorld(fwd: 10 * s, side: 0)
            var beam = Path()
            beam.move(to: headTip)
            beam.addLine(to: target.pos)
            context.stroke(beam, with: .color(Color(red: 0.98, green: 0.82, blue: 0.18).opacity(0.9)), lineWidth: 2.2)
            context.stroke(beam, with: .color(.white.opacity(0.8)), lineWidth: 0.9)
        }

        // 8 Razor-thin articulated neon wireframe IK legs
        for leg in spider.legs {
            let hip = spider.localToWorld(fwd: leg.cfg.hipFwd * s, side: leg.cfg.hipSide * s)
            let foot = leg.pos
            let l1 = leg.cfg.l1 * s
            let l2 = leg.cfg.l2 * s

            let dx = foot.x - hip.x
            let dy = foot.y - hip.y
            let d = min(max(hypot(dx, dy), 4), l1 + l2 - 0.5)
            let baseAng = atan2(dy, dx)
            let cosA = min(1, max(-1, (l1 * l1 + d * d - l2 * l2) / (2 * l1 * d)))
            let alpha = acos(cosA)

            let bendDir: CGFloat = leg.cfg.idx < 2 ? -leg.cfg.side : leg.cfg.side
            let kneeAng = baseAng + bendDir * alpha * 0.56
            let knee = CGPoint(
                x: hip.x + cos(kneeAng) * (l1 * 0.92),
                y: hip.y + sin(kneeAng) * (l1 * 0.92) - 5.5 * s - leg.lift * 0.65
            )
            let liftedFoot = CGPoint(x: foot.x, y: foot.y - leg.lift)

            // Outer neon glow pass
            var legPath = Path()
            legPath.move(to: hip)
            legPath.addLine(to: knee)
            legPath.addLine(to: liftedFoot)
            context.stroke(legPath, with: .color(neon.opacity(0.32)), style: StrokeStyle(lineWidth: 4.0 * s, lineCap: .round, lineJoin: .round))

            // Sharp wireframe core
            context.stroke(legPath, with: .color(neon), style: StrokeStyle(lineWidth: 1.55 * s, lineCap: .round, lineJoin: .round))

            // Glowing joint nodes (hip, knee, tarsus tip)
            for (pt, rad, col) in [(knee, 2.3 * s, Color.white), (liftedFoot, 1.7 * s, neon)] {
                context.fill(Path(ellipseIn: CGRect(x: pt.x - rad, y: pt.y - rad, width: rad * 2, height: rad * 2)), with: .color(col))
            }
        }

        // Minimalist skeletal wireframe body
        context.drawLayer { layerCtx in
            layerCtx.translateBy(x: spider.pos.x, y: spider.pos.y)
            layerCtx.rotate(by: .radians(spider.angle))

            let breath = sin(spider.bobPhase) * 0.5 * s

            // Wireframe diamond abdomen
            var abd = Path()
            abd.move(to: CGPoint(x: -2 * s, y: 0))
            abd.addLine(to: CGPoint(x: (-8 - breath * 0.3) * s, y: -6.5 * s))
            abd.addLine(to: CGPoint(x: (-16.5 - breath * 0.5) * s, y: 0))
            abd.addLine(to: CGPoint(x: (-8 - breath * 0.3) * s, y: 6.5 * s))
            abd.closeSubpath()
            layerCtx.fill(abd, with: .color(Color(red: 0.04, green: 0.05, blue: 0.09).opacity(0.88)))
            layerCtx.stroke(abd, with: .color(neon), lineWidth: 1.6 * s)

            // Spine strut inside abdomen
            var spine = Path()
            spine.move(to: CGPoint(x: -16 * s, y: 0))
            spine.addLine(to: CGPoint(x: 9 * s, y: 0))
            layerCtx.stroke(spine, with: .color(neon.opacity(0.65)), lineWidth: 1.1 * s)

            // Wireframe head hexagon
            let headRect = CGRect(x: -2 * s, y: -5 * s, width: 11 * s, height: 10 * s)
            layerCtx.fill(Path(ellipseIn: headRect), with: .color(Color(red: 0.04, green: 0.05, blue: 0.09).opacity(0.92)))
            layerCtx.stroke(Path(ellipseIn: headRect), with: .color(neon), lineWidth: 1.6 * s)

            // 4 glowing cyber-eyes
            let eyeCol = spider.mode == .chewing ? Color(red: 0.98, green: 0.82, blue: 0.18) : Color.white
            for (ex, ey, er) in [(7.8, -2.0, 1.5), (7.8, 2.0, 1.5), (6.4, -3.8, 1.0), (6.4, 3.8, 1.0)] as [(CGFloat, CGFloat, CGFloat)] {
                let glow = CGRect(x: (ex - er * 2) * s, y: (ey - er * 2) * s, width: er * 4 * s, height: er * 4 * s)
                layerCtx.fill(Path(ellipseIn: glow), with: .color(neon.opacity(0.45)))
                let dot = CGRect(x: (ex - er) * s, y: (ey - er) * s, width: er * 2 * s, height: er * 2 * s)
                layerCtx.fill(Path(ellipseIn: dot), with: .color(eyeCol))
            }
        }
    }
}
