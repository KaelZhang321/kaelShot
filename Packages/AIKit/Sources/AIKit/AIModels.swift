// Packages/AIKit/Sources/AIKit/AIModels.swift
import Foundation
import SharedKit

/// Connection & model configuration for any OpenAI-compatible Chat Completions Vision endpoint
/// (OpenAI, DeepSeek, OpenRouter, SiliconFlow, Azure OpenAI, local Ollama / LM Studio, etc.).
public struct AIConfiguration: Sendable, Equatable {
    public var baseURL: String
    public var model: String
    public var apiKey: String
    public var temperature: Double

    public init(
        baseURL: String,
        model: String,
        apiKey: String,
        temperature: Double = 0.3
    ) {
        self.baseURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        self.model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.temperature = temperature
    }

    /// True when the configured endpoint targets localhost / loopback (e.g. Ollama, LM Studio).
    public var isLocalEndpoint: Bool {
        guard let url = URL(string: baseURL), let host = url.host?.lowercased() else {
            return false
        }
        return host == "localhost" || host == "127.0.0.1" || host == "::1" || host.hasSuffix(".local")
    }

    /// Resolves `{baseURL}/chat/completions`, tolerating trailing slashes or full `/chat/completions` paths.
    public var chatCompletionsURL: URL? {
        var cleaned = baseURL
        while cleaned.hasSuffix("/") {
            cleaned.removeLast()
        }
        guard !cleaned.isEmpty else { return nil }
        if cleaned.lowercased().hasSuffix("/chat/completions") {
            return URL(string: cleaned)
        }
        return URL(string: "\(cleaned)/chat/completions")
    }
}

/// Secure Keychain storage for the user's OpenAI-compatible API key.
public final class AIConfigStore: @unchecked Sendable {
    private let keychain: KeychainHelper
    private static let apiKeyAccount = "openai-compatible-api-key"

    public init(service: String = "com.kaelzhang.kaelshot.ai") {
        self.keychain = KeychainHelper(service: service)
    }

    public func loadAPIKey() -> String {
        (try? keychain.get(account: Self.apiKeyAccount)) ?? ""
    }

    public func saveAPIKey(_ key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try? keychain.delete(account: Self.apiKeyAccount)
        } else {
            try? keychain.set(trimmed, account: Self.apiKeyAccount)
        }
    }

    public func currentConfiguration(from settings: AppSettings) -> AIConfiguration {
        AIConfiguration(
            baseURL: settings.aiBaseURL,
            model: settings.aiModel,
            apiKey: loadAPIKey(),
            temperature: settings.aiTemperature
        )
    }
}

public enum AIMessageRole: String, Codable, Sendable {
    case system
    case user
    case assistant
}

public struct AIMessage: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let role: AIMessageRole
    public var text: String
    public let timestamp: Date

    public init(
        id: UUID = UUID(),
        role: AIMessageRole,
        text: String,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.role = role
        self.text = text
        self.timestamp = timestamp
    }
}

