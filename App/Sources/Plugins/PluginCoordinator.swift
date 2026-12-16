// App/Sources/Plugins/PluginCoordinator.swift
import AppKit
import CoreGraphics
import Observation
import os.log
import CaptureKit
import PluginKit
import SharedKit

@MainActor
@Observable
final class PluginCoordinator {
    static let officialOrcaPluginRepoURL = "https://github.com/KaelZhang321/kaelshot-plugin-orca"
    static let officialOrcaPluginID = "com.kaelzhang.kaelshot.plugin.orca"

    private static let logger = Logger(subsystem: "com.kaelzhang.kaelshot", category: "Plugins")

    let registry: PluginRegistry
    let configStore: PluginConfigStore

    private(set) var installedPlugins: [InstalledPlugin] = []
    private(set) var isInstalling = false
    private(set) var runningPluginIDs: Set<String> = []
    private(set) var lastStatusMessage: String?
    private(set) var lastErrorMessage: String?
    /// Incremented whenever plugin toggles or configuration values change so
    /// SwiftUI views observing `PluginCoordinator` re-evaluate cleanly.
    private(set) var configRevision: Int = 0

    private var toastWindow: ToastWindow?

    init(
        registry: PluginRegistry = PluginRegistry(),
        configStore: PluginConfigStore = PluginConfigStore()
    ) {
        self.registry = registry
        self.configStore = configStore
        reloadPlugins()
    }

    // MARK: - Discovery & Lifecycle

    func reloadPlugins() {
        installedPlugins = registry.discoverPlugins()
        Self.logger.info("Discovered \(self.installedPlugins.count, privacy: .public) plugin(s)")
    }

    var isOfficialOrcaInstalled: Bool {
        installedPlugins.contains { $0.id == Self.officialOrcaPluginID }
    }

    func enabledPlugins(for trigger: PluginTrigger) -> [InstalledPlugin] {
        _ = configRevision
        return installedPlugins.filter { plugin in
            configStore.isEnabled(pluginID: plugin.id)
                && plugin.manifest.triggers.contains(trigger)
        }
    }

    func autoRunPlugins() -> [InstalledPlugin] {
        _ = configRevision
        return installedPlugins.filter { plugin in
            configStore.isEnabled(pluginID: plugin.id)
                && plugin.manifest.triggers.contains(.postCapture)
                && configStore.isAutoRunOnCapture(pluginID: plugin.id)
        }
    }

    // MARK: - Configuration Accessors

    func isEnabled(_ plugin: InstalledPlugin) -> Bool {
        _ = configRevision
        return configStore.isEnabled(pluginID: plugin.id)
    }

    func setEnabled(_ enabled: Bool, for plugin: InstalledPlugin) {
        configStore.setEnabled(enabled, pluginID: plugin.id)
        configRevision &+= 1
    }

    func isAutoRunOnCapture(_ plugin: InstalledPlugin) -> Bool {
        _ = configRevision
        return configStore.isAutoRunOnCapture(pluginID: plugin.id)
    }

    func setAutoRunOnCapture(_ enabled: Bool, for plugin: InstalledPlugin) {
        configStore.setAutoRunOnCapture(enabled, pluginID: plugin.id)
        configRevision &+= 1
    }

    func stringValue(for field: PluginConfigField, plugin: InstalledPlugin) -> String {
        _ = configRevision
        return configStore.stringValue(for: field, pluginID: plugin.id)
    }

    func setValue(_ value: String, for field: PluginConfigField, plugin: InstalledPlugin) {
        configStore.setValue(value, for: field, pluginID: plugin.id)
        configRevision &+= 1
    }

    func boolValue(for field: PluginConfigField, plugin: InstalledPlugin) -> Bool {
        _ = configRevision
        return configStore.boolValue(for: field, pluginID: plugin.id)
    }

    func setBoolValue(_ value: Bool, for field: PluginConfigField, plugin: InstalledPlugin) {
        configStore.setBoolValue(value, for: field, pluginID: plugin.id)
        configRevision &+= 1
    }

    // MARK: - Install & Remove

