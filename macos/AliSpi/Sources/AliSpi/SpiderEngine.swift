import AppKit
import Foundation
import SwiftUI

struct LegConfig {
    let side: CGFloat       // -1 left, +1 right
    let idx: Int            // 0 front -> 3 back
    let hipFwd: CGFloat
    let hipSide: CGFloat
    let restFwd: CGFloat
    let restSide: CGFloat
    let l1: CGFloat
    let l2: CGFloat
    let group: Int
}

struct SpiderLeg {
    let cfg: LegConfig
    var pos: CGPoint
    var startPos: CGPoint
    var targetPos: CGPoint
    var stepping: Bool = false
    var stepT: CGFloat = 0
    var lift: CGFloat = 0
}

enum SpiderMode {
    case hidden
    case emerging
    case hunting
    case lunging
    case chewing
    case returning
    case patrol
}

struct SpiderEntity {
    let id: Int
    var pos: CGPoint
    var vel: CGPoint = .zero
    var angle: CGFloat = .pi / 2
    let scale: CGFloat
    let accentColor: Color
    var maxSpeed: CGFloat
    var mode: SpiderMode = .hidden
    var targetNodeId: String? = nil
    var chewTimer: CGFloat = 0
    var emergeProgress: CGFloat = 0
    var bobPhase: CGFloat
    var fangFlare: CGFloat = 0
    var isFollowing: Bool = false
    var roamGoal: CGPoint? = nil
    var sniffTime: CGFloat = 0
    var legs: [SpiderLeg] = []

    // Razor-slender, long-legged predatory Shadow Recluse proportions
    static let legConfigs: [LegConfig] = [
        LegConfig(side: -1, idx: 0, hipFwd:  7.5, hipSide: -2.2, restFwd:  66, restSide: -25, l1: 44, l2: 46, group: 0),
        LegConfig(side:  1, idx: 0, hipFwd:  7.5, hipSide:  2.2, restFwd:  66, restSide:  25, l1: 44, l2: 46, group: 1),
        LegConfig(side: -1, idx: 1, hipFwd:  3.0, hipSide: -2.8, restFwd:  24, restSide: -62, l1: 41, l2: 43, group: 1),
        LegConfig(side:  1, idx: 1, hipFwd:  3.0, hipSide:  2.8, restFwd:  24, restSide:  62, l1: 41, l2: 43, group: 0),
        LegConfig(side: -1, idx: 2, hipFwd: -2.0, hipSide: -2.8, restFwd: -20, restSide: -55, l1: 38, l2: 40, group: 0),
        LegConfig(side:  1, idx: 2, hipFwd: -2.0, hipSide:  2.8, restFwd: -20, restSide:  55, l1: 38, l2: 40, group: 1),
        LegConfig(side: -1, idx: 3, hipFwd: -6.5, hipSide: -2.2, restFwd: -62, restSide: -28, l1: 45, l2: 47, group: 1),
        LegConfig(side:  1, idx: 3, hipFwd: -6.5, hipSide:  2.2, restFwd: -62, restSide:  28, l1: 45, l2: 47, group: 0),
    ]

    init(id: Int, start: CGPoint, scale: CGFloat, accentColor: Color) {
        self.id = id
        self.pos = start
        self.scale = scale
        self.accentColor = accentColor
        self.maxSpeed = scale >= 1.0 ? 700 : 790
        self.bobPhase = CGFloat.random(in: 0...(2 * .pi))
        self.legs = Self.legConfigs.map { cfg in
            let p = Self.localToWorld(pos: start, angle: .pi / 2, fwd: cfg.restFwd * scale, side: cfg.restSide * scale)
            return SpiderLeg(cfg: cfg, pos: p, startPos: p, targetPos: p)
        }
    }

    static func localToWorld(pos: CGPoint, angle: CGFloat, fwd: CGFloat, side: CGFloat) -> CGPoint {
        let c = cos(angle)
        let s = sin(angle)
        return CGPoint(x: pos.x + c * fwd - s * side, y: pos.y + s * fwd + c * side)
    }

    func localToWorld(fwd: CGFloat, side: CGFloat) -> CGPoint {
        Self.localToWorld(pos: pos, angle: angle, fwd: fwd, side: side)
    }

    mutating func resetFeet() {
        for i in legs.indices {
            let cfg = legs[i].cfg
            let p = localToWorld(fwd: cfg.restFwd * scale, side: cfg.restSide * scale)
            legs[i].pos = p
            legs[i].startPos = p
            legs[i].targetPos = p
            legs[i].stepping = false
            legs[i].stepT = 0
            legs[i].lift = 0
        }
    }
}

