import SwiftUI

/// Variant #5 ("Silk Tension") native 120fps launch intro overlay.
/// The spider sprints across suspended silver silk strands
/// that physically sag under its weight and vibrate after release, then smoothly unveils AliSpi.
struct LaunchIntroOverlay: View {
    var onFinished: () -> Void

    @StateObject private var sim = SilkTensionSimulation()

    var body: some View {
        TimelineView(.animation(paused: sim.isDone)) { timeline in
            Canvas { context, size in
                let now = timeline.date.timeIntervalSinceReferenceDate
                sim.step(now: now, size: size, onFinished: onFinished)
                sim.draw(context: &context, size: size)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            sim.skip(onFinished: onFinished)
        }
        .allowsHitTesting(!sim.allowClicksThrough)
    }
}

private struct LaunchLegState {
    let spec: SpiderFigure.Bone
    var pos: CGPoint
    var start: CGPoint
    var target: CGPoint
    var stepping: Bool = false
    var stepT: CGFloat = 0
    var lift: CGFloat = 0
}

private struct SilkStrand {
    let p1: CGPoint
    let p2: CGPoint
    let t0: Double
}

private struct DustMote {
    let u: CGFloat
    let v: CGFloat
    let r: CGFloat
    let vx: CGFloat
    let vy: CGFloat
    let alpha: Double
}

@MainActor
private final class SilkTensionSimulation: ObservableObject {
    private static let totalDuration: Double = 2.12

    private static let dust: [DustMote] = (0..<28).map { i in
        let fi = Double(i)
        return DustMote(
            u: CGFloat((fi * 73.13).truncatingRemainder(dividingBy: 100) / 100),
            v: CGFloat((fi * 41.77).truncatingRemainder(dividingBy: 100) / 100),
            r: CGFloat(0.7 + Double(i % 4) * 0.35),
            vx: CGFloat((i % 2 == 0 ? -1.0 : 1.0) * (4.0 + Double(i % 5) * 2.2)),
            vy: CGFloat(-3.0 - Double(i % 4) * 1.8),
            alpha: 0.08 + Double(i % 5) * 0.04
        )
    }

    var sec: Double = 0
    @Published var isDone: Bool = false
    @Published var allowClicksThrough: Bool = false

    private var startTime: TimeInterval?
    private var lastTime: TimeInterval?
    private var didFinish: Bool = false
    private var didUnlockClicks: Bool = false
    private var initedRig: Bool = false

    private var spiderPos: CGPoint = .zero
    private var spiderVel: CGPoint = .zero
    private var spiderHeading: CGFloat = 0.2
    private var spiderScale: CGFloat = 1.0
    private let style = SpiderStyle.saved
    private var activeStrand: Int = -1
    private var spiderAlpha: Double = 1.0
    private var legs: [LaunchLegState] = []

    func skip(onFinished: @escaping () -> Void) {
        guard !didFinish else { return }
        didFinish = true
        isDone = true
        DispatchQueue.main.async { onFinished() }
    }

    func step(now: TimeInterval, size: CGSize, onFinished: @escaping () -> Void) {
        guard size.width > 10, size.height > 10 else { return }

        if startTime == nil {
            startTime = now
            lastTime = now
        }
        let dt = min(0.04, max(0.001, now - (lastTime ?? now)))
        lastTime = now
        sec = now - (startTime ?? now)

        let w = size.width
        let h = size.height
        let scale = max(0.85, min(1.25, min(w, h) / 620.0))

        if !initedRig {
            initedRig = true
            teleport(to: CGPoint(x: w * 0.04, y: h * 0.265), heading: 0.14, scale: scale)
        }

        // Trajectory matching Variant #5: fast sprint across Strand 1 -> pivot Strand 2 -> surge Strand 3
        let targetPos: CGPoint
        if sec < 0.58 {
            activeStrand = 0
            let k = easeOutQuart(clamp((sec - 0.06) / 0.52, 0, 1))
            targetPos = CGPoint(
                x: lerp(w * 0.04, w * 0.86, k),
                y: lerp(h * 0.265, h * 0.365, k)
            )
            spiderAlpha = 1.0
        } else if sec < 1.05 {
            activeStrand = 1
            let k = easeOutQuart((sec - 0.58) / 0.47)
            targetPos = CGPoint(
                x: lerp(w * 0.86, w * 0.22, k),
                y: lerp(h * 0.365, h * 0.65, k)
            )
            spiderAlpha = 1.0
        } else {
            activeStrand = 2
            let k = easeInExpo(clamp((sec - 1.05) / 0.52, 0, 1))
            targetPos = CGPoint(
                x: lerp(w * 0.22, w * 0.94, k),
                y: lerp(h * 0.65, h * 0.14, k)
            )
            spiderAlpha = clamp(1.0 - (sec - 1.46) / 0.22, 0, 1)
        }

        updateRig(to: targetPos, dt: CGFloat(dt), scale: scale)

        if sec >= 1.38 && !didUnlockClicks {
            didUnlockClicks = true
            DispatchQueue.main.async { self.allowClicksThrough = true }
        }

        if sec >= Self.totalDuration && !didFinish {
            didFinish = true
            DispatchQueue.main.async {
                self.isDone = true
                onFinished()
            }
        }
    }

