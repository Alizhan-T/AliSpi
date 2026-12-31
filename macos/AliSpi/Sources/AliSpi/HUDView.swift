import AppKit
import SwiftUI

/// Content of the main window: Spotlight-style search, dedicated Reset button,
/// clean Options popover, Knowledge Graph, Live Reader, and automatic MP4/folder export.
struct HUDView: View {
    @ObservedObject var client: CrawlerClient
    @ObservedObject var engine: SpiderEngine

    @State private var query: String = ""
    @State private var askInput: String = ""
    @AppStorage(TargetLang.key) private var targetLang: TargetLang = .initial
    @State private var viewMode: HUDViewMode = .hunt
    @AppStorage("deepResearch") private var deepResearch: Bool = false
    @AppStorage("browserMode") private var browserMode: Bool = true
    @AppStorage("browserPages") private var browserPages: Int = 6
    @AppStorage("videoLimit") private var videoLimit: Int = 3
    @AppStorage("saveCode") private var saveCode: Bool = true
    @AppStorage("allowAdult") private var allowAdult: Bool = false
    @State private var askingAge: Bool = false
    @AppStorage("languageScope") private var languageScope: String = "auto"
    @State private var saveToFolder: Bool = true
    @State private var downloadVideos: Bool = true
    @State private var enabledSources: Set<SourceType> = Set(SourceType.allCases)
    @State private var activeFilter: SourceType? = nil
    @State private var selectedResultId: String? = nil
    @State private var showOptions: Bool = false
    @State private var showSettings: Bool = false
    @State private var expandedOrigIds: Set<String> = []
    @State private var copiedId: String? = nil
    @State private var showLaunchIntro: Bool = true
    @FocusState private var searchFocused: Bool
    @StateObject private var report = ReportController()
    @StateObject private var updates = Updates()

    @State private var modeBeforeBrowserSearch: HUDViewMode? = nil

    /// Mini mode is a small floating window of a fixed width; other modes fill a normal resizable window.
    static let compactWidth: CGFloat = 720
    var onCompactChange: (Bool) -> Void
    var onCompactHeight: (CGFloat) -> Void

    private let langs6 = ["EN", "ZH", "JA", "DE", "KO", "RU"]
    private let langs10 = ["EN", "ZH", "JA", "DE", "KO", "RU", "FR", "ES", "PT", "IT"]

    private var presets: [(label: String, query: String)] {
        [
            ("Swift Metal", "Swift Metal particle compute shader tutorial"),
            (targetLang == .ru ? "AI краулеры" : "AI crawlers", "open source AI web crawler LLM Python"),
            (targetLang == .ru ? "Elden Ring гайд" : "Elden Ring guide", "Elden Ring complete walkthrough guide"),
        ]
    }

    var filteredResults: [CrawlResultItem] {
        guard let filter = activeFilter else { return client.results }
        return client.results.filter { $0.type == filter }
    }

