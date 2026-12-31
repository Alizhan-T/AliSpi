import AppKit
import SwiftUI
import WebKit

// MARK: - Live Hunt Split View (Left Collected Vault | Right Real WKWebView + Predatory Spider)

struct LiveHuntSplitView: View {
    @ObservedObject var client: CrawlerClient
    @ObservedObject var engine: SpiderEngine
    var targetLang: TargetLang
    var onQuickQuery: (String) -> Void

    @StateObject private var webController = LiveWebBrowserController()
    @StateObject private var sim = PredatoryHuntSimulation()

    @State private var activeFilter: SourceType? = nil
    @State private var activeTabId: String? = nil
    @State private var duoMode: Bool = false
    @State private var copiedId: String? = nil
    @State private var seamPulsing: Bool = false
    @State private var queuedResultIds: Set<String> = []
    @State private var autoRotateTask: Task<Void, Never>? = nil

    private var ru: Bool { targetLang == .ru }
    private static let bannerHeight: CGFloat = 28
    private var siteCount: Int { Set(client.discoveredTabs.map(\.source)).count }

    private var filteredResults: [CrawlResultItem] {
        guard let f = activeFilter else { return client.results }
        return client.results.filter { $0.type == f }
    }

    /// In the order of discovery, so tabs keep their places while results arrive.
    private var browserTabs: [HuntBrowserTab] {
        let byId = Dictionary(client.results.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let byURL = Dictionary(client.results.map { ($0.url, $0) }, uniquingKeysWith: { first, _ in first })
        return client.discoveredTabs.prefix(24).map { node in
            let result = byId[node.id] ?? byURL[node.url]
            return HuntBrowserTab(
                id: node.id,
                type: node.type,
                source: node.source,
                url: node.url,
                title: result?.translatedTitle ?? node.title,
                originalText: result.map { "\($0.originalTitle) \($0.originalSnippet)" } ?? node.title,
                lang: node.lang,
                captured: result != nil,
                result: result
            )
        }
    }

    /// Pages worth walking over. Video pages have nothing to read, and opening them unasked only wears out YouTube's patience.
    private var readableTabs: [HuntBrowserTab] {
        let pages = browserTabs.filter { $0.type != .video }
        return pages.isEmpty ? browserTabs : pages
    }

    var body: some View {
        GeometryReader { geo in
            let totalW = geo.size.width
            let totalH = geo.size.height
            let vaultW = max(310, min(430, totalW * 0.37))
            let seamX = vaultW
            let browserOriginX = vaultW + 2
            let browserW = max(320, totalW - browserOriginX)
            // Tab bar (34) + address bar (38) and, for a saved copy, the banner above the page
            let chromeH: CGFloat = 72 + (webController.showsOfflineCopy ? Self.bannerHeight : 0)
            let viewportRect = CGRect(x: browserOriginX, y: chromeH, width: browserW, height: max(120, totalH - chromeH))

            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) {
                    leftVaultPane
                        .frame(width: vaultW)
                        .frame(maxHeight: .infinity)

                    // Center glass divider that pulses subtly when a card crosses it
                    Rectangle()
                        .fill(seamPulsing ? Color.white.opacity(0.52) : Color.white.opacity(0.11))
                        .frame(width: 2)
                        .animation(.easeOut(duration: 0.2), value: seamPulsing)

                    rightBrowserPane
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.9)
                )

                // Crisp native SwiftUI floating card whipped across the glass seam on silk
                if let card = sim.flyingCard {
                    flyingCardView(card)
                        .position(x: card.pos.x, y: card.pos.y)
                        .rotationEffect(.degrees(card.rotationDeg))
                        .scaleEffect(card.scale)
                        .opacity(card.opacity)
                        .allowsHitTesting(false)
                }

                // The spider and its thread
                TimelineView(.animation(paused: !sim.needsAnimation)) { timeline in
                    Canvas { context, size in
                        let now = timeline.date.timeIntervalSinceReferenceDate
                        sim.step(
                            now: now,
                            viewportRect: viewportRect,
                            vaultDropPoint: CGPoint(x: vaultW * 0.5, y: 112),
                            seamX: seamX,
                            isCrawling: client.isCrawling,
                            duoMode: duoMode || engine.swarmMode,
                            speedMultiplier: engine.speedMultiplier,
                            onNeedHighlight: { progress, seal in
                                webController.updateHighlight(progress: progress, seal: seal)
                            },
                            onRequestNextTargetBox: { aimAtNextBlock() },
                            onSeamPulse: { pulsing in
                                if seamPulsing != pulsing { seamPulsing = pulsing }
                            }
                        )
                        sim.draw(
                            context: &context,
                            viewportRect: viewportRect,
                            pageIsLight: webController.pageIsLight,
                            duoMode: duoMode || engine.swarmMode,
                            style: engine.style
                        )
                    }
                }
                .allowsHitTesting(false)
            }
        }
        .onAppear {
            queuedResultIds = Set(client.results.map(\.id))  // already collected: do not throw them again
            webController.ageGateScript = { UserDefaults.standard.bool(forKey: "allowAdult") ? client.ageGateScript : "" }
            webController.onPageReady = {
                guard sim.needsAnimation else { return }  // a page the user opened is left as it is
                webController.leaveHumanCheck { aimAtNextBlock() }
            }
            if client.isCrawling {
                sim.startHuntSession()
                startAutoTabWatcher()
            }
            if let first = readableTabs.first {
                openTab(first, triggerSpiderEntry: client.isCrawling)
            }
        }
        .onDisappear {
            autoRotateTask?.cancel()
            engine.leaveWindowStage("hunt")
            webController.onPageReady = nil
            webController.ageGateScript = nil
        }
        .onChange(of: sim.needsAnimation, initial: true) { _, hunting in
            if hunting { engine.windowStage = "hunt" } else { engine.leaveWindowStage("hunt") }
        }
        .onChange(of: client.isCrawling) { _, crawling in
            if crawling {
                queuedResultIds.removeAll()
                webController.resetFinds()
                sim.startHuntSession()
                startAutoTabWatcher()
            } else {
                sim.finishCrawlWhenQueueDrains()
            }
        }
        .onChange(of: client.discoveredTabs.count) { _, count in
            if count == 0 && client.results.isEmpty && !client.isCrawling {
                activeTabId = nil
                queuedResultIds.removeAll()
                webController.reset()
                sim.resetIdle()
                return
            }
            guard activeTabId == nil || (client.isCrawling && webController.currentURLString.isEmpty),
                  let first = readableTabs.first else { return }
            openTab(first, triggerSpiderEntry: true)
        }
        .onChange(of: client.results.count) { _, _ in
            handleIncomingResults()
        }
        .onChange(of: client.activeReading?.id) { _, _ in
            guard let snap = client.activeReading,
                  let urlStr = snap.url, !urlStr.isEmpty else { return }
            if let match = browserTabs.first(where: { $0.url == urlStr || $0.id == snap.id }) {
                if !client.isCrawling || activeTabId == nil {
                    openTab(match, triggerSpiderEntry: client.isCrawling)
                }
            }
        }
    }

    // MARK: - Left Pane: Collected Vault

    private var leftVaultPane: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(ru ? "Собранные материалы" : "Collected Sources")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.94))
                    Spacer()
                    Text(ru
                         ? "вырезок: \(client.results.count) · сайтов: \(siteCount)"
                         : "clips: \(client.results.count) · sites: \(siteCount)")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.48))
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        vaultFilterChip(label: ru ? "Все" : "All", type: nil)
                        vaultFilterChip(label: ru ? "Видео" : "Video", type: .video)
                        vaultFilterChip(label: "GitHub", type: .github)
                        vaultFilterChip(label: ru ? "Статьи" : "Articles", type: .article)
                        vaultFilterChip(label: ru ? "Научка" : "Papers", type: .paper)
                        vaultFilterChip(label: ru ? "Форумы" : "Forums", type: .forum)
                    }
                }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 10)
            .background(Color(red: 0.095, green: 0.105, blue: 0.135))

            Divider().overlay(Color.white.opacity(0.08))

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if let ans = client.lastAskAnswer {
                        askAnswerCard(ans)
                    }

                    if !client.summary.isEmpty {
                        summaryCard
                    }

                    if filteredResults.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: client.isCrawling ? "safari" : "sparkle.magnifyingglass")
                                .font(.system(size: 22))
                                .foregroundStyle(.white.opacity(0.32))
                            Text(client.isCrawling
                                 ? (ru ? "Паук зашёл на сайт справа, отмечает нужное и переносит вырезки сюда…" : "The spider is roaming the live site on the right and slinging clips here…")
                                 : (ru ? "Введи запрос сверху — справа откроются реальные сайты, паук выделит главное и сложит сюда." : "Enter a query above — real sites open on the right while the spider extracts clips here."))
                                .font(.system(size: 12))
                                .foregroundStyle(.white.opacity(0.50))
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 18)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 70)
                    } else {
                        ForEach(filteredResults) { item in
                            vaultCard(item)
                        }
                    }
                }
                .padding(11)
            }
        }
        .background(Color(red: 0.085, green: 0.095, blue: 0.125))
    }

    private func vaultFilterChip(label: String, type: SourceType?) -> some View {
        let on = activeFilter == type
        return Button {
            activeFilter = type
        } label: {
            Text(label)
                .font(.system(size: 11, weight: on ? .semibold : .medium))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(on ? Color.white.opacity(0.16) : Color.white.opacity(0.05))
                .foregroundStyle(on ? .white : .white.opacity(0.68))
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func vaultCard(_ item: CrawlResultItem) -> some View {
        let isFocused = activeTabId == item.id || webController.currentURLString == item.url
        let accent = engine.colorFor(item.type)
        let snippet = item.highlights?.first?.isEmpty == false
            ? (item.highlights?.first ?? item.translatedSnippet)
            : item.translatedSnippet

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(shortBadge(for: item.source))
                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white)
                    .frame(width: 17, height: 17)
                    .background(accent.opacity(0.85))
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))

                Text(item.source)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(1)

                Spacer()

                Text(item.type == .video
                     ? (item.extra?.duration ?? "MP4")
                     : item.type.label(lang: targetLang))
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(item.type == .video ? Color(red: 0.35, green: 0.88, blue: 0.52) : .white.opacity(0.55))

                Button {
                    if let u = URL(string: item.url) { NSWorkspace.shared.open(u) }
                } label: {
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.55))
                }
                .buttonStyle(.plain)
                .help(item.url)
            }

            Text(item.translatedTitle)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.95))
                .lineLimit(2)

            if let code = item.extra?.code, !code.isEmpty {
                HStack(spacing: 6) {
                    Text(code)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(Color(red: 0.84, green: 0.88, blue: 0.96))
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(code, forType: .string)
                        copiedId = item.id
                    } label: {
                        Image(systemName: copiedId == item.id ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.white.opacity(0.65))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color.black.opacity(0.35))
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            } else if !snippet.isEmpty {
                Text(snippet)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.70))
                    .lineLimit(2)
                    .padding(.leading, 8)
                    .overlay(
                        Rectangle()
                            .fill(Color.white.opacity(0.20))
                            .frame(width: 2),
                        alignment: .leading
                    )
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isFocused ? Color(red: 0.16, green: 0.18, blue: 0.24) : Color(red: 0.125, green: 0.138, blue: 0.180))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isFocused ? Color.white.opacity(0.24) : Color.white.opacity(0.09), lineWidth: 0.85)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            autoRotateTask?.cancel()  // the user is reading this page now
            openResultInRightBrowser(item)
        }
    }

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(ru ? "Сводка" : "Summary", systemImage: "sparkles")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Color(red: 0.24, green: 0.84, blue: 0.48))
            Text(client.summary)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.86))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.055))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func askAnswerCard(_ ans: AskAnswerPayload) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(ans.question)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Color(red: 1.0, green: 0.78, blue: 0.18))
            Text(ans.answer)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.92))
                .fixedSize(horizontal: false, vertical: true)
            if !ans.citations.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(ans.citations.prefix(4)) { cit in
                            Button {
                                webController.load(urlString: cit.url, fallbackTitle: cit.title, fallbackHighlights: [], fallbackSnippet: "")
                            } label: {
                                Text("[\(cit.index)] \(cit.source)")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(Color.white.opacity(0.08))
                                    .foregroundStyle(Color(red: 0.30, green: 0.80, blue: 1.0))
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

    // MARK: - Right Pane: Real Embedded WKWebView Browser

    private var rightBrowserPane: some View {
        VStack(spacing: 0) {
            // Safari-style tab strip (height: 34)
            HStack(spacing: 4) {
                if browserTabs.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "globe")
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.45))
                        Text(ru ? "Живой браузер AliSpi" : "AliSpi Live Browser")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.75))
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(Color(red: 0.15, green: 0.165, blue: 0.21))
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 8, topTrailingRadius: 8))
                    Spacer()
                } else {
                    ScrollViewReader { strip in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            ForEach(browserTabs) { tab in
                                let active = activeTabId == tab.id || (activeTabId == nil && tab.id == browserTabs.first?.id)
                                Button {
                                    autoRotateTask?.cancel()  // the user is reading this page now
                                    openTab(tab, triggerSpiderEntry: client.isCrawling)
                                } label: {
                                    HStack(spacing: 6) {
                                        Text(shortBadge(for: tab.source))
                                            .font(.system(size: 8, weight: .bold, design: .monospaced))
                                            .foregroundStyle(.white)
                                            .frame(width: 15, height: 15)
                                            .background(engine.colorFor(tab.type).opacity(0.85))
                                            .clipShape(RoundedRectangle(cornerRadius: 3.5, style: .continuous))

                                        Text(tab.source)
                                            .font(.system(size: 11.5, weight: active ? .semibold : .regular))
                                            .foregroundStyle(active ? .white : .white.opacity(0.58))
                                            .lineLimit(1)

                                        if webController.failedURLs.contains(tab.url) {
                                            Image(systemName: "wifi.slash")
                                                .font(.system(size: 9, weight: .bold))
                                                .foregroundStyle(.orange)
                                                .help(ru ? "Сайт не открылся" : "The site did not open")
                                        } else if tab.captured {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 9, weight: .bold))
                                                .foregroundStyle(Color(red: 0.32, green: 0.85, blue: 0.48))
                                        }
                                    }
                                    .padding(.horizontal, 10)
                                    .frame(height: 28)
                                    .background(active ? Color(red: 0.15, green: 0.165, blue: 0.21) : Color.clear)
                                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 8, topTrailingRadius: 8))
                                }
                                .buttonStyle(.plain)
                                .id(tab.id)
                            }
                        }
                    }
                    .onChange(of: activeTabId) { _, id in
                        withAnimation(.easeOut(duration: 0.25)) { strip.scrollTo(id, anchor: .center) }
                    }
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 6)
            .frame(height: 34)
            .background(Color(red: 0.105, green: 0.118, blue: 0.155))

            // Authentic Safari Address Bar + Live Spider Telemetry + 1/2 Spider Toggle (height: 38)
            ZStack(alignment: .bottomLeading) {
                HStack(spacing: 8) {
                    HStack(spacing: 4) {
                        Button { webController.goBack() } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(webController.canGoBack ? .white.opacity(0.85) : .white.opacity(0.28))
                                .frame(width: 22, height: 22)
                        }
                        .buttonStyle(.plain)
                        .disabled(!webController.canGoBack)

                        Button { webController.goForward() } label: {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(webController.canGoForward ? .white.opacity(0.85) : .white.opacity(0.28))
                                .frame(width: 22, height: 22)
                        }
                        .buttonStyle(.plain)
                        .disabled(!webController.canGoForward)

                        Button { webController.reload() } label: {
                            Image(systemName: webController.isLoading ? "xmark" : "arrow.clockwise")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.68))
                                .frame(width: 22, height: 22)
                        }
                        .buttonStyle(.plain)
                    }

                    // URL pill
                    HStack(spacing: 6) {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.white.opacity(0.45))
                        Text(displayURL(webController.currentURLString))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.88))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 4)
                        if let url = URL(string: webController.currentURLString), !webController.currentURLString.isEmpty {
                            Button {
                                NSWorkspace.shared.open(url)
                            } label: {
                                Image(systemName: "arrow.up.right.square")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.white.opacity(0.55))
                            }
                            .buttonStyle(.plain)
                            .help(ru ? "Открыть в системном браузере" : "Open in default browser")
                        }
                    }
                    .padding(.horizontal, 9)
                    .frame(height: 24)
                    .background(Color.black.opacity(0.32))
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.7)
                    )

                    // Compact 1 Spider / Duo ×2 toggle
                    Button {
                        duoMode.toggle()
                    } label: {
                        Text(duoMode || engine.swarmMode ? (ru ? "Дуэт ×2" : "Duo ×2") : (ru ? "1 паук" : "1 spider"))
                            .font(.system(size: 10.5, weight: .medium))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.white.opacity(0.08))
                            .foregroundStyle(.white.opacity(0.82))
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help(ru ? "Переключить 1 паука или дуэт" : "Toggle 1 spider or duo")
                }
                .padding(.horizontal, 10)
                .frame(height: 38)
                .background(Color(red: 0.15, green: 0.165, blue: 0.21))

                // Safari blue loading hairline
                if webController.isLoading && webController.estimatedProgress < 0.99 {
                    GeometryReader { barGeo in
                        Rectangle()
                            .fill(Color(red: 0.28, green: 0.56, blue: 1.0))
                            .frame(width: barGeo.size.width * webController.estimatedProgress, height: 2)
                            .animation(.easeOut(duration: 0.2), value: webController.estimatedProgress)
                    }
                    .frame(height: 2)
                }
            }

            // Live WKWebView surface (or sleek native welcome page before the first crawl)
            ZStack {
                if webController.currentURLString.isEmpty && browserTabs.isEmpty {
                    browserEmptyLanding
                } else {
                    VStack(spacing: 0) {
                        if webController.showsOfflineCopy { offlineBanner }
                        LiveWebViewRepresentable(controller: webController)
                            .overlay { findMarks }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.white)
        }
    }

    private var offlineBanner: some View {
        HStack(spacing: 7) {
            Image(systemName: "wifi.slash")
            Text(ru ? "Сайт не открылся. Показан текст, который сохранил AliSpi." : "The site did not open. This is the text AliSpi saved.")
            Spacer()
        }
        .font(.system(size: 11.5, weight: .medium))
        .foregroundStyle(Color(red: 0.42, green: 0.24, blue: 0.0))
        .lineLimit(1)
        .padding(.horizontal, 14)
        .frame(height: Self.bannerHeight)
        .background(Color(red: 1.0, green: 0.90, blue: 0.70))
    }

    /// Ticks beside the scroll bar and a counter, so it is clear how much was found and where.
    private var findMarks: some View {
        GeometryReader { geo in
            ForEach(Array(webController.marks.enumerated()), id: \.offset) { _, place in
                Capsule()
                    .fill(Color(red: 0.16, green: 0.72, blue: 0.38))
                    .frame(width: 13, height: 3.5)
                    .position(x: geo.size.width - 9, y: max(4, min(geo.size.height - 4, place * geo.size.height)))
            }
            if webController.findsInTotal > 0 {
                Text(ru
                     ? "Отмечено здесь: \(webController.findsHere) · всего: \(webController.findsInTotal)"
                     : "Marked here: \(webController.findsHere) · in total: \(webController.findsInTotal)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(Color.black.opacity(0.74))
                    .clipShape(Capsule())
                    .position(x: geo.size.width / 2, y: geo.size.height - 20)
            }
        }
        .allowsHitTesting(false)
    }

    private var browserEmptyLanding: some View {
        VStack(spacing: 14) {
            Image(systemName: "safari")
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(Color(red: 0.20, green: 0.24, blue: 0.32))

            Text(ru ? "Здесь будут открываться реальные сайты" : "Real websites open live right here")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color(red: 0.10, green: 0.12, blue: 0.16))

            Text(ru
                 ? "Запусти поиск сверху — паук спустится прямо внутрь найденных страниц, выделит ключевые фрагменты и перебросит вырезки в левую ленту."
                 : "Run a search above — the spider will descend directly inside found webpages, highlight key sections, and sling clips into the left vault.")
                .font(.system(size: 12.5))
                .foregroundStyle(Color(red: 0.36, green: 0.40, blue: 0.48))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)

            HStack(spacing: 8) {
                quickLaunchPill("Swift Metal", "Swift Metal particle compute shader tutorial")
                quickLaunchPill(ru ? "Крипта прогноз" : "Crypto outlook", ru ? "крипта прогноз" : "crypto market forecast")
                quickLaunchPill(ru ? "Фотосинтез" : "Photosynthesis", ru ? "статьи про фотосинтез" : "photosynthesis research articles")
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0.97, green: 0.975, blue: 0.985))
    }

    private func quickLaunchPill(_ label: String, _ queryText: String) -> some View {
        Button {
            onQuickQuery(queryText)
        } label: {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.white)
                .foregroundStyle(Color(red: 0.12, green: 0.15, blue: 0.22))
                .clipShape(Capsule())
                .overlay(Capsule().strokeBorder(Color.black.opacity(0.12), lineWidth: 0.8))
                .shadow(color: .black.opacity(0.05), radius: 3, y: 1)
        }
        .buttonStyle(.plain)
    }

    private func flyingCardView(_ card: FlyingHuntCard) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(card.sourceLabel)
                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                .foregroundStyle(Color(red: 0.36, green: 0.40, blue: 0.47))
                .lineLimit(1)
            Text(card.title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color(red: 0.08, green: 0.10, blue: 0.14))
                .lineLimit(1)
            if !card.excerpt.isEmpty {
                Text(card.excerpt)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color(red: 0.28, green: 0.32, blue: 0.39))
                    .lineLimit(2)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(width: 264, alignment: .leading)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            HStack {
                Rectangle()
                    .fill(Color(red: 0.85, green: 0.18, blue: 0.29))
                    .frame(width: 3)
                Spacer()
            }
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.black.opacity(0.16), lineWidth: 0.8)
        )
        .shadow(color: .black.opacity(0.38), radius: 18, y: 10)
    }

    // MARK: - Actions & Result Sync

    private func openTab(_ tab: HuntBrowserTab, triggerSpiderEntry: Bool) {
        activeTabId = tab.id
        webController.focusText = tab.originalText
        let highlights = tab.result?.highlights ?? []
        let snippet = tab.result?.translatedSnippet ?? ""
        webController.load(
            urlString: tab.url,
            fallbackTitle: tab.title,
            fallbackHighlights: highlights,
            fallbackSnippet: snippet,
            fallbackCode: tab.result?.extra?.code
        )
        if triggerSpiderEntry {
            sim.enterNewPage()
        }
    }

    private func openResultInRightBrowser(_ item: CrawlResultItem) {
        activeTabId = browserTabs.first { $0.id == item.id || $0.url == item.url }?.id ?? item.id
        client.focusReading(on: item)
        webController.focusText = "\(item.originalTitle) \(item.originalSnippet)"
        webController.load(
            urlString: item.url,
            fallbackTitle: item.translatedTitle,
            fallbackHighlights: item.highlights ?? [],
            fallbackSnippet: item.translatedSnippet,
            fallbackCode: item.extra?.code
        )
    }

    private func handleIncomingResults() {
        for item in client.results {
            guard queuedResultIds.insert(item.id).inserted else { continue }
            if activeTabId == nil, item.type != .video {
                openResultInRightBrowser(item)
            }
            let snippet = item.highlights?.first?.isEmpty == false
                ? (item.highlights?.first ?? item.translatedSnippet)
                : item.translatedSnippet
            sim.enqueueCardThrow(
                sourceLabel: "\(item.source) · \(item.type.label(lang: targetLang))",
                title: item.translatedTitle,
                excerpt: snippet
            )
        }
    }

    private func aimAtNextBlock() {
        webController.queryStems = Self.stems(of: Array(client.expandedQueries.values) + [client.currentQuery])
        webController.onWords = { sim.setWords($0) }
        webController.measureAndSelectNextBlock { rect in
            sim.setTargetBlock(rect)
            webController.measureWords()
        }
    }

    /// Beginnings of the query's words, so that other forms of a word count too.
    private static func stems(of queries: [String]) -> [String] {
        let common: Set<String> = ["что", "как", "это", "про", "для", "или", "где", "статьи", "видео", "найди", "what", "how", "the", "and", "for", "with", "about", "from", "video", "articles", "github"]
        let words = queries.flatMap { $0.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init) }.filter { $0.count > 2 && !common.contains($0) }
        return Array(Set(words.map { $0.count > 6 ? String($0.dropLast(3)) : $0.count > 4 ? String($0.dropLast(1)) : $0 }))
    }

    private func startAutoTabWatcher() {
        autoRotateTask?.cancel()
        autoRotateTask = Task { @MainActor in
            var idx = 0
            while !Task.isCancelled && (client.isCrawling || sim.needsAnimation) {  // until the last find is thrown
                try? await Task.sleep(nanoseconds: 5_600_000_000)
                guard !Task.isCancelled, client.isCrawling || sim.needsAnimation else { break }
                let tabs = readableTabs
                guard !tabs.isEmpty else { continue }
                idx = (idx + 1) % tabs.count
                guard tabs[idx].id != activeTabId else { continue }
                openTab(tabs[idx], triggerSpiderEntry: true)
            }
        }
    }

    private func shortBadge(for source: String) -> String {
        let cleaned = source.replacingOccurrences(of: "www.", with: "")
        let letters = cleaned.prefix(2).uppercased()
        return letters.isEmpty ? "WB" : letters
    }

    private func displayURL(_ raw: String) -> String {
        guard !raw.isEmpty else { return ru ? "about:alispi" : "about:alispi" }
        return raw.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: "")
    }
}

