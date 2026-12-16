// App/Sources/Preferences/Tabs/PluginSettingsView.swift
import AppKit
import SwiftUI
import PluginKit

struct PluginSettingsView: View {
    let coordinator: PluginCoordinator?

    @Environment(\.locale) private var locale
    @State private var gitURLInput = ""
    @State private var pluginPendingUninstall: InstalledPlugin?

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            header

            if let coordinator {
                statusBanner(coordinator)
                installSection(coordinator)
                installedPluginsSection(coordinator)
            } else {
                Text("Plugin system is unavailable.")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
        }
        .alert(
            "Remove Plugin?",
            isPresented: Binding(
                get: { pluginPendingUninstall != nil },
                set: { if !$0 { pluginPendingUninstall = nil } }
            ),
            presenting: pluginPendingUninstall
        ) { plugin in
            Button("Cancel", role: .cancel) {
                pluginPendingUninstall = nil
            }
            Button("Remove", role: .destructive) {
                coordinator?.uninstall(plugin)
                pluginPendingUninstall = nil
            }
        } message: { plugin in
            Text("This deletes \"\(plugin.manifest.localizedName(for: locale))\" and clears its saved plugin configuration.")
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            Text("Plugins")
                .font(.system(size: 22, weight: .bold))
            Spacer()
            if let coordinator {
                Button {
                    coordinator.openPluginsDirectory()
                } label: {
                    Label("Open Folder", systemImage: "folder")
                }
                .controlSize(.small)

                Button {
                    coordinator.reloadPlugins()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .controlSize(.small)
            }
        }
    }

    @ViewBuilder
    private func statusBanner(_ coordinator: PluginCoordinator) -> some View {
        if let error = coordinator.lastErrorMessage, !error.isEmpty {
            bannerView(
                text: error,
                icon: "exclamationmark.triangle.fill",
                tint: .orange
            )
        } else if let status = coordinator.lastStatusMessage, !status.isEmpty {
            bannerView(
                text: status,
                icon: "checkmark.circle.fill",
                tint: .green
            )
        }
    }

