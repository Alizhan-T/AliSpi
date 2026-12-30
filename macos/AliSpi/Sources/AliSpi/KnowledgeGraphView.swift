import SwiftUI

/// The spider's "brain": finds scattered in clusters by kind, with the spider walking from one to the next.
struct KnowledgeGraphView: View {
    @ObservedObject var client: CrawlerClient
    @ObservedObject var engine: SpiderEngine
    @Binding var selectedResultId: String?
    var targetLang: TargetLang

    @StateObject private var brain = BrainSimulation()
    @ObservedObject private var memory = BrainMemory.shared
    @State private var hoveredId: String?

    private var ru: Bool { targetLang == .ru }

    var body: some View {
        VStack(spacing: 0) {
            header

            GeometryReader { geo in
                TimelineView(.animation(paused: !brain.needsAnimation)) { timeline in
                    Canvas { ctx, size in
                        brain.step(now: timeline.date.timeIntervalSinceReferenceDate, size: size, speed: engine.speedMultiplier)
                        brain.draw(
                            context: &ctx,
                            size: size,
                            languages: client.expandedQueries.keys.sorted(),
                            hits: client.langHits,
                            past: memory.past,
                            style: engine.style,
                            hoveredId: hoveredId,
                            color: engine.colorFor,
                            label: { $0.label(lang: targetLang) }
                        )
                    }
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    guard case .active(let point) = phase else {
                        hoveredId = nil
                        return
                    }
                    let id = brain.node(at: point, size: geo.size)
                    if id != hoveredId {
                        hoveredId = id
                        if let id { brain.call(to: id) }
                    }
                }
                .onTapGesture { point in
                    let id = brain.node(at: point, size: geo.size)
                    brain.focus(on: id)
                    selectedResultId = id
                    if let item = client.results.first(where: { $0.id == id }) { client.focusReading(on: item) }
                }
                .overlay(alignment: .topLeading) { hoverCard(in: geo.size) }
                .onChange(of: geo.size, initial: true) { _, size in brain.resize(to: size) }
            }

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
        .background(Color(red: 0.035, green: 0.042, blue: 0.075).opacity(0.85))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.8)
        )
        .onAppear { sync() }
        .onDisappear { engine.leaveWindowStage("brain") }
        .onChange(of: client.discoveredTabs.count) { _, _ in sync() }
        .onChange(of: client.results.count) { _, _ in sync() }
        .onChange(of: client.isCrawling) { _, _ in sync() }
    }

    private func sync() {
        brain.sync(found: client.discoveredTabs, results: client.results, crawling: client.isCrawling)
        if brain.isEmpty { engine.leaveWindowStage("brain") } else { engine.windowStage = "brain" }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(client.isCrawling ? Color(red: 1.0, green: 0.78, blue: 0.16) : Color(red: 0.19, green: 0.82, blue: 0.45))
                .frame(width: 7, height: 7)
            Text(ru ? "Карта источников" : "Knowledge Graph")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
            Spacer()
            Text(ru ? "находок: \(client.results.count) · волна \(client.currentWave)" : "finds: \(client.results.count) · wave \(client.currentWave)")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.65))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private func hoverCard(in size: CGSize) -> some View {
        if let id = hoveredId, let item = client.results.first(where: { $0.id == id }), let point = brain.screenPoint(of: id, size: size) {
            let width: CGFloat = min(250, size.width - 16)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.source)
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(engine.colorFor(item.type))
                Text(item.translatedTitle)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                Text(item.translatedSnippet)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(3)
            }
            .padding(10)
            .frame(width: width, alignment: .leading)
            .background(Color(red: 0.09, green: 0.10, blue: 0.135).opacity(0.97))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.white.opacity(0.16), lineWidth: 0.8))
            .shadow(color: .black.opacity(0.4), radius: 12, y: 6)
            .offset(
                x: max(8, min(size.width - width - 8, point.x - width / 2)),
                y: point.y > size.height * 0.52 ? max(4, point.y - 128) : point.y + 20
            )
            .allowsHitTesting(false)
        }
    }
}

// MARK: - Simulation

@MainActor
private final class BrainSimulation: ObservableObject {
    private struct Fact {
        let angle: CGFloat
        let distance: CGFloat
        let size: CGFloat
        let phase: CGFloat
    }

