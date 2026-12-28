import AppKit
import SwiftUI

struct HUDView: View {
    @ObservedObject var client: CrawlerClient
    @ObservedObject var engine: SpiderEngine

    @State private var query: String = ""
    @State private var targetLang: TargetLang = .ru
    @State private var enabledSources: Set<SourceType> = [.github, .video, .article]
    @State private var activeFilter: SourceType? = nil
    @State private var showSettings: Bool = false
    @State private var expandedOrigIds: Set<String> = []
    @State private var copiedId: String? = nil

    var onHideHUD: () -> Void

    private let presets: [(label: String, query: String)] = [
        ("Swift Metal шейдеры", "Swift Metal particle compute shader tutorial"),
        ("AI веб-краулеры 2026", "open source AI web crawler LLM Python"),
        ("Локальный LLM агент", "local multi agent streaming FastAPI SwiftUI")
    ]

    var filteredResults: [CrawlResultItem] {
        guard let filter = activeFilter else { return client.results }
        return client.results.filter { $0.type == filter }
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().opacity(0.25)
            searchSection

            if !client.expandedQueries.isEmpty {
                languageStrip
            }

            if client.isCrawling || !client.results.isEmpty || !client.summary.isEmpty {
                Divider().opacity(0.25)
                resultsDrawer
            }

            footerTicker
        }
        .frame(width: 620)
        .frame(maxHeight: 680)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.35), radius: 24, x: 0, y: 12)
        .sheet(isPresented: $showSettings) {
            SettingsSheetView(client: client)
        }
    }

    // MARK: - Top Bar
    private var headerBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                Circle()
                    .fill(client.isConnected ? Color.green : Color.orange)
                    .frame(width: 8, height: 8)
                Text("ARACHNID")
                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                Text(client.providerLabel(lang: targetLang))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            // Output language toggle
            Picker("", selection: $targetLang) {
                Text("RU").tag(TargetLang.ru)
                Text("EN").tag(TargetLang.en)
            }
            .pickerStyle(.segmented)
            .frame(width: 78)

            // 1 spider vs Swarm x3
            Button {
                engine.swarmMode.toggle()
            } label: {
                Text(engine.swarmMode ? (targetLang == .ru ? "Рой ×3" : "Swarm ×3") : (targetLang == .ru ? "1 паук" : "1 spider"))
                    .font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(engine.swarmMode ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.08))
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)

            // Toggle screen overlay
            Button {
                engine.overlayEnabled.toggle()
            } label: {
                Image(systemName: engine.overlayEnabled ? "eye.fill" : "eye.slash")
                    .font(.system(size: 12))
                    .foregroundStyle(engine.overlayEnabled ? Color.accentColor : .secondary)
            }
            .buttonStyle(.plain)
            .help(targetLang == .ru ? "Показать/скрыть паука поверх окон" : "Toggle desktop spider overlay")

            // Recall to portal
            Button {
                client.cancelCrawl()
            } label: {
                Image(systemName: "arrow.uturn.up.circle")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help(targetLang == .ru ? "Вернуть паука в портал" : "Recall spider to portal")

            // BYOK Settings
            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help(targetLang == .ru ? "Настройки ключей (BYOK)" : "API Key Settings (BYOK)")

            // Hide HUD
            Button(action: onHideHUD) {
                Image(systemName: "minus.circle")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help(targetLang == .ru ? "Свернуть в менюбар" : "Minimize to menu bar")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: - Search Input & Presets
    private var searchSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField(
                        targetLang == .ru
                            ? "Спроси что угодно: видео, GitHub, код, статьи на всех языках..."
                            : "Ask anything: videos, GitHub code, articles across all languages...",
                        text: $query
                    )
                    .textFieldStyle(.plain)
                    .font(.system(size: 13.5))
                    .onSubmit { launchSearch() }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Color.primary.opacity(0.07))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                Button(action: launchSearch) {
                    HStack(spacing: 5) {
                        Image(systemName: client.isCrawling ? "bolt.circle.fill" : "bolt.fill")
                        Text(targetLang == .ru ? "Выпустить" : "Crawl")
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .padding(.horizontal, 13)
                    .padding(.vertical, 8)
                    .background(Color.accentColor)
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            HStack(spacing: 6) {
                // Source selectors
                ForEach(SourceType.allCases, id: \.self) { src in
                    let on = enabledSources.contains(src)
                    Button {
                        if on && enabledSources.count > 1 {
                            enabledSources.remove(src)
                        } else {
                            enabledSources.insert(src)
                        }
                    } label: {
                        Text(src.label(lang: targetLang))
                            .font(.system(size: 11, weight: .medium))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(on ? engine.colorFor(src).opacity(0.22) : Color.primary.opacity(0.05))
                            .foregroundStyle(on ? engine.colorFor(src) : .secondary)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Divider().frame(height: 14).opacity(0.3)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(presets, id: \.query) { preset in
                            Button {
                                query = preset.query
                                launchSearch()
                            } label: {
                                Text(preset.label)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3.5)
                                    .background(Color.primary.opacity(0.06))
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: - Multilingual Fan-out Pills
    private var languageStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(["EN", "ZH", "JA", "DE", "KO", "RU"], id: \.self) { code in
                    if let qText = client.expandedQueries[code] {
                        let hits = client.langHits[code] ?? 0
                        HStack(spacing: 4) {
                            Text(code)
                                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                            Text(qText)
                                .font(.system(size: 10.5))
                                .lineLimit(1)
                                .frame(maxWidth: 92)
                            if hits > 0 {
                                Text("\(hits)")
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .padding(.horizontal, 4)
                                    .background(Color.accentColor)
                                    .foregroundStyle(.white)
                                    .clipShape(Capsule())
                            }
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3.5)
                        .background(hits > 0 ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.05))
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 8)
        }
    }

    // MARK: - Results Drawer
    private var resultsDrawer: some View {
        VStack(spacing: 8) {
            // AI / Cross-lingual summary
            if !client.summary.isEmpty || client.isCrawling {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Label(
                            targetLang == .ru ? "Сводка по всем языкам" : "Cross-Lingual Summary",
                            systemImage: "sparkles"
                        )
                        .font(.system(size: 11.5, weight: .semibold))
                        Spacer()
                        if client.elapsedSeconds > 0 {
                            Text(String(format: "%.1fs", client.elapsedSeconds))
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }
                    Text(client.summary.isEmpty
                         ? (targetLang == .ru ? "Паук собирает и переводит источники..." : "Spider is capturing and translating sources...")
                         : client.summary)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.055))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(.horizontal, 14)
                .padding(.top, 8)
            }

            // Filter tabs
            HStack(spacing: 6) {
                filterPill(title: targetLang == .ru ? "Все (\(client.results.count))" : "All (\(client.results.count))", type: nil)
                ForEach(SourceType.allCases, id: \.self) { src in
                    let count = client.results.filter { $0.type == src }.count
                    filterPill(title: "\(src.label(lang: targetLang)) (\(count))", type: src)
                }
                Spacer()
            }
            .padding(.horizontal, 14)

            // Scrollable cards
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(filteredResults) { item in
                        resultCard(item)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 10)
            }
            .frame(maxHeight: 340)
        }
    }

    private func filterPill(title: String, type: SourceType?) -> some View {
        let selected = activeFilter == type
        return Button {
            activeFilter = type
        } label: {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(selected ? Color.accentColor : Color.primary.opacity(0.07))
                .foregroundStyle(selected ? .white : .primary)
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
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(col)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(col.opacity(0.16))
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))

                Text("\(item.originalLang) → \(item.targetLang.rawValue.uppercased())")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)

                Text(item.source)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Spacer()

                if item.originalLang.lowercased() != item.targetLang.rawValue {
                    Button(showOrig ? (targetLang == .ru ? "Скрыть" : "Hide") : (targetLang == .ru ? "Оригинал" : "Original")) {
                        if showOrig {
                            expandedOrigIds.remove(item.id)
                        } else {
                            expandedOrigIds.insert(item.id)
                        }
                    }
                    .font(.system(size: 10.5))
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                }

                Button {
                    if let url = URL(string: item.url) {
                        NSWorkspace.shared.open(url)
                    }
                } label: {
                    Image(systemName: "arrow.up.right.square")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help(item.url)
            }

            Button {
                if let url = URL(string: item.url) {
                    NSWorkspace.shared.open(url)
                }
            } label: {
                Text(item.translatedTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .multilineTextAlignment(.leading)
                    .foregroundStyle(.primary)
            }
            .buttonStyle(.plain)

            Text(item.translatedSnippet)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .lineLimit(3)

            if showOrig {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.originalTitle)
                        .font(.system(size: 11, weight: .medium))
                    Text(item.originalSnippet)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
                .padding(7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.05))
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }

            // Clone command for GitHub repos
            if let code = item.extra?.code, !code.isEmpty {
                HStack {
                    Text(code)
                        .font(.system(size: 10.5, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(code, forType: .string)
                        copiedId = item.id
                    } label: {
                        Image(systemName: copiedId == item.id ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color.black.opacity(0.22))
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }

            // Translated YouTube transcript timestamps
            if let timestamps = item.extra?.timestamps, !timestamps.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(timestamps.prefix(3), id: \.self) { ts in
                        Text("• \(ts)")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }

            if !item.meta.isEmpty {
                Text(item.meta)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.045))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    // MARK: - Footer Ticker
    private var footerTicker: some View {
        HStack(spacing: 8) {
            Text(client.logs.last ?? client.statusMessage)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer()
            if !client.isConnected {
                Button(targetLang == .ru ? "Переподключить" : "Reconnect") {
                    client.connect()
                }
                .font(.system(size: 10.5))
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Color.black.opacity(0.14))
    }

    private func launchSearch() {
        client.startCrawl(
            query: query,
            targetLang: targetLang,
            sources: enabledSources
        )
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
            Text("Настройки провайдеров (BYOK / Open Source)")
                .font(.headline)
            Text("Все поля опциональны — без ключей Arachnid работает в бесплатном Zero-Key режиме. Добавь ключ LLM для глубокой AI-сводки и умного перефразирования.")
                .font(.caption)
                .foregroundStyle(.secondary)

            Form {
                SecureField("Gemini API Key", text: $geminiKey)
                SecureField("OpenAI / OpenRouter API Key", text: $openaiKey)
                TextField("OpenAI Base URL", text: $openaiBase)
                TextField("Ollama Model (напр. qwen2.5:7b)", text: $ollamaModel)
                SecureField("GitHub Token (выше лимит)", text: $githubToken)
                TextField("SearXNG URL (напр. http://127.0.0.1:8080)", text: $searxngUrl)
            }
            .formStyle(.grouped)

            HStack {
                Text("Активно сейчас: \(client.backendStatus.llmProvider)")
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
        .frame(width: 460)
    }
}
