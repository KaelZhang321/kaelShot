// App/Sources/ColorPicker/ColorPickerCoordinator.swift
import AppKit
import CaptureKit
import os.log
import SharedKit
import SwiftUI

private let colorPickerLogger = Logger(subsystem: "com.kaelzhang.kaelshot", category: "ColorPicker")

/// Native macOS Screen Color Picker with a crisp 11x11 pixel loupe and instant HEX/RGB/HSL/SwiftUI copy.
@MainActor
final class ColorPickerCoordinator {
    private static let formatDefaultsKey = "kaelShot.colorPicker.preferredFormat"
    private static let loupeGridRadius = 5
    private static let loupePanelSize = CGSize(width: 196, height: 228)
    private static let popSound: NSSound? = NSSound(named: "Pop")

    private let settings: AppSettings
    private var isActive = false
    private var cursorPushed = false
    private var screenCaptures: [CGDirectDisplayID: CapturedDisplay] = [:]
    private var overlayWindows: [ColorPickerOverlayPanel] = []
    private var loupeWindow: NSPanel?
    private var loupeViewModel = ColorPickerLoupeViewModel()
    private var toastWindow: ToastWindow?
    private var localKeyMonitor: Any?
    private var globalKeyMonitor: Any?
    private var localMouseMonitor: Any?
    private var globalMouseMonitor: Any?
    private var currentSample: ScreenColorSample?
    private var currentScreen: NSScreen?

    /// Optional callback triggered when the user presses `P` to pin the picked color card.
    var onPinPickedColor: (() -> Void)?

    private struct CapturedDisplay {
        let screen: NSScreen
        let sampler: ScreenPixelSampler
    }

    init(settings: AppSettings) {
        self.settings = settings
        if let raw = UserDefaults.standard.string(forKey: Self.formatDefaultsKey),
           let saved = ScreenColorFormat(rawValue: raw) {
            loupeViewModel.format = saved
        }
    }

    func start() {
        if isActive {
            cancel()
            return
        }

        guard PermissionManager.hasScreenRecordingAccess() else {
            PermissionManager.presentScreenRecordingRequiredAlert()
            return
        }

        isActive = true
        Task { @MainActor in
            // Let any open Menu Bar NSMenu or All-in-One overlay finish closing
            // before ScreenCaptureKit grabs the display pixels.
            try? await Task.sleep(for: .milliseconds(60))
            guard isActive else { return }

            let captured = await captureAllDisplays()
            guard !captured.isEmpty, isActive else {
                isActive = false
                colorPickerLogger.error("Color picker aborted: failed to capture any display")
                showToast(
                    String(localized: "Screen Recording permission is required for Color Picker"),
                    icon: "exclamationmark.triangle.fill",
                    iconColor: .systemOrange,
                    screen: screenContaining(NSEvent.mouseLocation) ?? NSScreen.main
                )
                return
            }

            screenCaptures = captured
            presentOverlays()
            presentLoupe()
            installEventMonitors()
            updateAtMouseLocation(NSEvent.mouseLocation)
        }
    }

    func cancel() {
        guard isActive else { return }
        teardown()
    }

    // MARK: - Display Capture

