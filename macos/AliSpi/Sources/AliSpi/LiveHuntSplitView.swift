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

    var body: some View {
        GeometryReader { geo in
            let totalW = geo.size.width
            let totalH = geo.size.height
            let vaultW = max(310, min(430, totalW * 0.37))
            let seamX = vaultW
            let browserOriginX = vaultW + 2
            let browserW = max(320, totalW - browserOriginX)
            // Tab bar (34) + Address bar (38) = 72pt browser chrome above live WKWebView viewport
            let chromeH: CGFloat = 72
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

                // 120fps Predatory Obsidian Spider & Single Fine Silver Silk Overlay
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
                            duoMode: duoMode || engine.swarmMode
                        )
                    }
                }
                .allowsHitTesting(false)
            }
        }
        .onAppear {
            queuedResultIds = Set(client.results.map(\.id))  // already collected: do not throw them again
            webController.ageGateScript = { UserDefaults.standard.bool(forKey: "allowAdult") ? client.ageGateScript : "" }
            webController.onPageReady = { if sim.needsAnimation { aimAtNextBlock() } }
            if client.isCrawling {
                sim.startHuntSession()
                startAutoTabWatcher()
            }
            if let first = browserTabs.first {
                openTab(first, triggerSpiderEntry: client.isCrawling)
            }
        }
        .onDisappear {
            autoRotateTask?.cancel()
            engine.huntsInWindow = false
            webController.onPageReady = nil
            webController.ageGateScript = nil
        }
        .onChange(of: sim.needsAnimation, initial: true) { _, hunting in
            engine.huntsInWindow = hunting
        }
        .onChange(of: client.isCrawling) { _, crawling in
            if crawling {
                queuedResultIds.removeAll()
                sim.startHuntSession()
                startAutoTabWatcher()
            } else {
                autoRotateTask?.cancel()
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
                  let first = browserTabs.first else { return }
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

                                        if tab.captured {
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
                    LiveWebViewRepresentable(controller: webController)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.white)
        }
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
            if activeTabId == nil {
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
        webController.measureAndSelectNextBlock { rect in
            sim.setTargetBlock(rect)
        }
    }

    private func startAutoTabWatcher() {
        autoRotateTask?.cancel()
        autoRotateTask = Task { @MainActor in
            var idx = 0
            while !Task.isCancelled && client.isCrawling {
                try? await Task.sleep(nanoseconds: 4_800_000_000)
                guard !Task.isCancelled, client.isCrawling else { break }
                let tabs = browserTabs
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
        renderCleanPaperFallback()
    }

    private func renderCleanPaperFallback() {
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

    func measureAndSelectNextBlock(completion: @escaping (CGRect?) -> Void) {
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

    func updateHighlight(progress: CGFloat, seal: Bool) {
        let pct = Int(max(0, min(100, progress * 100)))
        let isLight = pageIsLight ? "true" : "false"
        let js: String
        if seal {
            js = """
            (() => {
              const el = window.__alispiActiveEl;
              if (!el) return;
              el.style.backgroundImage = '';
              el.classList.remove('alispi-mark-active');
              el.classList.add('alispi-mark-sealed');
            })()
            """
        } else {
            js = """
            (() => {
              const el = window.__alispiActiveEl;
              if (!el) return;
              const col = \(isLight) ? 'rgba(255, 224, 72, 0.44)' : 'rgba(255, 214, 74, 0.22)';
              el.style.backgroundImage = `linear-gradient(to bottom, ${col} 0%, ${col} \(pct)%, transparent \(pct)%)`;
            })()
            """
        }
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

}

private struct LiveWebViewRepresentable: NSViewRepresentable {
    @ObservedObject var controller: LiveWebBrowserController

    func makeNSView(context: Context) -> WKWebView {
        controller.webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}
}

// MARK: - Photorealistic Slender Predatory Spider + Silk Throw Simulation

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

private struct PredLegSpec {
    let side: CGFloat
    let hf: CGFloat
    let hs: CGFloat
    let rf: CGFloat
    let rs: CGFloat
    let l1: CGFloat
    let l2: CGFloat
    let grp: Int
}

private struct PredLegState {
    let spec: PredLegSpec
    var pos: CGPoint
    var start: CGPoint
    var target: CGPoint
    var stepping: Bool = false
    var stepT: CGFloat = 0
    var lift: CGFloat = 0
}

private struct PredSpiderRig {
    var pos: CGPoint
    var vel: CGPoint = .zero
    var heading: CGFloat
    let scale: CGFloat
    var z: CGFloat = 0
    var probe: CGFloat = 0
    var legs: [PredLegState]

    // Approved razor-slender, large predatory proportions (Black Widow / Huntsman silhouette)
    static let specs: [PredLegSpec] = [
        PredLegSpec(side: -1, hf:  7.5, hs: -2.2, rf:  72, rs: -26, l1: 47, l2: 46, grp: 0),
        PredLegSpec(side:  1, hf:  7.5, hs:  2.2, rf:  72, rs:  26, l1: 47, l2: 46, grp: 1),
        PredLegSpec(side: -1, hf:  3.0, hs: -2.8, rf:  26, rs: -66, l1: 44, l2: 43, grp: 1),
        PredLegSpec(side:  1, hf:  3.0, hs:  2.8, rf:  26, rs:  66, l1: 44, l2: 43, grp: 0),
        PredLegSpec(side: -1, hf: -2.0, hs: -2.8, rf: -22, rs: -58, l1: 40, l2: 39, grp: 0),
        PredLegSpec(side:  1, hf: -2.0, hs:  2.8, rf: -22, rs:  58, l1: 40, l2: 39, grp: 1),
        PredLegSpec(side: -1, hf: -6.5, hs: -2.2, rf: -68, rs: -30, l1: 48, l2: 47, grp: 1),
        PredLegSpec(side:  1, hf: -6.5, hs:  2.2, rf: -68, rs:  30, l1: 48, l2: 47, grp: 0),
    ]

    init(pos: CGPoint, heading: CGFloat, scale: CGFloat) {
        self.pos = pos
        self.heading = heading
        self.scale = scale
        self.legs = Self.specs.map { sp in
            let p = Self.l2w(pos, heading, sp.rf * scale, sp.rs * scale)
            return PredLegState(spec: sp, pos: p, start: p, target: p)
        }
    }

    static func l2w(_ p: CGPoint, _ h: CGFloat, _ fwd: CGFloat, _ side: CGFloat) -> CGPoint {
        let c = cos(h), s = sin(h)
        return CGPoint(x: p.x + c * fwd - s * side, y: p.y + s * fwd + c * side)
    }

    mutating func teleport(to p: CGPoint, heading h: CGFloat) {
        pos = p
        heading = h
        vel = .zero
        for i in legs.indices {
            let sp = legs[i].spec
            let pt = Self.l2w(p, h, sp.rf * scale, sp.rs * scale)
            legs[i].pos = pt
            legs[i].start = pt
            legs[i].target = pt
            legs[i].stepping = false
            legs[i].stepT = 0
            legs[i].lift = 0
        }
    }

    @discardableResult
    mutating func moveTo(_ tx: CGFloat, _ ty: CGFloat, maxSpeed: CGFloat, dt: CGFloat, sec: Double, zTarget: CGFloat = 0, lookAt: CGPoint? = nil) -> CGFloat {
        let dx = tx - pos.x
        let dy = ty - pos.y
        let dist = hypot(dx, dy)
        let desiredSpeed = min(maxSpeed, dist * 8.5)
        let ux: CGFloat = dist > 0.5 ? dx / dist : 0
        let uy: CGFloat = dist > 0.5 ? dy / dist : 0
        let blend = min(1, dt * 16)
        vel.x += (ux * desiredSpeed - vel.x) * blend
        vel.y += (uy * desiredSpeed - vel.y) * blend
        pos.x += vel.x * dt
        pos.y += vel.y * dt
        z += (zTarget - z) * min(1, dt * 10)

        let spd = hypot(vel.x, vel.y)
        var desiredH = heading
        if let look = lookAt {
            desiredH = atan2(look.y - pos.y, look.x - pos.x)
        } else if spd > 14 {
            desiredH = atan2(vel.y, vel.x)
        }
        var dh = desiredH - heading
        while dh > .pi { dh -= .pi * 2 }
        while dh < -.pi { dh += .pi * 2 }
        heading += dh * min(1, dt * 14)

        let stepDur = max(0.044, min(0.094, 0.086 - spd * 0.00004))
        let thresh = 23 * scale
        var grpBusy = [false, false]
        for l in legs where l.stepping { grpBusy[l.spec.grp] = true }

        for i in legs.indices {
            let sp = legs[i].spec
            let probeF: CGFloat = (i < 2 && probe > 0)
                ? CGFloat(sin(sec * 13 + Double(i) * 2.5)) * 9.5 * scale * probe
                : 0
            let ideal = Self.l2w(pos, heading, sp.rf * scale + probeF, sp.rs * scale)
            let leadX = max(-24 * scale, min(24 * scale, vel.x * 0.052))
            let leadY = max(-24 * scale, min(24 * scale, vel.y * 0.052))

            if legs[i].stepping {
                let tBlend = min(1, dt * 24)
                legs[i].target.x += (ideal.x + leadX - legs[i].target.x) * tBlend
                legs[i].target.y += (ideal.y + leadY - legs[i].target.y) * tBlend
                legs[i].stepT += dt / stepDur
                let k = min(1, legs[i].stepT)
                let e = k * k * (3 - 2 * k)
                legs[i].pos.x = legs[i].start.x + (legs[i].target.x - legs[i].start.x) * e
                legs[i].pos.y = legs[i].start.y + (legs[i].target.y - legs[i].start.y) * e
                legs[i].lift = sin(k * .pi)
                if legs[i].stepT >= 1 {
                    legs[i].stepping = false
                    legs[i].lift = 0
                    legs[i].pos = legs[i].target
                }
            } else {
                let err = hypot(legs[i].pos.x - ideal.x, legs[i].pos.y - ideal.y)
                if err > thresh * 1.55 || (err > thresh && !grpBusy[1 - sp.grp]) {
                    legs[i].stepping = true
                    legs[i].stepT = 0
                    legs[i].start = legs[i].pos
                    legs[i].target = CGPoint(x: ideal.x + leadX, y: ideal.y + leadY)
                    grpBusy[sp.grp] = true
                }
            }

            // Hard anatomical reach clamp: no leg can EVER stretch or detach behind the spider!
            let hip = Self.l2w(pos, heading, sp.hf * scale, sp.hs * scale)
            let maxReach = (sp.l1 + sp.l2) * scale * 0.94
            let rdx = legs[i].pos.x - hip.x
            let rdy = legs[i].pos.y - hip.y
            let rd = hypot(rdx, rdy)
            if rd > maxReach {
                legs[i].pos.x = hip.x + (rdx / rd) * maxReach
                legs[i].pos.y = hip.y + (rdy / rd) * maxReach
            }
        }
        return dist
    }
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
                lastHighlightPct = -1
            }

        case .pause:
            scout.probe = 1.0
            let nextWp = waypoints[min(wpIdx + 1, waypoints.count - 1)]
            scout.moveTo(curWp.x, curWp.y, maxSpeed: 160, dt: dt, sec: sec, lookAt: nextWp)
            phaseT += dt
            if phaseT >= 0.16 {
                phase = .roamBlock
                phaseT = 0
                if wpIdx == 0 && waypoints.count > 1 { wpIdx = 1 }
            }

        case .roamBlock:
            scout.probe = 0.65
            let target = waypoints[min(wpIdx, waypoints.count - 1)]
            let d = scout.moveTo(target.x, target.y, maxSpeed: 560, dt: dt, sec: sec)
            let prog = min(1, max(0.15, (CGFloat(wpIdx) + (1 - min(1, d / 260))) / CGFloat(max(1, waypoints.count))))
            let pct = Int(prog * 100)
            if pct - lastHighlightPct >= 14 {
                lastHighlightPct = pct
                DispatchQueue.main.async { onNeedHighlight(prog, false) }
            }
            if d < 16 {
                if wpIdx + 1 < waypoints.count {
                    wpIdx += 1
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

        // Step flying SwiftUI card on a single crisp silver silk throw!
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

    func draw(context: inout GraphicsContext, viewportRect vp: CGRect, pageIsLight: Bool, duoMode: Bool) {
        guard activeVisible || flightPayload != nil else { return }

        // 1. Scout spider STRICTLY CLIPPED INSIDE THE RIGHT LIVE BROWSER VIEWPORT!
        if activeVisible {
            context.drawLayer { layer in
                layer.clip(to: Path(vp))
                drawPredatorySpider(context: &layer, spider: scout, sec: sec, onLightSurface: pageIsLight)
            }
        }

        // 2. Single clean silver silk line ONLY during active card throw (releases mid-flight!)
        if let card = flyingCard, flightPayload != nil {
            if attachT < 1 {
                let k = easeOutExpo(min(1, attachT))
                let origin = duoMode ? carrier.pos : scout.pos
                let target = CGPoint(x: origin.x + (card.pos.x - 105 - origin.x) * k, y: origin.y + (card.pos.y - origin.y) * k)
                drawSilverSilk(context: &context, from: origin, to: target, sag: 4, alpha: 0.88, thickness: 1.15)
            } else {
                let k = easeInOutCubic(min(1, flightT))
                let arc = sin(k * .pi)
                if duoMode {
                    let alpha = max(0.25, min(0.95, 1 - Double(k) * 0.5))
                    drawSilverSilk(context: &context, from: carrier.pos, to: CGPoint(x: card.pos.x - 125, y: card.pos.y), sag: 6 * arc, alpha: alpha, thickness: 1.15)
                } else {
                    let whipAlpha = max(0, min(0.92, 1 - Double(k) * 2.4))
                    if whipAlpha > 0.03 {
                        drawSilverSilk(context: &context, from: scout.pos, to: CGPoint(x: card.pos.x + 120, y: card.pos.y), sag: 14 * arc, alpha: whipAlpha, thickness: 1.1)
                    }
                }
            }
        }

        // 3. Duo Carrier spider on the dark Left Vault seam
        if duoMode && activeVisible {
            drawPredatorySpider(context: &context, spider: carrier, sec: sec, onLightSurface: false)
        }
    }

    // MARK: - Photorealistic Slender Predatory Spider Renderer

    private func drawPredatorySpider(context: inout GraphicsContext, spider: PredSpiderRig, sec: Double, onLightSurface: Bool) {
        let sc = spider.scale * (1 + spider.z * 0.16)
        let px = spider.pos.x
        let py = spider.pos.y
        let z = spider.z

        // Precompute clamped anatomical joints once
        struct JointGeom {
            let l: PredLegState
            let hip: CGPoint
            let knee: CGPoint
            let ankle: CGPoint
            let foot: CGPoint
        }

        let geoms: [JointGeom] = spider.legs.map { l in
            let sp = l.spec
            let hip = PredSpiderRig.l2w(spider.pos, spider.heading, sp.hf * sc, sp.hs * sc)
            var foot = l.pos
            let maxR = (sp.l1 + sp.l2) * sc * 0.96
            let rdx = foot.x - hip.x, rdy = foot.y - hip.y
            let rd = hypot(rdx, rdy)
            if rd > maxR {
                foot = CGPoint(x: hip.x + (rdx / rd) * maxR, y: hip.y + (rdy / rd) * maxR)
            }
            let knee = solve2Bone(hip: hip, foot: foot, l1: sp.l1 * sc, l2: sp.l2 * sc, bendSign: -sp.side)
            let ankle = CGPoint(
                x: knee.x + (foot.x - knee.x) * 0.60,
                y: knee.y + (foot.y - knee.y) * 0.60 - 3.0 * sc
            )
            return JointGeom(l: l, hip: hip, knee: knee, ankle: ankle, foot: foot)
        }

        // 1. Tight subtle contact shadows (never looks like extra legs!)
        let shX = (2.8 + z * 14) * sc
        let shY = (4.6 + z * 18) * sc
        let shAlpha: Double = onLightSurface ? 0.11 : 0.36

        for g in geoms {
            let fo = (g.l.lift * 3.5 + z * 12) * sc
            let ko = (4.8 + g.l.lift * 3.5 + z * 14) * sc
            var sh = Path()
            sh.move(to: CGPoint(x: g.hip.x + shX * 0.6, y: g.hip.y + shY * 0.6))
            sh.addLine(to: CGPoint(x: g.knee.x + ko * 0.45, y: g.knee.y + ko * 0.65))
            sh.addLine(to: CGPoint(x: g.foot.x + fo * 0.45, y: g.foot.y + fo * 0.65))
            context.stroke(
                sh,
                with: .color(.black.opacity(shAlpha * (1 - Double(g.l.lift) * 0.45))),
                style: StrokeStyle(lineWidth: (1.15 + z * 0.9) * sc, lineCap: .round, lineJoin: .round)
            )
        }

        context.drawLayer { layer in
            layer.translateBy(x: px + shX, y: py + shY)
            layer.rotate(by: .radians(spider.heading))
            let sw = (14.5 + z * 4) * sc
            let sh = (4.3 + z * 1.5) * sc
            layer.fill(
                Path(ellipseIn: CGRect(x: -6 * sc - sw, y: -sh, width: sw * 2, height: sh * 2)),
                with: .color(.black.opacity(onLightSurface ? 0.14 : 0.42))
            )
        }

        // 2. 8 Razor-slender predatory articulated legs
        let rimAlpha: Double = onLightSurface ? 0.24 : 0.62
        let legMain = onLightSurface ? Color(red: 0.047, green: 0.055, blue: 0.078) : Color(red: 0.078, green: 0.098, blue: 0.141)
        let legSub = onLightSurface ? Color(red: 0.031, green: 0.039, blue: 0.059) : Color(red: 0.063, green: 0.078, blue: 0.118)
        let rimColor = Color(red: 0.87, green: 0.91, blue: 0.98)

        for g in geoms {
            var femur = Path()
            femur.move(to: g.hip); femur.addLine(to: g.knee)
            context.stroke(femur, with: .color(legMain), style: StrokeStyle(lineWidth: 1.75 * sc, lineCap: .round))
            context.stroke(femur, with: .color(rimColor.opacity(rimAlpha)), style: StrokeStyle(lineWidth: 0.50 * sc, lineCap: .round))

            context.fill(
                Path(ellipseIn: CGRect(x: g.knee.x - 1.05 * sc, y: g.knee.y - 1.05 * sc, width: 2.1 * sc, height: 2.1 * sc)),
                with: .color(onLightSurface ? Color(red: 0.11, green: 0.125, blue: 0.176) : Color(red: 0.173, green: 0.208, blue: 0.29))
            )
            context.fill(
                Path(ellipseIn: CGRect(x: g.knee.x - 0.61 * sc, y: g.knee.y - 0.61 * sc, width: 0.72 * sc, height: 0.72 * sc)),
                with: .color(.white.opacity(rimAlpha + 0.14))
            )

            var tibia = Path()
            tibia.move(to: g.knee); tibia.addLine(to: g.ankle)
            context.stroke(tibia, with: .color(legSub), style: StrokeStyle(lineWidth: 1.02 * sc, lineCap: .round))
            context.stroke(tibia, with: .color(rimColor.opacity(rimAlpha * 0.72)), style: StrokeStyle(lineWidth: 0.34 * sc, lineCap: .round))

            var tarsus = Path()
            tarsus.move(to: g.ankle); tarsus.addLine(to: g.foot)
            context.stroke(tarsus, with: .color(Color(red: 0.02, green: 0.024, blue: 0.035)), style: StrokeStyle(lineWidth: 0.56 * sc, lineCap: .round))
        }

        // 3. Sleek narrow predatory obsidian body (teardrop abdomen + narrow waist + fangs + ruby eyes)
        context.drawLayer { layer in
            layer.translateBy(x: px, y: py)
            layer.rotate(by: .radians(spider.heading))

            let breathe = 1.0 + CGFloat(sin(sec * 4.2)) * 0.022
            let palpTwitch = CGFloat(sin(sec * 14.0)) * 1.1 * sc
            let palpCol = onLightSurface ? Color(red: 0.07, green: 0.082, blue: 0.118) : Color(red: 0.15, green: 0.185, blue: 0.26)

            for s in [-1.0, 1.0] as [CGFloat] {
                var palp = Path()
                palp.move(to: CGPoint(x: 8.5 * sc, y: s * 1.7 * sc))
                palp.addQuadCurve(
                    to: CGPoint(x: 22.0 * sc, y: s * 1.2 * sc),
                    control: CGPoint(x: 16.5 * sc, y: s * (4.6 * sc + palpTwitch * s))
                )
                layer.stroke(palp, with: .color(palpCol), style: StrokeStyle(lineWidth: 1.05 * sc, lineCap: .round))

                var fang = Path()
                fang.move(to: CGPoint(x: 9.5 * sc, y: s * 1.1 * sc))
                fang.addQuadCurve(
                    to: CGPoint(x: 14.5 * sc, y: s * 0.45 * sc),
                    control: CGPoint(x: 13.2 * sc, y: s * 2.1 * sc)
                )
                layer.stroke(fang, with: .color(palpCol), style: StrokeStyle(lineWidth: 1.25 * sc, lineCap: .round))
            }

            // Razor-thin waist
            var waist = Path()
            waist.move(to: CGPoint(x: -2.5 * sc, y: 0))
            waist.addLine(to: CGPoint(x: -4.8 * sc, y: 0))
            layer.stroke(waist, with: .color(Color(red: 0.043, green: 0.051, blue: 0.075)), lineWidth: 1.4 * sc)

            // Pointed teardrop abdomen
            var abd = Path()
            abd.move(to: CGPoint(x: -4.5 * sc, y: 0))
            abd.addCurve(
                to: CGPoint(x: -24.5 * sc, y: 0),
                control1: CGPoint(x: -6.2 * sc, y: -4.2 * sc * breathe),
                control2: CGPoint(x: -16.8 * sc, y: -4.6 * sc * breathe)
            )
            abd.addCurve(
                to: CGPoint(x: -4.5 * sc, y: 0),
                control1: CGPoint(x: -16.8 * sc, y: 4.6 * sc * breathe),
                control2: CGPoint(x: -6.2 * sc, y: 4.2 * sc * breathe)
            )
            abd.closeSubpath()
            let abdGrad = Gradient(colors: [
                onLightSurface ? Color(red: 0.24, green: 0.28, blue: 0.36) : Color(red: 0.39, green: 0.44, blue: 0.57),
                onLightSurface ? Color(red: 0.063, green: 0.075, blue: 0.106) : Color(red: 0.094, green: 0.118, blue: 0.169),
                Color(red: 0.016, green: 0.020, blue: 0.031),
            ])
            layer.fill(abd, with: .radialGradient(abdGrad, center: CGPoint(x: -10.5 * sc, y: -1.6 * sc), startRadius: 0.6 * sc, endRadius: 12.5 * sc))
            layer.stroke(abd, with: .color(rimColor.opacity(onLightSurface ? 0.22 : 0.52)), lineWidth: 0.62 * sc)

            // Narrow crimson hourglass slit
            var hg = Path()
            hg.move(to: CGPoint(x: -19.2 * sc, y: 0))
            hg.addLine(to: CGPoint(x: -14.2 * sc, y: -1.15 * sc))
            hg.addLine(to: CGPoint(x: -12.2 * sc, y: -0.35 * sc))
            hg.addLine(to: CGPoint(x: -9.4 * sc, y: -1.05 * sc))
            hg.addLine(to: CGPoint(x: -7.2 * sc, y: 0))
            hg.addLine(to: CGPoint(x: -9.4 * sc, y: 1.05 * sc))
            hg.addLine(to: CGPoint(x: -12.2 * sc, y: 0.35 * sc))
            hg.addLine(to: CGPoint(x: -14.2 * sc, y: 1.15 * sc))
            hg.closeSubpath()
            layer.fill(hg, with: .color(Color(red: 0.83, green: 0.106, blue: 0.235)))

            // Narrow angular armored cephalothorax
            var ceph = Path()
            ceph.move(to: CGPoint(x: 10.5 * sc, y: 0))
            ceph.addCurve(
                to: CGPoint(x: -3.2 * sc, y: 0),
                control1: CGPoint(x: 9.0 * sc, y: -3.2 * sc),
                control2: CGPoint(x: 1.0 * sc, y: -3.7 * sc)
            )
            ceph.addCurve(
                to: CGPoint(x: 10.5 * sc, y: 0),
                control1: CGPoint(x: 1.0 * sc, y: 3.7 * sc),
                control2: CGPoint(x: 9.0 * sc, y: 3.2 * sc)
            )
            ceph.closeSubpath()
            let cephGrad = Gradient(colors: [
                onLightSurface ? Color(red: 0.28, green: 0.32, blue: 0.41) : Color(red: 0.42, green: 0.486, blue: 0.62),
                onLightSurface ? Color(red: 0.07, green: 0.082, blue: 0.122) : Color(red: 0.106, green: 0.13, blue: 0.188),
                Color(red: 0.02, green: 0.024, blue: 0.039),
            ])
            layer.fill(ceph, with: .radialGradient(cephGrad, center: CGPoint(x: 4.5 * sc, y: -1.4 * sc), startRadius: 0.5 * sc, endRadius: 7.2 * sc))
            layer.stroke(ceph, with: .color(rimColor.opacity(onLightSurface ? 0.24 : 0.55)), lineWidth: 0.62 * sc)

            // 6 sharp wet-ruby hunter eyes
            for s in [-1.0, 1.0] as [CGFloat] {
                layer.fill(
                    Path(ellipseIn: CGRect(x: (8.6 - 0.92) * sc, y: (s * 1.15 - 0.92) * sc, width: 1.84 * sc, height: 1.84 * sc)),
                    with: .color(Color(red: 0.85, green: 0.11, blue: 0.243))
                )
                layer.fill(
                    Path(ellipseIn: CGRect(x: (8.85 - 0.34) * sc, y: (s * 1.02 - 0.34) * sc, width: 0.68 * sc, height: 0.68 * sc)),
                    with: .color(.white)
                )
                layer.fill(
                    Path(ellipseIn: CGRect(x: (7.1 - 0.52) * sc, y: (s * 2.15 - 0.52) * sc, width: 1.04 * sc, height: 1.04 * sc)),
                    with: .color(Color(red: 0.69, green: 0.095, blue: 0.21))
                )
                layer.fill(
                    Path(ellipseIn: CGRect(x: (5.6 - 0.36) * sc, y: (s * 2.55 - 0.36) * sc, width: 0.72 * sc, height: 0.72 * sc)),
                    with: .color(rimColor.opacity(0.72))
                )
            }
        }
    }

    private func drawSilverSilk(context: inout GraphicsContext, from a: CGPoint, to b: CGPoint, sag: CGFloat, alpha: Double, thickness: CGFloat) {
        guard alpha > 0.02 else { return }
        let mid = CGPoint(x: (a.x + b.x) * 0.5, y: (a.y + b.y) * 0.5 + sag)

        var sh = Path()
        sh.move(to: CGPoint(x: a.x, y: a.y + 0.9))
        sh.addQuadCurve(to: CGPoint(x: b.x, y: b.y + 0.9), control: CGPoint(x: mid.x, y: mid.y + 1.1))
        context.stroke(sh, with: .color(Color(red: 0.09, green: 0.125, blue: 0.19).opacity(0.22 * alpha)), style: StrokeStyle(lineWidth: thickness + 0.6, lineCap: .round))

        var strand = Path()
        strand.move(to: a)
        strand.addQuadCurve(to: b, control: mid)
        let grad = Gradient(colors: [
            Color(red: 0.86, green: 0.89, blue: 0.95).opacity(0.55 * alpha),
            Color.white.opacity(0.95 * alpha),
            Color(red: 0.86, green: 0.89, blue: 0.95).opacity(0.60 * alpha),
        ])
        context.stroke(strand, with: .linearGradient(grad, startPoint: a, endPoint: b), style: StrokeStyle(lineWidth: thickness, lineCap: .round))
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

    private func solve2Bone(hip: CGPoint, foot: CGPoint, l1: CGFloat, l2: CGFloat, bendSign: CGFloat) -> CGPoint {
        let dx = foot.x - hip.x, dy = foot.y - hip.y
        let d = max(4, min(l1 + l2 - 0.3, hypot(dx, dy)))
        let base = atan2(dy, dx)
        let cosA = max(-1, min(1, (l1 * l1 + d * d - l2 * l2) / (2 * l1 * d)))
        let ang = base + bendSign * acos(cosA)
        return CGPoint(x: hip.x + cos(ang) * l1, y: hip.y + sin(ang) * l1)
    }

    private func easeOutExpo(_ t: CGFloat) -> CGFloat {
        t >= 1 ? 1 : 1 - pow(2, -10 * t)
    }

    private func easeInOutCubic(_ t: CGFloat) -> CGFloat {
        t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
    }
}
