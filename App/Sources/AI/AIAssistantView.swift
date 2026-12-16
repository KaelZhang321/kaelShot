// App/Sources/AI/AIAssistantView.swift
import AIKit
import AppKit
import SwiftUI

struct AIAssistantView: View {
    @Bindable var coordinator: AICoordinator
    @State private var inputText = ""
    @State private var copiedMessageID: UUID?

    private let presetColumns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
    ]

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Rectangle().fill(DesignTokens.border).frame(height: 1)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if let context = coordinator.context {
                            contextCard(context)
                        }

                        if let notice = coordinator.privacyNotice {
                            statusPill(text: notice, icon: "eye.slash.fill", tint: DesignTokens.primaryHover)
                        }

                        if coordinator.savedToHistoryBanner {
                            statusPill(
                                text: String(localized: "Saved AI summary to Screenshot History"),
                                icon: "checkmark.circle.fill",
                                tint: DesignTokens.success
                            )
                        }

                        if let error = coordinator.errorMessage {
                            errorBanner(error)
                        }

                        if coordinator.messages.isEmpty {
                            quickTemplatesSection
                        } else {
                            messagesSection
                        }

                        Color.clear.frame(height: 1).id("ai-bottom-anchor")
                    }
                    .padding(14)
                }
                .onChange(of: coordinator.messages.last?.text) { _, _ in
                    proxy.scrollTo("ai-bottom-anchor", anchor: .bottom)
                }
            }

            Rectangle().fill(DesignTokens.border).frame(height: 1)
            composerBar
        }
        .background(DesignTokens.appBackground)
    }

    // MARK: - Header

    private var headerBar: some View {
        let config = coordinator.activeConfiguration
        return HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(DesignTokens.aiGradient)
                Image(systemName: "sparkles")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 24, height: 24)

            VStack(alignment: .leading, spacing: 1) {
                Text("AI Assistant")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.primary)
                HStack(spacing: 5) {
                    Text(config.model)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text(config.isLocalEndpoint ? "Local" : "Cloud")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(config.isLocalEndpoint ? DesignTokens.success : DesignTokens.primaryHover)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(
                            (config.isLocalEndpoint ? DesignTokens.success : DesignTokens.primary).opacity(0.14),
                            in: Capsule()
                        )
                }
            }

            Spacer()

            Button {
                coordinator.openAISettings()
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)
                    .background(DesignTokens.cardBackground, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(DesignTokens.border, lineWidth: 0.75)
                    )
            }
            .buttonStyle(.plain)
            .help("AI Settings")
        }
        .padding(.horizontal, 14)
        .padding(.top, 26)
        .padding(.bottom, 10)
        .background(DesignTokens.sidebarBackground)
    }

    // MARK: - Screenshot Context Card

    private func contextCard(_ context: AICoordinator.CaptureContext) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(nsImage: context.thumbnail)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 84, height: 54)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(DesignTokens.border, lineWidth: 0.75)
                    )

                VStack(alignment: .leading, spacing: 4) {
                    Text("Current Screenshot")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)
                    HStack(spacing: 6) {
                        if let app = context.sourceAppName, !app.isEmpty {
                            tagBadge(app)
                        }
                        tagBadge(context.dimensions)
                    }
                }
                Spacer(minLength: 0)
            }

            if !coordinator.activeConfiguration.isLocalEndpoint {
                HStack(spacing: 6) {
                    Image(systemName: "eye.slash.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(DesignTokens.warning)
                    Text("Auto-redact sensitive info locally before upload")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Toggle("", isOn: $coordinator.redactBeforeSend)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                }
                .padding(.top, 2)
            }
        }
        .padding(10)
        .background(DesignTokens.cardBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(DesignTokens.border, lineWidth: 0.75)
        )
    }

    private func tagBadge(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(DesignTokens.elevatedSurface, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
    }

    // MARK: - Quick Preset Templates (2-Column Grid)

    private var quickTemplatesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Quick Actions")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)

            LazyVGrid(columns: presetColumns, spacing: 8) {
                ForEach(AIPromptTemplate.allTemplates(settings: coordinator.settings)) { template in
                    Button {
                        coordinator.send(prompt: template.prompt)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Image(systemName: template.icon)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(DesignTokens.primaryHover)
                            if template.isCustom {
                                Text(template.titleKey)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text(template.subtitleKey.isEmpty ? template.prompt : template.subtitleKey)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            } else {
                                Text(LocalizedStringKey(template.titleKey))
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text(LocalizedStringKey(template.subtitleKey))
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(DesignTokens.cardBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(DesignTokens.border, lineWidth: 0.75)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Conversation Messages

    private var messagesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(coordinator.messages) { msg in
                if msg.role == .user {
                    HStack {
                        Spacer(minLength: 36)
                        Text(msg.text)
                            .font(.system(size: 12.5))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(DesignTokens.primary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        if msg.text.isEmpty && coordinator.isStreaming {
                            HStack(spacing: 8) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("Analyzing screenshot…")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            Text(LocalizedStringKey(msg.text))
                                .font(.system(size: 13))
                                .lineSpacing(4)
                                .foregroundStyle(.primary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)

                            if !coordinator.isStreaming || msg.id != coordinator.messages.last?.id {
                                assistantActionRow(for: msg)
                            }
                        }
                    }
                    .padding(12)
                    .background(DesignTokens.cardBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(DesignTokens.border, lineWidth: 0.75)
                    )
                }
            }
        }
    }

    private func assistantActionRow(for message: AIMessage) -> some View {
        HStack(spacing: 10) {
            Button {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(message.text, forType: .string)
                copiedMessageID = message.id
                Task {
                    try? await Task.sleep(for: .seconds(1.2))
                    if copiedMessageID == message.id { copiedMessageID = nil }
                }
            } label: {
                Label(
                    copiedMessageID == message.id ? "Copied" : "Copy",
                    systemImage: copiedMessageID == message.id ? "checkmark" : "doc.on.doc"
                )
                .font(.system(size: 11))
                .foregroundStyle(copiedMessageID == message.id ? DesignTokens.success : .secondary)
            }
            .buttonStyle(.plain)

            Button {
                coordinator.exportMarkdown(message.text)
            } label: {
                Label("Markdown", systemImage: "square.and.arrow.up")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)

            if coordinator.context?.historyEntryID != nil {
                Button {
                    coordinator.saveSummaryToHistory(message.text)
                } label: {
                    Label("Save Note", systemImage: "bookmark")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            let plugins = coordinator.availablePlugins
            if !plugins.isEmpty {
                Menu {
                    ForEach(plugins) { plugin in
                        Button {
                            coordinator.sendReplyToPlugin(plugin, replyText: message.text)
                        } label: {
                            Label(plugin.manifest.name, systemImage: plugin.manifest.effectiveIcon)
                        }
                    }
                } label: {
                    Label("Send to Plugin", systemImage: "paperplane")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }

            Spacer()

            if message.id == coordinator.messages.last?.id {
                Button {
                    coordinator.regenerateLast()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Regenerate")
            }
        }
        .padding(.top, 4)
    }

    // MARK: - Composer

    private var composerBar: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Ask anything about this screenshot…", text: $inputText, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .lineLimit(1...4)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(DesignTokens.cardBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(DesignTokens.border, lineWidth: 0.75)
                )
                .onSubmit {
                    submitInput()
                }

            if coordinator.isStreaming {
                Button {
                    coordinator.cancelStreaming()
                } label: {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 32, height: 32)
                        .background(DesignTokens.danger, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("Stop")
            } else {
                Button(action: submitInput) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 32, height: 32)
                        .background(
                            inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                ? DesignTokens.primary.opacity(0.35)
                                : DesignTokens.primary,
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
                .disabled(inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(12)
        .background(DesignTokens.sidebarBackground)
    }

    private func submitInput() {
        let prompt = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return }
        inputText = ""
        coordinator.send(prompt: prompt)
    }

    private func statusPill(text: String, icon: String, tint: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 11))
                .foregroundStyle(tint)
            Text(text)
                .font(.system(size: 11.5))
                .foregroundStyle(.primary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(tint.opacity(0.28), lineWidth: 0.75)
        )
    }

    private func errorBanner(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(DesignTokens.warning)
                Text(message)
                    .font(.system(size: 12))
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
            }
            Button("Open AI Settings") {
                coordinator.openAISettings()
            }
            .controlSize(.small)
            .buttonStyle(.bordered)
        }
        .padding(10)
        .background(DesignTokens.warning.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(DesignTokens.warning.opacity(0.30), lineWidth: 0.75)
        )
    }
}
