import SwiftUI

/// Places and movement of the map: a topic keeps its place while the map grows around it.
@MainActor
final class TopicMapModel: ObservableObject {
    struct Node: Identifiable {
        var topic: MapTopic
        let slot: Int
        let born: Date
        var landed: Date = .distantPast
        var id: String { topic.id }
    }

    static let slots = 7
    @Published private(set) var nodes: [Node] = []
    @Published private(set) var lastChange = Date.distantPast
    private(set) var landedInMiddle = Date.distantPast

    func show(_ topics: [MapTopic]) {
        var kept = nodes.filter { node in topics.contains { $0.id == node.id } }
        for topic in topics.prefix(Self.slots) {
            if let i = kept.firstIndex(where: { $0.id == topic.id }) {
                kept[i].topic = topic
            } else if let free = Self.order.first(where: { slot in !kept.contains { $0.slot == slot } }) {
                kept.append(Node(topic: topic, slot: free, born: Date()))
            }
        }
        nodes = kept
        lastChange = Date()
    }

    func clear() {
        nodes = []
        lastChange = Date()
    }

    func land(on id: String?) {
        if let i = nodes.firstIndex(where: { $0.id == id }) { nodes[i].landed = Date() } else { landedInMiddle = Date() }
        lastChange = Date()
    }

    /// Opposite sides fill first, so a small map is balanced too.
    private static let order = [1, 4, 6, 3, 0, 5, 2]

    /// Rows of two and three: names need width, and a circle of seven has none to spare.
    static func spot(_ slot: Int, in frame: CGRect) -> CGPoint {
        let places: [(CGFloat, CGFloat)] = [(0.50, 0.11), (0.18, 0.22), (0.82, 0.22), (0.15, 0.55), (0.85, 0.55), (0.34, 0.80), (0.65, 0.80)]
        let p = places[slot % places.count]
        return CGPoint(x: frame.minX + frame.width * p.0, y: frame.minY + frame.height * p.1)
    }

    static func middle(of frame: CGRect) -> CGPoint { CGPoint(x: frame.midX, y: frame.minY + frame.height * 0.47) }

    func place(of id: String?, in frame: CGRect) -> CGPoint {
        nodes.first { $0.id == id }.map { Self.spot($0.slot, in: frame) } ?? Self.middle(of: frame)
    }
}

/// The subject as a web: the query in the middle, a thread to every topic, a larger circle where more pages speak of it.
struct TopicMapView: View {
    @ObservedObject var model: TopicMapModel
    @Binding var chosen: String?
    let style: SpiderStyle
    let isGrowing: Bool
    let note: String
    let ru: Bool

    private var isStill: Bool { !isGrowing && Date().timeIntervalSince(model.lastChange) > 2.5 }

    var body: some View {
        GeometryReader { geo in
            let frame = CGRect(origin: .zero, size: geo.size)
            ZStack {
                TimelineView(.animation(minimumInterval: 1 / 40, paused: isStill)) { timeline in
                    Canvas { context, _ in draw(&context, frame: frame, now: timeline.date) }
                }
                ForEach(model.nodes) { node in button(node, in: frame) }
                if !note.isEmpty { noteText(height: geo.size.height) }
            }
        }
        .clipped()
    }

