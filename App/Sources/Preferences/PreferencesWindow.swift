// App/Sources/Preferences/PreferencesWindow.swift
import AppKit
import SwiftUI
import SharedKit

@MainActor
final class PreferencesWindow {
    private var window: NSWindow?
    private let settings: AppSettings
    private let permissionManager: PermissionManager
    private let pluginCoordinator: PluginCoordinator?
    private let workflowCoordinator: WorkflowCoordinator?
    private let historyCoordinator: HistoryCoordinator?

    init(
        settings: AppSettings,
        permissionManager: PermissionManager,
        pluginCoordinator: PluginCoordinator? = nil,
        workflowCoordinator: WorkflowCoordinator? = nil,
        historyCoordinator: HistoryCoordinator? = nil
    ) {
        self.settings = settings
        self.permissionManager = permissionManager
        self.pluginCoordinator = pluginCoordinator
        self.workflowCoordinator = workflowCoordinator
        self.historyCoordinator = historyCoordinator
    }

    func show(tab: PreferencesTab? = nil) {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            // Navigate to requested tab if window already exists.
            // Use a dedicated notification name (NOT .openScreenshotSettings)
            // to avoid recursing back through AppDelegate's observer.
            if let tab {
                NotificationCenter.default.post(name: .preferencesSwitchTab, object: tab)
            }
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 780, height: 580),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        // Keep Settings independent from DockPresenceController so toggling
        // "Show Dock Icon" in General settings immediately shows/hides the Dock tile.
        window.title = String(localized: "Kael Shot Settings")
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.backgroundColor = DesignTokens.appBackgroundNS
        window.minSize = NSSize(width: 720, height: 500)
        window.maxSize = NSSize(width: 980, height: 820)
        window.isReleasedWhenClosed = false
        window.center()

        let viewModel = PreferencesViewModel(
            settings: settings,
            permissionManager: permissionManager,
            pluginCoordinator: pluginCoordinator,
            workflowCoordinator: workflowCoordinator,
            historyCoordinator: historyCoordinator
        )
        let hostingView = NSHostingView(rootView: PreferencesView(viewModel: viewModel, initialTab: tab))
        window.contentView = hostingView

        self.window = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
