import SwiftUI

/// The spider of the Hunt view: it walks over the page, weaves a net around a passage, lifts the passage out and drags it to the map.
@MainActor
final class HuntSimulation: ObservableObject {
    private enum Phase {
        case idle, approach, pause, read, wrap, haul, toss, press
    }

    /// A piece of the page on its way to the map.
    private struct Load {
        let picture: CGImage?
        let size: CGSize
        var pos: CGPoint
        var vel: CGPoint = .zero
        var tilt: CGFloat = 0
        var turn: CGFloat = 0
        var scale: CGFloat = 1
        let small: CGFloat  // the size it is dragged in
        var opacity: Double = 1
    }

    @Published var needsAnimation = false
    /// Passages read on the page that is open now
    private(set) var readHere = 0
    var isBusy: Bool { load != nil || phase == .press }

    private var scout = PredSpiderRig(pos: CGPoint(x: 560, y: -32), heading: .pi / 2, scale: 1.12)
    private var helper = PredSpiderRig(pos: CGPoint(x: 340, y: 180), heading: .pi / 2, scale: 0.96)
    private var helperReady = false
    private var phase: Phase = .idle
    private var phaseT: CGFloat = 0
    private var sec: Double = 0
    private var lastTick: TimeInterval = 0
    private var visible = false

    private var target: CGRect?
    private var targetIsLink = false
    private var box = CGRect.zero
    private var waypoints: [CGPoint] = []
    private var wpIdx = 0
    private var blockCounter = 0
    private var woven: CGFloat = 0
    private var lastPct = -1
    private var waitingForPlace: CGFloat = 0

    private var silk = Silk()
    private var threads: [Int] = []  // words from the query a red thread leads to
    private var picture: PagePicture?
    private var newWords: (words: [Foothold], picture: PagePicture?)?
    private var cuts: [Int: CGImage] = [:]

    private var load: Load?
    private var tossFrom = CGPoint.zero
    /// Finds not shown yet: the spider goes on for a while after a quick search
    private var owed = 0

    // MARK: - What the view tells it

    /// Words in the coordinates of the page, and the picture they are cut from.
    func setWords(_ words: [Foothold], picture: PagePicture?) { newWords = (words, picture) }

    func start() {
        load = nil
        owed = 0
        visible = true
        phase = .approach
        phaseT = 0
        blockCounter = 0
        forgetPlace()
        needsAnimation = true
    }

    func enterNewPage() {
        visible = true
        readHere = 0
        forgetPlace()
        silk.letGo()
        newWords = ([], nil)
        if load == nil { phase = .approach; phaseT = 0 }
        needsAnimation = true
    }

    func setTarget(_ rect: CGRect?, isLink: Bool = false) {
        guard load == nil || phase == .toss else { return }
        forgetPlace()
        target = rect
        targetIsLink = isLink && rect != nil
    }

    func owe(_ finds: Int) {
        owed = min(8, owed + finds)
        if !visible || phase == .idle { visible = true; phase = .approach; phaseT = 0 }
        needsAnimation = true
    }

    func finishWhenDone() {
        guard owed == 0, load == nil else { return }
        rest()
    }

    func rest() {
        load = nil
        owed = 0
        forgetPlace()
        phase = .idle
        visible = false
        needsAnimation = false
    }

    private func forgetPlace() {
        target = nil
        targetIsLink = false
        waypoints.removeAll()
        wpIdx = 0
        woven = 0
        lastPct = -1
        waitingForPlace = 0
    }

    // MARK: - One step of time

