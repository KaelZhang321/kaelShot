import AppKit
import CaptureKit
import Observation
import SharedKit
import SwiftUI

@MainActor
final class CaptureAllInOneToolbarWindow {
    private static let minimumSelectionSize = CGSize(width: 24, height: 24)
    private static let toolbarCornerRadius: CGFloat = 14

    private var selectionOverlayWindow: NSPanel?
    private weak var selectionOverlayView: AllInOneSelectionOverlayView?
    private var toolbarWindow: NSPanel?
    private var annotationOverlay: CaptureAllInOneAnnotationOverlay?
    private var globalEscMonitor: Any?
    private var localEscMonitor: Any?
    private var localFlagsMonitor: Any?
    private var globalSelectionMouseMonitor: Any?
    private var localSelectionMouseMonitor: Any?
    private var screenLocalSelectionRect: CGRect
    private let toolbarState: CaptureAllInOneToolbarState
    private let presets: [CapturePreset]
    private var activePreset: CapturePreset
    private let frozenImage: CGImage?
    private var lastLiveAnnotationUpdateTime: TimeInterval = 0
    private var isPerformingCopyAction = false

    let screen: NSScreen

    var onPresetChanged: ((CapturePreset) -> Void)?
    var onArea: ((CGRect) -> Void)?
    var onFullscreen: (() -> Void)?
    var onWindow: (() -> Void)?
    var onScrolling: ((CGRect) -> Void)?
    var onTimer: ((CGRect) -> Void)?
    var onOCR: ((CGRect) -> Void)?
    var onTranslate: ((CGRect) -> Void)?
    var onTranslateRendered: ((CGImage, CGRect) -> Void)?
    var onQRCode: ((CGRect) -> Void)?
    var onQRCodeRendered: ((CGImage, CGRect) -> Void)?
    var onAIAssistant: ((CGRect) -> Void)?
    var onAIAssistantRendered: ((CGImage, CGRect) -> Void)?
    var onRunWorkflow: ((CaptureWorkflow, CGRect) -> Void)?
    var onRunWorkflowRendered: ((CaptureWorkflow, CGImage, CGRect) -> Void)?
    var onRecording: ((CGRect) -> Void)?
    var onColorPicker: (() -> Void)?
    var onAnnotate: ((CGRect) -> Void)?
    var onCopy: ((CGRect) -> Void)?
    var onCopyRendered: ((CGImage, CGRect) -> Void)?
    var onSave: ((CGRect) -> Void)?
    var onSaveRendered: ((CGImage, CGRect) -> Void)?
    var onPin: ((CGRect) -> Void)?
    var onPinRendered: ((CGImage, CGRect) -> Void)?
    var onOCRRendered: ((CGImage, CGRect) -> Void)?
    var onCancel: (() -> Void)?

    init(
        selectionRect: CGRect,
        screen: NSScreen,
        presets: [CapturePreset],
        activePreset: CapturePreset,
        frozenImage: CGImage? = nil,
        pinnedWorkflows: [CaptureWorkflow] = []
    ) {
        let visiblePresets = presets.isEmpty ? [.freeform] : presets
        let alignedRect = Self.pixelAligned(selectionRect)
        self.screenLocalSelectionRect = alignedRect
        self.presets = visiblePresets
        self.activePreset = activePreset
        self.frozenImage = frozenImage
        self.toolbarState = CaptureAllInOneToolbarState(
            selectionRect: alignedRect,
            presets: visiblePresets,
            activePreset: activePreset,
            settings: AppSettings(),
            pinnedWorkflows: pinnedWorkflows
        )
        self.screen = screen
    }

    func show() {
        screenLocalSelectionRect = CaptureSelectionGeometry.move(
            screenLocalSelectionRect,
            by: .zero,
            in: screenLocalBounds
        )
        updateToolbarState()

        showSelectionOverlay()
        showToolbar()
        showAnnotationOverlayIfPossible()
        installKeyboardMonitor()
    }

    func close() {
        isPerformingCopyAction = false
        FloatingTooltipController.shared.hide()
        removeKeyboardMonitor()
        annotationOverlay?.close()
        annotationOverlay = nil
        removeSelectionMouseMonitor()
        toolbarWindow?.close()
        toolbarWindow = nil
        selectionOverlayWindow?.close()
        selectionOverlayWindow = nil
        selectionOverlayView = nil
    }

    private var screenLocalBounds: CGRect {
        CGRect(origin: .zero, size: screen.frame.size)
    }

    private var globalSelectionRect: CGRect {
        CGRect(
            x: screenLocalSelectionRect.origin.x + screen.frame.origin.x,
            y: screenLocalSelectionRect.origin.y + screen.frame.origin.y,
            width: screenLocalSelectionRect.width,
            height: screenLocalSelectionRect.height
        )
    }

    private func showSelectionOverlay() {
        let panel = AllInOnePanel(
            contentRect: screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.onEscape = { [weak self] in self?.onCancel?() }
        panel.level = frozenImage == nil ? .screenSaver : .screenSaver + 2
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = false
        panel.acceptsMouseMovedEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]

        let overlayView = AllInOneSelectionOverlayView(
            frame: CGRect(origin: .zero, size: screen.frame.size),
            selectionRect: screenLocalSelectionRect,
            minSelectionSize: Self.minimumSelectionSize,
            activePreset: activePreset
        )
        overlayView.passesThroughSelectionBody = frozenImage != nil
        overlayView.shouldAllowBodyMoveAtPoint = { [weak self] point in
            self?.annotationOverlay?.allowsSelectionBodyMove(atScreenLocalPoint: point) ?? false
        }
        overlayView.squareCenterLockShortcut = AppSettings().squareCenterLockShortcut
        overlayView.onSelectionPreviewChanged = { [weak self] selectionRect in
            self?.updateSelection(selectionRect, phase: .live)
        }
        overlayView.onSelectionChanged = { [weak self] selectionRect in
            self?.updateSelection(selectionRect, phase: .final)
        }
        overlayView.onCancel = { [weak self] in
            self?.onCancel?()
        }
        overlayView.onDoubleClickCopy = { [weak self] in
            self?.performCopyAction()
        }
        panel.contentView = overlayView

        selectionOverlayView = overlayView
        selectionOverlayWindow = panel
        panel.orderFrontRegardless()
        panel.makeKey()
        installSelectionMouseMonitorIfNeeded()
    }

