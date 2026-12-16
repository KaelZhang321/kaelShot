// App/Sources/Preferences/PreferencesView.swift
import AppKit
import Combine
import SwiftUI

enum PreferencesTab: String, CaseIterable, Sendable {
    case general
    case permissions
    case screenshots
    case recording
    case quickAccess
    case cloudShare
    case ai
    case workflows
    case plugins
    case export
    case ocr
    case shortcuts

    var title: LocalizedStringKey {
        switch self {
        case .general: "General"
        case .permissions: "Permissions"
        case .screenshots: "Screenshots"
        case .recording: "Recording"
        case .quickAccess: "Quick Access"
        case .cloudShare: "Cloud Share"
        case .ai: "AI Assistant"
        case .workflows: "Workflows"
        case .plugins: "Plugins"
        case .export: "Export"
        case .ocr: "Text & Translation"
        case .shortcuts: "Shortcuts"
        }
    }

    var icon: String {
        switch self {
        case .general: "gearshape.fill"
        case .permissions: "lock.shield.fill"
        case .screenshots: "camera.fill"
        case .recording: "record.circle.fill"
        case .quickAccess: "bolt.fill"
        case .cloudShare: "icloud.fill"
        case .ai: "sparkles"
        case .workflows: "flowchart.fill"
        case .plugins: "puzzlepiece.extension.fill"
        case .export: "folder.fill"
        case .ocr: "text.viewfinder"
        case .shortcuts: "command"
        }
    }

    /// Vibrant macOS System Settings–style squircle badge tint for each category.
    var iconGradient: [Color] {
        switch self {
        case .general:
            [Color(red: 0.54, green: 0.57, blue: 0.62), Color(red: 0.42, green: 0.45, blue: 0.50)]
        case .permissions:
            [Color(red: 0.20, green: 0.56, blue: 0.98), Color(red: 0.12, green: 0.42, blue: 0.88)]
        case .screenshots:
            [Color(red: 0.98, green: 0.52, blue: 0.24), Color(red: 0.88, green: 0.34, blue: 0.18)]
        case .recording:
            [Color(red: 0.96, green: 0.28, blue: 0.32), Color(red: 0.82, green: 0.16, blue: 0.24)]
        case .quickAccess:
            [Color(red: 0.98, green: 0.72, blue: 0.16), Color(red: 0.92, green: 0.52, blue: 0.08)]
        case .cloudShare:
            [Color(red: 0.22, green: 0.72, blue: 0.96), Color(red: 0.10, green: 0.54, blue: 0.86)]
        case .ai:
            DesignTokens.aiGradientColors
        case .workflows:
            [Color(hex: 0x06B6D4), Color(hex: 0x3B82F6)]
        case .plugins:
            [Color(red: 0.14, green: 0.76, blue: 0.54), Color(red: 0.08, green: 0.56, blue: 0.48)]
        case .export:
            [Color(red: 0.18, green: 0.76, blue: 0.64), Color(red: 0.10, green: 0.60, blue: 0.52)]
        case .ocr:
            [Color(red: 0.66, green: 0.38, blue: 0.96), Color(red: 0.50, green: 0.24, blue: 0.84)]
        case .shortcuts:
            [Color(red: 0.38, green: 0.42, blue: 0.96), Color(red: 0.26, green: 0.30, blue: 0.82)]
        }
    }
}

struct PreferencesView: View {
    @State private var selectedTab: PreferencesTab
    let viewModel: PreferencesViewModel

    init(viewModel: PreferencesViewModel, initialTab: PreferencesTab? = nil) {
        self.viewModel = viewModel
        self._selectedTab = State(initialValue: initialTab ?? .general)
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle()
                .fill(DesignTokens.border)
                .frame(width: 1)
                .ignoresSafeArea()
            content
        }
        .tint(DesignTokens.primary)
        .frame(minWidth: 740, minHeight: 520)
        .environment(\.locale, viewModel.appLocale)
        .onReceive(NotificationCenter.default.publisher(for: .openScreenshotSettings)) { notification in
            if let tab = notification.object as? PreferencesTab {
                selectedTab = tab
            } else {
                selectedTab = .screenshots
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .preferencesSwitchTab)) { notification in
            if let tab = notification.object as? PreferencesTab {
                selectedTab = tab
            }
        }
    }

    private var sidebar: some View {
        ZStack {
            PreferencesSidebarBackdrop()
                .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 3) {
                brandHeader
                    .padding(.top, 38)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)

                LiquidGlassGroup(spacing: 4) {
                    VStack(spacing: 3) {
                        ForEach(PreferencesTab.allCases, id: \.self) { tab in
                            SidebarButton(tab: tab, isSelected: selectedTab == tab) {
                                withAnimation(.snappy(duration: 0.18)) {
                                    selectedTab = tab
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)

                Spacer()
            }
        }
        .frame(width: 214)
    }

    private var brandHeader: some View {
        HStack(spacing: 10) {
            if let appIcon = NSApp.applicationIconImage {
                Image(nsImage: appIcon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 30, height: 30)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text("Kael Shot")
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(.primary)
                Text("v\(viewModel.appVersion)")
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                switch selectedTab {
                case .general:
                    GeneralSettingsView(viewModel: viewModel)
                case .permissions:
                    PermissionSettingsView(viewModel: viewModel)
                case .screenshots:
                    ScreenshotSettingsView(viewModel: viewModel)
                case .recording:
                    RecordingSettingsView(viewModel: viewModel)
                case .quickAccess:
                    QuickAccessSettingsView(viewModel: viewModel)
                case .cloudShare:
                    CloudShareSettingsView(viewModel: viewModel)
                case .ai:
                    AISettingsView(viewModel: viewModel)
                case .workflows:
                    WorkflowSettingsView(
                        workflowCoordinator: viewModel.workflowCoordinator,
                        pluginCoordinator: viewModel.pluginCoordinator,
                        historyCoordinator: viewModel.historyCoordinator
                    )
                case .plugins:
                    PluginSettingsView(coordinator: viewModel.pluginCoordinator)
                case .export:
                    ExportSettingsView(viewModel: viewModel)
                case .ocr:
                    TextAndTranslationSettingsView(viewModel: viewModel)
                case .shortcuts:
                    ShortcutSettingsView(viewModel: viewModel)
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 32)
            .padding(.bottom, 28)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(DesignTokens.appBackground)
    }
}

private struct SidebarButton: View {
    let tab: PreferencesTab
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: tab.iconGradient,
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .shadow(color: tab.iconGradient.last?.opacity(0.28) ?? .clear, radius: 2, y: 1)
                    Image(systemName: tab.icon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: 22, height: 22)

                Text(tab.title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Color.primary : Color.primary.opacity(0.82))
                    .lineLimit(1)

                Spacer()
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6.5)
            .preferencesSidebarSelectionBackground(isSelected: isSelected, isHovered: isHovered)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