    func step(
        now: TimeInterval,
        viewportRect vp: CGRect,
        landing: CGPoint,
        isCrawling: Bool,
        duo: Bool,
        speed: CGFloat,
        onMark: @escaping (CGFloat, Bool) -> Void,
        onNext: @escaping () -> Void,
        onPress: @escaping () -> Void,
        onLanded: @escaping () -> Void
    ) {
        if lastTick == 0 { lastTick = now; return }
        let dt = CGFloat(min(0.04, max(0.001, now - lastTick))) * max(0.6, min(2.5, speed))
        lastTick = now
        sec += Double(dt)
        guard vp.width > 40, vp.height > 40 else { return }

        silk.step(dt: dt)
        takeWords(vp)
        for leg in scout.legs where !leg.stepping {
            guard let k = leg.hold, scout.footholds.indices.contains(k), scout.footholds[k].wanted, !threads.contains(k) else { continue }
            threads.append(k)
            if threads.count > 5 { threads.removeFirst() }
        }
        if !helperReady {
            helperReady = true
            helper.teleport(to: CGPoint(x: vp.minX + 40, y: vp.minY + 120), heading: .pi / 2)
        }
        if !isCrawling && owed == 0 && load == nil {
            if phase != .idle {
                phase = .idle
                visible = false
                DispatchQueue.main.async { self.needsAnimation = false }
            }
            return
        }
        if waypoints.isEmpty, load == nil {
            if target == nil && waitingForPlace < 1.6 {  // the page is still answering where to go
                waitingForPlace += dt
                scout.probe = 0.8
                if scout.pos.y > vp.minY { scout.moveTo(scout.pos.x + CGFloat(sin(sec * 2)) * 16, scout.pos.y + 6, maxSpeed: 60, dt: dt, sec: sec) }
                return
            }
            choosePlace(in: vp)
        }
        let here = waypoints.isEmpty ? scout.pos : waypoints[min(wpIdx, waypoints.count - 1)]

        switch phase {
        case .idle:
            phase = .approach
            phaseT = 0

        case .approach:
            scout.probe = 0.25
            if scout.moveTo(here.x, here.y, maxSpeed: 620, dt: dt, sec: sec) < 16 { stop(at: here) }

        case .pause:
            scout.probe = 1
            scout.moveTo(here.x, here.y, maxSpeed: 160, dt: dt, sec: sec, lookAt: waypoints[min(wpIdx + 1, waypoints.count - 1)])
            phaseT += dt
            if phaseT >= (targetIsLink ? 0.45 : scout.footholds.isEmpty ? 0.16 : 0.32) {
                phase = targetIsLink ? .press : .read
                phaseT = 0
                if wpIdx == 0 && waypoints.count > 1 { wpIdx = 1 }
            }

        case .read:
            scout.probe = 0.65
            // Reading takes time: slower over text than over empty ground
            let left = scout.moveTo(here.x, here.y, maxSpeed: scout.footholds.isEmpty ? 560 : 270, dt: dt, sec: sec)
            let done = min(1, max(0.12, (CGFloat(wpIdx) + (1 - min(1, left / 260))) / CGFloat(max(1, waypoints.count))))
            if target != nil { woven = max(woven, done * 0.62) }
            let pct = Int(done * 100)
            if pct - lastPct >= 14 {
                lastPct = pct
                DispatchQueue.main.async { onMark(done, false) }
            }
            if left < 16 {
                if wpIdx + 1 < waypoints.count {
                    wpIdx += 1
                    stop(at: here)
                } else {
                    phaseT = 0
                    if target != nil {
                        phase = .wrap
                        DispatchQueue.main.async { onMark(1, true) }
                    } else {
                        phase = .toss  // nothing to carry from an empty place
                    }
                }
            }

        case .wrap:
            phaseT += dt
            woven = min(1, 0.62 + phaseT / 0.42 * 0.38)
            scout.moveTo(here.x, here.y, maxSpeed: 200, dt: dt, sec: sec, zTarget: 0.06, lookAt: CGPoint(x: box.midX, y: box.midY))
            if phaseT >= 0.42 { lift(vp) }

        case .haul:
            haul(dt: dt, vp: vp, duo: duo)

        case .toss:
            phaseT += dt
            fly(dt: dt, to: landing, onLanded: onLanded)
            scout.moveTo(scout.pos.x, scout.pos.y, maxSpeed: 120, dt: dt, sec: sec, zTarget: phaseT < 0.3 ? 0.1 : 0, lookAt: phaseT < 0.5 ? landing : CGPoint(x: vp.midX, y: vp.midY))
            if phaseT >= (load == nil ? 0.2 : 0.75) || load == nil && phaseT > 0.2 {
                blockCounter += 1
                forgetPlace()
                phase = .approach
                phaseT = 0
                DispatchQueue.main.async { onNext() }
            }

        case .press:
            phaseT += dt
            scout.moveTo(here.x, here.y, maxSpeed: 200, dt: dt, sec: sec, zTarget: phaseT < 0.22 ? 0.35 : -0.12)
            if phaseT >= 0.42 {
                forgetPlace()
                phase = .approach
                phaseT = 0
                DispatchQueue.main.async { onPress() }
            }
        }
        if duo && load == nil {
            helper.moveTo(vp.minX + 44 + CGFloat(sin(sec * 1.1)) * 18, max(vp.minY + 65, min(vp.maxY - 65, scout.pos.y + CGFloat(cos(sec * 0.9)) * 30)), maxSpeed: 380, dt: dt, sec: sec)
        }
    }