private struct HuntBrowserTab: Identifiable, Equatable {
    let id: String
    let type: SourceType
    let source: String
    let url: String
    let title: String
    let originalText: String
    let lang: String
    let captured: Bool
    let result: CrawlResultItem?
}

// MARK: - Live WKWebView Controller (Real Websites + Live DOM Highlighting + Fallback Reader)

@MainActor
private final class LiveWebBrowserController: NSObject, ObservableObject, WKNavigationDelegate {
    @Published var currentURLString: String = ""
    @Published var isLoading: Bool = false
    @Published var estimatedProgress: Double = 0
    @Published var canGoBack: Bool = false
    @Published var canGoForward: Bool = false
    @Published var pageIsLight: Bool = true
    @Published var showsOfflineCopy: Bool = false
    @Published var failedURLs: Set<String> = []
    @Published var marks: [CGFloat] = [] {  // where the marked passages are on the page, from 0 to 1
        didSet { if marks.isEmpty { isMarking = false } }
    }
    @Published private var isMarking = false  // a passage is being marked right now: it counts as well
    @Published private var findsByPage: [String: Int] = [:]  // a page opened again is not counted twice

    var findsHere: Int { marks.count + (isMarking ? 1 : 0) }
    var findsInTotal: Int {
        let known = findsByPage[currentURLString] ?? 0
        return findsByPage.values.reduce(0, +) - known + max(known, findsHere)
    }
    func resetFinds() {
        marks = []
        findsByPage = [:]
    }