    private struct Node {
        let id: String
        let type: SourceType
        let lang: String
        let source: String
        let radius: CGFloat  // the better the match, the larger
        var facts: [Fact] = []
        var captured = false
        var visited = false
        var open: CGFloat = 0  // how far its facts have spread
        var appear: CGFloat = 0
        var pos: CGPoint
        var target: CGPoint
    }

    /// A piece of text on its way from the reader to its place in the brain
    private struct Chip {
        let nodeId: String
        var t: CGFloat
    }

    @Published private(set) var needsAnimation = false
    var isEmpty: Bool { nodes.isEmpty }

    private var nodes: [Node] = []
    private var chips: [Chip] = []
    private var trail: [String] = []
    private var size: CGSize = .zero
    private var showsLabels = true
    private var crawling = false

    private var spider = PredSpiderRig(pos: .zero, heading: 0, scale: 0.86)
    private var goalId: String?
    private var calledId: String?
    private var focusedId: String?
    private var dwell: CGFloat = 0
    private var visits = 0
    private var stroll: CGFloat = 0
    private var stillTime: CGFloat = 0

    private var zoom: CGFloat = 1
    private var center: CGPoint = .zero
    private var clock: CGFloat = 0
    private var lastTick: TimeInterval = 0

    private static let strollSeconds: CGFloat = 16
    private static let minLabelArea: CGFloat = 2900

    private var core: CGPoint { CGPoint(x: size.width * 0.21, y: size.height * 0.5) }

    // MARK: Input

    func resize(to newSize: CGSize) {
        guard newSize.width > 60, newSize.height > 60, newSize != size else { return }
        let first = size == .zero
        size = newSize
        if first || nodes.isEmpty {
            center = CGPoint(x: size.width / 2, y: size.height / 2)
            spider.teleport(to: core, heading: 0)
        }
        arrange()
        if first { nodes.indices.forEach { nodes[$0].pos = nodes[$0].target } }
        wake()
    }

