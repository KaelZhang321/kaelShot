import AppKit
import AVFoundation
import CoreGraphics
import Observation
import Security
@preconcurrency import ScreenCaptureKit

public enum PermissionKind: String, CaseIterable, Sendable {
    case screenRecording
    case accessibility
    case inputMonitoring
    case camera
    case microphone

    public var settingsURL: URL {
        switch self {
        case .screenRecording:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!
        case .accessibility:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        case .inputMonitoring:
            // Input Monitoring pane (ListenEvent) — required for global keystroke visualizer.
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!
        case .camera:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!
        case .microphone:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!
        }
    }
}

@Observable
@MainActor
public final class PermissionManager {
    public private(set) var screenRecordingGranted: Bool = false
    public private(set) var cameraGranted: Bool = false
    public private(set) var microphoneGranted: Bool = false
    public private(set) var accessibilityGranted: Bool = false
    public private(set) var inputMonitoringGranted: Bool = false

    public init() {}

    public func refreshAll() async {
        await checkScreenRecordingPermission()
        checkAccessibilityPermission()
        checkInputMonitoringPermission()
        checkCameraPermission()
        checkMicrophonePermission()
    }

    // MARK: - Screen Recording

    /// Fast, silent Screen Recording authorization check that NEVER triggers a
    /// macOS TCC system dialog.
    public static func hasScreenRecordingAccess() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    /// Returns `true` when the running bundle is ad-hoc signed (`codesign -s -`).
    /// Ad-hoc binaries get a new CDHash on every rebuild, which causes macOS TCC
    /// to reject an existing Privacy & Security toggle (`errSecCSReqFailed`) until
    /// the stale entry is removed (`−`) and the current `.app` is re-added (`+`).
    public static var isAdHocSigned: Bool {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let selfCode = code else {
            return false
        }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(selfCode, [], &staticCode) == errSecSuccess,
              let resolvedStaticCode = staticCode else {
            return false
        }
        var infoCF: CFDictionary?
        guard SecCodeCopySigningInformation(
            resolvedStaticCode,
            SecCSFlags(rawValue: kSecCSSigningInformation),
            &infoCF
        ) == errSecSuccess,
              let info = infoCF as? [String: Any],
              let flags = info[kSecCodeInfoFlags as String] as? UInt32 else {
            return false
        }
        return (flags & SecCodeSignatureFlags.adhoc.rawValue) != 0
    }

    /// Checks Screen Recording permission silently without triggering OS prompts.
    /// Calling `SCShareableContent` while `CGPreflightScreenCaptureAccess()` is
    /// `false` causes macOS 15/26/27 to pop up a TCC dialog on every check.
    public func checkScreenRecordingPermission() async {
        guard CGPreflightScreenCaptureAccess() else {
            screenRecordingGranted = false
            return
        }
        do {
            _ = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            screenRecordingGranted = true
        } catch {
            screenRecordingGranted = false
        }
    }

    /// Prompts macOS to register the current app binary in Screen Recording
    /// settings, refreshes status, and opens System Settings if still denied.
    public func requestScreenRecordingPermission() async {
        if !CGPreflightScreenCaptureAccess() {
            _ = CGRequestScreenCaptureAccess()
        }
        await checkScreenRecordingPermission()
        if !screenRecordingGranted {
            openScreenRecordingSettings()
        }
    }