    private func modeTitle(_ mode: HUDViewMode) -> String {
        switch (mode, targetLang) {
        case (.hunt, .ru): return "Охота"
        case (.hunt, .en): return "Hunt"
        case (.split, .ru): return "Граф"
        case (.split, .en): return "Graph"
        case (.results, .ru): return "Список"
        case (.results, .en): return "List"
        case (.report, .ru): return "Отчёт"
        case (.report, .en): return "Report"
        case (.compact, .ru): return "Мини"
        case (.compact, .en): return "Mini"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            appleToolbar
            spotlightSearchBar
            humanCheckBanner
            progressStrip

            if viewMode != .compact {
                if !client.expandedQueries.isEmpty {
                    languageChipsBar
                }

                if viewMode == .hunt {
                    LiveHuntSplitView(
                        client: client,
                        engine: engine,
                        targetLang: targetLang,
                        onQuickQuery: { q in
                            query = q
                            launchSearch()
                        }
                    )
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)
                    .frame(maxHeight: .infinity)
                } else if viewMode == .split {
                    HStack(spacing: 10) {
                        KnowledgeGraphView(
                            client: client,
                            engine: engine,
                            selectedResultId: $selectedResultId,
                            targetLang: targetLang
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                        LiveReaderView(client: client, engine: engine, targetLang: targetLang)
                            .frame(width: 390)
                            .frame(maxHeight: .infinity)
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)
                    .frame(maxHeight: .infinity)
                } else if viewMode == .report {
                    ReportView(report: report, path: client.lastReportPath, ru: targetLang == .ru)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 10)
                        .frame(maxHeight: .infinity)
                } else {
                    resultsListView
                }

                appleAskFooter
            } else {
                compactStatusBar
            }
        }
        .frame(width: viewMode == .compact ? Self.compactWidth : nil)
        .fixedSize(horizontal: false, vertical: viewMode == .compact)
        .background(
            GeometryReader { geo in
                Color.clear
                    .onAppear { reportCompactHeight(geo.size.height) }
                    .onChange(of: geo.size.height) { _, height in reportCompactHeight(height) }
            }
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Color(red: 0.06, green: 0.065, blue: 0.085).opacity(0.82)
            }
            .ignoresSafeArea()  // continue under the title bar
        )
        .overlay {
            if showLaunchIntro {
                LaunchIntroOverlay {
                    showLaunchIntro = false
                    searchFocused = true
                }
                .ignoresSafeArea()
            }
        }
        .defaultFocus($searchFocused, true)  // ready to type; otherwise macOS outlines the first button
        .onChange(of: viewMode) { _, mode in onCompactChange(mode == .compact) }
        .onChange(of: client.lastReportPath) { _, path in
            if path.isEmpty && viewMode == .report { viewMode = .hunt }
        }
        .task { await updates.check() }
        .onChange(of: targetLang) { NotificationCenter.default.post(name: TargetLang.changed, object: nil) }
        .onChange(of: client.browsersOpen) { _, open in
            if !open { restoreModeAfterBrowserSearch() }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showSettings) {
            SettingsSheetView(client: client)
        }
    }

    // MARK: - Clean Apple Unified Titlebar
    private var appleToolbar: some View {
        HStack(spacing: 12) {
            // App identity + subtle live indicator
            HStack(spacing: 8) {
                Circle()
                    .fill(client.isConnected ? Color(red: 0.19, green: 0.82, blue: 0.45) : Color.orange)
                    .frame(width: 8, height: 8)
                    .help(client.isConnected ? (targetLang == .ru ? "Паук готов" : "Ready") : (targetLang == .ru ? "Запускаюсь…" : "Starting…"))
            }

            // Native Apple Segmented Pill Switcher
            HStack(spacing: 2) {
                ForEach(HUDViewMode.allCases.filter { $0 != .report || !client.lastReportPath.isEmpty }, id: \.self) { mode in
                    Button {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                            modeBeforeBrowserSearch = nil  // an explicit choice wins over auto-restore
                            viewMode = mode
                        }
                    } label: {
                        Text(modeTitle(mode))
                            .font(.system(size: 12, weight: viewMode == mode ? .semibold : .medium))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(viewMode == mode ? Color.white.opacity(0.16) : Color.clear)
                            .foregroundStyle(viewMode == mode ? .white : .white.opacity(0.72))
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(Color.black.opacity(0.24))
            .clipShape(Capsule())

            Spacer()

            if let release = updates.newer {
                Button { NSWorkspace.shared.open(release.page) } label: {
                    Label(targetLang == .ru ? "Вышла версия \(release.version)" : "Version \(release.version) is out", systemImage: "arrow.down.circle")
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.10))
                        .foregroundStyle(.white)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(targetLang == .ru ? "Открыть страницу загрузки" : "Open the download page")
            }

            // Open Saved Desktop Folder (appears cleanly once saved!)
            if !client.lastExportPath.isEmpty {
                Button {
                    NSWorkspace.shared.open(URL(fileURLWithPath: client.lastExportPath))
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "folder.fill")
                            .font(.system(size: 12))
                        Text(client.exportedVideosCount > 0
                             ? (targetLang == .ru ? "Папка · \(client.exportedVideosCount) MP4" : "Folder · \(client.exportedVideosCount) MP4")
                             : (targetLang == .ru ? "Папка" : "Folder"))
                            .font(.system(size: 12, weight: .medium))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color(red: 0.19, green: 0.82, blue: 0.45).opacity(0.22))
                    .foregroundStyle(Color(red: 0.35, green: 0.92, blue: 0.58))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(client.lastExportPath)
            }

            // Dedicated Reset ("Сброс") button
            Button(action: performReset) {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 12, weight: .medium))
                    Text(targetLang == .ru ? "Сброс" : "Reset")
                        .font(.system(size: 12, weight: .medium))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.white.opacity(0.08))
                .foregroundStyle(.white.opacity(0.85))
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .help(targetLang == .ru ? "Очистить поиск, граф и вернуть паука" : "Clear search, graph, and recall spider")

            // Clean Options Popover (all switches neatly tucked inside!)
            Button {
                showOptions.toggle()
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 14.5, weight: .medium))
                    .frame(width: 28, height: 28)
                    .background(showOptions ? Color.white.opacity(0.18) : Color.white.opacity(0.08))
                    .foregroundStyle(.white.opacity(0.9))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .help(targetLang == .ru ? "Параметры охоты и сохранения" : "Crawl & export options")
            .popover(isPresented: $showOptions, arrowEdge: .bottom) {
                optionsPopover
            }

            // API Keys Settings
            Button { showSettings = true } label: {
                Image(systemName: "key.horizontal")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 28, height: 28)
                    .background(Color.white.opacity(0.08))
                    .foregroundStyle(.white.opacity(0.8))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .help(targetLang == .ru ? "API-ключи (BYOK / SearXNG)" : "API Keys (BYOK / SearXNG)")
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 10)
    }

    // MARK: - Progress & Completion
    @ViewBuilder
    private var progressStrip: some View {
        let green = Color(red: 0.19, green: 0.82, blue: 0.45)
        if let progress = client.progress {
            VStack(spacing: 6) {
                HStack {
                    Text(progress.label(lang: targetLang))
                        .font(.system(size: 13, weight: .medium))
                    Spacer()
                    Text("\(Int(progress.fraction * 100))%")
                        .font(.system(size: 13, weight: .semibold, design: .monospaced))
                }
                .foregroundStyle(.white.opacity(0.9))
                ProgressView(value: progress.fraction)
                    .progressViewStyle(.linear)
                    .tint(green)
                    .animation(.easeOut(duration: 0.3), value: progress.fraction)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        } else if let done = client.completion {
            let accent = done.isEmpty ? Color.orange : green
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: done.isEmpty ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(accent)
                VStack(alignment: .leading, spacing: 3) {
                    Text(done.title(lang: targetLang))
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(done.details(lang: targetLang))
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.85))
                    ForEach(done.problems(lang: targetLang), id: \.self) { line in
                        Text(line)
                            .font(.system(size: 12))
                            .foregroundStyle(Color(red: 1.0, green: 0.78, blue: 0.16))
                            .lineLimit(2)
                    }
                }
                Spacer()
                if !client.lastReportPath.isEmpty {
                    Button(targetLang == .ru ? "Открыть отчёт" : "Open report") {
                        viewMode = .report
                    }
                    .controlSize(.regular)
                    .buttonStyle(.borderedProminent)
                    .tint(green)
                }
                if !client.lastExportPath.isEmpty {
                    Button(targetLang == .ru ? "Открыть папку" : "Open folder") {
                        NSWorkspace.shared.open(URL(fileURLWithPath: client.lastExportPath))
                    }
                    .controlSize(.regular)
                }
                Button {
                    client.completion = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.7))
                }
                .buttonStyle(.plain)
                .help(targetLang == .ru ? "Скрыть" : "Dismiss")
            }
            .padding(12)
            .background(accent.opacity(0.16))
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
    }

    // MARK: - Human Check Banner
    @ViewBuilder
    private var humanCheckBanner: some View {
        ForEach(client.humanChecks) { check in
            HStack(spacing: 12) {
                Image(systemName: "hand.raised.fill")
                    .font(.system(size: 20, weight: .semibold))
                VStack(alignment: .leading, spacing: 2) {
                    Text(targetLang == .ru ? "\(check.engine) просит проверку" : "\(check.engine) needs a human check")
                        .font(.system(size: 15, weight: .bold))
                    Text(targetLang == .ru ? "Пройди её в окне \(check.browser), паук ждёт" : "Complete it in the \(check.browser) window, the spider is waiting")
                        .font(.system(size: 13, weight: .medium))
                }
                Spacer()
                Text(timerInterval: check.startedAt...check.deadline, countsDown: true)
                    .font(.system(size: 17, weight: .bold, design: .monospaced))
                    .frame(width: 60, alignment: .trailing)
            }
            .foregroundStyle(.black)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color(red: 1.0, green: 0.78, blue: 0.16))
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
    }

    // MARK: - Apple Options Popover
    private var optionsPopover: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(targetLang == .ru ? "Параметры AliSpi" : "AliSpi Options")
                .font(.system(size: 14.5, weight: .semibold))

            HStack {
                Text(targetLang == .ru ? "Язык ответа" : "Output language")
                    .font(.system(size: 13))
                Spacer()
                Picker("", selection: $targetLang) {
                    Text("Русский").tag(TargetLang.ru)
                    Text("English").tag(TargetLang.en)
                }
                .pickerStyle(.segmented)
                .frame(width: 140)
            }

            Divider().opacity(0.25)

            Toggle(targetLang == .ru ? "Искать в моих браузерах" : "Search in my browsers", isOn: $browserMode)
                .font(.system(size: 13))
            if browserMode {
                HStack {
                    Text(targetLang == .ru ? "Страниц за поиск" : "Pages per search")
                        .font(.system(size: 13))
                    Spacer()
                    Picker("", selection: $browserPages) {
                        Text("3").tag(3)
                        Text("6").tag(6)
                        Text("10").tag(10)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 120)
                }
            }

            HStack {
                Text(targetLang == .ru ? "Языки поиска" : "Search languages")
                    .font(.system(size: 13))
                Spacer()
                Picker("", selection: $languageScope) {
                    Text(targetLang == .ru ? "Мой" : "Mine").tag("auto")
                    Text("6").tag("6")
                    Text("10").tag("10")
                }
                .pickerStyle(.segmented)
                .frame(width: 140)
            }
            .disabled(browserMode)
            .help(targetLang == .ru ? "«Мой» — язык запроса и английский" : "Mine: the query's language plus English")
            Toggle(targetLang == .ru ? "Глубокая охота: идти дальше по ссылкам" : "Deep hunt: go on by links", isOn: $deepResearch)
                .font(.system(size: 13))
                .disabled(browserMode)
            Toggle(targetLang == .ru ? "Рой хищников (×3 паука)" : "Predator Swarm (×3 spiders)", isOn: $engine.swarmMode)
                .font(.system(size: 13))
            Toggle(targetLang == .ru ? "Паук поверх всех окон" : "Desktop spider overlay", isOn: $engine.overlayEnabled)
                .font(.system(size: 13))
            Toggle(targetLang == .ru ? "Паук ходит за курсором" : "Spider follows the cursor", isOn: $engine.followCursor)
                .font(.system(size: 13))
                .disabled(!engine.overlayEnabled)

            HStack {
                Text(targetLang == .ru ? "Скорость паука" : "Spider speed")
                    .font(.system(size: 13))
                Spacer()
                Picker("", selection: $engine.speedMultiplier) {
                    Text("1×").tag(CGFloat(1.0))
                    Text("2×").tag(CGFloat(2.0))
                    Text("4×").tag(CGFloat(4.0))
                }
                .pickerStyle(.segmented)
                .frame(width: 120)
            }

            HStack(spacing: 7) {
                Text(targetLang == .ru ? "Цвет паука" : "Spider colour")
                    .font(.system(size: 13))
                Spacer()
                ForEach(SpiderStyle.allCases) { style in
                    Button { engine.style = style } label: {
                        Circle()
                            .fill(style.swatch)
                            .overlay(Circle().fill(style.accent).frame(width: 6, height: 6))
                            .frame(width: 19, height: 19)
                            .overlay(Circle().strokeBorder(.white.opacity(engine.style == style ? 0.95 : 0.22), lineWidth: engine.style == style ? 2 : 1))
                    }
                    .buttonStyle(.plain)
                    .help(style.title(ru: targetLang == .ru))
                    .accessibilityLabel(style.title(ru: targetLang == .ru))
                }
            }

            Divider().opacity(0.25)

            Toggle(targetLang == .ru ? "Сохранять в папку на Рабочий стол" : "Auto-save folder to Desktop", isOn: $saveToFolder)
                .font(.system(size: 13))
            Toggle(targetLang == .ru ? "Скачивать найденные видео (.mp4)" : "Download found videos (.mp4)", isOn: $downloadVideos)
                .font(.system(size: 13))
                .disabled(!saveToFolder)
            Stepper(value: $videoLimit, in: 1...20) {
                Text(targetLang == .ru ? "Сколько видео скачивать: \(videoLimit)" : "Videos to download: \(videoLimit)")
                    .font(.system(size: 13))
            }
            .disabled(!saveToFolder || !downloadVideos)
            Toggle(targetLang == .ru ? "Сохранять код найденных проектов (.zip)" : "Save the code of found projects (.zip)", isOn: $saveCode)
                .font(.system(size: 13))
                .disabled(!saveToFolder)
                .help(targetLang == .ru ? "Архив только для чтения: AliSpi ничего не запускает" : "For reading only: AliSpi never runs it")

            Divider().opacity(0.25)

            Toggle(targetLang == .ru ? "Материалы 18+" : "Adult content (18+)", isOn: Binding(
                get: { allowAdult },
                set: { wanted in
                    if wanted { askingAge = true } else { allowAdult = false }
                }
            ))
            .font(.system(size: 13))
            .help(targetLang == .ru
                ? "Работает только для запросов, где это прямо указано. Остальные поиски фильтруются как обычно."
                : "Applies only to queries that ask for it. Other searches stay filtered.")
            .alert(targetLang == .ru ? "Тебе уже есть 18 лет?" : "Are you 18 or older?", isPresented: $askingAge) {
                Button(targetLang == .ru ? "Да, мне есть 18" : "Yes, I am 18 or older") { allowAdult = true }
                Button(targetLang == .ru ? "Нет" : "No", role: .cancel) {}
            } message: {
                Text(targetLang == .ru
                    ? "AliSpi будет сам отвечать «да» на такой же вопрос на сайтах. Проверки по документам, лицу или карте он не проходит."
                    : "AliSpi will also answer \"yes\" when a site asks the same question. It never passes checks by document, face or card.")
            }
        }
        .padding(16)
        .frame(width: 330)
    }

    private var stopsWithReport: Bool { client.isCrawling && !client.isFinishing && !client.results.isEmpty }

    private var mainButtonTitle: String {
        guard client.isCrawling else { return targetLang == .ru ? "Найти" : "Hunt" }
        return stopsWithReport ? (targetLang == .ru ? "Хватит" : "Enough") : (targetLang == .ru ? "Стоп" : "Stop")
    }

    private var mainButtonHelp: String {
        guard client.isCrawling else { return "" }
        return stopsWithReport
            ? (targetLang == .ru ? "Закончить сейчас и собрать отчёт из найденного" : "Finish now and make the report from what is found")
            : (targetLang == .ru ? "Остановить без отчёта" : "Stop without a report")
    }

    // MARK: - Hero Spotlight Search Bar
    private var spotlightSearchBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                HStack(spacing: 9) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(.white.opacity(0.72))

                    TextField(
                        targetLang == .ru
                            ? "Что найти? Видео, GitHub, гайды, статьи на всех языках..."
                            : "Search anything: videos, GitHub, guides, papers across all languages...",
                        text: $query
                    )
                    .textFieldStyle(.plain)
                    .font(.system(size: 15.5))
                    .foregroundStyle(.white)
                    .focused($searchFocused)
                    .onSubmit { launchSearch() }

                    if !query.isEmpty {
                        Button {
                            query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 15))
                                .foregroundStyle(.white.opacity(0.65))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 14)
                .frame(height: 42)
                .background(Color.white.opacity(0.085))
                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8)
                )

                Button(action: client.isCrawling ? client.enough : launchSearch) {
                    HStack(spacing: 7) {
                        if client.isCrawling {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white)
                        } else {
                            Image(systemName: "bolt.fill")
                                .font(.system(size: 13))
                        }
                        Text(mainButtonTitle)
                            .font(.system(size: 14.5, weight: .semibold))
                    }
                    .padding(.horizontal, 18)
                    .frame(height: 42)
                    .background(
                        LinearGradient(
                            colors: client.isCrawling
                                ? [Color.white.opacity(0.18), Color.white.opacity(0.13)]
                                : [Color(red: 1.0, green: 0.22, blue: 0.38), Color(red: 0.88, green: 0.12, blue: 0.34)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(!client.isCrawling && query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .help(mainButtonHelp)
            }

            // Subtle source selectors + presets
            HStack(spacing: 7) {
                ForEach(SourceType.allCases, id: \.self) { src in
                    let on = enabledSources.contains(src)
                    let col = engine.colorFor(src)
                    Button {
                        if on && enabledSources.count > 1 { enabledSources.remove(src) }
                        else { enabledSources.insert(src) }
                    } label: {
                        Text(src.label(lang: targetLang))
                            .font(.system(size: 12, weight: .medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(on ? col.opacity(0.18) : Color.white.opacity(0.04))
                            .foregroundStyle(on ? col : .white.opacity(0.65))
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                if viewMode != .compact {
                    HStack(spacing: 6) {
                        ForEach(presets, id: \.query) { preset in
                            Button {
                                query = preset.query
                                launchSearch()
                            } label: {
                                Text(preset.label)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.white.opacity(0.72))
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(Color.white.opacity(0.055))
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }

    private var languageChipsBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(langs10, id: \.self) { code in
                    if let qText = client.expandedQueries[code] {
                        let hits = client.langHits[code] ?? 0
                        HStack(spacing: 5) {
                            Text(code)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(hits > 0 ? .white : .white.opacity(0.72))
                            Text(qText)
                                .font(.system(size: 11))
                                .foregroundStyle(.white.opacity(0.72))
                                .lineLimit(1)
                                .frame(maxWidth: 90)
                            if hits > 0 {
                                Text("\(hits)")
                                    .font(.system(size: 11, weight: .bold))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Color.white.opacity(0.22))
                                    .foregroundStyle(.white)
                                    .clipShape(Capsule())
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(Color.white.opacity(hits > 0 ? 0.10 : 0.04))
                        .clipShape(Capsule())
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
        }
    }

    // MARK: - Results List View
    private var resultsListView: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                filterPill(title: targetLang == .ru ? "Все (\(client.results.count))" : "All (\(client.results.count))", type: nil)
                ForEach(SourceType.allCases, id: \.self) { src in
                    let count = client.results.filter { $0.type == src }.count
                    filterPill(title: "\(src.label(lang: targetLang)) (\(count))", type: src)
                }
                Spacer()
                if client.elapsedSeconds > 0 {
                    Text(String(format: "%.1fs", client.elapsedSeconds))
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.65))
                }
            }
            .padding(.horizontal, 16)

            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(filteredResults) { item in
                        resultCard(item)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func filterPill(title: String, type: SourceType?) -> some View {
        let selected = activeFilter == type
        return Button { activeFilter = type } label: {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 4.5)
                .background(selected ? Color.white.opacity(0.18) : Color.white.opacity(0.05))
                .foregroundStyle(selected ? .white : .white.opacity(0.72))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func resultCard(_ item: CrawlResultItem) -> some View {
        let col = engine.colorFor(item.type)
        let showOrig = expandedOrigIds.contains(item.id)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                Text(item.type.label(lang: targetLang))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(col)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(col.opacity(0.16))
                    .clipShape(Capsule())

                Text("\(item.originalLang) → \(item.targetLang.rawValue.uppercased())")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.65))

                Text(item.source)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)

                Spacer()

                if item.originalLang.lowercased() != item.targetLang.rawValue {
                    Button(showOrig ? (targetLang == .ru ? "Скрыть" : "Hide") : (targetLang == .ru ? "Оригинал" : "Original")) {
                        if showOrig { expandedOrigIds.remove(item.id) } else { expandedOrigIds.insert(item.id) }
                    }
                    .font(.system(size: 12, weight: .medium))
                    .buttonStyle(.plain)
                    .foregroundStyle(Color(red: 0.2, green: 0.78, blue: 0.98))
                }

                Button {
                    if let u = URL(string: item.url) { NSWorkspace.shared.open(u) }
                } label: {
                    Image(systemName: "arrow.up.right.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(.white.opacity(0.72))
                }
                .buttonStyle(.plain)
            }

            Button {
                if let u = URL(string: item.url) { NSWorkspace.shared.open(u) }
            } label: {
                Text(item.translatedTitle)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.leading)
            }
            .buttonStyle(.plain)

            Text(item.translatedSnippet)
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.72))
                .lineLimit(3)

            if showOrig {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.originalTitle).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.85))
                    Text(item.originalSnippet).font(.system(size: 12)).foregroundStyle(.white.opacity(0.72)).lineLimit(3)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white.opacity(0.05))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            if let code = item.extra?.code, !code.isEmpty {
                HStack {
                    Text(code).font(.system(size: 12, design: .monospaced)).foregroundStyle(Color(red: 0.35, green: 0.92, blue: 0.58)).lineLimit(1)
                    Spacer()
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(code, forType: .string)
                        copiedId = item.id
                    } label: {
                        Image(systemName: copiedId == item.id ? "checkmark" : "doc.on.doc").font(.system(size: 12))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.black.opacity(0.35))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            if let timestamps = item.extra?.timestamps, !timestamps.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(timestamps.prefix(3), id: \.self) { ts in
                        Text("• \(ts)").font(.system(size: 12)).foregroundStyle(.white.opacity(0.72)).lineLimit(1)
                    }
                }
            }

            if !item.meta.isEmpty {
                Text(item.meta).font(.system(size: 11)).foregroundStyle(.white.opacity(0.65))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 0.8))
    }

    // MARK: - Clean Apple Ask Footer
    private var appleAskFooter: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 13))
                    .foregroundStyle(Color(red: 1.0, green: 0.78, blue: 0.16))
                TextField(
                    targetLang == .ru
                        ? "Задать вопрос по найденному..."
                        : "Ask a follow-up about captured sources...",
                    text: $askInput
                )
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(.white)
                .onSubmit { submitAsk() }
            }
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(Color.white.opacity(0.07))
            .clipShape(Capsule())

            Button(action: submitAsk) {
                Text(client.isAsking ? "..." : (targetLang == .ru ? "Спросить" : "Ask"))
                    .font(.system(size: 13, weight: .semibold))
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .background(Color.white.opacity(0.14))
                    .foregroundStyle(.white)
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(askInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || client.isAsking)

            Text(client.statusMessage)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.65))
                .lineLimit(1)
                .frame(maxWidth: 210, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color.black.opacity(0.22))
    }

    private var compactStatusBar: some View {
        HStack(spacing: 8) {
            Text(client.logs.last ?? client.statusMessage)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.72))
                .lineLimit(1)
            Spacer()
            if !client.results.isEmpty {
                Button(targetLang == .ru ? "Открыть (\(client.results.count))" : "Open (\(client.results.count))") {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                        viewMode = .hunt
                    }
                }
                .font(.system(size: 12, weight: .semibold))
                .buttonStyle(.plain)
                .foregroundStyle(Color(red: 1.0, green: 0.22, blue: 0.38))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color.black.opacity(0.2))
    }

    private func performReset() {
        query = ""
        askInput = ""
        activeFilter = nil
        selectedResultId = nil
        expandedOrigIds.removeAll()
        client.resetAll(lang: targetLang)
    }

    private func reportCompactHeight(_ height: CGFloat) {
        if viewMode == .compact { onCompactHeight(height) }
    }

    private func restoreModeAfterBrowserSearch() {
        guard let mode = modeBeforeBrowserSearch else { return }
        modeBeforeBrowserSearch = nil
        viewMode = mode
    }

    private func launchSearch() {
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let isFullScreen = NSApp.keyWindow?.styleMask.contains(.fullScreen) == true
        if browserMode && viewMode != .compact && !isFullScreen {
            // Browser windows would cover the app: keep progress and CAPTCHA requests visible in a small floating window
            modeBeforeBrowserSearch = viewMode
            viewMode = .compact
        }
        client.startCrawl(
            query: query,
            targetLang: targetLang,
            sources: enabledSources,
            languages: languageScope == "10" ? langs10 : (languageScope == "6" ? langs6 : ["AUTO"]),
            deepResearch: deepResearch,
            saveToFolder: saveToFolder,
            downloadVideos: saveToFolder && downloadVideos,
            maxResults: browserMode ? browserPages : 15,
            browserMode: browserMode,
            maxVideos: videoLimit,
            allowAdult: allowAdult,
            saveCode: saveCode
        )
    }

    private func submitAsk() {
        let q = askInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        askInput = ""
        if client.results.isEmpty {
            query = q
            launchSearch()
            return
        }
        if viewMode == .results { viewMode = .hunt }
        client.askFollowUp(question: q, targetLang: targetLang)
    }
}