    private func showToolbar() {
        let hostingView = AllInOneToolbarHostingView(rootView: CaptureAllInOneToolbarView(
            state: toolbarState,
            onAction: { [weak self] action in
                self?.performToolbarAction(action)
            },
            onPresetSelected: { [weak self] preset in
                self?.applyPreset(preset)
            },
            onWorkflowSelected: { [weak self] workflow in
                self?.performWorkflowAction(workflow)
            },
            onCancel: { [weak self] in self?.onCancel?() }
        )
        .environment(\.locale, AppSettings().appLanguage.locale))
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        hostingView.layer?.cornerRadius = Self.toolbarCornerRadius
        hostingView.layer?.cornerCurve = .continuous
        hostingView.layer?.masksToBounds = true
        hostingView.layoutSubtreeIfNeeded()

        let initialFrame = toolbarFrame(
            for: globalSelectionRect,
            measuredSize: hostingView.fittingSize
        )
        let panel = AllInOnePanel(
            contentRect: initialFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.onEscape = { [weak self] in self?.onCancel?() }
        panel.level = frozenImage == nil ? .screenSaver + 1 : .screenSaver + 3
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.acceptsMouseMovedEvents = true
        panel.contentView = hostingView

        toolbarWindow = panel
        panel.orderFrontRegardless()
    }

    private func performToolbarAction(_ action: CaptureToolbarAction) {
        switch action {
        case .copy:
            performCopyAction()
        case .save:
            performSaveAction()
        case .pin:
            performPinAction()
        case .ocr:
            if let annotationOverlay {
                annotationOverlay.renderImage(afterCommit: { [weak self] rendered in
                    guard let self else { return }
                    if let rendered {
                        self.onOCRRendered?(rendered, self.screenLocalSelectionRect)
                    } else {
                        self.onOCR?(self.screenLocalSelectionRect)
                    }
                })
            } else {
                onOCR?(screenLocalSelectionRect)
            }
        case .translate:
            if let annotationOverlay {
                annotationOverlay.renderImage(afterCommit: { [weak self] rendered in
                    guard let self else { return }
                    if let rendered {
                        self.onTranslateRendered?(rendered, self.screenLocalSelectionRect)
                    } else {
                        self.onTranslate?(self.screenLocalSelectionRect)
                    }
                })
            } else {
                onTranslate?(screenLocalSelectionRect)
            }
        case .qrCode:
            if let annotationOverlay {
                annotationOverlay.renderImage(afterCommit: { [weak self] rendered in
                    guard let self else { return }
                    if let rendered {
                        self.onQRCodeRendered?(rendered, self.screenLocalSelectionRect)
                    } else {
                        self.onQRCode?(self.screenLocalSelectionRect)
                    }
                })
            } else {
                onQRCode?(screenLocalSelectionRect)
            }
        case .aiAssistant:
            if let annotationOverlay {
                annotationOverlay.renderImage(afterCommit: { [weak self] rendered in
                    guard let self else { return }
                    if let rendered {
                        self.onAIAssistantRendered?(rendered, self.screenLocalSelectionRect)
                    } else {
                        self.onAIAssistant?(self.screenLocalSelectionRect)
                    }
                })
            } else {
                onAIAssistant?(screenLocalSelectionRect)
            }
        case .colorPicker:
            onColorPicker?()
        case .scrolling:
            onScrolling?(screenLocalSelectionRect)
        case .recording:
            onRecording?(screenLocalSelectionRect)
        case .timer:
            onTimer?(screenLocalSelectionRect)
        case .area:
            onArea?(screenLocalSelectionRect)
        case .fullscreen:
            onFullscreen?()
        case .window:
            onWindow?()
        }
    }

    private func performWorkflowAction(_ workflow: CaptureWorkflow) {
        if let annotationOverlay {
            annotationOverlay.renderImage(afterCommit: { [weak self] rendered in
                guard let self else { return }
                if let rendered {
                    self.onRunWorkflowRendered?(workflow, rendered, self.screenLocalSelectionRect)
                } else {
                    self.onRunWorkflow?(workflow, self.screenLocalSelectionRect)
                }
            })
        } else {
            onRunWorkflow?(workflow, screenLocalSelectionRect)
        }
    }

    private func toolbarFrame(
        for selectionRect: CGRect,
        measuredSize: CGSize? = nil
    ) -> CGRect {
        let margin: CGFloat = 12
        let gap: CGFloat = 10
        let maxWidth = screen.visibleFrame.width - margin * 2
        let toolbarWidth: CGFloat
        let toolbarHeight: CGFloat
        if let measuredSize, measuredSize.width > 20, measuredSize.height > 20 {
            toolbarWidth = min(ceil(measuredSize.width), maxWidth)
            toolbarHeight = ceil(measuredSize.height)
        } else {
            toolbarWidth = min(toolbarState.preferredHorizontalWidth, maxWidth)
            toolbarHeight = 48
        }

        let minX = screen.visibleFrame.minX + margin
        let maxX = screen.visibleFrame.maxX - toolbarWidth - margin
        let x = min(max(selectionRect.midX - toolbarWidth / 2, minX), maxX)

        let belowY = selectionRect.minY - toolbarHeight - gap
        let aboveY = selectionRect.maxY + gap
        let y: CGFloat
        if belowY >= screen.visibleFrame.minY + margin {
            y = belowY
        } else if aboveY + toolbarHeight <= screen.visibleFrame.maxY - margin {
            y = aboveY
        } else {
            y = max(screen.visibleFrame.minY + margin, selectionRect.minY + margin)
        }

        return CGRect(x: x, y: y, width: toolbarWidth, height: toolbarHeight)
    }

    private enum SelectionUpdatePhase {
        case live
        case final
    }

    private static func pixelAligned(_ rect: CGRect) -> CGRect {
        let std = rect.standardized
        return CGRect(
            x: std.origin.x.rounded(),
            y: std.origin.y.rounded(),
            width: max(1, std.size.width.rounded()),
            height: max(1, std.size.height.rounded())
        )
    }

    private func updateSelection(_ selectionRect: CGRect, phase: SelectionUpdatePhase = .final) {
        let moved = CaptureSelectionGeometry.move(
            Self.pixelAligned(selectionRect),
            by: .zero,
            in: screenLocalBounds
        )
        screenLocalSelectionRect = moved
        selectionOverlayView?.setSelectionRect(moved)
        updateToolbarState()
        let isLive = phase == .live
        layoutChrome(animated: false)
        // Because the annotation canvas is transparent over the stationary freeze
        // window, when no annotations exist yet we don't need to re-crop the
        // frozen image on every mouseDragged tick — sync once cleanly on mouseUp.
        if !isLive || (annotationOverlay?.hasAnnotations == true) {
            updateAnnotationOverlayIfPossible(isLive: isLive)
        }
        updateSelectionMouseHandling()
    }

    private func updateToolbarState() {
        toolbarState.width = max(1, Int(screenLocalSelectionRect.width.rounded()))
        toolbarState.height = max(1, Int(screenLocalSelectionRect.height.rounded()))
    }

    private func applyPreset(_ preset: CapturePreset) {
        activePreset = preset
        toolbarState.activePreset = preset
        selectionOverlayView?.setActivePreset(preset)

        let fittedRect = fittedSelectionRect(for: preset)
        screenLocalSelectionRect = fittedRect
        selectionOverlayView?.setSelectionRect(fittedRect)
        updateToolbarState()
        layoutChrome(animated: false)
        updateAnnotationOverlayIfPossible(isLive: false)
        onPresetChanged?(preset)
    }

    private func layoutChrome(animated: Bool) {
        toolbarWindow?.contentView?.layoutSubtreeIfNeeded()
        let measured = toolbarWindow?.contentView?.fittingSize
        let frame = toolbarFrame(for: globalSelectionRect, measuredSize: measured)
        toolbarWindow?.setFrame(frame, display: true)
        annotationOverlay?.repositionToolbar(
            selectionRect: screenLocalSelectionRect,
            avoidingFrame: toolbarWindow?.frame,
            animated: false
        )
    }

    private func handleAnnotationToolChanged() {
        updateSelectionMouseHandling()
        if let selectionOverlayView, let window = selectionOverlayView.window {
            window.invalidateCursorRects(for: selectionOverlayView)
        }
    }

    private func showAnnotationOverlayIfPossible() {
        guard let sourceImage = croppedFrozenImage(for: screenLocalSelectionRect) else { return }
        let overlay = CaptureAllInOneAnnotationOverlay(screen: screen)
        overlay.onToolChanged = { [weak self] in
            self?.handleAnnotationToolChanged()
        }
        overlay.onDoubleClickConfirm = { [weak self] in
            self?.performCopyAction()
        }
        annotationOverlay = overlay
        overlay.show(
            sourceImage: sourceImage,
            selectionRect: screenLocalSelectionRect,
            avoidingFrame: toolbarWindow?.frame
        )
        handleAnnotationToolChanged()
    }

    private func updateAnnotationOverlayIfPossible(isLive: Bool) {
        guard let sourceImage = croppedFrozenImage(for: screenLocalSelectionRect) else { return }
        if annotationOverlay == nil {
            let overlay = CaptureAllInOneAnnotationOverlay(screen: screen)
            overlay.onToolChanged = { [weak self] in
                self?.handleAnnotationToolChanged()
            }
            overlay.onDoubleClickConfirm = { [weak self] in
                self?.performCopyAction()
            }
            annotationOverlay = overlay
            overlay.show(
                sourceImage: sourceImage,
                selectionRect: screenLocalSelectionRect,
                avoidingFrame: toolbarWindow?.frame
            )
            handleAnnotationToolChanged()
        } else {
            annotationOverlay?.update(
                sourceImage: sourceImage,
                selectionRect: screenLocalSelectionRect,
                avoidingFrame: toolbarWindow?.frame,
                isLive: isLive
            )
        }
    }

    private func shouldRefreshAnnotationOverlay(isLive: Bool) -> Bool {
        guard isLive else {
            lastLiveAnnotationUpdateTime = 0
            return true
        }

        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastLiveAnnotationUpdateTime >= 1.0 / 30.0 else {
            return false
        }
        lastLiveAnnotationUpdateTime = now
        return true
    }

    private func croppedFrozenImage(for selectionRect: CGRect) -> CGImage? {
        guard let frozenImage else { return nil }
        let cropRect = CaptureDisplayGeometry.frozenImageCropRect(
            screenLocalRect: selectionRect,
            screenSize: screen.frame.size,
            imageSize: CGSize(width: frozenImage.width, height: frozenImage.height)
        )
        guard !cropRect.isEmpty else { return nil }
        return frozenImage.cropping(to: cropRect)
    }

    private func fittedSelectionRect(for preset: CapturePreset) -> CGRect {
        if let fixedSize = preset.fixedPixelSize {
            return CaptureSelectionGeometry.fixedSize(
                CGSize(width: fixedSize.width, height: fixedSize.height),
                centeredAt: CGPoint(x: screenLocalSelectionRect.midX, y: screenLocalSelectionRect.midY),
                in: screenLocalBounds
            )
        }

        if let ratio = preset.ratio {
            return CaptureSelectionGeometry.fit(
                screenLocalSelectionRect,
                aspectRatio: ratio,
                in: screenLocalBounds,
                minSize: Self.minimumSelectionSize
            )
        }

        return CaptureSelectionGeometry.move(
            screenLocalSelectionRect,
            by: .zero,
            in: screenLocalBounds
        )
    }

    private func performCopyAction() {
        guard !isPerformingCopyAction else { return }
        isPerformingCopyAction = true
        if let annotationOverlay {
            annotationOverlay.renderImage(afterCommit: { [weak self] rendered in
                guard let self else { return }
                if let rendered {
                    self.onCopyRendered?(rendered, self.screenLocalSelectionRect)
                } else {
                    self.onCopy?(self.screenLocalSelectionRect)
                }
            })
        } else {
            onCopy?(screenLocalSelectionRect)
        }
    }

    private func performSaveAction() {
        if let annotationOverlay {
            annotationOverlay.renderImage(afterCommit: { [weak self] rendered in
                guard let self else { return }
                if let rendered {
                    self.onSaveRendered?(rendered, self.screenLocalSelectionRect)
                } else {
                    self.onSave?(self.screenLocalSelectionRect)
                }
            })
        } else {
            onSave?(screenLocalSelectionRect)
        }
    }

    private func performPinAction() {
        if let annotationOverlay {
            annotationOverlay.renderImage(afterCommit: { [weak self] rendered in
                guard let self else { return }
                if let rendered {
                    self.onPinRendered?(rendered, self.screenLocalSelectionRect)
                } else {
                    self.onPin?(self.screenLocalSelectionRect)
                }
            })
        } else {
            onPin?(screenLocalSelectionRect)
        }
    }

    private func installKeyboardMonitor() {
        if AXIsProcessTrusted() {
            globalEscMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard event.keyCode == 53 else { return }
                Task { @MainActor in
                    guard let self else { return }
                    if self.annotationOverlay?.isEditingText == true {
                        self.annotationOverlay?.commitTextEditing()
                    } else {
                        self.onCancel?()
                    }
                }
            }
        }
        localEscMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            self?.handleKeyboardEvent(event)
        }
        // The toolbar panel can be key while the selection is being dragged, so
        // route flags changes to the selection view here too. Double delivery
        // (view + monitor) is a no-op.
        localFlagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.selectionOverlayView?.handleFlagsChanged(event)
            return event
        }
    }

    private func removeKeyboardMonitor() {
        if let globalEscMonitor {
            NSEvent.removeMonitor(globalEscMonitor)
            self.globalEscMonitor = nil
        }
        if let localEscMonitor {
            NSEvent.removeMonitor(localEscMonitor)
            self.localEscMonitor = nil
        }
        if let localFlagsMonitor {
            NSEvent.removeMonitor(localFlagsMonitor)
            self.localFlagsMonitor = nil
        }
    }

    private func handleKeyboardEvent(_ event: NSEvent) -> NSEvent? {
        if annotationOverlay?.isEditingText != true,
           selectionOverlayView?.handleCenterLockKeyEvent(event) == true {
            return nil
        }
        if event.keyCode == 49, let selectionOverlayView {
            let held = event.type == .keyDown
                && annotationOverlay?.isEditingText != true
                && event.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty
            guard held || selectionOverlayView.isSpaceHeld else { return event }
            selectionOverlayView.isSpaceHeld = held
            updateSelectionMouseHandling()
            return nil
        }
        guard event.type == .keyDown else { return event }
        if event.keyCode == 53 {
            if annotationOverlay?.isEditingText == true {
                if NSApp.keyWindow?.firstResponder is NSTextView {
                    return event
                }
                annotationOverlay?.commitTextEditing()
                return nil
            }
            onCancel?()
            return nil
        }

        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])

        // Arrow-key fine nudge: 1pt (or 10pt with Shift) when not editing text
        // and no annotation object is selected.
        if (modifiers.isEmpty || modifiers == .shift),
           annotationOverlay?.isEditingText != true,
           annotationOverlay?.hasSelectedAnnotationObject != true {
            let step: CGFloat = modifiers == .shift ? 10 : 1
            let delta: CGVector? = switch event.keyCode {
            case 123: CGVector(dx: -step, dy: 0) // Left
            case 124: CGVector(dx: step, dy: 0)  // Right
            case 125: CGVector(dx: 0, dy: -step) // Down
            case 126: CGVector(dx: 0, dy: step)  // Up
            default: nil
            }
            if let delta {
                let moved = CaptureSelectionGeometry.move(
                    screenLocalSelectionRect,
                    by: delta,
                    in: screenLocalBounds
                )
                selectionOverlayView?.setSelectionRect(moved)
                updateSelection(moved, phase: .final)
                return nil
            }
        }

        if modifiers.isEmpty, event.keyCode == 36 || event.keyCode == 76 {
            guard let annotationOverlay, !annotationOverlay.isEditingText else { return event }
            performCopyAction()
            return nil
        }

        if modifiers == [.command, .shift], event.keyCode == 8 {
            if event.isInjectedCopyShortcut { return nil }
            performCopyAction()
            return nil
        }

        guard modifiers.contains(.command) else { return event }

        // Prefer annotation-object clipboard when a canvas object is selected.
        // ⌘C returns false when nothing is selected so we can fall back below.
        if annotationOverlay?.performAnnotationClipboardShortcut(with: event) == true {
            return nil
        }

        guard modifiers == .command else { return event }

        switch event.charactersIgnoringModifiers?.lowercased() {
        case "c":
            if event.isInjectedCopyShortcut { return nil }
            // Fall back to copy-image-and-close when no annotation object is
            // selected. While editing text, leave ⌘C to the native text field.
            if annotationOverlay?.isEditingText == true {
                return event
            }
            performCopyAction()
            return nil
        case "s":
            performSaveAction()
            return nil
        case "p":
            performPinAction()
            return nil
        default:
            return event
        }
    }

    private func installSelectionMouseMonitorIfNeeded() {
        guard frozenImage != nil else { return }

        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDown, .leftMouseDragged, .leftMouseUp]
        globalSelectionMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] _ in
            Task { @MainActor in self?.updateSelectionMouseHandling() }
        }
        localSelectionMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            self?.updateSelectionMouseHandling()
            return event
        }
        updateSelectionMouseHandling()
    }

    private func removeSelectionMouseMonitor() {
        if let globalSelectionMouseMonitor {
            NSEvent.removeMonitor(globalSelectionMouseMonitor)
            self.globalSelectionMouseMonitor = nil
        }
        if let localSelectionMouseMonitor {
            NSEvent.removeMonitor(localSelectionMouseMonitor)
            self.localSelectionMouseMonitor = nil
        }
    }

    private func updateSelectionMouseHandling() {
        guard frozenImage != nil,
              let selectionOverlayWindow,
              let selectionOverlayView else {
            return
        }

        let mouseLocation = NSEvent.mouseLocation
        let screenLocalPoint = CGPoint(
            x: mouseLocation.x - screen.frame.minX,
            y: mouseLocation.y - screen.frame.minY
        )
        selectionOverlayWindow.ignoresMouseEvents = !selectionOverlayView.wantsMouseEvents(at: screenLocalPoint)
    }
}