    private func captureAllDisplays() async -> [CGDirectDisplayID: CapturedDisplay] {
        var captures: [CGDirectDisplayID: CapturedDisplay] = [:]
        let screensByID = Dictionary(uniqueKeysWithValues: NSScreen.screens.map { ($0.displayID, $0) })

        do {
            let images = try await ScreenCaptureManager.captureAllDisplays(showsCursor: false)
            for (displayID, image) in images {
                if let screen = screensByID[displayID],
                   let sampler = ScreenPixelSampler(image: image) {
                    captures[displayID] = CapturedDisplay(screen: screen, sampler: sampler)
                }
            }
        } catch {
            colorPickerLogger.warning("Batch display capture failed, retrying per display: \(error.localizedDescription, privacy: .public)")
        }

        if captures.isEmpty {
            for screen in NSScreen.screens {
                let displayID = screen.displayID
                do {
                    let result = try await ScreenCaptureManager.captureFullscreen(displayID: displayID, showsCursor: false)
                    if let sampler = ScreenPixelSampler(image: result.image) {
                        captures[displayID] = CapturedDisplay(screen: screen, sampler: sampler)
                    }
                } catch {
                    colorPickerLogger.error("Display \(displayID, privacy: .public) capture failed: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
        return captures
    }

    // MARK: - Overlays & Loupe

    private func presentOverlays() {
        for screen in NSScreen.screens {
            let panel = ColorPickerOverlayPanel(
                contentRect: screen.frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.level = .screenSaver + 2
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.ignoresMouseEvents = false
            panel.isMovable = false
            panel.isReleasedWhenClosed = false
            panel.hidesOnDeactivate = false
            panel.acceptsMouseMovedEvents = true
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]

            let trackingView = ColorPickerTrackingView(frame: CGRect(origin: .zero, size: screen.frame.size))
            trackingView.onMouseMoved = { [weak self] in
                self?.updateAtMouseLocation(NSEvent.mouseLocation)
            }
            trackingView.onLeftClick = { [weak self] in
                self?.confirmSelection(pinAfterCopy: false)
            }
            trackingView.onRightClick = { [weak self] in
                self?.cancel()
            }
            panel.contentView = trackingView
            panel.orderFrontRegardless()
            overlayWindows.append(panel)
        }

        let keyPanel: ColorPickerOverlayPanel?
        if let activeScreen = screenContaining(NSEvent.mouseLocation),
           let matchingPanel = overlayWindows.first(where: { $0.frame == activeScreen.frame }) {
            keyPanel = matchingPanel
        } else {
            keyPanel = overlayWindows.first
        }
        keyPanel?.makeKey()
        if let contentView = keyPanel?.contentView {
            keyPanel?.makeFirstResponder(contentView)
        }
        NSCursor.crosshair.push()
        cursorPushed = true
    }

    private func presentLoupe() {
        let panel = NSPanel(
            contentRect: CGRect(origin: .zero, size: Self.loupePanelSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .screenSaver + 3
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.contentView = NSHostingView(
            rootView: ColorPickerLoupeView(model: loupeViewModel)
                .environment(\.locale, settings.appLanguage.locale)
        )
        panel.orderFrontRegardless()
        loupeWindow = panel
    }

    private func installEventMonitors() {
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handleKeyDown(event) ? nil : event
        }
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] event in
            self?.updateAtMouseLocation(NSEvent.mouseLocation)
            return event
        }
        if AXIsProcessTrusted() {
            globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
                Task { @MainActor in
                    _ = self?.handleKeyDown(event)
                }
            }
            globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
                Task { @MainActor in
                    self?.updateAtMouseLocation(NSEvent.mouseLocation)
                }
            }
        }
    }

    private func handleKeyDown(_ event: NSEvent) -> Bool {
        switch event.keyCode {
        case 53: // Esc
            cancel()
            return true
        case 48: // Tab — cycle color format
            cycleFormat()
            return true
        case 36, 76: // Return / Enter
            confirmSelection(pinAfterCopy: false)
            return true
        case 123: // Left arrow
            nudgeCursor(dx: -1, dy: 0)
            return true
        case 124: // Right arrow
            nudgeCursor(dx: 1, dy: 0)
            return true
        case 125: // Down arrow
            nudgeCursor(dx: 0, dy: 1)
            return true
        case 126: // Up arrow
            nudgeCursor(dx: 0, dy: -1)
            return true
        default:
            if event.charactersIgnoringModifiers?.lowercased() == "p" {
                confirmSelection(pinAfterCopy: true)
                return true
            }
            if event.charactersIgnoringModifiers?.lowercased() == "c" {
                confirmSelection(pinAfterCopy: false)
                return true
            }
            return false
        }
    }

    private func nudgeCursor(dx: CGFloat, dy: CGFloat) {
        guard let currentCG = CGEvent(source: nil)?.location else { return }
        let target = CGPoint(x: currentCG.x + dx, y: currentCG.y + dy)
        CGWarpMouseCursorPosition(target)
        updateAtMouseLocation(NSEvent.mouseLocation)
    }

    private func cycleFormat() {
        loupeViewModel.format = loupeViewModel.format.next
        UserDefaults.standard.set(loupeViewModel.format.rawValue, forKey: Self.formatDefaultsKey)
    }

    // MARK: - Live Sampling & HUD Positioning

    private func updateAtMouseLocation(_ location: NSPoint) {
        guard let screen = screenContaining(location) ?? NSScreen.main,
              let captured = screenCaptures[screen.displayID] else {
            return
        }

        let localX = location.x - screen.frame.minX
        let localYFromBottom = location.y - screen.frame.minY
        let localYFromTop = screen.frame.height - localYFromBottom

        let scaleX = CGFloat(captured.sampler.width) / max(1, screen.frame.width)
        let scaleY = CGFloat(captured.sampler.height) / max(1, screen.frame.height)

        let pixelX = Int((localX * scaleX).rounded(.down))
        let pixelY = Int((localYFromTop * scaleY).rounded(.down))

        let sample = captured.sampler.sample(pixelX: pixelX, pixelY: pixelY)
        let patch = captured.sampler.patch(centeredAtPixelX: sample.pixelX, pixelY: sample.pixelY, radius: Self.loupeGridRadius)

        currentSample = sample
        currentScreen = screen
        loupeViewModel.sample = sample
        loupeViewModel.patchImage = patch

        positionLoupe(near: location, on: screen)
    }

    private func positionLoupe(near cursor: NSPoint, on screen: NSScreen) {
        guard let loupeWindow else { return }
        let offset: CGFloat = 22
        let margin: CGFloat = 12
        let size = Self.loupePanelSize
        let bounds = screen.frame

        var originX = cursor.x + offset
        if originX + size.width + margin > bounds.maxX {
            originX = cursor.x - offset - size.width
        }
        originX = min(max(originX, bounds.minX + margin), bounds.maxX - size.width - margin)

        var originY = cursor.y - offset - size.height
        if originY < bounds.minY + margin {
            originY = cursor.y + offset
        }
        originY = min(max(originY, bounds.minY + margin), bounds.maxY - size.height - margin)

        loupeWindow.setFrameOrigin(NSPoint(x: originX, y: originY))
    }

    private func confirmSelection(pinAfterCopy: Bool) {
        guard let sample = currentSample else {
            cancel()
            return
        }
        let targetScreen = currentScreen
        let text = pinAfterCopy ? sample.hexString : sample.formatted(as: loupeViewModel.format)
        let color = sample.nsColor

        teardown()

        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)

        if settings.playShutterSound {
            Self.popSound?.stop()
            Self.popSound?.play()
        }

        if pinAfterCopy {
            onPinPickedColor?()
        } else {
            showToast(
                String(format: String(localized: "Copied %@"), text),
                icon: "eyedropper.halffull",
                iconColor: color,
                screen: targetScreen
            )
        }
    }