struct SettingsSheetView: View {
    @ObservedObject var client: CrawlerClient
    @Environment(\.dismiss) private var dismiss

    @State private var geminiKey: String = ""
    @State private var openaiKey: String = ""
    @State private var openaiBase: String = ""
    @State private var ollamaModel: String = ""
    @State private var githubToken: String = ""
    @State private var searxngUrl: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(TargetLang.say("Настройки провайдеров (BYOK / SearXNG)", "Provider settings (BYOK / SearXNG)"))
                .font(.headline)
            Text(TargetLang.say("Все ключи опциональны — без них AliSpi работает в бесплатном Zero-Key режиме. Подними ./scripts/start_searxng.sh и вставь http://127.0.0.1:8080 для 70+ поисковиков.", "All keys are optional: without them AliSpi works in the free Zero-Key mode. For 70+ search engines, start ./scripts/start_searxng.sh and enter http://127.0.0.1:8080."))
                .font(.caption)
                .foregroundStyle(.secondary)

            Form {
                SecureField("Gemini API Key", text: $geminiKey)
                SecureField("OpenAI / OpenRouter API Key", text: $openaiKey)
                TextField(TargetLang.say("OpenAI Base URL (пусто — без изменений)", "OpenAI Base URL (empty: no change)"), text: $openaiBase)
                TextField(TargetLang.say("Ollama Model (напр. qwen2.5:7b)", "Ollama Model (e.g. qwen2.5:7b)"), text: $ollamaModel)
                SecureField(TargetLang.say("GitHub Token (выше лимит)", "GitHub Token (higher limit)"), text: $githubToken)
                TextField("SearXNG URL (http://127.0.0.1:8080)", text: $searxngUrl)
            }
            .formStyle(.grouped)

