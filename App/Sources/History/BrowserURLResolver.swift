// App/Sources/History/BrowserURLResolver.swift
import Foundation

/// Best-effort, non-blocking resolver that fetches the active tab URL when a
/// screenshot is captured from a supported macOS web browser.
enum BrowserURLResolver {
    private static let safariBundles: Set<String> = [
        "com.apple.Safari",
        "com.apple.SafariTechnologyPreview",
    ]

    private static let chromiumBundles: Set<String> = [
        "com.google.Chrome",
        "com.google.Chrome.canary",
        "com.microsoft.edgemac",
        "com.brave.Browser",
        "company.thebrowser.Browser", // Arc
        "com.vivaldi.Vivaldi",
        "com.operasoftware.Opera",
    ]

    /// Returns the active webpage URL for known browser bundle IDs, or `nil`
    /// if the source app is not a supported browser or permission isn't granted.
    static func resolveActiveURL(forBundleID bundleID: String?) -> String? {
        guard let bundleID else { return nil }

        let script: String
        if safariBundles.contains(bundleID) {
            script = "tell application id \"\(bundleID)\" to get URL of front document"
        } else if chromiumBundles.contains(bundleID) {
            script = "tell application id \"\(bundleID)\" to get URL of active tab of front window"
        } else {
            return nil
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]

        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr

        do {
            try process.run()
        } catch {
            return nil
        }

        let deadline = Date().addingTimeInterval(1.2)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        if process.isRunning {
            process.terminate()
            return nil
        }
        guard process.terminationStatus == 0 else { return nil }

        let data = stdout.fileHandleForReading.readDataToEndOfFile()
        guard let raw = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return nil
        }
        return raw
    }
}
