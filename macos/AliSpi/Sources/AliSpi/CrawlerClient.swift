import AppKit
import Foundation

@MainActor
final class CrawlerClient: ObservableObject {
    @Published var isConnected: Bool = false
    @Published var isCrawling: Bool = false {
        didSet {
            spiderEngine?.setCrawling(isCrawling)
            if !isCrawling {
                endBrowserPhase()
                progress = nil
            }
        }
    }
    @Published var browsersOpen: Bool = false
    @Published var humanChecks: [HumanCheck] = []
    @Published var progress: CrawlProgress? = nil
    @Published var completion: CrawlCompletion? = nil
    @Published var statusMessage: String = TargetLang.say("Запускаюсь...", "Starting...")
    @Published var sessionId: String = ""
    @Published var currentWave: Int = 1
    @Published var followupQuery: String = ""
    @Published var expandedQueries: [String: String] = [:]
    private(set) var currentQuery: String = ""
    @Published var langHits: [String: Int] = [:]
    @Published var discoveredTabs: [DiscoveredNodePayload] = []
    @Published var results: [CrawlResultItem] = []
    @Published var topics: [MapTopic] = []
    /// Topics the user asked to look closer at, and those to leave out
    @Published private(set) var dug: Set<String> = []
    private var left: Set<String> = []
    @Published private(set) var isFinishing = false
    /// The search itself is on; afterwards the finds are saved and new topics cannot be dug into
    var isSearching: Bool { isCrawling && !isFinishing && ["search", "read", "deeper"].contains(progress?.stage ?? "search") }
    @Published var activeReading: LiveReadingSnapshot? = nil
    /// The page the user picked: it stays on screen while the spider goes on
    private(set) var pickedReading: String?
    private var readings: [String: String] = [:]  // the longer text of each page, for the reader
    @Published var summary: String = ""
    @Published var lastAskAnswer: AskAnswerPayload? = nil
    @Published var isAsking: Bool = false
    @Published var lastExportPath: String = ""
    /// The page that shows everything the search found.
    @Published var lastReportPath: String = ""
    @Published var exportedVideosCount: Int = 0
    @Published var elapsedSeconds: Double = 0
    @Published var logs: [String] = []
    @Published var backendStatus: BackendConfigStatus = BackendConfigStatus()

    let baseURLString: String
    let wsURLString: String
    weak var spiderEngine: SpiderEngine?

    private var wsTask: URLSessionWebSocketTask?
    private let session: URLSession
    private var reconnectTask: Task<Void, Never>?

    init(host: String = "127.0.0.1", port: Int = 8765) {
        self.baseURLString = "http://\(host):\(port)"
        self.wsURLString = "ws://\(host):\(port)/ws/crawl"
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 20
        self.session = URLSession(configuration: cfg)
    }

    func connect() {
        reconnectTask?.cancel()
        disconnectSocketOnly()

        guard let url = URL(string: wsURLString) else { return }
        let task = session.webSocketTask(with: url)
        self.wsTask = task
        task.resume()

        Task { await fetchBackendConfig() }
        receiveLoop(for: task)
    }

    func disconnect() {
        reconnectTask?.cancel()
        disconnectSocketOnly()
    }

    private func disconnectSocketOnly() {
        wsTask?.cancel(with: .goingAway, reason: nil)
        wsTask = nil
    }

    func fetchBackendConfig() async {
        guard let url = URL(string: "\(baseURLString)/config") else { return }
        do {
            let (data, resp) = try await session.data(from: url)
            if let http = resp as? HTTPURLResponse, http.statusCode == 200 {
                backendStatus = try JSONDecoder().decode(BackendConfigStatus.self, from: data)
                isConnected = true
                await loadAgeGateScript()
                if !isCrawling {
                    statusMessage = providerLabel(lang: .saved)
                }
            }
        } catch {
            isConnected = false
            statusMessage = TargetLang.say("Бэкенд не запущен (порт 8765)", "The backend is not running (port 8765)")
        }
    }

    /// Answers a plain "Are you 18?" page; the backend keeps the one copy used by Browser Mode too.
    private(set) var ageGateScript: String = ""

