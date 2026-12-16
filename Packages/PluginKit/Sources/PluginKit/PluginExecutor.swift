import AppKit
import Foundation
import os

/// Structured execution result returned by any kaelShot plugin.
public struct PluginExecutionResult: Equatable, Sendable {
    public let ok: Bool
    public let message: String
    public let copyToClipboard: String?

    public init(ok: Bool, message: String, copyToClipboard: String? = nil) {
        self.ok = ok
        self.message = message
        self.copyToClipboard = copyToClipboard
    }
}

private struct PluginJSONReceipt: Decodable {
    let ok: Bool?
    let message: String?
    let error: String?
    let copyToClipboard: String?
}

/// Executes installed kaelShot plugins (`executable`, `urlScheme`, `httpWebhook`)
/// off the main actor with template expansion, environment variables, and timeout protection.
public enum PluginExecutor {
    public static func renderTemplate(
        _ template: String,
        context: PluginInputContext,
        config: [String: String],
        urlEncode: Bool = false
    ) -> String {
        func encode(_ value: String) -> String {
            guard urlEncode else { return value }
            return value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? value
        }

        var output = template
        let builtins: [String: String] = [
            "imagePath": context.imageURL.path,
            "imageURL": context.imageURL.absoluteString,
            "imageName": context.imageURL.lastPathComponent,
            "width": "\(context.width)",
            "height": "\(context.height)",
            "appName": context.sourceAppName ?? "",
            "windowTitle": context.sourceWindowTitle ?? "",
            "ocrText": context.ocrText ?? "",
        ]
        for (key, value) in builtins {
            output = output.replacingOccurrences(of: "{{\(key)}}", with: encode(value))
        }
        for (key, value) in config {
            output = output.replacingOccurrences(of: "{{config.\(key)}}", with: encode(value))
        }
        return output
    }

    public static func execute(
        plugin: InstalledPlugin,
        context: PluginInputContext,
        config: [String: String]
    ) async throws -> PluginExecutionResult {
        try plugin.manifest.validate()

        switch plugin.manifest.runner.type {
        case .executable:
            return try await runExecutable(plugin: plugin, context: context, config: config)
        case .urlScheme:
            return try await runURLScheme(plugin: plugin, context: context, config: config)
        case .httpWebhook:
            return try await runHTTPWebhook(plugin: plugin, context: context, config: config)
        }
    }

    // MARK: - Executable Runner