    private func teardown() {
        isActive = false
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
        if let globalKeyMonitor {
            NSEvent.removeMonitor(globalKeyMonitor)
            self.globalKeyMonitor = nil
        }
        if let localMouseMonitor {
            NSEvent.removeMonitor(localMouseMonitor)
            self.localMouseMonitor = nil
        }
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
            self.globalMouseMonitor = nil
        }
        if cursorPushed {
            NSCursor.pop()
            cursorPushed = false
        }
        loupeWindow?.orderOut(nil)
        loupeWindow = nil
        for window in overlayWindows {
            window.orderOut(nil)
        }
        overlayWindows.removeAll()
        screenCaptures.removeAll()
        currentSample = nil
    }

    private func screenContaining(_ point: NSPoint) -> NSScreen? {
        NSScreen.screens.first { $0.frame.contains(point) }
    }

    private func showToast(_ message: String, icon: String, iconColor: NSColor, screen: NSScreen?) {
        toastWindow?.orderOut(nil)
        toastWindow = ToastWindow(message: message, icon: icon, iconColor: iconColor, screen: screen)
        toastWindow?.show()
    }
}

// MARK: - Overlay Panel & Tracking View

private final class ColorPickerOverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

private final class ColorPickerTrackingView: NSView {
    var onMouseMoved: (() -> Void)?
    var onLeftClick: (() -> Void)?
    var onRightClick: (() -> Void)?

