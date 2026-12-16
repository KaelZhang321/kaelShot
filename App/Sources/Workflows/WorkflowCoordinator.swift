// App/Sources/Workflows/WorkflowCoordinator.swift
import AIKit
import AppKit
import CaptureKit
import CoreGraphics
import Foundation
import KeyboardShortcuts
import Observation
import OCRKit
import os.log
import PluginKit
import SharedKit
import ShareKit

@MainActor
@Observable
final class WorkflowCoordinator {
    private static let logger = Logger(subsystem: "com.kaelzhang.kaelshot", category: "Workflows")

    let settings: AppSettings
    weak var pluginCoordinator: PluginCoordinator?
    weak var aiCoordinator: AICoordinator?
    weak var historyCoordinator: HistoryCoordinator?
    var shareCoordinator: ShareCoordinator?
    var onTriggerWorkflowCapture: ((CaptureWorkflow) -> Void)?

    private(set) var workflows: [CaptureWorkflow] = []
    private(set) var runningWorkflowIDs: Set<UUID> = []
    private var registeredShortcutNames: Set<KeyboardShortcuts.Name> = []
    private var toastWindow: ToastWindow?

    init(settings: AppSettings) {
        self.settings = settings
        loadWorkflows()
    }

    var enabledWorkflows: [CaptureWorkflow] {
        workflows.filter { $0.isEnabled && !$0.steps.isEmpty }
    }

    var captureToolbarWorkflows: [CaptureWorkflow] {
        workflows.filter { $0.isEnabled && $0.showInCaptureToolbar && !$0.steps.isEmpty }
    }

    var autoRunWorkflows: [CaptureWorkflow] {
        workflows.filter { $0.isEnabled && $0.autoRunAfterCapture && !$0.steps.isEmpty }
    }

