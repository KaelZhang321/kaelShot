import Foundation

/// Standard kaelShot Plugin v1 manifest decoded from `<plugin-dir>/manifest.json`.
public struct PluginManifest: Codable, Equatable, Identifiable, Sendable {
    public static let supportedSchemaVersion = 1

    public let schemaVersion: Int
    public let id: String
    public let name: String
    public let version: String
    public let author: String?
    public let icon: String?
    public let description: String
    public let homepage: String?
    public let triggers: [PluginTrigger]
    public let input: PluginInputSpec?
    public let runner: PluginRunnerSpec
    public let configSchema: [PluginConfigField]
    public let i18n: [String: PluginLocalizedContent]?

    public init(
        schemaVersion: Int = 1,
        id: String,
        name: String,
        version: String,
        author: String? = nil,
        icon: String? = nil,
        description: String,
        homepage: String? = nil,
        triggers: [PluginTrigger] = [.quickAccess, .history, .postCapture],
        input: PluginInputSpec? = nil,
        runner: PluginRunnerSpec,
        configSchema: [PluginConfigField] = [],
        i18n: [String: PluginLocalizedContent]? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.name = name
        self.version = version
        self.author = author
        self.icon = icon
        self.description = description
        self.homepage = homepage
        self.triggers = triggers
        self.input = input
        self.runner = runner
        self.configSchema = configSchema
        self.i18n = i18n
    }

    public var effectiveIcon: String {
        let trimmed = icon?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "puzzlepiece.extension.fill" : trimmed
    }

    // MARK: - Localization Helpers

    private func localizedBlock(for locale: Locale) -> PluginLocalizedContent? {
        guard let i18n, !i18n.isEmpty else { return nil }
        let rawID = locale.identifier.replacingOccurrences(of: "_", with: "-")
        var candidates: [String] = [rawID]

        if let lang = locale.language.languageCode?.identifier {
            if let script = locale.language.script?.identifier {
                candidates.append("\(lang)-\(script)")
            }
            if let region = locale.region?.identifier {
                candidates.append("\(lang)-\(region)")
            }
            if lang == "zh" {
                let isTraditional = rawID.contains("Hant") || rawID.contains("TW") || rawID.contains("HK") || rawID.contains("MO")
                candidates.append(isTraditional ? "zh-Hant" : "zh-Hans")
            }
            candidates.append(lang)
        }

        for key in candidates {
            if let match = i18n[key] {
                return match
            }
        }
        return nil
    }

    public func localizedName(for locale: Locale = .current) -> String {
        if let value = localizedBlock(for: locale)?.name, !value.isEmpty {
            return value
        }
        return name
    }

    public func localizedDescription(for locale: Locale = .current) -> String {
        if let value = localizedBlock(for: locale)?.description, !value.isEmpty {
            return value
        }
        return description
    }

    public func localizedLabel(for field: PluginConfigField, locale: Locale = .current) -> String {
        if let value = localizedBlock(for: locale)?.fields?[field.key]?.label, !value.isEmpty {
            return value
        }
        return field.label
    }

    public func localizedDescription(for field: PluginConfigField, locale: Locale = .current) -> String? {
        if let value = localizedBlock(for: locale)?.fields?[field.key]?.description, !value.isEmpty {
            return value
        }
        return field.description
    }

    public func localizedPlaceholder(for field: PluginConfigField, locale: Locale = .current) -> String? {
        if let value = localizedBlock(for: locale)?.fields?[field.key]?.placeholder, !value.isEmpty {
            return value
        }
        return field.placeholder
    }

    public func localizedOptionLabel(
        for option: PluginConfigOption,
        fieldKey: String,
        locale: Locale = .current
    ) -> String {
        if let value = localizedBlock(for: locale)?.fields?[fieldKey]?.options?[option.value], !value.isEmpty {
            return value
        }
        return option.label
    }

    public func validate() throws {
        guard schemaVersion == Self.supportedSchemaVersion else {
            throw PluginError.invalidManifest("Unsupported schemaVersion \(schemaVersion); expected \(Self.supportedSchemaVersion)")
        }
        guard !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw PluginError.invalidManifest("Plugin id must not be empty")
        }
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw PluginError.invalidManifest("Plugin name must not be empty")
        }
        switch runner.type {
        case .executable:
            guard let command = runner.command, !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw PluginError.invalidManifest("Executable runner requires 'command'")
            }
        case .urlScheme:
            guard let url = runner.urlTemplate, !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw PluginError.invalidManifest("URL scheme runner requires 'urlTemplate'")
            }
        case .httpWebhook:
            guard let url = runner.urlTemplate, !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw PluginError.invalidManifest("HTTP webhook runner requires 'urlTemplate'")
            }
        }
    }
}

public enum PluginTrigger: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case postCapture
    case quickAccess
    case allInOne
    case history
    case shortcut
}

