import Foundation

@MainActor
final class CrawlerClient: ObservableObject {
    @Published var isConnected: Bool = false
    @Published var isCrawling: Bool = false
    @Published var statusMessage: String = "Подключаюсь к локальному бэкенду..."
    @Published var expandedQueries: [String: String] = [:]
    @Published var langHits: [String: Int] = [:]
    @Published var results: [CrawlResultItem] = []
    @Published var summary: String = ""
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
        cfg.timeoutIntervalForRequest = 15
        self.session = URLSession(configuration: cfg)
    }

    func connect() {
        reconnectTask?.cancel()
        disconnectSocketOnly()

        guard let url = URL(string: wsURLString) else { return }
        let task = session.webSocketTask(with: url)
        self.wsTask = task
        task.resume()

        Task {
            await fetchBackendConfig()
        }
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
                let decoded = try JSONDecoder().decode(BackendConfigStatus.self, from: data)
                backendStatus = decoded
                isConnected = true
                if !isCrawling {
                    statusMessage = providerLabel(lang: .ru)
                }
            }
        } catch {
            isConnected = false
            statusMessage = "Бэкенд не запущен (порт 8765)"
        }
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
            }
        } catch {
            pushLog("Не удалось обновить настройки бэкенда: \(error.localizedDescription)")
        }
    }

    func startCrawl(
        query: String,
        targetLang: TargetLang,
        sources: Set<SourceType>,
        languages: [String] = ["EN", "ZH", "JA", "DE", "KO", "RU"],
        maxResults: Int = 12
    ) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if wsTask == nil || !isConnected {
            connect()
        }

        results.removeAll()
        expandedQueries.removeAll()
        langHits.removeAll()
        summary = ""
        elapsedSeconds = 0
        logs.removeAll()
        isCrawling = true
        statusMessage = targetLang == .ru ? "Паук вылезает в сеть..." : "Deploying spider across the web..."
        pushLog(targetLang == .ru ? "> Запускаю портал: «\(trimmed)»" : "> Opening portal: \"\(trimmed)\"")

        spiderEngine?.startHunt(targetLang: targetLang)

        let body: [String: Any] = [
            "action": "crawl",
            "query": trimmed,
            "target_lang": targetLang.rawValue,
            "languages": languages,
            "sources": sources.isEmpty ? ["github", "video", "article"] : sources.map(\.rawValue),
            "max_results": maxResults,
            "deep_crawl": true
        ]

        guard let data = try? JSONSerialization.data(withJSONObject: body),
              let text = String(data: data, encoding: .utf8) else { return }

        wsTask?.send(.string(text)) { [weak self] err in
            if let err {
                Task { @MainActor in
                    self?.isConnected = false
                    self?.isCrawling = false
                    self?.statusMessage = "Ошибка связи с бэкендом: \(err.localizedDescription)"
                    self?.scheduleReconnect()
                }
            }
        }
    }

    func cancelCrawl() {
        wsTask?.send(.string("{\"action\":\"cancel\"}")) { _ in }
        isCrawling = false
        spiderEngine?.recallToNest()
    }

    func providerLabel(lang: TargetLang) -> String {
        switch backendStatus.llmProvider {
        case "gemini": return "Gemini API (\(backendStatus.geminiModel))"
        case "openai": return "OpenAI-compat (\(backendStatus.openaiModel))"
        case "ollama": return "Ollama (\(backendStatus.ollamaModel))"
        default: return lang == .ru ? "Zero-Key режим (бесплатно)" : "Zero-Key Mode (Free)"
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
                        self.statusMessage = "Соединение с бэкендом прервано"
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
            isCrawling = true
            let lang = (dict["target_lang"] as? String) == "en" ? TargetLang.en : .ru
            statusMessage = lang == .ru ? "Портал открыт — ищу на 6 языках..." : "Portal open — hunting across 6 languages..."

        case "log":
            if let msg = dict["message"] as? String {
                pushLog("> \(msg)")
            }

        case "queries_expanded":
            if let queries = dict["queries"] as? [String: String] {
                expandedQueries = queries
                pushLog("✓ Переведено на \(queries.count) языков")
            }

        case "node_discovered":
            if let nodeObj = dict["node"],
               let nodeData = try? JSONSerialization.data(withJSONObject: nodeObj),
               let node = try? JSONDecoder().decode(DiscoveredNodePayload.self, from: nodeData) {
                spiderEngine?.addDiscoveredNode(node)
                pushLog("• [\(node.lang)] \(node.source) — \(node.title.prefix(46))")
            }

        case "node_crawling":
            if let id = dict["id"] as? String {
                spiderEngine?.markNodeCrawling(id: id)
            }

        case "node_captured":
            if let resObj = dict["result"],
               let resData = try? JSONSerialization.data(withJSONObject: resObj),
               let item = try? JSONDecoder().decode(CrawlResultItem.self, from: resData) {
                spiderEngine?.markNodeCaptured(id: item.id)
                if !results.contains(where: { $0.id == item.id }) {
                    results.insert(item, at: 0)
                }
                langHits[item.originalLang, default: 0] += 1
                pushLog("✓ [\(item.originalLang)→\(item.targetLang.rawValue.uppercased())] \(item.translatedTitle.prefix(46))")
            }

        case "summary_ready":
            if let s = dict["summary"] as? String {
                summary = s
            }
            if let e = dict["elapsed_seconds"] as? Double {
                elapsedSeconds = e
            }

        case "crawl_complete":
            isCrawling = false
            let total = dict["total"] as? Int ?? results.count
            let elapsed = dict["elapsed_seconds"] as? Double ?? elapsedSeconds
            elapsedSeconds = elapsed
            let lang = spiderEngine?.targetLang ?? .ru
            statusMessage = lang == .ru
                ? "Готово: \(total) источников за \(String(format: "%.1f", elapsed))с"
                : "Done: \(total) sources in \(String(format: "%.1f", elapsed))s"

        case "error":
            isCrawling = false
            let msg = dict["message"] as? String ?? "Unknown error"
            let code = dict["code"] as? String ?? ""
            if code == "safety_blocked" {
                summary = msg
                spiderEngine?.recallToNest()
            }
            statusMessage = msg
            pushLog("! \(msg)")

        default:
            break
        }
    }

    private func pushLog(_ line: String) {
        logs.append(line)
        if logs.count > 4 {
            logs.removeFirst(logs.count - 4)
        }
    }
}
