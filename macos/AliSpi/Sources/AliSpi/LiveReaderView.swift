import AppKit
import SwiftUI

/// Live Reader pane with a small spider going over the extracted text.
struct LiveReaderView: View {
    @ObservedObject var client: CrawlerClient
    var targetLang: TargetLang

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 8) {
                Text(targetLang == .ru ? "Живое чтение" : "Live Reader")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))

                if let snap = client.activeReading {
                    Text("\(snap.lang) → \(targetLang.rawValue.uppercased())")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.white.opacity(0.12))
                        .foregroundStyle(.white.opacity(0.85))
                        .clipShape(Capsule())

                    Text(snap.source)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.72))
                        .lineLimit(1)
                }
                Spacer()
                if let urlStr = client.activeReading?.url, let url = URL(string: urlStr) {
                    Button {
                        NSWorkspace.shared.open(url)
                    } label: {
                        Image(systemName: "arrow.up.right.circle.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(.white.opacity(0.72))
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
                                .font(.system(size: 14.5, weight: .semibold))
                                .foregroundStyle(.white)

                            if !snap.highlights.isEmpty {
                                VStack(alignment: .leading, spacing: 6) {
                                    ForEach(Array(snap.highlights.enumerated()), id: \.offset) { _, clause in
                                        let accent = Color(red: 1.0, green: 0.78, blue: 0.16)
                                        Text(clause)
                                            .font(.system(size: 13))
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
                                    .font(.system(size: 13))
                                    .foregroundStyle(.white.opacity(0.75))
                            }
                        } else {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(targetLang == .ru ? "Готов к охоте" : "Ready to hunt")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.8))
                                Text(targetLang == .ru
                                     ? "Введи любой запрос сверху — паук-хищник найдёт материалы, подсветит главное прямо здесь и сложит результаты + MP4 видео в папку на Рабочем столе."
                                     : "Enter any query above — the predator spider will hunt for sources, highlight key insights here, and save results + MP4 videos to your Desktop.")
                                    .font(.system(size: 13))
                                    .foregroundStyle(.white.opacity(0.65))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.top, 8)
                        }

                        if !client.summary.isEmpty {
                            VStack(alignment: .leading, spacing: 5) {
                                Label(targetLang == .ru ? "Сводка" : "Summary", systemImage: "sparkles")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(Color(red: 0.19, green: 0.82, blue: 0.45))
                                Text(client.summary)
                                    .font(.system(size: 13))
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
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(Color(red: 1.0, green: 0.78, blue: 0.16))
                                Text(ans.answer)
                                    .font(.system(size: 13))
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
                                                        .font(.system(size: 11, weight: .medium))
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

                // A small spider goes over the lines while the search runs
                if client.isCrawling {
                    TimelineView(.animation) { timeline in
                        let t = timeline.date.timeIntervalSinceReferenceDate
                        Canvas { ctx, size in
                            drawSpider(ctx: &ctx, size: size, t: t)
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

    private func drawSpider(ctx: inout GraphicsContext, size: CGSize, t: TimeInterval) {
        let style = SpiderStyle.saved
        let sc: CGFloat = 0.62
        let pos = CGPoint(
            x: size.width * (0.58 + 0.20 * CGFloat(sin(t * 1.5))),
            y: min(size.height - 46, max(46, 68 + CGFloat((t * 42).truncatingRemainder(dividingBy: Double(max(80, size.height - 120))))))
        )
        let word = CGRect(x: max(18, pos.x - 124), y: pos.y + CGFloat(sin(t * 5.6)) * 12 - 6, width: 72, height: 12)
        var thread = Path()
        thread.move(to: pos)
        thread.addLine(to: CGPoint(x: word.midX, y: word.midY))
        ctx.stroke(thread, with: .color(style.accent.opacity(0.7)), lineWidth: 0.9)
        ctx.stroke(Path(roundedRect: word, cornerRadius: 3), with: .color(style.accent.opacity(0.8)), lineWidth: 1)

        let feet = SpiderFigure.bones.map { bone in
            let phase = t * 10.5 + Double(bone.group) * .pi
            let rest = PredSpiderRig.l2w(pos, .pi / 2, (bone.restFwd + CGFloat(sin(phase)) * 9) * sc, bone.restSide * sc)
            return SpiderFigure.Foot(bone: bone, pos: rest, lift: CGFloat(max(0, cos(phase))))
        }
        SpiderFigure.draw(context: &ctx, pos: pos, heading: .pi / 2, scale: sc, feet: feet, sec: t, look: .init(style: style, surface: .dark))
    }
}
