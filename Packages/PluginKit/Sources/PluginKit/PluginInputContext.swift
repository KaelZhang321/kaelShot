import CoreGraphics
import Foundation
import SharedKit

/// Snapshot of capture context passed into a plugin execution.
public struct PluginInputContext: Sendable {
    public let imageURL: URL
    public let width: Int
    public let height: Int
    public let sourceAppName: String?
    public let sourceWindowTitle: String?
    public let ocrText: String?
    public let capturedAt: Date

    public init(
        imageURL: URL,
        width: Int,
        height: Int,
        sourceAppName: String? = nil,
        sourceWindowTitle: String? = nil,
        ocrText: String? = nil,
        capturedAt: Date = Date()
    ) {
        self.imageURL = imageURL
        self.width = width
        self.height = height
        self.sourceAppName = sourceAppName
        self.sourceWindowTitle = sourceWindowTitle
        self.ocrText = ocrText
        self.capturedAt = capturedAt
    }
}

/// Manages a rolling local inbox directory for screenshots handed off to
/// external plugins (so asynchronous tools such as Orca agents can read the
/// image path reliably after capture).
public enum PluginInboxStore {
    public static func defaultInboxDirectory() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return appSupport
            .appendingPathComponent("com.kaelzhang.kaelshot", isDirectory: true)
            .appendingPathComponent("plugin-inbox", isDirectory: true)
    }

    public static func writeCapture(
        _ image: CGImage,
        directory: URL = defaultInboxDirectory(),
        date: Date = Date()
    ) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let shortID = UUID().uuidString.prefix(8).lowercased()
        let filename = "kaelshot-\(formatter.string(from: date))-\(shortID).png"
        let url = directory.appendingPathComponent(filename)

        guard let pngData = ImageUtilities.pngData(from: image) else {
            throw PluginError.executionFailed("Failed to encode screenshot as PNG for plugin")
        }
        try pngData.write(to: url, options: [.atomic])
        pruneExpiredFiles(in: directory)
        return url
    }

    /// Removes inbox images older than `maxAgeDays` (default: 7 days).
    public static func pruneExpiredFiles(in directory: URL, maxAgeDays: Int = 7) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        let cutoff = Date().addingTimeInterval(-TimeInterval(maxAgeDays * 86_400))
        for url in files {
            if let values = try? url.resourceValues(forKeys: [.contentModificationDateKey]),
               let modified = values.contentModificationDate,
               modified < cutoff {
                try? fm.removeItem(at: url)
            }
        }
    }
}