public struct PluginInputSpec: Codable, Equatable, Sendable {
    public let format: String?
    public let includeOCRText: Bool?
    public let includeMetadata: Bool?

    public init(format: String? = "png", includeOCRText: Bool? = false, includeMetadata: Bool? = true) {
        self.format = format
        self.includeOCRText = includeOCRText
        self.includeMetadata = includeMetadata
    }
}

public enum PluginRunnerType: String, Codable, Equatable, Sendable {
    case executable
    case urlScheme
    case httpWebhook
}

public struct PluginRunnerSpec: Codable, Equatable, Sendable {
    public let type: PluginRunnerType
    /// Executable path (relative to plugin folder or absolute path / command in PATH).
    public let command: String?
    public let args: [String]?
    /// URL template for `urlScheme` or `httpWebhook`.
    public let urlTemplate: String?
    /// HTTP method for `httpWebhook` (default: POST).
    public let method: String?
    /// Optional extra HTTP headers (supports `{{config.xxx}}` templates).
    public let headers: [String: String]?
    /// Execution timeout in seconds (default: 15, clamped to 2...120).
    public let timeoutSeconds: Int?

    public init(
        type: PluginRunnerType,
        command: String? = nil,
        args: [String]? = nil,
        urlTemplate: String? = nil,
        method: String? = nil,
        headers: [String: String]? = nil,
        timeoutSeconds: Int? = 15
    ) {
        self.type = type
        self.command = command
        self.args = args
        self.urlTemplate = urlTemplate
        self.method = method
        self.headers = headers
        self.timeoutSeconds = timeoutSeconds
    }

    public var resolvedTimeoutSeconds: TimeInterval {
        TimeInterval(min(120, max(2, timeoutSeconds ?? 15)))
    }
}

public enum PluginConfigFieldType: String, Codable, Equatable, Sendable {
    case string
    case bool
    case select
    case secret
}

public struct PluginConfigOption: Codable, Equatable, Identifiable, Sendable {
    public let value: String
    public let label: String

    public var id: String { value }

    public init(value: String, label: String) {
        self.value = value
        self.label = label
    }
}

public struct PluginConfigField: Codable, Equatable, Identifiable, Sendable {
    public let key: String
    public let label: String
    public let description: String?
    public let type: PluginConfigFieldType
    public let options: [PluginConfigOption]?
    public let defaultValue: String?
    public let placeholder: String?

    public var id: String { key }

    private enum CodingKeys: String, CodingKey {
        case key, label, description, type, options
        case defaultValue = "default"
        case placeholder
    }

    public init(
        key: String,
        label: String,
        description: String? = nil,
        type: PluginConfigFieldType,
        options: [PluginConfigOption]? = nil,
        defaultValue: String? = nil,
        placeholder: String? = nil
    ) {
        self.key = key
        self.label = label
        self.description = description
        self.type = type
        self.options = options
        self.defaultValue = defaultValue
        self.placeholder = placeholder
    }
}

/// Optional localized overrides declared under `manifest.json`'s `"i18n"` map.
public struct PluginLocalizedContent: Codable, Equatable, Sendable {
    public let name: String?
    public let description: String?
    public let fields: [String: PluginLocalizedField]?

    public init(
        name: String? = nil,
        description: String? = nil,
        fields: [String: PluginLocalizedField]? = nil
    ) {
        self.name = name
        self.description = description
        self.fields = fields
    }
}

public struct PluginLocalizedField: Codable, Equatable, Sendable {
    public let label: String?
    public let description: String?
    public let placeholder: String?
    public let options: [String: String]?

    public init(
        label: String? = nil,
        description: String? = nil,
        placeholder: String? = nil,
        options: [String: String]? = nil
    ) {
        self.label = label
        self.description = description
        self.placeholder = placeholder
        self.options = options
    }
}

/// An installed plugin discovered on disk.
public struct InstalledPlugin: Equatable, Identifiable, Sendable {
    public let manifest: PluginManifest
    public let directoryURL: URL

    public var id: String { manifest.id }

    public init(manifest: PluginManifest, directoryURL: URL) {
        self.manifest = manifest
        self.directoryURL = directoryURL
    }
}

public enum PluginError: Error, LocalizedError, Equatable, Sendable {
    case invalidManifest(String)
    case executableNotFound(String)
    case executionFailed(String)
    case timedOut(Int)
    case invalidURL(String)
    case installFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidManifest(let detail):
            return "Invalid plugin manifest: \(detail)"
        case .executableNotFound(let path):
            return "Plugin executable not found: \(path)"
        case .executionFailed(let detail):
            return detail
        case .timedOut(let seconds):
            return "Plugin timed out after \(seconds)s"
        case .invalidURL(let url):
            return "Invalid plugin URL: \(url)"
        case .installFailed(let detail):
            return "Plugin installation failed: \(detail)"
        }
    }
}
