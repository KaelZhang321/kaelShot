import AppKit
import AnnotationKit
import CaptureKit
import OCRKit
import SharedKit
import SwiftUI

@MainActor
final class CaptureAllInOneAnnotationOverlay {
    private let screen: NSScreen
    private var canvasWindow: NSPanel?
    private var toolbarWindow: NSPanel?
    private var session: AllInOneAnnotationSession?
    private var currentSelectionRect: CGRect?

    /// Fired whenever the user switches annotation tools (e.g. to/from Select)
    /// so the selection overlay can update cursor & body-move pass-through immediately.
    var onToolChanged: (() -> Void)?
    /// Fired when the user double-clicks the annotation canvas to confirm/copy.
    var onDoubleClickConfirm: (() -> Void)?

    init(screen: NSScreen) {
        self.screen = screen
    }

    var isSelectToolActive: Bool {
        session?.currentTool == .select && session?.isEditingText != true
    }

    var hasSelectedAnnotationObject: Bool {
        session?.document.selectedObject != nil
    }

    var hasAnnotations: Bool {
        !(session?.document.objects.isEmpty ?? true)
    }

    /// Returns `true` when the user is in the Select (pointer) tool and the
    /// cursor is over empty canvas inside the selection (not over an existing
    /// annotation object or its resize handles), allowing them to drag/move the
    /// screenshot selection box directly.
    func allowsSelectionBodyMove(atScreenLocalPoint point: CGPoint) -> Bool {
        guard let session,
              let rect = currentSelectionRect,
              session.currentTool == .select,
              !session.isEditingText else {
            return false
        }

        // Convert screen-local bottom-left points to image-space top-left pixels.
        // `displayScale` is points-per-pixel (e.g. 0.5 on 2× Retina), so divide by it.
        let zoom = max(0.01, session.displayScale)
        let localX = point.x - rect.minX
        let localYFromTop = rect.maxY - point.y
        let imagePoint = CGPoint(x: localX / zoom, y: localYFromTop / zoom)
        let hitThreshold = max(10, 10 / zoom)

        if session.document.objectAt(point: imagePoint, threshold: hitThreshold) != nil {
            return false
        }

        // Keep clicks near any currently selected object's resize handles on the canvas
        if let selected = session.document.selectedObject {
            let handleMargin = 16 / zoom
            if selected.bounds.insetBy(dx: -handleMargin, dy: -handleMargin).contains(imagePoint) {
                return false
            }
        }

        return true
    }

    func show(sourceImage: CGImage, selectionRect: CGRect, avoidingFrame: CGRect?) {
        let session = AllInOneAnnotationSession(
            sourceImage: sourceImage,
            displayScale: displayScale(for: sourceImage, selectionRect: selectionRect)
        )
        session.displayScreen = screen
        session.onRequestCanvasFocus = { [weak self] in
            self?.focusCanvas()
        }
        session.onRequestToolbarFocus = { [weak self] in
            self?.focusToolbar()
        }
        session.onToolChanged = { [weak self] in
            self?.onToolChanged?()
        }
        session.onDoubleClickConfirm = { [weak self] in
            self?.onDoubleClickConfirm?()
        }
        session.onRequestToolbarLayout = { [weak self] in
            DispatchQueue.main.async {
                guard let self, let rect = self.currentSelectionRect else { return }
                self.repositionToolbar(selectionRect: rect, avoidingFrame: avoidingFrame, animated: false)
            }
        }
        session.availableWidth = selectionRect.width
        session.availableHeight = selectionRect.height
        self.session = session
        currentSelectionRect = selectionRect

        showCanvas(session: session, selectionRect: selectionRect)
        showToolbar(session: session, selectionRect: selectionRect, avoidingFrame: avoidingFrame)
    }