    func draw(context: inout GraphicsContext, size: CGSize) {
        let w = size.width
        let h = size.height
        guard w > 10, h > 10 else { return }

        let cx = w * 0.5
        let cy = h * 0.48
        let revealT = easeOutExpo(clamp((sec - 1.38) / 0.68, 0, 1))
        let coverAlpha = max(0, 1.0 - revealT)

        // 1. Dark studio obsidian backdrop dissolving smoothly into real AliSpi HUD
        if coverAlpha > 0.005 {
            let backdropRect = CGRect(origin: .zero, size: size)
            let bgGrad = Gradient(colors: [
                Color(red: 0.075, green: 0.088, blue: 0.125).opacity(coverAlpha),
                Color(red: 0.018, green: 0.021, blue: 0.032).opacity(coverAlpha),
            ])
            context.fill(
                Path(backdropRect),
                with: .radialGradient(
                    bgGrad,
                    center: CGPoint(x: w * 0.5, y: h * 0.2),
                    startRadius: 20,
                    endRadius: max(w, h) * 0.85
                )
            )

            // 2. Suspended photographic silver silk strands with real weight deflection & plucked vibration
            let strands = [
                SilkStrand(p1: CGPoint(x: 0, y: h * 0.26), p2: CGPoint(x: w, y: h * 0.38), t0: 0.04),
                SilkStrand(p1: CGPoint(x: w, y: h * 0.38), p2: CGPoint(x: 0, y: h * 0.72), t0: 0.24),
                SilkStrand(p1: CGPoint(x: 0, y: h * 0.72), p2: CGPoint(x: w * 0.92, y: h * 0.14), t0: 0.46),
            ]

            for (idx, st) in strands.enumerated() {
                let appear = easeOutExpo(clamp((sec - st.t0) / 0.26, 0, 1))
                guard appear > 0.01 else { continue }

                let ex = lerp(st.p1.x, st.p2.x, appear)
                let ey = lerp(st.p1.y, st.p2.y, appear)

                var ctrlX = (st.p1.x + ex) * 0.5
                var ctrlY = (st.p1.y + ey) * 0.5 + 8 * spiderScale

                if activeStrand == idx {
                    // Elastic sag directly beneath the sprinting spider's legs
                    ctrlX = spiderPos.x
                    ctrlY = spiderPos.y + 20 * spiderScale
                } else if activeStrand > idx {
                    // Damped harmonic vibration right after the spider pivots off this strand
                    let after = sec - (idx == 0 ? 0.58 : 1.05)
                    let vib = sin(after * 34.0) * exp(-after * 4.5) * 16.0 * Double(spiderScale)
                    ctrlY += CGFloat(vib)
                }

                var strandPath = Path()
                strandPath.move(to: st.p1)
                strandPath.addQuadCurve(to: CGPoint(x: ex, y: ey), control: CGPoint(x: ctrlX, y: ctrlY))

                let silkGrad = Gradient(colors: [
                    Color(red: 0.78, green: 0.84, blue: 0.94).opacity(0.14 * coverAlpha),
                    Color(red: 0.94, green: 0.96, blue: 1.00).opacity(0.62 * coverAlpha),
                    Color(red: 0.78, green: 0.84, blue: 0.94).opacity(0.14 * coverAlpha),
                ])
                context.stroke(
                    strandPath,
                    with: .linearGradient(silkGrad, startPoint: st.p1, endPoint: CGPoint(x: ex, y: ey)),
                    lineWidth: 1.05
                )
            }

            // Secondary fine cross-filaments catching subtle rim-light
            let crossA = easeOutExpo(clamp((sec - 0.65) / 0.45, 0, 1))
            if crossA > 0.01 {
                var crossPath = Path()
                for k in 1...5 {
                    let f = CGFloat(k) / 6.0
                    crossPath.move(to: CGPoint(x: lerp(0, w, f), y: lerp(h * 0.26, h * 0.38, f)))
                    crossPath.addLine(to: CGPoint(x: lerp(w, 0, f), y: lerp(h * 0.38, h * 0.72, f)))
                }
                context.stroke(
                    crossPath,
                    with: .color(Color(red: 0.86, green: 0.91, blue: 1.0).opacity(0.14 * crossA * coverAlpha)),
                    lineWidth: 0.65
                )
            }

            // Crisp backlit AliSpi wordmark emerging behind the silk
            let titleA = easeOutExpo(clamp((sec - 0.42) / 0.42, 0, 1)) * coverAlpha
            if titleA > 0.01 {
                let title = Text("AliSpi")
                    .font(.system(size: max(32, min(46, w * 0.042)), weight: .bold, design: .default))
                    .foregroundColor(Color(red: 0.96, green: 0.97, blue: 0.99).opacity(titleA))
                context.draw(title, at: CGPoint(x: cx, y: cy + 4), anchor: .center)
            }

            // Floating studio dust motes
            for d in Self.dust {
                let x = (d.u * w + d.vx * CGFloat(sec)).truncatingRemainder(dividingBy: w)
                let y = (d.v * h + d.vy * CGFloat(sec)).truncatingRemainder(dividingBy: h)
                let px = x < 0 ? x + w : x
                let py = y < 0 ? y + h : y
                context.fill(
                    Path(ellipseIn: CGRect(x: px - d.r, y: py - d.r, width: d.r * 2, height: d.r * 2)),
                    with: .color(Color(red: 0.86, green: 0.90, blue: 0.96).opacity(d.alpha * coverAlpha * 0.8))
                )
            }
        }

        // 3. The spider running on the silk
        if spiderAlpha > 0.01 {
            drawSpider(context: &context)
        }
    }