    private var requestedURL: String = ""

    let webView: WKWebView

    private var fallbackTitle: String = ""
    private var fallbackHighlights: [String] = []
    private var fallbackSnippet: String = ""
    private var fallbackCode: String? = nil
    private var progressObs: NSKeyValueObservation?
    private var loadingObs: NSKeyValueObservation?
    private var blockIndex: Int = 0
    var focusText: String = ""  // what was found on this page, in its own language
    var onPageReady: (() -> Void)?
    var queryStems: [String] = []
    var onWords: (([Foothold]) -> Void)?  // words around the passage being read, for the spider to stand on
    private var wordsScroll: Double = 0
    private var isHumanCheck = false  // nothing on this page is marked or counted
    private var checkSince: [String: Date] = [:]  // such pages reload themselves, the wait must not start over
    var ageGateScript: (() -> String)?  // empty unless the user has confirmed being an adult
    private var ageAnswers: [String: Int] = [:]

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()  // like a private window: no cookies or history are kept
        config.mediaTypesRequiringUserActionForPlayback = .all
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        let wv = WKWebView(frame: .zero, configuration: config)
        wv.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.6 Safari/605.1.15"
        self.webView = wv
        super.init()
        wv.navigationDelegate = self

        progressObs = wv.observe(\.estimatedProgress, options: [.new]) { [weak self] view, _ in
            Task { @MainActor in self?.estimatedProgress = view.estimatedProgress }
        }
        loadingObs = wv.observe(\.isLoading, options: [.new]) { [weak self] view, _ in
            Task { @MainActor in
                self?.isLoading = view.isLoading
                self?.canGoBack = view.canGoBack
                self?.canGoForward = view.canGoForward
            }
        }
    }

    func load(
        urlString: String,
        fallbackTitle: String,
        fallbackHighlights: [String],
        fallbackSnippet: String,
        fallbackCode: String? = nil
    ) {
        self.fallbackTitle = fallbackTitle
        self.fallbackHighlights = fallbackHighlights
        self.fallbackSnippet = fallbackSnippet
        self.fallbackCode = fallbackCode
        self.blockIndex = 0

        guard urlString != currentURLString else { return }
        currentURLString = urlString
        requestedURL = urlString
        showsOfflineCopy = false
        marks = []
        guard let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            renderCleanPaperFallback()
            return
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 12
        webView.load(req)
    }

    func goBack() { webView.goBack() }
    func goForward() { webView.goForward() }
    func reload() {
        if isLoading {
            webView.stopLoading()
        } else if webView.url?.scheme?.hasPrefix("http") == true {
            webView.reload()
        } else if let url = URL(string: currentURLString) {
            webView.load(URLRequest(url: url))  // the offline copy is on screen: try the real page again
        }
    }
    func reset() {
        webView.stopLoading()
        currentURLString = ""
        isLoading = false
        estimatedProgress = 0
        pageIsLight = true
        blockIndex = 0
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        if let actual = webView.url?.absoluteString, actual != "about:blank" {
            currentURLString = actual
            showsOfflineCopy = false
            failedURLs.remove(requestedURL)
            marks = []
        }
        detectSurfaceLuminance()
        injectHighlightStyles()
        blockIndex = 0
        onPageReady?()
        answerAgeQuestion()
    }

    /// Some pages show the question at once, others a moment later. Two answers per site at most, so a stubborn page cannot loop.
    private func answerAgeQuestion() {
        guard let script = ageGateScript?(), !script.isEmpty, let page = webView.url, let host = page.host,
              ageAnswers[host, default: 0] < 2 else { return }
        Task { @MainActor in
            for delay in [0.2, 1.3, 2.0] {
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                guard webView.url == page else { return }
                if let answer = try? await webView.evaluateJavaScript(script), answer is String {
                    ageAnswers[host, default: 0] += 1
                    try? await Task.sleep(nanoseconds: 700_000_000)
                    if webView.url == page { onPageReady?() }  // the text is visible now: aim again
                    return
                }
            }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handleLoadFailure(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handleLoadFailure(error)
    }

    private func handleLoadFailure(_ error: Error) {
        let nsErr = error as NSError
        if nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled { return }
        failedURLs.insert(requestedURL)
        renderCleanPaperFallback()
    }

    private func renderCleanPaperFallback() {
        showsOfflineCopy = true
        marks = []
        pageIsLight = true
        let safeTitle = htmlEscape(fallbackTitle.isEmpty ? currentURLString : fallbackTitle)
        let safeUrl = htmlEscape(currentURLString)
        let safeSnippet = htmlEscape(fallbackSnippet)
        let hlHTML = fallbackHighlights.map { "<p class=\"hl-target\">\(htmlEscape($0))</p>" }.joined()
        let codeHTML = fallbackCode.map { "<pre class=\"hl-target\"><code>\(htmlEscape($0))</code></pre>" } ?? ""
        let html = """
        <!doctype html>
        <html><head><meta charset="utf-8"><style>
          body { margin:0; padding:24px 30px 60px; background:#ffffff; color:#181b22;
                 font-family:-apple-system,BlinkMacSystemFont,'SF Pro Text',sans-serif; line-height:1.68; }
          .host { font: 12px ui-monospace, Menlo, monospace; color:#5b6270; border-bottom:1px solid #e4e7ee; padding-bottom:8px; margin-bottom:16px; }
          h1 { font-size:21px; line-height:1.3; margin:0 0 14px; color:#101218; }
          p { font-size:14.5px; margin:0 0 13px; padding:6px 8px; border-radius:6px; color:#222630; }
          pre { background:#f6f8fa; border:1px solid #d8dee4; border-radius:6px; padding:12px 14px; font:12px ui-monospace,Menlo,monospace; overflow-x:auto; }
        </style></head><body>
          <div class="host">\(safeUrl)</div>
          <h1>\(safeTitle)</h1>
          \(hlHTML.isEmpty ? "<p class=\"hl-target\">\(safeSnippet)</p>" : hlHTML)
          \(codeHTML)
        </body></html>
        """
        webView.loadHTMLString(html, baseURL: nil)
    }

    private func htmlEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
         .replacingOccurrences(of: "<", with: "&lt;")
         .replacingOccurrences(of: ">", with: "&gt;")
    }

    private func detectSurfaceLuminance() {
        let js = """
        (() => {
          const bg = getComputedStyle(document.body).backgroundColor || '';
          const m = bg.match(/rgba?\\((\\d+),\\s*(\\d+),\\s*(\\d+)(?:,\\s*([\\d.]+))?\\)/);
          if (!m) return 1;
          const a = m[4] !== undefined ? parseFloat(m[4]) : 1;
          if (a < 0.1) return 1;
          const lum = (0.299 * +m[1] + 0.587 * +m[2] + 0.114 * +m[3]) / 255;
          return lum >= 0.45 ? 1 : 0;
        })()
        """
        webView.evaluateJavaScript(js) { [weak self] val, _ in
            guard let num = val as? NSNumber else { return }
            Task { @MainActor in self?.pageIsLight = num.intValue == 1 }
        }
    }

    private func injectHighlightStyles() {
        let js = """
        (() => {
          if (document.getElementById('alispi-hl-style')) return;
          const st = document.createElement('style');
          st.id = 'alispi-hl-style';
          st.textContent = `
            .alispi-mark-active {
              position: relative !important;
              border-radius: 5px !important;
              outline: 1.5px solid rgba(208, 142, 18, 0.58) !important;
              outline-offset: 2px !important;
              transition: background-color 0.22s ease !important;
            }
            .alispi-mark-sealed {
              outline: none !important;
              background-color: rgba(46, 178, 88, 0.15) !important;
              box-shadow: inset 3px 0 0 rgba(28, 152, 74, 0.78) !important;
              border-radius: 4px !important;
            }
          `;
          document.head && document.head.appendChild(st);
        })()
        """
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    /// A site that asks to prove being human has nothing to read: show the saved text instead of "reading" the check.
    /// Calls back when the page has something to read; a saved copy calls back by itself once it is loaded.
    func leaveHumanCheck(_ readable: @escaping () -> Void) {
        isHumanCheck = false
        guard let page = webView.url, page.scheme?.hasPrefix("http") == true else { return readable() }
        let js = """
        (() => {
          const text = (document.title + ' ' + (document.body ? document.body.innerText : '')).slice(0, 1200);
          if (text.length > 1000) return false;
          return !!document.querySelector('#challenge-form, #challenge-stage, .cf-turnstile, iframe[src*="challenges.cloudflare"], iframe[src*="captcha"]')
            || /just a moment|security verification|verify(ing)? you are (a )?human|checking your browser|are you a robot|вы не робот|проверка безопасности/i.test(text);
        })()
        """
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard (try? await self.webView.evaluateJavaScript(js)) as? Bool == true else {
                if self.webView.url == page { readable() }
                return
            }
            self.isHumanCheck = true
            let since = self.checkSince[page.host ?? "", default: Date()]
            self.checkSince[page.host ?? ""] = since
            let left = 2.5 - Date().timeIntervalSince(since)  // some checks let the page through by themselves
            if left > 0 { try? await Task.sleep(nanoseconds: UInt64(left * 1_000_000_000)) }
            guard self.webView.url == page, self.isHumanCheck else { return }
            self.isHumanCheck = false
            if (try? await self.webView.evaluateJavaScript(js)) as? Bool == true {
                self.renderCleanPaperFallback()
            } else {
                readable()
            }
        }
    }

    func measureAndSelectNextBlock(completion: @escaping (CGRect?) -> Void) {
        guard !isHumanCheck else { return completion(nil) }
        let idx = blockIndex
        blockIndex += 1
        let words = Set(focusText.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count > 3 })
        let wordList = (try? JSONEncoder().encode(Array(words.prefix(60)))).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        let js = """
        (() => {
          const skip = 'nav, header, footer, aside, dialog, form, [role=banner], [role=dialog], [role=navigation], [id*=cookie i], [class*=cookie i], [id*=banner i], [class*=banner i], [id*=sitenotice i], [id*=popup i], [class*=popup i], [class*=modal i]';
          const visible = Array.from(document.querySelectorAll('.hl-target, article p, main p, .markdown-body p, pre, h2, p, li'))
            .filter(el => {
              const r = el.getBoundingClientRect();
              return r.width > 120 && r.height > 20 && r.height < 460 && (el.innerText || '').trim().length > 24 && !el.closest(skip);
            });
          if (!visible.length) return null;
          // Paragraphs that share the most words with the found text go first; without a match, read from the top
          const words = \(wordList);
          const scored = visible.map(el => {
            const text = el.innerText.toLowerCase();
            return { el, hits: words.filter(w => text.includes(w)).length };
          });
          const best = Math.max(...scored.map(s => s.hits));
          const matched = scored.filter(s => best > 1 && s.hits >= Math.max(2, best / 2)).sort((a, b) => b.hits - a.hits).slice(0, 6).map(s => s.el);
          const all = matched.length ? matched : visible;
          document.querySelectorAll('.alispi-mark-active').forEach(e => e.classList.remove('alispi-mark-active'));
          const el = all[\(idx) % all.length];
          window.__alispiActiveEl = el;
          el.classList.add('alispi-mark-active');
          const r0 = el.getBoundingClientRect();
          const away = r0.top < 40 || r0.bottom > window.innerHeight - 40;
          if (away) el.scrollIntoView({ behavior: 'smooth', block: 'center' });
          return away;
        })()
        """
        let page = webView.url
        webView.evaluateJavaScript(js) { [weak self] val, _ in
            Task { @MainActor in
                guard let away = val as? Bool else { return completion(nil) }
                if away { try? await Task.sleep(nanoseconds: 450_000_000) }  // measure after the page has scrolled
                guard let self, self.webView.url == page else { return }
                self.measureActiveBlock(completion: completion)
            }
        }
    }

    private func measureActiveBlock(completion: @escaping (CGRect?) -> Void) {
        let js = """
        (() => {
          const el = window.__alispiActiveEl;
          if (!el) return null;
          const r = el.getBoundingClientRect();
          return [r.left, r.top, r.width, r.height];
        })()
        """
        webView.evaluateJavaScript(js) { val, _ in
            Task { @MainActor in
                guard let arr = val as? [NSNumber], arr.count == 4 else {
                    completion(nil)
                    return
                }
                let rect = CGRect(
                    x: CGFloat(arr[0].doubleValue),
                    y: CGFloat(arr[1].doubleValue),
                    width: CGFloat(arr[2].doubleValue),
                    height: CGFloat(arr[3].doubleValue)
                )
                completion(rect)
            }
        }
    }

    /// Places of the words near the passage being read. An empty answer means the spider walks as on empty ground.
    func measureWords() {
        let stems = (try? JSONEncoder().encode(queryStems)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        let js = """
        (() => {
          const el = window.__alispiActiveEl;
          const stems = \(stems);
          const out = [window.scrollY];
          if (!el) return out;
          const zone = el.getBoundingClientRect();
          const top = Math.max(0, zone.top - 150), bottom = Math.min(window.innerHeight, zone.bottom + 150);
          const range = document.createRange();
          for (const block of document.querySelectorAll('p, li, h1, h2, h3, h4, pre, td, dd, blockquote, figcaption')) {
            const b = block.getBoundingClientRect();
            if (b.bottom < top || b.top > bottom || b.width < 40 || b.height < 8) continue;
            const walker = document.createTreeWalker(block, NodeFilter.SHOW_TEXT);
            for (let node = walker.nextNode(); node; node = walker.nextNode()) {
              if (node.parentElement.closest('p, li, h1, h2, h3, h4, pre, td, dd, blockquote, figcaption') !== block) continue;
              for (const m of node.data.matchAll(/[\\p{L}\\p{N}]{3,}/gu)) {
                range.setStart(node, m.index);
                range.setEnd(node, m.index + m[0].length);
                const r = range.getClientRects()[0];
                if (!r || r.top < top || r.bottom > bottom || r.width < 8 || r.height > 60) continue;
                const over = document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2);
                if (!over || !(block.contains(over) || over.contains(block))) continue;  // under a pop-up
                const word = m[0].toLowerCase();
                out.push(r.left, r.top, r.width, r.height, stems.some(s => word.startsWith(s)) ? 1 : 0);
                if (out.length > 3500) return out;
              }
            }
          }
          return out;
        })()
        """
        let page = webView.url
        webView.evaluateJavaScript(js) { [weak self] value, _ in
            Task { @MainActor in
                guard let self, self.webView.url == page else { return }
                let v = (value as? [NSNumber])?.map(\.doubleValue) ?? []
                self.wordsScroll = v.first ?? 0
                self.onWords?(stride(from: 1, to: max(1, v.count - 4), by: 5).map { i in
                    Foothold(rect: CGRect(x: v[i], y: v[i + 1], width: v[i + 2], height: v[i + 3]), wanted: v[i + 4] == 1)
                })
            }
        }
    }

    func updateHighlight(progress: CGFloat, seal: Bool) {
        let pct = Int(max(0, min(100, progress * 100)))
        let isLight = pageIsLight ? "true" : "false"
        let page = webView.url
        let js: String
        if seal {
            js = """
            (() => {
              const el = window.__alispiActiveEl;
              if (!el) return;
              el.style.backgroundImage = '';
              el.classList.remove('alispi-mark-active');
              const first = !el.classList.contains('alispi-mark-sealed');
              el.classList.add('alispi-mark-sealed');
              const r = el.getBoundingClientRect();
              const all = Math.max(document.documentElement.scrollHeight, window.innerHeight);
              return first ? (r.top + r.height / 2 + window.scrollY) / all : null;
            })()
            """
            webView.evaluateJavaScript(js) { [weak self] value, _ in
                let place = (value as? NSNumber)?.doubleValue
                Task { @MainActor in
                    guard let self, self.webView.url == page else { return }
                    self.isMarking = false
                    guard let place else { return }
                    self.marks.append(CGFloat(max(0, min(1, place))))
                    let address = self.currentURLString
                    self.findsByPage[address] = max(self.findsByPage[address] ?? 0, self.marks.count)
                }
            }
            return
        } else {
            js = """
            (() => {
              const el = window.__alispiActiveEl;
              if (!el) return;
              const col = \(isLight) ? 'rgba(255, 224, 72, 0.44)' : 'rgba(255, 214, 74, 0.22)';
              el.style.backgroundImage = `linear-gradient(to bottom, ${col} 0%, ${col} \(pct)%, transparent \(pct)%)`;
              return [window.scrollY, el.classList.contains('alispi-mark-sealed') ? 1 : 0];
            })()
            """
        }
        webView.evaluateJavaScript(js) { [weak self] value, _ in
            guard let v = (value as? [NSNumber])?.map(\.doubleValue), v.count == 2 else { return }
            let (y, isNew) = (v[0], v[1] == 0)
            Task { @MainActor in
                guard let self, self.webView.url == page else { return }
                if self.isMarking != isNew { self.isMarking = isNew }
                guard abs(y - self.wordsScroll) > 1 else { return }
                self.measureWords()  // the page was scrolled: the words are elsewhere now
            }
        }
    }
}