    func update(sourceImage: CGImage, selectionRect: CGRect, avoidingFrame: CGRect?, isLive: Bool = false) {
        let previousSelectionRect = currentSelectionRect
        if session == nil {
            let newSession = AllInOneAnnotationSession(
                sourceImage: sourceImage,
                displayScale: displayScale(for: sourceImage, selectionRect: selectionRect)
            )
            newSession.displayScreen = screen
            newSession.onRequestCanvasFocus = { [weak self] in
                self?.focusCanvas()
            }
            newSession.onRequestToolbarFocus = { [weak self] in
                self?.focusToolbar()
            }
            newSession.onToolChanged = { [weak self] in
                self?.onToolChanged?()
            }
            newSession.onDoubleClickConfirm = { [weak self] in
                self?.onDoubleClickConfirm?()
            }
            newSession.onRequestToolbarLayout = { [weak self] in
                DispatchQueue.main.async {
                    guard let self, let rect = self.currentSelectionRect else { return }
                    self.repositionToolbar(selectionRect: rect, avoidingFrame: avoidingFrame, animated: false)
                }
            }
            session = newSession
        }

        guard let session else { return }
        let isPureMove = previousSelectionRect.map {
            abs($0.width - selectionRect.width) < 0.5 && abs($0.height - selectionRect.height) < 0.5
        } ?? false
        let objectOffset = objectOffset(
            from: previousSelectionRect,
            to: selectionRect,
            sourceImage: session.sourceImage
        )
        let hasPixelateObjects = session.document.objects.contains { $0 is PixelateObject }
        if !isLive || !isPureMove || hasPixelateObjects {
            session.replaceSourceImage(
                sourceImage,
                displayScale: displayScale(for: sourceImage, selectionRect: selectionRect),
                objectOffset: objectOffset
            )
        }
        let wasCompact = session.usesCompactToolbar
        session.availableWidth = selectionRect.width
        session.availableHeight = selectionRect.height
        if wasCompact != session.usesCompactToolbar {
            session.showsOverflow = false
        }
        session.onRequestToolbarLayout = { [weak self] in
            DispatchQueue.main.async {
                guard let self, let rect = self.currentSelectionRect else { return }
                self.repositionToolbar(selectionRect: rect, avoidingFrame: avoidingFrame, animated: false)
            }
        }
        currentSelectionRect = selectionRect
        canvasWindow?.setFrame(
            canvasFrame(for: selectionRect),
            display: !isLive || !isPureMove || hasPixelateObjects
        )
        repositionToolbar(selectionRect: selectionRect, avoidingFrame: avoidingFrame, animated: false)
    }

    func close() {
        FloatingTooltipController.shared.hide()
        toolbarWindow?.close()
        toolbarWindow = nil
        canvasWindow?.close()
        canvasWindow = nil
        session = nil
        currentSelectionRect = nil
    }

    func renderImage(afterCommit completion: @escaping (CGImage?) -> Void) {
        guard let session else {
            completion(nil)
            return
        }
        session.renderImage(afterCommit: completion)
    }

    var isEditingText: Bool {
        session?.isEditingText ?? false
    }

    func commitTextEditing() {
        session?.commitEditingTrigger += 1
    }

    var annotationDocument: AnnotationDocument? {
        session?.document
    }

    func performAnnotationClipboardShortcut(with event: NSEvent) -> Bool {
        canvasWindow?.contentView?.layoutSubtreeIfNeeded()
        return canvasWindow?.routeAnnotationClipboardShortcutToCanvas(event) ?? false
    }

    private func showCanvas(session: AllInOneAnnotationSession, selectionRect: CGRect) {
        let panel = AllInOneAnnotationPanel(
            contentRect: canvasFrame(for: selectionRect),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .screenSaver + 1
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.acceptsMouseMovedEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]

        let hosting = AllInOneCanvasHostingView(rootView: AllInOneAnnotationCanvasView(
            session: session
        ))
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = hosting
        canvasWindow = panel
        panel.orderFrontRegardless()
        panel.makeKey()
    }

