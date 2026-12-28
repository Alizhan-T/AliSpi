import Foundation

enum SourceType: String, Codable, CaseIterable, Hashable {
    case github
    case video
    case article

    func label(lang: TargetLang) -> String {
        switch (self, lang) {
        case (.github, _): return "GitHub"
        case (.video, .ru): return "Видео"
        case (.video, .en): return "Video"
        case (.article, .ru): return "Статьи"
        case (.article, .en): return "Articles"
        }
    }
}

enum TargetLang: String, Codable, CaseIterable {
    case ru
    case en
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
    let meta: String
    let extra: CrawlResultExtra?

    enum CodingKeys: String, CodingKey {
        case id, type, source, url, meta, extra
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
}

struct BackendConfigStatus: Codable {
    var llmProvider: String = "none"
    var geminiConfigured: Bool = false
    var geminiModel: String = "gemini-2.5-flash"
    var openaiConfigured: Bool = false
    var openaiBaseUrl: String = "https://api.openai.com/v1"
    var openaiModel: String = "gpt-4o-mini"
    var ollamaConfigured: Bool = false
    var ollamaUrl: String = "http://127.0.0.1:11434"
    var ollamaModel: String = ""
    var githubTokenConfigured: Bool = false
    var searxngConfigured: Bool = false
    var tavilyConfigured: Bool = false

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
    }
}