private final class AllInOnePanel: NSPanel {
    var onEscape: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func keyDown(with event: NSEvent) {
        guard event.keyCode == 53 else {
            super.keyDown(with: event)
            return
        }

        onEscape?()
    }
}

private final class AllInOneToolbarHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .arrow)
    }

    override func mouseMoved(with event: NSEvent) {
        NSCursor.arrow.set()
        super.mouseMoved(with: event)
    }

    override func mouseEntered(with event: NSEvent) {
        NSCursor.arrow.set()
        super.mouseEntered(with: event)
    }
}

@MainActor
@Observable
private final class CaptureAllInOneToolbarState {
    var width: Int
    var height: Int
    let presets: [CapturePreset]
    var activePreset: CapturePreset
    let visibleActions: [CaptureToolbarAction]
    let overflowActions: [CaptureToolbarAction]
    let pinnedWorkflows: [CaptureWorkflow]

    var showsPresetMenu: Bool {
        presets.count > 1
    }

    var preferredHorizontalWidth: CGFloat {
        let buttonWidth: CGFloat = 36
        let gap: CGFloat = 4
        let horizontalPadding: CGFloat = 20

        let actionsWidth = CGFloat(visibleActions.count) * buttonWidth
            + CGFloat(max(0, visibleActions.count - 1)) * gap
        let workflowWidth: CGFloat = pinnedWorkflows.isEmpty ? 0 : (buttonWidth + gap)
        let presetWidth: CGFloat = showsPresetMenu ? (70 + 13) : 0
        let overflowWidth: CGFloat = overflowActions.isEmpty ? 0 : (buttonWidth + gap)
        let cancelSectionWidth: CGFloat = 13 + overflowWidth + buttonWidth

        return horizontalPadding + actionsWidth + workflowWidth + presetWidth + cancelSectionWidth
    }