    func sync(found: [DiscoveredNodePayload], results: [CrawlResultItem], crawling: Bool) {
        self.crawling = crawling
        let ids = Set(found.map(\.id))
        if nodes.contains(where: { !ids.contains($0.id) }) {  // a new search or a reset
            nodes = []
            chips = []
            trail = []
            goalId = nil
            calledId = nil
            focusedId = nil
            visits = 0
            spider.teleport(to: core, heading: 0)
        }
        stroll = 0
        let reopened = nodes.isEmpty && !crawling
        let known = Set(nodes.map(\.id))
        for (rank, item) in found.enumerated() where !known.contains(item.id) {
            nodes.append(Node(
                id: item.id, type: item.type, lang: item.lang, source: item.source,
                radius: 9.5 - 4 * CGFloat(rank) / CGFloat(max(12, found.count)),
                pos: core, target: core
            ))
        }
        let byId = Dictionary(results.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for i in nodes.indices where !nodes[i].captured {
            guard let item = byId[nodes[i].id] else { continue }
            nodes[i].captured = true
            nodes[i].facts = Self.facts(for: item)
            if reopened {
                nodes[i].visited = true
                nodes[i].open = 1
                nodes[i].appear = 1
            } else {
                chips.append(Chip(nodeId: item.id, t: -CGFloat(chips.count) * 0.12))
            }
        }
        arrange()
        if reopened { nodes.indices.forEach { nodes[$0].pos = nodes[$0].target } }
        wake()
    }

    func call(to id: String) {
        calledId = id
        wake()
    }

    func focus(on id: String?) {
        focusedId = id
        if let id { calledId = id }
        wake()
    }

    func node(at point: CGPoint, size: CGSize) -> String? {
        nodes
            .map { (id: $0.id, gap: hypot(screen($0.pos, size).x - point.x, screen($0.pos, size).y - point.y)) }
            .filter { $0.gap < 24 }
            .min { $0.gap < $1.gap }?.id
    }

    func screenPoint(of id: String, size: CGSize) -> CGPoint? {
        nodes.first { $0.id == id }.map { screen($0.pos, size) }
    }

    private func wake() {
        stillTime = 0
        if !needsAnimation { needsAnimation = true }
    }

    /// The richer the text, the more dots around the find
    private static func facts(for item: CrawlResultItem) -> [Fact] {
        var random = SeededRandom(text: item.url)
        let count = min(18, 4 + (item.highlights?.count ?? 0) * 2 + item.translatedSnippet.count / 60)
        return (0..<count).map { _ in
            Fact(
                angle: random.next(in: 0...(2 * .pi)),
                distance: random.next(in: 14...32),
                size: random.next(in: 1.0...2.5),
                phase: random.next(in: 0...(2 * .pi))
            )
        }
    }

    // MARK: Layout

    /// Clusters by kind stand apart, finds inside them are scattered, and nothing lies on top of anything else.
    private func arrange() {
        guard size != .zero, !nodes.isEmpty else { return }
        var kinds: [SourceType] = []
        for node in nodes where !kinds.contains(node.type) { kinds.append(node.type) }
        let places: [[(CGFloat, CGFloat)]] = [
            [(0.48, 0.50)],
            [(0.30, 0.28), (0.74, 0.80)],
            [(0.20, 0.22), (0.84, 0.36), (0.36, 0.86)],
            [(0.12, 0.20), (0.78, 0.14), (0.90, 0.78), (0.24, 0.86)],
            [(0.10, 0.18), (0.60, 0.08), (0.96, 0.48), (0.58, 0.92), (0.08, 0.84)],
        ]
        let area = CGRect(x: size.width * 0.33, y: 34, width: max(80, size.width * 0.67 - 112), height: max(60, size.height - 54))
        showsLabels = area.width * area.height / CGFloat(nodes.count) > Self.minLabelArea
        let reach = CGSize(width: area.width * (kinds.count == 1 ? 0.48 : 0.34), height: area.height * (kinds.count == 1 ? 0.46 : 0.26))

        var points: [CGPoint] = nodes.map { node in
            var random = SeededRandom(text: node.id)
            let kind = kinds.firstIndex(of: node.type) ?? 0
            let (u, v) = places[min(kinds.count, places.count) - 1][min(kind, places.count - 1)]
            let angle = random.next(in: 0...(2 * .pi))
            let distance = sqrt(random.next())
            return CGPoint(
                x: area.minX + area.width * u + cos(angle) * distance * reach.width,
                y: area.minY + area.height * v + sin(angle) * distance * reach.height
            )
        }
        let gap = showsLabels ? CGSize(width: 134, height: 27) : CGSize(width: 32, height: 26)
        let kindGap = showsLabels ? CGSize(width: 150, height: 52) : CGSize(width: 50, height: 46)  // room for the name of the cluster
        for _ in 0..<160 {
            for i in points.indices {
                for j in points.indices where j > i {
                    var dx = points[j].x - points[i].x
                    let dy = points[j].y - points[i].y
                    if abs(dx) < 0.01 && abs(dy) < 0.01 { dx = 0.5 }
                    let need = nodes[i].type == nodes[j].type ? gap : kindGap
                    let apart = sqrt((dx / need.width) * (dx / need.width) + (dy / need.height) * (dy / need.height))
                    guard apart < 1 else { continue }
                    let push = (1 - apart) * 0.5 / max(0.05, apart)
                    points[i].x -= dx * push * 0.5
                    points[i].y -= dy * push * 0.5
                    points[j].x += dx * push * 0.5
                    points[j].y += dy * push * 0.5
                }
            }
            for i in points.indices {
                points[i].x = min(area.maxX, max(area.minX, points[i].x))
                points[i].y = min(area.maxY, max(area.minY, points[i].y))
            }
        }
        for i in nodes.indices { nodes[i].target = points[i] }
    }

    // MARK: Motion

    func step(now: TimeInterval, size: CGSize, speed: CGFloat) {
        guard needsAnimation, self.size != .zero else { return }
        defer { lastTick = now }
        guard lastTick > 0, now > lastTick else { return }
        let dt = CGFloat(min(0.05, now - lastTick))
        clock += dt

        for i in nodes.indices {
            let k = min(1, dt * 5)
            nodes[i].appear += (1 - nodes[i].appear) * min(1, dt * 4)
            nodes[i].pos.x += (nodes[i].target.x - nodes[i].pos.x) * k
            nodes[i].pos.y += (nodes[i].target.y - nodes[i].pos.y) * k
            if nodes[i].visited { nodes[i].open += (1 - nodes[i].open) * min(1, dt * 3.2) }
        }
        for i in chips.indices.reversed() {
            chips[i].t += dt * 1.35
            if chips[i].t >= 1 { chips.remove(at: i) }
        }
        let hasFresh = nodes.contains { $0.captured && !$0.visited }
        if !crawling && !hasFresh { stroll += dt }
        moveSpider(dt: dt * max(0.8, min(2.6, speed)))
        moveCamera(dt: dt)

        let moving = crawling || !chips.isEmpty || goalId != nil || calledId != nil || hasFresh
            || (!nodes.isEmpty && stroll < Self.strollSeconds)
        stillTime = moving ? 0 : stillTime + dt
        if stillTime > 1.6 {
            Task { @MainActor in
                if self.stillTime > 1.6 { self.needsAnimation = false }
            }
        }
    }

    private func moveSpider(dt: CGFloat) {
        guard !nodes.isEmpty else { return }
        if let called = calledId, goalId != called {
            goalId = called
            dwell = 0
        }
        if goalId == nil { goalId = nextGoal() }
        guard let id = goalId, let i = nodes.firstIndex(where: { $0.id == id }) else {
            goalId = nil
            spider.probe = 0.3
            spider.moveTo(spider.pos.x, spider.pos.y, maxSpeed: 0, dt: dt, sec: Double(clock))
            return
        }
        let node = nodes[i].pos
        let away = atan2(spider.pos.y - node.y, spider.pos.x - node.x)
        let stop = CGPoint(x: node.x + cos(away) * (nodes[i].radius + 15), y: node.y + sin(away) * (nodes[i].radius + 15))
        let hurry: CGFloat = nodes[i].visited && calledId == nil ? 90 : 330
        let left = spider.moveTo(stop.x, stop.y, maxSpeed: hurry, dt: dt, sec: Double(clock), lookAt: hypot(stop.x - spider.pos.x, stop.y - spider.pos.y) < 26 ? node : nil)
        guard left < 7 else {
            spider.probe = 0.2
            return
        }
        spider.probe = 1
        dwell += dt
        guard dwell > (nodes[i].visited ? 0.9 : 0.5) else { return }
        dwell = 0
        if nodes[i].captured && !nodes[i].visited {
            nodes[i].visited = true
            visits += 1
        }
        if trail.last != id { trail = (trail + [id]).suffix(40) }
        if calledId == id { calledId = nil }
        goalId = nil
    }

    /// A new find nearby first, then an unhurried walk over the web
    private func nextGoal() -> String? {
        func nearest(_ list: [Node]) -> [Node] {
            list.sorted { hypot($0.pos.x - spider.pos.x, $0.pos.y - spider.pos.y) < hypot($1.pos.x - spider.pos.x, $1.pos.y - spider.pos.y) }
        }
        let fresh = nodes.filter { $0.captured && !$0.visited }
        if !fresh.isEmpty { return nearest(fresh).prefix(3).randomElement()?.id }
        guard crawling || stroll < Self.strollSeconds, focusedId == nil else { return nil }
        return nearest(nodes.filter { $0.id != trail.last }).prefix(6).randomElement()?.id
    }

    private func moveCamera(dt: CGFloat) {
        var wantZoom: CGFloat = 1
        var want = CGPoint(x: size.width / 2, y: size.height / 2)
        if let id = focusedId, let node = nodes.first(where: { $0.id == id }) {
            wantZoom = 1.9
            want = node.pos
        } else if nodes.count > 3, visits % 4 != 3, let id = goalId, let node = nodes.first(where: { $0.id == id }), node.captured, !node.visited {
            wantZoom = 1.45  // come closer to what is being read, and step back now and then
            want = CGPoint(x: (node.pos.x + spider.pos.x) / 2, y: (node.pos.y + spider.pos.y) / 2)
        }
        let k = min(1, dt * 2.1)
        zoom += (wantZoom - zoom) * k
        center.x += (want.x - center.x) * k
        center.y += (want.y - center.y) * k
    }

    private func screen(_ p: CGPoint, _ size: CGSize, depth: CGFloat = 1) -> CGPoint {
        let z = 1 + (zoom - 1) * depth
        let cx = size.width / 2 + (center.x - size.width / 2) * depth
        let cy = size.height / 2 + (center.y - size.height / 2) * depth
        return CGPoint(x: (p.x - cx) * z + size.width / 2, y: (p.y - cy) * z + size.height / 2)
    }

    // MARK: Drawing

    func draw(
        context: inout GraphicsContext,
        size: CGSize,
        languages: [String],
        hits: [String: Int],
        past: [BrainMemory.Constellation],
        style: SpiderStyle,
        hoveredId: String?,
        color: (SourceType) -> Color,
        label: (SourceType) -> String
    ) {
        drawSky(context: &context, size: size, past: past, color: color)
        let core = screen(self.core, size)
        let lit = hoveredId ?? focusedId ?? nodes.first { $0.id == goalId && $0.captured && !$0.visited }?.id
        let calm: Double = lit == nil ? 1 : 0.45

        drawLanguages(context: &context, size: size, core: core, languages: languages, hits: hits, lit: lit.flatMap { id in nodes.first { $0.id == id }?.lang })

        // Strands from the core to every find
        for node in nodes {
            let p = screen(node.pos, size)
            let isLit = node.id == lit
            var strand = Path()
            strand.move(to: core)
            strand.addCurve(to: p, control1: CGPoint(x: core.x + (p.x - core.x) * 0.45, y: core.y), control2: CGPoint(x: core.x + (p.x - core.x) * 0.6, y: p.y))
            let strength = isLit ? 0.95 : (node.captured ? 0.42 : 0.16) * calm
            context.stroke(strand, with: .color(color(node.type).opacity(strength * Double(node.appear))), lineWidth: isLit ? 2 : 0.95)
        }

        // A web inside every cluster: each find holds on to its two nearest neighbours
        for (i, node) in nodes.enumerated() {
            let near = nodes.enumerated()
                .filter { $0.offset != i && $0.element.type == node.type }
                .sorted { hypot($0.element.pos.x - node.pos.x, $0.element.pos.y - node.pos.y) < hypot($1.element.pos.x - node.pos.x, $1.element.pos.y - node.pos.y) }
                .prefix(2)
            for other in near {
                var thread = Path()
                thread.move(to: screen(node.pos, size))
                thread.addLine(to: screen(other.element.pos, size))
                context.stroke(thread, with: .color(color(node.type).opacity(0.34 * calm)), lineWidth: 0.7)
            }
        }

        // Silk the spider has left behind
        let visitedPoints = trail.compactMap { id in nodes.first { $0.id == id }?.pos }
        for (a, b) in zip(visitedPoints, visitedPoints.dropFirst()) {
            let (from, to) = (screen(a, size), screen(b, size))
            var silk = Path()
            silk.move(to: from)
            silk.addQuadCurve(to: to, control: CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2 + 9 * zoom))
            context.stroke(silk, with: .color(.white.opacity(0.34)), lineWidth: 0.9)
        }

        drawKinds(context: &context, size: size, color: color, label: label)
        for node in nodes { draw(node, context: &context, size: size, tint: color(node.type), isLit: node.id == lit, dimmed: lit != nil) }

        for chip in chips where chip.t > 0 {
            guard let node = nodes.first(where: { $0.id == chip.nodeId }) else { continue }
            let k = chip.t * chip.t * (3 - 2 * chip.t)
            let from = CGPoint(x: size.width + 20, y: size.height * 0.45)
            let to = screen(node.pos, size)
            let p = CGPoint(x: from.x + (to.x - from.x) * k, y: from.y + (to.y - from.y) * k - sin(k * .pi) * 34)
            let w = 34 * (1 - k * 0.65)
            let bar = Path(roundedRect: CGRect(x: p.x - w / 2, y: p.y - 2.5, width: w, height: 5), cornerRadius: 2.5)
            context.fill(bar, with: .color(color(node.type).opacity(0.9)))
        }

        // The core
        let r: CGFloat = 13 * min(1.4, zoom)
        let beat = crawling ? 1 + 0.16 * sin(clock * 4) : 1
        let glow = r * 2.5 * beat
        context.fill(
            Path(ellipseIn: CGRect(x: core.x - glow, y: core.y - glow, width: glow * 2, height: glow * 2)),
            with: .radialGradient(
                Gradient(colors: [Color(red: 1.0, green: 0.24, blue: 0.38).opacity(0.55), .clear]), center: core, startRadius: 1, endRadius: glow
            )
        )
        context.fill(Path(ellipseIn: CGRect(x: core.x - r, y: core.y - r, width: r * 2, height: r * 2)), with: .color(Color(red: 0.95, green: 0.20, blue: 0.35)))
        context.draw(
            Text("AliSpi").font(.system(size: 11, weight: .bold, design: .rounded)).foregroundColor(.white.opacity(0.92)),
            at: CGPoint(x: core.x, y: core.y + r + 11)
        )

        if !nodes.isEmpty {
            let zoom = self.zoom
            let origin = screen(.zero, size)
            context.drawLayer { layer in
                layer.translateBy(x: origin.x, y: origin.y)
                layer.scaleBy(x: zoom, y: zoom)
                let light: CGFloat = 74
                layer.fill(
                    Path(ellipseIn: CGRect(x: spider.pos.x - light, y: spider.pos.y - light, width: light * 2, height: light * 2)),
                    with: .radialGradient(
                        Gradient(colors: [Color(red: 0.62, green: 0.72, blue: 1.0).opacity(0.20), .clear]), center: spider.pos, startRadius: 4, endRadius: light
                    )
                )
                SpiderRenderer.draw(context: &layer, spider: spider, sec: Double(clock), onLightSurface: false, style: style, lift: 0.62)
            }
        }
    }