            Text(TargetLang.say("Ключи хранятся в Связке ключей macOS и остаются после перезапуска.", "Keys are kept in the macOS Keychain and stay after a restart."))
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack {
                Text(TargetLang.say("Провайдер", "Provider") + ": \(client.backendStatus.llmProvider) · SearXNG: \(client.backendStatus.searxngConfigured ? "ON" : "OFF")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(TargetLang.say("Удалить ключи", "Delete keys"), role: .destructive) {
                    Task {
                        await client.updateBackendConfig([
                            "gemini_api_key": "", "openai_api_key": "", "github_token": "", "tavily_api_key": ""
                        ])
                        dismiss()
                    }
                }
                Button(TargetLang.say("Отмена", "Cancel")) { dismiss() }
                Button(TargetLang.say("Применить", "Apply")) {
                    var payload: [String: String] = [:]
                    if !geminiKey.isEmpty { payload["gemini_api_key"] = geminiKey }
                    if !openaiKey.isEmpty { payload["openai_api_key"] = openaiKey }
                    if !openaiBase.isEmpty { payload["openai_base_url"] = openaiBase }
                    if !ollamaModel.isEmpty { payload["ollama_model"] = ollamaModel }
                    if !githubToken.isEmpty { payload["github_token"] = githubToken }
                    if !searxngUrl.isEmpty { payload["searxng_url"] = searxngUrl }
                    Task {
                        await client.updateBackendConfig(payload)
                        dismiss()
                    }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 560)
    }
}
