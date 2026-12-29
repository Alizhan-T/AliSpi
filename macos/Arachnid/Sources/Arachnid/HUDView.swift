import AppKit
import SwiftUI

struct HUDView: View {
    @ObservedObject var client: CrawlerClient
    @ObservedObject var engine: SpiderEngine

    @State private var query: String = ""
    @State private var askInput: String = ""
    @State private var targetLang: TargetLang = .ru
    @State private var viewMode: HUDViewMode = .split
    @State private var deepResearch: Bool = false
    @State private var allTenLanguages: Bool = false
    @State private var saveToFolder: Bool = true
    @State private var downloadVideos: Bool = false
    @State private var enabledSources: Set<SourceType> = Set(SourceType.allCases)
    @State private var activeFilter: SourceType? = nil
    @State private var selectedResultId: String? = nil
    @State private var showSettings: Bool = false
    @State private var expandedOrigIds: Set<String> = []
    @State private var copiedId: String? = nil

    var onHideHUD: () -> Void

    private let langs6 = ["EN", "ZH", "JA", "DE", "KO", "RU"]
    private let langs10 = ["EN", "ZH", "JA", "DE", "KO", "RU", "FR", "ES", "PT", "IT"]

    private let presets: [(label: String, query: String)] = [
        ("Swift Metal шейдеры", "Swift Metal particle compute shader tutorial"),
        ("AI краулеры 2026", "open source AI web crawler LLM Python"),
        ("Локальный LLM агент", "local multi agent streaming FastAPI SwiftUI")
    ]

    var filteredResults: [CrawlResultItem] {
        guard let filter = activeFilter else { return client.results }
        return client.results.filter { $0.type == filter }
    }

