import AppKit
import SwiftUI

struct SpiderOverlayView: View {
    @ObservedObject var engine: SpiderEngine

    var body: some View {
        TimelineView(.animation(paused: !engine.isAnimating || !engine.overlayEnabled)) { timeline in
            Canvas { context, _ in
                let now = timeline.date.timeIntervalSinceReferenceDate
                engine.step(now: now)

                guard engine.overlayEnabled else { return }
                // One spider at a time; it returns to the desktop when the window is hidden or another app is in front
                if engine.windowStage != nil && NSApp.keyWindow != nil { return }
                let portal = engine.portalPoint

                let showsFinds = !(engine.windowCoversDesktop && NSApp.keyWindow != nil)
                if showsFinds {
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

        let glyph = Text(node.type.shortGlyph).font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundColor(col)
        context.draw(glyph, at: center, anchor: .center)

        let badgeCenter = CGPoint(x: center.x + r * 0.82, y: center.y - r * 0.72)
        context.fill(Path(roundedRect: CGRect(x: badgeCenter.x - 11, y: badgeCenter.y - 7.5, width: 22, height: 15), cornerRadius: 4), with: .color(col))
        context.draw(Text(node.lang).font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundColor(.black), at: badgeCenter, anchor: .center)

        let labelStr = node.state == .crawling
            ? "\(node.lang)→\(engine.targetLang.rawValue.uppercased())"
            : (node.wave == 2 ? "W2·\(node.source)" : node.source)
        let label = context.resolve(
            Text(labelStr).font(.system(size: 11, weight: .medium, design: .rounded)).foregroundColor(.white.opacity(0.92))
        )
        let labelWidth = label.measure(in: CGSize(width: 240, height: 20)).width + 12
        let bgRect = CGRect(x: center.x - labelWidth / 2, y: center.y + r + 4, width: labelWidth, height: 18)
        context.fill(Path(roundedRect: bgRect, cornerRadius: 5), with: .color(Color.black.opacity(0.76)))
        context.draw(label, at: CGPoint(x: center.x, y: center.y + r + 13), anchor: .center)
    }

    /// #5 Shadow Recluse — ultra-skinny matte-black organic predator with realistic drop shadows and 2 sharp crimson eyes.
    private func drawPredatorSpider(context: inout GraphicsContext, spider: SpiderEntity, portal: CGPoint, now: TimeInterval) {
        let s = spider.scale
        let crimson = engine.style.accent
        let rim = engine.style.tinted((1, 1, 1), by: 0.6)

        // Hairline organic silk dragline back to portal (not while strolling after the cursor)
        if spider.mode != .patrol || !engine.followCursor {
            let tail = spider.localToWorld(fwd: -20 * s, side: 0)
            var dragline = Path()
            dragline.move(to: portal)
            dragline.addQuadCurve(to: tail, control: CGPoint(x: (portal.x + tail.x) * 0.5, y: (portal.y + tail.y) * 0.5 + 16))
            context.stroke(dragline, with: .color(.white.opacity(0.16)), style: StrokeStyle(lineWidth: 0.75, dash: [3, 5]))
        }

        // 8 Razor-thin tapered matte-black Shadow Recluse legs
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
            let kneeAng = baseAng + bendDir * alpha * 0.56
            let knee = CGPoint(
                x: hip.x + cos(kneeAng) * (l1 * 0.94),
                y: hip.y + sin(kneeAng) * (l1 * 0.94) - 7.5 * s - leg.lift * 0.75
            )
            let liftedFoot = CGPoint(x: foot.x, y: foot.y - leg.lift)

            // Crisp realistic grounded drop shadow over wallpaper & macOS windows
            var shadow = Path()
            shadow.move(to: CGPoint(x: hip.x, y: hip.y + 6.5 * s))
            shadow.addLine(to: CGPoint(x: knee.x, y: knee.y + 10.5 * s))
            shadow.addLine(to: CGPoint(x: foot.x, y: foot.y + 2.0 * s))
            context.stroke(shadow, with: .color(.black.opacity(0.36)), style: StrokeStyle(lineWidth: 2.3 * s, lineCap: .round, lineJoin: .round))

            // Slender tapered obsidian femur
            let femurPoly = taperedSegment(from: hip, to: knee, startHalfWidth: 1.42 * s, endHalfWidth: 0.82 * s)
            context.fill(femurPoly, with: .color(engine.style.tinted((0.035, 0.038, 0.05), by: 0.5)))
            context.stroke(femurPoly, with: .color(rim.opacity(0.40)), lineWidth: 0.58 * s)

            // Needle-thin tapered black tibia/tarsus claw
            let tibiaPoly = taperedSegment(from: knee, to: liftedFoot, startHalfWidth: 0.80 * s, endHalfWidth: 0.14 * s)
            context.fill(tibiaPoly, with: .color(engine.style.tinted((0.045, 0.048, 0.062), by: 0.45)))
            context.stroke(tibiaPoly, with: .color(rim.opacity(0.32)), lineWidth: 0.46 * s)
        }

        // Ultra-skinny Shadow Recluse body in local rotated space
        context.drawLayer { layerCtx in
            layerCtx.translateBy(x: spider.pos.x, y: spider.pos.y)
            layerCtx.rotate(by: .radians(spider.angle))

            let breath = sin(spider.bobPhase) * 0.35 * s
            let flare = spider.fangFlare

            // Realistic grounded body shadow
            layerCtx.fill(
                Path(ellipseIn: CGRect(x: -20 * s, y: -3.2 * s, width: 29 * s, height: 11.5 * s)),
                with: .color(.black.opacity(0.38))
            )

            // Matte-black opening chelicerae / fangs
            for side in [-1.0, 1.0] as [CGFloat] {
                var fang = Path()
                let spread = (1.8 + flare * 6.0) * s
                fang.move(to: CGPoint(x: 7.5 * s, y: side * 2.2 * s))
                fang.addQuadCurve(
                    to: CGPoint(x: (15.5 + flare * 3.8) * s, y: side * (1.6 + flare * 1.9) * s),
                    control: CGPoint(x: 12.5 * s, y: side * (3.1 + spread * 0.8))
                )
                fang.addQuadCurve(
                    to: CGPoint(x: 8.8 * s, y: side * 1.0 * s),
                    control: CGPoint(x: 11.8 * s, y: side * (1.6 + spread * 0.25))
                )
                fang.closeSubpath()
                layerCtx.fill(fang, with: .color(Color(red: 0.04, green: 0.045, blue: 0.06)))
                layerCtx.stroke(fang, with: .color(.white.opacity(0.42)), lineWidth: 0.65 * s)
            }

            // Slim matte-black recluse abdomen
            let abdRect = CGRect(
                x: (-20.4 - breath * 0.3) * s,
                y: (-4.4 - breath * 0.15) * s,
                width: (17.6 + breath * 0.4) * s,
                height: (8.8 + breath * 0.3) * s
            )
            layerCtx.fill(Path(ellipseIn: abdRect), with: .color(engine.style.tinted((0.032, 0.035, 0.048), by: 0.42)))
            layerCtx.stroke(Path(ellipseIn: abdRect), with: .color(.white.opacity(0.42)), lineWidth: 0.7 * s)

            // Narrow matte-black violin cephalothorax
            let headRect = CGRect(x: -3.7 * s, y: -4.1 * s, width: 12.4 * s, height: 8.2 * s)
            layerCtx.fill(Path(ellipseIn: headRect), with: .color(engine.style.tinted((0.038, 0.042, 0.056), by: 0.42)))
            layerCtx.stroke(Path(ellipseIn: headRect), with: .color(.white.opacity(0.42)), lineWidth: 0.7 * s)

            // ONLY 2 razor-sharp glowing crimson hunter eyes (pure Apple minimalism + terrifying realism)
            let eyeCol = spider.mode == .lunging || spider.mode == .chewing
                ? Color(red: 1.0, green: 0.42, blue: 0.12)
                : crimson
            for ey in [-1.65, 1.65] as [CGFloat] {
                let er: CGFloat = 1.25 * s
                let ex: CGFloat = 7.7 * s
                let glow = CGRect(x: ex - er * 2.4, y: ey * s - er * 2.4, width: er * 4.8, height: er * 4.8)
                layerCtx.fill(Path(ellipseIn: glow), with: .color(eyeCol.opacity(0.42)))
                let dot = CGRect(x: ex - er, y: ey * s - er, width: er * 2, height: er * 2)
                layerCtx.fill(Path(ellipseIn: dot), with: .color(eyeCol))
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
