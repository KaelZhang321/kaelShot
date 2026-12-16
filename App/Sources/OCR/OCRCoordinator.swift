// App/Sources/OCR/OCRCoordinator.swift
import AppKit
import Observation
import os.log
import CaptureKit
import OCRKit
import SharedKit

private let logger = Logger(subsystem: "com.kaelzhang.kaelshot", category: "OCR")

@MainActor
@Observable
final class OCRCoordinator {
    private let settings: AppSettings
    weak var translationCoordinator: TranslationCoordinator?
    private var overlayWindows: [CaptureOverlayWindow] = []
    private var onboardingWindow: OCROnboardingWindow?
    private var ocrOverlayWindow: OCROverlayWindow?
    private var toastWindow: ToastWindow?

    init(settings: AppSettings) {
        self.settings = settings
    }

    // MARK: - Instant OCR

    func startInstantOCR() {
        if !settings.ocrOnboardingShown {
            showOnboarding { [weak self] in
                self?.beginInstantOCRFlow()
            }
        } else {
            beginInstantOCRFlow()
        }
    }

    private func beginInstantOCRFlow() {
        guard PermissionManager.hasScreenRecordingAccess() else {
            PermissionManager.presentScreenRecordingRequiredAlert()
            return
        }
        // Let any triggering menu bar NSMenu or shortcut settle before showing
        // the full-screen selection overlay.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
            self?.showOverlayForOCR()
        }
    }

    private func showOverlayForOCR() {
        dismissOverlay()
        for screen in NSScreen.screens {
            let overlay = CaptureOverlayWindow(
                screen: screen,
                settings: settings,
                handlesGlobalKeyEvents: overlayWindows.isEmpty,
                presetsDisabled: true
            )
            overlay.onAreaSelected = { [weak self] rect, screen in
                self?.dismissOverlay()
                self?.performInstantOCR(rect: rect, screen: screen)
            }
            overlay.onCancelled = { [weak self] in
                self?.dismissOverlay()
            }
            overlay.activate(mode: .area)
            overlayWindows.append(overlay)
        }
    }

    private func performInstantOCR(rect: CGRect, screen: NSScreen) {
        Task {
            do {
                // Allow WindowServer one frame to remove the selection dimming
                // overlay before capturing pixels for OCR.
                try? await Task.sleep(for: .milliseconds(50))

                let screenFrame = screen.frame
                // rect is already in view-local coords (0..screenWidth, 0..screenHeight, bottom-left origin)
                // Only flip Y for ScreenCaptureKit (top-left origin)
                let screenRect = CGRect(
                    x: rect.origin.x,
                    y: screenFrame.height - rect.origin.y - rect.height,
                    width: rect.width,
                    height: rect.height
                )
                let displayID = screen.displayID

                let result = try await ScreenCaptureManager.captureArea(
                    rect: screenRect,
                    displayID: displayID
                )

                let languages = resolvedRecognitionLanguages()
                let regions = try await OCRProcessFallback.recognize(
                    image: result.image,
                    languages: languages,
                    detectURLs: settings.ocrDetectLinks
                )
                let text = OCRTextFormatter.join(
                    regions,
                    keepLineBreaks: settings.ocrKeepLineBreaks,
                    convertChineseSymbols: settings.ocrConvertChineseSymbols
                )

                if text.isEmpty {
                    showToast(String(localized: "No text detected"), icon: "info.circle.fill", iconColor: .systemYellow, screen: screen)
                } else if settings.ocrInstantCopyToClipboard {
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    pasteboard.setString(text, forType: .string)
                    showToast(String(localized: "Copied \(text.count) characters"), screen: screen)
                } else {
                    showOCROverlay(image: result.image, regions: regions, anchorScreen: screen)
                }
            } catch {
                logger.error("Instant OCR failed: \(error.localizedDescription, privacy: .public)")
                showToast("OCR: \(error.localizedDescription)", icon: "xmark.circle.fill", iconColor: .systemRed, screen: screen)
            }
        }
    }

    // MARK: - Visual OCR

    /// - Parameter anchorScreen: The screen where the capture came from /
    ///   where the user was focused. When nil, the overlay falls back to the
    ///   primary display — use the nil form only when we genuinely don't know
    ///   (e.g. menu-bar invocation with no prior anchor).
    func startVisualOCR(image: CGImage, anchorScreen: NSScreen? = nil) {
        if !settings.ocrOnboardingShown {
            showOnboarding { [weak self] in
                self?.beginVisualOCR(image: image, anchorScreen: anchorScreen)
            }
        } else {
            beginVisualOCR(image: image, anchorScreen: anchorScreen)
        }
    }

    private func beginVisualOCR(image: CGImage, anchorScreen: NSScreen?) {
        Task {
            do {
                let languages = resolvedRecognitionLanguages()
                let regions = try await OCRProcessFallback.recognize(
                    image: image,
                    languages: languages,
                    detectURLs: settings.ocrDetectLinks
                )

                if regions.isEmpty {
                    showToast(String(localized: "No text detected"), icon: "info.circle.fill", iconColor: .systemYellow, screen: anchorScreen)
                    return
                }

                showOCROverlay(image: image, regions: regions, anchorScreen: anchorScreen)
            } catch {
                logger.error("Visual OCR failed: \(error.localizedDescription, privacy: .public)")
                showToast("OCR: \(error.localizedDescription)", icon: "xmark.circle.fill", iconColor: .systemRed, screen: anchorScreen)
            }
        }
    }

    /// Resolves OCR languages cleanly: respects explicit Settings choice, and
    /// when set to Auto on a CJK system/app locale, prioritizes that CJK script
    /// alongside English so Vision doesn't misread mixed CJK+English lines.
    private func resolvedRecognitionLanguages() -> [String]? {
        if let explicit = OCRTextFormatter.recognitionLanguages(primaryLanguage: settings.ocrPrimaryLanguage) {
            return explicit
        }
        let appLocaleID = settings.appLanguage.locale.identifier.replacingOccurrences(of: "_", with: "-")
        let preferred = [appLocaleID] + Locale.preferredLanguages
        for id in preferred {
            if id.hasPrefix("zh-Hant") || id.contains("-TW") || id.contains("-HK") || id.contains("-MO") {
                return ["zh-Hant", "en-US"]
            }
            if id.hasPrefix("zh") {
                return ["zh-Hans", "en-US"]
            }
            if id.hasPrefix("ja") {
                return ["ja-JP", "en-US"]
            }
            if id.hasPrefix("ko") {
                return ["ko-KR", "en-US"]
            }
            if id.hasPrefix("en") {
                return nil
            }
        }
        return nil
    }

    private func showOCROverlay(image: CGImage, regions: [TextRegion], anchorScreen: NSScreen?) {
        ocrOverlayWindow?.close()
        let window = OCROverlayWindow(
            image: image,
            regions: regions,
            keepLineBreaks: settings.ocrKeepLineBreaks,
            convertChineseSymbols: settings.ocrConvertChineseSymbols,
            anchorScreen: anchorScreen,
            locale: settings.appLanguage.locale,
            onTranslate: translationCoordinator != nil ? { [weak self] text in
                self?.translationCoordinator?.translate(recognizedText: text, anchorScreen: anchorScreen)
            } : nil
        )
        window.onClose = { [weak self] in
            self?.ocrOverlayWindow = nil
        }
        ocrOverlayWindow = window
        window.show()
    }

    // MARK: - Onboarding

    private func showOnboarding(then action: @escaping () -> Void) {
        // Tear down any existing panel first (same pattern as showOCROverlay):
        // re-triggering OCR while onboarding is still open would otherwise
        // orphan the old panel with its repeatForever animations running.
        onboardingWindow?.close()
        onboardingWindow = OCROnboardingWindow(onDismiss: { [weak self] in
            self?.settings.ocrOnboardingShown = true
            self?.onboardingWindow?.close()
            action()
        })
        onboardingWindow?.onClose = { [weak self] in
            self?.onboardingWindow = nil
        }
        onboardingWindow?.show()
    }

    // MARK: - Helpers

    private func dismissOverlay() {
        for window in overlayWindows {
            window.deactivate()
        }
        overlayWindows.removeAll()
    }

    private func showToast(_ message: String, icon: String = "checkmark.circle.fill", iconColor: NSColor = .systemGreen, screen: NSScreen? = nil) {
        toastWindow?.orderOut(nil)
        toastWindow = ToastWindow(message: message, icon: icon, iconColor: iconColor, screen: screen)
        toastWindow?.show()
    }
}
