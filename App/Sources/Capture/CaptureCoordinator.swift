// App/Sources/Capture/CaptureCoordinator.swift
import AppKit
import CoreImage
import Observation
import os.log
import UserNotifications
import AnnotationKit
import CaptureKit
import OCRKit
import PluginKit
import SharedKit
import ShareKit

@MainActor
@Observable
final class CaptureCoordinator {
    private static let logger = Logger(subsystem: "com.kaelzhang.kaelshot", category: "Capture")
    private let settings: AppSettings
    private var overlayWindows: [CaptureOverlayWindow] = []
    private var isSelectionFlowStarting = false
    private var pendingSelectionWorkItem: DispatchWorkItem?
    private let quickAccessStack = QuickAccessStackManager()
    private(set) var annotationWindow: AnnotationEditorWindow?
    private var inlineAnnotationWindow: InlineAnnotationEditorWindow?
    private var allInOneToolbarWindow: CaptureAllInOneToolbarWindow?
    private var pinnedControllers: [PinnedScreenshotController] = []
    /// Opaque freeze-screen windows (one per display) that replace the live desktop
    private var freezeWindows: [NSWindow] = []
    private var scrollCaptureController: ScrollCaptureController?
    private var scrollCaptureOverlay: ScrollCaptureOverlay?
    private var selfTimerHUD: SelfTimerHUD?
    private var toastWindow: ToastWindow?
    private var qrCodeResultWindow: QRCodeResultWindow?
    private var temporarilyHiddenOwnWindows: [NSWindow] = []

    var isCaptureSelectionActive: Bool {
        isSelectionFlowStarting
            || !overlayWindows.isEmpty
            || allInOneToolbarWindow != nil
            || selfTimerHUD != nil
    }

    var lastCaptureResult: CaptureResult?
    var ocrCoordinator: OCRCoordinator?
    var translationCoordinator: TranslationCoordinator?
    var recordingCoordinator: RecordingCoordinator?
    var historyCoordinator: HistoryCoordinator?
    var shareCoordinator: ShareCoordinator?
    var pluginCoordinator: PluginCoordinator?
    var aiCoordinator: AICoordinator?
    var workflowCoordinator: WorkflowCoordinator?
    var colorPickerCoordinator: ColorPickerCoordinator?

    /// Post-capture action override. When set, ignores Settings toggles.
    private(set) var pendingAction: PostCaptureAction = .default
    private var pendingSourceApplication: SourceApplication?

    private struct SourceApplication: Sendable {
        let name: String?
        let bundleIdentifier: String?
    }

    /// User's answer to the "Overwrite Original" / "Save as New Copy" prompt
    /// shown when saving a file opened from disk (see `handleOpenedFileSave`).
    enum OpenedImageSaveChoice {
        case overwrite
        case saveAsCopy
        case cancel
    }

    enum PostCaptureAction: Equatable {
        case `default`    // Use Settings (Show Preview / Copy / Auto Save)
        case clipboard    // Copy to clipboard only, no preview
        case annotate     // Open the full annotation editor directly
        case inlineAnnotate // Open the All-in-One inline annotation editor
        case ocr          // Open visual OCR directly
        case translate    // Translate selected screenshot directly
        case qrCode       // Decode QR / barcode locally and present result HUD
        case aiAssistant  // Open AI Assistant directly with the screenshot
        case workflow(CaptureWorkflow) // Run a specific workflow pipeline directly
        case pin          // Pin selected capture to screen
        case save         // Save to file only, no preview
        case share        // Upload to cloud, skip Quick Access, save to history

        var playsShutterSound: Bool {
            switch self {
            case .annotate, .inlineAnnotate, .qrCode, .translate:
                false
            case .default, .clipboard, .ocr, .aiAssistant, .workflow, .pin, .save, .share:
                true
            }
        }

        var savesOriginalCaptureToHistory: Bool {
            switch self {
            case .annotate, .inlineAnnotate, .pin, .qrCode:
                false
            case .default, .clipboard, .ocr, .translate, .aiAssistant, .workflow, .save, .share:
                true
            }
        }
    }

    init(settings: AppSettings) {
        self.settings = settings
    }

    private func rememberSourceApplication() {
        pendingSourceApplication = currentSourceApplication()
    }

    private func currentSourceApplication() -> SourceApplication? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        if app.bundleIdentifier == Bundle.main.bundleIdentifier {
            return nil
        }

