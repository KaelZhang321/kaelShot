// App/Sources/AI/AICoordinator.swift
import AIKit
import AppKit
import CoreGraphics
import HistoryKit
import Observation
import OCRKit
import PluginKit
import SharedKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
@Observable
final class AICoordinator {
    struct CaptureContext {
        let image: CGImage
        let thumbnail: NSImage
        let dimensions: String
        let sourceAppName: String?
        let historyEntryID: UUID?
    }

    let settings: AppSettings
    let configStore: AIConfigStore
    weak var historyCoordinator: HistoryCoordinator?
    weak var pluginCoordinator: PluginCoordinator?

    private(set) var context: CaptureContext?
    private(set) var messages: [AIMessage] = []
    private(set) var isStreaming = false
    private(set) var errorMessage: String?
    private(set) var privacyNotice: String?
    private(set) var savedToHistoryBanner = false
    var redactBeforeSend: Bool

    private var streamTask: Task<Void, Never>?
    private var preparedRedactedImage: CGImage?
    private var panelWindow: NSPanel?

    init(settings: AppSettings, configStore: AIConfigStore = AIConfigStore()) {
        self.settings = settings
        self.configStore = configStore
        self.redactBeforeSend = settings.aiRedactBeforeSend
    }

    var activeConfiguration: AIConfiguration {
        configStore.currentConfiguration(from: settings)
    }

    func open(
        image: CGImage,
        sourceAppName: String? = nil,
        historyEntryID: UUID? = nil,
        initialTemplate: AIPromptTemplate? = nil
    ) {
        cancelStreaming()
        let thumb = ImageUtilities.nsImage(from: image)
        context = CaptureContext(
            image: image,
            thumbnail: thumb,
            dimensions: "\(image.width) × \(image.height)",
            sourceAppName: sourceAppName,
            historyEntryID: historyEntryID
        )
        messages = []
        errorMessage = nil
        privacyNotice = nil
        savedToHistoryBanner = false
        preparedRedactedImage = nil
        redactBeforeSend = settings.aiRedactBeforeSend

        presentWindow()

        if let initialTemplate {
            send(prompt: initialTemplate.prompt)
        }
    }

    func send(prompt: String) {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let context else { return }

        cancelStreaming()
        errorMessage = nil
        savedToHistoryBanner = false

        let userMsg = AIMessage(role: .user, text: trimmed)
        let assistantMsg = AIMessage(role: .assistant, text: "")
        messages.append(userMsg)
        messages.append(assistantMsg)
        let assistantID = assistantMsg.id
        let historySnapshot = Array(messages.dropLast())

        let config = activeConfiguration
        let shouldRedact = redactBeforeSend && !config.isLocalEndpoint

        isStreaming = true
        streamTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isStreaming = false }

            let imageToSend: CGImage
            if shouldRedact {
                if let cached = self.preparedRedactedImage {
                    imageToSend = cached
                } else {
                    let privacyOptions = PrivacyDetectionOptions.from(
                        disabledKindRawValues: self.settings.privacyDisabledKinds,
                        customKeywords: self.settings.privacyCustomKeywords
                    )
                    let findings = await PrivacyDetector.detect(in: context.image, options: privacyOptions)
                    if !findings.isEmpty {
                        let redacted = PrivacyDetector.renderRedactedImage(context.image, findings: findings)
                        self.preparedRedactedImage = redacted
                        let summary = PrivacyDetector.summaryText(for: findings)
                        self.privacyNotice = String(localized: "Locally redacted \(findings.count) item(s) before upload (\(summary))")
                        imageToSend = redacted
                    } else {
                        self.preparedRedactedImage = context.image
                        imageToSend = context.image
                    }
                }
            } else {
                imageToSend = context.image
            }

            do {
                let stream = OpenAICompatibleClient.streamChat(
                    configuration: config,
                    image: imageToSend,
                    messages: historySnapshot
                )
                for try await chunk in stream {
                    if Task.isCancelled { break }
                    if let idx = self.messages.firstIndex(where: { $0.id == assistantID }) {
                        self.messages[idx].text += chunk
                    }
                }
                if let idx = self.messages.firstIndex(where: { $0.id == assistantID }),
                   self.messages[idx].text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    self.messages.remove(at: idx)
                }
            } catch {
                if !Task.isCancelled {
                    self.errorMessage = error.localizedDescription
                    if let idx = self.messages.firstIndex(where: { $0.id == assistantID }),
                       self.messages[idx].text.isEmpty {
                        self.messages.remove(at: idx)
                    }
                }
            }
        }
    }

    func regenerateLast() {
        guard let lastUser = messages.last(where: { $0.role == .user }) else { return }
        if messages.last?.role == .assistant {
            messages.removeLast()
        }
        if messages.last?.id == lastUser.id {
            messages.removeLast()
        }
        send(prompt: lastUser.text)
    }

    func cancelStreaming() {
        streamTask?.cancel()
        streamTask = nil
        isStreaming = false
    }

    func saveSummaryToHistory(_ text: String) {
        guard let entryID = context?.historyEntryID else { return }
        historyCoordinator?.updateAISummary(text, for: entryID)
        savedToHistoryBanner = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            savedToHistoryBanner = false
        }
    }

    func exportMarkdown(_ text: String) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.nameFieldStringValue = "Kael Shot AI Note.md"
        panel.title = String(localized: "Export Markdown")
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }

    var availablePlugins: [InstalledPlugin] {
        guard let pluginCoordinator else { return [] }
        return pluginCoordinator.installedPlugins.filter { pluginCoordinator.isEnabled($0) }
    }

    func sendReplyToPlugin(_ plugin: InstalledPlugin, replyText: String) {
        guard let context, let pluginCoordinator else { return }
        let imageToSend = preparedRedactedImage ?? context.image
        pluginCoordinator.run(
            plugin: plugin,
            image: imageToSend,
            sourceAppName: context.sourceAppName,
            ocrText: replyText,
            capturedAt: Date(),
            screen: panelWindow?.screen ?? NSScreen.main
        )
    }

    func openAISettings() {
        NotificationCenter.default.post(name: .openScreenshotSettings, object: PreferencesTab.ai)
    }

    private func presentWindow() {
        if let panelWindow {
            panelWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 640),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.title = String(localized: "AI Assistant")
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.backgroundColor = DesignTokens.appBackgroundNS
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.minSize = NSSize(width: 360, height: 500)
        panel.maxSize = NSSize(width: 640, height: 960)

        if let visible = NSScreen.main?.visibleFrame {
            let x = visible.maxX - 420 - 20
            let y = visible.midY - 320
            panel.setFrameOrigin(NSPoint(x: x, y: max(visible.minY + 20, y)))
        } else {
            panel.center()
        }

        let view = AIAssistantView(coordinator: self)
            .tint(DesignTokens.primary)
            .environment(\.locale, settings.appLanguage.locale)
        panel.contentView = NSHostingView(rootView: view)
        self.panelWindow = panel
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