/// Built-in and user-defined one-click screenshot AI prompt templates.
public struct AIPromptTemplate: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public var titleKey: String
    public var subtitleKey: String
    public var icon: String
    public var prompt: String
    public var isCustom: Bool

    public init(
        id: String,
        titleKey: String,
        subtitleKey: String,
        icon: String,
        prompt: String,
        isCustom: Bool = false
    ) {
        self.id = id
        self.titleKey = titleKey
        self.subtitleKey = subtitleKey
        self.icon = icon
        self.prompt = prompt
        self.isCustom = isCustom
    }

    public static func loadCustomTemplates(from settings: AppSettings) -> [AIPromptTemplate] {
        guard let json = settings.aiCustomTemplatesJSON,
              let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([AIPromptTemplate].self, from: data) else {
            return []
        }
        return decoded
    }

    public static func saveCustomTemplates(_ templates: [AIPromptTemplate], to settings: AppSettings) {
        guard let data = try? JSONEncoder().encode(templates),
              let json = String(data: data, encoding: .utf8) else { return }
        settings.aiCustomTemplatesJSON = json
    }

    public static func allTemplates(settings: AppSettings) -> [AIPromptTemplate] {
        builtIn + loadCustomTemplates(from: settings)
    }

    public static let builtIn: [AIPromptTemplate] = [
        AIPromptTemplate(
            id: "summarize",
            titleKey: "Summarize",
            subtitleKey: "Key points & takeaway",
            icon: "doc.text.magnifyingglass",
            prompt: "Summarize the key points of this screenshot clearly using concise bullet points. Respond in the same language as the screenshot (or Chinese if mixed)."
        ),
        AIPromptTemplate(
            id: "troubleshoot",
            titleKey: "Diagnose Error",
            subtitleKey: "Root cause & fix steps",
            icon: "wrench.and.screwdriver",
            prompt: "Analyze any error message, stack trace, or issue shown in this screenshot. Explain the most likely root cause and provide concrete step-by-step commands or fixes."
        ),
        AIPromptTemplate(
            id: "explainCode",
            titleKey: "Explain Code",
            subtitleKey: "Logic & edge cases",
            icon: "chevron.left.forwardslash.chevron.right",
            prompt: "Extract and explain the code visible in this screenshot: what it does, key logic flow, and any potential bugs or improvements."
        ),
        AIPromptTemplate(
            id: "extractTable",
            titleKey: "Extract Table",
            subtitleKey: "Convert to Markdown",
            icon: "tablecells",
            prompt: "Extract all tabular data or structured items from this screenshot and format them as a clean Markdown table. Do not omit rows or numbers."
        ),
        AIPromptTemplate(
            id: "bilingualStudy",
            titleKey: "Bilingual Notes",
            subtitleKey: "Translate & vocab",
            icon: "character.book.closed",
            prompt: "Translate the content in this screenshot into natural Chinese (or English if the screenshot is already Chinese), then list 3–5 key terms/phrases with brief explanations as Markdown study notes."
        ),
        AIPromptTemplate(
            id: "extractTasks",
            titleKey: "Extract Tasks",
            subtitleKey: "Action items & owners",
            icon: "checklist",
            prompt: "Extract all actionable tasks, decisions, and deadlines from this screenshot into a Markdown checklist (`- [ ] ...`)."
        ),
        AIPromptTemplate(
            id: "uiReview",
            titleKey: "UI Critique",
            subtitleKey: "Layout & contrast",
            icon: "paintbrush.pointed",
            prompt: "Review the UI design shown in this screenshot. Comment concisely on visual hierarchy, spacing, contrast, and 3 concrete UX improvements."
        ),
    ]
}

/// Quick preset providers to help users populate Base URL + Model with one click.
public struct AIProviderPreset: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let baseURL: String
    public let defaultModel: String
    public let isLocal: Bool

    public static let all: [AIProviderPreset] = [
        AIProviderPreset(id: "openai", name: "OpenAI", baseURL: "https://api.openai.com/v1", defaultModel: "gpt-4o-mini", isLocal: false),
        AIProviderPreset(id: "openrouter", name: "OpenRouter", baseURL: "https://openrouter.ai/api/v1", defaultModel: "openai/gpt-4o-mini", isLocal: false),
        AIProviderPreset(id: "deepseek", name: "DeepSeek", baseURL: "https://api.deepseek.com/v1", defaultModel: "deepseek-chat", isLocal: false),
        AIProviderPreset(id: "siliconflow", name: "SiliconFlow", baseURL: "https://api.siliconflow.cn/v1", defaultModel: "Qwen/Qwen2.5-VL-72B-Instruct", isLocal: false),
        AIProviderPreset(id: "ollama", name: "Ollama (Local)", baseURL: "http://127.0.0.1:11434/v1", defaultModel: "llama3.2-vision", isLocal: true),
    ]
}

public enum AIError: LocalizedError, Sendable, Equatable {
    case invalidEndpoint(String)
    case missingAPIKey
    case imageEncodingFailed
    case httpError(statusCode: Int, message: String)
    case invalidResponse
    case network(String)

    public var errorDescription: String? {
        switch self {
        case .invalidEndpoint(let raw):
            return String(localized: "Invalid AI endpoint URL: \(raw)")
        case .missingAPIKey:
            return String(localized: "API Key is required for cloud endpoints. Configure it in Settings → AI Assistant.")
        case .imageEncodingFailed:
            return String(localized: "Failed to encode screenshot image for AI request.")
        case .httpError(let statusCode, let message):
            return String(localized: "AI request failed (HTTP \(statusCode)): \(message)")
        case .invalidResponse:
            return String(localized: "Received an unexpected response from the AI endpoint.")
        case .network(let detail):
            return String(localized: "Network error: \(detail)")
        }
    }
}
