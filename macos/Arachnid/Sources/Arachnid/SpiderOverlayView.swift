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

                // 1. Draw silk threads between portal and active/captured nodes
                for node in engine.nodes where node.state == .captured || node.state == .crawling {
                    let col = engine.colorFor(node.type)
                    var path = Path()
                    path.move(to: portal)
                    path.addLine(to: node.pos)
                    context.stroke(
                        path,
                        with: .color(col.opacity(node.state == .crawling ? 0.8 : 0.42)),
                        lineWidth: node.state == .crawling ? 2.2 : 1.3
                    )
                }

                // Cross-web silk connecting captured nodes
                let captured = engine.nodes.filter { $0.state == .captured }
                if captured.count >= 2 {
                    var webPath = Path()
                    for idx in 0..<(captured.count - 1) {
                        webPath.move(to: captured[idx].pos)
                        webPath.addLine(to: captured[idx + 1].pos)
                    }
                    context.stroke(webPath, with: .color(.white.opacity(0.18)), lineWidth: 1)
                }

                // 2. Draw shockwave ripples
                for rp in engine.ripples {
                    let rect = CGRect(x: rp.center.x - rp.radius, y: rp.center.y - rp.radius, width: rp.radius * 2, height: rp.radius * 2)
                    context.stroke(Path(ellipseIn: rect), with: .color(rp.color.opacity(max(0, rp.alpha))), lineWidth: 2.2)
                }

                // 3. Draw Portal Iris anchored directly beneath the HUD window
                if engine.nestOpen > 0.04 {
                    drawPortal(context: &context, center: portal, now: now)
                }

                // 4. Draw floating internet nodes
                for node in engine.nodes {
                    drawNode(context: &context, node: node, now: now)
                }

                // 5. Draw silk data packets zipping back to the portal
                for pk in engine.packets where pk.t >= 0 && pk.t <= 1 {
                    let px = pk.from.x + (pk.to.x - pk.from.x) * pk.t
                    let py = pk.from.y + (pk.to.y - pk.from.y) * pk.t
                    let glowRect = CGRect(x: px - 7, y: py - 7, width: 14, height: 14)
                    context.fill(Path(ellipseIn: glowRect), with: .color(pk.color.opacity(0.32)))
                    let coreRect = CGRect(x: px - 3.6, y: py - 3.6, width: 7.2, height: 7.2)
                    context.fill(Path(ellipseIn: coreRect), with: .color(pk.color))
                }

                // 6. Draw extraction spark particles
                for pt in engine.particles {
                    let a = max(0, min(1, pt.life / pt.maxLife))
                    let r = 2.6 * a + 0.8
                    let rect = CGRect(x: pt.pos.x - r, y: pt.pos.y - r, width: r * 2, height: r * 2)
                    context.fill(Path(ellipseIn: rect), with: .color(pt.color.opacity(a)))
                }

                // 7. Draw procedural 8-leg IK spider(s) on top of everything
                for spider in engine.spiders where spider.mode != .hidden {
                    drawSpider(context: &context, spider: spider, portal: portal)
                }
            }
        }
        .background(Color.clear)
        .allowsHitTesting(false)
    }

    private func drawPortal(context: inout GraphicsContext, center: CGPoint, now: TimeInterval) {
        let r = 18 + engine.nestOpen * 7
        let coreRect = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
        context.fill(Path(ellipseIn: coreRect), with: .color(Color.black.opacity(0.78)))
        context.stroke(
            Path(ellipseIn: coreRect),
            with: .color(Color(red: 0.49, green: 0.52, blue: 0.99).opacity(0.85)),
            lineWidth: 2.4
        )

        let rot = now * (engine.isActive ? 2.6 : 0.7)
        for i in 0..<6 {
            let startA = rot + Double(i) * (.pi / 3.0)
            var arc = Path()
            arc.addArc(
                center: center,
                radius: r - 5.5,
                startAngle: .radians(startA),
                endAngle: .radians(startA + 0.55),
                clockwise: false
            )
            context.stroke(arc, with: .color(Color(red: 0.49, green: 0.52, blue: 0.99).opacity(0.7)), lineWidth: 1.6)
        }
    }

    private func drawNode(context: inout GraphicsContext, node: WebNode, now: TimeInterval) {
        let scale = max(0.01, min(1.0, node.appearT))
        let bob = sin(now * 3.0 + Double(node.pulsePhase)) * 2.5
        let center = CGPoint(x: node.pos.x, y: node.pos.y + bob)
        let r: CGFloat = 19 * scale
        let col = engine.colorFor(node.type)

        // Outer halo
        if node.state == .crawling || node.state == .captured {
            let hr = r + (node.state == .crawling ? 12 : 6)
            context.fill(
                Path(ellipseIn: CGRect(x: center.x - hr, y: center.y - hr, width: hr * 2, height: hr * 2)),
                with: .color(col.opacity(node.state == .crawling ? 0.3 : 0.16))
            )
        }

        // Pill glass disc
        let discRect = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
        context.fill(Path(ellipseIn: discRect), with: .color(Color(red: 0.08, green: 0.10, blue: 0.16).opacity(0.92)))
        context.stroke(Path(ellipseIn: discRect), with: .color(col.opacity(0.95)), lineWidth: node.state == .crawling ? 2.8 : 1.9)

        // Center glyph
        let symbol = node.type == .github ? "</>" : (node.type == .video ? "▶" : "≡")
        let glyphText = Text(symbol).font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundColor(col)
        context.draw(glyphText, at: center, anchor: .center)

        // Language pill top-right
        let badgeCenter = CGPoint(x: center.x + r * 0.8, y: center.y - r * 0.72)
        let badgeRect = CGRect(x: badgeCenter.x - 12, y: badgeCenter.y - 8, width: 24, height: 16)
        context.fill(Path(roundedRect: badgeRect, cornerRadius: 5), with: .color(col))
        let langText = Text(node.lang).font(.system(size: 9.5, weight: .bold, design: .monospaced)).foregroundColor(.white)
        context.draw(langText, at: badgeCenter, anchor: .center)

        // Domain / live translation pill underneath
        let labelStr = node.state == .crawling
            ? "\(node.lang) → \(engine.targetLang.rawValue.uppercased())..."
            : node.source
        let labelBg = CGRect(x: center.x - 48, y: center.y + r + 5, width: 96, height: 18)
        context.fill(Path(roundedRect: labelBg, cornerRadius: 5), with: .color(Color.black.opacity(0.72)))
        let domainText = Text(labelStr).font(.system(size: 10, weight: .medium, design: .monospaced)).foregroundColor(.white.opacity(0.92))
        context.draw(domainText, at: CGPoint(x: center.x, y: center.y + r + 14), anchor: .center)
    }

    private func drawSpider(context: inout GraphicsContext, spider: SpiderEntity, portal: CGPoint) {
        let s = spider.scale

        // Silk dragline from spinneret back to portal
        let tail = spider.localToWorld(fwd: -15 * s, side: 0)
        var dragline = Path()
        dragline.move(to: portal)
        dragline.addQuadCurve(
            to: tail,
            control: CGPoint(x: (portal.x + tail.x) * 0.5, y: (portal.y + tail.y) * 0.5 + 16)
        )
        context.stroke(
            dragline,
            with: .color(.white.opacity(0.24)),
            style: StrokeStyle(lineWidth: 1.1, dash: [4, 5])
        )

        // 8 Articulated 2-Bone IK Legs
        for leg in spider.legs {
            let hip = spider.localToWorld(fwd: leg.cfg.hipFwd * s, side: leg.cfg.hipSide * s)
            let foot = leg.pos
            let l1 = leg.cfg.l1 * s
            let l2 = leg.cfg.l2 * s

            let dx = foot.x - hip.x
            let dy = foot.y - hip.y
            let rawDist = hypot(dx, dy)
            let d = min(max(rawDist, 4), l1 + l2 - 0.5)
            let baseAng = atan2(dy, dx)
            let cosA = min(1, max(-1, (l1 * l1 + d * d - l2 * l2) / (2 * l1 * d)))
            let alpha = acos(cosA)

            let bendDir: CGFloat = leg.cfg.idx < 2 ? -leg.cfg.side : leg.cfg.side
            let kneeAng = baseAng + bendDir * alpha * 0.52
            let knee = CGPoint(
                x: hip.x + cos(kneeAng) * (l1 * 0.92),
                y: hip.y + sin(kneeAng) * (l1 * 0.92) - 5 * s - leg.lift * 0.65
            )
            let liftedFoot = CGPoint(x: foot.x, y: foot.y - leg.lift)

            // Drop shadow over desktop windows
            var shadowPath = Path()
            shadowPath.move(to: CGPoint(x: hip.x, y: hip.y + 5 * s))
            shadowPath.addLine(to: CGPoint(x: knee.x, y: knee.y + 7 * s))
            shadowPath.addLine(to: CGPoint(x: foot.x, y: foot.y + 2 * s))
            context.stroke(
                shadowPath,
                with: .color(.black.opacity(0.38)),
                style: StrokeStyle(lineWidth: 2.6 * s, lineCap: .round, lineJoin: .round)
            )

            // Femur
            var femur = Path()
            femur.move(to: hip)
            femur.addLine(to: knee)
            context.stroke(
                femur,
                with: .color(Color(red: 0.82, green: 0.86, blue: 0.94)),
                style: StrokeStyle(lineWidth: 2.8 * s, lineCap: .round)
            )

            // Tibia / tarsus
            var tibia = Path()
            tibia.move(to: knee)
            tibia.addLine(to: liftedFoot)
            context.stroke(
                tibia,
                with: .color(Color(red: 0.72, green: 0.77, blue: 0.87)),
                style: StrokeStyle(lineWidth: 1.9 * s, lineCap: .round)
            )

            // Glowing knee joint
            let kr = 2.0 * s
            context.fill(Path(ellipseIn: CGRect(x: knee.x - kr, y: knee.y - kr, width: kr * 2, height: kr * 2)), with: .color(spider.accentColor))
        }

        // Spider body in local rotated space
        context.drawLayer { layerCtx in
            layerCtx.translateBy(x: spider.pos.x, y: spider.pos.y)
            layerCtx.rotate(by: .radians(spider.angle))

            let breath = sin(spider.bobPhase) * 0.65 * s

            // Body drop shadow
            layerCtx.fill(
                Path(ellipseIn: CGRect(x: -18 * s, y: -4.5 * s, width: 22 * s, height: 16 * s)),
                with: .color(.black.opacity(0.4))
            )

            // Twitching pedipalps / mandibles
            let jawSpread: CGFloat = spider.mode == .chewing ? (0.38 + abs(sin(spider.bobPhase * 1.4)) * 0.45) : 0.18
            for side in [-1.0, 1.0] as [CGFloat] {
                var jaw = Path()
                jaw.move(to: CGPoint(x: 9 * s, y: side * 3 * s))
                jaw.addQuadCurve(
                    to: CGPoint(x: 16 * s, y: side * (2 + jawSpread * 2.2) * s),
                    control: CGPoint(x: 14.5 * s, y: side * (5 + jawSpread * 6) * s)
                )
                layerCtx.stroke(jaw, with: .color(spider.accentColor), style: StrokeStyle(lineWidth: 2.2 * s, lineCap: .round))
            }

            // Abdomen
            let abdRect = CGRect(
                x: (-19.5 - breath * 0.4) * s,
                y: (-8.2 - breath * 0.2) * s,
                width: (21.5 + breath * 0.6) * s,
                height: (16.4 + breath * 0.4) * s
            )
            layerCtx.fill(Path(ellipseIn: abdRect), with: .color(Color(red: 0.11, green: 0.14, blue: 0.22)))
            layerCtx.stroke(Path(ellipseIn: abdRect), with: .color(Color.white.opacity(0.35)), lineWidth: 1.3 * s)

            // Cyber chevron stripes on abdomen
            var chev = Path()
            chev.move(to: CGPoint(x: -5 * s, y: -3.6 * s))
            chev.addLine(to: CGPoint(x: -9.5 * s, y: 0))
            chev.addLine(to: CGPoint(x: -5 * s, y: 3.6 * s))
            chev.move(to: CGPoint(x: -10.5 * s, y: -2.8 * s))
            chev.addLine(to: CGPoint(x: -14.5 * s, y: 0))
            chev.addLine(to: CGPoint(x: -10.5 * s, y: 2.8 * s))
            layerCtx.stroke(chev, with: .color(spider.accentColor), style: StrokeStyle(lineWidth: 1.9 * s, lineCap: .round, lineJoin: .round))

            // Cephalothorax (head)
            let headRect = CGRect(x: -3 * s, y: -6.5 * s, width: 15 * s, height: 13 * s)
            layerCtx.fill(Path(ellipseIn: headRect), with: .color(Color(red: 0.13, green: 0.17, blue: 0.27)))
            layerCtx.stroke(Path(ellipseIn: headRect), with: .color(Color.white.opacity(0.35)), lineWidth: 1.3 * s)

            // 4 Glowing Spider Eyes
            let eyeCol = spider.mode == .chewing ? Color(red: 0.98, green: 0.28, blue: 0.34) : spider.accentColor
            let eyes: [(CGFloat, CGFloat, CGFloat)] = [
                (9.8, -2.4, 1.8),
                (9.8,  2.4, 1.8),
                (8.2, -4.6, 1.2),
                (8.2,  4.6, 1.2)
            ]
            for (ex, ey, er) in eyes {
                let glow = CGRect(x: (ex - er * 1.9) * s, y: (ey - er * 1.9) * s, width: er * 3.8 * s, height: er * 3.8 * s)
                layerCtx.fill(Path(ellipseIn: glow), with: .color(eyeCol.opacity(0.42)))
                let dot = CGRect(x: (ex - er) * s, y: (ey - er) * s, width: er * 2 * s, height: er * 2 * s)
                layerCtx.fill(Path(ellipseIn: dot), with: .color(eyeCol))
            }
        }
    }
}