    func loadAgeGateScript() async {
        guard ageGateScript.isEmpty, let url = URL(string: "\(baseURLString)/age-gate.js"),
              let (data, resp) = try? await session.data(from: url), (resp as? HTTPURLResponse)?.statusCode == 200 else { return }
        ageGateScript = String(decoding: data, as: UTF8.self)
    }

    func updateBackendConfig(_ payload: [String: String]) async {
        guard let url = URL(string: "\(baseURLString)/config") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: payload)
        do {
            let (data, resp) = try await session.data(for: req)
            if let http = resp as? HTTPURLResponse, http.statusCode == 200 {
                backendStatus = try JSONDecoder().decode(BackendConfigStatus.self, from: data)
                isConnected = true
                let reply = try JSONSerialization.jsonObject(with: data) as? [String: Any]
                if reply?["settings_saved"] as? Bool == false {
                    pushLog(TargetLang.say("! Настройки действуют до перезапуска: Связка ключей их не сохранила", "! The settings last until restart: Keychain did not save them"))
                }
            }
        } catch {
            pushLog(TargetLang.say("! Не удалось обновить настройки", "! The settings were not updated") + ": \(error.localizedDescription)")
        }
    }

    func startCrawl(
        query: String,
        targetLang: TargetLang,
        sources: Set<SourceType>,
        languages: [String],
        deepResearch: Bool,
        saveToFolder: Bool = true,
        downloadVideos: Bool = true,
        maxResults: Int = 15,
        browserMode: Bool = false,
        maxVideos: Int = 3,
        allowAdult: Bool = false,
        saveCode: Bool = true
    ) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        currentQuery = trimmed

        if wsTask == nil || !isConnected { connect() }

        results.removeAll()
        forgetTopics()
        discoveredTabs.removeAll()
        expandedQueries.removeAll()
        langHits.removeAll()
        summary = ""
        followupQuery = ""
        lastAskAnswer = nil
        activeReading = nil
        lastExportPath = ""
        lastReportPath = ""
        exportedVideosCount = 0
        elapsedSeconds = 0
        currentWave = 1
        logs.removeAll()
        isCrawling = true
        humanChecks.removeAll()
        completion = nil
        progress = CrawlProgress(stage: "search", done: 0, total: 0, wave: 1, fraction: 0)
        browsersOpen = browserMode
        statusMessage = targetLang == .ru ? "Паук вышел на охоту..." : "The spider is hunting..."
        pushLog("> PORTAL OPEN: \(trimmed)")

        spiderEngine?.startHunt(targetLang: targetLang)

        let body: [String: Any] = [
            "action": "crawl",
            "query": trimmed,
            "target_lang": targetLang.rawValue,
            "languages": languages,
            "sources": sources.isEmpty ? SourceType.allCases.map(\.rawValue) : sources.map(\.rawValue),
            "max_results": deepResearch && !browserMode ? max(maxResults, 20) : maxResults,
            "deep_crawl": true,
            "deep_research": deepResearch,
            "save_to_folder": saveToFolder,
            "download_videos": downloadVideos,
            "browser_mode": browserMode,
            "max_videos": maxVideos,
            "allow_adult": allowAdult,
            "save_code": saveCode
        ]

        sendJSON(body)
    }

    private func endBrowserPhase() {
        if browsersOpen { browsersOpen = false }
        if !humanChecks.isEmpty { humanChecks.removeAll() }
    }

    func askFollowUp(question: String, targetLang: TargetLang) {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        isAsking = true
        pushLog("> ASK: \(q)")
        sendJSON([
            "action": "ask",
            "question": q,
            "target_lang": targetLang.rawValue,
            "session_id": sessionId
        ])
    }

    /// What the reader shows of a page: the beginning of its text where there is one, otherwise the description.
    func text(of item: CrawlResultItem) -> String {
        let read = readings[item.id] ?? ""
        return read.count > item.translatedSnippet.count ? read : item.translatedSnippet
    }

    var queryStems: [String] { Self.stems(of: Array(expandedQueries.values) + [currentQuery]) }

    /// Beginnings of the query's words, so that other forms of a word count too.
    private static func stems(of queries: [String]) -> [String] {
        let common: Set<String> = ["что", "как", "это", "про", "для", "или", "где", "статьи", "видео", "найди", "what", "how", "the", "and", "for", "with", "about", "from", "video", "articles", "github"]
        let words = queries.flatMap { $0.lowercased().replacingOccurrences(of: "ё", with: "е").split { !$0.isLetter && !$0.isNumber }.map(String.init) }.filter { $0.count > 2 && !common.contains($0) }
        return Array(Set(words.map { $0.count > 6 ? String($0.dropLast(3)) : $0.count > 4 ? String($0.dropLast(1)) : $0 }))
    }

    func pickReading(_ item: CrawlResultItem) {
        pickedReading = item.id
        focusReading(on: item)
    }

    func focusReading(on item: CrawlResultItem) {
        activeReading = LiveReadingSnapshot(
            id: item.id,
            source: item.source,
            lang: item.originalLang,
            title: item.translatedTitle,
            excerpt: text(of: item),
            highlights: item.highlights ?? [],
            wave: item.wave ?? 1,
            url: item.url
        )
    }

    private func forgetTopics() {
        topics.removeAll()
        readings.removeAll()
        pickedReading = nil
        dug.removeAll()
        left.removeAll()
        isFinishing = false
    }

    /// Finish now and make the report from what is found. Asked again, or before the first find, it simply stops.
    func enough() {
        guard isCrawling else { return }
        guard !isFinishing, !results.isEmpty else { return cancelCrawl() }
        isFinishing = true
        progress = CrawlProgress(stage: "finishing", done: 0, total: 0, wave: 1, fraction: max(0.8, progress?.fraction ?? 0))
        sendJSON(["action": "enough"])
    }

    func dig(_ topic: MapTopic) {
        dug.insert(topic.id)
        sendJSON(["action": "dig", "topic": topic.name])
    }

    func leave(_ topic: MapTopic) {
        left.insert(topic.id)
        topics.removeAll { $0.id == topic.id }
        sendJSON(["action": "leave", "topic": topic.name, "id": topic.id])
    }

    func cancelCrawl() {
        sendJSON(["action": "cancel"])
        if isCrawling { statusMessage = providerLabel(lang: .saved) }
        isCrawling = false
        spiderEngine?.recallToNest()
    }

    func resetAll(lang: TargetLang) {
        sendJSON(["action": "cancel"])
        isCrawling = false
        isAsking = false
        completion = nil
        sessionId = ""
        currentWave = 1
        followupQuery = ""
        expandedQueries.removeAll()
        langHits.removeAll()
        results.removeAll()
        forgetTopics()
        discoveredTabs.removeAll()
        activeReading = nil
        summary = ""
        lastAskAnswer = nil
        lastExportPath = ""
        lastReportPath = ""
        exportedVideosCount = 0
        elapsedSeconds = 0
        logs.removeAll()
        statusMessage = providerLabel(lang: lang)
        spiderEngine?.standBy()
    }

    func providerLabel(lang: TargetLang) -> String {
        switch backendStatus.llmProvider {
        case "gemini": return "Gemini (\(backendStatus.geminiModel))"
        case "openai": return "OpenAI (\(backendStatus.openaiModel))"
        case "ollama": return "Ollama (\(backendStatus.ollamaModel))"
        default: return lang == .ru ? "Zero-Key · SafeSearch" : "Zero-Key · SafeSearch"
        }
    }

    private func sendJSON(_ body: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: body),
              let text = String(data: data, encoding: .utf8) else { return }
        wsTask?.send(.string(text)) { [weak self] err in
            if let err {
                Task { @MainActor in
                    self?.isConnected = false
                    self?.isCrawling = false
                    self?.isAsking = false
                    self?.statusMessage = TargetLang.say("Ошибка связи", "Connection error") + ": \(err.localizedDescription)"
                    self?.scheduleReconnect()
                }
            }
        }
    }

    private func receiveLoop(for task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            Task { @MainActor in
                guard let self, self.wsTask === task else { return }
                switch result {
                case .success(let message):
                    self.isConnected = true
                    if case .string(let text) = message {
                        self.handleEventJSON(text)
                    }
                    self.receiveLoop(for: task)

                case .failure:
                    self.isConnected = false
                    if self.isCrawling {
                        self.isCrawling = false
                        self.statusMessage = TargetLang.say("Соединение с бэкендом прервано", "The connection to the backend was lost")
                    }
                    self.scheduleReconnect()
                }
            }
        }
    }

    private func scheduleReconnect() {
        reconnectTask?.cancel()
        reconnectTask = Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled else { return }
            self.connect()
        }
    }

    private func handleEventJSON(_ text: String) {
        guard let data = text.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let event = dict["event"] as? String else { return }

        switch event {
        case "portal_open":
            guard isCrawling else { break }  // stopped before the backend answered
            if let sid = dict["session_id"] as? String { sessionId = sid }
            let lang = (dict["target_lang"] as? String) == "en" ? TargetLang.en : .ru
            statusMessage = lang == .ru ? "Портал открыт — сканирую мир..." : "Portal open — scanning global web..."

        case "wave_started":
            currentWave = dict["wave"] as? Int ?? 2
            followupQuery = dict["query"] as? String ?? ""
            spiderEngine?.triggerWavePulse()
            pushLog("⚡ WAVE \(currentWave): \(followupQuery)")

        case "map":
            if let list = dict["topics"], let listData = try? JSONSerialization.data(withJSONObject: list),
               let fresh = try? JSONDecoder().decode([MapTopic].self, from: listData) {
                topics = fresh.filter { !left.contains($0.id) }
            }

        case "progress":
            guard isCrawling else { break }
            if isFinishing && dict["stage"] as? String == "read" { break }
            progress = CrawlProgress(
                stage: dict["stage"] as? String ?? "",
                done: dict["done"] as? Int ?? 0,
                total: dict["total"] as? Int ?? 0,
                wave: dict["wave"] as? Int ?? 1,
                fraction: min(1, max(0, dict["fraction"] as? Double ?? 0)),
                stagePercent: dict["stage_percent"] as? Int
            )

        case "human_check":
            let engine = dict["engine"] as? String ?? ""
            let now = Date()
            humanChecks.removeAll { $0.engine == engine }
            humanChecks.append(HumanCheck(
                engine: engine,
                browser: dict["browser"] as? String ?? "",
                startedAt: now,
                deadline: now.addingTimeInterval(max(1, dict["seconds"] as? Double ?? 90))
            ))
            NSApp.requestUserAttention(.criticalRequest)

        case "human_check_done":
            let engine = dict["engine"] as? String ?? ""
            humanChecks.removeAll { $0.engine == engine }

        case "browsers_closed":
            endBrowserPhase()

        case "log":
            if let msg = dict["message"] as? String { pushLog("> \(msg)") }

        case "queries_expanded":
            if let queries = dict["queries"] as? [String: String] {
                expandedQueries = queries
                pushLog("✓ EXPANDED → \(queries.keys.sorted().joined(separator: "/"))")
            }

        case "node_discovered":
            if let nodeObj = dict["node"],
               let nodeData = try? JSONSerialization.data(withJSONObject: nodeObj),
               let node = try? JSONDecoder().decode(DiscoveredNodePayload.self, from: nodeData) {
                spiderEngine?.addDiscoveredNode(node)
                if !discoveredTabs.contains(where: { $0.id == node.id || $0.url == node.url }) {
                    discoveredTabs.append(node)
                }
                pushLog("• [W\(node.wave ?? 1)|\(node.lang)] \(node.source) — \(node.title.prefix(40))")
            }

        case "node_crawling":
            if let id = dict["id"] as? String { spiderEngine?.markNodeCrawling(id: id) }

        case "node_reading":
            let id = dict["id"] as? String ?? ""
            let source = dict["source"] as? String ?? ""
            let lang = dict["lang"] as? String ?? "EN"
            let title = dict["title"] as? String ?? ""
            let excerpt = dict["excerpt"] as? String ?? ""
            readings[id] = excerpt
            let highlights = dict["highlights"] as? [String] ?? []
            let wave = dict["wave"] as? Int ?? 1
            let resolvedURL = (dict["url"] as? String)
                ?? discoveredTabs.first(where: { $0.id == id })?.url
            activeReading = LiveReadingSnapshot(
                id: id,
                source: source,
                lang: lang,
                title: title,
                excerpt: excerpt,
                highlights: highlights,
                wave: wave,
                url: resolvedURL
            )

        case "node_captured":
            if let resObj = dict["result"],
               let resData = try? JSONSerialization.data(withJSONObject: resObj),
               let item = try? JSONDecoder().decode(CrawlResultItem.self, from: resData) {
                spiderEngine?.markNodeCaptured(id: item.id)
                if !discoveredTabs.contains(where: { $0.id == item.id || $0.url == item.url }) {
                    discoveredTabs.append(DiscoveredNodePayload(
                        id: item.id,
                        type: item.type,
                        lang: item.originalLang,
                        source: item.source,
                        url: item.url,
                        title: item.translatedTitle,
                        wave: item.wave
                    ))
                }
                if !results.contains(where: { $0.id == item.id }) {
                    results.insert(item, at: 0)
                }
                langHits[item.originalLang, default: 0] += 1
                focusReading(on: item)
                pushLog("✓ [\(item.originalLang)→\(item.targetLang.rawValue.uppercased())] \(item.translatedTitle.prefix(42))")
            }

        case "export_ready":
            if let path = dict["export_path"] as? String {
                lastExportPath = path
            }
            lastReportPath = dict["report_path"] as? String ?? ""
            if let vc = dict["videos_downloaded"] as? Int {
                exportedVideosCount = vc
            }
            let folderName = URL(fileURLWithPath: lastExportPath).lastPathComponent
            pushLog("📂 SAVED → Desktop/AliSpi/\(folderName)" + (exportedVideosCount > 0 ? " (+\(exportedVideosCount) MP4)" : ""))

        case "summary_ready":
            if let s = dict["summary"] as? String { summary = s }
            if let e = dict["elapsed_seconds"] as? Double { elapsedSeconds = e }
            if let fq = dict["followup_query"] as? String, !fq.isEmpty { followupQuery = fq }

        case "crawl_complete":
            isCrawling = false
            let total = dict["total"] as? Int ?? results.count
            let elapsed = dict["elapsed_seconds"] as? Double ?? elapsedSeconds
            elapsedSeconds = elapsed
            let failures = dict["video_failures"] as? [[String: String]] ?? []
            completion = CrawlCompletion(
                pages: dict["pages"] as? Int ?? total,
                videos: dict["videos"] as? Int ?? 0,
                videosDownloaded: dict["videos_downloaded"] as? Int ?? 0,
                videoFailures: failures.map { "\($0["title"]?.prefix(50) ?? "") — \($0["reason"] ?? "")" },
                skippedSources: dict["skipped_sources"] as? [String] ?? [],
                saveError: dict["save_error"] as? String ?? "",
                seconds: elapsed
            )
            BrainMemory.shared.remember(results)
            NSSound(named: "Glass")?.play()
            NSApp.requestUserAttention(.informationalRequest)
            let lang = spiderEngine?.targetLang ?? .ru
            statusMessage = lang == .ru
                ? "Готово: \(total) источников за \(String(format: "%.1f", elapsed))с"
                : "Done: \(total) sources in \(String(format: "%.1f", elapsed))s"

        case "ask_answer":
            isAsking = false
            if let payloadObj = dict["payload"],
               let pData = try? JSONSerialization.data(withJSONObject: payloadObj),
               let ans = try? JSONDecoder().decode(AskAnswerPayload.self, from: pData) {
                lastAskAnswer = ans
                pushLog("✓ ASK READY (\(ans.citations.count) citations)")
            }

        case "error":
            isCrawling = false
            isAsking = false
            let msg = dict["message"] as? String ?? "Unknown error"
            let code = dict["code"] as? String ?? ""
            summary = msg  // the status line is too narrow for a whole message
            if code == "safety_blocked" { spiderEngine?.standBy() }
            statusMessage = msg
            pushLog("! \(msg)")

        default:
            break
        }
    }

    private func pushLog(_ line: String) {
        logs.append(line)
        if logs.count > 6 {
            logs.removeFirst(logs.count - 6)
        }
    }
}