    private func takeWords(_ vp: CGRect) {
        guard let new = newWords, load == nil || new.words.isEmpty else { return }  // while it pulls, it does not read
        newWords = nil
        threads.removeAll()
        cuts.removeAll()
        picture = new.picture
        if new.words.isEmpty { silk.letGo() }
        scout.setFootholds(new.words.map { Foothold(rect: $0.rect.offsetBy(dx: vp.minX, dy: vp.minY), wanted: $0.wanted) })
        if let picture {
            for (k, word) in new.words.enumerated() where word.wanted { cuts[k] = picture.cut(word.rect.insetBy(dx: -4, dy: -2)) }
        }
    }

    private func stop(at p: CGPoint) {
        castThreads()
        if target != nil && !targetIsLink { silk.fasten(at: scout.pos, near: box) }
        phase = .pause
        phaseT = 0
        lastPct = -1
    }

    /// Where the spider stops, it throws threads to the nearest words from the query.
    private func castThreads() {
        threads = scout.footholds.indices
            .filter { scout.footholds[$0].wanted }
            .map { ($0, hypot(scout.footholds[$0].rect.midX - scout.pos.x, scout.footholds[$0].rect.midY - scout.pos.y)) }
            .filter { $0.1 < 260 }
            .sorted { $0.1 < $1.1 }
            .prefix(4).map(\.0)
    }

    private func choosePlace(in vp: CGRect) {
        if let t = target, t.width > 12, t.height > 6 {
            let seen = t.offsetBy(dx: vp.minX, dy: vp.minY).intersection(vp.insetBy(dx: 6, dy: 6))
            box = seen.isNull || seen.height < 8 ? CGRect(x: vp.midX - 120, y: vp.midY - 40, width: 240, height: 80) : seen
            waypoints = targetIsLink ? [CGPoint(x: box.midX, y: box.midY + 6)] : scattered(in: box)
        } else {
            let band = vp.minY + 70 + CGFloat(blockCounter % 3) * min(135, vp.height * 0.24)
            box = CGRect(x: vp.minX + 34, y: min(vp.maxY - 110, band), width: max(180, vp.width - 68), height: 96)
            waypoints = scattered(in: box)
        }
        wpIdx = 0
        if scout.pos.y < vp.minY - 50 || scout.pos.x < vp.minX - 20 {
            let x = max(vp.minX + 52, min(vp.maxX - 52, waypoints[0].x + (blockCounter % 2 == 0 ? -70 : 70)))
            scout.teleport(to: CGPoint(x: x, y: vp.minY - 26), heading: .pi / 2)
        }
    }

    // MARK: - Dragging

    private func lift(_ vp: CGRect) {
        let piece = box.insetBy(dx: -4, dy: -3).intersection(vp)
        let cut = picture?.cut(piece.offsetBy(dx: -vp.minX, dy: -vp.minY))
        load = Load(
            picture: cut, size: piece.size, pos: CGPoint(x: piece.midX, y: piece.midY),
            small: min(1, 300 / max(1, piece.width), 150 / max(1, piece.height))
        )
        readHere += 1
        silk.letGo()
        threads.removeAll()
        scout.setFootholds([])
        phase = .haul
        phaseT = 0
    }

    /// Where the thread is tied to the load: the side that looks at the spider.
    private func knot(_ l: Load, towards p: CGPoint) -> CGPoint {
        let w = l.size.width * l.scale / 2, h = l.size.height * l.scale / 2
        let dx = p.x - l.pos.x, dy = p.y - l.pos.y
        let k = min(w / max(1, abs(dx)), h / max(1, abs(dy)), 1)
        return CGPoint(x: l.pos.x + dx * k, y: l.pos.y + dy * k)
    }