        let name = app.localizedName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let bundleIdentifier = app.bundleIdentifier
        guard !(name?.isEmpty ?? true) || bundleIdentifier != nil else { return nil }
        return SourceApplication(name: name, bundleIdentifier: bundleIdentifier)
    }

    private func captureResultWithPendingSource(_ result: CaptureResult) -> CaptureResult {
        defer { pendingSourceApplication = nil }
        guard let source = pendingSourceApplication,
              result.appName == nil || result.appBundleIdentifier == nil else {
            return result
        }

        return CaptureResult(
            image: result.image,
            mode: result.mode,
            captureRect: result.captureRect,
            windowName: result.windowName,
            appName: result.appName ?? source.name,
            appBundleIdentifier: result.appBundleIdentifier ?? source.bundleIdentifier,
            timestamp: result.timestamp,
            displayID: result.displayID
        )
    }

    private func timestampedResultIfNeeded(_ result: CaptureResult) -> CaptureResult {
        let options = settings.screenshotTimestampOptions
        guard options.isEnabled,
              let image = ScreenshotTimestampRenderer.render(
                image: result.image,
                date: result.timestamp,
                options: options
              ) else {
            return result
        }

        return CaptureResult(
            image: image,
            mode: result.mode,
            captureRect: result.captureRect,
            windowName: result.windowName,
            appName: result.appName,
            appBundleIdentifier: result.appBundleIdentifier,
            timestamp: result.timestamp,
            displayID: result.displayID
        )
    }

    private func beautifiedResultIfNeeded(_ result: CaptureResult, action: PostCaptureAction) -> CaptureResult {
        // Editors start from the plain capture so Beautify stays adjustable there.
        guard settings.autoBeautifyScreenshots,
              ![.pin, .ocr, .translate, .qrCode, .aiAssistant, .annotate, .inlineAnnotate].contains(action) else { return result }
        var style = BeautifySettings.saved(settings: settings)
        style.isEnabled = true
        guard let image = BeautifyRenderer.render(image: result.image, settings: style) else { return result }

        return CaptureResult(
            image: image,
            mode: result.mode,
            captureRect: result.captureRect,
            windowName: result.windowName,
            appName: result.appName,
            appBundleIdentifier: result.appBundleIdentifier,
            timestamp: result.timestamp,
            displayID: result.displayID
        )
    }

    func captureArea() {
        startAreaCapture(action: .default)
    }

    func captureAreaToClipboard() {
        startAreaCapture(action: .clipboard)
    }

    func captureAreaAndAnnotate() {
        startAreaCapture(action: .annotate)
    }

    func captureAreaAndPin() {
        startAreaCapture(action: .pin)
    }

    func captureAreaForWorkflow(_ workflow: CaptureWorkflow) {
        startAreaCapture(action: .workflow(workflow))
    }

    func pinFromClipboard(pasteboard: NSPasteboard = .general) {
        let screen = NSScreen.screens.first {
            NSMouseInRect(NSEvent.mouseLocation, $0.frame, false)
        } ?? NSScreen.main

        switch ClipboardPinContentReader.render(
            from: pasteboard,
            visibleFrame: screen?.visibleFrame
        ) {
        case let .image(image):
            pinRenderedImage(
                image,
                anchor: screen?.frame,
                sourceAppName: String(localized: "Clipboard"),
                activatesApp: false
            )
        case .tooLarge:
            showToast(
                String(localized: "Clipboard content is too large to pin"),
                icon: "exclamationmark.triangle",
                iconColor: .systemYellow
            )
        case .unsupported:
            showToast(
                String(localized: "No supported content found on clipboard"),
                icon: "doc.on.clipboard",
                iconColor: .systemYellow
            )
        }
    }

    func editClipboardImage() {
        guard let image = ClipboardImageReader.image() else {
            showToast(
                String(localized: "No image found on clipboard"),
                icon: "photo.on.rectangle.angled",
                iconColor: .systemYellow
            )
            return
        }

        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }
            ?? NSScreen.main
        let result = CaptureResult(
            image: image,
            mode: .area,
            captureRect: CGRect(x: 0, y: 0, width: image.width, height: image.height),
            appName: String(localized: "Clipboard"),
            displayID: screen?.displayID ?? CGMainDisplayID()
        )
        openAnnotationEditor(result, anchorScreen: screen)
    }

    /// Test seam — injected by tests so no real NSOpenPanel appears.
    var openPanelURLsProvider: (() -> [URL])?

    @discardableResult
    func openImageFiles(_ urls: [URL]) -> Bool {
        let candidates = urls.filter(ImageFileReader.isSupported)
        guard let (url, image) = candidates.lazy
            .compactMap({ candidateURL in ImageFileReader.image(at: candidateURL).map { (candidateURL, $0) } })
            .first
        else {
            if !urls.isEmpty {
                showToast(
                    String(localized: "Couldn't open image"),
                    icon: "photo.on.rectangle.angled",
                    iconColor: .systemYellow
                )
            }
            return false
        }

        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }
            ?? NSScreen.main
        let result = CaptureResult(
            image: image,
            mode: .area,
            captureRect: CGRect(x: 0, y: 0, width: image.width, height: image.height),
            appName: url.deletingPathExtension().lastPathComponent,
            displayID: screen?.displayID ?? CGMainDisplayID()
        )

        if candidates.count > 1 {
            showToast(
                String(localized: "Opened 1 of \(candidates.count) images"),
                icon: "photo.on.rectangle.angled",
                iconColor: .systemYellow
            )
        }

        openAnnotationEditor(result, anchorScreen: screen, openedFileURL: url)
        return true
    }

    func openImageFilesWithPanel() {
        let urls = openPanelURLsProvider?() ?? runImageOpenPanel()
        guard !urls.isEmpty else { return }
        openImageFiles(urls)
    }

    private func runImageOpenPanel() -> [URL] {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ImageFileReader.supportedContentTypes
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        // LSUIElement app — the panel needs explicit activation to come to the front.
        NSApp.activate(ignoringOtherApps: true)
        return panel.runModal() == .OK ? panel.urls : []
    }

    /// Test seam — injected by tests so no real NSAlert appears.
    var saveChoicePrompt: ((URL) -> OpenedImageSaveChoice)?

    /// Save handler for a file opened from disk (vs. a fresh capture).
    /// Returns `false` when the user cancels (window should stay open).
    @discardableResult
    func handleOpenedFileSave(
        _ rendered: CGImage,
        originalURL: URL,
        sourceAppName: String?,
        sourceWindowTitle: String?,
        date: Date
    ) -> Bool {
        switch settings.openedImageSaveBehavior {
        case .overwrite:
            return overwriteOriginalFile(rendered, at: originalURL)
        case .copy:
            saveRenderedImage(rendered, sourceAppName: sourceAppName, sourceWindowTitle: sourceWindowTitle, date: date)
            return true
        case .ask:
            let choice = saveChoicePrompt?(originalURL) ?? promptSaveChoice(for: originalURL)
            switch choice {
            case .overwrite:
                return overwriteOriginalFile(rendered, at: originalURL)
            case .saveAsCopy:
                saveRenderedImage(rendered, sourceAppName: sourceAppName, sourceWindowTitle: sourceWindowTitle, date: date)
                return true
            case .cancel:
                return false
            }
        }
    }

    private func promptSaveChoice(for url: URL) -> OpenedImageSaveChoice {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = String(localized: "Save changes to \"\(url.lastPathComponent)\"?")
        alert.informativeText = String(localized: "You can overwrite the original file or save your annotations as a new file.")
        alert.addButton(withTitle: String(localized: "Save as New Copy"))
        alert.addButton(withTitle: String(localized: "Overwrite Original"))
        alert.addButton(withTitle: String(localized: "Cancel"))

        NSApp.activate(ignoringOtherApps: true)
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            return .saveAsCopy
        case .alertSecondButtonReturn:
            return .overwrite
        default:
            return .cancel
        }
    }

    @discardableResult
    private func overwriteOriginalFile(_ rendered: CGImage, at url: URL) -> Bool {
        guard let data = ImageFileWriter.data(from: rendered, matchingFormatOf: url) else {
            showToast(
                String(localized: "Couldn't overwrite file"),
                icon: "exclamationmark.triangle",
                iconColor: .systemRed
            )
            return false
        }
        do {
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            showToast(
                String(localized: "Couldn't overwrite file"),
                icon: "exclamationmark.triangle",
                iconColor: .systemRed
            )
            return false
        }
    }

    func captureAreaAndShare() {
        logDiagnostic("Capture and Share shortcut invoked")
        // Gate: Cloud Share not configured → ask AppDelegate (via notification) to
        // open Preferences → Cloud Share tab. We avoid `NSApp.delegate as? AppDelegate`
        // because the cast fails under SwiftUI's @NSApplicationDelegateAdaptor proxying.
        guard shareCoordinator != nil else {
            logDiagnostic("Cloud Share shortcut blocked: coordinator not configured")
            NotificationCenter.default.post(
                name: .openScreenshotSettings,
                object: PreferencesTab.cloudShare
            )
            return
        }

        // Upload requests are serialized by ShareCoordinator, so a capture made
        // during another upload waits in FIFO order instead of being dropped.
        startAreaCapture(action: .share)
    }

    /// Test seam — lets unit tests bypass Screen Recording preflight checks.
    var screenRecordingAccessProvider: (() -> Bool)?

    /// Verifies Screen Recording permission silently BEFORE creating any
    /// freeze window or full-screen overlay. If denied (or invalidated by an
    /// ad-hoc rebuild's CDHash change), presents a single actionable alert
    /// instead of darkening/blacking out the screen or triggering duplicate
    /// macOS TCC popups.
    private func ensureScreenRecordingAccess() -> Bool {
        let granted = screenRecordingAccessProvider?() ?? PermissionManager.hasScreenRecordingAccess()
        guard granted else {
            PermissionManager.presentScreenRecordingRequiredAlert()
            return false
        }
        return true
    }

    func captureAllInOne() {
        guard !isCaptureSelectionActive else { return }
        guard ensureScreenRecordingAccess() else { return }
        isSelectionFlowStarting = true
        pendingAction = .default
        rememberSourceApplication()
        scheduleSelectionStart { [weak self] in
            self?.showFrozenAllInOneOverlay()
        }
    }

    private func startAreaCapture(action: PostCaptureAction) {
        guard !isCaptureSelectionActive else { return }
        guard ensureScreenRecordingAccess() else { return }
        pendingAction = action
        isSelectionFlowStarting = true
        rememberSourceApplication()
        // Always freeze the screen first, then show the selection overlay on top
        // of the frozen backdrop. Freezing captures the current frame (including
        // any open dropdowns/popovers/menus) BEFORE the overlay takes key-window
        // status and dismisses that transient UI. See showFrozenOverlay().
        scheduleSelectionStart { [weak self] in
            self?.showFrozenOverlay()
        }
    }

    private func scheduleSelectionStart(_ action: @escaping () -> Void) {
        pendingSelectionWorkItem?.cancel()
        let workItem = DispatchWorkItem(block: action)
        pendingSelectionWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.016, execute: workItem)
    }

    func captureFullscreen() {
        guard ensureScreenRecordingAccess() else { return }
        rememberSourceApplication()
        // Capture the display the user is currently looking at (the one
        // containing the mouse cursor), not unconditionally the primary.
        // For keyboard-shortcut invocations this matches where attention is;
        // for menu-bar clicks the mouse is on the screen whose menu bar was
        // clicked. Fall back to `NSScreen.main` then the primary CGDisplay
        // so we never end up with no target at all.
        let mouseLocation = NSEvent.mouseLocation
        let targetScreen = NSScreen.screens.first { $0.frame.contains(mouseLocation) }
            ?? NSScreen.main
        let displayID = targetScreen?.displayID ?? CGMainDisplayID()
        settings.lastCaptureSelection = .fullscreen(screenID: displayID)

        // Use ScreenCaptureKit directly on macOS 15+ — legacy CGDisplayCreateImage
        // is obsoleted on macOS 15/26/27 and can return a blank black frame.
        Task {
            do {
                let result = try await self.withQuickAccessHidden {
                    try await ScreenCaptureManager.captureFullscreen(
                        displayID: displayID,
                        showsCursor: self.settings.screenshotShowsCursor
                    )
                }
                handleCaptureResult(result)
            } catch {
                showToast(
                    String(localized: "Screen Recording permission required"),
                    icon: "lock.fill",
                    iconColor: .systemYellow
                )
            }
        }
    }

    func captureScrolling() {
        guard !isCaptureSelectionActive else { return }
        guard ensureScreenRecordingAccess() else { return }
        isSelectionFlowStarting = true
        pendingAction = .default
        rememberSourceApplication()
        // Freeze first (preserves open dropdowns), then select area on the
        // frozen backdrop. After selection, dismiss the freeze layer and run
        // the live scrolling capture on the real desktop.
        scheduleSelectionStart { [weak self] in
            self?.showFrozenOverlay { rect, screen in
                self?.startScrollingCapture(rect: rect, screen: screen)
            }
        }
    }

    /// Self-timer area capture: pick area, show countdown HUD, then capture.
    /// Uses `settings.selfTimerDurationSeconds` as the delay.
    func captureAreaWithSelfTimer() {
        guard !isCaptureSelectionActive else { return }
        guard ensureScreenRecordingAccess() else { return }
        isSelectionFlowStarting = true
        pendingAction = .default
        rememberSourceApplication()
        let seconds = settings.selfTimerDurationSeconds
        // Freeze first (preserves open dropdowns), then select area on the
        // frozen backdrop. After selection, dismiss the freeze layer and run
        // the self-timer countdown + live capture.
        scheduleSelectionStart { [weak self] in
            self?.showFrozenOverlay { rect, screen in
                self?.runSelfTimerThenCapture(rect: rect, screen: screen, seconds: seconds)
            }
        }
    }

    /// Immediately captures the topmost window directly beneath the current mouse cursor,
    /// without displaying an interactive selection overlay.
    func captureWindowUnderCursor() {
        guard !isCaptureSelectionActive else { return }
        guard ensureScreenRecordingAccess() else { return }
        pendingAction = .default
        pendingSourceApplication = nil
        let mouseLocation = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) })
            ?? NSScreen.main else {
            return
        }

        let displayBounds = CGDisplayBounds(screen.displayID)
        let localX = mouseLocation.x - screen.frame.origin.x
        let localY = mouseLocation.y - screen.frame.origin.y
        let cgPoint = CGPoint(
            x: displayBounds.origin.x + localX,
            y: displayBounds.origin.y + displayBounds.height - localY
        )

        Task {
            do {
                let overlayIDs = Set(overlayWindows.map { CGWindowID($0.windowNumber) })
                let quickAccessIDs = quickAccessStack.windowIDs
                let windows = try await ContentEnumerator.windows()
                    .filter { !overlayIDs.contains($0.id) && !quickAccessIDs.contains($0.id) }

                guard let target = windows.first(where: { $0.frame.contains(cgPoint) }) else {
                    showToast(
                        String(localized: "No window under cursor"),
                        icon: "macwindow",
                        iconColor: .systemYellow
                    )
                    return
                }
                performWindowCapture(windowID: target.id)
            } catch {
                showToast(
                    String(localized: "Window capture failed"),
                    icon: "exclamationmark.triangle",
                    iconColor: .systemRed
                )
            }
        }
    }

    func captureWindow() {
        guard !isCaptureSelectionActive else { return }
        guard ensureScreenRecordingAccess() else { return }
        isSelectionFlowStarting = true
        pendingSourceApplication = nil
        // Enumerate windows first (async, no focus change), then freeze the
        // screen and show the window-selection overlay on the frozen backdrop.
        // Freezing happens AFTER enumeration but BEFORE the overlay takes key
        // status, so any open dropdown/popover is baked into the frozen frame
        // and won't disappear when our overlay becomes key.
        Task {
            do {
                // Exclude capture chrome (not all kaelShot windows like Settings)
                // so Quick Access cards cannot be selected as screenshot content.
                let overlayIDs = Set(overlayWindows.map { CGWindowID($0.windowNumber) })
                let quickAccessIDs = quickAccessStack.windowIDs
                let windows = try await ContentEnumerator.windows()
                    .filter { !overlayIDs.contains($0.id) && !quickAccessIDs.contains($0.id) }

                guard !windows.isEmpty else {
                    isSelectionFlowStarting = false
                    Self.logger.info("No windows found to capture")
                    showToast(
                        String(localized: "No windows found to capture"),
                        icon: "macwindow",
                        iconColor: .systemYellow
                    )
                    return
                }

                showFrozenOverlay(mode: .windowSelection(windows))
            } catch {
                isSelectionFlowStarting = false
                Self.logger.error("Window enumeration failed: \(error.localizedDescription, privacy: .public)")
                showToast(
                    String(localized: "Window capture failed"),
                    icon: "exclamationmark.triangle",
                    iconColor: .systemRed
                )
            }
        }
    }

    /// Replay the last area or fullscreen capture without showing the
    /// selection overlay. Bound to the user-assignable "Capture Previous
    /// Area" global shortcut. Silent no-op when nothing has been captured
    /// yet, or when the saved display is no longer connected.
    ///
    /// `pendingAction` is reset to `.default` on every branch so a previous
    /// `Capture Area & Annotate` (or any other mode-specific entry point)
    /// that left `pendingAction` non-default can't leak into the replay.
    /// Set by automation commands that capture with no on-screen step. A capture
    /// that completes before it expires posts a notification; a failed or
    /// skipped capture just lets it lapse.
    private var automatedCaptureDeadline: Date?

    func markNextCaptureAsAutomated() {
        automatedCaptureDeadline = Date().addingTimeInterval(10)
    }

    func replayLastCapture() {
        guard let selection = settings.lastCaptureSelection else { return }
        guard ensureScreenRecordingAccess() else { return }
        switch selection {
        case let .area(x, y, width, height, screenID):
            guard let screen = NSScreen.screens.first(where: { $0.displayID == screenID }) else {
                return
            }
            let rect = CGRect(x: x, y: y, width: width, height: height)
            pendingAction = .default
            performAreaCapture(rect: rect, screen: screen)
        case let .fullscreen(screenID):
            pendingAction = .default
            Task {
                do {
                    let result = try await self.withQuickAccessHidden {
                        try await ScreenCaptureManager.captureFullscreen(
                            displayID: screenID,
                            showsCursor: self.settings.screenshotShowsCursor
                        )
                    }
                    handleCaptureResult(result)
                } catch {
                    Self.logger.error("Fullscreen replay failed: \(error.localizedDescription, privacy: .public)")
                    showToast(
                        String(localized: "Screen Recording permission required"),
                        icon: "lock.fill",
                        iconColor: .systemYellow
                    )
                }
            }
        }
    }

    private func showOverlay(
        mode: CaptureOverlayMode = .area,
        isScrollingCapture: Bool = false,
        selfTimerSeconds: Int? = nil,
        isAllInOne: Bool = false,
        areaSelected: ((CGRect, NSScreen) -> Void)? = nil
    ) {
        dismissOverlay()
        dismissAllInOneToolbar()
        for screen in NSScreen.screens {
            let overlay = CaptureOverlayWindow(
                screen: screen,
                settings: settings,
                handlesGlobalKeyEvents: overlayWindows.isEmpty
            )
            overlay.onAreaSelected = { [weak self] rect, screen in
                self?.dismissOverlay()
                if let areaSelected {
                    self?.settings.lastCaptureSelection = .area(rect: rect, screenID: screen.displayID)
                    areaSelected(rect, screen)
                } else if isAllInOne {
                    self?.settings.lastCaptureSelection = .area(rect: rect, screenID: screen.displayID)
                    self?.showAllInOneToolbar(selectionRect: rect, screen: screen)
                } else if isScrollingCapture {
                    self?.startScrollingCapture(rect: rect, screen: screen)
                } else if let seconds = selfTimerSeconds {
                    self?.runSelfTimerThenCapture(rect: rect, screen: screen, seconds: seconds)
                } else {
                    self?.settings.lastCaptureSelection = .area(rect: rect, screenID: screen.displayID)
                    self?.performAreaCapture(rect: rect, screen: screen)
                }
            }
            overlay.onWindowSelected = { [weak self] windowID in
                self?.dismissOverlay()
                // Window captures are intentionally not persisted for replay;
                // see `StoredCaptureSelection` docs for the rationale.
                self?.performWindowCapture(windowID: windowID)
            }
            overlay.onWindowsSelected = { [weak self] windowIDs in
                self?.dismissOverlay()
                self?.performMultiWindowCapture(windowIDs: windowIDs)
            }
            overlay.onCancelled = { [weak self] in
                self?.pendingSourceApplication = nil
                self?.dismissOverlay()
            }
            overlay.activate(mode: mode)
            overlayWindows.append(overlay)
        }

        if isAllInOne {
            attachWindowSnapCandidates(to: overlayWindows)
        }
    }

    private func showFrozenAllInOneOverlay() {
        dismissOverlay(notifyingCaptureEnd: false)
        isSelectionFlowStarting = true
        hideOwnWindowsIfConfigured()

        Task { @MainActor [weak self] in
            guard let self else { return }
            if !self.temporarilyHiddenOwnWindows.isEmpty {
                try? await Task.sleep(for: .milliseconds(45))
            }
            let frozenScreens = await self.captureFrozenScreensAsync()
            guard self.isSelectionFlowStarting else { return }
            self.isSelectionFlowStarting = false

            guard !frozenScreens.isEmpty else {
                self.showOverlay(mode: .area, isAllInOne: true)
                return
            }

            self.showFreezeWindows(frozenScreens)
            let frozenImagesByDisplayID = Dictionary(
                uniqueKeysWithValues: frozenScreens.map { ($0.0.displayID, $0.1) }
            )

            for (screen, _) in frozenScreens {
                let overlay = CaptureOverlayWindow(
                    screen: screen,
                    settings: self.settings,
                    handlesGlobalKeyEvents: self.overlayWindows.isEmpty
                )
                overlay.onAreaSelected = { [weak self] rect, screen in
                    guard let self else { return }
                    self.dismissSelectionOverlays()
                    self.settings.lastCaptureSelection = .area(rect: rect, screenID: screen.displayID)
                    self.showAllInOneToolbar(
                        selectionRect: rect,
                        screen: screen,
                        frozenImage: frozenImagesByDisplayID[screen.displayID]
                    )
                }
                overlay.onWindowSelected = { [weak self] windowID in
                    self?.dismissOverlay()
                    self?.performWindowCapture(windowID: windowID)
                }
                overlay.onWindowsSelected = { [weak self] windowIDs in
                    self?.dismissOverlay()
                    self?.performMultiWindowCapture(windowIDs: windowIDs)
                }
                overlay.onCancelled = { [weak self] in
                    self?.pendingSourceApplication = nil
                    self?.dismissOverlay()
                }
                overlay.activate(mode: .area)
                self.overlayWindows.append(overlay)
            }

            self.attachWindowSnapCandidates(to: self.overlayWindows)
        }
    }

    /// Give the All-in-One overlay a window list so hovering highlights a window
    /// and a click snaps the selection to it — no detour through Window mode.
    ///
    /// Enumeration starts only after the overlays are on screen: the freeze and
    /// the first frame stay instant, because `SCShareableContent` is a
    /// cross-process call that can take a few hundred milliseconds cold.
    private func attachWindowSnapCandidates(to overlays: [CaptureOverlayWindow]) {
        guard !overlays.isEmpty else { return }
        Task { [weak self] in
            guard let self else { return }
            // Our own capture chrome (freeze backdrops and overlays) covers the
            // display and `ContentEnumerator` keeps same-bundle windows, so it
            // must be filtered out or every hover would hit kaelShot itself.
            let excluded = Set(
                overlayWindows.map { CGWindowID($0.windowNumber) }
                    + freezeWindows.map { CGWindowID($0.windowNumber) }
            ).union(quickAccessStack.windowIDs)
            guard let windows = try? await ContentEnumerator.windows() else { return }
            let candidates = windows.filter { !excluded.contains($0.id) }
            guard !candidates.isEmpty else { return }
            for overlay in overlays {
                overlay.setWindowSnapCandidates(candidates)
            }
        }
    }

    private func showAllInOneToolbar(
        selectionRect: CGRect,
        screen: NSScreen,
        frozenImage: CGImage? = nil
    ) {
        dismissAllInOneToolbar()

        let visiblePresets = settings.capturePresetsEnabled ? settings.visiblePresets : [.freeform]
        let activePreset = settings.capturePresetsEnabled ? settings.capturePreset : .freeform
        let toolbar = CaptureAllInOneToolbarWindow(
            selectionRect: selectionRect,
            screen: screen,
            presets: visiblePresets,
            activePreset: activePreset,
            frozenImage: frozenImage,
            pinnedWorkflows: workflowCoordinator?.captureToolbarWorkflows ?? []
        )
        toolbar.onPresetChanged = { [weak self] preset in
            guard let self, self.settings.capturePresetsEnabled else { return }
            self.settings.capturePreset = preset
        }
        toolbar.onArea = { [weak self] _ in
            guard let self else { return }
            self.dismissAllInOneToolbar()
            self.dismissFreezeWindows()
            self.captureAllInOne()
        }
        toolbar.onFullscreen = { [weak self] in
            guard let self else { return }
            self.dismissAllInOneToolbar()
            self.dismissFreezeWindows()
            self.captureFullscreen()
        }
        toolbar.onWindow = { [weak self] in
            guard let self else { return }
            self.dismissAllInOneToolbar()
            self.dismissFreezeWindows()
            self.captureWindow()
        }
        toolbar.onScrolling = { [weak self] rect in
            guard let self else { return }
            self.dismissAllInOneToolbar()
            self.dismissFreezeWindows()
            self.settings.lastCaptureSelection = .area(rect: rect, screenID: screen.displayID)
            self.startScrollingCapture(rect: rect, screen: screen)
        }
        toolbar.onTimer = { [weak self] rect in
            guard let self else { return }
            self.dismissAllInOneToolbar()
            self.dismissFreezeWindows()
            self.settings.lastCaptureSelection = .area(rect: rect, screenID: screen.displayID)
            self.runSelfTimerThenCapture(
                rect: rect,
                screen: screen,
                seconds: self.settings.selfTimerDurationSeconds
            )
        }
        toolbar.onOCR = { [weak self] rect in
            guard let self else { return }
            if self.handleFrozenAllInOneAction(
                rect: rect,
                screen: screen,
                frozenImage: frozenImage,
                action: .ocr
            ) {
                return
            }
            self.dismissAllInOneToolbar()
            self.dismissFreezeWindows()
            self.settings.lastCaptureSelection = .area(rect: rect, screenID: screen.displayID)
            self.pendingAction = .ocr
            self.performAreaCapture(rect: rect, screen: screen)
        }
        toolbar.onOCRRendered = { [weak self] image, _ in
            guard let self else { return }
            self.dismissAllInOneToolbar()
            self.dismissFreezeWindows()
            self.ocrCoordinator?.startVisualOCR(image: image, anchorScreen: screen)
        }
        toolbar.onTranslate = { [weak self] rect in
            guard let self else { return }
            if self.handleFrozenAllInOneAction(
                rect: rect,
                screen: screen,
                frozenImage: frozenImage,
                action: .translate
            ) {
                return
            }
            self.dismissAllInOneToolbar()
            self.dismissFreezeWindows()
            self.settings.lastCaptureSelection = .area(rect: rect, screenID: screen.displayID)
            self.pendingAction = .translate
            self.performAreaCapture(rect: rect, screen: screen)
        }
        toolbar.onTranslateRendered = { [weak self] image, _ in
            guard let self else { return }
            self.dismissAllInOneToolbar()
            self.dismissFreezeWindows()
            self.translationCoordinator?.translate(image: image, anchorScreen: screen)
        }
        toolbar.onQRCode = { [weak self] rect in
            guard let self else { return }
            if self.handleFrozenAllInOneAction(
                rect: rect,
                screen: screen,
                frozenImage: frozenImage,
                action: .qrCode
            ) {
                return
            }
            self.dismissAllInOneToolbar()
            self.dismissFreezeWindows()
            self.settings.lastCaptureSelection = .area(rect: rect, screenID: screen.displayID)
            self.pendingAction = .qrCode
            self.performAreaCapture(rect: rect, screen: screen)
        }
        toolbar.onQRCodeRendered = { [weak self] image, _ in
            guard let self else { return }
            self.dismissAllInOneToolbar()
            self.dismissFreezeWindows()
            self.scanQRCode(in: image, screen: screen)
        }
        toolbar.onAIAssistant = { [weak self] rect in
            guard let self else { return }
            if self.handleFrozenAllInOneAction(
                rect: rect,
                screen: screen,
                frozenImage: frozenImage,
                action: .aiAssistant
            ) {
                return
            }
            self.dismissAllInOneToolbar()
            self.dismissFreezeWindows()
            self.settings.lastCaptureSelection = .area(rect: rect, screenID: screen.displayID)
            self.pendingAction = .aiAssistant
            self.performAreaCapture(rect: rect, screen: screen)
        }
        toolbar.onAIAssistantRendered = { [weak self] image, rect in
            guard let self else { return }
            self.dismissAllInOneToolbar()
            self.dismissFreezeWindows()
            self.settings.lastCaptureSelection = .area(rect: rect, screenID: screen.displayID)
            let sourceApp = self.pendingSourceApplication
            self.pendingSourceApplication = nil
            let entryID = UUID()
            let result = CaptureResult(
                image: image,
                mode: .area,
                captureRect: rect,
                appName: sourceApp?.name,
                appBundleIdentifier: sourceApp?.bundleIdentifier,
                displayID: screen.displayID
            )
            self.historyCoordinator?.saveCapture(result: result, entryID: entryID)
            self.aiCoordinator?.open(
                image: image,
                sourceAppName: sourceApp?.name,
                historyEntryID: entryID
            )
        }
        toolbar.onRunWorkflow = { [weak self] workflow, rect in
            guard let self else { return }
            if self.handleFrozenAllInOneAction(
                rect: rect,
                screen: screen,
                frozenImage: frozenImage,
                action: .workflow(workflow)
            ) {
                return
            }
            self.dismissAllInOneToolbar()
            self.dismissFreezeWindows()
            self.settings.lastCaptureSelection = .area(rect: rect, screenID: screen.displayID)
            self.pendingAction = .workflow(workflow)
            self.performAreaCapture(rect: rect, screen: screen)
        }
        toolbar.onRunWorkflowRendered = { [weak self] workflow, image, rect in
            guard let self else { return }
            self.dismissAllInOneToolbar()
            self.dismissFreezeWindows()
            self.settings.lastCaptureSelection = .area(rect: rect, screenID: screen.displayID)
            let sourceApp = self.pendingSourceApplication
            self.pendingSourceApplication = nil
            let entryID = UUID()
            let result = CaptureResult(
                image: image,
                mode: .area,
                captureRect: rect,
                appName: sourceApp?.name,
                appBundleIdentifier: sourceApp?.bundleIdentifier,
                displayID: screen.displayID
            )
            self.historyCoordinator?.saveCapture(result: result, entryID: entryID)
            self.workflowCoordinator?.run(
                workflow: workflow,
                image: image,
                sourceAppName: sourceApp?.name,
                capturedAt: result.timestamp,
                historyEntryID: entryID,
                screen: screen
            )
        }
        toolbar.onRecording = { [weak self] rect in
            guard let self else { return }
            self.dismissAllInOneToolbar()
            self.dismissFreezeWindows()
            self.settings.lastCaptureSelection = .area(rect: rect, screenID: screen.displayID)
            self.recordingCoordinator?.startRecordingFlow(withSelectedArea: rect, screen: screen)
        }
        toolbar.onColorPicker = { [weak self] in
            guard let self else { return }
            self.dismissAllInOneToolbar()
            self.dismissFreezeWindows()
            self.colorPickerCoordinator?.start()
        }
        toolbar.onAnnotate = { [weak self] rect in
            guard let self else { return }
            if self.handleFrozenAllInOneAction(
                rect: rect,
                screen: screen,
                frozenImage: frozenImage,
                action: .inlineAnnotate
            ) {
                return
            }
            self.dismissAllInOneToolbar()
            self.dismissFreezeWindows()
            self.settings.lastCaptureSelection = .area(rect: rect, screenID: screen.displayID)
            self.pendingAction = .inlineAnnotate
            self.performAreaCapture(rect: rect, screen: screen)
        }
        toolbar.onCopy = { [weak self] rect in
            guard let self else { return }
            if self.handleFrozenAllInOneAction(
                rect: rect,
                screen: screen,
                frozenImage: frozenImage,
                action: .clipboard
            ) {
                return
            }
            self.dismissAllInOneToolbar()
            self.dismissFreezeWindows()
            self.settings.lastCaptureSelection = .area(rect: rect, screenID: screen.displayID)
            self.pendingAction = .clipboard
            self.performAreaCapture(rect: rect, screen: screen)
        }
        toolbar.onCopyRendered = { [weak self] image, rect in
            guard let self else { return }
            self.dismissAllInOneToolbar()
            self.dismissFreezeWindows()
            self.settings.lastCaptureSelection = .area(rect: rect, screenID: screen.displayID)
            let sourceApp = self.pendingSourceApplication
            self.pendingSourceApplication = nil
            self.copyRenderedImage(image)
            self.saveRenderedAllInOneCaptureToHistory(
                image: image,
                rect: rect,
                screen: screen,
                sourceApp: sourceApp
            )
        }
        toolbar.onSave = { [weak self] rect in
            guard let self else { return }
            if self.handleFrozenAllInOneAction(
                rect: rect,
                screen: screen,
                frozenImage: frozenImage,
                action: .save
            ) {
                return
            }
            self.dismissAllInOneToolbar()
            self.dismissFreezeWindows()
            self.settings.lastCaptureSelection = .area(rect: rect, screenID: screen.displayID)
            self.pendingAction = .save
            self.performAreaCapture(rect: rect, screen: screen)
        }
        toolbar.onSaveRendered = { [weak self] image, rect in
            guard let self else { return }
            self.dismissAllInOneToolbar()
            self.dismissFreezeWindows()
            self.settings.lastCaptureSelection = .area(rect: rect, screenID: screen.displayID)
            let sourceApp = self.pendingSourceApplication
            self.pendingSourceApplication = nil
            self.saveRenderedImage(image, sourceAppName: sourceApp?.name)
            self.saveRenderedAllInOneCaptureToHistory(
                image: image,
                rect: rect,
                screen: screen,
                sourceApp: sourceApp
            )
        }
        toolbar.onPin = { [weak self] rect in
            guard let self else { return }
            if self.handleFrozenAllInOneAction(
                rect: rect,
                screen: screen,
                frozenImage: frozenImage,
                action: .pin
            ) {
                return
            }
            self.dismissAllInOneToolbar()
            self.dismissFreezeWindows()
            self.settings.lastCaptureSelection = .area(rect: rect, screenID: screen.displayID)
            self.pendingAction = .pin
            self.performAreaCapture(rect: rect, screen: screen)
        }
        toolbar.onPinRendered = { [weak self] image, rect in
            guard let self else { return }
            self.dismissAllInOneToolbar()
            self.dismissFreezeWindows()
            self.pinRenderedImage(
                image,
                anchor: self.globalRect(fromScreenLocalRect: rect, screen: screen),
                sourceAppName: self.pendingSourceApplication?.name
            )
            self.pendingSourceApplication = nil
        }
        toolbar.onCancel = { [weak self] in
            self?.pendingSourceApplication = nil
            self?.dismissAllInOneToolbar()
            self?.dismissFreezeWindows()
        }

        allInOneToolbarWindow = toolbar
        toolbar.show()
    }