    init(
        selectionRect: CGRect,
        presets: [CapturePreset],
        activePreset: CapturePreset,
        settings: AppSettings,
        pinnedWorkflows: [CaptureWorkflow] = []
    ) {
        self.width = max(1, Int(selectionRect.width.rounded()))
        self.height = max(1, Int(selectionRect.height.rounded()))
        self.presets = presets
        self.activePreset = activePreset
        self.visibleActions = settings.visibleCaptureToolbarActions
        self.overflowActions = settings.overflowCaptureToolbarActions
        self.pinnedWorkflows = pinnedWorkflows
    }
}

private struct CaptureAllInOneToolbarView: View {
    private enum HoverTarget: Hashable {
        case action(CaptureToolbarAction)
        case workflow
        case overflow
        case cancel
    }

    let state: CaptureAllInOneToolbarState
    let onAction: (CaptureToolbarAction) -> Void
    let onPresetSelected: (CapturePreset) -> Void
    let onWorkflowSelected: (CaptureWorkflow) -> Void
    let onCancel: () -> Void

    @State private var hovered: HoverTarget?

    var body: some View {
        HStack(spacing: 4) {
            ForEach(state.visibleActions) { action in
                actionButton(action)
            }

            if !state.pinnedWorkflows.isEmpty {
                workflowMenu
            }

            if state.showsPresetMenu {
                divider
                presetMenu
            }

            divider

            if !state.overflowActions.isEmpty {
                overflowMenu
            }

            cancelButton
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .fixedSize()
        .liquidGlassToolbar(cornerRadius: 14)
        .environment(\.colorScheme, .dark)
        .onHover { hovering in
            if hovering {
                NSCursor.arrow.set()
            }
        }
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.14))
            .frame(width: 1, height: 22)
            .padding(.horizontal, 4)
    }

    private var workflowMenu: some View {
        let isHovered = hovered == .workflow
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return Menu {
            ForEach(state.pinnedWorkflows) { workflow in
                Button {
                    FloatingTooltipController.shared.hide()
                    onWorkflowSelected(workflow)
                } label: {
                    Label(workflow.name, systemImage: workflow.icon)
                }
            }
        } label: {
            Image(systemName: "flowchart.fill")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(isHovered ? DesignTokens.primaryHover : Color.white.opacity(0.84))
                .frame(width: 36, height: 32)
                .background(isHovered ? DesignTokens.primary.opacity(0.22) : Color.clear, in: shape)
                .overlay(
                    shape.stroke(isHovered ? DesignTokens.primary.opacity(0.36) : Color.clear, lineWidth: 0.5)
                )
                .contentShape(shape)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                hovered = hovering ? .workflow : nil
            }
        }
        .floatingTooltip(String(localized: "Run Workflow"), placement: .above)
    }

    private var presetMenu: some View {
        Menu {
            ForEach(state.presets) { preset in
                Button {
                    FloatingTooltipController.shared.hide()
                    onPresetSelected(preset)
                } label: {
                    if preset == state.activePreset {
                        Label(localizedPresetDisplayName(preset), systemImage: "checkmark")
                    } else {
                        Text(localizedPresetDisplayName(preset))
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(presetLabel)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.white.opacity(0.65))
            }
            .foregroundStyle(.white.opacity(0.90))
            .padding(.horizontal, 8)
            .frame(minWidth: 56, maxWidth: 70, minHeight: 32, maxHeight: 32)
            .background(Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Color.white.opacity(0.10), lineWidth: 0.5)
            )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .floatingTooltip(String(localized: "Capture preset"), placement: .above)
    }

    private var overflowMenu: some View {
        let isHovered = hovered == .overflow
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return Menu {
            ForEach(state.overflowActions) { action in
                Button {
                    FloatingTooltipController.shared.hide()
                    onAction(action)
                } label: {
                    Label(LocalizedStringKey(action.localizationKey), systemImage: action.systemImage)
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(isHovered ? .white : Color.white.opacity(0.80))
                .frame(width: 36, height: 32)
                .background(isHovered ? Color.white.opacity(0.14) : Color.clear, in: shape)
                .contentShape(shape)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                hovered = hovering ? .overflow : nil
            }
        }
        .floatingTooltip(String(localized: "More actions"), placement: .above)
    }

    private var cancelButton: some View {
        let isHovered = hovered == .cancel
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return Button {
            FloatingTooltipController.shared.hide()
            onCancel()
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(isHovered ? Color(red: 1.0, green: 0.50, blue: 0.50) : Color.white.opacity(0.76))
                .frame(width: 36, height: 32)
                .background(isHovered ? Color.red.opacity(0.24) : Color.clear, in: shape)
                .overlay(
                    shape.stroke(isHovered ? Color.red.opacity(0.32) : Color.clear, lineWidth: 0.5)
                )
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                hovered = hovering ? .cancel : nil
            }
        }
        .floatingTooltip(String(localized: "Cancel (Esc)"), placement: .above)
    }

    private func actionButton(_ action: CaptureToolbarAction) -> some View {
        let isHovered = hovered == .action(action)
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return Button {
            FloatingTooltipController.shared.hide()
            onAction(action)
        } label: {
            Group {
                if let textGlyph = action.compactTextGlyph {
                    Text(verbatim: textGlyph)
                        .font(.system(size: 13.5, weight: .bold))
                } else {
                    Image(systemName: action.systemImage)
                        .font(.system(size: 14.5, weight: .semibold))
                }
            }
            .foregroundStyle(actionForeground(action, isHovered: isHovered))
            .frame(width: 36, height: 32)
            .background(actionBackground(action, isHovered: isHovered), in: shape)
            .overlay(
                shape.stroke(actionBorder(action, isHovered: isHovered), lineWidth: 0.5)
            )
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                hovered = hovering ? .action(action) : nil
            }
        }
        .floatingTooltip(actionTooltipText(action), placement: .above)
    }

    private func actionForeground(_ action: CaptureToolbarAction, isHovered: Bool) -> Color {
        switch action {
        case .copy:
            return .white
        case .aiAssistant:
            return isHovered ? .white : Color(hex: 0xA78BFA)
        case .ocr:
            return isHovered ? Color(red: 0.76, green: 0.66, blue: 1.0) : Color.white.opacity(0.86)
        case .translate:
            return isHovered ? Color(red: 0.48, green: 0.76, blue: 1.0) : Color.white.opacity(0.86)
        case .qrCode:
            return isHovered ? Color(red: 0.36, green: 0.92, blue: 0.76) : Color.white.opacity(0.86)
        case .colorPicker:
            return isHovered ? Color(red: 0.44, green: 0.86, blue: 1.0) : Color.white.opacity(0.86)
        case .recording:
            return isHovered ? Color(red: 1.0, green: 0.48, blue: 0.50) : Color.white.opacity(0.86)
        default:
            return isHovered ? .white : Color.white.opacity(0.84)
        }
    }

    private func actionBackground(_ action: CaptureToolbarAction, isHovered: Bool) -> Color {
        switch action {
        case .copy:
            return isHovered
                ? Color(red: 0.16, green: 0.80, blue: 0.46)
                : Color(red: 0.13, green: 0.70, blue: 0.40)
        case .aiAssistant:
            return isHovered ? DesignTokens.primary.opacity(0.38) : DesignTokens.primary.opacity(0.16)
        case .ocr:
            return isHovered ? Color.purple.opacity(0.24) : Color.clear
        case .translate:
            return isHovered ? Color.blue.opacity(0.24) : Color.clear
        case .qrCode:
            return isHovered ? Color.mint.opacity(0.22) : Color.clear
        case .colorPicker:
            return isHovered ? Color.cyan.opacity(0.22) : Color.clear
        case .recording:
            return isHovered ? Color.red.opacity(0.24) : Color.clear
        default:
            return isHovered ? Color.white.opacity(0.14) : Color.clear
        }
    }

    private func actionBorder(_ action: CaptureToolbarAction, isHovered: Bool) -> Color {
        switch action {
        case .copy:
            return Color.white.opacity(0.26)
        case .aiAssistant:
            return isHovered ? DesignTokens.primaryHover.opacity(0.55) : DesignTokens.primary.opacity(0.28)
        case .ocr:
            return isHovered ? Color.purple.opacity(0.35) : Color.clear
        case .translate:
            return isHovered ? Color.blue.opacity(0.36) : Color.clear
        case .qrCode:
            return isHovered ? Color.mint.opacity(0.35) : Color.clear
        case .colorPicker:
            return isHovered ? Color.cyan.opacity(0.32) : Color.clear
        case .recording:
            return isHovered ? Color.red.opacity(0.35) : Color.clear
        default:
            return isHovered ? Color.white.opacity(0.12) : Color.clear
        }
    }

    private func actionTooltipText(_ action: CaptureToolbarAction) -> String {
        switch action {
        case .copy:
            return String(localized: "Copy selected area (⌘C · ⏎ · ⌘⇧C)")
        case .save:
            return String(localized: "Save selected area (⌘S)")
        case .pin:
            return String(localized: "Pin selected area (⌘P)")
        default:
            return String(localized: String.LocalizationValue(action.localizationKey))
        }
    }

    private var presetLabel: String {
        switch state.activePreset {
        case .freeform:
            return String(localized: "Free")
        case .aspectRatio(let width, let height, _):
            return "\(width):\(height)"
        case .fixedSize(let width, let height, let name):
            if let name, name.count <= 6 {
                return localizedPresetName(name)
            }
            return "\(width)x\(height)"
        }
    }

    private func localizedPresetDisplayName(_ preset: CapturePreset) -> String {
        switch preset {
        case .freeform:
            return String(localized: "Free")
        case .aspectRatio(let width, let height, let name):
            let ratio = "\(width):\(height)"
            if let name {
                return "\(ratio) (\(localizedPresetName(name)))"
            }
            return ratio
        case .fixedSize(let width, let height, let name):
            let size = "\(width) x \(height)"
            if let name {
                return "\(size) (\(localizedPresetName(name)))"
            }
            return size
        }
    }

    private func localizedPresetName(_ name: String) -> String {
        switch name {
        case "Square":
            return String(localized: "Square")
        default:
            return name
        }
    }
}