    private func draw(_ node: Node, context: inout GraphicsContext, size: CGSize, tint: Color, isLit: Bool, dimmed: Bool) {
        let p = screen(node.pos, size)
        let r = node.radius * min(1.5, zoom) * node.appear * (isLit ? 1.2 : 1)
        let strength: Double = dimmed && !isLit ? 0.62 : 1

        for fact in node.facts where node.open > 0.02 {
            let angle = fact.angle + clock * 0.05
            let distance = (fact.distance * node.open + node.radius * 0.4) * zoom
            let twinkle = 0.55 + 0.35 * sin(clock * 1.7 + fact.phase)
            let s = fact.size * min(1.6, zoom)
            context.fill(
                Path(ellipseIn: CGRect(x: p.x + cos(angle) * distance - s, y: p.y + sin(angle) * distance * 0.82 - s, width: s * 2, height: s * 2)),
                with: .color(tint.opacity(twinkle * strength * Double(node.open)))
            )
        }
        let disc = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
        if isLit || node.open > 0.3 {
            let halo = r * (isLit ? 2.6 : 1.8)
            context.fill(
                Path(ellipseIn: CGRect(x: p.x - halo, y: p.y - halo, width: halo * 2, height: halo * 2)),
                with: .radialGradient(Gradient(colors: [tint.opacity(isLit ? 0.55 : 0.28 * strength), .clear]), center: p, startRadius: r * 0.5, endRadius: halo)
            )
        }
        context.fill(disc, with: .color(Color(red: 0.07, green: 0.08, blue: 0.11)))
        if node.open > 0.02 { context.fill(disc, with: .color(tint.opacity(0.85 * Double(node.open) * strength))) }
        context.stroke(disc, with: .color(tint.opacity(node.captured ? strength : 0.5)), lineWidth: isLit ? 2 : 1.2)

        if showsLabels || isLit || zoom > 1.35 {
            context.draw(
                Text(node.source.prefix(18)).font(.system(size: 11, weight: isLit ? .bold : .medium)).foregroundColor(.white.opacity(isLit ? 1 : 0.70 * strength)),
                at: CGPoint(x: p.x + r + 5, y: p.y),
                anchor: .leading
            )
        }
    }