private struct LiveWebViewRepresentable: NSViewRepresentable {
    @ObservedObject var controller: LiveWebBrowserController

    func makeNSView(context: Context) -> WKWebView {
        controller.webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}
}

// MARK: - The spider that reads the page and throws the finds

struct FlyingHuntCard {
    let sourceLabel: String
    let title: String
    let excerpt: String
    var pos: CGPoint
    var rotationDeg: Double
    var scale: CGFloat
    var opacity: Double
}

private struct PendingCardPayload {
    let sourceLabel: String
    let title: String
    let excerpt: String
}

@MainActor
private final class PredatoryHuntSimulation: ObservableObject {
    private enum Phase {
        case idle
        case approach
        case pause
        case roamBlock
        case sling
    }

    @Published var needsAnimation: Bool = false
    @Published var flyingCard: FlyingHuntCard? = nil

    private var scout = PredSpiderRig(pos: CGPoint(x: 560, y: -32), heading: .pi / 2, scale: 1.12)
    private var carrier = PredSpiderRig(pos: CGPoint(x: 340, y: 180), heading: .pi / 2, scale: 1.00)
    private var initedCarrier = false
    private var phase: Phase = .idle
    private var phaseT: CGFloat = 0
    private var sec: Double = 0
    private var lastTick: TimeInterval = 0
    private var activeVisible: Bool = false