    private var trackingArea: NSTrackingArea?

    override var acceptsFirstResponder: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        // Non-zero alpha is mandatory on macOS WindowServer so borderless
        // non-opaque panels intercept mouseMoved / mouseDown instead of
        // passing clicks straight through to underlying windows.
        NSColor(white: 0, alpha: 0.002).setFill()
        dirtyRect.fill()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func mouseMoved(with event: NSEvent) {
        NSCursor.crosshair.set()
        onMouseMoved?()
    }

    override func mouseDragged(with event: NSEvent) {
        onMouseMoved?()
    }

    override func mouseDown(with event: NSEvent) {
        onLeftClick?()
    }

    override func rightMouseDown(with event: NSEvent) {
        onRightClick?()
    }
}

// MARK: - Pixel Loupe SwiftUI View

@MainActor
@Observable
private final class ColorPickerLoupeViewModel {
    var sample: ScreenColorSample = ScreenColorSample(red: 0, green: 0, blue: 0, pixelX: 0, pixelY: 0)
    var format: ScreenColorFormat = .hex
    var patchImage: CGImage?
}

private struct ColorPickerLoupeView: View {
    let model: ColorPickerLoupeViewModel

    private let gridCells = 11
    private let loupeSize: CGFloat = 132

    var body: some View {
        VStack(spacing: 8) {
            // Crisp 11x11 nearest-neighbor pixel magnifier
            ZStack {
                if let patch = model.patchImage {
                    Image(decorative: patch, scale: 1)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: loupeSize, height: loupeSize)
                } else {
                    Color.black
                        .frame(width: loupeSize, height: loupeSize)
                }

                // Subtle pixel grid
                PixelGridOverlay(cells: gridCells)
                    .stroke(Color.white.opacity(0.14), lineWidth: 0.5)
                    .frame(width: loupeSize, height: loupeSize)

                // Center pixel highlight box
                let cellSize = loupeSize / CGFloat(gridCells)
                Rectangle()
                    .stroke(model.sample.isLight ? Color.black : Color.white, lineWidth: 1.5)
                    .frame(width: cellSize, height: cellSize)
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color.white.opacity(0.25), lineWidth: 1)
            )

            // Color swatch + formatted value
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color(nsColor: model.sample.nsColor))
                    .frame(width: 20, height: 20)
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .stroke(Color.white.opacity(0.35), lineWidth: 0.75)
                    )

                VStack(alignment: .leading, spacing: 1) {
                    Text(model.sample.formatted(as: model.format))
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)

                    HStack(spacing: 6) {
                        Text(model.format.badgeTitle)
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white.opacity(0.85))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 3))

                        Text("\(model.sample.pixelX), \(model.sample.pixelY)")
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.65))
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 2)

            // Compact shortcut hint
            Text("Click Copy · Tab Format · P Pin")
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.65))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(10)
        .frame(width: 196, height: 228)
        .liquidGlassToolbar(cornerRadius: 16)
        .environment(\.colorScheme, .dark)
    }
}

private struct PixelGridOverlay: Shape {
    let cells: Int

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let stepX = rect.width / CGFloat(cells)
        let stepY = rect.height / CGFloat(cells)
        for i in 1..<cells {
            let x = CGFloat(i) * stepX
            path.move(to: CGPoint(x: x, y: 0))
            path.addLine(to: CGPoint(x: x, y: rect.height))
            let y = CGFloat(i) * stepY
            path.move(to: CGPoint(x: 0, y: y))
            path.addLine(to: CGPoint(x: rect.width, y: y))
        }
        return path
    }
}
