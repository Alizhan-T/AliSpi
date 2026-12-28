import SwiftUI

/// Live constellation / knowledge graph inspired by cyber-terminal split views.
/// Connects: Query Root -> Language Hubs (EN/ZH/JA/DE/KO/RU/...) -> Wave 1 & Wave 2 Discovered Sources.
struct KnowledgeGraphView: View {
    @ObservedObject var client: CrawlerClient
    @ObservedObject var engine: SpiderEngine
    @Binding var selectedResultId: String?

    var body: some View {
        VStack(spacing: 0) {
            // Sub-header
            HStack(spacing: 8) {
                Circle()
                    .fill(client.isCrawling ? Color(red: 1.0, green: 0.18, blue: 0.48) : Color(red: 0.16, green: 0.86, blue: 0.56))
                    .frame(width: 7, height: 7)
                Text("KNOWLEDGE GRAPH")
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.88))
                Spacer()
                Text("\(client.results.count) NODES · W\(client.currentWave)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Color(red: 0.98, green: 0.76, blue: 0.18))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color.white.opacity(0.03))

            // Interactive constellation canvas
            GeometryReader { geo in
                TimelineView(.animation) { timeline in
                    let now = timeline.date.timeIntervalSinceReferenceDate
                    let layout = computeGraphLayout(size: geo.size, now: now)

                    Canvas { ctx, size in
                        drawGrid(ctx: &ctx, size: size)

                        // Draw edges: root -> lang hubs
                        for hub in layout.langHubs {
                            var p = Path()
                            p.move(to: layout.rootPos)
                            let ctrl = CGPoint(x: (layout.rootPos.x + hub.pos.x) * 0.5, y: layout.rootPos.y)
                            p.addQuadCurve(to: hub.pos, control: ctrl)
                            ctx.stroke(p, with: .color(Color(red: 0.98, green: 0.76, blue: 0.18).opacity(0.42)), lineWidth: 1.2)
                        }

                        // Draw edges: lang hub -> source nodes
                        for node in layout.sourceNodes {
                            if let hub = layout.langHubs.first(where: { $0.lang == node.item.originalLang }) {
                                let col = engine.colorFor(node.item.type)
                                var p = Path()
                                p.move(to: hub.pos)
                                p.addLine(to: node.pos)
                                ctx.stroke(p, with: .color(col.opacity(node.isSelected ? 0.9 : 0.34)), lineWidth: node.isSelected ? 1.8 : 0.9)

                                // Pulse traveling from source back to hub
                                let t = CGFloat((now * 0.85 + node.phase).truncatingRemainder(dividingBy: 1.0))
                                let px = node.pos.x + (hub.pos.x - node.pos.x) * t
                                let py = node.pos.y + (hub.pos.y - node.pos.y) * t
                                ctx.fill(Path(ellipseIn: CGRect(x: px - 2, y: py - 2, width: 4, height: 4)), with: .color(col.opacity(0.85)))
                            }
                        }

                        // Draw root query node
                        let rootR: CGFloat = 15
                        ctx.fill(
                            Path(ellipseIn: CGRect(x: layout.rootPos.x - rootR - 6, y: layout.rootPos.y - rootR - 6, width: (rootR + 6) * 2, height: (rootR + 6) * 2)),
                            with: .color(Color(red: 0.98, green: 0.76, blue: 0.18).opacity(0.18))
                        )
                        ctx.fill(
                            Path(ellipseIn: CGRect(x: layout.rootPos.x - rootR, y: layout.rootPos.y - rootR, width: rootR * 2, height: rootR * 2)),
                            with: .color(Color(red: 0.98, green: 0.76, blue: 0.18))
                        )
                        ctx.draw(
                            Text("Q").font(.system(size: 11, weight: .black, design: .monospaced)).foregroundColor(.black),
                            at: layout.rootPos,
                            anchor: .center
                        )

                        // Draw language hubs
                        for hub in layout.langHubs {
                            let r: CGFloat = 12
                            ctx.fill(Path(ellipseIn: CGRect(x: hub.pos.x - r, y: hub.pos.y - r, width: r * 2, height: r * 2)), with: .color(Color(red: 0.08, green: 0.11, blue: 0.18)))
                            ctx.stroke(Path(ellipseIn: CGRect(x: hub.pos.x - r, y: hub.pos.y - r, width: r * 2, height: r * 2)), with: .color(Color(red: 0.98, green: 0.76, blue: 0.18).opacity(0.85)), lineWidth: 1.3)
                            ctx.draw(
                                Text(hub.lang).font(.system(size: 8.5, weight: .bold, design: .monospaced)).foregroundColor(.white),
                                at: hub.pos,
                                anchor: .center
                            )
                        }

                        // Draw source nodes
                        for node in layout.sourceNodes {
                            let col = engine.colorFor(node.item.type)
                            let r: CGFloat = node.isSelected ? 10.5 : (node.item.wave == 2 ? 6.8 : 8.2)
                            if node.isSelected {
                                ctx.fill(Path(ellipseIn: CGRect(x: node.pos.x - r - 5, y: node.pos.y - r - 5, width: (r + 5) * 2, height: (r + 5) * 2)), with: .color(col.opacity(0.3)))
                            }
                            ctx.fill(Path(ellipseIn: CGRect(x: node.pos.x - r, y: node.pos.y - r, width: r * 2, height: r * 2)), with: .color(Color(red: 0.05, green: 0.07, blue: 0.12)))
                            ctx.stroke(Path(ellipseIn: CGRect(x: node.pos.x - r, y: node.pos.y - r, width: r * 2, height: r * 2)), with: .color(col), lineWidth: node.isSelected ? 2.2 : 1.4)

                            // Compact domain tag
                            ctx.draw(
                                Text(node.item.source.prefix(14)).font(.system(size: 8.5, design: .monospaced)).foregroundColor(node.isSelected ? .white : .white.opacity(0.68)),
                                at: CGPoint(x: node.pos.x, y: node.pos.y + r + 8),
                                anchor: .center
                            )
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { location in
                        // Select nearest graph node to inspect in Live Reader
                        if let hit = layout.sourceNodes.min(by: {
                            hypot($0.pos.x - location.x, $0.pos.y - location.y) < hypot($1.pos.x - location.x, $1.pos.y - location.y)
                        }), hypot(hit.pos.x - location.x, hit.pos.y - location.y) < 28 {
                            selectedResultId = hit.item.id
                            client.focusReading(on: hit.item)
                        }
                    }
                }
            }
            .background(Color(red: 0.025, green: 0.032, blue: 0.055))

            // Amber live log bar (Bloomberg terminal style)
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(client.logs.suffix(2).enumerated()), id: \.offset) { idx, line in
                    Text(line)
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(idx == 1 || client.logs.count == 1 ? Color(red: 0.98, green: 0.78, blue: 0.22) : .white.opacity(0.5))
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color(red: 0.12, green: 0.09, blue: 0.02).opacity(0.55))
        }
    }

    private func drawGrid(ctx: inout GraphicsContext, size: CGSize) {
        var grid = Path()
        let step: CGFloat = 28
        var x = step
        while x < size.width {
            grid.move(to: CGPoint(x: x, y: 0))
            grid.addLine(to: CGPoint(x: x, y: size.height))
            x += step
        }
        var y = step
        while y < size.height {
            grid.move(to: CGPoint(x: 0, y: y))
            grid.addLine(to: CGPoint(x: size.width, y: y))
            y += step
        }
        ctx.stroke(grid, with: .color(.white.opacity(0.035)), lineWidth: 0.7)
    }

    private struct HubNode {
        let lang: String
        let pos: CGPoint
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
        let rootPos = CGPoint(x: max(44, size.width * 0.14), y: size.height * 0.5)
        let activeLangs = Array(Set(client.expandedQueries.keys).union(Set(client.results.map(\.originalLang)))).sorted()
        let langs = activeLangs.isEmpty ? ["EN", "ZH", "JA", "DE", "KO", "RU"] : activeLangs

        var hubs: [HubNode] = []
        let hubX = size.width * 0.42
        let topPad: CGFloat = 34
        let usableH = max(40, size.height - topPad * 2)

        for (i, lang) in langs.enumerated() {
            let frac = langs.count > 1 ? CGFloat(i) / CGFloat(langs.count - 1) : 0.5
            let wobble = CGFloat(sin(now * 1.1 + Double(i))) * 2.5
            let pos = CGPoint(x: hubX + wobble, y: topPad + frac * usableH)
            hubs.append(HubNode(lang: lang, pos: pos))
        }

        // Fan out source nodes to the right of their language hub
        var byLang: [String: [CrawlResultItem]] = [:]
        for item in client.results {
            byLang[item.originalLang, default: []].append(item)
        }

        var sourcePositions: [SourceNodePos] = []
        for hub in hubs {
            let group = byLang[hub.lang] ?? []
            for (idx, item) in group.enumerated() {
                let colLayer: CGFloat = item.wave == 2 ? 0.86 : 0.68
                let spread = CGFloat(idx - (group.count - 1) / 2) * 32
                let jitterX = CGFloat((idx % 2 == 0 ? -1 : 1) * 14)
                let floatY = CGFloat(sin(now * 1.6 + Double(idx * 3))) * 2.5
                let px = min(size.width - 36, max(hubX + 46, size.width * colLayer + jitterX))
                let py = min(size.height - 26, max(24, hub.pos.y + spread + floatY))
                sourcePositions.append(SourceNodePos(
                    item: item,
                    pos: CGPoint(x: px, y: py),
                    phase: Double(idx) * 0.27,
                    isSelected: item.id == selectedResultId
                ))
            }
        }

        return GraphLayout(rootPos: rootPos, langHubs: hubs, sourceNodes: sourcePositions)
    }
}