    private var targetRectInViewport: CGRect? = nil
    private var waypoints: [CGPoint] = []
    private var wpIdx: Int = 0
    private var blockCounter: Int = 0

    private var pendingCards: [PendingCardPayload] = []
    private var flightPayload: PendingCardPayload? = nil
    private var flightStart: CGPoint = .zero
    private var flightEnd: CGPoint = .zero
    private var attachT: CGFloat = 0
    private var flightT: CGFloat = 0
    private var lastHighlightPct: Int = -1
    private var newWords: [Foothold]? = nil
    /// Words from the query found in this passage; a red thread leads to each
    private var threads: [Int] = []

    /// Words in the coordinates of the page
    func setWords(_ words: [Foothold]) {
        newWords = words
    }

    /// Where the spider stops, it throws threads to the nearest words from the query.
    private func castThreads() {
        let near = scout.footholds.indices
            .filter { scout.footholds[$0].wanted }
            .map { ($0, hypot(scout.footholds[$0].rect.midX - scout.pos.x, scout.footholds[$0].rect.midY - scout.pos.y)) }
            .filter { $0.1 < 260 }
            .sorted { $0.1 < $1.1 }
        threads = near.prefix(4).map(\.0)
    }

    func startHuntSession() {
        pendingCards.removeAll()
        flightPayload = nil
        flyingCard = nil
        activeVisible = true
        phase = .approach
        phaseT = 0
        blockCounter = 0
        targetRectInViewport = nil
        waypoints.removeAll()
        needsAnimation = true
    }