    private func haul(dt: CGFloat, vp: CGRect, duo: Bool) {
        guard var l = load else { return }
        phaseT += dt
        l.scale += (l.small - l.scale) * min(1, dt * 5)
        // The spider pulls with its back to the load, first slowly: the passage has to come off the page
        let out = CGPoint(x: vp.minX + 40, y: max(vp.minY + 90, min(vp.maxY - 80, box.midY + 10)))
        let effort = min(1, 0.25 + phaseT * 1.4)
        scout.probe = 0
        let left = scout.moveTo(out.x, out.y, maxSpeed: 430 * effort, dt: dt, sec: sec, zTarget: -0.05)

        let tail = PredSpiderRig.l2w(scout.pos, scout.heading, -26 * scout.scale, 0)
        let tied = knot(l, towards: tail)
        let dx = tail.x - tied.x, dy = tail.y - tied.y, far = hypot(dx, dy)
        let rope: CGFloat = 34
        if far > rope {
            let pull = (far - rope) * 62
            l.vel.x += dx / far * pull * dt
            l.vel.y += dy / far * pull * dt
        }
        let drag = exp(-7 * dt)
        l.vel.x *= drag
        l.vel.y *= drag
        l.pos.x += l.vel.x * dt
        l.pos.y += l.vel.y * dt
        let run = min(1, hypot(l.vel.x, l.vel.y) / 300)
        let lean = max(-0.14, min(0.14, -l.vel.y / 1500)) + CGFloat(sin(sec * 11)) * 0.022 * run
        l.turn += ((lean - l.tilt) * 90 - l.turn * 9) * dt
        l.tilt += l.turn * dt
        load = l

        if duo {
            let behind = CGPoint(x: l.pos.x + l.size.width * l.scale / 2 + 40, y: l.pos.y + 8)
            helper.moveTo(behind.x, behind.y, maxSpeed: 620, dt: dt, sec: sec, lookAt: l.pos)
        }
        if left < 18 && l.pos.x - scout.pos.x < l.size.width * l.scale / 2 + 80 || phaseT > 4 {
            tossFrom = l.pos
            phase = .toss
            phaseT = 0
        }
    }

    private func fly(dt: CGFloat, to end: CGPoint, onLanded: @escaping () -> Void) {
        guard var l = load else { return }
        let t = min(1, phaseT / 0.62)
        let k = t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
        l.pos = CGPoint(x: tossFrom.x + (end.x - tossFrom.x) * k, y: tossFrom.y + (end.y - tossFrom.y) * k - sin(k * .pi) * 46)
        l.scale = l.small * (1 - 0.86 * k)
        l.tilt = -0.16 * sin(k * .pi)
        l.opacity = Double(t > 0.82 ? max(0, (1 - t) / 0.18) : 1)
        load = l
        if t >= 1 {
            load = nil
            owed = max(0, owed - 1)
            DispatchQueue.main.async { onLanded() }
        }
    }

    // MARK: - Drawing

    func draw(context: inout GraphicsContext, viewportRect vp: CGRect, pageIsLight: Bool, duo: Bool, style: SpiderStyle) {
        guard visible || load != nil else { return }
        let ink = style.line(onLight: pageIsLight)
        let edge: Color = pageIsLight ? .white : .black

        context.drawLayer { layer in
            layer.clip(to: Path(vp))
            silk.draw(context: &layer, color: ink, edge: edge, sec: sec)
            if visible, let last = silk.anchors.last, load == nil {
                Silk.thread(context: &layer, from: last, to: PredSpiderRig.l2w(scout.pos, scout.heading, -27 * scout.scale, 0), sag: 6, color: ink.opacity(0.75), edge: edge.opacity(0.5), width: 1.15)
            }
            if load == nil && !targetIsLink { Silk.net(context: &layer, over: box.insetBy(dx: -5, dy: -4), done: woven, color: ink.opacity(0.62), edge: edge.opacity(0.4), width: 1.1) }
            for k in threads where scout.footholds.indices.contains(k) {
                let word = scout.footholds[k].rect
                Silk.thread(context: &layer, from: PredSpiderRig.l2w(scout.pos, scout.heading, -27 * scout.scale, 0), to: CGPoint(x: word.midX, y: word.midY), sag: 3, color: style.accent.opacity(0.8), edge: edge.opacity(0.55), width: 1.1)
            }
            if visible {
                scout.drawWords(context: &layer, style: style, onLight: pageIsLight) { k, word, box in
                    if cuts[k] == nil, let picture, scout.footholds.indices.contains(k) {
                        cuts[k] = picture.cut(scout.footholds[k].rect.offsetBy(dx: -vp.minX, dy: -vp.minY).insetBy(dx: -4, dy: -2))
                    }
                    if let piece = cuts[k] { word.draw(Image(decorative: piece, scale: 1), in: box) }
                }
            }
        }
        // The load crosses into the map, so it is not cut off at the edge of the page
        if let l = load { draw(l, context: &context, style: style, pageIsLight: pageIsLight, duo: duo) }
        if visible {
            context.drawLayer { layer in
                layer.clip(to: Path(vp))
                scout.draw(context: &layer, sec: sec, surface: pageIsLight ? .light : .dark, style: style)
                if duo { helper.draw(context: &layer, sec: sec, surface: pageIsLight ? .light : .dark, style: style) }
            }
        }
    }

