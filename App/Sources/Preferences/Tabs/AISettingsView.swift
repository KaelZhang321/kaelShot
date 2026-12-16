// App/Sources/Preferences/Tabs/AISettingsView.swift
import AIKit
import OCRKit
import SharedKit
import SwiftUI

struct AISettingsView: View {
    @Bindable var viewModel: PreferencesViewModel
    private let configStore = AIConfigStore()

    @State private var apiKeyInput = ""
    @State private var isTesting = false
    @State private var testStatusMessage: String?
    @State private var testSucceeded = false

    // Custom Prompt Templates
    @State private var customTemplates: [AIPromptTemplate] = []
    @State private var editingTemplateID: String?
    @State private var showingTemplateEditor = false
    @State private var templateTitle = ""
    @State private var templateSubtitle = ""
    @State private var templatePrompt = ""

    // Privacy custom keywords draft
    @State private var keywordsDraft = ""

    private var currentConfig: AIConfiguration {
        AIConfiguration(
            baseURL: viewModel.aiBaseURL,
            model: viewModel.aiModel,
            apiKey: apiKeyInput,
            temperature: viewModel.aiTemperature
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .center, spacing: 10) {
                Text("AI Assistant")
                    .font(.system(size: 22, weight: .bold))
                Text(currentConfig.isLocalEndpoint ? "Local Endpoint" : "OpenAI-Compatible")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(currentConfig.isLocalEndpoint ? DesignTokens.success : DesignTokens.primaryHover)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        (currentConfig.isLocalEndpoint ? DesignTokens.success : DesignTokens.primary).opacity(0.14),
                        in: Capsule()
                    )
            }