    func enterNewPage() {
        activeVisible = true
        targetRectInViewport = nil
        waypoints.removeAll()
        newWords = []
        phase = .approach
        phaseT = 0
        needsAnimation = true
    }

    func setTargetBlock(_ rect: CGRect?) {
        targetRectInViewport = rect
        waypoints.removeAll()
        wpIdx = 0
        lastHighlightPct = -1
    }

    func enqueueCardThrow(sourceLabel: String, title: String, excerpt: String) {
        pendingCards.append(PendingCardPayload(sourceLabel: sourceLabel, title: title, excerpt: excerpt))
        activeVisible = true
        if phase == .idle {
            phase = .approach
            phaseT = 0
        }
        needsAnimation = true
    }

    func finishCrawlWhenQueueDrains() {
        if pendingCards.isEmpty && flightPayload == nil {
            phase = .idle
            activeVisible = false
            needsAnimation = false
        }
    }

    func resetIdle() {
        pendingCards.removeAll()
        flightPayload = nil
        flyingCard = nil
        targetRectInViewport = nil
        waypoints.removeAll()
        phase = .idle
        activeVisible = false
        needsAnimation = false
    }

    func step(
        now: TimeInterval,
        viewportRect vp: CGRect,
        vaultDropPoint: CGPoint,
        seamX: CGFloat,
        isCrawling: Bool,
        duoMode: Bool,
        speedMultiplier: CGFloat,
        onNeedHighlight: @escaping (CGFloat, Bool) -> Void,
        onRequestNextTargetBox: @escaping () -> Void,
        onSeamPulse: @escaping (Bool) -> Void
    ) {
        if lastTick == 0 {
            lastTick = now
            return
        }
        let dt = CGFloat(min(0.04, max(0.001, now - lastTick))) * max(0.6, min(2.5, speedMultiplier))
        lastTick = now
        sec += Double(dt)

        guard vp.width > 40, vp.height > 40 else { return }

        if let words = newWords {
            newWords = nil
            threads.removeAll()
            scout.setFootholds(words.map { Foothold(rect: $0.rect.offsetBy(dx: vp.minX, dy: vp.minY), wanted: $0.wanted) })
        }
        for leg in scout.legs where !leg.stepping {
            guard let k = leg.hold, scout.footholds.indices.contains(k), scout.footholds[k].wanted, !threads.contains(k) else { continue }
            threads.append(k)
            if threads.count > 5 { threads.removeFirst() }
        }

        if !initedCarrier {
            initedCarrier = true
            carrier.teleport(to: CGPoint(x: max(48, seamX - 36), y: vp.minY + 120), heading: .pi / 2)
        }

        // Keep spider cleanly inactive when idle & done
        if !isCrawling && pendingCards.isEmpty && flightPayload == nil {
            if phase != .idle {
                phase = .idle
                activeVisible = false
                DispatchQueue.main.async {
                    self.flyingCard = nil
                    self.needsAnimation = false
                    onSeamPulse(false)
                }
            }
            return
        }

        // Build scattered top->bottom waypoints inside active block (or natural content column fallback)
        if waypoints.isEmpty {
            let box: CGRect
            if let tr = targetRectInViewport, tr.width > 80, tr.height > 20 {
                box = CGRect(
                    x: max(vp.minX + 24, min(vp.maxX - 120, vp.minX + tr.minX)),
                    y: max(vp.minY + 24, min(vp.maxY - 90, vp.minY + tr.minY)),
                    width: min(vp.width - 48, tr.width),
                    height: min(vp.height * 0.45, max(54, tr.height))
                )
            } else {
                let yBand = vp.minY + 70 + CGFloat((blockCounter % 3)) * min(135, vp.height * 0.24)
                box = CGRect(x: vp.minX + 34, y: min(vp.maxY - 110, yBand), width: max(180, vp.width - 68), height: 96)
            }
            waypoints = buildScatteredWaypoints(in: box, seed: blockCounter)
            wpIdx = 0
            if scout.pos.y < vp.minY - 50 || scout.pos.x < vp.minX - 20 {
                let entryX = max(vp.minX + 52, min(vp.maxX - 52, waypoints[0].x + (blockCounter % 2 == 0 ? -70 : 70)))
                scout.teleport(to: CGPoint(x: entryX, y: vp.minY - 26), heading: .pi / 2)
            }
        }

        let curWp = waypoints[min(wpIdx, waypoints.count - 1)]

        switch phase {
        case .idle:
            phase = .approach
            phaseT = 0

        case .approach:
            scout.probe = 0.25
            let d = scout.moveTo(curWp.x, curWp.y, maxSpeed: 620, dt: dt, sec: sec)
            if d < 16 {
                phase = .pause
                phaseT = 0
                castThreads()
                lastHighlightPct = -1
            }

        case .pause:
            scout.probe = 1.0
            let nextWp = waypoints[min(wpIdx + 1, waypoints.count - 1)]
            scout.moveTo(curWp.x, curWp.y, maxSpeed: 160, dt: dt, sec: sec, lookAt: nextWp)
            phaseT += dt
            if phaseT >= (scout.footholds.isEmpty ? 0.16 : 0.34) {
                phase = .roamBlock
                phaseT = 0
                if wpIdx == 0 && waypoints.count > 1 { wpIdx = 1 }
            }

        case .roamBlock:
            scout.probe = 0.65
            let target = waypoints[min(wpIdx, waypoints.count - 1)]
            // Reading takes time: slower over text than over empty ground
            let d = scout.moveTo(target.x, target.y, maxSpeed: scout.footholds.isEmpty ? 560 : 230, dt: dt, sec: sec)
            let prog = min(1, max(0.15, (CGFloat(wpIdx) + (1 - min(1, d / 260))) / CGFloat(max(1, waypoints.count))))
            let pct = Int(prog * 100)
            if pct - lastHighlightPct >= 14 {
                lastHighlightPct = pct
                DispatchQueue.main.async { onNeedHighlight(prog, false) }
            }
            if d < 16 {
                if wpIdx + 1 < waypoints.count {
                    wpIdx += 1
                    castThreads()
                    phase = .pause
                    phaseT = 0
                } else {
                    phase = .sling
                    phaseT = 0
                    DispatchQueue.main.async { onNeedHighlight(1.0, true) }
                }
            }

        case .sling:
            phaseT += dt
            let hold = waypoints.last ?? curWp
            let lookTarget = phaseT < 0.36
                ? CGPoint(x: vaultDropPoint.x, y: hold.y - 24)
                : CGPoint(x: hold.x + (blockCounter % 2 == 0 ? 110 : -110), y: hold.y + 150)
            scout.moveTo(hold.x, hold.y, maxSpeed: 300, dt: dt, sec: sec, zTarget: phaseT < 0.3 ? 0.08 : 0, lookAt: lookTarget)

            if phaseT >= 0.18 && flightPayload == nil && !pendingCards.isEmpty {
                let nextCard = pendingCards.removeFirst()
                flightPayload = nextCard
                flightStart = CGPoint(
                    x: max(vp.minX + 140, min(vp.maxX - 140, hold.x)),
                    y: max(vp.minY + 60, min(vp.maxY - 60, hold.y))
                )
                flightEnd = vaultDropPoint
                attachT = 0
                flightT = 0
            }

            if phaseT >= 0.52 {
                blockCounter += 1
                waypoints.removeAll()
                targetRectInViewport = nil
                phase = .approach
                phaseT = 0
                DispatchQueue.main.async {
                    onRequestNextTargetBox()
                }
            }
        }

        // Duo Carrier spider roams organically down/along the left seam catching thrown cards
        if duoMode && flightPayload == nil {
            let cx = max(48, seamX - 38 - CGFloat(sin(sec * 1.1)) * 22)
            let cy = max(vp.minY + 65, min(vp.maxY - 65, scout.pos.y + CGFloat(cos(sec * 0.9)) * 30))
            carrier.moveTo(cx, cy, maxSpeed: 380, dt: dt, sec: sec)
        }

        // Step flying SwiftUI card on one thread
        if let payload = flightPayload {
            if attachT < 1 {
                attachT += dt * 3.6
                let k = easeOutExpo(min(1, attachT))
                if duoMode {
                    carrier.moveTo(max(48, seamX - 34), max(vp.minY + 60, min(vp.maxY - 60, flightStart.y)), maxSpeed: 640, dt: dt, sec: sec, zTarget: 0.04, lookAt: flightStart)
                }
                let card = FlyingHuntCard(
                    sourceLabel: payload.sourceLabel,
                    title: payload.title,
                    excerpt: payload.excerpt,
                    pos: CGPoint(x: flightStart.x, y: flightStart.y - k * 10),
                    rotationDeg: 0,
                    scale: 0.95 + k * 0.08,
                    opacity: Double(min(1, k * 1.4))
                )
                DispatchQueue.main.async { self.flyingCard = card }
            } else {
                flightT += dt * 1.65
                let k = easeInOutCubic(min(1, flightT))
                let arc = sin(k * .pi)
                let fx = flightStart.x + (flightEnd.x - flightStart.x) * k
                let fy = flightStart.y + (flightEnd.y - flightStart.y) * k - arc * 52

                if duoMode {
                    carrier.moveTo(max(50, seamX - 42 - arc * 44), max(vp.minY + 54, min(vp.maxY - 54, fy)), maxSpeed: 780, dt: dt, sec: sec, zTarget: arc * 0.14, lookAt: CGPoint(x: fx, y: fy))
                }

                let pulse = abs(fx - seamX) < 42
                if flightT >= 1 {
                    flightPayload = nil
                    DispatchQueue.main.async {
                        self.flyingCard = nil
                        onSeamPulse(false)
                    }
                } else {
                    let card = FlyingHuntCard(
                        sourceLabel: payload.sourceLabel,
                        title: payload.title,
                        excerpt: payload.excerpt,
                        pos: CGPoint(x: fx, y: fy),
                        rotationDeg: Double(-arc * 4.2),
                        scale: 1 + arc * 0.04,
                        opacity: 1
                    )
                    DispatchQueue.main.async {
                        self.flyingCard = card
                        onSeamPulse(pulse)
                    }
                }
            }
        }
    }

