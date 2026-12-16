// App/Sources/Preferences/Tabs/WorkflowSettingsView.swift
import AIKit
import AppKit
import KeyboardShortcuts
import PluginKit
import SharedKit
import SwiftUI
import UniformTypeIdentifiers

struct WorkflowSettingsView: View {
    let workflowCoordinator: WorkflowCoordinator?
    let pluginCoordinator: PluginCoordinator?
    let historyCoordinator: HistoryCoordinator?

    @State private var showingEditor = false
    @State private var editingWorkflowID: UUID?
    @State private var draftName = ""
    @State private var draftIcon = "flowchart.fill"
    @State private var draftSteps: [WorkflowStep] = [.smartPrivacyRedact, .copyImage]
    @State private var shortcutRevision = 0
    @State private var cleanupDays = 30
    @State private var lastCleanupMessage: String?
    @State private var showingWebhookInput = false
    @State private var webhookURLDraft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Text("Workflows & Storage")
                    .font(.system(size: 22, weight: .bold))
                Spacer()
                if let workflowCoordinator {
                    Button {
                        editingWorkflowID = nil
                        draftName = ""
                        draftIcon = "flowchart.fill"
                        draftSteps = [.smartPrivacyRedact, .copyImage]
                        showingEditor = true
                    } label: {
                        Label("New Workflow", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(DesignTokens.primary)
                    .controlSize(.small)

                    Button("Reset Presets") {
                        workflowCoordinator.resetDefaults()
                    }
                    .controlSize(.small)
                }
            }

            if showingEditor, let workflowCoordinator {
                workflowEditorCard(workflowCoordinator)
            }

            if let workflowCoordinator {
                SettingGroup(title: "After-Capture Pipelines") {
                    VStack(spacing: 12) {
                        ForEach(workflowCoordinator.workflows) { workflow in
                            workflowCard(workflow, coordinator: workflowCoordinator)
                        }
                    }
                }
            }

            if let historyCoordinator {
                storageGovernanceSection(historyCoordinator)
            }
        }
    }

    private func workflowCard(_ workflow: CaptureWorkflow, coordinator: WorkflowCoordinator) -> some View {
        SettingCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(DesignTokens.primary.opacity(0.16))
                        Image(systemName: workflow.icon)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(DesignTokens.primaryHover)
                    }
                    .frame(width: 28, height: 28)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(workflow.name)
                            .font(.system(size: 13.5, weight: .semibold))
                        Text("\(workflow.steps.count) steps")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Toggle("Auto-run", isOn: Binding(
                        get: { workflow.autoRunAfterCapture },
                        set: { val in
                            var updated = workflow
                            updated.autoRunAfterCapture = val
                            coordinator.update(updated)
                        }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .help("Run this workflow automatically after every screenshot")

                    Toggle("", isOn: Binding(
                        get: { workflow.isEnabled },
                        set: { val in
                            var updated = workflow
                            updated.isEnabled = val
                            coordinator.update(updated)
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)

                    Button {
                        coordinator.testRunOnClipboard(workflow: workflow)
                    } label: {
                        Image(systemName: "play.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(DesignTokens.primaryHover)
                    }
                    .buttonStyle(.plain)
                    .help("Test on Clipboard Image")

                    Button {
                        editingWorkflowID = workflow.id
                        draftName = workflow.name
                        draftIcon = workflow.icon
                        draftSteps = workflow.steps
                        showingEditor = true
                    } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Edit Workflow")

                    Button {
                        coordinator.delete(id: workflow.id)
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Delete Workflow")
                }

                // Visual step chain
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(workflow.steps.enumerated()), id: \.offset) { idx, step in
                            if idx > 0 {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(.tertiary)
                            }
                            HStack(spacing: 5) {
                                Image(systemName: step.icon)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(DesignTokens.primaryHover)
                                Text(step.displayTitle)
                                    .font(.system(size: 11, weight: .medium))
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(DesignTokens.elevatedSurface, in: Capsule())
                            .overlay(Capsule().stroke(DesignTokens.border, lineWidth: 0.75))
                        }
                    }
                }

                Rectangle()
                    .fill(DesignTokens.border.opacity(0.65))
                    .frame(height: 0.5)

                HStack(spacing: 12) {
                    Toggle("Show in Capture Bar", isOn: Binding(
                        get: { workflow.showInCaptureToolbar },
                        set: { val in
                            var updated = workflow
                            updated.showInCaptureToolbar = val
                            coordinator.update(updated)
                        }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .help("Show this workflow in the capture toolbar menu for one-click execution")

                    Spacer()

                    if let conflict = workflowShortcutConflict(for: workflow, coordinator: coordinator) {
                        Label(conflict, systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(DesignTokens.warning)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(DesignTokens.warning.opacity(0.14), in: Capsule())
                    }

                    HStack(spacing: 6) {
                        Text("Shortcut")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        KeyboardShortcuts.Recorder(for: workflow.shortcutName) { _ in
                            shortcutRevision &+= 1
                            coordinator.registerShortcuts()
                        }
                        .controlSize(.mini)
                    }
                }
            }
            .padding(14)
        }
    }

    private func workflowShortcutConflict(for workflow: CaptureWorkflow, coordinator: WorkflowCoordinator) -> String? {
        _ = shortcutRevision
        guard let sc = KeyboardShortcuts.getShortcut(for: workflow.shortcutName) else { return nil }
        for builtIn in KeyboardShortcuts.Name.allKaelShot {
            if KeyboardShortcuts.getShortcut(for: builtIn) == sc {
                return String(localized: "Conflict")
            }
        }
        for other in coordinator.workflows where other.id != workflow.id {
            if KeyboardShortcuts.getShortcut(for: other.shortcutName) == sc {
                return String(localized: "Conflict")
            }
        }
        return SystemShortcutConflictChecker.conflictName(for: sc)
    }

    private func workflowEditorCard(_ coordinator: WorkflowCoordinator) -> some View {
        let isEditing = editingWorkflowID != nil
        return SettingCard {
            VStack(alignment: .leading, spacing: 12) {
                Text(isEditing ? "Edit Workflow" : "Create Custom Workflow")
                    .font(.system(size: 13.5, weight: .semibold))

                TextField("Workflow Name (e.g. Bug Report to Orca)", text: $draftName)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12.5))

                VStack(alignment: .leading, spacing: 6) {
                    Text("Pipeline Steps")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)

                    ForEach(Array(draftSteps.enumerated()), id: \.offset) { idx, step in
                        HStack(spacing: 8) {
                            Text("\(idx + 1).")
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.secondary)
                            Image(systemName: step.icon)
                                .font(.system(size: 11))
                                .foregroundStyle(DesignTokens.primaryHover)
                            Text(step.displayTitle)
                                .font(.system(size: 12))
                            Spacer()
                            Button {
                                guard idx > 0 else { return }
                                draftSteps.swapAt(idx, idx - 1)
                            } label: {
                                Image(systemName: "chevron.up")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(idx > 0 ? .secondary : .quaternary)
                            }
                            .buttonStyle(.plain)
                            .disabled(idx == 0)

                            Button {
                                guard idx < draftSteps.count - 1 else { return }
                                draftSteps.swapAt(idx, idx + 1)
                            } label: {
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(idx < draftSteps.count - 1 ? .secondary : .quaternary)
                            }
                            .buttonStyle(.plain)
                            .disabled(idx >= draftSteps.count - 1)

                            Button {
                                draftSteps.remove(at: idx)
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(DesignTokens.elevatedSurface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }

                    Menu {
                        Button("Smart Privacy Redact") { draftSteps.append(.smartPrivacyRedact) }
                        Button("Copy Image") { draftSteps.append(.copyImage) }
                        Button("Extract Text (OCR)") { draftSteps.append(.extractOCR) }
                        Button("Append to Markdown File…") { pickMarkdownFileForStep() }
                        Button("Upload to Cloud & Copy Link") { draftSteps.append(.uploadCloud) }
                        Button("Send HTTP Webhook…") {
                            webhookURLDraft = ""
                            showingWebhookInput = true
                        }
                        Divider()
                        Menu("AI Analyze") {
                            ForEach(AIPromptTemplate.allTemplates(settings: AppSettings())) { template in
                                if template.isCustom {
                                    Button(template.titleKey) {
                                        draftSteps.append(.aiAnalyze(templateID: template.id))
                                    }
                                } else {
                                    Button(LocalizedStringKey(template.titleKey)) {
                                        draftSteps.append(.aiAnalyze(templateID: template.id))
                                    }
                                }
                            }
                        }
                        if let plugins = pluginCoordinator?.installedPlugins, !plugins.isEmpty {
                            Menu("Run Plugin") {
                                ForEach(plugins) { plugin in
                                    Button(plugin.manifest.name) {
                                        draftSteps.append(.runPlugin(pluginID: plugin.id))
                                    }
                                }
                            }
                        }
                    } label: {
                        Label("Add Step", systemImage: "plus.circle")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .menuStyle(.borderlessButton)

                    if showingWebhookInput {
                        HStack(spacing: 6) {
                            TextField("https://open.feishu.cn/open-apis/bot/v2/hook/…", text: $webhookURLDraft)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11.5, design: .monospaced))
                            Button("Add") {
                                let trimmed = webhookURLDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !trimmed.isEmpty else { return }
                                draftSteps.append(.sendWebhook(url: trimmed))
                                webhookURLDraft = ""
                                showingWebhookInput = false
                            }
                            .controlSize(.small)
                            .disabled(URL(string: webhookURLDraft.trimmingCharacters(in: .whitespacesAndNewlines))?.host == nil)
                            Button("Cancel") {
                                showingWebhookInput = false
                            }
                            .controlSize(.small)
                        }
                        .padding(.top, 4)
                    }
                }

                HStack {
                    Spacer()
                    Button("Cancel") {
                        showingEditor = false
                        editingWorkflowID = nil
                    }
                    .controlSize(.small)

                    Button("Save Workflow") {
                        let trimmed = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
                        let finalName = trimmed.isEmpty ? String(localized: "Custom Workflow") : trimmed
                        if let existingID = editingWorkflowID,
                           var existing = coordinator.workflows.first(where: { $0.id == existingID }) {
                            existing.name = finalName
                            existing.steps = draftSteps
                            coordinator.update(existing)
                        } else {
                            let wf = CaptureWorkflow(
                                name: finalName,
                                icon: draftIcon,
                                steps: draftSteps
                            )
                            coordinator.update(wf)
                        }
                        draftName = ""
                        draftSteps = [.smartPrivacyRedact, .copyImage]
                        editingWorkflowID = nil
                        showingEditor = false
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(DesignTokens.primary)
                    .controlSize(.small)
                    .disabled(draftSteps.isEmpty)
                }
            }
            .padding(14)
        }
    }

    private func pickMarkdownFileForStep() {
        let panel = NSSavePanel()
        panel.title = String(localized: "Choose Markdown Note File")
        panel.prompt = String(localized: "Select")
        panel.nameFieldStringValue = "Kael Shot Notes.md"
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.canCreateDirectories = true
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        draftSteps.append(.appendMarkdown(filePath: url.path))
    }

    private func storageGovernanceSection(_ history: HistoryCoordinator) -> some View {
        let breakdown = history.storageBreakdown
        return SettingGroup(title: "Storage & Cloud Share Governance") {
            SettingCard {
                SettingRow(
                    label: "Total History Storage",
                    sublabel: "\(breakdown.activeCount) active captures · Screenshots \(formatBytes(breakdown.screenshotsBytes)) · Recordings \(formatBytes(breakdown.recordingsBytes))"
                ) {
                    Text(formatBytes(breakdown.totalBytes))
                        .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.primary)
                }

                SettingRow(
                    label: "OCR Full-Text Index",
                    sublabel: "Backfill local Vision OCR text for existing historical screenshots so they become searchable",
                    showDivider: true
                ) {
                    if let progress = history.ocrBackfillProgress {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text(progress.total == 0 ? "Up to date" : "\(progress.done) / \(progress.total)")
                                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Button("Backfill OCR Index") {
                            history.backfillMissingOCRIndexes()
                        }
                        .controlSize(.small)
                    }
                }

                SettingRow(
                    label: "Shared Cloud Links",
                    sublabel: "Browse all uploaded screenshots and copy or revoke their cloud links",
                    showDivider: true
                ) {
                    Button("Open Shared Links") {
                        history.setFilter(.shared)
                        history.showWindow()
                    }
                    .controlSize(.small)
                }

                SettingRow(
                    label: "Clean Older Unfavorited Captures",
                    sublabel: lastCleanupMessage.map { LocalizedStringKey($0) } ?? "Permanently remove non-favorited captures older than the chosen window while keeping favorites safe",
                    showDivider: true
                ) {
                    HStack(spacing: 8) {
                        Picker("", selection: $cleanupDays) {
                            Text("7 Days").tag(7)
                            Text("30 Days").tag(30)
                            Text("90 Days").tag(90)
                        }
                        .labelsHidden()
                        .frame(width: 92)
                        .controlSize(.small)

                        Button("Keep Thumbnails Only") {
                            let result = history.compactOldOriginalsToThumbnails(olderThanDays: cleanupDays)
                            if result.count > 0 {
                                let freed = formatBytes(result.freedBytes)
                                lastCleanupMessage = String(localized: "Compacted \(result.count) capture(s) to thumbnails, freed \(freed)")
                            } else {
                                lastCleanupMessage = String(localized: "No full-resolution originals older than this window")
                            }
                        }
                        .controlSize(.small)
                        .help("Delete full-resolution PNGs older than this window while keeping thumbnails, OCR text, and AI summaries")

                        Button("Clean Now") {
                            let count = history.purgeUnfavoritedOlderThan(days: cleanupDays)
                            lastCleanupMessage = count > 0
                                ? String(localized: "Removed \(count) older unfavorited capture(s)")
                                : String(localized: "No older unfavorited captures found")
                        }
                        .controlSize(.small)
                    }
                }

                SettingRow(
                    label: "Trash",
                    sublabel: "\(breakdown.trashCount) item(s) using \(formatBytes(breakdown.trashBytes))",
                    showDivider: true
                ) {
                    Button(role: .destructive) {
                        history.emptyTrash()
                    } label: {
                        Text("Empty Trash")
                    }
                    .controlSize(.small)
                    .disabled(breakdown.trashCount == 0)
                }
            }
        }
    }

    private func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