/// Internal rather than file-private so interaction tests can drive its
/// mouse/flags handling directly.
final class AllInOneSelectionOverlayView: NSView {
    var onSelectionPreviewChanged: ((CGRect) -> Void)?
    var onSelectionChanged: ((CGRect) -> Void)?
    var onDoubleClickCopy: (() -> Void)?
    var onCancel: (() -> Void)?
    var passesThroughSelectionBody = false {
        didSet { window?.invalidateCursorRects(for: self) }
    }
    /// Optional predicate consulted when `passesThroughSelectionBody` is true:
    /// returns `true` when dragging inside the selection body at the given point
    /// should move the selection box (e.g. Select tool over empty canvas).
    var shouldAllowBodyMoveAtPoint: ((CGPoint) -> Bool)?

    private enum DragOperation {
        case none
        case move(startRect: CGRect, startPoint: CGPoint)
        case resize(handle: CaptureSelectionResizeHandle, startRect: CGRect)
        case create(startPoint: CGPoint)
    }

    private var selectionRect: CGRect {
        didSet {
            needsDisplay = true
            window?.invalidateCursorRects(for: self)
            updateAccessibilityValue(postNotification: true)
        }
    }
    private let minSelectionSize: CGSize
    private var activePreset: CapturePreset
    private let hitSlop: CGFloat = 26
    /// Resize hot-zone reach while annotating (`passesThroughSelectionBody`).
    /// The inner reach stays thin so a drag starting near—but inside—the edge
    /// begins an annotation instead of a resize; it still covers the 3.5pt
    /// inner radius of the drawn handle dots so clicking a visible handle
    /// always resizes. The outer reach stays generous because nothing outside
    /// the selection competes for those points.
    private let annotationInnerHitSlop: CGFloat = 4
    private let annotationOuterHitSlop: CGFloat = 12
    private var dragOperation: DragOperation = .none
    /// Holding Space lets a drag inside the selection move it, even while annotating.
    var isSpaceHeld = false {
        didSet {
            guard isSpaceHeld != oldValue else { return }
            window?.invalidateCursorRects(for: self)
            if let window {
                updateCursor(for: convert(window.mouseLocationOutsideOfEventStream, from: nil))
            }
        }
    }
    private var trackingArea: NSTrackingArea?
    /// Whether Shift is currently held, locking the drag to a 1:1 square.
    private var squareLock = false
    /// Whether the configurable extra key (default C) is held.
    private var centerLockKeyHeld = false
    /// Extra key that, with Shift, grows a create-drag from the click center.
    var squareCenterLockShortcut = SquareCenterLockShortcut.default
    /// Last pointer location during a drag, so a live Shift toggle can recompute.
    private var lastDragPoint: CGPoint = .zero