    private func drawKinds(context: inout GraphicsContext, size: CGSize, color: (SourceType) -> Color, label: (SourceType) -> String) {
        for (type, members) in Dictionary(grouping: nodes, by: \.type) {
            guard let top = members.map(\.pos.y).min() else { continue }
            let middle = members.map(\.pos.x).reduce(0, +) / CGFloat(members.count)
            let p = screen(CGPoint(x: middle, y: top), size)
            context.draw(
                Text("\(label(type)) · \(members.count)".uppercased())
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundColor(color(type).opacity(0.9)),
                at: CGPoint(x: p.x, y: max(8, p.y - 22 * min(1.4, zoom)))
            )
        }
    }

    private func drawLanguages(context: inout GraphicsContext, size: CGSize, core: CGPoint, languages: [String], hits: [String: Int], lit: String?) {
        guard !languages.isEmpty else { return }
        let step = min(38, (size.height - 40) / CGFloat(languages.count))
        for (i, code) in languages.enumerated() {
            let y = size.height / 2 + (CGFloat(i) - CGFloat(languages.count - 1) / 2) * step
            let p = screen(CGPoint(x: 26, y: y), size)
            let active = lit == code || lit == nil
            var stream = Path()
            stream.move(to: CGPoint(x: p.x + 17, y: p.y))
            stream.addCurve(to: core, control1: CGPoint(x: p.x + (core.x - p.x) * 0.6, y: p.y), control2: CGPoint(x: p.x + (core.x - p.x) * 0.5, y: core.y))
            context.stroke(stream, with: .color(.white.opacity(active ? 0.34 : 0.12)), lineWidth: 1)
            if crawling {
                let t = (clock * 0.7 + CGFloat(i) * 0.31).truncatingRemainder(dividingBy: 1)
                if let q = stream.trimmedPath(from: 0, to: max(0.01, t)).currentPoint {
                    context.fill(Path(ellipseIn: CGRect(x: q.x - 2, y: q.y - 2, width: 4, height: 4)), with: .color(.white.opacity(0.9)))
                }
            }
            let pill = CGRect(x: p.x - 17, y: p.y - 9, width: 34, height: 18)
            context.fill(Path(roundedRect: pill, cornerRadius: 6), with: .color(Color(red: 0.13, green: 0.145, blue: 0.19)))
            context.stroke(Path(roundedRect: pill, cornerRadius: 6), with: .color(.white.opacity(active ? 0.34 : 0.14)), lineWidth: 0.8)
            context.draw(
                Text(hits[code].map { "\(code) \($0)" } ?? code).font(.system(size: 10, weight: .semibold, design: .rounded)).foregroundColor(.white.opacity(active ? 0.92 : 0.5)),
                at: p
            )
        }
    }

