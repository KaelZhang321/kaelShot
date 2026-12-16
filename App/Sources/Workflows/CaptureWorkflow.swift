// App/Sources/Workflows/CaptureWorkflow.swift
import AIKit
import Foundation
import KeyboardShortcuts
import SharedKit

/// A single composable step in an After-Capture automation pipeline.
enum WorkflowStep: Codable, Equatable, Hashable, Identifiable, Sendable {
    case smartPrivacyRedact
    case copyImage
    case extractOCR
    case aiAnalyze(templateID: String)
    case appendMarkdown(filePath: String)
    case uploadCloud
    case sendWebhook(url: String)
    case runPlugin(pluginID: String)

    var id: String {
        switch self {
        case .smartPrivacyRedact: return "smartPrivacyRedact"
        case .copyImage: return "copyImage"
        case .extractOCR: return "extractOCR"
        case .aiAnalyze(let templateID): return "aiAnalyze:\(templateID)"
        case .appendMarkdown(let filePath): return "appendMarkdown:\(filePath)"
        case .uploadCloud: return "uploadCloud"
        case .sendWebhook(let url): return "sendWebhook:\(url)"
        case .runPlugin(let pluginID): return "runPlugin:\(pluginID)"
        }
    }

    static let orcaPluginID = "com.kaelzhang.kaelshot.plugin.orca"

    var displayTitle: String {
        switch self {
        case .smartPrivacyRedact:
            return String(localized: "Smart Privacy Redact")
        case .copyImage:
            return String(localized: "Copy Image")
        case .extractOCR:
            return String(localized: "Extract Text (OCR)")
        case .aiAnalyze(let templateID):
            if let builtin = AIPromptTemplate.builtIn.first(where: { $0.id == templateID }) {
                return String(localized: "AI: \(String(localized: String.LocalizationValue(builtin.titleKey)))")
            }
            if let custom = AIPromptTemplate.loadCustomTemplates(from: AppSettings()).first(where: { $0.id == templateID }) {
                return String(localized: "AI: \(custom.titleKey)")
            }
            return String(localized: "AI: \(String(localized: "Summarize"))")
        case .appendMarkdown(let filePath):
            let name = URL(fileURLWithPath: (filePath as NSString).expandingTildeInPath).lastPathComponent
            return String(localized: "Markdown: \(name.isEmpty ? "notes.md" : name)")
        case .uploadCloud:
            return String(localized: "Upload to Cloud & Copy Link")
        case .sendWebhook(let urlString):
            let host = URL(string: urlString)?.host ?? urlString
            return String(localized: "Webhook: \(host)")
        case .runPlugin(let pluginID):
            if pluginID == Self.orcaPluginID {
                return String(localized: "Plugin: Send to Orca")
            }
            return String(localized: "Plugin: \(pluginID)")
        }
    }

    var icon: String {
        switch self {
        case .smartPrivacyRedact: return "eye.slash.fill"
        case .copyImage: return "doc.on.doc"
        case .extractOCR: return "text.viewfinder"
        case .aiAnalyze: return "sparkles"
        case .appendMarkdown: return "doc.badge.plus"
        case .uploadCloud: return "icloud.and.arrow.up"
        case .sendWebhook: return "antenna.radiowaves.left.and.right"
        case .runPlugin: return "paperplane.fill"
        }
    }
}

/// User-configurable multi-step After-Capture workflow.
struct CaptureWorkflow: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var name: String
    var icon: String
    var isEnabled: Bool
    var autoRunAfterCapture: Bool
    var showInCaptureToolbar: Bool
    var steps: [WorkflowStep]

    var shortcutName: KeyboardShortcuts.Name {
        KeyboardShortcuts.Name("workflow_\(id.uuidString)")
    }

    init(
        id: UUID = UUID(),
        name: String,
        icon: String = "flowchart.fill",
        isEnabled: Bool = true,
        autoRunAfterCapture: Bool = false,
        showInCaptureToolbar: Bool = true,
        steps: [WorkflowStep]
    ) {
        self.id = id
        self.name = name
        self.icon = icon
        self.isEnabled = isEnabled
        self.autoRunAfterCapture = autoRunAfterCapture
        self.showInCaptureToolbar = showInCaptureToolbar
        self.steps = steps
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, icon, isEnabled, autoRunAfterCapture, showInCaptureToolbar, steps
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        icon = try container.decode(String.self, forKey: .icon)
        isEnabled = try container.decode(Bool.self, forKey: .isEnabled)
        autoRunAfterCapture = try container.decode(Bool.self, forKey: .autoRunAfterCapture)
        showInCaptureToolbar = try container.decodeIfPresent(Bool.self, forKey: .showInCaptureToolbar) ?? true
        steps = try container.decode([WorkflowStep].self, forKey: .steps)
    }

    static let defaultPresets: [CaptureWorkflow] = [
        CaptureWorkflow(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111101")!,
            name: String(localized: "Safe Send to Orca"),
            icon: "paperplane.fill",
            isEnabled: true,
            autoRunAfterCapture: false,
            steps: [
                .smartPrivacyRedact,
                .runPlugin(pluginID: WorkflowStep.orcaPluginID),
            ]
        ),
        CaptureWorkflow(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111102")!,
            name: String(localized: "Study Note Pipeline"),
            icon: "character.book.closed",
            isEnabled: true,
            autoRunAfterCapture: false,
            steps: [
                .extractOCR,
                .aiAnalyze(templateID: "bilingualStudy"),
            ]
        ),
        CaptureWorkflow(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111103")!,
            name: String(localized: "Safe Cloud Share"),
            icon: "icloud.and.arrow.up",
            isEnabled: true,
            autoRunAfterCapture: false,
            steps: [
                .smartPrivacyRedact,
                .uploadCloud,
            ]
        ),
    ]
}