    init(
        frame: CGRect,
        selectionRect: CGRect,
        minSelectionSize: CGSize,
        activePreset: CapturePreset
    ) {
        self.selectionRect = selectionRect.standardized
        self.minSelectionSize = minSelectionSize
        self.activePreset = activePreset
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Selection size")
        updateAccessibilityValue(postNotification: false)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        if passesThroughSelectionBody,
           !wantsMouseEvents(at: point) {
            return nil
        }

        return super.hitTest(point)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(self)
    }

    func setSelectionRect(_ selectionRect: CGRect) {
        self.selectionRect = selectionRect.standardized
    }

    private func updateAccessibilityValue(postNotification: Bool) {
        setAccessibilityValue(CaptureSelectionChromeLayout.dimensionText(for: selectionRect.size))
        if postNotification {
            NSAccessibility.post(element: self, notification: .valueChanged)
        }
    }

    func setActivePreset(_ preset: CapturePreset) {
        activePreset = preset
        window?.invalidateCursorRects(for: self)
    }

    override func updateTrackingAreas() {
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }

        let trackingArea = NSTrackingArea(
            rect: bounds,
            options: [.activeAlways, .inVisibleRect, .mouseMoved, .mouseEnteredAndExited],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(trackingArea)
        self.trackingArea = trackingArea

        super.updateTrackingAreas()
    }

    override func resetCursorRects() {
        super.resetCursorRects()

        let rect = selectionRect.standardized
        guard rect.width > 0, rect.height > 0 else { return }

        if activePreset.isFixedSize {
            addCursorRect(rect, cursor: .openHand)
            return
        }

        // Match `hitTarget(at:)`: while annotating, the resize zones stay thin
        // inside the selection so they don't overlap the annotation area.
        let innerSlop = passesThroughSelectionBody ? annotationInnerHitSlop : hitSlop
        let outerSlop = passesThroughSelectionBody ? annotationOuterHitSlop : hitSlop
        let bandWidth = innerSlop + outerSlop
        let horizontalEdgeWidth = max(0, rect.width - innerSlop * 2)
        let verticalEdgeHeight = max(0, rect.height - innerSlop * 2)

        addCursorRect(
            CGRect(x: rect.minX - outerSlop, y: rect.maxY - innerSlop, width: bandWidth, height: bandWidth),
            cursor: AllInOneResizeCursor.topLeft
        )
        addCursorRect(
            CGRect(x: rect.maxX - innerSlop, y: rect.maxY - innerSlop, width: bandWidth, height: bandWidth),
            cursor: AllInOneResizeCursor.topRight
        )
        addCursorRect(
            CGRect(x: rect.maxX - innerSlop, y: rect.minY - outerSlop, width: bandWidth, height: bandWidth),
            cursor: AllInOneResizeCursor.bottomRight
        )
        addCursorRect(
            CGRect(x: rect.minX - outerSlop, y: rect.minY - outerSlop, width: bandWidth, height: bandWidth),
            cursor: AllInOneResizeCursor.bottomLeft
        )

        if horizontalEdgeWidth > 0 {
            addCursorRect(
                CGRect(x: rect.minX + innerSlop, y: rect.maxY - innerSlop, width: horizontalEdgeWidth, height: bandWidth),
                cursor: AllInOneResizeCursor.vertical
            )
            addCursorRect(
                CGRect(x: rect.minX + innerSlop, y: rect.minY - outerSlop, width: horizontalEdgeWidth, height: bandWidth),
                cursor: AllInOneResizeCursor.vertical
            )
        }

        if verticalEdgeHeight > 0 {
            addCursorRect(
                CGRect(x: rect.minX - outerSlop, y: rect.minY + innerSlop, width: bandWidth, height: verticalEdgeHeight),
                cursor: AllInOneResizeCursor.horizontal
            )
            addCursorRect(
                CGRect(x: rect.maxX - innerSlop, y: rect.minY + innerSlop, width: bandWidth, height: verticalEdgeHeight),
                cursor: AllInOneResizeCursor.horizontal
            )
        }

        let bodyRect = rect.insetBy(dx: innerSlop, dy: innerSlop)
        let allowsBodyMove = !passesThroughSelectionBody
            || isSpaceHeld
            || (shouldAllowBodyMoveAtPoint?(CGPoint(x: bodyRect.midX, y: bodyRect.midY)) ?? false)
        if allowsBodyMove, bodyRect.width > 0, bodyRect.height > 0 {
            addCursorRect(bodyRect, cursor: .openHand)
        }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)

        let point = convert(event.locationInWindow, from: nil)
        // Seed the pointer and Shift state before any early return (including
        // the fixed-size move path) so a Shift press that lands before the first
        // mouseDragged recomputes from this press point instead of `.zero` or the
        // previous drag's endpoint.
        lastDragPoint = point
        squareLock = event.modifierFlags.contains(.shift)
        centerLockKeyHeld = isCenterLockKeyPressed(alongside: event)

        let isPlainDoubleClick = event.clickCount == 2
            && !isSpaceHeld
            && event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty

        if let fixedSize = activePreset.fixedPixelSize {
            if hitTarget(at: point) != nil {
                if isPlainDoubleClick, let onDoubleClickCopy {
                    dragOperation = .none
                    onDoubleClickCopy()
                    return
                }
                dragOperation = .move(startRect: selectionRect, startPoint: point)
                NSCursor.closedHand.set()
                return
            }

            let fixedRect = CaptureSelectionGeometry.fixedSize(
                CGSize(width: fixedSize.width, height: fixedSize.height),
                centeredAt: point,
                in: bounds
            )
            selectionRect = fixedRect
            dragOperation = .move(startRect: fixedRect, startPoint: point)
            onSelectionPreviewChanged?(selectionRect)
            NSCursor.closedHand.set()
            return
        }

        switch hitTarget(at: point) {
        case .resize(let handle):
            dragOperation = .resize(handle: handle, startRect: selectionRect)
            cursor(for: .resize(handle), at: point).set()
        case .move:
            if isPlainDoubleClick, let onDoubleClickCopy {
                dragOperation = .none
                onDoubleClickCopy()
                return
            }
            dragOperation = .move(startRect: selectionRect, startPoint: point)
            NSCursor.closedHand.set()
        case nil:
            dragOperation = .create(startPoint: point)
            NSCursor.crosshair.set()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        lastDragPoint = point
        squareLock = event.modifierFlags.contains(.shift)
        updateSelectionForDrag(to: point)
    }

    override func flagsChanged(with event: NSEvent) {
        handleFlagsChanged(event)
        super.flagsChanged(with: event)
    }

