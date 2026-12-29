import AppKit
import SwiftUI

/// Apple-styled Live Reader pane with a mini obsidian-crimson predator spider highlighting extracted text.
struct LiveReaderView: View {
    @ObservedObject var client: CrawlerClient
    var targetLang: TargetLang

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 8) {
                Text(targetLang == .ru ? "Живое чтение" : "Live Reader")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))

                if let snap = client.activeReading {
                    Text("\(snap.lang) → \(targetLang.rawValue.uppercased())")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color(red: 1.0, green: 0.22, blue: 0.38).opacity(0.2))
                        .foregroundStyle(Color(red: 1.0, green: 0.45, blue: 0.56))
                        .clipShape(Capsule())

                    Text(snap.source)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                }
                Spacer()
                if let urlStr = client.activeReading?.url, let url = URL(string: urlStr) {
                    Button {
                        NSWorkspace.shared.open(url)
                    } label: {
                        Image(systemName: "arrow.up.right.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(.white.opacity(0.6))
                    }
                    .buttonStyle(.plain)
                    .help(urlStr)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            ZStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if let snap = client.activeReading {
                            Text(snap.title)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(.white)

                            if !snap.highlights.isEmpty {
                                VStack(alignment: .leading, spacing: 6) {
                                    ForEach(Array(snap.highlights.enumerated()), id: \.offset) { idx, clause in
                                        let accent = idx % 2 == 1
                                            ? Color(red: 1.0, green: 0.22, blue: 0.38)
                                            : Color(red: 1.0, green: 0.78, blue: 0.16)
                                        Text(clause)
                                            .font(.system(size: 12))
                                            .foregroundStyle(.white.opacity(0.92))
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 6)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .background(accent.opacity(0.14))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 2)
                                                    .fill(accent)
                                                    .frame(width: 2.5)
                                                    .padding(.vertical, 4),
                                                alignment: .leading
                                            )
                                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    }
                                }
                            } else {
                                Text(snap.excerpt)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.white.opacity(0.75))
                            }
                        } else {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(targetLang == .ru ? "Готов к охоте" : "Ready to hunt")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.8))
                                Text(targetLang == .ru
                                     ? "Введи любой запрос сверху — паук-хищник пройдётся по 6–10 языкам, подсветит главное прямо здесь и сложит результаты + MP4 видео в папку на Рабочем столе."
                                     : "Enter any query above — the predator spider will hunt across 6–10 languages, highlight key insights here, and save results + MP4 videos to your Desktop.")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.white.opacity(0.48))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.top, 8)
                        }

                        if !client.summary.isEmpty {
                            VStack(alignment: .leading, spacing: 5) {
                                Label(targetLang == .ru ? "Сводка" : "Summary", systemImage: "sparkles")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Color(red: 0.19, green: 0.82, blue: 0.45))
                                Text(client.summary)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.white.opacity(0.85))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.white.opacity(0.05))
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }

                        if let ans = client.lastAskAnswer {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(ans.question)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(Color(red: 1.0, green: 0.78, blue: 0.16))
                                Text(ans.answer)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.white.opacity(0.92))
                                    .fixedSize(horizontal: false, vertical: true)
                                if !ans.citations.isEmpty {
                                    ScrollView(.horizontal, showsIndicators: false) {
                                        HStack(spacing: 6) {
                                            ForEach(ans.citations.prefix(4)) { cit in
                                                Button {
                                                    if let u = URL(string: cit.url) { NSWorkspace.shared.open(u) }
                                                } label: {
                                                    Text("[\(cit.index)] \(cit.source)")
                                                        .font(.system(size: 10.5, weight: .medium))
                                                        .padding(.horizontal, 8)
                                                        .padding(.vertical, 3.5)
                                                        .background(Color.white.opacity(0.08))
                                                        .foregroundStyle(Color(red: 0.2, green: 0.78, blue: 0.98))
                                                        .clipShape(Capsule())
                                                }
                                                .buttonStyle(.plain)
                                            }
                                        }
                                    }
                                }
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color(red: 1.0, green: 0.78, blue: 0.16).opacity(0.09))
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 12)
                }

                // Mini predator spider stalking across the document lines during active crawl
                if client.isCrawling {
                    TimelineView(.animation) { timeline in
                        let t = timeline.date.timeIntervalSinceReferenceDate
                        Canvas { ctx, size in
                            drawMiniPredator(ctx: &ctx, size: size, t: t)
                        }
                    }
                    .allowsHitTesting(false)
                }
            }
        }
        .background(Color.black.opacity(0.22))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.8)
        )
    }

    private func drawMiniPredator(ctx: inout GraphicsContext, size: CGSize, t: TimeInterval) {
        let cx = size.width * (0.58 + 0.20 * CGFloat(sin(t * 1.5)))
        let cy = min(size.height - 46, max(46, 68 + CGFloat((t * 42).truncatingRemainder(dividingBy: Double(max(80, size.height - 120))))))
        let pos = CGPoint(x: cx, y: cy)
        let crimson = Color(red: 1.0, green: 0.17, blue: 0.33)
        let laser = Color(red: 1.0, green: 0.78, blue: 0.16)

        // Highlight scanner beam
        let reach = CGPoint(x: max(18, cx - 120), y: cy + CGFloat(sin(t * 5.6)) * 12)
        var beam = Path()
        beam.move(to: pos)
        beam.addLine(to: reach)
        ctx.stroke(beam, with: .color(laser.opacity(0.85)), lineWidth: 1.6)
        ctx.fill(Path(roundedRect: CGRect(x: reach.x - 4, y: reach.y - 6, width: 72, height: 12), cornerRadius: 3), with: .color(laser.opacity(0.22)))

        // 8 ultra-skinny matte-black Shadow Recluse legs
        for side in [-1.0, 1.0] as [CGFloat] {
            for idx in 0..<4 {
                let baseAng = (side < 0 ? CGFloat.pi : 0) + (CGFloat(idx) - 1.5) * 0.44 * side
                let stepOsc = CGFloat(sin(t * 10.5 + Double(idx) * 1.5 + (side < 0 ? 0 : 2.1))) * 6.0
                let knee = CGPoint(x: pos.x + cos(baseAng) * 22, y: pos.y + sin(baseAng) * 17 - 5 + stepOsc * 0.4)
                let foot = CGPoint(x: pos.x + cos(baseAng) * 43, y: pos.y + sin(baseAng) * 34 + stepOsc)

                var femur = Path()
                femur.move(to: pos); femur.addLine(to: knee)
                ctx.stroke(femur, with: .color(Color(red: 0.04, green: 0.045, blue: 0.06)), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                ctx.stroke(femur, with: .color(.white.opacity(0.18)), style: StrokeStyle(lineWidth: 0.7, lineCap: .round))

                var tibia = Path()
                tibia.move(to: knee); tibia.addLine(to: foot)
                ctx.stroke(tibia, with: .color(Color(red: 0.05, green: 0.055, blue: 0.075)), style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
            }
        }

        // Slim Shadow Recluse body + 2 sharp crimson hunter eyes
        ctx.fill(Path(ellipseIn: CGRect(x: pos.x - 10, y: pos.y - 3.6, width: 12, height: 7.2)), with: .color(Color(red: 0.035, green: 0.038, blue: 0.05)))
        ctx.fill(Path(ellipseIn: CGRect(x: pos.x - 1, y: pos.y - 3.4, width: 9, height: 6.8)), with: .color(Color(red: 0.04, green: 0.044, blue: 0.06)))
        ctx.stroke(Path(ellipseIn: CGRect(x: pos.x - 1, y: pos.y - 3.4, width: 9, height: 6.8)), with: .color(.white.opacity(0.16)), lineWidth: 0.6)
        ctx.fill(Path(ellipseIn: CGRect(x: pos.x + 4.8, y: pos.y - 2.3, width: 2.1, height: 2.1)), with: .color(crimson))
        ctx.fill(Path(ellipseIn: CGRect(x: pos.x + 4.8, y: pos.y + 0.3, width: 2.1, height: 2.1)), with: .color(crimson))
    }
}