    private func bannerView(text: String, icon: String, tint: Color) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tint)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(tint.opacity(0.10), in: shape)
        .overlay(shape.stroke(tint.opacity(0.24), lineWidth: 0.75))
    }

    private func installSection(_ coordinator: PluginCoordinator) -> some View {
        SettingGroup(title: "Install Plugin") {
            SettingCard {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Install from GitHub")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.primary)
                    Text("Clone any public Kael Shot plugin repository containing a valid manifest.json.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 8) {
                        TextField("https://github.com/KaelZhang321/kaelshot-plugin-orca", text: $gitURLInput)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12))
                            .disabled(coordinator.isInstalling)

                        Button {
                            let url = gitURLInput
                            Task {
                                await coordinator.installFromGitURL(url)
                                if coordinator.lastErrorMessage == nil {
                                    gitURLInput = ""
                                }
                            }
                        } label: {
                            if coordinator.isInstalling {
                                ProgressView()
                                    .controlSize(.small)
                                    .frame(width: 48)
                            } else {
                                Text("Install")
                                    .frame(minWidth: 48)
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(
                            coordinator.isInstalling
                                || gitURLInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        )
                    }
                    .padding(.top, 2)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                SettingRow(
                    label: "Install from Local Folder",
                    sublabel: "Import an unpacked plugin folder containing manifest.json",
                    showDivider: true
                ) {
                    Button("Choose Folder…") {
                        coordinator.installFromFolderPanel()
                    }
                    .controlSize(.small)
                    .disabled(coordinator.isInstalling)
                }

                if !coordinator.isOfficialOrcaInstalled {
                    SettingRow(
                        label: "Send to Orca (Official Plugin)",
                        sublabel: "Open-source plugin for sending screenshots to Orca Agents, Bot Mail, or Editor",
                        showDivider: true
                    ) {
                        Button("Install") {
                            Task {
                                await coordinator.installFromGitURL(PluginCoordinator.officialOrcaPluginRepoURL)
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(coordinator.isInstalling)
                    }
                }
            }
        }
    }

    private func installedPluginsSection(_ coordinator: PluginCoordinator) -> some View {
        SettingGroup(title: "Installed Plugins") {
            if coordinator.installedPlugins.isEmpty {
                SettingCard {
                    HStack(spacing: 12) {
                        Image(systemName: "puzzlepiece.extension")
                            .font(.system(size: 20))
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("No Plugins Installed")
                                .font(.system(size: 13.5, weight: .semibold))
                            Text("Install the official Orca plugin above, or drop a plugin folder with manifest.json into Kael Shot's plugins directory.")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(16)
                }
            } else {
                VStack(spacing: 14) {
                    ForEach(coordinator.installedPlugins) { plugin in
                        PluginCardView(
                            plugin: plugin,
                            coordinator: coordinator,
                            onRequestUninstall: { pluginPendingUninstall = plugin }
                        )
                    }
                }
            }
        }
    }
}

private struct PluginCardView: View {
    let plugin: InstalledPlugin
    let coordinator: PluginCoordinator
    let onRequestUninstall: () -> Void
    @Environment(\.locale) private var locale

    private var isEnabledBinding: Binding<Bool> {
        Binding(
            get: { coordinator.isEnabled(plugin) },
            set: { coordinator.setEnabled($0, for: plugin) }
        )
    }

    private var isAutoRunBinding: Binding<Bool> {
        Binding(
            get: { coordinator.isAutoRunOnCapture(plugin) },
            set: { coordinator.setAutoRunOnCapture($0, for: plugin) }
        )
    }

    private var isRunning: Bool {
        coordinator.runningPluginIDs.contains(plugin.id)
    }

    var body: some View {
        SettingCard {
            // Header
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(red: 0.14, green: 0.72, blue: 0.62),
                                    Color(red: 0.08, green: 0.52, blue: 0.58)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    Image(systemName: plugin.manifest.effectiveIcon)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: 32, height: 32)
                .padding(.top, 1)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(plugin.manifest.localizedName(for: locale))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.primary)

                        Text("v\(plugin.manifest.version)")
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Color.primary.opacity(0.06), in: Capsule())

                        if let author = plugin.manifest.author, !author.isEmpty {
                            Text("· \(author)")
                                .font(.system(size: 11))
                                .foregroundStyle(.tertiary)
                        }
                    }

                    Text(plugin.manifest.localizedDescription(for: locale))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 10)

                Toggle("", isOn: isEnabledBinding)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)

            if coordinator.isEnabled(plugin) {
                if plugin.manifest.triggers.contains(.postCapture) {
                    SettingRow(
                        label: "Auto-run after capture",
                        sublabel: "Automatically trigger this plugin whenever a screenshot finishes",
                        showDivider: true
                    ) {
                        Toggle("", isOn: isAutoRunBinding)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .labelsHidden()
                    }
                }

                ForEach(plugin.manifest.configSchema) { field in
                    configFieldRow(field)
                }
            }

            // Footer actions
            VStack(spacing: 0) {
                Rectangle()
                    .fill(Color.primary.opacity(0.07))
                    .frame(height: 0.5)

                HStack(spacing: 8) {
                    Button {
                        coordinator.testRun(plugin: plugin)
                    } label: {
                        if isRunning {
                            HStack(spacing: 5) {
                                ProgressView()
                                    .controlSize(.mini)
                                Text("Running…")
                            }
                        } else {
                            Label("Test Send", systemImage: "paperplane")
                        }
                    }
                    .controlSize(.small)
                    .disabled(isRunning || !coordinator.isEnabled(plugin))

                    Button {
                        coordinator.revealPlugin(plugin)
                    } label: {
                        Label("Reveal", systemImage: "folder")
                    }
                    .controlSize(.small)

                    if let homepage = plugin.manifest.homepage, let url = URL(string: homepage) {
                        Button {
                            NSWorkspace.shared.open(url)
                        } label: {
                            Label("GitHub", systemImage: "arrow.up.right.square")
                        }
                        .controlSize(.small)
                    }

                    Spacer()

                    Button(role: .destructive) {
                        onRequestUninstall()
                    } label: {
                        Text("Remove")
                    }
                    .controlSize(.small)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
        }
    }

    @ViewBuilder
    private func configFieldRow(_ field: PluginConfigField) -> some View {
        let label = plugin.manifest.localizedLabel(for: field, locale: locale)
        let subtitle = plugin.manifest.localizedDescription(for: field, locale: locale)
        VStack(spacing: 0) {
            Rectangle()
                .fill(Color.primary.opacity(0.07))
                .frame(height: 0.5)
                .padding(.leading, 16)

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(label)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.primary)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 12)
                configControl(for: field)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }

    @ViewBuilder
    private func configControl(for field: PluginConfigField) -> some View {
        let placeholder = plugin.manifest.localizedPlaceholder(for: field, locale: locale) ?? ""
        switch field.type {
        case .bool:
            Toggle(
                "",
                isOn: Binding(
                    get: { coordinator.boolValue(for: field, plugin: plugin) },
                    set: { coordinator.setBoolValue($0, for: field, plugin: plugin) }
                )
            )
            .toggleStyle(.switch)
            .controlSize(.small)
            .labelsHidden()

        case .select:
            let options = field.options ?? []
            Picker(
                "",
                selection: Binding(
                    get: { coordinator.stringValue(for: field, plugin: plugin) },
                    set: { coordinator.setValue($0, for: field, plugin: plugin) }
                )
            ) {
                ForEach(options) { option in
                    Text(plugin.manifest.localizedOptionLabel(for: option, fieldKey: field.key, locale: locale))
                        .tag(option.value)
                }
            }
            .labelsHidden()
            .frame(width: 220)

        case .string:
            TextField(
                placeholder,
                text: Binding(
                    get: { coordinator.stringValue(for: field, plugin: plugin) },
                    set: { coordinator.setValue($0, for: field, plugin: plugin) }
                )
            )
            .textFieldStyle(.roundedBorder)
            .font(.system(size: 12))
            .frame(width: 220)

        case .secret:
            SecureField(
                placeholder,
                text: Binding(
                    get: { coordinator.stringValue(for: field, plugin: plugin) },
                    set: { coordinator.setValue($0, for: field, plugin: plugin) }
                )
            )
            .textFieldStyle(.roundedBorder)
            .font(.system(size: 12))
            .frame(width: 220)
        }
    }
}