    /// Holding or releasing Shift mid-drag re-runs the current drag against the
    /// last pointer location so the square lock engages/releases live. Shared
    /// entry for the view's `flagsChanged` and the window's local flags monitor,
    /// so the toggle lands even when this view is not first responder.
    func handleFlagsChanged(_ event: NSEvent) {
        let nextSquareLock = event.modifierFlags.contains(.shift)
        guard nextSquareLock != squareLock else { return }
        squareLock = nextSquareLock
        if case .none = dragOperation { return }
        updateSelectionForDrag(to: lastDragPoint)
    }

    /// Shared entry for key-down/up from the view and the window's local
    /// monitor. Returns `true` when the extra key was handled and should not
    /// propagate (so ⌘⇧C can still copy).
    @discardableResult
    func handleCenterLockKeyEvent(_ event: NSEvent) -> Bool {
        guard event.keyCode == squareCenterLockShortcut.keyCode, !event.isARepeat else {
            return false
        }

        if event.type == .keyUp {
            centerLockKeyHeld = false
            if case .create = dragOperation {
                updateSelectionForDrag(to: lastDragPoint)
            }
            return event.modifierFlags.contains(.shift) || isCreateDrag
        }

        if !event.modifierFlags.intersection([.command, .option, .control]).isEmpty {
            return false
        }

        let shouldConsume = event.modifierFlags.contains(.shift) || isCreateDrag
        guard shouldConsume else { return false }

        centerLockKeyHeld = true
        if case .create = dragOperation {
            updateSelectionForDrag(to: lastDragPoint)
        }
        return true
    }

    private var isCreateDrag: Bool {
        if case .create = dragOperation { return true }
        return false
    }

    private func isCenterLockKeyPressed(alongside event: NSEvent) -> Bool {
        event.modifierFlags.intersection([.command, .option, .control]).isEmpty
            && squareCenterLockShortcut.isHardwareKeyPressed
    }

    private var isCenterLocked: Bool {
        squareLock && centerLockKeyHeld
    }

    /// Applies the active drag operation for a pointer location, honoring the
    /// resolved aspect ratio (Shift locks to 1:1, otherwise the preset ratio).
    private func updateSelectionForDrag(to point: CGPoint) {
        let ratio = CaptureSelectionGeometry.selectionAspectRatio(
            presetRatio: activePreset.isFixedSize ? nil : activePreset.ratio,
            squareLock: squareLock
        )

        switch dragOperation {
        case .none:
            return
        case let .move(startRect, startPoint):
            selectionRect = CaptureSelectionGeometry.move(
                startRect,
                by: CGVector(dx: point.x - startPoint.x, dy: point.y - startPoint.y),
                in: bounds
            )
        case let .resize(handle, startRect):
            if let ratio {
                selectionRect = CaptureSelectionGeometry.resize(
                    startRect,
                    handle: handle,
                    to: point,
                    in: bounds,
                    minSize: minSelectionSize,
                    aspectRatio: ratio
                )
            } else {
                selectionRect = CaptureSelectionGeometry.resize(
                    startRect,
                    handle: handle,
                    to: point,
                    in: bounds,
                    minSize: minSelectionSize
                )
            }
        case let .create(startPoint):
            if let ratio {
                selectionRect = CaptureSelectionGeometry.rect(
                    from: startPoint,
                    to: point,
                    in: bounds,
                    minSize: minSelectionSize,
                    aspectRatio: ratio,
                    centered: isCenterLocked
                )
            } else {
                selectionRect = CaptureSelectionGeometry.rect(
                    from: startPoint,
                    to: point,
                    in: bounds,
                    minSize: minSelectionSize
                )
            }
        }

        onSelectionPreviewChanged?(selectionRect)
    }

    override func mouseUp(with event: NSEvent) {
        guard case .none = dragOperation else {
            dragOperation = .none
            onSelectionChanged?(selectionRect)
            updateCursor(for: convert(event.locationInWindow, from: nil))
            return
        }
    }