    private func showToolbar(session: AllInOneAnnotationSession, selectionRect: CGRect, avoidingFrame: CGRect?) {
        let hostingView = AllInOneAnnotationToolbarHostingView(
            rootView: AllInOneAnnotationToolbarView(session: session)
                .environment(\.locale, AppSettings().appLanguage.locale)
        )
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        hostingView.layer?.cornerRadius = AnnotationToolbarChrome.toolbarCornerRadius
        hostingView.layer?.cornerCurve = .continuous
        hostingView.layer?.masksToBounds = true
        hostingView.layoutSubtreeIfNeeded()

        let initialFrame = toolbarFrame(
            for: selectionRect,
            avoidingFrame: avoidingFrame,
            measuredSize: hostingView.fittingSize
        )
        let panel = AllInOneAnnotationPanel(
            contentRect: initialFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .screenSaver + 3
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.acceptsMouseMovedEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.contentView = hostingView

        toolbarWindow = panel
        panel.orderFrontRegardless()
    }

    func repositionToolbar(selectionRect: CGRect, avoidingFrame: CGRect?, animated: Bool) {
        guard let toolbarWindow else { return }
        toolbarWindow.contentView?.layoutSubtreeIfNeeded()
        let measured = toolbarWindow.contentView?.fittingSize
        let frame = toolbarFrame(
            for: selectionRect,
            avoidingFrame: avoidingFrame,
            measuredSize: measured
        )
        toolbarWindow.setFrame(frame, display: true)
    }

    private func focusCanvas() {
        guard let canvasWindow else { return }
        canvasWindow.makeKey()
        if let canvas = canvasWindow.contentView?.firstSubview(of: AnnotationCanvasNSView.self) {
            canvasWindow.makeFirstResponder(canvas)
        }
    }

    private func focusToolbar() {
        guard let toolbarWindow else { return }
        if !NSApp.isActive {
            NSApp.activate(ignoringOtherApps: true)
        }
        toolbarWindow.makeKey()
    }

    private func canvasFrame(for selectionRect: CGRect) -> CGRect {
        let inset: CGFloat = 2
        let rect = selectionRect.insetBy(dx: inset, dy: inset)
        return CGRect(
            x: screen.frame.minX + rect.minX,
            y: screen.frame.minY + rect.minY,
            width: max(1, rect.width),
            height: max(1, rect.height)
        )
    }

    private func toolbarFrame(
        for selectionRect: CGRect,
        avoidingFrame: CGRect?,
        measuredSize: CGSize? = nil
    ) -> CGRect {
        let margin: CGFloat = 12
        let gap: CGFloat = 10
        let globalRect = CGRect(
            x: screen.frame.minX + selectionRect.minX,
            y: screen.frame.minY + selectionRect.minY,
            width: selectionRect.width,
            height: selectionRect.height
        )

        let maxHeight = screen.visibleFrame.height - margin * 2
        let width: CGFloat
        let height: CGFloat
        if let measuredSize, measuredSize.width > 20, measuredSize.height > 20 {
            width = ceil(measuredSize.width)
            height = min(ceil(measuredSize.height), maxHeight)
        } else {
            width = 48
            let showsAllTools = (session?.showsOverflow ?? false) || globalRect.height >= 460
            let toolCount = showsAllTools ? AnnotationTool.allCases.count : 7
            let showsExpandToggle = globalRect.height < 460
            let rowsCount = toolCount + (showsExpandToggle ? 1 : 0) + 1 + 2
            let fallbackHeight = 16 + CGFloat(rowsCount) * 32 + CGFloat(max(0, rowsCount - 1)) * 3 + 26
            height = min(fallbackHeight, maxHeight)
        }

        let visible = screen.visibleFrame
        let preferredRightX = globalRect.maxX + gap
        let preferredLeftX = globalRect.minX - width - gap
        let x: CGFloat
        if preferredRightX + width <= visible.maxX - margin {
            x = preferredRightX
        } else if preferredLeftX >= visible.minX + margin {
            x = preferredLeftX
        } else {
            x = visible.maxX - width - margin
        }

        var y = min(
            max(globalRect.midY - height / 2, visible.minY + margin),
            visible.maxY - height - margin
        )

        var frame = CGRect(x: x, y: y, width: width, height: height)
        if let avoidingFrame {
            let inflated = avoidingFrame.insetBy(dx: -6, dy: -6)
            if frame.intersects(inflated) {
                let aboveY = avoidingFrame.maxY + gap
                if aboveY + height <= visible.maxY - margin {
                    y = aboveY
                } else {
                    let belowY = avoidingFrame.minY - gap - height
                    if belowY >= visible.minY + margin {
                        y = belowY
                    }
                }
                frame.origin.y = y
            }
        }
        return frame
    }

    private func displayScale(for image: CGImage, selectionRect: CGRect) -> CGFloat {
        // Use the display's exact backing scale factor so integer-rounded crop
        // dimensions never introduce fractional scaling wobble during moves.
        let backing = screen.backingScaleFactor
        if backing > 0 {
            return 1.0 / backing
        }
        return CaptureDisplayGeometry.displayScale(
            imageSize: CGSize(width: image.width, height: image.height),
            screenRect: selectionRect
        ) ?? 1
    }

    private func objectOffset(from oldRect: CGRect?, to newRect: CGRect, sourceImage: CGImage) -> CGSize {
        guard let oldRect else { return .zero }
        // When dragging/moving the selection region (size unchanged), keep
        // annotations fixed relative to the selection box so lines, rectangles,
        // ellipses, text, etc. move smoothly together with the dragged region.
        let isPureMove = abs(oldRect.width - newRect.width) < 0.5
            && abs(oldRect.height - newRect.height) < 0.5
        if isPureMove {
            return .zero
        }
        let zoom = max(0.01, displayScale(for: sourceImage, selectionRect: oldRect))
        // Convert screen-point delta into image-pixel delta (dividing by points-per-pixel).
        return CGSize(
            width: (oldRect.minX - newRect.minX) / zoom,
            height: (newRect.maxY - oldRect.maxY) / zoom
        )
    }
}

private final class AllInOneAnnotationPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private final class AllInOneCanvasHostingView<Content: View>: NSHostingView<Content> {
    override var isOpaque: Bool {
        get { false }
        set { }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        if let canvas = firstSubview(of: AnnotationCanvasNSView.self) {
            window?.makeFirstResponder(canvas)
        }
        super.mouseDown(with: event)
    }
}

private final class AllInOneAnnotationToolbarHostingView<Content: View>: NSHostingView<Content> {
    override var isOpaque: Bool {
        get { false }
        set { }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class AllInOneAnnotationSession: ObservableObject {
    @Published var sourceImage: CGImage
    @Published var displayScale: CGFloat
    @Published var currentTool: AnnotationTool
    @Published var currentColor: AnnotationColor
    @Published var filled: Bool
    @Published var textFillEnabled: Bool
    @Published var textOutlineEnabled: Bool
    @Published var textStrokeEnabled: Bool
    @Published var lineWidth: CGFloat
    @Published var textFontSize: CGFloat
    @Published var strokePattern: StrokePattern
    @Published var redactionMode: RedactionMode
    @Published var redactionShape: RedactionShape
    @Published var isEditingText = false
    @Published var refreshTrigger = 0
    @Published var commitEditingTrigger = 0
    @Published var textRegions: [CGRect] = []
    @Published var availableWidth: CGFloat = 0
    @Published var availableHeight: CGFloat = 0
    @Published var showsOverflow = false
    @Published var isSmartRedacting = false

    let document: AnnotationDocument
    private var toastWindow: ToastWindow?
    weak var displayScreen: NSScreen?
    var onRequestCanvasFocus: (() -> Void)?
    var onRequestToolbarFocus: (() -> Void)?
    var onRequestToolbarLayout: (() -> Void)?
    var onToolChanged: (() -> Void)?
    var onDoubleClickConfirm: (() -> Void)?

    private var savedLineWidth: Double {
        get { UserDefaults.standard.object(forKey: "annotationShapeWidth") as? Double ?? 3 }
        set { UserDefaults.standard.set(newValue, forKey: "annotationShapeWidth") }
    }

    init(sourceImage: CGImage, displayScale: CGFloat) {
        self.sourceImage = sourceImage
        self.displayScale = displayScale
        self.document = AnnotationDocument(imageSize: CGSize(width: sourceImage.width, height: sourceImage.height))
        self.currentTool = Self.storedTool()
        self.currentColor = Self.storedColor()
        self.filled = UserDefaults.standard.bool(forKey: "annotationFilled")
        self.textFillEnabled = UserDefaults.standard.bool(forKey: "annotationTextFillEnabled")
        self.textOutlineEnabled = UserDefaults.standard.bool(forKey: "annotationTextOutlineEnabled")
        self.textStrokeEnabled = Self.storedTextStrokeEnabled()
        self.lineWidth = Self.storedWidth(for: Self.storedTool())
        self.textFontSize = Self.storedTextFontSize()
        self.strokePattern = Self.storedStrokePattern()
        self.redactionMode = Self.storedRedactionMode()
        self.redactionShape = Self.storedRedactionShape()

        Task { [weak self] in
            guard let self else { return }
            if let regions = try? await OCRProcessFallback.recognize(
                image: sourceImage,
                level: .fast,
                detectURLs: false
            ) {
                self.textRegions = regions.map(\.boundingBox)
            }
        }
    }

    var currentStyle: AnnotationKit.StrokeStyle {
        AnnotationKit.StrokeStyle(
            color: currentColor,
            lineWidth: lineWidth,
            opacity: currentTool == .highlighter ? 0.35 : 1.0,
            filled: filled,
            pattern: strokePattern,
            arrowHead: ArrowHeadStyle(rawValue: UserDefaults.standard.string(forKey: "annotationArrowHead") ?? "") ?? .standard
        )
    }

    var isFontSizeMode: Bool {
        currentTool == .text || isEditingText
    }

    /// The toolbar slider edits the font size while text is in play, and the tool's width otherwise.
    var sliderValue: CGFloat {
        isFontSizeMode ? textFontSize : lineWidth
    }

    func setSliderValue(_ value: CGFloat) {
        if isFontSizeMode {
            textFontSize = value
            persistWidth(value, for: .text)
        } else {
            lineWidth = value
            persistWidth(value, for: currentTool)
            updateSelectedStyle()
        }
    }

    var textFillColor: AnnotationColor? {
        textFillEnabled ? .black : nil
    }

    var textOutlineColor: AnnotationColor? {
        textOutlineEnabled ? .white : nil
    }

    var textGlyphStrokeColor: AnnotationColor? {
        textStrokeEnabled ? .white : nil
    }

    var toolbarDensity: CaptureChromeDensity {
        CaptureChromeLayout.annotationDensity(for: availableWidth)
    }

    var usesCompactToolbar: Bool {
        toolbarDensity != .regular
    }

    var usesMiniToolbar: Bool {
        toolbarDensity == .mini
    }

    func replaceSourceImage(_ image: CGImage, displayScale: CGFloat, objectOffset: CGSize = .zero) {
        sourceImage = image
        self.displayScale = displayScale
        document.updateImageSizePreservingObjects(
            size: CGSize(width: image.width, height: image.height),
            objectOffset: objectOffset
        )
        refreshTrigger += 1
    }

    func switchTool(_ newTool: AnnotationTool) {
        if isEditingText {
            commitEditingTrigger += 1
        }
        document.clearSelection()
        if currentTool != .text {
            persistWidth(lineWidth, for: currentTool)
        }
        currentTool = newTool
        lineWidth = Self.storedWidth(for: newTool)
        UserDefaults.standard.set(newTool.rawValue, forKey: "annotationLastTool")
        onRequestCanvasFocus?()
        onToolChanged?()
    }

    func toggleOverflow() {
        guard availableHeight < 460 || usesCompactToolbar else { return }
        showsOverflow.toggle()
        onRequestToolbarLayout?()
    }

    func updateSelectedStyle() {
        if let obj = document.selectedObject {
            if let pixelate = obj as? PixelateObject {
                pixelate.blockSize = lineWidth
                pixelate.mode = redactionMode
                pixelate.style = currentStyle
            } else if let counter = obj as? CounterObject {
                counter.radius = lineWidth
                counter.style = AnnotationKit.StrokeStyle(
                    color: currentColor,
                    lineWidth: lineWidth,
                    filled: filled
                )
            } else if let text = obj as? TextObject {
                text.fillColor = textFillColor
                text.outlineColor = textOutlineColor
                text.glyphStrokeColor = textGlyphStrokeColor
                text.style = currentStyle
            } else {
                obj.style = currentStyle
            }
            refreshTrigger += 1
        }
    }

    private func renderedOutputImage() -> CGImage? {
        return AnnotationRenderer.render(sourceImage: sourceImage, objects: document.objects)
    }

    func renderImage(afterCommit completion: @escaping (CGImage?) -> Void) {
        commitEditingTrigger += 1
        DispatchQueue.main.async { [weak self] in
            completion(self?.renderedOutputImage())
        }
    }

    func markChanged() {
        refreshTrigger += 1
    }

    func persistWidth(_ width: CGFloat, for tool: AnnotationTool) {
        switch tool {
        case .pixelate:
            UserDefaults.standard.set(Double(width), forKey: "annotationBlockSize")
        case .counter:
            UserDefaults.standard.set(Double(width), forKey: "annotationCounterSize")
        case .highlighter:
            UserDefaults.standard.set(Double(width), forKey: "annotationHighlighterWidth")
        case .text:
            UserDefaults.standard.set(Double(width), forKey: "annotationTextFontSize")
        default:
            savedLineWidth = Double(width)
        }
    }

    private static func storedTool() -> AnnotationTool {
        if let raw = UserDefaults.standard.string(forKey: "annotationLastTool"),
           let tool = AnnotationTool(rawValue: raw) {
            return tool
        }
        return .arrow
    }

    private static func storedColor() -> AnnotationColor {
        if let raw = UserDefaults.standard.string(forKey: "annotationLastColor"),
           let color = AnnotationColor(rawValue: raw) {
            return color
        }
        return .red
    }

    private static func storedStrokePattern() -> StrokePattern {
        if let raw = UserDefaults.standard.string(forKey: "annotationStrokePattern"),
           let pattern = StrokePattern(rawValue: raw) {
            return pattern
        }
        return .solid
    }

    private static func storedRedactionMode() -> RedactionMode {
        let value = UserDefaults.standard.integer(forKey: "annotationRedactionMode")
        return RedactionMode(rawValue: value) ?? .pixelate
    }

    func runSmartPrivacyRedact(screen: NSScreen? = nil) {
        guard !isSmartRedacting else { return }
        isSmartRedacting = true
        let image = sourceImage
        let mode = redactionMode
        let blockSize = max(10, Self.storedWidth(for: .pixelate))
        let settings = AppSettings()
        let privacyOptions = PrivacyDetectionOptions.from(
            disabledKindRawValues: settings.privacyDisabledKinds,
            customKeywords: settings.privacyCustomKeywords
        )
        Task { @MainActor [weak self] in
            let findings = await PrivacyDetector.detect(in: image, options: privacyOptions)
            guard let self else { return }
            self.isSmartRedacting = false
            guard !findings.isEmpty else {
                self.showStatusToast(
                    String(localized: "No sensitive information detected"),
                    icon: "checkmark.shield",
                    color: .systemGreen,
                    screen: screen
                )
                return
            }
            let objects: [any AnnotationObject] = findings.map { finding in
                PixelateObject(rect: finding.boundingBox, blockSize: blockSize, mode: mode)
            }
            self.document.addObjects(objects)
            self.switchTool(.select)
            self.markChanged()
            let summary = PrivacyDetector.summaryText(for: findings)
            self.showStatusToast(
                String(localized: "Redacted \(findings.count) item(s): \(summary)"),
                icon: "eye.slash.fill",
                color: .systemIndigo,
                screen: screen
            )
        }
    }

    private func showStatusToast(_ message: String, icon: String, color: NSColor, screen: NSScreen?) {
        toastWindow?.orderOut(nil)
        toastWindow = ToastWindow(
            message: message,
            icon: icon,
            iconColor: color,
            screen: screen ?? displayScreen ?? NSScreen.main,
            level: .screenSaver + 5
        )
        toastWindow?.show()
    }

    private static func storedRedactionShape() -> RedactionShape {
        let value = UserDefaults.standard.integer(forKey: "annotationRedactionShape")
        return RedactionShape(rawValue: value) ?? .rectangle
    }

    private static func storedTextStrokeEnabled() -> Bool {
        UserDefaults.standard.object(forKey: "annotationTextStrokeEnabled") as? Bool ?? true
    }

    private static func storedTextFontSize() -> CGFloat {
        CGFloat(UserDefaults.standard.object(forKey: "annotationTextFontSize") as? Double ?? 48)
    }

    private static func storedWidth(for tool: AnnotationTool) -> CGFloat {
        switch tool {
        case .pixelate:
            return CGFloat(UserDefaults.standard.object(forKey: "annotationBlockSize") as? Double ?? 12)
        case .counter:
            return CGFloat(UserDefaults.standard.object(forKey: "annotationCounterSize") as? Double ?? 20)
        case .highlighter:
            return CGFloat(UserDefaults.standard.object(forKey: "annotationHighlighterWidth") as? Double ?? 20)
        case .text:
            return storedTextFontSize()
        default:
            return CGFloat(UserDefaults.standard.object(forKey: "annotationShapeWidth") as? Double ?? 3)
        }
    }
}

private struct AllInOneAnnotationCanvasView: View {
    @ObservedObject var session: AllInOneAnnotationSession

    var body: some View {
        AnnotationCanvasView(
            document: session.document,
            sourceImage: session.sourceImage,
            drawsSourceImageBackground: false,
            currentTool: session.currentTool,
            currentStyle: session.currentStyle,
            redactionMode: session.redactionMode,
            redactionShape: session.redactionShape,
            textFontSize: session.textFontSize,
            textFillColor: session.textFillColor,
            textOutlineColor: session.textOutlineColor,
            textGlyphStrokeColor: session.textGlyphStrokeColor,
            zoomScale: session.displayScale,
            refreshTrigger: session.refreshTrigger,
            textRegions: session.textRegions,
            commitEditingTrigger: session.commitEditingTrigger,
            onDocumentChanged: { session.markChanged() },
            onSwitchToSelect: {
                session.document.clearSelection()
                session.switchTool(.select)
            },
            onTextEditingStarted: { fontSize, hasFill, hasOutline, hasStroke in
                session.isEditingText = true
                session.textFillEnabled = hasFill
                session.textOutlineEnabled = hasOutline
                session.textStrokeEnabled = hasStroke
                if session.textFontSize != fontSize {
                    session.textFontSize = fontSize
                }
            },
            onTextEditingEnded: {
                session.isEditingText = false
                session.persistWidth(session.textFontSize, for: .text)
            },
            onDoubleClickConfirm: {
                session.onDoubleClickConfirm?()
            }
        )
        .background(Color.clear)
    }
}

private struct AllInOneAnnotationToolbarView: View {
    @ObservedObject var session: AllInOneAnnotationSession
    @State private var showsStylePopover = false
    @State private var isColorHovered = false

    private var isFontSizeMode: Bool {
        session.isFontSizeMode
    }

    private var showsAllTools: Bool {
        session.showsOverflow || session.availableHeight >= 460
    }

    private var showsExpandToggle: Bool {
        session.availableHeight < 460
    }

    private var visibleTools: [AnnotationTool] {
        if showsAllTools {
            return AnnotationTool.allCases
        }
        return [.select, .arrow, .rectangle, .ellipse, .text, .freehand, .pixelate]
    }

    var body: some View {
        VStack(spacing: 3) {
            ForEach(visibleTools, id: \.self) { tool in
                AnnotationToolbarToolButton(
                    tool: tool,
                    isActive: session.currentTool == tool,
                    tooltipPlacement: .leading,
                    action: { session.switchTool(tool) }
                )
            }

            if showsExpandToggle {
                AnnotationToolbarIconButton(
                    systemName: session.showsOverflow ? "chevron.up" : "ellipsis",
                    help: session.showsOverflow ? "Hide tools" : "More tools",
                    tooltipPlacement: .leading,
                    action: { session.toggleOverflow() }
                )
            }

            railDivider

            colorAndStyleButton

            AnnotationToolbarIconButton(
                systemName: session.isSmartRedacting ? "hourglass" : "shield.lefthalf.filled",
                help: "Smart Privacy Redact",
                isActive: session.isSmartRedacting,
                isEnabled: !session.isSmartRedacting,
                tooltipPlacement: .leading,
                action: {
                    session.runSmartPrivacyRedact()
                }
            )

            railDivider

            AnnotationToolbarIconButton(
                systemName: "arrow.uturn.backward",
                help: "Undo",
                isEnabled: session.document.canUndo,
                tooltipPlacement: .leading,
                action: {
                    if session.isEditingText {
                        session.commitEditingTrigger += 1
                    }
                    session.document.undo()
                    session.markChanged()
                }
            )

            AnnotationToolbarIconButton(
                systemName: "arrow.uturn.forward",
                help: "Redo",
                isEnabled: session.document.canRedo,
                tooltipPlacement: .leading,
                action: {
                    if session.isEditingText {
                        session.commitEditingTrigger += 1
                    }
                    session.document.redo()
                    session.markChanged()
                }
            )
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .fixedSize()
        .annotationToolbarSurface()
        .annotationToolShortcuts(
            currentTool: Binding(
                get: { session.currentTool },
                set: { session.switchTool($0) }
            ),
            isEnabled: !session.isEditingText
        )
    }

    private var railDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.14))
            .frame(width: 24, height: 1)
            .padding(.vertical, 3)
    }