    func draw(context: inout GraphicsContext, viewportRect vp: CGRect, pageIsLight: Bool, duoMode: Bool, style: SpiderStyle) {
        guard activeVisible || flightPayload != nil else { return }

        // 1. Scout spider STRICTLY CLIPPED INSIDE THE RIGHT LIVE BROWSER VIEWPORT!
        if activeVisible {
            context.drawLayer { layer in
                layer.clip(to: Path(vp))
                for k in threads where scout.footholds.indices.contains(k) {
                    let word = scout.footholds[k].rect
                    var thread = Path()
                    thread.move(to: PredSpiderRig.l2w(scout.pos, scout.heading, -27 * scout.scale, 0))
                    thread.addLine(to: CGPoint(x: word.midX, y: word.midY))
                    layer.stroke(thread, with: .color(style.accent.opacity(0.55)), lineWidth: 0.9)
                    layer.stroke(Path(roundedRect: word.insetBy(dx: -3, dy: -1.5), cornerRadius: 3), with: .color(style.accent.opacity(0.55)), lineWidth: 1)
                }
                scout.drawWords(context: &layer, style: style, onLight: pageIsLight)
                scout.draw(context: &layer, sec: sec, surface: pageIsLight ? .light : .dark, style: style)
            }
        }

        // 2. The thread that carries a card; it lets go in mid-flight
        if let card = flyingCard, flightPayload != nil {
            if attachT < 1 {
                let k = easeOutExpo(min(1, attachT))
                let origin = duoMode ? carrier.pos : scout.pos
                let target = CGPoint(x: origin.x + (card.pos.x - 105 - origin.x) * k, y: origin.y + (card.pos.y - origin.y) * k)
                drawThread(context: &context, color: style.accent, from: origin, to: target, sag: 4, alpha: 0.88, thickness: 1.15)
            } else {
                let k = easeInOutCubic(min(1, flightT))
                let arc = sin(k * .pi)
                if duoMode {
                    let alpha = max(0.25, min(0.95, 1 - Double(k) * 0.5))
                    drawThread(context: &context, color: style.accent, from: carrier.pos, to: CGPoint(x: card.pos.x - 125, y: card.pos.y), sag: 6 * arc, alpha: alpha, thickness: 1.15)
                } else {
                    let whipAlpha = max(0, min(0.92, 1 - Double(k) * 2.4))
                    if whipAlpha > 0.03 {
                        drawThread(context: &context, color: style.accent, from: scout.pos, to: CGPoint(x: card.pos.x + 120, y: card.pos.y), sag: 14 * arc, alpha: whipAlpha, thickness: 1.1)
                    }
                }
            }
        }

        // 3. Duo Carrier spider on the dark Left Vault seam
        if duoMode && activeVisible {
            carrier.draw(context: &context, sec: sec, surface: .dark, style: style)
        }
    }