    override func mouseMoved(with event: NSEvent) {
        updateCursor(for: convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        NSCursor.arrow.set()
    }

    override func keyDown(with event: NSEvent) {
        if handleCenterLockKeyEvent(event) {
            return
        }
        guard event.keyCode == 53 else {
            super.keyDown(with: event)
            return
        }

        onCancel?()
    }

    override func keyUp(with event: NSEvent) {
        if handleCenterLockKeyEvent(event) {
            return
        }
        super.keyUp(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let rect = selectionRect.standardized

        context.saveGState()
        context.setFillColor(DesignTokens.selectionDimMaskNS.cgColor)
        context.fill(bounds)
        context.setBlendMode(.clear)
        context.fill(rect)
        context.restoreGState()

        drawSelectionBorder(in: context, rect: rect)
        drawDimensionHUD(in: context, selectionRect: rect)
        drawSelectionHandles(in: context, rect: rect)
    }

    private func updateCursor(for point: CGPoint) {
        guard wantsMouseEvents(at: point) else { return }

        if activePreset.isFixedSize {
            if selectionRect.contains(point) {
                NSCursor.openHand.set()
            } else {
                NSCursor.arrow.set()
            }
            return
        }

        cursor(
            for: hitTarget(at: point),
            at: point,
        ).set()
    }

    /// Hit test used by mouse handling, cursor feedback, and event pass-through.
    /// While annotating (`passesThroughSelectionBody`), the resize hot zone
    /// reaches only a few points inside the selection so near-edge drags can
    /// start an annotation; during initial selection the full `hitSlop` applies.
    private func hitTarget(at point: CGPoint) -> CaptureSelectionHitTarget? {
        if passesThroughSelectionBody {
            return CaptureSelectionGeometry.hitTarget(
                at: point,
                selectionRect: selectionRect,
                innerSlop: annotationInnerHitSlop,
                outerSlop: annotationOuterHitSlop
            )
        }
        return CaptureSelectionGeometry.hitTarget(
            at: point,
            selectionRect: selectionRect,
            hitSlop: hitSlop
        )
    }

    func wantsMouseEvents(at point: CGPoint) -> Bool {
        guard passesThroughSelectionBody else { return true }
        // Keep capturing for the whole gesture once a drag starts: the window's
        // ignoresMouseEvents is re-evaluated on every event, so without this a
        // pointer that strays from the edge mid-resize (min-size clamping,
        // aspect ratio, fast movement) would flip the window to click-through
        // and the drag would lose its mouseUp.
        if case .none = dragOperation {} else { return true }

        switch hitTarget(at: point) {
        case .resize:
            return true
        case .move:
            return isSpaceHeld || (shouldAllowBodyMoveAtPoint?(point) ?? false)
        case nil:
            return true
        }
    }

    private func cursor(for target: CaptureSelectionHitTarget?, at point: CGPoint) -> NSCursor {
        switch target {
        case .move:
            return .openHand
        case .resize(.left), .resize(.right):
            return AllInOneResizeCursor.horizontal
        case .resize(.top), .resize(.bottom):
            return AllInOneResizeCursor.vertical
        case .resize(.topLeft):
            return AllInOneResizeCursor.topLeft
        case .resize(.topRight):
            return AllInOneResizeCursor.topRight
        case .resize(.bottomRight):
            return AllInOneResizeCursor.bottomRight
        case .resize(.bottomLeft):
            return AllInOneResizeCursor.bottomLeft
        case nil:
            return .arrow
        }
    }

    private func drawSelectionBorder(in context: CGContext, rect: CGRect) {
        context.saveGState()
        // Outer dark halo for legibility on bright white pages
        context.setStrokeColor(NSColor.black.withAlphaComponent(0.45).cgColor)
        context.setLineWidth(3.0)
        context.stroke(rect)
        // Brand Indigo #818CF8 crisp border
        context.setStrokeColor(DesignTokens.selectionBorderNS.cgColor)
        context.setLineWidth(1.5)
        context.stroke(rect)
        // 1px translucent white inner hairline for contrast against dark/saturated backgrounds
        let innerRect = rect.insetBy(dx: 1.0, dy: 1.0)
        if innerRect.width > 4, innerRect.height > 4 {
            context.setStrokeColor(DesignTokens.selectionInnerStrokeNS.cgColor)
            context.setLineWidth(0.75)
            context.stroke(innerRect)
        }
        context.restoreGState()
    }

    private func drawSelectionHandles(in context: CGContext, rect: CGRect) {
        let handles = CaptureSelectionChromeLayout.visibleHandles(
            for: rect.size,
            isFixedSize: activePreset.isFixedSize
        )
        for handle in handles {
            let center = point(for: handle, in: rect)
            let handleRect = CGRect(x: center.x - 3.5, y: center.y - 3.5, width: 7, height: 7)

            context.saveGState()
            context.setShadow(
                offset: .zero,
                blur: 4,
                color: NSColor.black.withAlphaComponent(0.50).cgColor
            )
            context.setFillColor(NSColor.white.cgColor)
            context.setStrokeColor(DesignTokens.primaryNS.cgColor)
            context.setLineWidth(1.25)
            context.addEllipse(in: handleRect)
            context.drawPath(using: .fillStroke)
            context.restoreGState()
        }
    }

    private func point(for handle: CaptureSelectionResizeHandle, in rect: CGRect) -> CGPoint {
        switch handle {
        case .topLeft:
            return CGPoint(x: rect.minX, y: rect.maxY)
        case .top:
            return CGPoint(x: rect.midX, y: rect.maxY)
        case .topRight:
            return CGPoint(x: rect.maxX, y: rect.maxY)
        case .right:
            return CGPoint(x: rect.maxX, y: rect.midY)
        case .bottomRight:
            return CGPoint(x: rect.maxX, y: rect.minY)
        case .bottom:
            return CGPoint(x: rect.midX, y: rect.minY)
        case .bottomLeft:
            return CGPoint(x: rect.minX, y: rect.minY)
        case .left:
            return CGPoint(x: rect.minX, y: rect.midY)
        }
    }

    private static func formattedAspectRatio(for size: CGSize) -> String? {
        let w = max(1, Int(size.width.rounded()))
        let h = max(1, Int(size.height.rounded()))
        guard w >= 8, h >= 8 else { return nil }
        let ratio = Double(w) / Double(h)
        let common: [(Double, String)] = [
            (1.0, "1:1"),
            (16.0 / 9.0, "16:9"),
            (16.0 / 10.0, "16:10"),
            (4.0 / 3.0, "4:3"),
            (3.0 / 2.0, "3:2"),
            (21.0 / 9.0, "21:9"),
            (9.0 / 16.0, "9:16"),
            (3.0 / 4.0, "3:4"),
            (2.0 / 3.0, "2:3"),
        ]
        for (target, label) in common {
            if abs(ratio - target) <= 0.025 {
                return label
            }
        }
        func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }
        let d = gcd(w, h)
        let rw = w / d
        let rh = h / d
        if rw <= 24 && rh <= 24 {
            return "\(rw):\(rh)"
        }
        return String(format: "%.2f:1", ratio)
    }

    private func drawDimensionHUD(in context: CGContext, selectionRect: CGRect) {
        let baseText = CaptureSelectionChromeLayout.dimensionText(for: selectionRect.size)
        let combined: String
        if let ratio = Self.formattedAspectRatio(for: selectionRect.size) {
            combined = "\(baseText) · \(ratio)"
        } else {
            combined = baseText
        }
        let text = combined as NSString
        let font = NSFont.safeMonospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.white,
        ]
        let textSize = text.size(withAttributes: attributes)
        let horizontalPadding: CGFloat = 8
        let verticalPadding: CGFloat = 5
        let hudSize = CGSize(
            width: textSize.width + horizontalPadding * 2,
            height: textSize.height + verticalPadding * 2
        )
        let origin = CaptureSelectionChromeLayout.dimensionHUDOrigin(
            selectionRect: selectionRect,
            hudSize: hudSize,
            in: bounds
        )
        let hudRect = CGRect(origin: origin, size: hudSize)
        let hudPath = CGPath(
            roundedRect: hudRect,
            cornerWidth: 6,
            cornerHeight: 6,
            transform: nil
        )

        context.saveGState()
        context.setFillColor(NSColor.black.withAlphaComponent(0.72).cgColor)
        context.addPath(hudPath)
        context.fillPath()
        context.setStrokeColor(NSColor.white.withAlphaComponent(0.18).cgColor)
        context.setLineWidth(0.5)
        context.addPath(hudPath)
        context.strokePath()
        context.restoreGState()

        text.draw(
            at: CGPoint(x: origin.x + horizontalPadding, y: origin.y + verticalPadding),
            withAttributes: attributes
        )
    }
}

@MainActor
private enum AllInOneResizeCursor {
    static let vertical = makeCursor(axis: CGVector(dx: 0, dy: 1))
    static let horizontal = makeCursor(axis: CGVector(dx: 1, dy: 0))
    static let topLeft = makeCursor(axis: CGVector(dx: -1, dy: 1))
    static let topRight = makeCursor(axis: CGVector(dx: 1, dy: 1))
    static let bottomRight = makeCursor(axis: CGVector(dx: 1, dy: -1))
    static let bottomLeft = makeCursor(axis: CGVector(dx: -1, dy: -1))

    private static func makeCursor(axis: CGVector) -> NSCursor {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size)
        image.lockFocus()

        drawCursorTriangles(
            center: CGPoint(x: size.width / 2, y: size.height / 2),
            axis: axis,
            color: NSColor.black.withAlphaComponent(0.70),
            lineWidth: 2.8
        )
        drawCursorTriangles(
            center: CGPoint(x: size.width / 2, y: size.height / 2),
            axis: axis,
            color: .white,
            lineWidth: 1.25
        )

        image.unlockFocus()
        return NSCursor(image: image, hotSpot: CGPoint(x: size.width / 2, y: size.height / 2))
    }

    private static func drawCursorTriangles(
        center: CGPoint,
        axis: CGVector,
        color: NSColor,
        lineWidth: CGFloat
    ) {
        let length = max(1, hypot(axis.dx, axis.dy))
        let ux = axis.dx / length
        let uy = axis.dy / length
        let px = -uy
        let py = ux
        let tipOffset: CGFloat = 6.2
        let baseOffset: CGFloat = 2.2
        let halfBase: CGFloat = 3.1
        let forward = CGPoint(x: center.x + ux * tipOffset, y: center.y + uy * tipOffset)
        let forwardBase = CGPoint(x: center.x + ux * baseOffset, y: center.y + uy * baseOffset)
        let backward = CGPoint(x: center.x - ux * tipOffset, y: center.y - uy * tipOffset)
        let backwardBase = CGPoint(x: center.x - ux * baseOffset, y: center.y - uy * baseOffset)

        color.setStroke()

        let path = NSBezierPath()
        path.lineJoinStyle = .round
        path.lineWidth = lineWidth

        path.move(to: forward)
        path.line(to: CGPoint(x: forwardBase.x + px * halfBase, y: forwardBase.y + py * halfBase))
        path.move(to: forward)
        path.line(to: CGPoint(x: forwardBase.x - px * halfBase, y: forwardBase.y - py * halfBase))
        path.move(to: backward)
        path.line(to: CGPoint(x: backwardBase.x + px * halfBase, y: backwardBase.y + py * halfBase))
        path.move(to: backward)
        path.line(to: CGPoint(x: backwardBase.x - px * halfBase, y: backwardBase.y - py * halfBase))
        path.stroke()
    }
}
