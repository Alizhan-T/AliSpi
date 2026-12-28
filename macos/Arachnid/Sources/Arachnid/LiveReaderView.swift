import AppKit
import SwiftUI

/// Live document reading pane inspired by @buildwithbrock:
/// Displays the currently crawled document/README/transcript while a mini neon wireframe spider
/// crawls over the text lines and snaps neon yellow & hot-pink highlights onto extracted clauses.
struct LiveReaderView: View {
    @ObservedObject var client: CrawlerClient
    var targetLang: TargetLang

    var body: some View {
        VStack(spacing: 0) {
            // Reader header
            HStack(spacing: 8) {
                Text("LIVE READER")
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color(red: 0.13, green: 0.85, blue: 0.95))
                if let snap = client.activeReading {
                    Text("\(snap.lang) → \(targetLang.rawValue.uppercased())")
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Color(red: 1.0, green: 0.18, blue: 0.48).opacity(0.24))
                        .foregroundStyle(Color(red: 1.0, green: 0.45, blue: 0.65))
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                    Text(snap.source)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.65))
                        .lineLimit(1)
                }
                Spacer()
                if let urlStr = client.activeReading?.url, let url = URL(string: urlStr) {
                    Button {
                        NSWorkspace.shared.open(url)
                    } label: {
                        Image(systemName: "arrow.up.right.square")
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.7))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color.white.opacity(0.03))

            // Document text + live wireframe spider highlighter overlay
            ZStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        if let snap = client.activeReading {
                            Text(snap.title)
                                .font(.system(size: 12.5, weight: .bold))
                                .foregroundStyle(.white)

                            // Highlighted clauses (neon yellow & hot-pink bars!)
                            if !snap.highlights.isEmpty {
                                VStack(alignment: .leading, spacing: 6) {
                                    ForEach(Array(snap.highlights.enumerated()), id: \.offset) { idx, clause in
                                        let isPink = idx % 2 == 1
                                        let barColor = isPink
                                            ? Color(red: 1.0, green: 0.18, blue: 0.48)
                                            : Color(red: 0.98, green: 0.82, blue: 0.16)
                                        Text(clause)
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(.white.opacity(0.95))
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 4)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .background(barColor.opacity(0.20))
                                            .overlay(
                                                Rectangle()
                                                    .fill(barColor)
                                                    .frame(width: 2.5),
                                                alignment: .leading
                                            )
                                            .clipShape(RoundedRectangle(cornerRadius: 4))
                                    }
                                }
                            } else {
                                Text(snap.excerpt)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.white.opacity(0.75))
                            }
                        } else {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(targetLang == .ru
                                     ? "Ожидание документа..."
                                     : "Awaiting live document stream...")
                                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(.white.opacity(0.65))
                                Text(targetLang == .ru
                                     ? "Когда паук найдёт README, субтитры YouTube, тред Reddit или статью — он начнёт ползать прямо по тексту и подсвечивать ключевые факты."
                                     : "As the spider discovers GitHub READMEs, YouTube transcripts, Reddit threads, or papers, it crawls right across the text and highlights key claims.")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.white.opacity(0.45))
                            }
                            .padding(.top, 12)
                        }

                        // Cross-lingual synthesized summary box
                        if !client.summary.isEmpty {
                            Divider().overlay(Color.white.opacity(0.12))
                            VStack(alignment: .leading, spacing: 4) {
                                Text(targetLang == .ru ? "AI-ВЫЖИМКА" : "SYNTHESIS")
                                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(Color(red: 0.16, green: 0.86, blue: 0.56))
                                Text(client.summary)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.white.opacity(0.85))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color(red: 0.16, green: 0.86, blue: 0.56).opacity(0.08))
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                        }

                        // Latest Ask Results answer if present
                        if let ans = client.lastAskAnswer {
                            VStack(alignment: .leading, spacing: 5) {
                                Text("ASK: \(ans.question)")
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .foregroundStyle(Color(red: 0.98, green: 0.76, blue: 0.18))
                                Text(ans.answer)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.white.opacity(0.92))
                                    .fixedSize(horizontal: false, vertical: true)
                                if !ans.citations.isEmpty {
                                    ScrollView(.horizontal, showsIndicators: false) {
                                        HStack(spacing: 5) {
                                            ForEach(ans.citations.prefix(4)) { cit in
                                                Button {
                                                    if let u = URL(string: cit.url) { NSWorkspace.shared.open(u) }
                                                } label: {
                                                    Text("[\(cit.index)] \(cit.source)")
                                                        .font(.system(size: 9.5, design: .monospaced))
                                                        .padding(.horizontal, 6)
                                                        .padding(.vertical, 2.5)
                                                        .background(Color.white.opacity(0.08))
                                                        .foregroundStyle(Color(red: 0.13, green: 0.85, blue: 0.95))
                                                        .clipShape(Capsule())
                                                }
                                                .buttonStyle(.plain)
                                            }
                                        }
                                    }
                                }
                            }
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color(red: 0.98, green: 0.76, blue: 0.18).opacity(0.09))
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                    }
                    .padding(11)
                }

                // Mini wireframe reader spider crawling over the text while crawling is active!
                if client.isCrawling {
                    TimelineView(.animation) { timeline in
                        let t = timeline.date.timeIntervalSinceReferenceDate
                        Canvas { ctx, size in
                            drawMiniReaderSpider(ctx: &ctx, size: size, t: t)
                        }
                    }
                    .allowsHitTesting(false)
                }
            }
            .background(Color(red: 0.03, green: 0.04, blue: 0.068))
        }
    }

    private func drawMiniReaderSpider(ctx: inout GraphicsContext, size: CGSize, t: TimeInterval) {
        let cx = size.width * (0.55 + 0.24 * CGFloat(sin(t * 1.4)))
        let cy = min(size.height - 50, max(50, 75 + CGFloat((t * 36).truncatingRemainder(dividingBy: Double(max(80, size.height - 130))))))
        let pos = CGPoint(x: cx, y: cy)
        let neon = Color(red: 1.0, green: 0.18, blue: 0.48)
        let laser = Color(red: 0.98, green: 0.82, blue: 0.18)

        // Reaching highlight laser leg snapping onto left-aligned text lines!
        let reachTarget = CGPoint(x: max(18, cx - 125), y: cy + CGFloat(sin(t * 5.2)) * 14)
        var beam = Path()
        beam.move(to: pos)
        beam.addLine(to: reachTarget)
        ctx.stroke(beam, with: .color(laser.opacity(0.85)), lineWidth: 1.6)
        ctx.fill(
            Path(roundedRect: CGRect(x: reachTarget.x - 4, y: reachTarget.y - 6, width: 68, height: 12), cornerRadius: 2),
            with: .color(laser.opacity(0.26))
        )

        // 8 thin procedural wireframe legs oscillating in stepping gait
        for side in [-1.0, 1.0] as [CGFloat] {
            for idx in 0..<4 {
                let baseAng = (side < 0 ? CGFloat.pi : 0) + (CGFloat(idx) - 1.5) * 0.42 * side
                let stepOsc = CGFloat(sin(t * 9.0 + Double(idx) * 1.5 + (side < 0 ? 0 : 2.1))) * 5.5
                let knee = CGPoint(
                    x: pos.x + cos(baseAng) * 20,
                    y: pos.y + sin(baseAng) * 16 - 5 + stepOsc * 0.4
                )
                let foot = CGPoint(
                    x: pos.x + cos(baseAng) * 38,
                    y: pos.y + sin(baseAng) * 32 + stepOsc
                )
                var leg = Path()
                leg.move(to: pos)
                leg.addLine(to: knee)
                leg.addLine(to: foot)
                ctx.stroke(leg, with: .color(neon.opacity(0.28)), lineWidth: 3.4)
                ctx.stroke(leg, with: .color(neon), lineWidth: 1.25)
                ctx.fill(Path(ellipseIn: CGRect(x: knee.x - 1.8, y: knee.y - 1.8, width: 3.6, height: 3.6)), with: .color(.white))
            }
        }

        // Minimalist central node body
        ctx.fill(Path(ellipseIn: CGRect(x: pos.x - 5.5, y: pos.y - 5.5, width: 11, height: 11)), with: .color(Color.black.opacity(0.85)))
        ctx.stroke(Path(ellipseIn: CGRect(x: pos.x - 5.5, y: pos.y - 5.5, width: 11, height: 11)), with: .color(neon), lineWidth: 1.5)
    }
}