    private static func runExecutable(
        plugin: InstalledPlugin,
        context: PluginInputContext,
        config: [String: String]
    ) async throws -> PluginExecutionResult {
        let runner = plugin.manifest.runner
        guard let rawCommand = runner.command?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawCommand.isEmpty else {
            throw PluginError.executableNotFound("")
        }

        let resolvedExecutable = resolveExecutableURL(command: rawCommand, pluginDir: plugin.directoryURL)
        guard FileManager.default.isExecutableFile(atPath: resolvedExecutable.path) else {
            throw PluginError.executableNotFound(resolvedExecutable.path)
        }

        let resolvedArgs = (runner.args ?? []).map {
            renderTemplate($0, context: context, config: config)
        }

        var env = ProcessInfo.processInfo.environment
        // Ensure common Homebrew / Orca / local tool paths are searchable even from Finder-launched .app bundles.
        let extraPaths = [
            "/Applications/Orca.app/Contents/Resources/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
        ]
        let existingPath = env["PATH"] ?? ""
        let mergedPath = (extraPaths + existingPath.split(separator: ":").map(String.init))
            .reduce(into: [String]()) { acc, item in
                if !item.isEmpty && !acc.contains(item) { acc.append(item) }
            }
            .joined(separator: ":")
        env["PATH"] = mergedPath
        env["KAELSHOT_PLUGIN_ID"] = plugin.manifest.id
        env["KAELSHOT_PLUGIN_DIR"] = plugin.directoryURL.path
        env["KAELSHOT_IMAGE_PATH"] = context.imageURL.path
        env["KAELSHOT_IMAGE_WIDTH"] = "\(context.width)"
        env["KAELSHOT_IMAGE_HEIGHT"] = "\(context.height)"
        env["KAELSHOT_APP_NAME"] = context.sourceAppName ?? ""
        env["KAELSHOT_WINDOW_TITLE"] = context.sourceWindowTitle ?? ""
        env["KAELSHOT_OCR_TEXT"] = context.ocrText ?? ""
        if let configData = try? JSONSerialization.data(withJSONObject: config, options: [.sortedKeys]),
           let configJSON = String(data: configData, encoding: .utf8) {
            env["KAELSHOT_CONFIG_JSON"] = configJSON
        }

        let timeoutSeconds = runner.resolvedTimeoutSeconds
        let pluginName = plugin.manifest.name
        let workingDir = plugin.directoryURL

        return try await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = resolvedExecutable
            process.arguments = resolvedArgs
            process.environment = env
            process.currentDirectoryURL = workingDir

            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe

            try process.run()

            let timedOut = OSAllocatedUnfairLock(initialState: false)
            let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
            timer.schedule(deadline: .now() + timeoutSeconds)
            timer.setEventHandler {
                if process.isRunning {
                    timedOut.withLock { $0 = true }
                    process.terminate()
                }
            }
            timer.resume()

            process.waitUntilExit()
            timer.cancel()

            if timedOut.withLock({ $0 }) {
                throw PluginError.timedOut(Int(timeoutSeconds))
            }

            let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            let stdoutText = String(data: stdoutData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let stderrText = String(data: stderrData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

            if let receipt = parseJSONReceipt(from: stdoutText) {
                let ok = receipt.ok ?? (process.terminationStatus == 0)
                if ok {
                    let message = receipt.message ?? "Sent via \(pluginName)"
                    return PluginExecutionResult(
                        ok: true,
                        message: message,
                        copyToClipboard: receipt.copyToClipboard
                    )
                } else {
                    let errMsg = receipt.error ?? receipt.message ?? (stderrText.isEmpty ? "Plugin returned failure" : stderrText)
                    throw PluginError.executionFailed(errMsg)
                }
            }

            if process.terminationStatus == 0 {
                let message = stdoutText.isEmpty ? "Sent via \(pluginName)" : stdoutText
                return PluginExecutionResult(ok: true, message: message)
            } else {
                let detail = !stderrText.isEmpty ? stderrText : (!stdoutText.isEmpty ? stdoutText : "Exited with status \(process.terminationStatus)")
                throw PluginError.executionFailed(detail)
            }
        }.value
    }

    private static func resolveExecutableURL(command: String, pluginDir: URL) -> URL {
        if command.hasPrefix("/") {
            return URL(fileURLWithPath: command)
        }
        let localCandidate = pluginDir.appendingPathComponent(command)
        if FileManager.default.fileExists(atPath: localCandidate.path) {
            return localCandidate
        }
        for dir in ["/Applications/Orca.app/Contents/Resources/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"] {
            let candidate = URL(fileURLWithPath: dir).appendingPathComponent(command)
            if FileManager.default.isExecutableFile(atPath: candidate.path) {
                return candidate
            }
        }
        return localCandidate
    }

    private static func parseJSONReceipt(from text: String) -> PluginJSONReceipt? {
        guard !text.isEmpty else { return nil }
        // Support plugins that emit diagnostic lines before the final JSON receipt line.
        let candidates = [text] + text.split(separator: "\n").reversed().map(String.init)
        let decoder = JSONDecoder()
        for candidate in candidates {
            let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("{"), trimmed.hasSuffix("}"),
                  let data = trimmed.data(using: .utf8),
                  let receipt = try? decoder.decode(PluginJSONReceipt.self, from: data) else {
                continue
            }
            return receipt
        }
        return nil
    }

    // MARK: - URL Scheme Runner

    private static func runURLScheme(
        plugin: InstalledPlugin,
        context: PluginInputContext,
        config: [String: String]
    ) async throws -> PluginExecutionResult {
        guard let template = plugin.manifest.runner.urlTemplate else {
            throw PluginError.invalidURL("")
        }
        let rendered = renderTemplate(template, context: context, config: config, urlEncode: true)
        guard let url = URL(string: rendered) else {
            throw PluginError.invalidURL(rendered)
        }
        let opened = await MainActor.run {
            NSWorkspace.shared.open(url)
        }
        guard opened else {
            throw PluginError.executionFailed("Could not open URL: \(rendered)")
        }
        return PluginExecutionResult(ok: true, message: "Opened in \(plugin.manifest.name)")
    }

    // MARK: - HTTP Webhook Runner

    private static func runHTTPWebhook(
        plugin: InstalledPlugin,
        context: PluginInputContext,
        config: [String: String]
    ) async throws -> PluginExecutionResult {
        let runner = plugin.manifest.runner
        guard let template = runner.urlTemplate else {
            throw PluginError.invalidURL("")
        }
        let renderedURL = renderTemplate(template, context: context, config: config)
        guard let url = URL(string: renderedURL) else {
            throw PluginError.invalidURL(renderedURL)
        }

        let imageData = try Data(contentsOf: context.imageURL)
        let payload: [String: Any] = [
            "pluginId": plugin.manifest.id,
            "filename": context.imageURL.lastPathComponent,
            "width": context.width,
            "height": context.height,
            "appName": context.sourceAppName ?? "",
            "windowTitle": context.sourceWindowTitle ?? "",
            "ocrText": context.ocrText ?? "",
            "imageBase64": imageData.base64EncodedString(),
            "config": config,
        ]

        var request = URLRequest(url: url, timeoutInterval: runner.resolvedTimeoutSeconds)
        request.httpMethod = runner.method ?? "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let headers = runner.headers {
            for (k, v) in headers {
                request.setValue(renderTemplate(v, context: context, config: config), forHTTPHeaderField: k)
            }
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            let body = String(data: data, encoding: .utf8) ?? ""
            throw PluginError.executionFailed("HTTP \(status): \(body.prefix(160))")
        }

        let bodyText = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if let receipt = parseJSONReceipt(from: bodyText) {
            return PluginExecutionResult(
                ok: receipt.ok ?? true,
                message: receipt.message ?? "Sent to \(plugin.manifest.name)",
                copyToClipboard: receipt.copyToClipboard
            )
        }
        return PluginExecutionResult(ok: true, message: "Sent to \(plugin.manifest.name)")
    }
}
