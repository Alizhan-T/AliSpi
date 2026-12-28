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
    let group: Int          // alternating tetrapod gait group (0 or 1)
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
    var legs: [SpiderLeg] = []

    static let legConfigs: [LegConfig] = [
        LegConfig(side: -1, idx: 0, hipFwd:  6, hipSide: -6, restFwd:  24, restSide: -24, l1: 21, l2: 27, group: 0),
        LegConfig(side:  1, idx: 0, hipFwd:  6, hipSide:  6, restFwd:  24, restSide:  24, l1: 21, l2: 27, group: 1),
        LegConfig(side: -1, idx: 1, hipFwd:  2, hipSide: -7, restFwd:  10, restSide: -31, l1: 20, l2: 26, group: 1),
        LegConfig(side:  1, idx: 1, hipFwd:  2, hipSide:  7, restFwd:  10, restSide:  31, l1: 20, l2: 26, group: 0),
        LegConfig(side: -1, idx: 2, hipFwd: -2, hipSide: -7, restFwd:  -9, restSide: -30, l1: 20, l2: 26, group: 0),
        LegConfig(side:  1, idx: 2, hipFwd: -2, hipSide:  7, restFwd:  -9, restSide:  30, l1: 20, l2: 26, group: 1),
        LegConfig(side: -1, idx: 3, hipFwd: -6, hipSide: -6, restFwd: -24, restSide: -23, l1: 21, l2: 28, group: 1),
        LegConfig(side:  1, idx: 3, hipFwd: -6, hipSide:  6, restFwd: -24, restSide:  23, l1: 21, l2: 28, group: 0),
    ]

    init(id: Int, start: CGPoint, scale: CGFloat, accentColor: Color) {
        self.id = id
        self.pos = start
        self.scale = scale
        self.accentColor = accentColor
        self.maxSpeed = scale >= 1.0 ? 480 : 540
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
    var pos: CGPoint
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

    // Screen-space (top-left origin) geometry synced to the floating HUD window
    var screenSize: CGSize = NSScreen.main?.frame.size ?? CGSize(width: 1440, height: 900)
    var hudRect: CGRect = CGRect(x: 420, y: 120, width: 600, height: 180)
    var portalPoint: CGPoint {
        CGPoint(x: hudRect.midX, y: min(screenSize.height - 40, hudRect.maxY + 8))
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

    func updateHUDFrame(windowFrame: CGRect, screenFrame: CGRect) {
        screenSize = screenFrame.size
        // Convert AppKit bottom-left coordinates into SwiftUI Canvas top-left coordinates
        let topLeftY = screenFrame.maxY - windowFrame.maxY
        let topLeftX = windowFrame.minX - screenFrame.minX
        hudRect = CGRect(x: topLeftX, y: topLeftY, width: windowFrame.width, height: windowFrame.height)
    }

    func startHunt(targetLang: TargetLang) {
        self.targetLang = targetLang
        nodes.removeAll()
        packets.removeAll()
        ripples.removeAll()
        particles.removeAll()
        nodeSpawnCounter = 0
        isActive = true

        let portal = portalPoint
        spiders.removeAll()
        if swarmMode {
            spiders.append(SpiderEntity(id: 0, start: portal, scale: 1.0, accentColor: Color(red: 0.49, green: 0.52, blue: 0.99)))
            spiders.append(SpiderEntity(id: 1, start: CGPoint(x: portal.x - 10, y: portal.y), scale: 0.82, accentColor: Color(red: 0.16, green: 0.85, blue: 0.58)))
            spiders.append(SpiderEntity(id: 2, start: CGPoint(x: portal.x + 10, y: portal.y), scale: 0.82, accentColor: Color(red: 0.98, green: 0.65, blue: 0.2)))
        } else {
            spiders.append(SpiderEntity(id: 0, start: portal, scale: 1.12, accentColor: Color(red: 0.49, green: 0.52, blue: 0.99)))
        }

        for i in spiders.indices {
            spiders[i].mode = .emerging
            spiders[i].emergeProgress = 0
            spiders[i].resetFeet()
        }

        ripples.append(RippleWave(center: portal, radius: 14, alpha: 0.95, color: Color(red: 0.49, green: 0.52, blue: 0.99)))
        ripples.append(RippleWave(center: portal, radius: 2, alpha: 0.75, color: Color(red: 0.16, green: 0.85, blue: 0.58)))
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
            pos: pos
        )
        nodes.append(node)
        ripples.append(RippleWave(center: pos, radius: 8, alpha: 0.8, color: colorFor(payload.type)))

        // Wake any spider waiting in patrol/returning
        for i in spiders.indices where spiders[i].mode == .patrol || spiders[i].mode == .returning {
            spiders[i].mode = .hunting
        }
    }

    func markNodeCrawling(id: String) {
        guard let idx = nodes.firstIndex(where: { $0.id == id }) else { return }
        if nodes[idx].state == .pending {
            nodes[idx].state = .crawling
        }
    }

    func markNodeCaptured(id: String) {
        guard let idx = nodes.firstIndex(where: { $0.id == id }) else { return }
        nodes[idx].backendDone = true
        // If no spider is actively chewing it, capture immediately with silk pulse
        let chewedBySpider = spiders.contains(where: { $0.targetNodeId == id && $0.mode == .chewing })
        if !chewedBySpider && nodes[idx].state != .captured {
            finalizeNodeCapture(index: idx)
        }
    }

    func recallToNest() {
        isActive = false
        for i in spiders.indices {
            spiders[i].targetNodeId = nil
            spiders[i].mode = .hidden
            spiders[i].pos = portalPoint
            spiders[i].resetFeet()
        }
        nodes.removeAll()
        packets.removeAll()
    }

    func step(now: TimeInterval) {
        if lastTick == 0 {
            lastTick = now
            return
        }
        let dt = CGFloat(min(0.05, max(0.001, now - lastTick)))
        lastTick = now

        let portal = portalPoint
        let wantOpen: CGFloat = isActive ? 1.0 : (spiders.isEmpty ? 0.0 : 0.25)
        nestOpen += (wantOpen - nestOpen) * min(1, dt * 4.5)

        // Pop-in animation for nodes
        for i in nodes.indices {
            nodes[i].appearT = min(1, nodes[i].appearT + dt * 4.0)
        }

        // Global mouse location converted to top-left canvas coordinates
        let mouseAppKit = NSEvent.mouseLocation
        let screenFrame = NSScreen.main?.frame ?? CGRect(origin: .zero, size: screenSize)
        let mousePos = CGPoint(x: mouseAppKit.x - screenFrame.minX, y: screenFrame.maxY - mouseAppKit.y)

        // Update each spider
        for i in spiders.indices {
            updateSpider(index: i, dt: dt, portal: portal, mousePos: mousePos)
        }

        // Update ripples
        for i in ripples.indices.reversed() {
            ripples[i].radius += dt * 150
            ripples[i].alpha -= dt * 1.45
            if ripples[i].alpha <= 0 {
                ripples.remove(at: i)
            }
        }

        // Update silk data packets
        for i in packets.indices.reversed() {
            packets[i].t += dt * 1.9
            if packets[i].t >= 1 {
                packets.remove(at: i)
            }
        }

        // Update spark particles
        for i in particles.indices.reversed() {
            particles[i].pos.x += particles[i].vel.x * dt
            particles[i].pos.y += particles[i].vel.y * dt
            particles[i].vel.x *= 0.93
            particles[i].vel.y *= 0.93
            particles[i].life -= dt
            if particles[i].life <= 0 {
                particles.remove(at: i)
            }
        }
    }

    private func updateSpider(index i: Int, dt: CGFloat, portal: CGPoint, mousePos: CGPoint) {
        if spiders[i].mode == .hidden { return }

        spiders[i].bobPhase += dt * (spiders[i].mode == .chewing ? 20 : 6.5)

        var goal = spiders[i].pos
        var desiredSpeed: CGFloat = 0

        switch spiders[i].mode {
        case .hidden:
            return

        case .emerging:
            spiders[i].emergeProgress += dt * 2.5
            let spread = CGFloat.pi / 2 + CGFloat(spiders[i].id - (swarmMode ? 1 : 0)) * 0.55
            goal = CGPoint(x: portal.x + cos(spread) * 84, y: portal.y + sin(spread) * 84)
            desiredSpeed = spiders[i].maxSpeed * 0.85
            if spiders[i].emergeProgress >= 1.0 || hypot(goal.x - spiders[i].pos.x, goal.y - spiders[i].pos.y) < 16 {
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
                desiredSpeed = dist > 55 ? spiders[i].maxSpeed : max(110, dist * 4.5)
                if dist < 26 * spiders[i].scale {
                    spiders[i].mode = .chewing
                    spiders[i].chewTimer = 0
                    nodes[idx].state = .crawling
                    ripples.append(RippleWave(center: nodes[idx].pos, radius: 10, alpha: 0.9, color: colorFor(nodes[idx].type)))
                }
            } else {
                spiders[i].targetNodeId = nil
                spiders[i].mode = .returning
            }

        case .chewing:
            spiders[i].chewTimer += dt
            if let tid = spiders[i].targetNodeId,
               let idx = nodes.firstIndex(where: { $0.id == tid }) {
                let targetPos = nodes[idx].pos
                let jitter = sin(spiders[i].chewTimer * 38) * 3.0
                goal = CGPoint(
                    x: targetPos.x + cos(spiders[i].angle + .pi) * (14 * spiders[i].scale) + jitter,
                    y: targetPos.y + sin(spiders[i].angle + .pi) * (14 * spiders[i].scale)
                )
                desiredSpeed = 75
                let toTarget = atan2(targetPos.y - spiders[i].pos.y, targetPos.x - spiders[i].pos.x)
                spiders[i].angle += Self.angleDiff(spiders[i].angle, toTarget) * min(1, dt * 16)

                if CGFloat.random(in: 0...1) < 0.55 {
                    let col = colorFor(nodes[idx].type)
                    particles.append(SparkParticle(
                        pos: CGPoint(x: targetPos.x + CGFloat.random(in: -8...8), y: targetPos.y + CGFloat.random(in: -8...8)),
                        vel: CGPoint(x: CGFloat.random(in: -110...110), y: CGFloat.random(in: -110...110)),
                        color: col,
                        life: 0.42,
                        maxLife: 0.42
                    ))
                }

                let minChew: CGFloat = swarmMode ? 0.48 : 0.62
                if spiders[i].chewTimer >= minChew && (nodes[idx].backendDone || spiders[i].chewTimer >= 1.35) {
                    finalizeNodeCapture(index: idx)
                    spiders[i].targetNodeId = nil
                    spiders[i].mode = .hunting
                }
            } else {
                spiders[i].mode = .hunting
            }

        case .returning:
            let offsetAng: CGFloat = .pi / 2 + (spiders[i].id == 0 ? 0 : (spiders[i].id == 1 ? -0.65 : 0.65))
            let distFromPortal: CGFloat = spiders[i].id == 0 ? 52 : 66
            goal = CGPoint(x: portal.x + cos(offsetAng) * distFromPortal, y: portal.y + sin(offsetAng) * distFromPortal)
            let dist = hypot(goal.x - spiders[i].pos.x, goal.y - spiders[i].pos.y)
            desiredSpeed = dist > 20 ? spiders[i].maxSpeed * 0.85 : dist * 3.5
            if dist < 10 {
                spiders[i].mode = .patrol
                if !nodes.contains(where: { $0.state != .captured }) {
                    isActive = false
                }
            }

        case .patrol:
            if let _ = pickClosestUncapturedNode(from: spiders[i].pos) {
                spiders[i].mode = .hunting
            } else {
                // Track the real macOS cursor with glowing eyes while resting near portal
                let toMouse = atan2(mousePos.y - spiders[i].pos.y, mousePos.x - spiders[i].pos.x)
                spiders[i].angle += Self.angleDiff(spiders[i].angle, toMouse) * min(1, dt * 4.5)
                // Gently follow if user drags the HUD portal window
                let offsetAng: CGFloat = .pi / 2 + (spiders[i].id == 0 ? 0 : (spiders[i].id == 1 ? -0.65 : 0.65))
                let distFromPortal: CGFloat = spiders[i].id == 0 ? 52 : 66
                let anchor = CGPoint(x: portal.x + cos(offsetAng) * distFromPortal, y: portal.y + sin(offsetAng) * distFromPortal)
                let drift = hypot(anchor.x - spiders[i].pos.x, anchor.y - spiders[i].pos.y)
                if drift > 28 {
                    goal = anchor
                    desiredSpeed = min(spiders[i].maxSpeed * 0.7, drift * 3.2)
                }
            }
        }

        // Steering
        let dx = goal.x - spiders[i].pos.x
        let dy = goal.y - spiders[i].pos.y
        let dist = hypot(dx, dy)
        var tvx: CGFloat = 0
        var tvy: CGFloat = 0
        if dist > 1 && desiredSpeed > 0 {
            tvx = (dx / dist) * desiredSpeed
            tvy = (dy / dist) * desiredSpeed
        }
        let accel = min(1, dt * 11)
        spiders[i].vel.x += (tvx - spiders[i].vel.x) * accel
        spiders[i].vel.y += (tvy - spiders[i].vel.y) * accel
        spiders[i].pos.x = min(max(spiders[i].pos.x + spiders[i].vel.x * dt, 30), screenSize.width - 30)
        spiders[i].pos.y = min(max(spiders[i].pos.y + spiders[i].vel.y * dt, 40), screenSize.height - 30)

        let speed = hypot(spiders[i].vel.x, spiders[i].vel.y)
        if speed > 18 && spiders[i].mode != .chewing {
            let moveAngle = atan2(spiders[i].vel.y, spiders[i].vel.x)
            spiders[i].angle += Self.angleDiff(spiders[i].angle, moveAngle) * min(1, dt * 13)
        }

        // Update 8 procedural IK legs
        let s = spiders[i].scale
        let speedNorm = min(1, max(0, speed / spiders[i].maxSpeed))
        let lead = 12 * speedNorm * s
        let stepThreshold = (14 + 9 * speedNorm) * s
        let stepDur = 0.115 + (0.062 - 0.115) * speedNorm

        var steppingByGroup = [0, 0]
        for leg in spiders[i].legs where leg.stepping {
            steppingByGroup[leg.cfg.group] += 1
        }

        for li in spiders[i].legs.indices {
            let cfg = spiders[i].legs[li].cfg
            let ideal = spiders[i].localToWorld(fwd: cfg.restFwd * s + lead, side: cfg.restSide * s)

            if spiders[i].legs[li].stepping {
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
                    spiders[i].legs[li].lift = sin(t * .pi) * 8 * s
                }
            } else {
                let cur = spiders[i].legs[li].pos
                let err = hypot(ideal.x - cur.x, ideal.y - cur.y)
                let oppGroup = 1 - cfg.group
                let canStep = steppingByGroup[oppGroup] == 0 || err > stepThreshold * 1.65
                if err > stepThreshold && canStep {
                    spiders[i].legs[li].stepping = true
                    spiders[i].legs[li].stepT = 0
                    spiders[i].legs[li].startPos = cur
                    spiders[i].legs[li].targetPos = CGPoint(
                        x: ideal.x + spiders[i].vel.x * stepDur * 0.42,
                        y: ideal.y + spiders[i].vel.y * stepDur * 0.42
                    )
                    steppingByGroup[cfg.group] += 1
                }
            }
        }
    }

    private func finalizeNodeCapture(index idx: Int) {
        nodes[idx].state = .captured
        let node = nodes[idx]
        let col = colorFor(node.type)
        ripples.append(RippleWave(center: node.pos, radius: 10, alpha: 0.9, color: col))
        for k in 0..<12 {
            let a = (CGFloat(k) / 12.0) * 2 * .pi + CGFloat.random(in: -0.2...0.2)
            let spd = CGFloat.random(in: 70...140)
            particles.append(SparkParticle(
                pos: node.pos,
                vel: CGPoint(x: cos(a) * spd, y: sin(a) * spd),
                color: col,
                life: 0.55,
                maxLife: 0.55
            ))
        }
        let portal = portalPoint
        for p in 0..<3 {
            packets.append(SilkPacket(from: node.pos, to: portal, t: -CGFloat(p) * 0.14, color: col))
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
        // Place discovered internet nodes around the HUD (left, right, and lower rim of screen)
        // so the spider crawls boldly across the user's real desktop windows without hiding behind the HUD!
        let margin: CGFloat = 90
        let paddedHUD = hudRect.insetBy(dx: -55, dy: -45)

        for _ in 0..<24 {
            let zone = (index + Int.random(in: 0...2)) % 3
            var candidate: CGPoint
            if zone == 0 && paddedHUD.minX > margin + 60 {
                // Left side of screen
                candidate = CGPoint(
                    x: CGFloat.random(in: margin...(paddedHUD.minX - 24)),
                    y: CGFloat.random(in: 110...(screenSize.height - 110))
                )
            } else if zone == 1 && (screenSize.width - paddedHUD.maxX) > margin + 60 {
                // Right side of screen
                candidate = CGPoint(
                    x: CGFloat.random(in: (paddedHUD.maxX + 24)...(screenSize.width - margin)),
                    y: CGFloat.random(in: 110...(screenSize.height - 110))
                )
            } else {
                // Bottom/outer arc around screen
                candidate = CGPoint(
                    x: CGFloat.random(in: margin...(screenSize.width - margin)),
                    y: CGFloat.random(in: min(screenSize.height - 140, max(120, paddedHUD.maxY + 45))...(screenSize.height - 85))
                )
            }

            let tooClose = nodes.contains(where: { hypot($0.pos.x - candidate.x, $0.pos.y - candidate.y) < 105 })
            if !paddedHUD.contains(candidate) && !tooClose {
                return candidate
            }
        }

        // Guaranteed fallback on left/right flank
        let onLeft = index % 2 == 0
        let x = onLeft ? max(margin, hudRect.minX - 110) : min(screenSize.width - margin, hudRect.maxX + 110)
        let y = min(max(130, 150 + CGFloat(index % 6) * 110), screenSize.height - 110)
        return CGPoint(x: x, y: y)
    }

    func colorFor(_ type: SourceType) -> Color {
        switch type {
        case .github: return Color(red: 0.49, green: 0.52, blue: 0.99)
        case .video:  return Color(red: 0.96, green: 0.34, blue: 0.36)
        case .article: return Color(red: 0.16, green: 0.85, blue: 0.58)
        }
    }

    private static func angleDiff(_ a: CGFloat, _ b: CGFloat) -> CGFloat {
        var d = b - a
        while d > .pi { d -= 2 * .pi }
        while d < -.pi { d += 2 * .pi }
        return d
    }
}