    /// Reveals the running `.app` bundle in Finder so users can drag/add the exact
    /// binary into System Settings → Privacy & Security → Screen Recording.
    public static func revealCurrentAppInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    /// Relaunches the running app bundle so newly granted macOS Screen Recording
    /// TCC permissions take effect immediately.
    public static func relaunchApplication() {
        let bundleURL = Bundle.main.bundleURL
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: bundleURL, configuration: configuration) { _, _ in
            Task { @MainActor in
                NSApp.terminate(nil)
            }
        }
    }

    private static var isPresentingScreenRecordingAlert = false

    /// Presents a single non-duplicating guidance alert when Screen Recording access
    /// is missing or invalidated by an ad-hoc rebuild, without placing any black or
    /// dimming overlay over the desktop.
    public static func presentScreenRecordingRequiredAlert() {
        guard !isPresentingScreenRecordingAlert else { return }
        isPresentingScreenRecordingAlert = true
        defer { isPresentingScreenRecordingAlert = false }

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = String(localized: "Screen Recording Permission Required")

        let appPath = Bundle.main.bundleURL.path
        if isAdHocSigned {
            alert.informativeText = String(
                localized: """
                macOS has not granted Screen Recording access to this build of Kael Shot:
                \(appPath)

                If Kael Shot is already toggled ON in System Settings from an earlier build, macOS rejects ad-hoc rebuilds because the app signature changed:
                1. Open Screen Recording settings
                2. Select Kael Shot and click "−" to remove the old entry
                3. Click "+" to add this Kael Shot.app, then click Relaunch
                """
            )
        } else {
            alert.informativeText = String(
                localized: """
                Allow Kael Shot in System Settings → Privacy & Security → Screen Recording, then click Relaunch to take effect.
                """
            )
        }

        alert.addButton(withTitle: String(localized: "Open Settings"))
        alert.addButton(withTitle: String(localized: "Relaunch"))
        alert.addButton(withTitle: String(localized: "Reveal App"))
        alert.addButton(withTitle: String(localized: "Cancel"))

        NSApp.activate(ignoringOtherApps: true)
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            _ = CGRequestScreenCaptureAccess()
            NSWorkspace.shared.open(PermissionKind.screenRecording.settingsURL)
        case .alertSecondButtonReturn:
            relaunchApplication()
        case .alertThirdButtonReturn:
            revealCurrentAppInFinder()
        default:
            break
        }
    }

    // MARK: - Camera

    public func checkCameraPermission() {
        cameraGranted = AVCaptureDevice.authorizationStatus(for: .video) == .authorized
    }

    public func requestCameraPermission() async {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        switch status {
        case .authorized:
            cameraGranted = true
        case .notDetermined:
            cameraGranted = await AVCaptureDevice.requestAccess(for: .video)
        default:
            cameraGranted = false
        }
    }

    // MARK: - Microphone

    public func checkMicrophonePermission() {
        microphoneGranted = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }

    public func requestMicrophonePermission() async {
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        switch status {
        case .authorized:
            microphoneGranted = true
        case .notDetermined:
            microphoneGranted = await AVCaptureDevice.requestAccess(for: .audio)
        default:
            microphoneGranted = false
        }
    }

    // MARK: - Accessibility

    public func checkAccessibilityPermission() {
        accessibilityGranted = AXIsProcessTrusted()
    }

    /// Prompt the user to grant Accessibility permission.
    /// Opens System Settings if not yet trusted.
    public func requestAccessibilityPermission() {
        // AXIsProcessTrustedWithOptions with prompt option
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        accessibilityGranted = AXIsProcessTrustedWithOptions(options)
    }

    // MARK: - Input Monitoring

    public func checkInputMonitoringPermission() {
        inputMonitoringGranted = CGPreflightListenEventAccess()
    }

    /// Request Input Monitoring so global keystroke monitors can receive events.
    /// Returns whether access is currently granted after the request attempt.
    @discardableResult
    public func requestInputMonitoringPermission() -> Bool {
        if CGPreflightListenEventAccess() {
            inputMonitoringGranted = true
            return true
        }
        let granted = CGRequestListenEventAccess()
        inputMonitoringGranted = granted
        return granted
    }

    // MARK: - Open System Settings

    public func openScreenRecordingSettings() {
        openSettings(for: .screenRecording)
    }

    public func openCameraSettings() {
        openSettings(for: .camera)
    }

    public func openMicrophoneSettings() {
        openSettings(for: .microphone)
    }

    public func openAccessibilitySettings() {
        openSettings(for: .accessibility)
    }

    public func openInputMonitoringSettings() {
        openSettings(for: .inputMonitoring)
    }

    public func openSettings(for kind: PermissionKind) {
        NSWorkspace.shared.open(kind.settingsURL)
    }
}