    var body: some View {
        VStack(spacing: 0) {
            topTerminalBar
            Divider().overlay(Color.white.opacity(0.1))
            searchBarSection

            if viewMode != .compact {
                if !client.expandedQueries.isEmpty {
                    languageFanoutStrip
                }

                Divider().overlay(Color.white.opacity(0.1))

                if viewMode == .split {
                    splitWorkspace
                } else {
                    resultsListView
                }

                Divider().overlay(Color.white.opacity(0.1))
                askBottomBar
            } else {
                compactTicker
            }
        }
        .frame(width: viewMode == .compact ? 660 : 940)
        .frame(height: viewMode == .compact ? nil : 620)
        .background(Color(red: 0.03, green: 0.04, blue: 0.068).opacity(0.95))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.55), radius: 30, x: 0, y: 14)
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showSettings) {
            SettingsSheetView(client: client)
        }
    }

    // MARK: - Cyber-Terminal Header
    private var topTerminalBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Circle()
                    .fill(client.isConnected ? Color(red: 0.16, green: 0.86, blue: 0.56) : Color.orange)
                    .frame(width: 7, height: 7)
                Text("ARACHNID")
                    .font(.system(size: 12, weight: .black, design: .monospaced))
                    .foregroundStyle(.white)
                Text("v0.2")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Color(red: 1.0, green: 0.18, blue: 0.48))
            }

            // View Mode Tabs (SPLIT | RESULTS | COMPACT)
            HStack(spacing: 3) {
                ForEach(HUDViewMode.allCases, id: \.self) { mode in
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            viewMode = mode
                        }
                    } label: {
                        Text(mode.rawValue)
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(viewMode == mode ? Color(red: 0.98, green: 0.76, blue: 0.18) : Color.white.opacity(0.06))
                            .foregroundStyle(viewMode == mode ? .black : .white.opacity(0.72))
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                    .buttonStyle(.plain)
                }
            }

            Spacer()

            // Language Output RU / EN
            HStack(spacing: 2) {
                ForEach(TargetLang.allCases, id: \.self) { lg in
                    Button {
                        targetLang = lg
                    } label: {
                        Text(lg.rawValue.uppercased())
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(targetLang == lg ? Color(red: 0.13, green: 0.85, blue: 0.95) : Color.clear)
                            .foregroundStyle(targetLang == lg ? .black : .white.opacity(0.65))
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
            .background(Color.white.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 5))

            // 6 vs 10 Languages
            togglePill(
                label: allTenLanguages ? "10 LANGS" : "6 LANGS",
                active: allTenLanguages,
                color: Color(red: 0.13, green: 0.85, blue: 0.95)
            ) { allTenLanguages.toggle() }

            // Deep Research (2 Waves)
            togglePill(
                label: deepResearch ? "DEEP ×2" : "FAST ×1",
                active: deepResearch,
                color: Color(red: 0.98, green: 0.76, blue: 0.18)
            ) { deepResearch.toggle() }

            // Auto-save to Desktop folder & optional MP4 download
            togglePill(
                label: saveToFolder ? "SAVE ON" : "SAVE OFF",
                active: saveToFolder,
                color: Color(red: 0.16, green: 0.86, blue: 0.56)
            ) { saveToFolder.toggle() }

            if saveToFolder {
                togglePill(
                    label: "+MP4",
                    active: downloadVideos,
                    color: Color(red: 1.0, green: 0.22, blue: 0.48)
                ) { downloadVideos.toggle() }
            }

            if !client.lastExportPath.isEmpty {
                Button {
                    NSWorkspace.shared.open(URL(fileURLWithPath: client.lastExportPath))
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "folder.fill")
                        Text(targetLang == .ru ? "Папка" : "Folder")
                    }
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3.5)
                    .background(Color(red: 0.16, green: 0.86, blue: 0.56))
                    .foregroundStyle(.black)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                }
                .buttonStyle(.plain)
                .help(client.lastExportPath)
            }

            // 1 Spider vs Swarm x3
            togglePill(
                label: engine.swarmMode ? "SWARM ×3" : "1 SPIDER",
                active: engine.swarmMode,
                color: Color(red: 1.0, green: 0.18, blue: 0.48)
            ) { engine.swarmMode.toggle() }

            // Speed cycle (1x -> 2x -> 4x)
            Button {
                engine.speedMultiplier = engine.speedMultiplier == 1.0 ? 2.0 : (engine.speedMultiplier == 2.0 ? 4.0 : 1.0)
            } label: {
                Text("\(Int(engine.speedMultiplier))x")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Color.white.opacity(0.07))
                    .foregroundStyle(.white.opacity(0.85))
                    .clipShape(RoundedRectangle(cornerRadius: 4))
            }
            .buttonStyle(.plain)
            .help("Скорость паука")

            // Overlay eye, recall, settings, hide
            Button { engine.overlayEnabled.toggle() } label: {
                Image(systemName: engine.overlayEnabled ? "eye.fill" : "eye.slash")
                    .font(.system(size: 11.5))
                    .foregroundStyle(engine.overlayEnabled ? Color(red: 1.0, green: 0.18, blue: 0.48) : .white.opacity(0.45))
            }
            .buttonStyle(.plain)

            Button { client.cancelCrawl() } label: {
                Image(systemName: "arrow.uturn.up.circle")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.6))
            }
            .buttonStyle(.plain)

            Button { showSettings = true } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.6))
            }
            .buttonStyle(.plain)

            Button(action: onHideHUD) {
                Image(systemName: "minus.circle")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.6))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.03))
    }

    private func togglePill(label: String, active: Bool, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                .padding(.horizontal, 7)
                .padding(.vertical, 3.5)
                .background(active ? color.opacity(0.22) : Color.white.opacity(0.06))
                .foregroundStyle(active ? color : .white.opacity(0.65))
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(active ? color.opacity(0.6) : Color.clear, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 4))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Search & Source Bar
    private var searchBarSection: some View {
        VStack(spacing: 7) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "terminal")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color(red: 1.0, green: 0.18, blue: 0.48))
                    TextField(
                        targetLang == .ru
                            ? "Поиск по всему открытому вебу (GitHub, YouTube, Bilibili, Reddit, SO, arXiv, OpenAlex, Habr, Qiita)..."
                            : "Search the entire open web (GitHub, YouTube, Bilibili, Reddit, SO, arXiv, OpenAlex, Qiita)...",
                        text: $query
                    )
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundStyle(.white)
                    .onSubmit { launchSearch() }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.white.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 7))

                Button(action: launchSearch) {
                    HStack(spacing: 5) {
                        Image(systemName: client.isCrawling ? "bolt.circle.fill" : "bolt.fill")
                        Text(targetLang == .ru ? "ВЫПУСТИТЬ" : "DEPLOY")
                            .font(.system(size: 11, weight: .black, design: .monospaced))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7.5)
                    .background(Color(red: 1.0, green: 0.18, blue: 0.48))
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            HStack(spacing: 6) {
                ForEach(SourceType.allCases, id: \.self) { src in
                    let on = enabledSources.contains(src)
                    let col = engine.colorFor(src)
                    Button {
                        if on && enabledSources.count > 1 { enabledSources.remove(src) }
                        else { enabledSources.insert(src) }
                    } label: {
                        Text("\(src.shortGlyph) \(src.label(lang: targetLang))")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(on ? col.opacity(0.18) : Color.white.opacity(0.04))
                            .foregroundStyle(on ? col : .white.opacity(0.45))
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Divider().frame(height: 12).overlay(Color.white.opacity(0.18))

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(presets, id: \.query) { preset in
                            Button {
                                query = preset.query
                                launchSearch()
                            } label: {
                                Text(preset.label)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.white.opacity(0.65))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(Color.white.opacity(0.05))
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var languageFanoutStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                ForEach(langs10, id: \.self) { code in
                    if let qText = client.expandedQueries[code] {
                        let hits = client.langHits[code] ?? 0
                        HStack(spacing: 4) {
                            Text(code)
                                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(hits > 0 ? Color(red: 0.98, green: 0.76, blue: 0.18) : .white.opacity(0.6))
                            Text(qText)
                                .font(.system(size: 9.5))
                                .foregroundStyle(.white.opacity(0.55))
                                .lineLimit(1)
                                .frame(maxWidth: 80)
                            if hits > 0 {
                                Text("\(hits)")
                                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                                    .padding(.horizontal, 4)
                                    .background(Color(red: 0.98, green: 0.76, blue: 0.18))
                                    .foregroundStyle(.black)
                                    .clipShape(Capsule())
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(Color.white.opacity(hits > 0 ? 0.08 : 0.03))
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 6)
        }
    }

    // MARK: - SPLIT Mode (Graph Left + Live Wireframe Reader Right)
    private var splitWorkspace: some View {
        HStack(spacing: 0) {
            KnowledgeGraphView(client: client, engine: engine, selectedResultId: $selectedResultId)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider().overlay(Color.white.opacity(0.12))

            LiveReaderView(client: client, targetLang: targetLang)
                .frame(width: 410)
                .frame(maxHeight: .infinity)
        }
        .frame(maxHeight: .infinity)
    }

    // MARK: - RESULTS Mode (Full Filterable Cards)
    private var resultsListView: some View {
        VStack(spacing: 8) {
            HStack(spacing: 5) {
                filterPill(title: targetLang == .ru ? "Все (\(client.results.count))" : "All (\(client.results.count))", type: nil)
                ForEach(SourceType.allCases, id: \.self) { src in
                    let count = client.results.filter { $0.type == src }.count
                    filterPill(title: "\(src.label(lang: targetLang)) (\(count))", type: src)
                }
                Spacer()
                if client.elapsedSeconds > 0 {
                    Text(String(format: "%.1fs · W%d", client.elapsedSeconds, client.currentWave))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.55))
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)

            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(filteredResults) { item in
                        resultCard(item)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func filterPill(title: String, type: SourceType?) -> some View {
        let selected = activeFilter == type
        return Button { activeFilter = type } label: {
            Text(title)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(selected ? Color(red: 1.0, green: 0.18, blue: 0.48) : Color.white.opacity(0.06))
                .foregroundStyle(selected ? .white : .white.opacity(0.75))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func resultCard(_ item: CrawlResultItem) -> some View {
        let col = engine.colorFor(item.type)
        let showOrig = expandedOrigIds.contains(item.id)

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(item.type.label(lang: targetLang))
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(col)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(col.opacity(0.16))
                    .clipShape(RoundedRectangle(cornerRadius: 4))

                if let w = item.wave, w > 1 {
                    Text("W\(w)")
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color(red: 0.98, green: 0.76, blue: 0.18).opacity(0.22))
                        .foregroundStyle(Color(red: 0.98, green: 0.76, blue: 0.18))
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }

                Text("\(item.originalLang)→\(item.targetLang.rawValue.uppercased())")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.55))

                Text(item.source)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)

                Spacer()

                if item.originalLang.lowercased() != item.targetLang.rawValue {
                    Button(showOrig ? (targetLang == .ru ? "Скрыть" : "Hide") : (targetLang == .ru ? "Оригинал" : "Original")) {
                        if showOrig { expandedOrigIds.remove(item.id) } else { expandedOrigIds.insert(item.id) }
                    }
                    .font(.system(size: 10, design: .monospaced))
                    .buttonStyle(.plain)
                    .foregroundStyle(Color(red: 0.13, green: 0.85, blue: 0.95))
                }

                Button {
                    if let u = URL(string: item.url) { NSWorkspace.shared.open(u) }
                } label: {
                    Image(systemName: "arrow.up.right.square")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.65))
                }
                .buttonStyle(.plain)
            }

            Button {
                if let u = URL(string: item.url) { NSWorkspace.shared.open(u) }
            } label: {
                Text(item.translatedTitle)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.leading)
            }
            .buttonStyle(.plain)

            Text(item.translatedSnippet)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.72))
                .lineLimit(3)

            if showOrig {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.originalTitle).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.white.opacity(0.85))
                    Text(item.originalSnippet).font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.6)).lineLimit(3)
                }
                .padding(7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white.opacity(0.05))
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }

            if let code = item.extra?.code, !code.isEmpty {
                HStack {
                    Text(code).font(.system(size: 10, design: .monospaced)).foregroundStyle(Color(red: 0.16, green: 0.86, blue: 0.56)).lineLimit(1)
                    Spacer()
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(code, forType: .string)
                        copiedId = item.id
                    } label: {
                        Image(systemName: copiedId == item.id ? "checkmark" : "doc.on.doc").font(.system(size: 10.5))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.black.opacity(0.4))
                .clipShape(RoundedRectangle(cornerRadius: 5))
            }

            if let timestamps = item.extra?.timestamps, !timestamps.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(timestamps.prefix(3), id: \.self) { ts in
                        Text("• \(ts)").font(.system(size: 10, design: .monospaced)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                    }
                }
            }

            if !item.meta.isEmpty {
                Text(item.meta).font(.system(size: 10, design: .monospaced)).foregroundStyle(.white.opacity(0.42))
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.035))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
    }

    // MARK: - Bottom Ask Results Follow-Up Bar
    private var askBottomBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Text("ASK")
                    .font(.system(size: 9.5, weight: .black, design: .monospaced))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color(red: 0.98, green: 0.76, blue: 0.18).opacity(0.22))
                    .foregroundStyle(Color(red: 0.98, green: 0.76, blue: 0.18))
                    .clipShape(RoundedRectangle(cornerRadius: 4))

                TextField(
                    targetLang == .ru
                        ? "Спроси по собранным источникам (напр. «какой репозиторий быстрее и почему?»)"
                        : "Ask a follow-up question about captured sources...",
                    text: $askInput
                )
                .textFieldStyle(.plain)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(.white)
                .onSubmit { submitAsk() }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5.5)
            .background(Color.white.opacity(0.05))
            .clipShape(RoundedRectangle(cornerRadius: 6))

            Button(action: submitAsk) {
                Text(client.isAsking ? "..." : (targetLang == .ru ? "Спросить" : "Ask"))
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5.5)
                    .background(Color(red: 0.13, green: 0.85, blue: 0.95).opacity(0.2))
                    .foregroundStyle(Color(red: 0.13, green: 0.85, blue: 0.95))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .disabled(askInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || client.isAsking)

            Text(client.statusMessage)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.white.opacity(0.5))
                .lineLimit(1)
                .frame(maxWidth: 210, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color.black.opacity(0.35))
    }

    private var compactTicker: some View {
        HStack(spacing: 8) {
            Text(client.logs.last ?? client.statusMessage)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(Color(red: 0.98, green: 0.76, blue: 0.18))
                .lineLimit(1)
            Spacer()
            if !client.results.isEmpty {
                Button("SPLIT (\(client.results.count))") {
                    viewMode = .split
                }
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .buttonStyle(.plain)
                .foregroundStyle(Color(red: 0.13, green: 0.85, blue: 0.95))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.4))
    }

    private func launchSearch() {
        client.startCrawl(
            query: query,
            targetLang: targetLang,
            sources: enabledSources,
            languages: allTenLanguages ? langs10 : langs6,
            deepResearch: deepResearch,
            saveToFolder: saveToFolder,
            downloadVideos: saveToFolder && downloadVideos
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
        if viewMode == .results { viewMode = .split }
        client.askFollowUp(question: q, targetLang: targetLang)
    }
}

