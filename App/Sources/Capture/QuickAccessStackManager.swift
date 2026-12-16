// App/Sources/Capture/QuickAccessStackManager.swift
import AppKit
import QuartzCore

/// Manages the lifecycle and per-screen vertical stacking of `QuickAccessWindow`
/// preview cards, plus temporary hiding during new screen captures.
@MainActor
final class QuickAccessStackManager {
    private let maxStackSize: Int
    private(set) var windows: [QuickAccessWindow] = []
    private var reopenLastClosed: (() -> Void)?
    private var previewWindow: QuickAccessPreviewWindow?

    init(maxStackSize: Int = 5) {
        self.maxStackSize = maxStackSize
    }

    var hasWindows: Bool { !windows.isEmpty }
    var canReopenLastClosed: Bool { reopenLastClosed != nil }

    var windowIDs: Set<CGWindowID> {
        Set(windows.map { CGWindowID($0.windowNumber) })
    }

    func appendAndPresent(_ window: QuickAccessWindow, from animationSourceFrame: NSRect?) {
        while windows.count >= maxStackSize {
            let oldest = windows.removeFirst()
            oldest.onDismissedUnused?()
            oldest.slideOffLeftAndClose()
        }
        windows.append(window)
        restack(excluding: window)
        window.show(from: animationSourceFrame)
    }

    func dismiss(_ window: QuickAccessWindow) {
        guard let idx = windows.firstIndex(where: { $0 === window }) else { return }
        windows.remove(at: idx)
        window.close()
        restack()
    }

    func rememberReopenHandler(_ handler: @escaping () -> Void) {
        reopenLastClosed = handler
    }

    func reopenLast() {
        let reopen = reopenLastClosed
        reopenLastClosed = nil
        reopen?()
    }

    func saveAll() {
        windows.forEach { $0.onSave?() }
    }

    func closeAll() {
        let current = windows
        windows = []
        current.forEach { $0.close() }
    }

    func openPreview(image: CGImage, anchorScreen: NSScreen?) {
        previewWindow?.close()
        let window = QuickAccessPreviewWindow(image: image, anchorScreen: anchorScreen)
        window.onClose = { [weak self, weak window] in
            guard let self, self.previewWindow === window else { return }
            self.previewWindow = nil
        }
        previewWindow = window
        window.show()
    }

    /// If the currently-focused Quick Access panel can handle Translate, fire it.
    @discardableResult
    func invokeTranslateIfKey() -> Bool {
        guard let key = NSApp.keyWindow as? QuickAccessWindow,
              windows.contains(where: { $0 === key }),
              let handler = key.onTranslate else {
            return false
        }
        handler()
        return true
    }

    /// Temporarily hides visible Quick Access cards during a capture operation
    /// without utility-window fade animations, then restores them immediately.
    func withVisibleHidden<T>(_ operation: () throws -> T) rethrows -> T {
        let visible = windows.filter(\.isVisible)
        guard !visible.isEmpty else {
            return try operation()
        }
        hideImmediately(visible)
        CATransaction.flush()
        Thread.sleep(forTimeInterval: 1.0 / 60.0)
        defer { visible.forEach { $0.orderFrontRegardless() } }
        return try operation()
    }

    func withVisibleHidden<T>(_ operation: @MainActor () async throws -> T) async rethrows -> T {
        let visible = windows.filter(\.isVisible)
        guard !visible.isEmpty else {
            return try await operation()
        }
        hideImmediately(visible)
        CATransaction.flush()
        try? await Task.sleep(for: .milliseconds(20))
        defer {
            visible
                .filter { candidate in windows.contains { $0 === candidate } }
                .forEach { $0.orderFrontRegardless() }
        }
        return try await operation()
    }

    private func hideImmediately(_ targets: [QuickAccessWindow]) {
        targets.forEach { window in
            let behavior = window.animationBehavior
            window.animationBehavior = .none
            window.orderOut(nil)
            window.animationBehavior = behavior
        }
    }

    private func restack(excluding skipAnimation: QuickAccessWindow? = nil) {
        var perScreen: [CGDirectDisplayID: [QuickAccessWindow]] = [:]
        for win in windows {
            perScreen[win.targetScreen.displayID, default: []].append(win)
        }
        for (_, screenWindows) in perScreen {
            for (index, win) in screenWindows.enumerated() {
                win.repositionForStack(
                    index: index,
                    count: screenWindows.count,
                    animated: win !== skipAnimation
                )
            }
        }
    }
}