    private var colorAndStyleButton: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return Button {
            FloatingTooltipController.shared.hide()
            session.onRequestToolbarFocus?()
            showsStylePopover.toggle()
        } label: {
            ZStack {
                Circle()
                    .fill(Color(cgColor: session.currentColor.cgColor))
                    .frame(width: 17, height: 17)
                    .overlay(
                        Circle()
                            .stroke(Color.white.opacity(0.85), lineWidth: 1.5)
                    )
                    .shadow(color: Color(cgColor: session.currentColor.cgColor).opacity(0.45), radius: 3)
            }
            .frame(width: 32, height: 30)
            .background(
                shape.fill(
                    showsStylePopover
                        ? Color.white.opacity(0.18)
                        : (isColorHovered ? Color.white.opacity(0.13) : Color.clear)
                )
            )
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isColorHovered = hovering
            }
        }
        .floatingTooltip(String(localized: "Color & Style"), placement: .leading)
        .popover(isPresented: $showsStylePopover, arrowEdge: .leading) {
            stylePopover
        }
    }

    private var stylePopover: some View {
        VStack(alignment: .leading, spacing: 12) {
            colorControls

            if !(session.currentTool == .pixelate && session.redactionMode == .solid) {
                HStack(spacing: 8) {
                    Slider(
                        value: Binding(
                            get: { session.sliderValue },
                            set: { session.setSliderValue($0) }
                        ),
                        in: AnnotationToolbarChrome.sizeRange(for: session.currentTool, isFontSizeMode: isFontSizeMode),
                        step: AnnotationToolbarChrome.sizeStep(for: session.currentTool, isFontSizeMode: isFontSizeMode)
                    )
                    .frame(width: 160)

                    Text(compactValueLabel)
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.86))
                        .frame(minWidth: 38, alignment: .trailing)
                }
            }

            if session.currentTool == .pixelate {
                HStack(spacing: 8) {
                    AnnotationToolbarRedactionModeControl(selection: Binding(
                        get: { session.redactionMode },
                        set: {
                            session.redactionMode = $0
                            UserDefaults.standard.set($0.rawValue, forKey: "annotationRedactionMode")
                            session.updateSelectedStyle()
                        }
                    ))
                    AnnotationToolbarRedactionShapeControl(selection: Binding(
                        get: { session.redactionShape },
                        set: {
                            session.redactionShape = $0
                            UserDefaults.standard.set($0.rawValue, forKey: "annotationRedactionShape")
                        }
                    ))
                }
            }

            if session.currentTool == .arrow || session.currentTool == .line {
                AnnotationToolbarStrokePatternControl(selection: Binding(
                    get: { session.strokePattern },
                    set: {
                        session.strokePattern = $0
                        UserDefaults.standard.set($0.rawValue, forKey: "annotationStrokePattern")
                        session.updateSelectedStyle()
                    }
                ))
            }

            if isFontSizeMode {
                AnnotationToolbarTextEffects(
                    fill: Binding(
                        get: { session.textFillEnabled },
                        set: {
                            session.textFillEnabled = $0
                            UserDefaults.standard.set($0, forKey: "annotationTextFillEnabled")
                            session.updateSelectedStyle()
                        }
                    ),
                    outline: Binding(
                        get: { session.textOutlineEnabled },
                        set: {
                            session.textOutlineEnabled = $0
                            UserDefaults.standard.set($0, forKey: "annotationTextOutlineEnabled")
                            session.updateSelectedStyle()
                        }
                    ),
                    trace: Binding(
                        get: { session.textStrokeEnabled },
                        set: {
                            session.textStrokeEnabled = $0
                            UserDefaults.standard.set($0, forKey: "annotationTextStrokeEnabled")
                            session.updateSelectedStyle()
                        }
                    )
                )
            }

            if AnnotationToolbarChrome.showsFillToggle(for: session.currentTool, isFontSizeMode: isFontSizeMode) {
                HStack(spacing: 8) {
                    AnnotationToolbarIconButton(
                        systemName: session.filled ? "square.fill" : "square",
                        help: "Fill Shape",
                        isActive: session.filled,
                        action: {
                            session.filled.toggle()
                            UserDefaults.standard.set(session.filled, forKey: "annotationFilled")
                            session.updateSelectedStyle()
                        }
                    )
                    Text("Fill Shape")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.86))
                }
            }
        }
        .padding(12)
        .environment(\.colorScheme, .dark)
    }

    private var colorControls: some View {
        AnnotationColorControls(
            currentColor: Binding(
                get: { session.currentColor },
                set: {
                    session.currentColor = $0
                    UserDefaults.standard.set($0.rawValue, forKey: "annotationLastColor")
                    session.updateSelectedStyle()
                }
            ),
            swatchSize: 17,
            selectedRingColor: .white
        )
    }

    private var compactValueLabel: String {
        if isFontSizeMode && session.currentTool != .pixelate {
            return "\(Int(session.textFontSize))pt"
        }
        return "\(Int(session.lineWidth))px"
    }
}