            if let msg = testStatusMessage {
                HStack(spacing: 8) {
                    Image(systemName: testSucceeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(testSucceeded ? DesignTokens.success : DesignTokens.warning)
                    Text(msg)
                        .font(.system(size: 12))
                        .foregroundStyle(.primary)
                    Spacer()
                }
                .padding(10)
                .background(
                    (testSucceeded ? DesignTokens.success : DesignTokens.warning).opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke((testSucceeded ? DesignTokens.success : DesignTokens.warning).opacity(0.28), lineWidth: 0.75)
                )
            }

            SettingGroup(title: "Quick Presets") {
                SettingCard {
                    HStack(spacing: 8) {
                        ForEach(AIProviderPreset.all) { preset in
                            let isActive = viewModel.aiBaseURL.lowercased().hasPrefix(preset.baseURL.lowercased())
                            Button {
                                viewModel.aiBaseURL = preset.baseURL
                                viewModel.aiModel = preset.defaultModel
                                testStatusMessage = nil
                            } label: {
                                Text(preset.name)
                                    .font(.system(size: 11.5, weight: isActive ? .semibold : .medium))
                                    .foregroundStyle(isActive ? .white : .primary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(
                                        isActive ? DesignTokens.primary : DesignTokens.elevatedSurface,
                                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .stroke(isActive ? DesignTokens.primary : DesignTokens.border, lineWidth: 0.75)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(12)
                }
            }

            SettingGroup(title: "Endpoint & Model") {
                SettingCard {
                    SettingRow(label: "API Base URL", sublabel: "Any OpenAI-compatible /v1 endpoint (OpenAI, DeepSeek, OpenRouter, Ollama)") {
                        TextField("https://api.openai.com/v1", text: $viewModel.aiBaseURL)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                            .frame(width: 260)
                    }

                    SettingRow(label: "Vision Model", sublabel: "Model ID that supports image inputs", showDivider: true) {
                        TextField("gpt-4o-mini", text: $viewModel.aiModel)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                            .frame(width: 260)
                    }

                    SettingRow(label: "API Key", sublabel: "Stored securely in macOS Keychain (optional for local Ollama)", showDivider: true) {
                        SecureField("sk-…", text: $apiKeyInput)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                            .frame(width: 260)
                            .onChange(of: apiKeyInput) { _, newValue in
                                configStore.saveAPIKey(newValue)
                            }
                    }

                    SettingRow(label: "Creativity (Temperature)", sublabel: LocalizedStringKey(String(format: "%.1f — lower is more factual", viewModel.aiTemperature)), showDivider: true) {
                        Slider(value: $viewModel.aiTemperature, in: 0...1.2, step: 0.1)
                            .frame(width: 160)
                    }

                    SettingRow(label: "Connection Check", sublabel: "Verify endpoint reachability and credentials", showDivider: true) {
                        Button {
                            runConnectionTest()
                        } label: {
                            if isTesting {
                                ProgressView().controlSize(.small)
                            } else {
                                Label("Test Connection", systemImage: "bolt.horizontal.fill")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(DesignTokens.primary)
                        .controlSize(.small)
                        .disabled(isTesting)
                    }
                }
            }

            customTemplatesSection

            SettingGroup(title: "Privacy Boundary & Smart Redaction") {
                SettingCard {
                    SettingRow(
                        label: "Auto-Redact Before Cloud AI",
                        sublabel: "Run local Vision detection to blur phones, emails, API keys, and faces before uploading to cloud models"
                    ) {
                        Toggle("", isOn: $viewModel.aiRedactBeforeSend)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Detected Sensitive Categories")
                            .font(.system(size: 12.5, weight: .medium))
                        Text("Choose which entity types local Smart Privacy Redact detects (includes IPv4 & IPv6)")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 6)], alignment: .leading, spacing: 6) {
                            ForEach(PrivacyFindingKind.configurableKinds, id: \.rawValue) { kind in
                                let enabled = !viewModel.privacyDisabledKinds.contains(kind.rawValue)
                                Button {
                                    var disabled = viewModel.privacyDisabledKinds
                                    if enabled {
                                        disabled.insert(kind.rawValue)
                                    } else {
                                        disabled.remove(kind.rawValue)
                                    }
                                    viewModel.privacyDisabledKinds = disabled
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: enabled ? "checkmark.circle.fill" : "circle")
                                            .font(.system(size: 10.5))
                                        Text(kind.localizedLabel)
                                            .font(.system(size: 11.5, weight: .medium))
                                    }
                                    .foregroundStyle(enabled ? .white : .secondary)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .frame(maxWidth: .infinity)
                                    .background(
                                        enabled ? DesignTokens.primary : DesignTokens.elevatedSurface,
                                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .stroke(enabled ? DesignTokens.primary : DesignTokens.border, lineWidth: 0.75)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .overlay(alignment: .top) {
                        Rectangle().fill(DesignTokens.border.opacity(0.6)).frame(height: 0.5)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Custom Sensitive Keywords")
                                .font(.system(size: 12.5, weight: .medium))
                            Spacer()
                            Button("Save") {
                                saveCustomKeywords()
                            }
                            .controlSize(.mini)
                        }
                        Text("Comma or newline separated words to auto-redact locally (e.g. company name, project codename, handle)")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        TextField("e.g. AcmeCorp, ProjectApollo, @internal_id", text: $keywordsDraft)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12))
                            .onSubmit { saveCustomKeywords() }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .overlay(alignment: .top) {
                        Rectangle().fill(DesignTokens.border.opacity(0.6)).frame(height: 0.5)
                    }

                    SettingRow(
                        label: "Local-First Guarantee",
                        sublabel: "Screenshots, OCR, color picking, smart redaction, and History FTS5 search always stay 100% on-device. Images are only sent when you explicitly invoke AI Assistant.",
                        showDivider: true
                    ) {
                        Image(systemName: "checkmark.shield.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(DesignTokens.success)
                    }
                }
            }
        }
        .onAppear {
            apiKeyInput = configStore.loadAPIKey()
            customTemplates = AIPromptTemplate.loadCustomTemplates(from: AppSettings())
            keywordsDraft = viewModel.privacyCustomKeywords.joined(separator: ", ")
        }
    }

    private var customTemplatesSection: some View {
        SettingGroup(title: "Custom Prompt Templates") {
            SettingCard {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Create reusable one-click prompts for AI Assistant and Workflows")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            editingTemplateID = nil
                            templateTitle = ""
                            templateSubtitle = ""
                            templatePrompt = ""
                            showingTemplateEditor.toggle()
                        } label: {
                            Label("Add Template", systemImage: "plus")
                        }
                        .controlSize(.small)
                    }

                    if showingTemplateEditor {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                TextField("Title (e.g. PR Review)", text: $templateTitle)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 12))
                                TextField("Short subtitle (optional)", text: $templateSubtitle)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 12))
                            }
                            TextEditor(text: $templatePrompt)
                                .font(.system(size: 12))
                                .frame(minHeight: 64, maxHeight: 100)
                                .padding(6)
                                .scrollContentBackground(.hidden)
                                .background(DesignTokens.elevatedSurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .stroke(DesignTokens.border, lineWidth: 0.75)
                                )
                            HStack {
                                Spacer()
                                Button("Cancel") {
                                    showingTemplateEditor = false
                                    editingTemplateID = nil
                                }
                                .controlSize(.small)
                                Button("Save Template") {
                                    saveTemplate()
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(DesignTokens.primary)
                                .controlSize(.small)
                                .disabled(
                                    templateTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                        || templatePrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                )
                            }
                        }
                        .padding(10)
                        .background(DesignTokens.appBackground.opacity(0.6), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }

                    if customTemplates.isEmpty && !showingTemplateEditor {
                        Text("No custom templates yet. Built-in 7 templates are always available.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.tertiary)
                    } else {
                        ForEach(customTemplates) { tpl in
                            HStack(spacing: 10) {
                                Image(systemName: tpl.icon)
                                    .font(.system(size: 12))
                                    .foregroundStyle(DesignTokens.primaryHover)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(tpl.titleKey)
                                        .font(.system(size: 12.5, weight: .semibold))
                                    Text(tpl.prompt)
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Button {
                                    editingTemplateID = tpl.id
                                    templateTitle = tpl.titleKey
                                    templateSubtitle = tpl.subtitleKey
                                    templatePrompt = tpl.prompt
                                    showingTemplateEditor = true
                                } label: {
                                    Image(systemName: "pencil")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .help("Edit Template")

                                Button {
                                    customTemplates.removeAll { $0.id == tpl.id }
                                    persistCustomTemplates()
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .help("Delete Template")
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(DesignTokens.elevatedSurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                    }
                }
                .padding(14)
            }
        }
    }

    private func saveTemplate() {
        let title = templateTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let subtitle = templateSubtitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let prompt = templatePrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !prompt.isEmpty else { return }

        if let editID = editingTemplateID,
           let idx = customTemplates.firstIndex(where: { $0.id == editID }) {
            customTemplates[idx].titleKey = title
            customTemplates[idx].subtitleKey = subtitle
            customTemplates[idx].prompt = prompt
        } else {
            let newTpl = AIPromptTemplate(
                id: "custom_\(UUID().uuidString)",
                titleKey: title,
                subtitleKey: subtitle,
                icon: "sparkles",
                prompt: prompt,
                isCustom: true
            )
            customTemplates.append(newTpl)
        }
        persistCustomTemplates()
        showingTemplateEditor = false
        editingTemplateID = nil
    }

    private func persistCustomTemplates() {
        let appSettings = AppSettings()
        AIPromptTemplate.saveCustomTemplates(customTemplates, to: appSettings)
        viewModel.aiCustomTemplatesJSON = appSettings.aiCustomTemplatesJSON
    }

    private func saveCustomKeywords() {
        let separators = CharacterSet(charactersIn: ",，\n;")
        let parsed = keywordsDraft
            .components(separatedBy: separators)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        viewModel.privacyCustomKeywords = parsed
        keywordsDraft = parsed.joined(separator: ", ")
    }

    private func runConnectionTest() {
        isTesting = true
        testStatusMessage = nil
        let cfg = currentConfig
        Task {
            do {
                let reply = try await OpenAICompatibleClient.testConnection(configuration: cfg)
                testSucceeded = true
                testStatusMessage = String(localized: "Connected to \(cfg.model) (response: \(reply))")
            } catch {
                testSucceeded = false
                testStatusMessage = error.localizedDescription
            }
            isTesting = false
        }
    }
}
