import AppKit
import SwiftUI

/// Live Reader: the page being read, with the spider going over its words, and below it the pages read before.
struct LiveReaderView: View {
    @ObservedObject var client: CrawlerClient
    @ObservedObject var engine: SpiderEngine
    var targetLang: TargetLang

    @StateObject private var spider = ReaderSpider()
    @State private var shown: LiveReadingSnapshot?
    @State private var shownSince = Date.distantPast
    @State private var seen: Set<String> = []
    @State private var rows: [String: CGRect] = [:]  // where the pages of the list are
    @State private var laidOut = ""  // what the spider is reading now
    @State private var width: CGFloat = 0
    @State private var room: CGFloat = 0
    @State private var panel: CGFloat = 0
    @State private var textHeight: CGFloat = 0

    private var ru: Bool { targetLang == .ru }

    var body: some View {
        VStack(spacing: 0) {
            header
            if let shown {
                Text(shown.title)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 9)
            }
            GeometryReader { geo in
                ZStack(alignment: .topLeading) {
                    VStack(spacing: 0) {
                        Color.clear.frame(height: shown == nil ? 0 : textHeight + 14)
                        below
                    }
                    passage(in: geo.size)
                }
                .coordinateSpace(name: "reader")
                .onPreferenceChange(RowPlaces.self) { rows = $0 }
                .onChange(of: geo.size, initial: true) { _, size in
                    width = size.width - 32
                    room = max(120, size.height * 0.56)
                    panel = size.height
                    layOut()
                }
            }
        }
        .background(Color.black.opacity(0.22))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.8)
        )
        .onAppear { show(client.activeReading) }
        .onChange(of: client.activeReading) { _, snap in
            if snap == nil || !client.isCrawling || snap?.id == client.pickedReading || shown == nil { show(snap) }
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 300_000_000)
                goOn()
            }
        }
    }

    /// When a page is read to the end, the spider goes for the next one by itself.
    private func goOn() {
        guard let shown, !spider.isReading, !spider.isFetching else { return }
        let stay: TimeInterval = shown.id == client.pickedReading ? 20 : 0.6
        guard Date().timeIntervalSince(shownSince) > stay, let next = waiting.first else { return }
        let bring = {
            client.focusReading(on: next)
            show(client.activeReading)
        }
        // The canvas starts 16 to the left of the text and 2 above it
        guard let place = rows[next.id]?.offsetBy(dx: -16, dy: -2), place.minY > textHeight - 10, place.maxY < panel - 4 else { return bring() }
        spider.fetch(place, title: next.translatedTitle, then: bring)
    }

    /// Pages not read here yet. Videos have nothing to read.
    private var waiting: [CrawlResultItem] { client.results.filter { !seen.contains($0.id) && $0.type != .video } }

    private func show(_ snap: LiveReadingSnapshot?) {
        guard snap != shown else { return }
        shown = snap
        shownSince = Date()
        if let snap { seen.insert(snap.id) } else { seen.removeAll() }
        layOut()
    }

    private func layOut() {
        guard let shown, width > 60 else { return }
        let made = ReaderPassage(shown.excerpt, width: width, limit: room, stems: client.queryStems)
        let key = "\(shown.id) \(width) \(made.words.count) \(shown.excerpt.count)"
        guard key != laidOut else { return }  // the panel only grew or shrank: the spider goes on from where it is
        laidOut = key
        spider.read(made)
        textHeight = made.height
    }

    private func passage(in size: CGSize) -> some View {
        // Taller than the text: the legs reach out of it
        TimelineView(.animation(minimumInterval: 1 / 45, paused: !(spider.isReading || spider.isFetching) || shown == nil)) { timeline in
            Canvas { context, _ in
                guard shown != nil else { return }
                if spider.isReading || spider.isFetching { spider.step(now: timeline.date.timeIntervalSinceReferenceDate) }
                context.translateBy(x: 16, y: 2)
                spider.draw(&context, style: engine.style)
            }
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
        .accessibilityElement()
        .accessibilityLabel(shown?.excerpt ?? "")
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(ru ? "Живое чтение" : "Live Reader")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
            if let shown {
                if shown.lang.lowercased() != targetLang.rawValue {  // only when the text is a translation
                    Text("\(shown.lang) → \(targetLang.rawValue.uppercased())")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.white.opacity(0.12))
                        .foregroundStyle(.white.opacity(0.85))
                        .clipShape(Capsule())
                }
                Text(shown.source)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(1)
            }
            Spacer()
            if let address = shown?.url, let url = URL(string: address) {
                Button { NSWorkspace.shared.open(url) } label: {
                    Image(systemName: "arrow.up.right.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(.white.opacity(0.72))
                }
                .buttonStyle(.plain)
                .help(address)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var below: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if shown == nil { welcome }
                let next = waiting
                let read = client.results.filter { seen.contains($0.id) && $0.id != shown?.id }
                let videos = client.results.filter { !seen.contains($0.id) && $0.type == .video }
                list(ru ? "Дальше" : "Next", next)
                answers
                list(ru ? "Прочитано" : "Read", read, isRead: true)
                list(ru ? "Видео" : "Videos", videos)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .overlay(alignment: .top) { if shown != nil { Divider().overlay(Color.white.opacity(0.08)) } }
    }

    @ViewBuilder
    private func list(_ title: String, _ items: [CrawlResultItem], isRead: Bool = false) -> some View {
        if !items.isEmpty {
            Text("\(title): \(items.count)")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.7))
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                ForEach(items) { item in row(item, isRead: isRead) }
            }
        }
    }

    private func row(_ item: CrawlResultItem, isRead: Bool) -> some View {
        Button { client.pickReading(item) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                if isRead {
                    Image(systemName: "checkmark").font(.system(size: 8.5, weight: .bold)).foregroundStyle(engine.colorFor(item.type)).frame(width: 8)
                } else {
                    Circle().fill(engine.colorFor(item.type)).frame(width: 6, height: 6).frame(width: 8)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.translatedTitle)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.9))
                        .lineLimit(1)
                    Text(item.translatedSnippet)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(item.source)
        .background(GeometryReader { geo in
            Color.clear.preference(key: RowPlaces.self, value: isRead ? [:] : [item.id: geo.frame(in: .named("reader"))])
        })
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(ru ? "Готов к охоте" : "Ready to hunt")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white.opacity(0.8))
            Text(ru
                 ? "Введи запрос сверху. Здесь паук будет читать найденные страницы, слово за словом."
                 : "Enter a query above. Here the spider reads the found pages, word by word.")
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.65))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 4)
    }

    @ViewBuilder
    private var answers: some View {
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
}

private struct RowPlaces: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) { value.merge(nextValue()) { $1 } }
}