    private func button(_ node: TopicMapModel.Node, in frame: CGRect) -> some View {
        let p: CGPoint = TopicMapModel.spot(node.slot, in: frame)
        let count = node.topic.ids.count
        let label: String = ru ? "\(node.topic.name), страниц: \(count)" : "\(node.topic.name), pages: \(count)"
        return Button { chosen = chosen == node.id ? nil : node.id } label: {
            Color.clear.frame(width: 104, height: 62).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .position(x: p.x, y: p.y + 10)
        .accessibilityLabel(label)
    }

    private func noteText(height: CGFloat) -> some View {
        Text(note)
            .font(.system(size: 12.5))
            .foregroundStyle(.white.opacity(0.62))
            .multilineTextAlignment(.center)
            .padding(.top, height * 0.62)
            .allowsHitTesting(false)
    }

    private func draw(_ context: inout GraphicsContext, frame: CGRect, now: Date) {
        let sec = now.timeIntervalSinceReferenceDate
        let mid = TopicMapModel.middle(of: frame)
        let silver = style.line(onLight: false)

        // The bare web: it is there before the first topic, and the topics settle on its threads
        let rays: [CGPoint] = (0..<12).map { (i: Int) -> CGPoint in
            let a: CGFloat = CGFloat(i) * .pi / 6 - .pi / 2
            return CGPoint(x: mid.x + cos(a) * frame.width * 0.62, y: mid.y + sin(a) * frame.height * 0.62)
        }
        var web = Path()
        for r in rays { web.move(to: mid); web.addLine(to: r) }
        for ring in [0.22, 0.42, 0.62, 0.82] as [CGFloat] {
            let wave = CGFloat(sin(sec * 1.1 + Double(ring) * 6))
            let breath: CGFloat = isGrowing ? 1 + wave * 0.008 : 1
            for i in rays.indices {
                let a = rays[i], b = rays[(i + 1) % rays.count], t = ring * breath
                let from = CGPoint(x: mid.x + (a.x - mid.x) * t, y: mid.y + (a.y - mid.y) * t)
                let to = CGPoint(x: mid.x + (b.x - mid.x) * t, y: mid.y + (b.y - mid.y) * t)
                web.move(to: from)
                let half = CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2)
                web.addQuadCurve(to: to, control: CGPoint(x: mid.x + (half.x - mid.x) * 0.93, y: mid.y + (half.y - mid.y) * 0.93))
            }
        }
        context.stroke(web, with: .color(silver.opacity(0.13)), lineWidth: 0.8)

        for node in model.nodes {
            let p = TopicMapModel.spot(node.slot, in: frame)
            let grown = ease(now.timeIntervalSince(node.born) / 0.8)
            let selected = chosen == node.id, dimmed = chosen != nil && !selected
            let end = CGPoint(x: mid.x + (p.x - mid.x) * grown, y: mid.y + (p.y - mid.y) * grown)
            var thread = Path()
            thread.move(to: mid)
            let sway = CGFloat(sin(sec * 1.4 + Double(node.slot))) * 1.5
            thread.addQuadCurve(to: end, control: CGPoint(x: (mid.x + end.x) / 2, y: (mid.y + end.y) / 2 + 7 + sway))
            let tone: Color = selected ? style.accent : silver.opacity(dimmed ? 0.25 : 0.7)
            context.stroke(thread, with: .color(tone), lineWidth: selected ? 1.8 : 1.2)

            guard grown > 0.7 else { continue }
            let show = Double((grown - 0.7) / 0.3) * (dimmed ? 0.45 : 1)
            let hit = max(0, 1 - now.timeIntervalSince(node.landed) / 0.9)  // a passage has just arrived
            let pages = CGFloat(node.topic.ids.count)
            let r: CGFloat = 11 + min(9, pages * 0.75) + CGFloat(hit) * 4
            let circle = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
            if hit > 0 {
                let wave = r + CGFloat(1 - hit) * 22
                context.stroke(Path(ellipseIn: CGRect(x: p.x - wave, y: p.y - wave, width: wave * 2, height: wave * 2)), with: .color(style.accent.opacity(hit * 0.8)), lineWidth: 1.4)
            }
            let inside: Color = selected ? style.accent : Color(red: 0.12, green: 0.135, blue: 0.18)
            let rim: Color = selected || hit > 0.3 ? style.accent : silver
            context.fill(circle, with: .color(inside.opacity(show)))
            context.stroke(circle, with: .color(rim.opacity(show)), lineWidth: 1.4)
            context.draw(
                Text("\(node.topic.ids.count)").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.white.opacity(show)),
                at: p
            )
            let name = context.resolve(Text(node.topic.name).font(.system(size: 12, weight: selected ? .semibold : .medium)).foregroundStyle(.white.opacity(0.92 * show)))
            let room = CGSize(width: min(116, frame.width * 0.31), height: 34)
            let size = name.measure(in: room)
            let x = max(frame.minX + 6, min(frame.maxX - 6 - size.width, p.x - size.width / 2))
            let plate = CGRect(x: x, y: p.y + r + 4, width: size.width, height: size.height)
            context.fill(Path(roundedRect: plate.insetBy(dx: -4, dy: -1), cornerRadius: 4), with: .color(Color(red: 0.085, green: 0.095, blue: 0.125).opacity(0.82 * show)))
            context.draw(name, in: plate)
        }

        let hit = max(0, 1 - now.timeIntervalSince(model.landedInMiddle) / 0.9)
        let r = 5 + CGFloat(hit) * 5
        context.fill(Path(ellipseIn: CGRect(x: mid.x - r, y: mid.y - r, width: r * 2, height: r * 2)), with: .color(style.accent))
    }

    private func ease(_ t: Double) -> CGFloat {
        let k = max(0, min(1, t))
        return CGFloat(1 - pow(1 - k, 3))
    }
}
