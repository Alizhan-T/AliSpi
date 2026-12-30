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

                // 7. The spiders
                for spider in engine.spiders where spider.mode != .hidden {
                    drawSpider(context: &context, spider: spider, portal: portal, now: now)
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

    private func drawSpider(context: inout GraphicsContext, spider: SpiderEntity, portal: CGPoint, now: TimeInterval) {
        let s = spider.scale

        // A thread back to the portal, but not while strolling after the cursor
        if spider.mode != .patrol || !engine.followCursor {
            let tail = spider.localToWorld(fwd: -27 * s, side: 0)
            var thread = Path()
            thread.move(to: portal)
            thread.addQuadCurve(to: tail, control: CGPoint(x: (portal.x + tail.x) * 0.5, y: (portal.y + tail.y) * 0.5 + 16))
            context.stroke(thread, with: .color(.white.opacity(0.16)), style: StrokeStyle(lineWidth: 0.75, dash: [3, 5]))
        }

        SpiderFigure.draw(
            context: &context, pos: spider.pos, heading: spider.angle, scale: s,
            feet: spider.legs.map { SpiderFigure.Foot(bone: $0.cfg, pos: $0.pos, lift: $0.lift / (11 * s)) },
            sec: now, look: .init(style: engine.style, surface: .unknown, fangs: spider.fangFlare)
        )
    }
}