#if DEBUG
    func showAllInOneToolbarForTesting(
        selectionRect: CGRect,
        screen: NSScreen,
        frozenImage: CGImage?
    ) {
        showAllInOneToolbar(selectionRect: selectionRect, screen: screen, frozenImage: frozenImage)
    }

    func dismissAllInOneForTesting() {
        dismissAllInOneToolbar()
        dismissFreezeWindows()
    }
#endif

    /// Show the Self-Timer HUD on the screen the user just selected an area
    /// on, then fire the capture once the countdown finishes. Esc / click on
    /// the HUD cancels the capture entirely (no fallback capture).
    private func runSelfTimerThenCapture(rect: CGRect, screen: NSScreen, seconds: Int) {
        // Tear down any stale HUD first (defensive — there shouldn't be one).
        selfTimerHUD?.dismiss()

        let hud = SelfTimerHUD()
        selfTimerHUD = hud
        hud.show(
            on: screen,
            selectionRect: rect,
            duration: seconds,
            playTickSound: settings.selfTimerPlayTickSound,
            savedPosition: settings.selfTimerHUDPosition,
            persistPosition: { [weak self] origin in
                self?.settings.selfTimerHUDPosition = origin
            },
            onComplete: { [weak self] in
                self?.selfTimerHUD = nil
                self?.performAreaCapture(rect: rect, screen: screen)
            },
            onCancel: { [weak self] in
                self?.selfTimerHUD = nil
                // Reset pendingAction; the user explicitly bailed.
                self?.pendingAction = .default
            }
        )
    }

    /// Two-window freeze architecture for preserving popups/dropdowns:
    ///
    /// 1. Bottom window: OPAQUE, shows frozen image, completely replaces the
    ///    live desktop. isOpaque=true means no compositing with what's behind
    ///    → no sub-pixel mismatch → no shaking. Pre-rendered before showing.
    ///
    /// 2. Top window: TRANSPARENT overlay for crosshair + selection + dark tint.
    ///
    /// `areaSelected` is invoked when the user confirms an area selection for
    /// flows that should use the live desktop after selection, such as
    /// scrolling capture or the self-timer.
    private func showFrozenOverlay(
        mode: CaptureOverlayMode = .area,
        areaSelected: ((CGRect, NSScreen) -> Void)? = nil
    ) {
        // Starting a replacement overlay is not the end of capture. In
        // particular, posting `kaelShotCaptureDidEnd` here would briefly resume a
        // parked discard alert before the next freeze parks it again.
        dismissOverlay(notifyingCaptureEnd: false)
        isSelectionFlowStarting = true
        hideOwnWindowsIfConfigured()

        Task { @MainActor [weak self] in
            guard let self else { return }
            if !self.temporarilyHiddenOwnWindows.isEmpty {
                try? await Task.sleep(for: .milliseconds(45))
            }
            let frozenScreens = await self.captureFrozenScreensAsync()
            // Freeze first so an open system alert remains visible in the image
            // being selected. Only then end its modal event loop, which releases
            // pointer events for the overlay without removing the alert from the
            // already-frozen desktop.
            NotificationCenter.default.post(name: .kaelShotCaptureDidFreezeDesktop, object: nil)
            guard self.isSelectionFlowStarting else { return }
            self.isSelectionFlowStarting = false

            guard !frozenScreens.isEmpty else {
                self.showOverlay(mode: mode, areaSelected: areaSelected)
                return
            }

            let selectableWindowsByID: [CGWindowID: WindowInfo]
            if case let .windowSelection(windows) = mode {
                selectableWindowsByID = Dictionary(uniqueKeysWithValues: windows.map { ($0.id, $0) })
            } else {
                selectableWindowsByID = [:]
            }

            self.showFreezeWindows(frozenScreens)

            // Step 2: Create transparent overlay windows (top layer) for selection
            for (screen, frozenImage) in frozenScreens {
                let overlay = CaptureOverlayWindow(
                    screen: screen,
                    settings: self.settings,
                    handlesGlobalKeyEvents: self.overlayWindows.isEmpty
                )
                overlay.onAreaSelected = { [weak self] rect, screen in
                    guard let self else { return }
                    self.dismissOverlay()
                    self.settings.lastCaptureSelection = .area(rect: rect, screenID: screen.displayID)
                    if let areaSelected {
                        areaSelected(rect, screen)
                    } else if let result = self.frozenAreaResult(rect: rect, screen: screen, frozenImage: frozenImage) {
                        self.handleCaptureResult(result)
                    }
                }
                overlay.onWindowSelected = { [weak self] windowID in
                    guard let self else { return }
                    self.dismissOverlay()
                    if let window = selectableWindowsByID[windowID],
                       Self.shouldUseFrozenWindowCapture(windowLayer: window.windowLayer),
                       let result = self.frozenWindowResult(
                           window: window,
                           screen: screen,
                           frozenImage: frozenImage
                       ) {
                        self.handleCaptureResult(result)
                    } else {
                        self.performWindowCapture(windowID: windowID)
                    }
                }
                overlay.onWindowsSelected = { [weak self] windowIDs in
                    self?.dismissOverlay()
                    self?.performMultiWindowCapture(windowIDs: windowIDs)
                }
                overlay.onCancelled = { [weak self] in
                    self?.pendingSourceApplication = nil
                    self?.dismissOverlay()
                }
                overlay.activate(mode: mode)
                self.overlayWindows.append(overlay)
            }
        }
    }

    nonisolated static func shouldUseFrozenWindowCapture(windowLayer: Int) -> Bool {
        windowLayer != 0
    }

    nonisolated static func frozenWindowCaptureRect(
        windowRect: CGRect,
        screenSize: CGSize,
        windowLayer: Int,
        appName: String,
        appBundleIdentifier: String?,
        captureWindowShadow: Bool
    ) -> CGRect {
        let hasIdentifiedApplication = !appName.isEmpty
            || !(appBundleIdentifier?.isEmpty ?? true)
        let includesNativeShadow = captureWindowShadow
            && hasIdentifiedApplication
            && windowLayer > 0
            && windowLayer < Int(CGWindowLevelForKey(.screenSaverWindow))
            && windowLayer != Int(CGWindowLevelForKey(.mainMenuWindow))
        guard includesNativeShadow else { return windowRect }

        let shorterSide = min(windowRect.width, windowRect.height)
        let padding = max(30, shorterSide * 0.04) + 20
        let screenBounds = CGRect(origin: .zero, size: screenSize)
        let paddedRect = windowRect
            .insetBy(dx: -padding, dy: -padding)
            .intersection(screenBounds)
        return paddedRect.isNull || paddedRect.isEmpty ? windowRect : paddedRect
    }

    /// Captures freeze frames for all displays using ScreenCaptureKit on macOS 15+.
    /// Never falls back to the obsoleted `CGDisplayCreateImage` API (which triggers
    /// duplicate TCC prompts and returns solid dark `#2D2D31` frames when denied).
    /// Rejects any blank/black/solid-dark frame so an opaque freeze window can
    /// never turn the user's screen black.
    private func captureFrozenScreensAsync() async -> [(NSScreen, CGImage)] {
        guard (screenRecordingAccessProvider?() ?? PermissionManager.hasScreenRecordingAccess()) else {
            return []
        }

        let excludedIDs = quickAccessStack.windowIDs
        let screens = NSScreen.screens

        guard let capturedByDisplay = try? await ScreenCaptureManager.captureAllDisplays(
            excludingWindowIDs: excludedIDs,
            showsCursor: false
        ) else {
            return []
        }

        return screens.compactMap { screen in
            guard let image = capturedByDisplay[screen.displayID],
                  !ScreenCaptureManager.isVisuallyBlankOrBlack(image) else {
                return nil
            }
            return (screen, image)
        }
    }

    /// Quick Access previews show the preceding capture and must be absent
    /// from any new screenshot. Hide only visible cards for the sampling
    /// interval, then restore them immediately.
    func withQuickAccessHidden<T>(_ operation: () throws -> T) rethrows -> T {
        try quickAccessStack.withVisibleHidden(operation)
    }

    func withQuickAccessHidden<T>(_ operation: @MainActor () async throws -> T) async rethrows -> T {
        try await quickAccessStack.withVisibleHidden(operation)
    }

    private func showFreezeWindows(_ frozenScreens: [(NSScreen, CGImage)]) {
        for (screen, frozenImage) in frozenScreens {
            guard !ScreenCaptureManager.isVisuallyBlankOrBlack(frozenImage) else { continue }
            let freezeWin = NSWindow(
                contentRect: screen.frame,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            freezeWin.setFrame(screen.frame, display: false)
            freezeWin.level = .screenSaver - 1
            freezeWin.isOpaque = true
            freezeWin.backgroundColor = .clear
            freezeWin.hasShadow = false
            freezeWin.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            freezeWin.hidesOnDeactivate = false

            let backdropView = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
            backdropView.wantsLayer = true
            if let layer = backdropView.layer {
                layer.contents = frozenImage
                layer.contentsGravity = .resize
                layer.contentsScale = screen.backingScaleFactor
            }
            freezeWin.contentView = backdropView
            freezeWin.orderFrontRegardless()
            freezeWindows.append(freezeWin)
        }
    }

    private func performWindowCapture(windowID: CGWindowID) {
        Task {
            do {
                // Always capture without system shadow — we generate our own
                // uniform padding + frosted glass backdrop when the setting is on.
                let (result, desktopBg) = try await self.withQuickAccessHidden {
                    let result = try await ScreenCaptureManager.captureWindow(
                        windowID: windowID,
                        includeShadow: false,
                        showsCursor: self.settings.screenshotShowsCursor
                    )
                    var desktopBg: CGImage?
                    if self.settings.captureWindowShadow {
                        // Capture the real desktop behind the window (excluding the
                        // window itself) for the frosted glass background.
                        // Padding = 4% of the shorter side, plus room for shadow blur.
                        let shorter = min(CGFloat(result.image.width), CGFloat(result.image.height))
                        let padding = max(30, shorter * 0.04) + 20
                        desktopBg = try await ScreenCaptureManager.captureDesktopBehindWindow(
                            windowID: windowID,
                            padding: padding
                        )
                    }
                    return (result, desktopBg)
                }
                if let desktopBg,
                   let composited = CaptureImageCompositor.compositeWindowWithFrostedGlass(
                       windowImage: result.image,
                       desktopBackground: desktopBg
                   ) {
                    let enhanced = CaptureResult(
                        image: composited,
                        mode: result.mode,
                        captureRect: result.captureRect,
                        windowName: result.windowName,
                        appName: result.appName,
                        appBundleIdentifier: result.appBundleIdentifier,
                        timestamp: result.timestamp,
                        displayID: result.displayID
                    )
                    handleCaptureResult(enhanced)
                    return
                }
                handleCaptureResult(result)
            } catch {
                Self.logger.error("Window capture failed: \(error.localizedDescription, privacy: .public)")
                showToast(
                    String(localized: "Window capture failed"),
                    icon: "exclamationmark.triangle",
                    iconColor: .systemRed
                )
            }
        }
    }

    /// Capture multiple windows and composite them at their screen positions.
    /// Skips the single-window frosted-glass treatment — it doesn't apply to a scene.
    private func performMultiWindowCapture(windowIDs: [CGWindowID]) {
        Task {
            do {
                let result = try await ScreenCaptureManager.captureWindows(
                    windowIDs: windowIDs,
                    showsCursor: settings.screenshotShowsCursor
                )
                handleCaptureResult(result)
            } catch {
                Self.logger.error("Multi-window capture failed: \(error.localizedDescription, privacy: .public)")
                showToast(
                    String(localized: "Window capture failed"),
                    icon: "exclamationmark.triangle",
                    iconColor: .systemRed
                )
            }
        }
    }

    private func hideOwnWindowsIfConfigured() {
        guard settings.hideOwnWindowsOnCapture, temporarilyHiddenOwnWindows.isEmpty else { return }
        let candidates = NSApp.windows.filter { window in
            window.isVisible
                && !(window is NSPanel)
                && window.level == .normal
                && !window.isMiniaturized
        }
        guard !candidates.isEmpty else { return }
        temporarilyHiddenOwnWindows = candidates
        for window in candidates {
            window.orderOut(nil)
        }
    }

    private func restoreTemporarilyHiddenOwnWindows() {
        guard !temporarilyHiddenOwnWindows.isEmpty else { return }
        let toRestore = temporarilyHiddenOwnWindows
        temporarilyHiddenOwnWindows.removeAll()
        for window in toRestore {
            window.orderFront(nil)
        }
    }

    private func dismissOverlay(notifyingCaptureEnd: Bool = true) {
        pendingSelectionWorkItem?.cancel()
        pendingSelectionWorkItem = nil
        isSelectionFlowStarting = false
        dismissSelectionOverlays()
        dismissFreezeWindows()
        if notifyingCaptureEnd {
            if allInOneToolbarWindow == nil {
                restoreTemporarilyHiddenOwnWindows()
            }
            NotificationCenter.default.post(name: .kaelShotCaptureDidEnd, object: nil)
        }
    }

    private func dismissSelectionOverlays() {
        for window in overlayWindows {
            window.deactivate()
        }
        overlayWindows.removeAll()
    }

    private func dismissFreezeWindows() {
        // Fading a display-sized window blends through black instead of the
        // windows behind it; the frozen frame matches the live screen, so cut.
        freezeWindows.forEach { $0.orderOut(nil) }
        freezeWindows.removeAll()
    }

    private func dismissAllInOneToolbar() {
        allInOneToolbarWindow?.close()
        allInOneToolbarWindow = nil
        restoreTemporarilyHiddenOwnWindows()
    }

    // MARK: - Scrolling Capture

    /// Saved capture rect (ScreenCaptureKit coordinates) for deferred start.
    private var scrollCaptureRect: CGRect = .zero
    private var scrollCaptureDisplayID: CGDirectDisplayID = 0

    private func startScrollingCapture(rect: CGRect, screen: NSScreen) {
        let screenFrame = screen.frame
        let clampedSelection = ScrollCaptureGeometry.clampedScreenLocalSelection(
            selectionRect: rect,
            screenFrame: screenFrame,
            visibleFrame: screen.visibleFrame
        )
        guard !clampedSelection.isNull,
              clampedSelection.width >= 2,
              clampedSelection.height >= 2 else {
            return
        }

        scrollCaptureRect = ScrollCaptureGeometry.topLeftCaptureRect(
            screenLocalSelection: clampedSelection,
            screenHeight: screenFrame.height
        )
        scrollCaptureDisplayID = screen.displayID

        // Show persistent overlay: selection border + controls + preview
        let overlay = ScrollCaptureOverlay()
        self.scrollCaptureOverlay = overlay

        overlay.onStart = { [weak self] mode in
            self?.beginScrollingCaptureLoop(mode: mode)
        }

        overlay.onToggleAutoScroll = { [weak self] mode in
            self?.toggleScrollingCaptureMode(mode)
        }

        overlay.onDone = { [weak self] in
            self?.finishScrollingCapture()
        }

        overlay.onCancel = { [weak self] in
            self?.cancelScrollingCapture()
        }

        overlay.show(selectionRect: clampedSelection, screen: screen)
        // Start capturing immediately — no extra "Start" click required.
        beginScrollingCaptureLoop(mode: .manual)
    }

    private func toggleScrollingCaptureMode(_ mode: ScrollMode) {
        guard let controller = scrollCaptureController else {
            beginScrollingCaptureLoop(mode: mode)
            return
        }

        if mode == .auto {
            if !AXIsProcessTrusted() {
                let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
                _ = AXIsProcessTrustedWithOptions(options)
                scrollCaptureOverlay?.setScrollMode(.manual)
                showToast(
                    String(localized: "Allow Accessibility for Auto-Scroll (using Manual mode)"),
                    icon: "lock.fill",
                    iconColor: .systemYellow
                )
                return
            }

            let displayBounds = CGDisplayBounds(scrollCaptureDisplayID)
            let scrollPoint = CGPoint(
                x: displayBounds.origin.x + scrollCaptureRect.midX,
                y: displayBounds.origin.y + scrollCaptureRect.midY
            )
            let globalCaptureRect = CGRect(
                x: displayBounds.origin.x + scrollCaptureRect.origin.x,
                y: displayBounds.origin.y + scrollCaptureRect.origin.y,
                width: scrollCaptureRect.width,
                height: scrollCaptureRect.height
            )
            if let currentLoc = CGEvent(source: nil)?.location,
               !globalCaptureRect.contains(currentLoc) {
                CGWarpMouseCursorPosition(scrollPoint)
            }
        }

        controller.setMode(mode)
        scrollCaptureOverlay?.setScrollMode(mode)
    }

    /// Called when user clicks Start — begins the capture loop.
    private func beginScrollingCaptureLoop(mode: ScrollMode) {
        let captureRect = scrollCaptureRect
        let displayID = scrollCaptureDisplayID
        let displayBounds = CGDisplayBounds(displayID)
        let scrollPoint = CGPoint(
            x: displayBounds.origin.x + captureRect.midX,
            y: displayBounds.origin.y + captureRect.midY
        )

        var effectiveMode = mode
        if mode == .auto && !AXIsProcessTrusted() {
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
            effectiveMode = .manual
            scrollCaptureOverlay?.setScrollMode(.manual)
            showToast(
                String(localized: "Allow Accessibility for Auto-Scroll (using Manual mode)"),
                icon: "lock.fill",
                iconColor: .systemYellow
            )
        }

        if effectiveMode == .auto {
            // Ensure the mouse pointer sits over the scrolling viewport so
            // synthetic CGEvent wheel events route to the selected pane.
            let globalCaptureRect = CGRect(
                x: displayBounds.origin.x + captureRect.origin.x,
                y: displayBounds.origin.y + captureRect.origin.y,
                width: captureRect.width,
                height: captureRect.height
            )
            if let currentLoc = CGEvent(source: nil)?.location,
               !globalCaptureRect.contains(currentLoc) {
                CGWarpMouseCursorPosition(scrollPoint)
            }
        }

        let config = ScrollCaptureConfig(
            captureRect: captureRect,
            displayID: displayID,
            mode: effectiveMode,
            screenScrollPoint: scrollPoint
        )
        let controller = ScrollCaptureController(config: config)
        self.scrollCaptureController = controller

        scrollCaptureOverlay?.setCapturing(true)

        controller.start(
            onProgress: { [weak self] progress in
                Task { @MainActor in
                    self?.scrollCaptureOverlay?.updatePreview(
                        image: progress.previewImage,
                        height: progress.currentHeight,
                        frameCount: progress.frameCount,
                        isIncomplete: progress.isIncomplete
                    )
                }
            },
            onComplete: { [weak self] image in
                Task { @MainActor in
                    self?.scrollCaptureOverlay?.close()
                    self?.scrollCaptureOverlay = nil
                    self?.scrollCaptureController = nil

                    if let image {
                        let result = CaptureResult(
                            image: image,
                            mode: .scrolling,
                            captureRect: captureRect,
                            displayID: displayID
                        )
                        self?.pendingAction = .default
                        self?.handleCaptureResult(result)
                    }
                }
            }
        )
    }

    private func finishScrollingCapture() {
        scrollCaptureController?.stop()
    }

    private func cancelScrollingCapture() {
        scrollCaptureController?.cancel()
        scrollCaptureOverlay?.close()
        scrollCaptureOverlay = nil
        scrollCaptureController = nil
    }

    private func performAreaCapture(rect: CGRect, screen: NSScreen) {
        Task {
            do {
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
                let result = try await self.withQuickAccessHidden {
                    try await ScreenCaptureManager.captureArea(
                        rect: screenRect,
                        displayID: displayID,
                        showsCursor: self.settings.screenshotShowsCursor
                    )
                }
                handleCaptureResult(result)
            } catch {
                showToast(
                    String(localized: "Screen Recording permission required"),
                    icon: "lock.fill",
                    iconColor: .systemYellow,
                    screen: screen
                )
            }
        }
    }

    private func quickAccessAnimationSourceFrame(for result: CaptureResult) -> NSRect? {
        guard let screen = screenFor(result: result) else { return nil }

        switch result.mode {
        case .area, .scrolling:
            // Area and scrolling captures store a display-local, top-left
            // capture rect. Convert it back to AppKit's global bottom-left
            // coordinate space for the window animation.
            let localRect = CaptureDisplayGeometry.screenLocalRect(
                fromTopLeftCaptureRect: result.captureRect,
                screenHeight: screen.frame.height
            )
            guard localRect.width > 0, localRect.height > 0 else { return nil }
            return globalRect(fromScreenLocalRect: localRect, screen: screen)

        case .fullscreen:
            // Fullscreen results carry a global display frame. The AppKit
            // screen frame is already the exact animation source rectangle.
            return screen.frame

        case .window:
            // Window and multi-window results carry global ScreenCaptureKit
            // coordinates. First make them local to the originating display;
            // treating them as local (as area captures are) double-applies
            // the display origin on secondary monitors.
            let displayBounds = CGDisplayBounds(screen.displayID)
            let localTopLeftRect = CaptureDisplayGeometry.displayLocalRect(
                fromGlobalTopLeftRect: result.captureRect,
                displayBounds: displayBounds
            )
            guard !localTopLeftRect.isNull, !localTopLeftRect.isEmpty else { return nil }
            let localRect = CaptureDisplayGeometry.screenLocalRect(
                fromTopLeftCaptureRect: localTopLeftRect,
                screenHeight: displayBounds.height
            )
            return globalRect(fromScreenLocalRect: localRect, screen: screen)
        }
    }

    private func handleFrozenAllInOneAction(
        rect: CGRect,
        screen: NSScreen,
        frozenImage: CGImage?,
        action: PostCaptureAction
    ) -> Bool {
        guard let frozenImage,
              let result = frozenAreaResult(rect: rect, screen: screen, frozenImage: frozenImage) else {
            return false
        }

        dismissAllInOneToolbar()
        settings.lastCaptureSelection = .area(rect: rect, screenID: screen.displayID)
        pendingAction = action
        handleCaptureResult(result)
        dismissFreezeWindows()
        return true
    }

    private func frozenAreaResult(
        rect: CGRect,
        screen: NSScreen,
        frozenImage: CGImage
    ) -> CaptureResult? {
        let cropRect = CaptureDisplayGeometry.frozenImageCropRect(
            screenLocalRect: rect,
            screenSize: screen.frame.size,
            imageSize: CGSize(width: frozenImage.width, height: frozenImage.height)
        )
        guard !cropRect.isEmpty,
              let cropped = frozenImage.cropping(to: cropRect) else {
            return nil
        }

        let captureRect = CGRect(
            x: rect.origin.x,
            y: screen.frame.height - rect.origin.y - rect.height,
            width: rect.width,
            height: rect.height
        )
        let image = cursorCompositedIfNeeded(
            on: cropped,
            selectionRect: rect,
            screen: screen
        ) ?? cropped

        return CaptureResult(
            image: image,
            mode: .area,
            captureRect: captureRect,
            displayID: screen.displayID
        )
    }

    private func frozenWindowResult(
        window: WindowInfo,
        screen: NSScreen,
        frozenImage: CGImage
    ) -> CaptureResult? {
        let displayBounds = CGDisplayBounds(screen.displayID)
        let displayLocalRect = CaptureDisplayGeometry.displayLocalRect(
            fromGlobalTopLeftRect: window.frame,
            displayBounds: displayBounds
        )
        guard !displayLocalRect.isNull, !displayLocalRect.isEmpty else {
            return nil
        }

        let screenLocalRect = CaptureDisplayGeometry.screenLocalRect(
            fromTopLeftCaptureRect: displayLocalRect,
            screenHeight: displayBounds.height
        )
        let captureRect = Self.frozenWindowCaptureRect(
            windowRect: screenLocalRect,
            screenSize: displayBounds.size,
            windowLayer: window.windowLayer,
            appName: window.appName,
            appBundleIdentifier: window.appBundleIdentifier,
            captureWindowShadow: settings.captureWindowShadow
        )
        guard let frozenResult = frozenAreaResult(
            rect: captureRect,
            screen: screen,
            frozenImage: frozenImage
        ) else {
            return nil
        }

        return CaptureResult(
            image: frozenResult.image,
            mode: .window,
            captureRect: window.frame,
            windowName: window.title,
            appName: window.appName.isEmpty ? nil : window.appName,
            appBundleIdentifier: window.appBundleIdentifier,
            displayID: screen.displayID
        )
    }

    private func cursorCompositedIfNeeded(
        on image: CGImage,
        selectionRect: CGRect,
        screen: NSScreen
    ) -> CGImage? {
        guard settings.screenshotShowsCursor else { return image }

        let mouseLocation = NSEvent.mouseLocation
        guard screen.frame.contains(mouseLocation) else { return image }

        let screenLocalMouse = CGPoint(
            x: mouseLocation.x - screen.frame.minX,
            y: mouseLocation.y - screen.frame.minY
        )
        guard selectionRect.contains(screenLocalMouse) else { return image }

        return CaptureImageCompositor.compositeCursor(
            on: image,
            cursorLocation: screenLocalMouse,
            selectionRect: selectionRect
        )
    }

    private func handleCaptureResult(_ capturedResult: CaptureResult) {
        if let deadline = automatedCaptureDeadline, Date() < deadline {
            Self.postNotification(
                title: String(localized: "Screenshot taken by another app"),
                body: String(localized: "Another app used Kael Shot to capture your screen.")
            )
        }
        automatedCaptureDeadline = nil

        let result = captureResultWithPendingSource(capturedResult)
        let action = pendingAction
        pendingAction = .default
        let outputResult = beautifiedResultIfNeeded(timestampedResultIfNeeded(result), action: action)
        lastCaptureResult = result

        if settings.playShutterSound, action.playsShutterSound {
            Self.shutterSound?.stop()
            Self.shutterSound?.play()
        }

        // Pre-generate the history entry ID so we can wire the cloud URL callback
        // before the async save completes.
        let entryID = UUID()

        switch action {
        case .clipboard:
            copyScreenshotToClipboard(outputResult, entryID: entryID)
        case .annotate:
            // Open the editor on the same screen the capture came from.
            openAnnotationEditor(outputResult, anchorScreen: screenFor(result: result))
        case .inlineAnnotate:
            openInlineAnnotationEditor(outputResult, anchorScreen: screenFor(result: result))
        case .ocr:
            ocrCoordinator?.startVisualOCR(image: result.image, anchorScreen: screenFor(result: result))
        case .translate:
            translationCoordinator?.translate(image: result.image, anchorScreen: screenFor(result: result))
        case .qrCode:
            scanQRCode(in: result.image, screen: screenFor(result: result))
        case .aiAssistant:
            aiCoordinator?.open(
                image: result.image,
                sourceAppName: result.appName,
                historyEntryID: entryID
            )
        case .workflow(let workflow):
            workflowCoordinator?.run(
                workflow: workflow,
                image: outputResult.image,
                sourceAppName: outputResult.appName,
                sourceWindowTitle: outputResult.windowName,
                capturedAt: outputResult.timestamp,
                historyEntryID: entryID,
                screen: screenFor(result: result)
            )
        case .pin:
            pinToScreen(outputResult, anchor: anchorRect(for: result))
        case .save:
            saveImageToFile(outputResult)
        case .share:
            // Skip Quick Access, save to history, then upload in background.
            logDiagnostic("Cloud Share capture completed mode=\(outputResult.mode) displayID=\(outputResult.displayID)")
            historyCoordinator?.saveCapture(result: outputResult, entryID: entryID)
            if let coord = shareCoordinator {
                Task { await self.performShareAfterCapture(result: outputResult, entryID: entryID, coord: coord) }
            } else {
                logDiagnostic("Cloud Share capture completed but coordinator is nil")
                Self.postNotification(
                    title: String(localized: "Cloud share failed"),
                    body: String(localized: "Cloud Share is not configured.")
                )
            }
            return  // history already saved above; skip the call below
        case .default:
            let shouldAutoUpload = settings.cloudShareAutoUploadEnabled && shareCoordinator != nil
            let savedFileURL = applyDefaultPostCaptureActions(outputResult, entryID: entryID)
            var didAutoCopy = settings.screenshotAutoCopy
            if result.mode == .scrolling, !didAutoCopy {
                didAutoCopy = copyScreenshotToClipboard(
                    outputResult,
                    entryID: entryID,
                    preferredFileURL: savedFileURL
                )
            }
            if result.mode == .scrolling, didAutoCopy {
                showToast(
                    String(localized: "Copied to clipboard"),
                    icon: "checkmark.circle.fill",
                    iconColor: .systemGreen,
                    screen: screenFor(result: result)
                )
            }
            if settings.screenshotShowPreview {
                showQuickAccess(
                    for: outputResult,
                    entryID: entryID,
                    autoUpload: shouldAutoUpload,
                    wasAutoCopied: didAutoCopy,
                    preferredFileURL: savedFileURL,
                    animationSourceFrame: quickAccessAnimationSourceFrame(for: outputResult)
                )
            } else if shouldAutoUpload, let coord = shareCoordinator {
                Task {
                    await self.performShareAfterCapture(
                        result: outputResult,
                        entryID: entryID,
                        coord: coord
                    )
                }
            }
        }

        if action.savesOriginalCaptureToHistory {
            historyCoordinator?.saveCapture(result: action == .ocr ? result : outputResult, entryID: entryID)
        }

        if [.default, .clipboard, .save].contains(action) {
            pluginCoordinator?.runAutoPluginsIfNeeded(for: outputResult)
            workflowCoordinator?.runAutoWorkflowsIfNeeded(for: outputResult, historyEntryID: entryID)
        }
    }

    private func scanQRCode(in image: CGImage, screen: NSScreen?) {
        Task { @MainActor [weak self] in
            let barcodes = await BarcodeDetector.detect(in: image)
            guard let self else { return }
            guard !barcodes.isEmpty else {
                self.showToast(
                    String(localized: "No QR code or barcode detected"),
                    icon: "qrcode.viewfinder",
                    iconColor: .systemOrange
                )
                return
            }
            let combined = barcodes.map(\.payload).joined(separator: "\n")
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(combined, forType: .string)

            let window = self.qrCodeResultWindow ?? QRCodeResultWindow()
            self.qrCodeResultWindow = window
            window.show(barcodes: barcodes, on: screen)
        }
    }

    /// The real camera-shutter sound macOS itself plays for Cmd+Shift+3/4.
    /// Loaded from the built-in CoreAudio system sounds bundle. If the file
    /// ever moves or is renamed in a future macOS release we fall back to a
    /// subtler "Pop" alert sound (which is at least not the "Tink" error
    /// ding we used to use).
    private static let shutterSound: NSSound? = {
        let shutterPath = "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif"
        if FileManager.default.fileExists(atPath: shutterPath),
           let sound = NSSound(contentsOf: URL(fileURLWithPath: shutterPath), byReference: true) {
            return sound
        }
        return NSSound(named: "Pop")
    }()

    @discardableResult
    func showQuickAccess(
        for result: CaptureResult,
        entryID: UUID,
        autoUpload: Bool,
        wasAutoCopied: Bool = false,
        preferredFileURL: URL? = nil,
        pasteboard: NSPasteboard = .general,
        animationSourceFrame: NSRect? = nil
    ) -> QuickAccessWindow {
        let captureScreen = NSScreen.screens.first { $0.displayID == result.displayID }
        let enabledPlugins = pluginCoordinator?.enabledPlugins(for: .quickAccess) ?? []
        let enabledWorkflows = workflowCoordinator?.enabledWorkflows ?? []
        let window = QuickAccessWindow(
            result: result,
            settings: settings,
            screen: captureScreen,
            shareCoordinator: shareCoordinator,
            autoUpload: autoUpload,
            wasAutoCopied: wasAutoCopied,
            enabledPlugins: enabledPlugins,
            enabledWorkflows: enabledWorkflows
        )

        // Persist the cloud URL to history when an upload succeeds from Quick Access.
        window.onUploadSucceeded = { [weak self] urlString in
            self?.historyCoordinator?.setCloudURL(id: entryID, url: urlString)
        }
        window.onRunPlugin = { [weak self, weak window] plugin in
            guard let self, let window else { return }
            let targetScreen = window.targetScreen
            self.quickAccessStack.dismiss(window)
            self.pluginCoordinator?.run(
                plugin: plugin,
                image: result.image,
                sourceAppName: result.appName,
                sourceWindowTitle: result.windowName,
                capturedAt: result.timestamp,
                screen: targetScreen
            )
        }
        window.onRunWorkflow = { [weak self, weak window] workflow in
            guard let self, let window else { return }
            let targetScreen = window.targetScreen
            self.quickAccessStack.dismiss(window)
            self.workflowCoordinator?.run(
                workflow: workflow,
                image: result.image,
                sourceAppName: result.appName,
                sourceWindowTitle: result.windowName,
                capturedAt: result.timestamp,
                historyEntryID: entryID,
                screen: targetScreen
            )
        }
        window.onCopyFilePath = { [weak self, weak window] in
            guard let self, let window else { return }
            let fileURL = preferredFileURL ?? self.saveImageToFile(result)
            if let fileURL {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(fileURL.path, forType: .string)
                self.showToast(
                    String(localized: "Copied file path"),
                    icon: "link",
                    iconColor: .systemGreen,
                    screen: window.targetScreen
                )
            }
        }
        window.onSmartRedact = { [weak self, weak window] in
            guard let self, let window else { return }
            let targetScreen = window.targetScreen
            self.quickAccessStack.dismiss(window)
            self.openAnnotationEditor(result, anchorScreen: targetScreen, autoSmartRedact: true)
        }
        window.onAI = { [weak self, weak window] in
            guard let self, let window else { return }
            self.quickAccessStack.dismiss(window)
            self.aiCoordinator?.open(
                image: result.image,
                sourceAppName: result.appName,
                historyEntryID: entryID
            )
        }
        window.onRetake = { [weak self, weak window] in
            guard let self, let window else { return }
            self.quickAccessStack.dismiss(window)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(80))
                self.captureArea()
            }
        }

        // All callbacks capture the specific `window` weakly so the right
        // stack slot gets dismissed — not whichever one happens to be newest.
        window.onCopy = { [weak self, weak window] in
            guard let self, let window else { return }
            self.copyScreenshotToClipboard(
                result,
                entryID: entryID,
                preferredFileURL: preferredFileURL,
                pasteboard: pasteboard
            )
            self.quickAccessStack.dismiss(window)
        }
        window.onSave = { [weak self, weak window] in
            guard let self, let window else { return }
            guard let savedFileURL = self.saveImageToFile(result) else {
                self.showToast(
                    String(localized: "Failed to save screenshot"),
                    icon: "exclamationmark.triangle.fill",
                    iconColor: .systemOrange,
                    screen: window.targetScreen
                )
                return
            }
            if self.settings.screenshotAutoCopy,
               self.settings.screenshotClipboardContent == .filePath {
                self.copyScreenshotToClipboard(
                    result,
                    entryID: entryID,
                    preferredFileURL: savedFileURL,
                    pasteboard: pasteboard
                )
            }
            self.quickAccessStack.dismiss(window)
        }
        window.onSaveAs = { [weak self, weak window] in
            guard let self, let window,
                  let savedFileURL = ScreenshotSavePanel.save(
                      result.image,
                      output: self.settings.screenshotOutputOptions,
                      date: result.timestamp,
                      sourceAppName: result.appName,
                      sourceWindowTitle: result.windowName,
                      template: self.settings.screenshotFilenameTemplate
                  ) else { return }
            if self.settings.screenshotAutoCopy,
               self.settings.screenshotClipboardContent == .filePath {
                self.copyScreenshotToClipboard(
                    result,
                    entryID: entryID,
                    preferredFileURL: savedFileURL,
                    pasteboard: pasteboard
                )
            }
            self.quickAccessStack.dismiss(window)
        }
        window.onAnnotate = { [weak self, weak window] in
            guard let self, let window else { return }
            let anchor = window.targetScreen
            self.quickAccessStack.dismiss(window)
            self.openAnnotationEditor(result, anchorScreen: anchor)
        }
        window.onPreview = { [weak self, weak window] in
            guard let self, let window else { return }
            self.quickAccessStack.openPreview(image: result.image, anchorScreen: window.targetScreen)
        }
        window.onPin = { [weak self, weak window] in
            guard let self, let window else { return }
            let anchor = window.frame
            self.quickAccessStack.dismiss(window)
            self.pinToScreen(result, anchor: anchor)
        }
        window.onOCR = { [weak self, weak window] in
            guard let self, let window else { return }
            let anchor = window.targetScreen
            self.quickAccessStack.dismiss(window)
            self.ocrCoordinator?.startVisualOCR(image: result.image, anchorScreen: anchor)
        }
        window.onTranslate = { [weak self, weak window] in
            guard let self, let window else { return }
            let anchor = window.targetScreen
            self.quickAccessStack.dismiss(window)
            self.translationCoordinator?.translate(image: result.image, anchorScreen: anchor)
        }
        window.onDismissedUnused = { [weak self] in
            self?.quickAccessStack.rememberReopenHandler { [weak self] in
                self?.showQuickAccess(for: result, entryID: entryID, autoUpload: false, preferredFileURL: preferredFileURL, pasteboard: pasteboard)
            }
        }
        window.onClose = { [weak self, weak window] in
            guard let self, let window else { return }
            window.onDismissedUnused?()
            self.quickAccessStack.dismiss(window)
        }

        quickAccessStack.appendAndPresent(window, from: animationSourceFrame)
        return window
    }

    var hasQuickAccess: Bool { quickAccessStack.hasWindows }
    var canReopenQuickAccess: Bool { quickAccessStack.canReopenLastClosed }

    func saveAllQuickAccess() {
        quickAccessStack.saveAll()
    }

    func closeAllQuickAccess() {
        quickAccessStack.closeAll()
    }

    func reopenQuickAccess() {
        quickAccessStack.reopenLast()
    }

    private func openAnnotationEditor(
        _ result: CaptureResult,
        anchorScreen: NSScreen? = nil,
        openedFileURL: URL? = nil,
        autoSmartRedact: Bool = false
    ) {
        let screen = anchorScreen ?? screenFor(result: result)

        inlineAnnotationWindow?.close()
        inlineAnnotationWindow = nil
        annotationWindow = AnnotationEditorWindow(
            image: result.image,
            anchorScreen: screen,
            sourceAppName: result.appName,
            sourceWindowTitle: result.windowName,
            captureDate: result.timestamp,
            screenshotOutput: settings.screenshotOutputOptions,
            screenshotFilenameTemplate: settings.screenshotFilenameTemplate,
            autoSmartRedact: autoSmartRedact,
            onAI: { [weak self] rendered in
                self?.aiCoordinator?.open(
                    image: rendered,
                    sourceAppName: result.appName
                )
            },
            onSave: { [weak self] (rendered: CGImage) -> Bool in
                guard let self else { return false }
                if let openedFileURL {
                    let didSave = self.handleOpenedFileSave(
                        rendered,
                        originalURL: openedFileURL,
                        sourceAppName: result.appName,
                        sourceWindowTitle: result.windowName,
                        date: result.timestamp
                    )
                    if didSave {
                        self.annotationWindow = nil
                    }
                    return didSave
                } else {
                    self.saveRenderedImage(
                        rendered,
                        sourceAppName: result.appName,
                        sourceWindowTitle: result.windowName,
                        date: result.timestamp
                    )
                    self.annotationWindow = nil
                    return true
                }
            },
            onCopy: { [weak self] (rendered: CGImage) in
                self?.copyRenderedImage(rendered)
                self?.annotationWindow = nil
            },
            onPin: { [weak self] (rendered: CGImage, anchor: CGRect?) in
                self?.pinRenderedImage(
                    rendered,
                    anchor: anchor,
                    sourceAppName: result.appName,
                    sourceWindowTitle: result.windowName,
                    date: result.timestamp
                )
                self?.annotationWindow = nil
            },
            onClose: { [weak self] in
                self?.annotationWindow = nil
            }
        )
        annotationWindow?.show()
    }

    private func openInlineAnnotationEditor(_ result: CaptureResult, anchorScreen: NSScreen? = nil) {
        let screen = anchorScreen ?? screenFor(result: result)
        guard result.mode == .area,
              let screen,
              openInlineAnnotationEditor(result, screen: screen) else {
            openAnnotationEditor(result, anchorScreen: screen)
            return
        }
    }

    private func openInlineAnnotationEditor(_ result: CaptureResult, screen: NSScreen) -> Bool {
        let screenLocalRect = CaptureDisplayGeometry.screenLocalRect(
            fromTopLeftCaptureRect: result.captureRect,
            screenHeight: screen.frame.height
        )
        guard screenLocalRect.width > 0,
              screenLocalRect.height > 0,
              CaptureDisplayGeometry.displayScale(
                imageSize: CGSize(width: result.image.width, height: result.image.height),
                screenRect: screenLocalRect
              ) != nil else {
            return false
        }

        annotationWindow?.close()
        annotationWindow = nil
        inlineAnnotationWindow?.close()
        inlineAnnotationWindow = InlineAnnotationEditorWindow(
            image: result.image,
            screen: screen,
            screenLocalRect: screenLocalRect,
            onSave: { [weak self] rendered in
                self?.saveRenderedImage(
                    rendered,
                    sourceAppName: result.appName,
                    sourceWindowTitle: result.windowName,
                    date: result.timestamp
                )
                self?.inlineAnnotationWindow = nil
            },
            onCopy: { [weak self] rendered in
                self?.copyRenderedImage(rendered)
                self?.inlineAnnotationWindow = nil
            },
            onPin: { [weak self] rendered, anchor in
                self?.pinRenderedImage(
                    rendered,
                    anchor: anchor,
                    sourceAppName: result.appName,
                    sourceWindowTitle: result.windowName,
                    date: result.timestamp
                )
                self?.inlineAnnotationWindow = nil
            },
            onClose: { [weak self] in
                self?.inlineAnnotationWindow = nil
            }
        )
        inlineAnnotationWindow?.show()
        return true
    }

    /// Look up the NSScreen whose displayID matches the capture. Returns nil
    /// if the originating display is no longer connected (rare — user
    /// unplugged the monitor between capture and action).
    private func screenFor(result: CaptureResult) -> NSScreen? {
        NSScreen.screens.first { $0.displayID == result.displayID }
    }

    private func anchorRect(for result: CaptureResult) -> CGRect {
        guard let screen = screenFor(result: result) else {
            return result.captureRect
        }
        let screenLocalRect = CaptureDisplayGeometry.screenLocalRect(
            fromTopLeftCaptureRect: result.captureRect,
            screenHeight: screen.frame.height
        )
        return globalRect(fromScreenLocalRect: screenLocalRect, screen: screen)
    }

    private func globalRect(fromScreenLocalRect rect: CGRect, screen: NSScreen) -> CGRect {
        CGRect(
            x: rect.origin.x + screen.frame.origin.x,
            y: rect.origin.y + screen.frame.origin.y,
            width: rect.width,
            height: rect.height
        )
    }

    /// If the currently-focused Quick Access panel can handle the Translate
    /// action, fire it and return true. Otherwise return false so the caller
    /// (a global shortcut handler) can fall through to its default behavior.
    ///
    /// This exists because the `KeyboardShortcuts` package registers a
    /// SYSTEM-wide hotkey for the Capture & Translate shortcut, which always
    /// wins over a SwiftUI `.keyboardShortcut` attached to the Translate button
    /// in the Quick Access panel. Without this fall-through, pressing the
    /// global shortcut while hovering a Quick Access preview would trigger a
    /// fresh capture-and-translate flow instead of translating the capture the
    /// user was already looking at.
    @discardableResult
    func invokeQuickAccessTranslateIfKey() -> Bool {
        quickAccessStack.invokeTranslateIfKey()
    }

    private func pinToScreen(_ result: CaptureResult, anchor: CGRect) {
        pinRenderedImage(
            result.image,
            anchor: anchor,
            sourceAppName: result.appName,
            sourceWindowTitle: result.windowName,
            date: result.timestamp
        )
    }

    private func pinRenderedImage(
        _ image: CGImage,
        anchor: CGRect?,
        sourceAppName: String? = nil,
        sourceWindowTitle: String? = nil,
        date: Date = Date(),
        activatesApp: Bool = true
    ) {
        let anchorScreen = anchor
            .flatMap { rect in NSScreen.screens.first(where: { $0.visibleFrame.intersects(rect) }) }
            ?? NSScreen.main
        let controller = PinnedScreenshotController(
            image: image,
            anchorRect: anchor,
            activatesApp: activatesApp,
            cornerRadius: settings.pinCornerRadius,
            defaultOpacity: settings.pinDefaultOpacity,
            onCopy: { [weak self] in
                self?.copyRenderedScreenshotToClipboard(image)
            },
            onSave: { [weak self] in
                self?.saveImageToFile(
                    image,
                    sourceAppName: sourceAppName,
                    sourceWindowTitle: sourceWindowTitle,
                    date: date
                )
            },
            onAnnotate: { [weak self] in
                guard let self else { return }
                let result = CaptureResult(
                    image: image,
                    mode: .area,
                    captureRect: CGRect(x: 0, y: 0, width: image.width, height: image.height),
                    windowName: sourceWindowTitle,
                    appName: sourceAppName,
                    timestamp: date,
                    displayID: anchorScreen?.displayID ?? CGMainDisplayID()
                )
                self.openAnnotationEditor(result, anchorScreen: anchorScreen)
            },
            onOCR: ocrCoordinator != nil ? { [weak self] in
                self?.ocrCoordinator?.startVisualOCR(image: image, anchorScreen: anchorScreen)
            } : nil,
            onDidClose: { [weak self] controllerID in
                self?.pinnedControllers.removeAll { $0.id == controllerID }
            }
        )
        pinnedControllers.append(controller)
        controller.show()
    }

    var hasPins: Bool { !pinnedControllers.isEmpty }
    var arePinsHidden: Bool { !pinnedControllers.isEmpty && pinnedControllers.allSatisfy(\.isHidden) }

    /// Hides every pin if any is showing, otherwise shows them all again.
    func togglePinsVisibility() {
        let hide = !arePinsHidden
        pinnedControllers.forEach { $0.setHidden(hide) }
    }

    private func copyRenderedScreenshotToClipboard(_ image: CGImage) {
        let temporaryFileStore = QuickAccessDragFileStore()
        ScreenshotClipboard.copy(
            image,
            content: settings.screenshotClipboardContent,
            imageFormat: settings.screenshotClipboardFormat
        ) {
            try temporaryFileStore.fileURL(
                for: image,
                id: UUID(),
                output: self.settings.screenshotOutputOptions,
                template: self.settings.screenshotFilenameTemplate
            )
        }
    }

    @discardableResult
    func copyScreenshotToClipboard(
        _ result: CaptureResult,
        entryID: UUID,
        preferredFileURL: URL? = nil,
        pasteboard: NSPasteboard = .general
    ) -> Bool {
        let temporaryFileStore = QuickAccessDragFileStore()
        return ScreenshotClipboard.copy(
            result.image,
            content: settings.screenshotClipboardContent,
            imageFormat: settings.screenshotClipboardFormat,
            pasteboard: pasteboard
        ) {
            if let preferredFileURL,
               FileManager.default.isReadableFile(atPath: preferredFileURL.path) {
                return preferredFileURL
            }
            return try temporaryFileStore.fileURL(
                for: result.image,
                id: entryID,
                output: self.settings.screenshotOutputOptions,
                date: result.timestamp,
                sourceAppName: result.appName,
                sourceWindowTitle: result.windowName,
                template: self.settings.screenshotFilenameTemplate
            )
        }
    }

    @discardableResult
    func applyDefaultPostCaptureActions(
        _ result: CaptureResult,
        entryID: UUID,
        pasteboard: NSPasteboard = .general
    ) -> URL? {
        if settings.screenshotAutoCopy,
           settings.screenshotClipboardContent == .image {
            copyScreenshotToClipboard(
                result,
                entryID: entryID,
                pasteboard: pasteboard
            )
        }
        let savedFileURL = settings.screenshotAutoSave
            ? saveImageToFile(result)
            : nil
        if settings.screenshotAutoCopy,
           settings.screenshotClipboardContent == .filePath {
            copyScreenshotToClipboard(
                result,
                entryID: entryID,
                preferredFileURL: savedFileURL,
                pasteboard: pasteboard
            )
        }
        return savedFileURL
    }

    @discardableResult
    private func saveImageToFile(_ result: CaptureResult) -> URL? {
        saveImageToFile(
            result.image,
            sourceAppName: result.appName,
            sourceWindowTitle: result.windowName,
            date: result.timestamp
        )
    }

    @discardableResult
    private func saveImageToFile(
        _ image: CGImage,
        sourceAppName: String? = nil,
        sourceWindowTitle: String? = nil,
        date: Date = Date()
    ) -> URL? {
        guard let encoded = screenshotData(from: image) else { return nil }
        let directory = settings.screenshotMonthlyFolders
            ? FileNaming.monthlyDirectory(in: settings.exportLocation)
            : settings.exportLocation
        let url = FileNaming.generateFileURL(
            in: directory,
            type: .screenshot,
            format: encoded.format.fileFormat,
            date: date,
            sourceAppName: sourceAppName,
            sourceWindowTitle: sourceWindowTitle,
            template: settings.screenshotFilenameTemplate
        )
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try encoded.data.write(to: url)
            return url
        } catch {
            return nil
        }
    }

    private func screenshotData(from image: CGImage) -> (data: Data, format: ScreenshotOutputFormat)? {
        let output = settings.screenshotOutputOptions
        guard let data = ImageEncoders.default.encode(
            image, format: output.format, quality: output.quality
        ) else { return nil }
        return (data, output.format)
    }

    private func saveRenderedImage(
        _ image: CGImage,
        sourceAppName: String? = nil,
        sourceWindowTitle: String? = nil,
        date: Date = Date()
    ) {
        saveImageToFile(
            image,
            sourceAppName: sourceAppName,
            sourceWindowTitle: sourceWindowTitle,
            date: date
        )
    }

    private func copyRenderedImage(_ image: CGImage) {
        copyRenderedScreenshotToClipboard(image)
    }

    private func saveRenderedAllInOneCaptureToHistory(
        image: CGImage,
        rect: CGRect,
        screen: NSScreen,
        sourceApp: SourceApplication?
    ) {
        let captureRect = CGRect(
            x: rect.origin.x,
            y: screen.frame.height - rect.origin.y - rect.height,
            width: rect.width,
            height: rect.height
        )
        let result = CaptureResult(
            image: image,
            mode: .area,
            captureRect: captureRect,
            appName: sourceApp?.name,
            appBundleIdentifier: sourceApp?.bundleIdentifier,
            displayID: screen.displayID
        )
        historyCoordinator?.saveCapture(result: result)
    }

    private func showToast(
        _ message: String,
        icon: String = "checkmark.circle.fill",
        iconColor: NSColor = .systemGreen,
        screen: NSScreen? = nil
    ) {
        toastWindow?.close()
        toastWindow = ToastWindow(message: message, icon: icon, iconColor: iconColor, screen: screen)
        toastWindow?.show()
    }

    // MARK: - Cloud Share Upload

    private func performShareAfterCapture(
        result: CaptureResult,
        entryID: UUID,
        coord: ShareCoordinator
    ) async {
        await CaptureCloudShareHelper.uploadAfterCapture(
            result: result,
            entryID: entryID,
            outputOptions: settings.screenshotOutputOptions,
            shareCoordinator: coord,
            historyCoordinator: historyCoordinator,
            log: { [weak self] message in self?.logDiagnostic(message) }
        )
    }

    private func logDiagnostic(_ message: String) {
        guard settings.diagnosticLoggingEnabled else { return }
        DiagnosticLogger.append(message, category: "Capture")
    }

    static func humanizeShareError(_ err: ShareError) -> String {
        CaptureCloudShareHelper.humanizeShareError(err)
    }

    static func postNotification(title: String, body: String) {
        CaptureCloudShareHelper.postNotification(title: title, body: body)
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        return deviceDescription[key] as? CGDirectDisplayID ?? CGMainDisplayID()
    }
}