    func installFromGitURL(_ urlString: String) async {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        isInstalling = true
        lastErrorMessage = nil
        lastStatusMessage = nil
        defer { isInstalling = false }

        do {
            let installed = try await registry.installFromGitRepository(trimmed)
            reloadPlugins()
            lastStatusMessage = String(localized: "Installed \(installed.manifest.name)")
            Self.logger.info("Installed plugin \(installed.id, privacy: .public) from Git")
        } catch {
            lastErrorMessage = error.localizedDescription
            Self.logger.error("Git plugin install failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func installFromFolderPanel() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.title = String(localized: "Select Plugin Folder")
        panel.prompt = String(localized: "Install")
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let folderURL = panel.url else { return }

        lastErrorMessage = nil
        lastStatusMessage = nil
        do {
            let installed = try registry.installFromDirectory(folderURL)
            reloadPlugins()
            lastStatusMessage = String(localized: "Installed \(installed.manifest.name)")
            Self.logger.info("Installed plugin \(installed.id, privacy: .public) from folder")
        } catch {
            lastErrorMessage = error.localizedDescription
            Self.logger.error("Folder plugin install failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func uninstall(_ plugin: InstalledPlugin) {
        lastErrorMessage = nil
        lastStatusMessage = nil
        do {
            try registry.uninstall(plugin)
            configStore.clearConfig(for: plugin.manifest)
            configRevision &+= 1
            reloadPlugins()
            lastStatusMessage = String(localized: "Removed \(plugin.manifest.name)")
            Self.logger.info("Uninstalled plugin \(plugin.id, privacy: .public)")
        } catch {
            lastErrorMessage = error.localizedDescription
            Self.logger.error("Plugin uninstall failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func openPluginsDirectory() {
        try? registry.ensurePluginsDirectoryExists()
        NSWorkspace.shared.open(registry.pluginsDirectory)
    }

    func revealPlugin(_ plugin: InstalledPlugin) {
        NSWorkspace.shared.activateFileViewerSelecting([plugin.directoryURL])
    }

    // MARK: - Execution

    func runAutoPluginsIfNeeded(for result: CaptureResult) {
        let targets = autoRunPlugins()
        guard !targets.isEmpty else { return }
        let screen = NSScreen.screens.first { $0.displayID == result.displayID } ?? NSScreen.main
        for plugin in targets {
            run(
                plugin: plugin,
                image: result.image,
                sourceAppName: result.appName,
                sourceWindowTitle: result.windowName,
                capturedAt: result.timestamp,
                screen: screen
            )
        }
    }

    func run(
        plugin: InstalledPlugin,
        image: CGImage,
        sourceAppName: String? = nil,
        sourceWindowTitle: String? = nil,
        ocrText: String? = nil,
        capturedAt: Date = Date(),
        screen: NSScreen? = nil
    ) {
        let config = configStore.resolvedConfig(for: plugin.manifest)
        runningPluginIDs.insert(plugin.id)
        lastErrorMessage = nil

        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.runningPluginIDs.remove(plugin.id) }

            do {
                let imageURL = try await Task.detached(priority: .userInitiated) {
                    try PluginInboxStore.writeCapture(image, date: capturedAt)
                }.value

                let context = PluginInputContext(
                    imageURL: imageURL,
                    width: image.width,
                    height: image.height,
                    sourceAppName: sourceAppName,
                    sourceWindowTitle: sourceWindowTitle,
                    ocrText: ocrText,
                    capturedAt: capturedAt
                )
                let execution = try await PluginExecutor.execute(
                    plugin: plugin,
                    context: context,
                    config: config
                )
                self.handleExecutionSuccess(execution, plugin: plugin, screen: screen)
            } catch {
                self.handleExecutionFailure(error, plugin: plugin, screen: screen)
            }
        }
    }

    func run(
        plugin: InstalledPlugin,
        imageURL: URL,
        width: Int,
        height: Int,
        sourceAppName: String? = nil,
        sourceWindowTitle: String? = nil,
        capturedAt: Date = Date(),
        screen: NSScreen? = nil
    ) {
        let config = configStore.resolvedConfig(for: plugin.manifest)
        runningPluginIDs.insert(plugin.id)
        lastErrorMessage = nil

        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.runningPluginIDs.remove(plugin.id) }

            do {
                let context = PluginInputContext(
                    imageURL: imageURL,
                    width: width,
                    height: height,
                    sourceAppName: sourceAppName,
                    sourceWindowTitle: sourceWindowTitle,
                    capturedAt: capturedAt
                )
                let execution = try await PluginExecutor.execute(
                    plugin: plugin,
                    context: context,
                    config: config
                )
                self.handleExecutionSuccess(execution, plugin: plugin, screen: screen)
            } catch {
                self.handleExecutionFailure(error, plugin: plugin, screen: screen)
            }
        }
    }

    /// Generates a small diagnostic image and executes `plugin` so the user
    /// can validate their configuration directly from Settings.
    func testRun(plugin: InstalledPlugin) {
        guard let testImage = Self.makeTestImage() else { return }
        run(
            plugin: plugin,
            image: testImage,
            sourceAppName: "Kael Shot",
            sourceWindowTitle: "Plugin Connection Test",
            capturedAt: Date(),
            screen: NSScreen.main
        )
    }

    private func handleExecutionSuccess(
        _ result: PluginExecutionResult,
        plugin: InstalledPlugin,
        screen: NSScreen?
    ) {
        if let clipboardText = result.copyToClipboard, !clipboardText.isEmpty {
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(clipboardText, forType: .string)
        }
        lastStatusMessage = result.message
        lastErrorMessage = nil
        Self.logger.info("Plugin \(plugin.id, privacy: .public) succeeded: \(result.message, privacy: .public)")
        showToast(
            result.message,
            icon: plugin.manifest.effectiveIcon,
            iconColor: .systemGreen,
            screen: screen
        )
    }

    private func handleExecutionFailure(
        _ error: Error,
        plugin: InstalledPlugin,
        screen: NSScreen?
    ) {
        let detail = error.localizedDescription
        lastErrorMessage = "\(plugin.manifest.name): \(detail)"
        Self.logger.error("Plugin \(plugin.id, privacy: .public) failed: \(detail, privacy: .public)")
        showToast(
            "\(plugin.manifest.name): \(detail)",
            icon: "exclamationmark.triangle.fill",
            iconColor: .systemOrange,
            screen: screen
        )
    }

    private func showToast(
        _ message: String,
        icon: String,
        iconColor: NSColor,
        screen: NSScreen?
    ) {
        toastWindow?.orderOut(nil)
        toastWindow = ToastWindow(
            message: message,
            icon: icon,
            iconColor: iconColor,
            screen: screen ?? NSScreen.main
        )
        toastWindow?.show()
    }

    private static func makeTestImage() -> CGImage? {
        let width = 320
        let height = 200
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }
        ctx.setFillColor(CGColor(red: 0.14, green: 0.18, blue: 0.24, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(CGColor(red: 0.96, green: 0.50, blue: 0.22, alpha: 1))
        ctx.fill(CGRect(x: 24, y: 24, width: width - 48, height: 14))
        return ctx.makeImage()
    }
}