    // MARK: - World-Space Foot-Planted Kinematics

    private func teleport(to pos: CGPoint, heading: CGFloat, scale: CGFloat) {
        spiderPos = pos
        spiderVel = .zero
        spiderHeading = heading
        spiderScale = scale
        legs = SpiderFigure.bones.map { sp in
            let p = localToWorld(pos, heading, sp.restFwd * scale, sp.restSide * scale)
            return LaunchLegState(spec: sp, pos: p, start: p, target: p)
        }
    }

    private func updateRig(to target: CGPoint, dt: CGFloat, scale: CGFloat) {
        spiderVel = CGPoint(x: (target.x - spiderPos.x) / dt, y: (target.y - spiderPos.y) / dt)
        let speed = hypot(spiderVel.x, spiderVel.y)
        spiderPos = target
        spiderScale = scale

        if speed > 25 {
            let desired = atan2(spiderVel.y, spiderVel.x)
            var diff = desired - spiderHeading
            while diff > .pi { diff -= .pi * 2 }
            while diff < -.pi { diff += .pi * 2 }
            spiderHeading += diff * min(1, dt * 18)
        }

        var grpActive = [0, 0]
        for l in legs where l.stepping {
            grpActive[l.spec.group] += 1
        }

        let strideThresh = 22 * scale * (1 + min(0.9, speed / 900))
        let leadTime = max(0.05, min(0.12, 0.065 + speed / 6500))
        let stepDur = max(0.055, min(0.115, 0.11 - speed / 12000))

        for i in legs.indices {
            let sp = legs[i].spec
            let ideal = localToWorld(spiderPos, spiderHeading, sp.restFwd * scale, sp.restSide * scale)

            if legs[i].stepping {
                legs[i].stepT += dt / stepDur
                if legs[i].stepT >= 1 {
                    legs[i].pos = legs[i].target
                    legs[i].stepping = false
                    legs[i].stepT = 0
                    legs[i].lift = 0
                } else {
                    let k = CGFloat(easeOutQuart(Double(legs[i].stepT)))
                    legs[i].pos = CGPoint(
                        x: lerp(legs[i].start.x, legs[i].target.x, k),
                        y: lerp(legs[i].start.y, legs[i].target.y, k)
                    )
                    legs[i].lift = sin(legs[i].stepT * .pi)
                }
            } else {
                legs[i].lift = 0
                let err = hypot(ideal.x - legs[i].pos.x, ideal.y - legs[i].pos.y)
                let otherBusy = grpActive[1 - sp.group] > 0
                if err > strideThresh * 2.8 {
                    legs[i].pos = ideal
                } else if err > strideThresh && !otherBusy {
                    legs[i].stepping = true
                    legs[i].stepT = 0
                    legs[i].start = legs[i].pos
                    legs[i].target = CGPoint(
                        x: ideal.x + spiderVel.x * leadTime,
                        y: ideal.y + spiderVel.y * leadTime
                    )
                    grpActive[sp.group] += 1
                }
            }
        }
    }

    private func drawSpider(context: inout GraphicsContext) {
        SpiderFigure.draw(
            context: &context, pos: spiderPos, heading: spiderHeading, scale: spiderScale,
            feet: legs.map { SpiderFigure.Foot(bone: $0.spec, pos: $0.pos, lift: $0.lift) },
            sec: sec, look: .init(style: style, surface: .dark, opacity: spiderAlpha)
        )
    }

    // MARK: - Math Helpers

    private func localToWorld(_ pos: CGPoint, _ h: CGFloat, _ fwd: CGFloat, _ side: CGFloat) -> CGPoint {
        let c = cos(h)
        let s = sin(h)
        return CGPoint(x: pos.x + c * fwd - s * side, y: pos.y + s * fwd + c * side)
    }

    private func clamp(_ v: Double, _ a: Double, _ b: Double) -> Double {
        max(a, min(b, v))
    }

    private func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat {
        a + (b - a) * t
    }

    private func lerp(_ a: CGFloat, _ b: CGFloat, _ t: Double) -> CGFloat {
        a + (b - a) * CGFloat(t)
    }

    private func easeOutExpo(_ t: Double) -> Double {
        t >= 1 ? 1 : 1 - pow(2, -10 * t)
    }

    private func easeInExpo(_ t: Double) -> Double {
        t <= 0 ? 0 : pow(2, 10 * t - 10)
    }

    private func easeOutQuart(_ t: Double) -> Double {
        1 - pow(1 - t, 4)
    }
}