    /// Stars, and past searches as faint constellations. They move less than the finds, which gives depth.
    private func drawSky(context: inout GraphicsContext, size: CGSize, past: [BrainMemory.Constellation], color: (SourceType) -> Color) {
        var random = SeededRandom(7)
        for _ in 0..<90 {
            let p = screen(CGPoint(x: random.next() * size.width, y: random.next() * size.height), size, depth: 0.15)
            let s = random.next(in: 0.4...1.1)
            context.fill(Path(ellipseIn: CGRect(x: p.x - s, y: p.y - s, width: s * 2, height: s * 2)), with: .color(.white.opacity(Double(random.next(in: 0.16...0.60)))))
        }
        for sky in past {
            var random = SeededRandom(UInt64(sky.id))
            let middle = CGPoint(x: random.next(in: 0.04...0.96) * size.width, y: random.next(in: 0.06...0.94) * size.height)
            var previous: CGPoint?
            for type in SourceType.allCases {
                for _ in 0..<min(10, sky.counts[type.rawValue] ?? 0) {
                    let point = CGPoint(x: middle.x + random.next(in: -34...34), y: middle.y + random.next(in: -24...24))
                    let p = screen(point, size, depth: 0.4)
                    if let previous {
                        var link = Path()
                        link.move(to: previous)
                        link.addLine(to: p)
                        context.stroke(link, with: .color(.white.opacity(0.09)), lineWidth: 0.5)
                    }
                    previous = p
                    let s = random.next(in: 0.8...1.5)
                    context.fill(Path(ellipseIn: CGRect(x: p.x - s, y: p.y - s, width: s * 2, height: s * 2)), with: .color(color(type).opacity(0.5)))
                }
            }
        }
    }
}
