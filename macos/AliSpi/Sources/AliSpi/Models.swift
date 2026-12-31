import Foundation

enum SourceType: String, Codable, CaseIterable, Hashable {
    case github
    case video
    case forum
    case paper
    case article

    func label(lang: TargetLang) -> String {
        switch (self, lang) {
        case (.github, _): return "GitHub/AI"
        case (.video, .ru): return "Видео"
        case (.video, .en): return "Videos"
        case (.forum, .ru): return "Форумы"
        case (.forum, .en): return "Forums"
        case (.paper, .ru): return "Научка"
        case (.paper, .en): return "Papers"
        case (.article, .ru): return "Статьи"
        case (.article, .en): return "Articles"
        }
    }

    var shortGlyph: String {
        switch self {
        case .github: return "</>"
        case .video: return "▶"
        case .forum: return "⌘"
        case .paper: return "∑"
        case .article: return "≡"
        }
    }
}

enum TargetLang: String, Codable, CaseIterable {
    case ru
    case en

    static let key = "targetLang"
    static let changed = Notification.Name("AliSpiLanguageChanged")
    /// Before the first choice: Russian where the Mac speaks Russian or Kazakh, English for the rest
    static let initial: TargetLang = ["ru", "kk"].contains { Locale.preferredLanguages.first?.hasPrefix($0) == true } ? .ru : .en
    static var saved: TargetLang { UserDefaults.standard.string(forKey: key).flatMap(TargetLang.init(rawValue:)) ?? initial }
    static func say(_ ru: String, _ en: String) -> String { saved == .ru ? ru : en }
}

enum HUDViewMode: String, CaseIterable {
    case hunt = "HUNT"
    case split = "SPLIT"
    case results = "RESULTS"
    case report = "REPORT"
    case compact = "COMPACT"
}

struct CrawlResultExtra: Codable, Equatable {
    var code: String?
    var timestamps: [String]?
    var tags: [String]?
    var stars: Int?
    var language: String?
    var duration: String?
    var channel: String?
    var hasTranscript: Bool?

    enum CodingKeys: String, CodingKey {
        case code, timestamps, tags, stars, language, duration, channel
        case hasTranscript = "has_transcript"
    }
}

struct CrawlResultItem: Identifiable, Codable, Equatable {
    let id: String
    let type: SourceType
    let originalLang: String
    let targetLang: TargetLang
    let source: String
    let url: String
    let originalTitle: String
    let originalSnippet: String
    let translatedTitle: String
    let translatedSnippet: String
    let highlights: [String]?
    let wave: Int?
    let meta: String
    let extra: CrawlResultExtra?

    enum CodingKeys: String, CodingKey {
        case id, type, source, url, meta, extra, highlights, wave
        case originalLang = "original_lang"
        case targetLang = "target_lang"
        case originalTitle = "original_title"
        case originalSnippet = "original_snippet"
        case translatedTitle = "translated_title"
        case translatedSnippet = "translated_snippet"
    }
}

struct DiscoveredNodePayload: Codable {
    let id: String
    let type: SourceType
    let lang: String
    let source: String
    let url: String
    let title: String
    let wave: Int?
}

/// One branch of the map: what several of the found pages speak of.
struct MapTopic: Identifiable, Codable, Equatable {
    let id: String
    let name: String
    let ids: [String]
    let sites: Int
    let says: String
    let source: String
}

struct LiveReadingSnapshot: Identifiable, Equatable {
    let id: String
    let source: String
    let lang: String
    let title: String
    let excerpt: String
    let highlights: [String]
    let wave: Int
    let url: String?
}

struct CrawlProgress: Equatable {
    let stage: String
    let done: Int
    let total: Int
    let wave: Int
    let fraction: Double
    var stagePercent: Int? = nil