    private func draw(_ l: Load, context: inout GraphicsContext, style: SpiderStyle, pageIsLight: Bool, duo: Bool) {
        let frame = CGRect(x: -l.size.width / 2, y: -l.size.height / 2, width: l.size.width, height: l.size.height)
        let paper: Color = pageIsLight ? .white : Color(red: 0.10, green: 0.11, blue: 0.15)
        context.drawLayer { layer in
            layer.opacity = l.opacity
            layer.translateBy(x: l.pos.x, y: l.pos.y)
            layer.rotate(by: .radians(Double(l.tilt)))
            layer.scaleBy(x: l.scale, y: l.scale)
            let shape = Path(roundedRect: frame, cornerRadius: 6)
            layer.drawLayer { below in
                below.addFilter(.shadow(color: .black.opacity(0.45), radius: 16 / max(0.3, l.scale), y: 9 / max(0.3, l.scale)))
                below.fill(shape, with: .color(paper))
            }
            if let picture = l.picture {
                layer.drawLayer { page in
                    page.clip(to: shape)
                    page.draw(Image(decorative: picture, scale: 1), in: frame)
                }
            }
            layer.stroke(shape, with: .color(style.accent), lineWidth: 1.4 / max(0.3, l.scale))
            Silk.net(context: &layer, over: frame.insetBy(dx: -2, dy: -2), done: 1, color: style.line(onLight: pageIsLight).opacity(0.55), edge: (pageIsLight ? Color.white : .black).opacity(0.35), width: 1 / max(0.3, l.scale))
        }
        // Three threads hold it: one in the middle and one to each corner on that side
        let tail = PredSpiderRig.l2w(scout.pos, scout.heading, -27 * scout.scale, 0)
        let slack: CGFloat = phase == .toss ? min(1, phaseT / 0.5) : 0
        guard slack < 1 else { return }
        let h = l.size.height * l.scale / 2 * 0.8
        let side = tail.x < l.pos.x ? -1 : 1 as CGFloat
        let c = cos(l.tilt), s = sin(l.tilt), w = side * l.size.width * l.scale / 2
        for y in [-h, 0, h] {
            let end = CGPoint(x: l.pos.x + c * w - s * y, y: l.pos.y + s * w + c * y)
            Silk.thread(context: &context, from: tail, to: end, sag: 3 + slack * 40, color: style.accent.opacity(0.95 * Double(1 - slack)), edge: .white.opacity(0.4 * Double(1 - slack)), width: y == 0 ? 1.7 : 1.1)
        }
        if duo && phase == .haul {
            Silk.thread(context: &context, from: PredSpiderRig.l2w(helper.pos, helper.heading, 12, 0), to: CGPoint(x: l.pos.x - w, y: l.pos.y), sag: 2, color: style.accent.opacity(0.8), edge: .white.opacity(0.35), width: 1.2)
        }
    }

    /// From the top of a passage to its bottom, now left, now right.
    private func scattered(in box: CGRect) -> [CGPoint] {
        let m = min(28, box.width * 0.12)
        let wSpan = max(20, box.width - m * 2), hSpan = max(8, box.height - 18)
        let patterns: [[CGFloat]] = [[0.14, 0.78, 0.34], [0.82, 0.22, 0.64], [0.45, 0.86, 0.18], [0.24, 0.68, 0.84], [0.72, 0.30, 0.16]]
        let pattern = patterns[blockCounter % patterns.count]
        let count = box.height > 78 ? 3 : 2
        return (0..<count).map { i in
            let u = max(0.10, min(0.90, pattern[i] + CGFloat(sin(Double(blockCounter) * 11.7 + Double(i + 1) * 5.3)) * 0.08))
            let v: CGFloat = count == 2 ? (i == 0 ? 0.22 : 0.86) : (i == 0 ? 0.14 : i == 1 ? 0.54 : 0.90)
            return CGPoint(x: box.minX + m + wSpan * u, y: box.minY + min(9, box.height * 0.2) + hSpan * v)
        }
    }
}