enum WebNodeState {
    case pending
    case claimed
    case crawling
    case captured
}

struct WebNode: Identifiable {
    let id: String
    let type: SourceType
    let lang: String
    let source: String
    let url: String
    let title: String
    let wave: Int
    var pos: CGPoint
    var basePos: CGPoint
    var state: WebNodeState = .pending
    var appearT: CGFloat = 0
    var pulsePhase: CGFloat = CGFloat.random(in: 0...(2 * .pi))
    var backendDone: Bool = false
}

struct SilkPacket {
    let from: CGPoint
    let to: CGPoint
    var t: CGFloat
    let color: Color
}

struct RippleWave {
    let center: CGPoint
    var radius: CGFloat
    var alpha: CGFloat
    let color: Color
}

struct SparkParticle {
    var pos: CGPoint
    var vel: CGPoint
    let color: Color
    var life: CGFloat
    let maxLife: CGFloat
}

@MainActor
final class SpiderEngine: ObservableObject {
    @Published var overlayEnabled: Bool = true
    @Published var swarmMode: Bool = false
    @Published var isActive: Bool = false
    /// The view inside the window that shows its own spider now; the desktop web would only cover it.
    @Published var windowStage: String?
    @Published var style: SpiderStyle = SpiderStyle(rawValue: UserDefaults.standard.string(forKey: "spiderStyle") ?? "") ?? .obsidian {
        didSet {
            UserDefaults.standard.set(style.rawValue, forKey: "spiderStyle")
            wake()
        }
    }
    /// In a window this large there is no free desktop around it, so finds are not drawn over its controls.
    var windowCoversDesktop: Bool {
        hudRect.width * hudRect.height > screenSize.width * screenSize.height * 0.72
    }

