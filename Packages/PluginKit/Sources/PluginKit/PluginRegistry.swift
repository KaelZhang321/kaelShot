import Foundation

/// Discovers, validates, installs, and removes external kaelShot plugins under
/// `~/Library/Application Support/com.kaelzhang.kaelshot/plugins/`.
public final class PluginRegistry: Sendable {
    public let pluginsDirectory: URL

    public static func defaultPluginsDirectory() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return appSupport
            .appendingPathComponent("com.kaelzhang.kaelshot", isDirectory: true)
            .appendingPathComponent("plugins", isDirectory: true)
    }

    public init(pluginsDirectory: URL = defaultPluginsDirectory()) {
        self.pluginsDirectory = pluginsDirectory
    }

    public func ensurePluginsDirectoryExists() throws {
        try FileManager.default.createDirectory(at: pluginsDirectory, withIntermediateDirectories: true)
    }

    /// Scans `pluginsDirectory` for valid plugin folders containing `manifest.json`.
    public func discoverPlugins() -> [InstalledPlugin] {
        let fm = FileManager.default
        try? ensurePluginsDirectoryExists()
        guard let children = try? fm.contentsOfDirectory(
            at: pluginsDirectory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let decoder = JSONDecoder()
        var discovered: [InstalledPlugin] = []

        for dir in children {
            let isDir = (try? dir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard isDir else { continue }
            let manifestURL = dir.appendingPathComponent("manifest.json")
            guard fm.fileExists(atPath: manifestURL.path),
                  let data = try? Data(contentsOf: manifestURL),
                  let manifest = try? decoder.decode(PluginManifest.self, from: data),
                  (try? manifest.validate()) != nil else {
                continue
            }
            discovered.append(InstalledPlugin(manifest: manifest, directoryURL: dir))
        }

        return discovered.sorted { $0.manifest.name.localizedCaseInsensitiveCompare($1.manifest.name) == .orderedAscending }
    }

    /// Installs (or updates) a plugin from a local directory containing `manifest.json`.
    @discardableResult
    public func installFromDirectory(_ sourceDir: URL) throws -> InstalledPlugin {
        let fm = FileManager.default
        let manifestURL = sourceDir.appendingPathComponent("manifest.json")
        guard fm.fileExists(atPath: manifestURL.path) else {
            throw PluginError.invalidManifest("No manifest.json found in \(sourceDir.path)")
        }
        let data = try Data(contentsOf: manifestURL)
        let manifest = try JSONDecoder().decode(PluginManifest.self, from: data)
        try manifest.validate()

        try ensurePluginsDirectoryExists()
        let safeFolderName = manifest.id.replacingOccurrences(of: "/", with: "_")
        let destDir = pluginsDirectory.appendingPathComponent(safeFolderName, isDirectory: true)

        if sourceDir.standardizedFileURL != destDir.standardizedFileURL {
            if fm.fileExists(atPath: destDir.path) {
                try fm.removeItem(at: destDir)
            }
            try fm.copyItem(at: sourceDir, to: destDir)
        }

        // Ensure executable runner scripts remain executable after copy.
        if manifest.runner.type == .executable,
           let cmd = manifest.runner.command,
           !cmd.hasPrefix("/") {
            let scriptURL = destDir.appendingPathComponent(cmd)
            if fm.fileExists(atPath: scriptURL.path) {
                try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)
            }
        }

        return InstalledPlugin(manifest: manifest, directoryURL: destDir)
    }

    /// Installs a plugin directly from a Git repository URL (e.g. GitHub) using `git clone --depth 1`.
    @discardableResult
    public func installFromGitRepository(_ urlString: String) async throws -> InstalledPlugin {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.hasPrefix("https://") || trimmed.hasPrefix("git@") || trimmed.hasPrefix("file://") else {
            throw PluginError.installFailed("Repository URL must start with https:// or git@")
        }

        return try await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let staging = fm.temporaryDirectory.appendingPathComponent("kaelshot-plugin-\(UUID().uuidString)", isDirectory: true)
            defer { try? fm.removeItem(at: staging) }

            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            process.arguments = ["clone", "--depth", "1", trimmed, staging.path]

            let stderrPipe = Pipe()
            process.standardError = stderrPipe
            process.standardOutput = FileHandle.nullDevice

            try process.run()
            process.waitUntilExit()

            guard process.terminationStatus == 0 else {
                let errText = String(data: stderrPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? "git clone failed"
                throw PluginError.installFailed(errText)
            }

            // Remove .git directory before copying into installed plugins directory.
            let gitDir = staging.appendingPathComponent(".git", isDirectory: true)
            try? fm.removeItem(at: gitDir)

            return try self.installFromDirectory(staging)
        }.value
    }

    /// Removes an installed plugin directory from disk.
    public func uninstall(_ plugin: InstalledPlugin) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: plugin.directoryURL.path) {
            try fm.removeItem(at: plugin.directoryURL)
        }
    }
}