    func label(lang: TargetLang) -> String {
        let ru = lang == .ru
        let count = total > 0 ? (ru ? " · \(done) из \(total)" : " · \(done) of \(total)") : ""
        let waveNote = wave > 1 ? (ru ? " (волна \(wave))" : " (wave \(wave))") : ""
        switch stage {
        case "search": return (ru ? "Ищу источники" : "Searching") + waveNote + count
        case "read": return (ru ? "Читаю найденное" : "Reading results") + waveNote + count
        case "deeper": return (ru ? "Иду глубже по ссылкам" : "Following links deeper") + (done > 0 ? (ru ? ", страниц: \(done)" : ", pages: \(done)") : "")
        case "finishing": return ru ? "Собираю отчёт из найденного" : "Making the report from the finds"
        case "summary": return ru ? "Пишу сводку" : "Writing summary"
        case "save": return ru ? "Сохраняю в папку" : "Saving to folder"
        case "video": return (ru ? "Скачиваю видео" : "Downloading videos") + count + (stagePercent.map { " · \($0)%" } ?? "")
        default: return ru ? "Работаю" : "Working"
        }
    }
}

struct CrawlCompletion: Equatable {
    let pages: Int
    let videos: Int
    let videosDownloaded: Int
    let videoFailures: [String]
    let skippedSources: [String]
    let saveError: String
    let seconds: Double

    var isEmpty: Bool { pages + videos == 0 }

    func title(lang: TargetLang) -> String {
        if isEmpty { return lang == .ru ? "Поиск закончен, ничего не нашлось" : "Search finished, nothing found" }
        return lang == .ru ? "Готово, паук всё закончил" : "Done, the spider has finished"
    }

    func details(lang: TargetLang) -> String {
        let ru = lang == .ru
        var parts = [ru ? "Страниц: \(pages)" : "Pages: \(pages)", ru ? "Видео: \(videos)" : "Videos: \(videos)"]
        if videosDownloaded > 0 { parts.append(ru ? "скачано: \(videosDownloaded)" : "downloaded: \(videosDownloaded)") }
        parts.append(String(format: ru ? "%.0f с" : "%.0fs", seconds))
        return parts.joined(separator: " · ")
    }

    func problems(lang: TargetLang) -> [String] {
        let ru = lang == .ru
        var lines: [String] = []
        if !saveError.isEmpty { lines.append((ru ? "Папка не сохранилась: " : "Folder not saved: ") + saveError) }
        if !skippedSources.isEmpty {
            lines.append((ru ? "Без результатов: " : "No results from: ") + skippedSources.joined(separator: ", "))
        }
        lines += videoFailures.map { (ru ? "Видео не скачалось: " : "Video not downloaded: ") + $0 }
        return lines
    }
}

struct HumanCheck: Identifiable, Equatable {
    var id: String { engine }
    let engine: String
    let browser: String
    let startedAt: Date
    let deadline: Date
}

struct AskCitation: Identifiable, Codable, Equatable {
    var id: String { "\(index)-\(url)" }
    let index: String
    let title: String
    let source: String
    let lang: String
    let url: String
}

struct AskAnswerPayload: Codable, Equatable {
    let question: String
    let answer: String
    let citations: [AskCitation]
    let llmProvider: String

    enum CodingKeys: String, CodingKey {
        case question, answer, citations
        case llmProvider = "llm_provider"
    }
}

struct BackendConfigStatus: Codable {
    var llmProvider: String = "none"
    var geminiConfigured: Bool = false
    var geminiModel: String = "gemini-3.5-flash-lite"
    var openaiConfigured: Bool = false
    var openaiBaseUrl: String = "https://api.openai.com/v1"
    var openaiModel: String = "gpt-4o-mini"
    var ollamaConfigured: Bool = false
    var ollamaUrl: String = "http://127.0.0.1:11434"
    var ollamaModel: String = ""
    var githubTokenConfigured: Bool = false
    var searxngConfigured: Bool = false
    var tavilyConfigured: Bool = false
    var safeSearch: Bool = true

    enum CodingKeys: String, CodingKey {
        case llmProvider = "llm_provider"
        case geminiConfigured = "gemini_configured"
        case geminiModel = "gemini_model"
        case openaiConfigured = "openai_configured"
        case openaiBaseUrl = "openai_base_url"
        case openaiModel = "openai_model"
        case ollamaConfigured = "ollama_configured"
        case ollamaUrl = "ollama_url"
        case ollamaModel = "ollama_model"
        case githubTokenConfigured = "github_token_configured"
        case searxngConfigured = "searxng_configured"
        case tavilyConfigured = "tavily_configured"
        case safeSearch = "safe_search"
    }
}