    /// Only the view that holds the stage may give it back: a new view appears before the old one is gone.
    func leaveWindowStage(_ name: String) {
        if windowStage == name { windowStage = nil }
    }
    @Published var speedMultiplier: CGFloat = 1.0
    @Published var followCursor: Bool = UserDefaults.standard.object(forKey: "followCursor") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(followCursor, forKey: "followCursor")
            wake()
        }
    }
    /// False once everything on screen has settled: the overlay then stops redrawing to save battery.
    @Published private(set) var isAnimating: Bool = false

    var screenSize: CGSize = NSScreen.main?.frame.size ?? CGSize(width: 1440, height: 900)
    var hudRect: CGRect = CGRect(x: 260, y: 80, width: 920, height: 610)
    var portalPoint: CGPoint {
        CGPoint(x: hudRect.midX, y: min(screenSize.height - 36, hudRect.maxY + 10))
    }

    var spiders: [SpiderEntity] = []
    var nodes: [WebNode] = []
    var packets: [SilkPacket] = []
    var ripples: [RippleWave] = []
    var particles: [SparkParticle] = []
    var nestOpen: CGFloat = 0
    var targetLang: TargetLang = .ru

    private var lastTick: TimeInterval = 0
    private var nodeSpawnCounter: Int = 0
    private var crawling: Bool = false
    private var idleTime: CGFloat = 0
    private var finishedTime: CGFloat = 0
    private var cursorTimer: Timer?
    private var lastMouse: CGPoint = .zero
    private var screenFrame: CGRect = NSScreen.main?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)

    func setCrawling(_ value: Bool) {
        crawling = value
        for i in spiders.indices {
            spiders[i].roamGoal = nil
            spiders[i].sniffTime = 0
        }
        wake()
    }

    private func wake() {
        idleTime = 0
        if !isAnimating { isAnimating = true }
    }

    private var isSettled: Bool {
        guard !crawling, !isActive, nodes.isEmpty, ripples.isEmpty, packets.isEmpty, particles.isEmpty else { return false }
        return spiders.allSatisfy { spider in
            spider.mode == .hidden
                || (spider.mode == .patrol && hypot(spider.vel.x, spider.vel.y) < 2 && !spider.legs.contains { $0.stepping })
        }
    }

    /// Called from the drawing pass, so the published change is deferred to the next main-actor turn.
    private func pauseWhenSettled(dt: CGFloat) {
        idleTime = isSettled ? idleTime + dt : 0
        guard idleTime >= 1.5, isAnimating else { return }
        Task { @MainActor in
            if self.idleTime >= 1.5 { self.isAnimating = false }
        }
    }

    func updateHUDFrame(windowFrame: CGRect, screenFrame: CGRect) {
        screenSize = screenFrame.size
        self.screenFrame = screenFrame
        let topLeftY = screenFrame.maxY - windowFrame.maxY
        let topLeftX = windowFrame.minX - screenFrame.minX
        hudRect = CGRect(x: topLeftX, y: topLeftY, width: windowFrame.width, height: windowFrame.height)
        if !spiders.isEmpty { wake() }
    }

    func startHunt(targetLang: TargetLang) {
        self.targetLang = targetLang
        nodes.removeAll()
        packets.removeAll()
        ripples.removeAll()
        particles.removeAll()
        nodeSpawnCounter = 0
        isActive = true
        wake()

        let portal = portalPoint
        if spiders.count == (swarmMode ? 3 : 1) && spiders.allSatisfy({ $0.mode != .hidden }) {
            // Already out on the desktop: start hunting from where it stands
            for i in spiders.indices {
                spiders[i].targetNodeId = nil
                spiders[i].mode = .hunting
            }
        } else {
            spawnSpiders(at: portal, mode: .emerging)
        }

        ripples.append(RippleWave(center: portal, radius: 14, alpha: 0.95, color: Color(red: 1.0, green: 0.17, blue: 0.33)))
        ripples.append(RippleWave(center: portal, radius: 2, alpha: 0.75, color: Color(red: 1.0, green: 0.58, blue: 0.0)))
    }

    private func spawnSpiders(at portal: CGPoint, mode: SpiderMode) {
        spiders.removeAll()
        if swarmMode {
            // Alpha ruby predator + two swift wing-hunters
            spiders.append(SpiderEntity(id: 0, start: portal, scale: 1.05, accentColor: Color(red: 1.0, green: 0.17, blue: 0.33)))
            spiders.append(SpiderEntity(id: 1, start: CGPoint(x: portal.x - 14, y: portal.y), scale: 0.84, accentColor: Color(red: 1.0, green: 0.42, blue: 0.12)))
            spiders.append(SpiderEntity(id: 2, start: CGPoint(x: portal.x + 14, y: portal.y), scale: 0.84, accentColor: Color(red: 0.16, green: 0.82, blue: 1.0)))
        } else {
            spiders.append(SpiderEntity(id: 0, start: portal, scale: 1.15, accentColor: Color(red: 1.0, green: 0.17, blue: 0.33)))
        }

        for i in spiders.indices {
            spiders[i].mode = mode
            spiders[i].emergeProgress = 0
            spiders[i].resetFeet()
        }
    }

    /// Called once at launch, after the intro, unless a search has already started.
    func appearAfterIntro() {
        startCursorWatch()
        if spiders.isEmpty { standBy() }
    }

    /// Waiting for orders: clear the hunt and let the spider walk after the cursor.
    func standBy() {
        startCursorWatch()
        recallToNest()
        spawnSpiders(at: portalPoint, mode: .patrol)
        wake()
    }

    /// The overlay stops redrawing when nothing moves, so check cheaply whether the cursor has moved again.
    private func startCursorWatch() {
        guard cursorTimer == nil else { return }
        cursorTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let mouse = NSEvent.mouseLocation
                let moved = hypot(mouse.x - self.lastMouse.x, mouse.y - self.lastMouse.y) > 4
                self.lastMouse = mouse
                if moved, self.followCursor, self.overlayEnabled, self.spiders.contains(where: { $0.mode == .patrol }) {
                    self.wake()
                }
            }
        }
    }

    /// Walk up to the cursor and stop beside it, never on top of it.
    private func followGoal(spider i: Int, mouse: CGPoint) -> (goal: CGPoint, speed: CGFloat)? {
        let away = CGPoint(x: spiders[i].pos.x - mouse.x, y: spiders[i].pos.y - mouse.y)
        let dist = hypot(away.x, away.y)
        let stop = 85 + CGFloat(spiders[i].id) * 55  // swarm members keep different distances
        if spiders[i].isFollowing {
            if dist < stop + 6 { spiders[i].isFollowing = false }
        } else if dist > stop + 50 {
            spiders[i].isFollowing = true
        }
        guard spiders[i].isFollowing else { return nil }
        let goal = CGPoint(x: mouse.x + away.x / dist * stop, y: mouse.y + away.y / dist * stop)
        return (goal, min(spiders[i].maxSpeed * 0.6, max(50, (dist - stop) * 2.4)))
    }

    /// Next point of the back-and-forth search walk; nil while the spider stops to sniff around.
    private func roamGoal(spider i: Int, dt: CGFloat) -> CGPoint? {
        if spiders[i].sniffTime > 0 {
            spiders[i].sniffTime -= dt
            return nil
        }
        if let goal = spiders[i].roamGoal {
            if hypot(goal.x - spiders[i].pos.x, goal.y - spiders[i].pos.y) > 30 { return goal }
            spiders[i].roamGoal = nil
            spiders[i].sniffTime = CGFloat.random(in: 0.25...0.8)
            return nil
        }
        // Cross to the other half of the screen, so it reads as searching to and fro
        let margin: CGFloat = 90
        let middle = screenSize.width / 2
        let goesRight = spiders[i].pos.x < middle
        let next = CGPoint(
            x: goesRight
                ? CGFloat.random(in: middle...max(middle, screenSize.width - margin))
                : CGFloat.random(in: min(margin, middle)...middle),
            y: CGFloat.random(in: margin...max(margin, screenSize.height - margin))
        )
        spiders[i].roamGoal = next
        return next
    }

    func triggerWavePulse() {
        let portal = portalPoint
        ripples.append(RippleWave(center: portal, radius: 12, alpha: 0.95, color: Color(red: 1.0, green: 0.58, blue: 0.0)))
        for i in spiders.indices where spiders[i].mode == .patrol || spiders[i].mode == .returning {
            spiders[i].mode = .hunting
        }
    }

    func addDiscoveredNode(_ payload: DiscoveredNodePayload) {
        guard !nodes.contains(where: { $0.id == payload.id }) else { return }
        let pos = pickScreenPointAroundHUD(index: nodeSpawnCounter)
        nodeSpawnCounter += 1

        let node = WebNode(
            id: payload.id,
            type: payload.type,
            lang: payload.lang,
            source: payload.source,
            url: payload.url,
            title: payload.title,
            wave: payload.wave ?? 1,
            pos: pos,
            basePos: pos
        )
        nodes.append(node)
        wake()
        ripples.append(RippleWave(center: pos, radius: 8, alpha: 0.85, color: colorFor(payload.type)))

        for i in spiders.indices where spiders[i].mode == .patrol || spiders[i].mode == .returning {
            spiders[i].mode = .hunting
        }
    }

    func markNodeCrawling(id: String) {
        guard let idx = nodes.firstIndex(where: { $0.id == id }) else { return }
        if nodes[idx].state == .pending {
            ripples.append(RippleWave(center: nodes[idx].pos, radius: 6, alpha: 0.7, color: colorFor(nodes[idx].type)))
        }
    }

    func markNodeCaptured(id: String) {
        // Never skip the predator physically hunting & pouncing on the node!
        guard let idx = nodes.firstIndex(where: { $0.id == id }) else { return }
        nodes[idx].backendDone = true
        for i in spiders.indices where spiders[i].mode == .patrol || spiders[i].mode == .returning {
            if nodes[idx].state == .pending {
                spiders[i].mode = .hunting
            }
        }
    }

    func recallToNest() {
        isActive = false
        wake()
        for i in spiders.indices {
            spiders[i].targetNodeId = nil
            spiders[i].mode = .hidden
            spiders[i].pos = portalPoint
            spiders[i].resetFeet()
        }
        nodes.removeAll()
        packets.removeAll()
        ripples.removeAll()
        particles.removeAll()
    }

    func step(now: TimeInterval) {
        if lastTick == 0 {
            lastTick = now
            return
        }
        let rawDt = CGFloat(min(0.05, max(0.001, now - lastTick)))
        lastTick = now
        let dt = rawDt * speedMultiplier

        let portal = portalPoint
        let wantOpen: CGFloat = isActive ? 1.0 : (crawling ? 0.22 : 0.0)  // no portal while nothing is being hunted
        nestOpen += (wantOpen - nestOpen) * min(1, rawDt * 4.5)

        // The finds stay for a moment after the search, then make way for the results
        let finished = !crawling && !nodes.isEmpty && !nodes.contains { $0.state != .captured }
        finishedTime = finished ? finishedTime + rawDt : 0
        let clearingNodes = finishedTime > 2
        if clearingNodes && nodes.allSatisfy({ $0.appearT <= 0.02 }) { nodes.removeAll() }

        for i in nodes.indices {
            nodes[i].appearT = clearingNodes ? max(0, nodes[i].appearT - rawDt * 2.5) : min(1, nodes[i].appearT + rawDt * 4.5)
            // Relax node back toward basePos after being shaken by predator strike
            nodes[i].pos.x += (nodes[i].basePos.x - nodes[i].pos.x) * min(1, rawDt * 8)
            nodes[i].pos.y += (nodes[i].basePos.y - nodes[i].pos.y) * min(1, rawDt * 8)
        }

        let mouseAppKit = NSEvent.mouseLocation
        let mousePos = CGPoint(x: mouseAppKit.x - screenFrame.minX, y: screenFrame.maxY - mouseAppKit.y)

        for i in spiders.indices {
            updateSpider(index: i, dt: dt, portal: portal, mousePos: mousePos)
        }

        for i in ripples.indices.reversed() {
            ripples[i].radius += rawDt * 185
            ripples[i].alpha -= rawDt * 1.55
            if ripples[i].alpha <= 0 { ripples.remove(at: i) }
        }

        for i in packets.indices.reversed() {
            packets[i].t += dt * 2.1
            if packets[i].t >= 1 { packets.remove(at: i) }
        }

        for i in particles.indices.reversed() {
            particles[i].pos.x += particles[i].vel.x * rawDt
            particles[i].pos.y += particles[i].vel.y * rawDt
            particles[i].vel.x *= 0.92
            particles[i].vel.y *= 0.92
            particles[i].life -= rawDt
            if particles[i].life <= 0 { particles.remove(at: i) }
        }

        pauseWhenSettled(dt: rawDt)
    }

    private func updateSpider(index i: Int, dt: CGFloat, portal: CGPoint, mousePos: CGPoint) {
        if spiders[i].mode == .hidden { return }

        spiders[i].bobPhase += dt * (spiders[i].mode == .chewing ? 28 : 7.5)

        var goal = spiders[i].pos
        var desiredSpeed: CGFloat = 0
        var targetFang: CGFloat = 0.12

        switch spiders[i].mode {
        case .hidden:
            return

        case .emerging:
            spiders[i].emergeProgress += dt * 4.5
            let spread = CGFloat.pi / 2 + CGFloat(spiders[i].id - (swarmMode ? 1 : 0)) * 0.65
            goal = CGPoint(x: portal.x + cos(spread) * 76, y: portal.y + sin(spread) * 76)
            desiredSpeed = spiders[i].maxSpeed * 0.95
            targetFang = 0.55
            if !nodes.isEmpty || spiders[i].emergeProgress >= 1.0 || hypot(goal.x - spiders[i].pos.x, goal.y - spiders[i].pos.y) < 18 {
                spiders[i].mode = .hunting
            }

        case .hunting:
            var targetIdx: Int? = nil
            if let tid = spiders[i].targetNodeId,
               let idx = nodes.firstIndex(where: { $0.id == tid && $0.state != .captured }) {
                targetIdx = idx
            } else {
                targetIdx = pickClosestUncapturedNode(from: spiders[i].pos)
                if let idx = targetIdx {
                    nodes[idx].state = .claimed
                    spiders[i].targetNodeId = nodes[idx].id
                }
            }

            if let idx = targetIdx {
                goal = nodes[idx].pos
                let dist = hypot(goal.x - spiders[i].pos.x, goal.y - spiders[i].pos.y)
                desiredSpeed = spiders[i].maxSpeed
                targetFang = dist < 170 ? 0.85 : 0.35

                // Predatory POUNCE / LUNGE burst when closing in!
                if dist < 155 && dist > 38 {
                    spiders[i].mode = .lunging
                } else if dist <= 38 * spiders[i].scale {
                    engageStrike(spiderIdx: i, nodeIdx: idx)
                }
            } else {
                spiders[i].targetNodeId = nil
                spiders[i].mode = (followCursor || crawling) ? .patrol : .returning
                if (followCursor || crawling) && !nodes.contains(where: { $0.state != .captured }) { isActive = false }
            }

        case .lunging:
            targetFang = 1.0
            if let tid = spiders[i].targetNodeId,
               let idx = nodes.firstIndex(where: { $0.id == tid && $0.state != .captured }) {
                goal = nodes[idx].pos
                let dist = hypot(goal.x - spiders[i].pos.x, goal.y - spiders[i].pos.y)
                // Explosive 1.48x predatory pounce speed!
                desiredSpeed = spiders[i].maxSpeed * 1.48
                if dist <= 34 * spiders[i].scale {
                    engageStrike(spiderIdx: i, nodeIdx: idx)
                }
            } else {
                spiders[i].mode = .hunting
            }

        case .chewing:
            spiders[i].chewTimer += dt
            targetFang = 0.45 + abs(sin(spiders[i].bobPhase * 1.6)) * 0.65
            if let tid = spiders[i].targetNodeId,
               let idx = nodes.firstIndex(where: { $0.id == tid }) {
                let targetPos = nodes[idx].basePos
                // Predator violently shakes & tears data out of the node!
                let shakeX = sin(spiders[i].chewTimer * 52) * 4.5
                let shakeY = cos(spiders[i].chewTimer * 44) * 3.5
                nodes[idx].pos = CGPoint(x: targetPos.x + shakeX * 0.7, y: targetPos.y + shakeY * 0.7)

                goal = CGPoint(
                    x: targetPos.x + cos(spiders[i].angle + .pi) * (20 * spiders[i].scale) + shakeX,
                    y: targetPos.y + sin(spiders[i].angle + .pi) * (20 * spiders[i].scale) + shakeY
                )
                desiredSpeed = 120
                let toTarget = atan2(targetPos.y - spiders[i].pos.y, targetPos.x - spiders[i].pos.x)
                spiders[i].angle += Self.angleDiff(spiders[i].angle, toTarget) * min(1, dt * 18)

                if CGFloat.random(in: 0...1) < 0.72 {
                    let col = spiders[i].accentColor
                    particles.append(SparkParticle(
                        pos: CGPoint(x: targetPos.x + CGFloat.random(in: -10...10), y: targetPos.y + CGFloat.random(in: -10...10)),
                        vel: CGPoint(x: CGFloat.random(in: -165...165), y: CGFloat.random(in: -165...165)),
                        color: CGFloat.random(in: 0...1) < 0.4 ? Color.white : col,
                        life: 0.38,
                        maxLife: 0.38
                    ))
                }

                let minChew: CGFloat = swarmMode ? 0.36 : 0.48
                if spiders[i].chewTimer >= minChew && (nodes[idx].backendDone || spiders[i].chewTimer >= 1.0) {
                    finalizeNodeCapture(index: idx, predatorColor: spiders[i].accentColor)
                    spiders[i].targetNodeId = nil
                    spiders[i].mode = .hunting
                }
            } else {
                spiders[i].mode = .hunting
            }

        case .returning where crawling:
            spiders[i].mode = .patrol

        case .returning:
            let offsetAng: CGFloat = .pi / 2 + (spiders[i].id == 0 ? 0 : (spiders[i].id == 1 ? -0.72 : 0.72))
            let distFromPortal: CGFloat = spiders[i].id == 0 ? 60 : 76
            goal = CGPoint(x: portal.x + cos(offsetAng) * distFromPortal, y: portal.y + sin(offsetAng) * distFromPortal)
            let dist = hypot(goal.x - spiders[i].pos.x, goal.y - spiders[i].pos.y)
            desiredSpeed = dist > 20 ? spiders[i].maxSpeed * 0.85 : dist * 3.5
            if dist < 12 {
                spiders[i].mode = .patrol
                if !nodes.contains(where: { $0.state != .captured }) {
                    isActive = false
                }
            }

        case .patrol:
            if let _ = pickClosestUncapturedNode(from: spiders[i].pos) {
                spiders[i].mode = .hunting
            } else {
                let toMouse = atan2(mousePos.y - spiders[i].pos.y, mousePos.x - spiders[i].pos.x)
                spiders[i].angle += Self.angleDiff(spiders[i].angle, toMouse) * min(1, dt * 5.0)
                let distToMouse = hypot(mousePos.x - spiders[i].pos.x, mousePos.y - spiders[i].pos.y)
                targetFang = distToMouse < 180 ? 0.65 : 0.14
                if crawling {
                    // Still searching or downloading: keep prowling instead of going home
                    targetFang = 0.4
                    if let roam = roamGoal(spider: i, dt: dt) {
                        goal = roam
                        desiredSpeed = spiders[i].maxSpeed * 0.55
                    }
                    break
                }
                if followCursor {
                    if let follow = followGoal(spider: i, mouse: mousePos) {
                        goal = follow.goal
                        desiredSpeed = follow.speed
                    }
                    break
                }
                let offsetAng: CGFloat = .pi / 2 + (spiders[i].id == 0 ? 0 : (spiders[i].id == 1 ? -0.72 : 0.72))
                let distFromPortal: CGFloat = spiders[i].id == 0 ? 60 : 76
                let anchor = CGPoint(x: portal.x + cos(offsetAng) * distFromPortal, y: portal.y + sin(offsetAng) * distFromPortal)
                let drift = hypot(anchor.x - spiders[i].pos.x, anchor.y - spiders[i].pos.y)
                if drift > 28 {
                    goal = anchor
                    desiredSpeed = min(spiders[i].maxSpeed * 0.75, drift * 3.2)
                }
            }
        }

        spiders[i].fangFlare += (targetFang - spiders[i].fangFlare) * min(1, dt * 14)

        let dx = goal.x - spiders[i].pos.x
        let dy = goal.y - spiders[i].pos.y
        let dist = hypot(dx, dy)
        var tvx: CGFloat = 0
        var tvy: CGFloat = 0
        if dist > 1 && desiredSpeed > 0 {
            tvx = (dx / dist) * desiredSpeed
            tvy = (dy / dist) * desiredSpeed
        }
        let accel = min(1, dt * (spiders[i].mode == .lunging ? 18 : 12))
        spiders[i].vel.x += (tvx - spiders[i].vel.x) * accel
        spiders[i].vel.y += (tvy - spiders[i].vel.y) * accel
        spiders[i].pos.x = min(max(spiders[i].pos.x + spiders[i].vel.x * dt, 34), screenSize.width - 34)
        spiders[i].pos.y = min(max(spiders[i].pos.y + spiders[i].vel.y * dt, 44), screenSize.height - 34)

        let speed = hypot(spiders[i].vel.x, spiders[i].vel.y)
        if speed > 18 && spiders[i].mode != .chewing {
            let moveAngle = atan2(spiders[i].vel.y, spiders[i].vel.x)
            spiders[i].angle += Self.angleDiff(spiders[i].angle, moveAngle) * min(1, dt * 15)
        }

        let s = spiders[i].scale
        let speedNorm = min(1.3, max(0, speed / spiders[i].maxSpeed))
        let lead = 18 * speedNorm * s
        let stepThreshold = (18 + 11 * speedNorm) * s
        let stepDur = max(0.042, 0.105 + (0.052 - 0.105) * speedNorm)

        var steppingByGroup = [0, 0]
        for leg in spiders[i].legs where leg.stepping {
            steppingByGroup[leg.cfg.group] += 1
        }

        for li in spiders[i].legs.indices {
            let cfg = spiders[i].legs[li].cfg
            let ideal = spiders[i].localToWorld(fwd: cfg.restFwd * s + lead, side: cfg.restSide * s)

            if spiders[i].legs[li].stepping {
                // Track moving target so fast sprints never leave feet stretched behind
                let trackBlend = min(1, dt * 20)
                spiders[i].legs[li].targetPos.x += (ideal.x + spiders[i].vel.x * stepDur * 0.42 - spiders[i].legs[li].targetPos.x) * trackBlend
                spiders[i].legs[li].targetPos.y += (ideal.y + spiders[i].vel.y * stepDur * 0.42 - spiders[i].legs[li].targetPos.y) * trackBlend
                spiders[i].legs[li].stepT += dt / stepDur
                if spiders[i].legs[li].stepT >= 1 {
                    spiders[i].legs[li].stepT = 1
                    spiders[i].legs[li].stepping = false
                    spiders[i].legs[li].pos = spiders[i].legs[li].targetPos
                    spiders[i].legs[li].lift = 0
                } else {
                    let t = spiders[i].legs[li].stepT
                    let ease = t < 0.5 ? 2 * t * t : 1 - pow(-2 * t + 2, 2) / 2
                    let st = spiders[i].legs[li].startPos
                    let tg = spiders[i].legs[li].targetPos
                    spiders[i].legs[li].pos = CGPoint(x: st.x + (tg.x - st.x) * ease, y: st.y + (tg.y - st.y) * ease)
                    spiders[i].legs[li].lift = sin(t * .pi) * 11 * s
                }
            } else {
                let cur = spiders[i].legs[li].pos
                let err = hypot(ideal.x - cur.x, ideal.y - cur.y)
                let oppGroup = 1 - cfg.group
                let canStep = steppingByGroup[oppGroup] == 0 || err > stepThreshold * 1.5
                if err > stepThreshold && canStep {
                    spiders[i].legs[li].stepping = true
                    spiders[i].legs[li].stepT = 0
                    spiders[i].legs[li].startPos = cur
                    spiders[i].legs[li].targetPos = CGPoint(
                        x: ideal.x + spiders[i].vel.x * stepDur * 0.46,
                        y: ideal.y + spiders[i].vel.y * stepDur * 0.46
                    )
                    steppingByGroup[cfg.group] += 1
                }
            }

            // Hard anatomical reach clamp so desktop spider legs never stretch behind
            let hip = spiders[i].localToWorld(fwd: cfg.hipFwd * s, side: cfg.hipSide * s)
            let maxReach = (cfg.l1 + cfg.l2) * s * 0.94
            let rdx = spiders[i].legs[li].pos.x - hip.x
            let rdy = spiders[i].legs[li].pos.y - hip.y
            let rd = hypot(rdx, rdy)
            if rd > maxReach {
                spiders[i].legs[li].pos = CGPoint(
                    x: hip.x + (rdx / rd) * maxReach,
                    y: hip.y + (rdy / rd) * maxReach
                )
            }
        }
    }

    private func engageStrike(spiderIdx i: Int, nodeIdx idx: Int) {
        spiders[i].mode = .chewing
        spiders[i].chewTimer = 0
        nodes[idx].state = .crawling
        ripples.append(RippleWave(center: nodes[idx].pos, radius: 10, alpha: 0.95, color: spiders[i].accentColor))
    }

    private func finalizeNodeCapture(index idx: Int, predatorColor: Color) {
        nodes[idx].state = .captured
        let node = nodes[idx]
        let col = colorFor(node.type)
        ripples.append(RippleWave(center: node.pos, radius: 10, alpha: 0.95, color: predatorColor))
        for k in 0..<14 {
            let a = (CGFloat(k) / 14.0) * 2 * .pi + CGFloat.random(in: -0.2...0.2)
            let spd = CGFloat.random(in: 85...180)
            particles.append(SparkParticle(
                pos: node.pos,
                vel: CGPoint(x: cos(a) * spd, y: sin(a) * spd),
                color: k % 2 == 0 ? predatorColor : col,
                life: 0.55,
                maxLife: 0.55
            ))
        }
        let portal = portalPoint
        for p in 0..<4 {
            packets.append(SilkPacket(from: node.pos, to: portal, t: -CGFloat(p) * 0.12, color: col))
        }
    }

    private func pickClosestUncapturedNode(from origin: CGPoint) -> Int? {
        var bestIdx: Int? = nil
        var bestDist: CGFloat = .infinity
        for idx in nodes.indices where nodes[idx].state == .pending {
            let d = hypot(nodes[idx].pos.x - origin.x, nodes[idx].pos.y - origin.y)
            if d < bestDist {
                bestDist = d
                bestIdx = idx
            }
        }
        return bestIdx
    }

    private func pickScreenPointAroundHUD(index: Int) -> CGPoint {
        let margin: CGFloat = 80
        let paddedHUD = hudRect.insetBy(dx: -44, dy: -38)

        for _ in 0..<28 {
            let zone = (index + Int.random(in: 0...2)) % 3
            var candidate: CGPoint
            if zone == 0 && paddedHUD.minX > margin + 40 {
                candidate = CGPoint(
                    x: CGFloat.random(in: margin...(paddedHUD.minX - 18)),
                    y: CGFloat.random(in: 95...(screenSize.height - 95))
                )
            } else if zone == 1 && (screenSize.width - paddedHUD.maxX) > margin + 40 {
                candidate = CGPoint(
                    x: CGFloat.random(in: (paddedHUD.maxX + 18)...(screenSize.width - margin)),
                    y: CGFloat.random(in: 95...(screenSize.height - 95))
                )
            } else {
                let lowMin = min(screenSize.height - 95, max(100, paddedHUD.maxY + 34))
                candidate = CGPoint(
                    x: CGFloat.random(in: margin...(screenSize.width - margin)),
                    y: CGFloat.random(in: lowMin...(screenSize.height - 72))
                )
            }

            let tooClose = nodes.contains(where: { hypot($0.pos.x - candidate.x, $0.pos.y - candidate.y) < 98 })
            if !paddedHUD.contains(candidate) && !tooClose {
                return candidate
            }
        }

        // Little room around the window: scatter over the whole screen, as far from the other finds as possible
        var best = CGPoint(x: screenSize.width / 2, y: screenSize.height / 2)
        var bestGap: CGFloat = -1
        for _ in 0..<24 {
            let candidate = CGPoint(
                x: CGFloat.random(in: margin...max(margin, screenSize.width - margin)),
                y: CGFloat.random(in: 95...max(95, screenSize.height - 95))
            )
            let gap = nodes.map { hypot($0.pos.x - candidate.x, $0.pos.y - candidate.y) }.min() ?? .infinity
            if gap > bestGap { (best, bestGap) = (candidate, gap) }
        }
        return best
    }

    func colorFor(_ type: SourceType) -> Color {
        switch type {
        case .github:  return Color(red: 0.45, green: 0.56, blue: 1.0)
        case .video:   return Color(red: 0.82, green: 0.42, blue: 0.98)
        case .forum:   return Color(red: 1.0, green: 0.62, blue: 0.04)
        case .paper:   return Color(red: 0.20, green: 0.78, blue: 0.98)
        case .article: return Color(red: 0.19, green: 0.82, blue: 0.45)
        }
    }

    private static func angleDiff(_ a: CGFloat, _ b: CGFloat) -> CGFloat {
        var d = b - a
        while d > .pi { d -= 2 * .pi }
        while d < -.pi { d += 2 * .pi }
        return d
    }
}
