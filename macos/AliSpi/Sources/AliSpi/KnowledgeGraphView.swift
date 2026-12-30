import SwiftUI

/// Refined Apple-style dark glass constellation / knowledge graph.
struct KnowledgeGraphView: View {
    @ObservedObject var client: CrawlerClient
    @ObservedObject var engine: SpiderEngine
    @Binding var selectedResultId: String?
    var targetLang: TargetLang

    var body: some View {
        VStack(spacing: 0) {
            // Subtle Apple section header
            HStack(spacing: 8) {
                Circle()
                    .fill(client.isCrawling ? Color(red: 1.0, green: 0.78, blue: 0.16) : Color(red: 0.19, green: 0.82, blue: 0.45))
                    .frame(width: 7, height: 7)
                Text(targetLang == .ru ? "Карта источников" : "Knowledge Graph")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                Spacer()
                Text(targetLang == .ru ? "\(client.results.count) узлов · Волна \(client.currentWave)" : "\(client.results.count) nodes · Wave \(client.currentWave)")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.65))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            // Constellation canvas
            GeometryReader { geo in
                TimelineView(.animation(paused: !client.isCrawling)) { timeline in
                    let now = timeline.date.timeIntervalSinceReferenceDate
                    let layout = computeGraphLayout(size: geo.size, now: now)

                    Canvas { ctx, size in
                        drawSubtleDotGrid(ctx: &ctx, size: size)

                        // Curved root -> language hub links
                        for hub in layout.langHubs {
                            var p = Path()
                            p.move(to: layout.rootPos)
                            let ctrl = CGPoint(x: (layout.rootPos.x + hub.pos.x) * 0.5, y: layout.rootPos.y)
                            p.addQuadCurve(to: hub.pos, control: ctrl)
                            ctx.stroke(p, with: .color(.white.opacity(0.16)), lineWidth: 1.1)
                        }

                        // Language hub -> source node links + glowing pulses
                        for node in layout.sourceNodes {
                            if let hub = layout.langHubs.first(where: { $0.lang == node.item.originalLang }) {
                                let col = engine.colorFor(node.item.type)
                                var p = Path()
                                p.move(to: hub.pos)
                                p.addLine(to: node.pos)
                                ctx.stroke(p, with: .color(col.opacity(node.isSelected ? 0.88 : 0.34)), lineWidth: node.isSelected ? 1.8 : 0.95)

                                let t = CGFloat((now * 0.85 + node.phase).truncatingRemainder(dividingBy: 1.0))
                                let px = node.pos.x + (hub.pos.x - node.pos.x) * t
                                let py = node.pos.y + (hub.pos.y - node.pos.y) * t
                                ctx.fill(Path(ellipseIn: CGRect(x: px - 2.1, y: py - 2.1, width: 4.2, height: 4.2)), with: .color(col.opacity(0.88)))
                            }
                        }

                        // Root query core
                        let rootR: CGFloat = 15
                        ctx.fill(
                            Path(ellipseIn: CGRect(x: layout.rootPos.x - rootR - 7, y: layout.rootPos.y - rootR - 7, width: (rootR + 7) * 2, height: (rootR + 7) * 2)),
                            with: .color(Color(red: 1.0, green: 0.22, blue: 0.38).opacity(0.2))
                        )
                        ctx.fill(
                            Path(ellipseIn: CGRect(x: layout.rootPos.x - rootR, y: layout.rootPos.y - rootR, width: rootR * 2, height: rootR * 2)),
                            with: .color(Color(red: 1.0, green: 0.22, blue: 0.38))
                        )
                        ctx.draw(
                            Text("Q").font(.system(size: 12, weight: .bold, design: .rounded)).foregroundColor(.white),
                            at: layout.rootPos,
                            anchor: .center
                        )

                        // Language hubs
                        for hub in layout.langHubs {
                            let r = hub.radius
                            ctx.fill(Path(ellipseIn: CGRect(x: hub.pos.x - r, y: hub.pos.y - r, width: r * 2, height: r * 2)), with: .color(Color(red: 0.12, green: 0.13, blue: 0.16)))
                            ctx.stroke(Path(ellipseIn: CGRect(x: hub.pos.x - r, y: hub.pos.y - r, width: r * 2, height: r * 2)), with: .color(.white.opacity(0.32)), lineWidth: 1.1)
                            ctx.draw(
                                Text(hub.lang).font(.system(size: min(11, r), weight: .semibold, design: .rounded)).foregroundColor(.white.opacity(0.9)),
                                at: hub.pos,
                                anchor: .center
                            )
                        }

                        // Source nodes
                        for node in layout.sourceNodes {
                            let col = engine.colorFor(node.item.type)
                            let r: CGFloat = node.isSelected ? 10.5 : (node.item.wave == 2 ? 7.0 : 8.4)
                            if node.isSelected {
                                ctx.fill(Path(ellipseIn: CGRect(x: node.pos.x - r - 6, y: node.pos.y - r - 6, width: (r + 6) * 2, height: (r + 6) * 2)), with: .color(col.opacity(0.28)))
                            }
                            ctx.fill(Path(ellipseIn: CGRect(x: node.pos.x - r, y: node.pos.y - r, width: r * 2, height: r * 2)), with: .color(Color(red: 0.08, green: 0.09, blue: 0.12)))
                            ctx.stroke(Path(ellipseIn: CGRect(x: node.pos.x - r, y: node.pos.y - r, width: r * 2, height: r * 2)), with: .color(col), lineWidth: node.isSelected ? 2.2 : 1.5)

                            ctx.draw(
                                Text(node.item.source.prefix(15)).font(.system(size: 11, weight: .medium)).foregroundColor(node.isSelected ? .white : .white.opacity(0.68)),
                                at: CGPoint(x: node.pos.x + r + 5, y: node.pos.y),
                                anchor: .leading
                            )
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { location in
                        if let hit = layout.sourceNodes.min(by: {
                            hypot($0.pos.x - location.x, $0.pos.y - location.y) < hypot($1.pos.x - location.x, $1.pos.y - location.y)
                        }), hypot(hit.pos.x - location.x, hit.pos.y - location.y) < 28 {
                            selectedResultId = hit.item.id
                            client.focusReading(on: hit.item)
                        }
                    }
                }
            }

            // Minimalist bottom activity pill
            if let lastLog = client.logs.last {
                HStack(spacing: 6) {
                    Image(systemName: "waveform")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.65))
                    Text(lastLog)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.72))
                        .lineLimit(1)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color.white.opacity(0.03))
            }
        }
        .background(Color.black.opacity(0.22))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.8)
        )
    }

    private func drawSubtleDotGrid(ctx: inout GraphicsContext, size: CGSize) {
        let step: CGFloat = 26
        var y: CGFloat = step
        while y < size.height {
            var x: CGFloat = step
            while x < size.width {
                ctx.fill(Path(ellipseIn: CGRect(x: x - 0.8, y: y - 0.8, width: 1.6, height: 1.6)), with: .color(.white.opacity(0.07)))
                x += step
            }
            y += step
        }
    }

    private struct HubNode {
        let lang: String
        let pos: CGPoint
        let radius: CGFloat
    }

    private struct SourceNodePos {
        let item: CrawlResultItem
        let pos: CGPoint
        let phase: Double
        let isSelected: Bool
    }

    private struct GraphLayout {
        let rootPos: CGPoint
        let langHubs: [HubNode]
        let sourceNodes: [SourceNodePos]
    }

    private func computeGraphLayout(size: CGSize, now: TimeInterval) -> GraphLayout {
        let rootPos = CGPoint(x: max(42, size.width * 0.14), y: size.height * 0.5)
        let activeLangs = Array(Set(client.expandedQueries.keys).union(Set(client.results.map(\.originalLang)))).sorted()
        let langs = activeLangs  // empty until a search starts

        let byLang = Dictionary(grouping: client.results, by: \.originalLang)
        var hubs: [HubNode] = []
        var sourcePositions: [SourceNodePos] = []
        let hubX = size.width * 0.40
        let top: CGFloat = 22
        let usableH = max(40, size.height - top * 2)

        // Every language gets a share of the height that matches its number of sources, so nothing piles up at the edges
        let slots = langs.map { CGFloat(max(1, byLang[$0]?.count ?? 0)) }
        let rowH = usableH / max(1, slots.reduce(0, +))
        let step = min(44, rowH)
        let twoColumns = step < 22  // circles and names would touch
        let hubStep = usableH / CGFloat(max(1, langs.count))
        var slotTop = top
        var row = 0

        for (i, lang) in langs.enumerated() {
            let slotH = slots[i] * rowH
            let centerY = slotTop + slotH / 2
            slotTop += slotH
            let wobble = CGFloat(sin(now * 1.0 + Double(i))) * 2.0
            hubs.append(HubNode(lang: lang, pos: CGPoint(x: hubX + wobble, y: top + (CGFloat(i) + 0.5) * hubStep), radius: min(12.5, hubStep / 2 - 1)))

            let group = byLang[lang] ?? []
            for (idx, item) in group.enumerated() {
                let column: CGFloat = twoColumns ? (row % 2 == 0 ? 0.55 : 0.77) : (item.wave == 2 ? 0.77 : 0.62)
                let jitterX: CGFloat = twoColumns ? 0 : (idx % 2 == 0 ? -14 : 14)
                row += 1
                let floatY = CGFloat(sin(now * 1.5 + Double(idx * 3))) * 2.0
                sourcePositions.append(SourceNodePos(
                    item: item,
                    pos: CGPoint(
                        x: min(size.width - 100, max(hubX + 44, size.width * column + jitterX)),
                        y: centerY + (CGFloat(idx) - CGFloat(group.count - 1) / 2) * step + floatY
                    ),
                    phase: Double(idx) * 0.27,
                    isSelected: item.id == selectedResultId
                ))
            }
        }

        return GraphLayout(rootPos: rootPos, langHubs: hubs, sourceNodes: sourcePositions)
    }
}
