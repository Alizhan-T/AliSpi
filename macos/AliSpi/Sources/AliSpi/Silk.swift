import SwiftUI

/// A picture of the page as it stands on screen: the spider lifts words and passages out of it, the page itself is not changed.
struct PagePicture {
    let image: CGImage
    let size: CGSize  // of the visible page, in points

    func cut(_ rect: CGRect) -> CGImage? {
        let k = CGFloat(image.width) / max(1, size.width)
        let area = CGRect(x: rect.minX * k, y: rect.minY * k, width: rect.width * k, height: rect.height * k).integral
            .intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return area.width > 2 && area.height > 2 ? image.cropping(to: area) : nil
    }
}

/// Threads left on the page. They hang between the places where the spider stood and fade when the page moves on.
struct Silk {
    private struct Strand {
        let a: CGPoint, b: CGPoint
        let sag: CGFloat
        var age: CGFloat = 0
        var life: CGFloat
    }

    private var strands: [Strand] = []
    private(set) var anchors: [CGPoint] = []

    /// The spider fastens its thread here: to the place before, to the one before that, and to the nearest edge of the passage.
    mutating func fasten(at p: CGPoint, near box: CGRect) {
        for (i, old) in anchors.suffix(3).reversed().enumerated() {
            strands.append(Strand(a: old, b: p, sag: 7 + CGFloat(i) * 9, life: 11))
        }
        let corners = [CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY), CGPoint(x: box.minX, y: box.maxY), CGPoint(x: box.maxX, y: box.maxY)]
        for corner in corners.sorted(by: { hypot($0.x - p.x, $0.y - p.y) < hypot($1.x - p.x, $1.y - p.y) }).prefix(2) {
            strands.append(Strand(a: corner, b: p, sag: 5, life: 11))
        }
        anchors.append(p)
        if anchors.count > 9 { anchors.removeFirst() }
        if strands.count > 34 { strands.removeFirst(strands.count - 34) }
    }

    /// The page has moved: what hung on it goes away.
    mutating func letGo() {
        anchors.removeAll()
        for i in strands.indices { strands[i].life = min(strands[i].life, strands[i].age + 0.35) }
    }

    mutating func step(dt: CGFloat) {
        for i in strands.indices { strands[i].age += dt }
        strands.removeAll { $0.age >= $0.life }
    }

    func draw(context: inout GraphicsContext, color: Color, edge: Color, sec: Double) {
        for (i, s) in strands.enumerated() {
            let show = Double(min(1, s.age / 0.18) * min(1, (s.life - s.age) / 0.9))
            let sway = CGFloat(sin(sec * 1.7 + Double(i) * 1.3)) * 1.4
            Self.thread(context: &context, from: s.a, to: s.b, sag: s.sag + sway, color: color.opacity(0.62 * show), edge: edge.opacity(0.5 * show), width: 1.05)
        }
        for p in anchors {
            context.fill(Path(ellipseIn: CGRect(x: p.x - 1.7, y: p.y - 1.7, width: 3.4, height: 3.4)), with: .color(color.opacity(0.8)))
        }
    }

    /// One thread with a thin edge of the other tone, so it is seen on text, pictures and any background.
    static func thread(context: inout GraphicsContext, from a: CGPoint, to b: CGPoint, sag: CGFloat, color: Color, edge: Color, width: CGFloat) {
        var path = Path()
        path.move(to: a)
        path.addQuadCurve(to: b, control: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 + sag))
        context.stroke(path, with: .color(edge), style: StrokeStyle(lineWidth: width + 1.5, lineCap: .round))
        context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round))
    }

    /// The net around a passage: spokes from the middle to the border and rings between them. `done` runs from 0 to 1 as it is woven.
    static func net(context: inout GraphicsContext, over box: CGRect, done: CGFloat, color: Color, edge: Color, width: CGFloat = 1) {
        guard done > 0.01 else { return }
        let mid = CGPoint(x: box.midX, y: box.midY)
        let across = max(3, min(6, Int(box.width / 110)))
        var rim: [CGPoint] = []
        for i in 0..<across { rim.append(CGPoint(x: box.minX + box.width * CGFloat(i) / CGFloat(across), y: box.minY)) }
        rim.append(CGPoint(x: box.maxX, y: box.minY))
        rim.append(CGPoint(x: box.maxX, y: box.midY))
        for i in 0..<across { rim.append(CGPoint(x: box.maxX - box.width * CGFloat(i) / CGFloat(across), y: box.maxY)) }
        rim.append(CGPoint(x: box.minX, y: box.maxY))
        rim.append(CGPoint(x: box.minX, y: box.midY))

        func along(_ i: Int, _ t: CGFloat) -> CGPoint {
            let p = rim[(i + rim.count) % rim.count]
            return CGPoint(x: mid.x + (p.x - mid.x) * t, y: mid.y + (p.y - mid.y) * t)
        }
        var lines = Path()
        let spokes = min(1, done * 1.8)
        for i in rim.indices {
            lines.move(to: along(i, 1))
            lines.addLine(to: along(i, 1 - spokes))
        }
        for (n, ring) in ([1.0, 0.76, 0.52, 0.28] as [CGFloat]).enumerated() {
            let part = max(0, min(1, (done - 0.12 - CGFloat(n) * 0.16) / 0.36))
            let last = Int((CGFloat(rim.count) * part).rounded(.down))
            for i in 0..<last {
                let a = along(i, ring), b = along(i + 1, ring)
                let sink = ring == 1 ? 1 : 0.955  // threads of a real web hang towards the middle
                let c = CGPoint(x: mid.x + ((a.x + b.x) / 2 - mid.x) * sink, y: mid.y + ((a.y + b.y) / 2 - mid.y) * sink)
                lines.move(to: a)
                lines.addQuadCurve(to: b, control: c)
            }
        }
        context.stroke(lines, with: .color(edge), lineWidth: width + 1.3)
        context.stroke(lines, with: .color(color), lineWidth: width)
    }
}