    func registerShortcuts() {
        let activeNames = Set(workflows.map(\.shortcutName))
        for stale in registeredShortcutNames.subtracting(activeNames) {
            KeyboardShortcuts.disable(stale)
        }
        registeredShortcutNames = activeNames

        for wf in workflows {
            let wfID = wf.id
            KeyboardShortcuts.onKeyDown(for: wf.shortcutName) { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self,
                          let current = self.workflows.first(where: { $0.id == wfID }),
                          current.isEnabled,
                          !current.steps.isEmpty else {
                        return
                    }
                    self.onTriggerWorkflowCapture?(current)
                }
            }
        }
    }

    func loadWorkflows() {
        guard let json = settings.workflowsJSON,
              let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([CaptureWorkflow].self, from: data) else {
            workflows = CaptureWorkflow.defaultPresets
            return
        }
        workflows = decoded
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(workflows),
              let json = String(data: data, encoding: .utf8) else { return }
        settings.workflowsJSON = json
    }

    func update(_ workflow: CaptureWorkflow) {
        if let idx = workflows.firstIndex(where: { $0.id == workflow.id }) {
            workflows[idx] = workflow
        } else {
            workflows.append(workflow)
        }
        persist()
        registerShortcuts()
    }

    func delete(id: UUID) {
        if let existing = workflows.first(where: { $0.id == id }) {
            KeyboardShortcuts.setShortcut(nil, for: existing.shortcutName)
        }
        workflows.removeAll { $0.id == id }
        persist()
        registerShortcuts()
    }

    func resetDefaults() {
        for existing in workflows {
            KeyboardShortcuts.setShortcut(nil, for: existing.shortcutName)
        }
        workflows = CaptureWorkflow.defaultPresets
        persist()
        registerShortcuts()
    }

    func runAutoWorkflowsIfNeeded(for result: CaptureResult, historyEntryID: UUID? = nil) {
        let targets = autoRunWorkflows
        guard !targets.isEmpty else { return }
        let screen = NSScreen.screens.first { $0.displayID == result.displayID } ?? NSScreen.main
        for wf in targets {
            run(
                workflow: wf,
                image: result.image,
                sourceAppName: result.appName,
                sourceWindowTitle: result.windowName,
                capturedAt: result.timestamp,
                historyEntryID: historyEntryID,
                screen: screen
            )
        }
    }

    func run(
        workflow: CaptureWorkflow,
        image: CGImage,
        sourceAppName: String? = nil,
        sourceWindowTitle: String? = nil,
        capturedAt: Date = Date(),
        historyEntryID: UUID? = nil,
        screen: NSScreen? = nil
    ) {
        guard !workflow.steps.isEmpty else { return }
        runningWorkflowIDs.insert(workflow.id)

        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.runningWorkflowIDs.remove(workflow.id) }

            var workingImage = image
            var extractedOCR: String?
            var lastAIResponse: String?
            var uploadedCloudURL: String?
            var completedSteps: [String] = []

            for step in workflow.steps {
                do {
                    switch step {
                    case .smartPrivacyRedact:
                        let privacyOptions = PrivacyDetectionOptions.from(
                            disabledKindRawValues: self.settings.privacyDisabledKinds,
                            customKeywords: self.settings.privacyCustomKeywords
                        )
                        let findings = await PrivacyDetector.detect(in: workingImage, options: privacyOptions)
                        if !findings.isEmpty {
                            workingImage = PrivacyDetector.renderRedactedImage(workingImage, findings: findings)
                            completedSteps.append(String(localized: "Redacted \(findings.count)"))
                        } else {
                            completedSteps.append(String(localized: "Clean"))
                        }

                    case .copyImage:
                        let nsImage = ImageUtilities.nsImage(from: workingImage)
                        let pb = NSPasteboard.general
                        pb.clearContents()
                        pb.writeObjects([nsImage])
                        completedSteps.append(String(localized: "Copied"))

                    case .extractOCR:
                        let langs = OCRTextFormatter.recognitionLanguages(primaryLanguage: self.settings.ocrPrimaryLanguage)
                            ?? ["zh-Hans", "en-US"]
                        let regions = try await TextRecognizer.recognize(
                            image: workingImage,
                            languages: langs,
                            level: .accurate
                        )
                        let text = OCRTextFormatter.join(regions, keepLineBreaks: self.settings.ocrKeepLineBreaks)
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        if !text.isEmpty {
                            extractedOCR = text
                            let pb = NSPasteboard.general
                            pb.clearContents()
                            pb.setString(text, forType: .string)
                            completedSteps.append(String(localized: "OCR"))
                        }

                    case .aiAnalyze(let templateID):
                        guard let aiCoordinator = self.aiCoordinator else { continue }
                        let allTemplates = AIPromptTemplate.allTemplates(settings: self.settings)
                        let template = allTemplates.first { $0.id == templateID }
                            ?? AIPromptTemplate.builtIn[0]
                        let config = aiCoordinator.activeConfiguration
                        var response = ""
                        let stream = OpenAICompatibleClient.streamChat(
                            configuration: config,
                            image: workingImage,
                            messages: [AIMessage(role: .user, text: template.prompt)]
                        )
                        for try await chunk in stream {
                            response += chunk
                        }
                        let trimmed = response.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty {
                            lastAIResponse = trimmed
                            let pb = NSPasteboard.general
                            pb.clearContents()
                            pb.setString(trimmed, forType: .string)
                            if let historyEntryID {
                                self.historyCoordinator?.updateAISummary(trimmed, for: historyEntryID)
                            }
                            completedSteps.append(String(localized: "AI"))
                        }

                    case .appendMarkdown(let filePath):
                        let expanded = (filePath as NSString).expandingTildeInPath
                        let fileURL = URL(fileURLWithPath: expanded)
                        let section = Self.buildMarkdownEntry(
                            capturedAt: capturedAt,
                            sourceAppName: sourceAppName,
                            aiResponse: lastAIResponse,
                            ocrText: extractedOCR
                        )
                        try Self.appendMarkdownSection(section, to: fileURL)
                        completedSteps.append(fileURL.lastPathComponent)

                    case .uploadCloud:
                        guard let shareCoordinator = self.shareCoordinator else {
                            throw ShareError.notConfigured
                        }
                        let output = self.settings.screenshotOutputOptions
                        let tempURL = FileManager.default.temporaryDirectory
                            .appendingPathComponent(UUID().uuidString)
                            .appendingPathExtension(output.format.fileFormat.rawValue)
                        guard let data = ImageEncoders.default.encode(
                            workingImage,
                            format: output.format,
                            quality: output.quality
                        ) else {
                            throw ShareError.unknown("Failed to encode image")
                        }
                        try data.write(to: tempURL)
                        defer { try? FileManager.default.removeItem(at: tempURL) }
                        let cloudURL = try await shareCoordinator.upload(
                            file: tempURL,
                            contentType: output.format.mimeType
                        )
                        if let historyEntryID {
                            self.historyCoordinator?.setCloudURL(id: historyEntryID, url: cloudURL.absoluteString)
                        }
                        uploadedCloudURL = cloudURL.absoluteString
                        let pb = NSPasteboard.general
                        pb.clearContents()
                        pb.setString(cloudURL.absoluteString, forType: .string)
                        completedSteps.append(String(localized: "Uploaded"))

                    case .sendWebhook(let urlString):
                        try await Self.sendWebhook(
                            to: urlString,
                            workflowName: workflow.name,
                            sourceAppName: sourceAppName,
                            capturedAt: capturedAt,
                            ocrText: extractedOCR,
                            aiSummary: lastAIResponse,
                            cloudURL: uploadedCloudURL
                        )
                        completedSteps.append(String(localized: "Webhook"))

                    case .runPlugin(let pluginID):
                        guard let pluginCoordinator = self.pluginCoordinator,
                              let plugin = pluginCoordinator.installedPlugins.first(where: { $0.id == pluginID }) else {
                            throw PluginError.executableNotFound(pluginID)
                        }
                        let snapshotImage = workingImage
                        let imageURL = try await Task.detached(priority: .userInitiated) {
                            try PluginInboxStore.writeCapture(snapshotImage, date: capturedAt)
                        }.value
                        let context = PluginInputContext(
                            imageURL: imageURL,
                            width: workingImage.width,
                            height: workingImage.height,
                            sourceAppName: sourceAppName,
                            sourceWindowTitle: sourceWindowTitle,
                            ocrText: extractedOCR,
                            capturedAt: capturedAt
                        )
                        let config = pluginCoordinator.configStore.resolvedConfig(for: plugin.manifest)
                        _ = try await PluginExecutor.execute(plugin: plugin, context: context, config: config)
                        completedSteps.append(plugin.manifest.name)
                    }
                } catch {
                    Self.logger.error("Workflow '\(workflow.name, privacy: .public)' failed: \(error.localizedDescription, privacy: .public)")
                    self.showToast(
                        "\(workflow.name): \(error.localizedDescription)",
                        icon: "exclamationmark.triangle.fill",
                        color: .systemOrange,
                        screen: screen
                    )
                    return
                }
            }

            let summary = completedSteps.joined(separator: " → ")
            self.showToast(
                "\(workflow.name) (\(summary))",
                icon: workflow.icon,
                color: .systemGreen,
                screen: screen
            )
        }
    }

    func testRunOnClipboard(workflow: CaptureWorkflow) {
        guard let image = ClipboardImageReader.image() else {
            showToast(
                String(localized: "Copy an image to clipboard first to test this workflow"),
                icon: "doc.on.clipboard",
                color: .systemOrange,
                screen: NSScreen.main
            )
            return
        }
        run(
            workflow: workflow,
            image: image,
            sourceAppName: String(localized: "Clipboard"),
            capturedAt: Date(),
            screen: NSScreen.main
        )
    }

    private static func buildMarkdownEntry(
        capturedAt: Date,
        sourceAppName: String?,
        aiResponse: String?,
        ocrText: String?
    ) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        let stamp = formatter.string(from: capturedAt)
        var lines: [String] = []
        if let app = sourceAppName, !app.isEmpty {
            lines.append("## \(stamp) · \(app)")
        } else {
            lines.append("## \(stamp)")
        }
        if let ai = aiResponse, !ai.isEmpty {
            lines.append("")
            lines.append("### AI Summary")
            lines.append(ai)
        }
        if let ocr = ocrText, !ocr.isEmpty {
            lines.append("")
            lines.append("### OCR Text")
            lines.append("```")
            lines.append(ocr)
            lines.append("```")
        }
        if (aiResponse?.isEmpty ?? true) && (ocrText?.isEmpty ?? true) {
            lines.append("")
            lines.append("_Captured via Kael Shot_")
        }
        lines.append("")
        lines.append("---")
        lines.append("")
        return lines.joined(separator: "\n")
    }

    private static func appendMarkdownSection(_ section: String, to fileURL: URL) throws {
        let fm = FileManager.default
        let dir = fileURL.deletingLastPathComponent()
        if !fm.fileExists(atPath: dir.path) {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let prefix = fm.fileExists(atPath: fileURL.path) ? "\n" : ""
        let payload = Data((prefix + section).utf8)
        if fm.fileExists(atPath: fileURL.path) {
            let handle = try FileHandle(forWritingTo: fileURL)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: payload)
        } else {
            try payload.write(to: fileURL, options: .atomic)
        }
    }

    private static func sendWebhook(
        to urlString: String,
        workflowName: String,
        sourceAppName: String?,
        capturedAt: Date,
        ocrText: String?,
        aiSummary: String?,
        cloudURL: String?
    ) async throws {
        guard let url = URL(string: urlString.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw ShareError.unknown("Invalid webhook URL")
        }

        var summaryParts: [String] = ["[Kael Shot · \(workflowName)]"]
        if let app = sourceAppName, !app.isEmpty {
            summaryParts.append("Source: \(app)")
        }
        if let aiSummary, !aiSummary.isEmpty {
            summaryParts.append(aiSummary)
        } else if let ocrText, !ocrText.isEmpty {
            summaryParts.append(ocrText)
        }
        if let cloudURL, !cloudURL.isEmpty {
            summaryParts.append("Image: \(cloudURL)")
        }
        let messageText = summaryParts.joined(separator: "\n\n")

        let iso = ISO8601DateFormatter().string(from: capturedAt)
        var body: [String: Any] = [
            "event": "kaelshot.capture",
            "workflow": workflowName,
            "capturedAt": iso,
            "text": messageText,
            // Compatible out-of-the-box with Feishu / Lark & DingTalk custom bot webhooks
            "msg_type": "text",
            "msgtype": "text",
            "content": ["text": messageText],
        ]
        if let sourceAppName { body["sourceApp"] = sourceAppName }
        if let ocrText { body["ocrText"] = ocrText }
        if let aiSummary { body["aiSummary"] = aiSummary }
        if let cloudURL { body["cloudURL"] = cloudURL }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (_, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw ShareError.unknown("Webhook HTTP \(http.statusCode)")
        }
    }

    private func showToast(_ message: String, icon: String, color: NSColor, screen: NSScreen?) {
        toastWindow?.orderOut(nil)
        toastWindow = ToastWindow(
            message: message,
            icon: icon,
            iconColor: color,
            screen: screen ?? NSScreen.main
        )
        toastWindow?.show()
    }
}
