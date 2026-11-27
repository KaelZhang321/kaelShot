// App/Sources/Preferences/Tabs/GeneralSettingsView.swift
import SwiftUI
import LaunchAtLogin
import AppKit
import KeyboardShortcuts
import SharedKit

struct GeneralSettingsView: View {
    @Bindable var viewModel: PreferencesViewModel
    @State private var showHideMenuBarConfirmation = false
    @State private var showingAutomationURLs = false

    private var menuBarToggleBinding: Binding<Bool> {
        Binding(
            get: { viewModel.showMenuBarIcon },
            set: { newValue in
                if newValue {
                    viewModel.showMenuBarIcon = true
                } else {
                    showHideMenuBarConfirmation = true
                }
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("General")
                .font(.system(size: 20, weight: .bold))

            SettingGroup(title: "Startup") {
                SettingCard {
                    SettingRow(label: "Launch at Login", sublabel: "Start kaelShot when you log in") {
                        LaunchAtLogin.Toggle { Text("") }
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                    SettingRow(label: "Show Menu Bar Icon", sublabel: "Hide for a minimalist menu bar — shortcuts still work", showDivider: true) {
                        Toggle("", isOn: menuBarToggleBinding)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                }
            }

            SettingGroup(title: "Automation") {
                SettingCard {
                    SettingRow(
                        label: "Automation URLs",
                        sublabel: "Allow Alfred, Raycast, Shortcuts, and other apps to trigger captures"
                    ) {
                        Toggle("", isOn: $viewModel.automationURLsEnabled)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                    SettingRow(
                        label: "Supported URLs",
                        sublabel: "View all commands for Raycast, Alfred, and Shortcuts",
                        showDivider: true
                    ) {
                        Button("View Commands…") {
                            showingAutomationURLs = true
                        }
                        .controlSize(.small)
                    }
                }
            }

            SettingGroup(title: "Sound") {
                SettingCard {
                    SettingRow(label: "Shutter Sound", sublabel: "Play sound after capture") {
                        Toggle("", isOn: $viewModel.playShutterSound)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                }
            }

            SettingGroup(title: "History") {
                SettingCard {
                    SettingRow(label: "Save to History", sublabel: "Automatically save all captures") {
                        Toggle("", isOn: $viewModel.historyEnabled)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                    SettingRow(label: "Keep History", sublabel: "Auto-delete older captures", showDivider: true) {
                        Picker("", selection: $viewModel.historyRetention) {
                            Text("1 Week").tag("oneWeek")
                            Text("2 Weeks").tag("twoWeeks")
                            Text("1 Month").tag("oneMonth")
                            Text("Unlimited").tag("unlimited")
                        }
                        .frame(width: 130)
                    }
                }
            }

            SettingGroup(title: "Diagnostics") {
                SettingCard {
                    SettingRow(label: "Diagnostic Logging", sublabel: "Write local troubleshooting logs when enabled") {
                        Toggle("", isOn: $viewModel.diagnosticLoggingEnabled)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                    SettingRow(label: "Diagnostic Logs", sublabel: "Open kaelShot's local log folder", showDivider: true) {
                        ExternalLinkButton(title: "Open", icon: "folder") {
                            openDiagnosticLogs()
                        }
                    }
                    SettingRow(label: "Crash Reports", sublabel: "Open macOS DiagnosticReports", showDivider: true) {
                        ExternalLinkButton(title: "Open", icon: "doc.text.magnifyingglass") {
                            openCrashReports()
                        }
                    }
                }
            }

            SettingGroup(title: "About") {
                SettingCard {
                    SettingRow(label: "Version") {
                        Text(viewModel.appVersion)
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                            .fontDesign(.monospaced)
                    }
                    SettingRow(label: "Report a Bug", sublabel: "Found something broken?", showDivider: true) {
                        ExternalLinkButton(title: "Report", icon: "ladybug") {
                            openURL("https://github.com/KaelZhang321/kaelShot/issues")
                        }
                    }
                    SettingRow(label: "Source Code", sublabel: "View on GitHub", showDivider: true) {
                        ExternalLinkButton(title: "Open", icon: "chevron.left.forwardslash.chevron.right") {
                            openURL("https://github.com/KaelZhang321/kaelShot")
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $showingAutomationURLs) {
            AutomationURLsSheetView(isPresented: $showingAutomationURLs)
        }
        .alert("Hide menu bar icon?", isPresented: $showHideMenuBarConfirmation) {
            Button("Cancel", role: .cancel) {}
            Button("Hide Icon", role: .destructive) {
                viewModel.showMenuBarIcon = false
            }
        } message: {
            Text(hideMenuBarMessage)
        }
    }

    private var hideMenuBarMessage: String {
        let captureArea = shortcutDescription(for: .captureArea) ?? String(localized: "not set")
        let recordScreen = shortcutDescription(for: .recordScreen) ?? String(localized: "not set")
        let history = shortcutDescription(for: .screenshotHistory) ?? String(localized: "not set")
        return String(
            format: String(localized: "kaelShot will keep running, and your global shortcuts still work:\n\n• Capture Area: %@\n• Record Screen: %@\n• Screenshot History: %@\n\nTo open Preferences again, launch kaelShot from Spotlight, Launchpad, or Finder — even while it's still running."),
            captureArea, recordScreen, history
        )
    }

    private func shortcutDescription(for name: KeyboardShortcuts.Name) -> String? {
        guard let shortcut = KeyboardShortcuts.getShortcut(for: name) else { return nil }
        return shortcut.description
    }

    private func openURL(_ string: String) {
        guard let url = URL(string: string) else { return }
        NSWorkspace.shared.open(url)
    }

    private func openDiagnosticLogs() {
        let logFileURL = DiagnosticLogger.prepareLogFile()
        NSWorkspace.shared.activateFileViewerSelecting([logFileURL])
    }

    private func openCrashReports() {
        let directory = DiagnosticLogger.diagnosticReportDirectories.first!
        NSWorkspace.shared.open(directory)
    }
}

private struct ExternalLinkButton: View {
    let title: LocalizedStringKey
    let icon: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10))
                Text(title)
                    .font(.system(size: 12))
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 8, weight: .bold))
                    .opacity(0.6)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .preferencesGlassActionBackground(isHovered: isHovered)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .onHover { isHovered = $0 }
    }
}
