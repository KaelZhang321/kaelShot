// App/Sources/Capture/CaptureCloudShareHelper.swift
import Foundation
import CoreGraphics
import UserNotifications
import CaptureKit
import SharedKit
import ShareKit

/// Dedicated collaborator for post-capture Cloud Share encoding, upload,
/// error humanization, and macOS user notifications — extracted from
/// `CaptureCoordinator` to preserve single responsibility.
@MainActor
enum CaptureCloudShareHelper {
    static func uploadAfterCapture(
        result: CaptureResult,
        entryID: UUID,
        outputOptions: ScreenshotOutputOptions,
        shareCoordinator: ShareCoordinator,
        historyCoordinator: HistoryCoordinator?,
        log: (String) -> Void
    ) async {
        let image = result.image

        // Encode + write off the main actor so large images don't block the UI.
        log("Cloud Share encode starting size=\(image.width)x\(image.height)")
        let tempURL: URL? = await Task.detached(priority: .userInitiated) { () -> URL? in
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString)
                .appendingPathExtension(outputOptions.format.fileFormat.rawValue)
            guard let data = ImageEncoders.default.encode(
                image, format: outputOptions.format, quality: outputOptions.quality
            ) else { return nil }
            do {
                try data.write(to: url)
                return url
            } catch {
                return nil
            }
        }.value

        guard let tempURL else {
            log("Cloud Share encode failed")
            postNotification(
                title: String(localized: "Cloud share failed"),
                body: String(localized: "Couldn't encode capture for upload.")
            )
            return
        }
        defer { try? FileManager.default.removeItem(at: tempURL) }

        do {
            log("Cloud Share upload starting")
            let url = try await shareCoordinator.upload(
                file: tempURL,
                contentType: outputOptions.format.mimeType
            )
            // ShareCoordinator already copied the URL to clipboard on success.
            log("Cloud Share upload succeeded host=\(url.host ?? "unknown")")
            historyCoordinator?.setCloudURL(id: entryID, url: url.absoluteString)
            log("Cloud Share history URL persisted")
            postNotification(
                title: String(localized: "Cloud share ready"),
                body: String(localized: "Link copied to clipboard.")
            )
        } catch let err as ShareError {
            let reason = humanizeShareError(err)
            log("Cloud Share upload failed shareError=\(reason)")
            postNotification(
                title: String(localized: "Cloud share failed"),
                body: reason
            )
        } catch {
            log("Cloud Share upload failed error=\(error.localizedDescription)")
            postNotification(
                title: String(localized: "Cloud share failed"),
                body: error.localizedDescription
            )
        }
    }

    static func humanizeShareError(_ err: ShareError) -> String {
        switch err {
        case .invalidCredentials:
            return String(localized: "Cloud credentials are invalid.")
        case .network(let underlying):
            return String(localized: "Network error: \(underlying)")
        case .quotaExceeded:
            return String(localized: "Cloud quota exceeded.")
        case .publicAccessUnreachable:
            return String(localized: "Upload OK but public URL unreachable.")
        case .invalidURLPrefix(let reason):
            return String(localized: "Invalid URL prefix: \(reason)")
        case .notConfigured:
            return String(localized: "Cloud Share is not configured.")
        case .unknown(let detail):
            return detail
        }
    }

    /// Post a macOS user notification. Requests authorization on the first call.
    static func postNotification(title: String, body: String) {
        let center = UNUserNotificationCenter.current()
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil
        )
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            center.add(request, withCompletionHandler: nil)
        }
    }
}