struct SettingsSheetView: View {
    @ObservedObject var client: CrawlerClient
    @Environment(\.dismiss) private var dismiss

    @State private var geminiKey: String = ""
    @State private var openaiKey: String = ""
    @State private var openaiBase: String = "https://api.openai.com/v1"
    @State private var ollamaModel: String = ""
    @State private var githubToken: String = ""
    @State private var searxngUrl: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Настройки провайдеров (BYOK / SearXNG 70+)")
                .font(.headline)
            Text("Все ключи опциональны — без них Arachnid работает в бесплатном Zero-Key режиме. Подними ./scripts/start_searxng.sh и вставь http://127.0.0.1:8080 для поиска по 70+ движкам.")
                .font(.caption)
                .foregroundStyle(.secondary)

            Form {
                SecureField("Gemini API Key", text: $geminiKey)
                SecureField("OpenAI / OpenRouter API Key", text: $openaiKey)
                TextField("OpenAI Base URL", text: $openaiBase)
                TextField("Ollama Model (напр. qwen2.5:7b)", text: $ollamaModel)
                SecureField("GitHub Token (выше лимит)", text: $githubToken)
                TextField("SearXNG URL (http://127.0.0.1:8080)", text: $searxngUrl)
            }
            .formStyle(.grouped)

            HStack {
                Text("Провайдер: \(client.backendStatus.llmProvider) · SearXNG: \(client.backendStatus.searxngConfigured ? "ON" : "OFF")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Отмена") { dismiss() }
                Button("Применить") {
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
        .frame(width: 480)
    }
}
