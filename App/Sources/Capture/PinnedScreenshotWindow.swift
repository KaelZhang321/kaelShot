// App/Sources/Capture/PinnedScreenshotWindow.swift
import AppKit
import CaptureKit

@MainActor
final class PinnedScreenshotWindow: NSPanel {
    let windowID = UUID()
    private let image: CGImage
    private let onCopy: () -> Void
    private let onSave: () -> Void
    private let onAnnotate: (() -> Void)?
    private let onOCR: (() -> Void)?
    let activatesAppWhenShown: Bool
    var onDidClose: (UUID) -> Void
    var onToggleLock: (() -> Void)? {
        didSet {
            contentView?.menu = makeContextMenu()
        }
    }
    private var screenshotView: PinnedScreenshotContentView!

    private let initialSize: NSSize
    private var currentScale: CGFloat = 1.0
    var preferredOpacity: CGFloat
    var onFrameChanged: ((CGRect) -> Void)?
    var onScaleChanged: ((Int) -> Void)?
    private var dragStartWindowOrigin: NSPoint?
    private var dragStartMouse: NSPoint?
    private var resizeStartFrame: NSRect?
    private var resizeStartMouse: NSPoint?
    private var isResizing = false

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(
        image: CGImage,
        anchorRect: CGRect?,
        activatesApp: Bool = true,
        cornerRadius: CGFloat = 8,
        defaultOpacity: CGFloat = 1.0,
        onCopy: @escaping () -> Void,
        onSave: @escaping () -> Void,
        onAnnotate: (() -> Void)? = nil,
        onOCR: (() -> Void)? = nil,
        onDidClose: @escaping (UUID) -> Void
    ) {
        self.image = image
        self.onCopy = onCopy
        self.onSave = onSave
        self.onAnnotate = onAnnotate
        self.onOCR = onOCR
        activatesAppWhenShown = activatesApp
        self.onDidClose = onDidClose
        self.preferredOpacity = min(max(defaultOpacity, 0.25), 1.0)

        let imageWidth = CGFloat(image.width)
        let imageHeight = CGFloat(image.height)
        let maxLongSide: CGFloat = 800
        let scale = min(1.0, maxLongSide / max(imageWidth, imageHeight))
        let width = max(100, imageWidth * scale)
        let height = max(100, imageHeight * scale)
        self.initialSize = NSSize(width: width, height: height)

        let screen = anchorRect
            .flatMap { anchor in NSScreen.screens.first(where: { $0.visibleFrame.intersects(anchor) }) }
            ?? NSScreen.main
            ?? NSScreen.screens.first!
        let visible = screen.visibleFrame
        let x = min(max(visible.midX - width / 2, visible.minX + 16), visible.maxX - width - 16)
        let y = min(max(visible.midY - height / 2, visible.minY + 16), visible.maxY - height - 16)

        super.init(
            contentRect: NSRect(x: x, y: y, width: width, height: height),
            styleMask: activatesApp ? [.borderless] : [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        level = .floating
        isOpaque = false
        backgroundColor = .clear
        alphaValue = preferredOpacity
        hasShadow = true
        hidesOnDeactivate = false
        isMovableByWindowBackground = false
        collectionBehavior = [.canJoinAllSpaces]
        contentAspectRatio = NSSize(width: image.width, height: image.height)

        let minScale = max(100 / imageWidth, 100 / imageHeight)
        minSize = NSSize(width: imageWidth * minScale, height: imageHeight * minScale)

        screenshotView = PinnedScreenshotContentView(
            image: image,
            frame: NSRect(origin: .zero, size: NSSize(width: width, height: height)),
            cornerRadius: cornerRadius
        )
        screenshotView.autoresizingMask = [.width, .height]
        contentView = screenshotView
        contentView?.menu = makeContextMenu()
    }

    func show() {
        if activatesAppWhenShown {
            makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        } else {
            orderFrontRegardless()
        }
    }

    override func cancelOperation(_ sender: Any?) {
        close()
    }

    override func keyDown(with event: NSEvent) {
        let hasCommand = event.modifierFlags.contains(.command)
        let key = event.charactersIgnoringModifiers?.lowercased()

        if event.keyCode == 53 {
            close()
        } else if hasCommand, event.keyCode == 13 || key == "w" {
            close()
        } else if hasCommand, key == "c" {
            onCopy()
        } else if hasCommand, key == "s" {
            onSave()
        } else if hasCommand, key == "0" {
            resetScale()
        } else if hasCommand, key == "=" || key == "+" {
            adjustScale(by: 1.1)
        } else if hasCommand, key == "-" {
            adjustScale(by: 1 / 1.1)
        } else {
            super.keyDown(with: event)
        }
    }

    override func close() {
        super.close()
        onDidClose(windowID)
    }

    private func makeContextMenu() -> NSMenu {
        let menu = NSMenu()

        let copyItem = NSMenuItem(title: String(localized: "Copy"), action: #selector(copyImage), keyEquivalent: "c")
        copyItem.target = self
        menu.addItem(copyItem)

        let saveItem = NSMenuItem(title: String(localized: "Save"), action: #selector(saveImage), keyEquivalent: "s")
        saveItem.target = self
        menu.addItem(saveItem)

        if onAnnotate != nil || onOCR != nil {
            menu.addItem(.separator())
        }

        if onAnnotate != nil {
            let annotateItem = NSMenuItem(title: String(localized: "Annotate"), action: #selector(annotateImage), keyEquivalent: "")
            annotateItem.target = self
            menu.addItem(annotateItem)
        }

        if onOCR != nil {
            let ocrItem = NSMenuItem(title: String(localized: "Recognize Text (OCR)"), action: #selector(recognizeText), keyEquivalent: "")
            ocrItem.target = self
            menu.addItem(ocrItem)
        }

        menu.addItem(.separator())

        let resetZoomItem = NSMenuItem(title: String(localized: "Reset Size (100%)"), action: #selector(resetScaleAction), keyEquivalent: "0")
        resetZoomItem.target = self
        menu.addItem(resetZoomItem)

        let opacityMenu = NSMenu()
        [1.0, 0.85, 0.75, 0.5, 0.3].forEach { value in
            let title = "\(Int((value * 100).rounded()))%"
            let item = NSMenuItem(title: title, action: #selector(setOpacity(_:)), keyEquivalent: "")
            item.representedObject = value
            item.target = self
            item.state = abs(preferredOpacity - value) < 0.03 ? .on : .off
            opacityMenu.addItem(item)
        }

        let opacityItem = NSMenuItem(title: String(localized: "Opacity"), action: nil, keyEquivalent: "")
        menu.addItem(opacityItem)
        menu.setSubmenu(opacityMenu, for: opacityItem)

        if onToggleLock != nil {
            let lockItem = NSMenuItem(title: String(localized: "Toggle Click-Through Lock"), action: #selector(toggleLockAction), keyEquivalent: "")
            lockItem.target = self
            menu.addItem(lockItem)
        }

        menu.addItem(.separator())

        let closeItem = NSMenuItem(title: String(localized: "Close"), action: #selector(closeWindow), keyEquivalent: "w")
        closeItem.target = self
        menu.addItem(closeItem)
        return menu
    }

    @objc private func copyImage() { onCopy() }
    @objc private func saveImage() { onSave() }
    @objc private func annotateImage() { onAnnotate?() }
    @objc private func recognizeText() { onOCR?() }
    @objc private func resetScaleAction() { resetScale() }
    @objc private func toggleLockAction() { onToggleLock?() }
    @objc private func closeWindow() { close() }

    @objc private func setOpacity(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? Double else { return }
        preferredOpacity = value
        alphaValue = value
        contentView?.menu = makeContextMenu()
    }

    private var baseDisplayWidth: CGFloat {
        initialSize.width
    }

    func resetScale(animate: Bool = true) {
        let oldFrame = frame
        let newOrigin = NSPoint(
            x: oldFrame.midX - initialSize.width / 2,
            y: oldFrame.midY - initialSize.height / 2
        )
        setFrame(NSRect(origin: newOrigin, size: initialSize), display: true, animate: animate)
        currentScale = 1.0
        onFrameChanged?(frame)
        onScaleChanged?(100)
    }

    private func adjustScale(by factor: CGFloat, animate: Bool = true) {
        let oldFrame = frame
        let newWidth = min(max(120, oldFrame.width * factor), 2000)
        let aspect = CGFloat(image.height) / CGFloat(image.width)
        let newHeight = newWidth * aspect

        let newOrigin = NSPoint(
            x: oldFrame.midX - newWidth / 2,
            y: oldFrame.midY - newHeight / 2
        )

        setFrame(NSRect(origin: newOrigin, size: NSSize(width: newWidth, height: newHeight)), display: true, animate: animate)
        currentScale = newWidth / baseDisplayWidth
        onFrameChanged?(frame)
        onScaleChanged?(Int((currentScale * 100).rounded()))
    }

    override func magnify(with event: NSEvent) {
        let factor = max(0.5, min(1.5, 1.0 + event.magnification))
        guard abs(factor - 1.0) > 0.001 else { return }
        adjustScale(by: factor, animate: false)
    }

    override func scrollWheel(with event: NSEvent) {
        guard event.momentumPhase == [] else { return }
        guard let factor = ScrollZoomBehavior.scaleFactor(
            verticalDelta: event.scrollingDeltaY,
            horizontalDelta: event.scrollingDeltaX,
            hasPreciseDeltas: event.hasPreciseScrollingDeltas
        ) else {
            super.scrollWheel(with: event)
            return
        }

        adjustScale(by: factor, animate: false)
    }

    override func mouseDown(with event: NSEvent) {
        let localInWindow = event.locationInWindow
        let localInScreenshot = screenshotView.convert(localInWindow, from: nil)

        if screenshotView.isPointInResizeHandle(localInScreenshot) {
            isResizing = true
            resizeStartFrame = frame
            resizeStartMouse = NSEvent.mouseLocation
            return
        }

        dragStartWindowOrigin = frame.origin
        dragStartMouse = NSEvent.mouseLocation
    }

    override func mouseDragged(with event: NSEvent) {
        if isResizing,
           let startFrame = resizeStartFrame,
           let startMouse = resizeStartMouse {
            let currentMouse = NSEvent.mouseLocation
            let dx = currentMouse.x - startMouse.x
            let dy = startMouse.y - currentMouse.y
            let delta = max(dx, dy)

            let aspect = CGFloat(image.height) / CGFloat(image.width)
            let newWidth = min(max(160, startFrame.width + delta), 1400)
            let newHeight = newWidth * aspect
            let newFrame = NSRect(
                x: startFrame.minX,
                y: startFrame.maxY - newHeight,
                width: newWidth,
                height: newHeight
            )
            setFrame(newFrame, display: true)
            currentScale = newWidth / baseDisplayWidth
            onFrameChanged?(frame)
            onScaleChanged?(Int(currentScale * 100))
            return
        }

        if let startOrigin = dragStartWindowOrigin,
           let startMouse = dragStartMouse {
            let currentMouse = NSEvent.mouseLocation
            let dx = currentMouse.x - startMouse.x
            let dy = currentMouse.y - startMouse.y
            setFrameOrigin(NSPoint(x: startOrigin.x + dx, y: startOrigin.y + dy))
            onFrameChanged?(frame)
        }
    }

    override func mouseUp(with event: NSEvent) {
        isResizing = false
        resizeStartFrame = nil
        resizeStartMouse = nil
        dragStartWindowOrigin = nil
        dragStartMouse = nil
        super.mouseUp(with: event)
    }
}