    private func drawThread(context: inout GraphicsContext, color: Color, from a: CGPoint, to b: CGPoint, sag: CGFloat, alpha: Double, thickness: CGFloat) {
        guard alpha > 0.02 else { return }
        var thread = Path()
        thread.move(to: a)
        thread.addQuadCurve(to: b, control: CGPoint(x: (a.x + b.x) * 0.5, y: (a.y + b.y) * 0.5 + sag))
        context.stroke(thread, with: .color(color.opacity(alpha)), style: StrokeStyle(lineWidth: thickness, lineCap: .round))
    }

    private func buildScatteredWaypoints(in box: CGRect, seed: Int) -> [CGPoint] {
        let m: CGFloat = 28
        let wSpan = max(60, box.width - m * 2)
        let hSpan = max(24, box.height - 18)
        let patterns: [[CGFloat]] = [
            [0.14, 0.78, 0.34],
            [0.82, 0.22, 0.64],
            [0.45, 0.86, 0.18],
            [0.24, 0.68, 0.84],
            [0.72, 0.30, 0.16],
        ]
        let pat = patterns[seed % patterns.count]
        let count = box.height > 78 ? 3 : 2
        return (0..<count).map { i in
            let jit = CGFloat(sin(Double(seed) * 11.7 + Double(i + 1) * 5.3 + sec * 0.7) * 0.08)
            let u = max(0.10, min(0.90, pat[i] + jit))
            let v: CGFloat = count == 2 ? (i == 0 ? 0.22 : 0.86) : (i == 0 ? 0.14 : i == 1 ? 0.54 : 0.90)
            return CGPoint(x: box.minX + m + wSpan * u, y: box.minY + 9 + hSpan * v)
        }
    }

    private func easeOutExpo(_ t: CGFloat) -> CGFloat {
        t >= 1 ? 1 : 1 - pow(2, -10 * t)
    }

    private func easeInOutCubic(_ t: CGFloat) -> CGFloat {
        t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
    }
}
