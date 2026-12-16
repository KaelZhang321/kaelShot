// App/Sources/DesignSystem/FloatingTooltipController.swift
import AppKit
import SwiftUI

enum FloatingTooltipPlacement: Sendable {
    case above
    case below
    case leading
    case trailing
}

/// High-level floating tooltip HUD (`level = .screenSaver + 6`) designed for
/// `.nonactivatingPanel` capture overlays and toolbars where AppKit's built-in
/// `.help(...)` tooltip window either stays hidden behind `.screenSaver` panels
/// or fails to appear while the app is inactive.
@MainActor
final class FloatingTooltipController {
    static let shared = FloatingTooltipController()

    private var panel: NSPanel?
    private var hostingView: NSHostingView<FloatingTooltipContentView>?
    private var showWorkItem: DispatchWorkItem?
    private var currentOwnerToken: UUID?

    private init() {}

    func scheduleShow(
        text: String,
        anchorScreenRect: CGRect,
        placement: FloatingTooltipPlacement,
        ownerToken: UUID
    ) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !anchorScreenRect.isEmpty else { return }

        showWorkItem?.cancel()
        currentOwnerToken = ownerToken

        // Instant switch when moving between adjacent toolbar buttons;
        // short 120ms settle delay when entering fresh from outside.
        let delay: TimeInterval = (panel?.isVisible == true) ? 0.0 : 0.12
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.currentOwnerToken == ownerToken else { return }
                self.present(text: trimmed, anchorScreenRect: anchorScreenRect, placement: placement)
            }
        }
        showWorkItem = work
        if delay == 0 {
            work.perform()
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }

    func hide(ownerToken: UUID? = nil) {
        if let ownerToken, currentOwnerToken != ownerToken {
            return
        }
        showWorkItem?.cancel()
        showWorkItem = nil
        currentOwnerToken = nil
        panel?.orderOut(nil)
    }

    private func present(
        text: String,
        anchorScreenRect: CGRect,
        placement: FloatingTooltipPlacement
    ) {
        let content = FloatingTooltipContentView(text: text)
        if let hostingView {
            hostingView.rootView = content
        } else {
            let hosting = NSHostingView(rootView: content)
            hosting.wantsLayer = true
            hosting.layer?.backgroundColor = NSColor.clear.cgColor
            self.hostingView = hosting
        }

        guard let hostingView else { return }
        hostingView.layoutSubtreeIfNeeded()
        let measured = hostingView.fittingSize
        let size = CGSize(
            width: max(24, ceil(measured.width)),
            height: max(22, ceil(measured.height))
        )

        let screen = NSScreen.screens.first(where: { $0.frame.intersects(anchorScreenRect) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let bounds = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let frame = resolvedFrame(
            size: size,
            anchor: anchorScreenRect,
            placement: placement,
            within: bounds
        )

        if let panel {
            panel.setFrame(frame, display: true)
            panel.orderFrontRegardless()
        } else {
            let newPanel = NSPanel(
                contentRect: frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            newPanel.level = .screenSaver + 6
            newPanel.isOpaque = false
            newPanel.backgroundColor = .clear
            newPanel.hasShadow = true
            newPanel.ignoresMouseEvents = true
            newPanel.hidesOnDeactivate = false
            newPanel.isReleasedWhenClosed = false
            newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            newPanel.contentView = hostingView
            self.panel = newPanel
            newPanel.orderFrontRegardless()
        }
    }

    private func resolvedFrame(
        size: CGSize,
        anchor: CGRect,
        placement: FloatingTooltipPlacement,
        within bounds: CGRect
    ) -> CGRect {
        let gap: CGFloat = 8
        let margin: CGFloat = 8

        var x: CGFloat
        var y: CGFloat

        switch placement {
        case .above:
            x = anchor.midX - size.width / 2
            y = anchor.maxY + gap
            if y + size.height > bounds.maxY - margin {
                y = anchor.minY - gap - size.height
            }
        case .below:
            x = anchor.midX - size.width / 2
            y = anchor.minY - gap - size.height
            if y < bounds.minY + margin {
                y = anchor.maxY + gap
            }
        case .leading:
            x = anchor.minX - gap - size.width
            y = anchor.midY - size.height / 2
            if x < bounds.minX + margin {
                x = anchor.maxX + gap
            }
        case .trailing:
            x = anchor.maxX + gap
            y = anchor.midY - size.height / 2
            if x + size.width > bounds.maxX - margin {
                x = anchor.minX - gap - size.width
            }
        }

        x = min(max(x, bounds.minX + margin), bounds.maxX - margin - size.width)
        y = min(max(y, bounds.minY + margin), bounds.maxY - margin - size.height)
        return CGRect(origin: CGPoint(x: round(x), y: round(y)), size: size)
    }
}

private struct FloatingTooltipContentView: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Color.white.opacity(0.96))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color(hex: 0x1C1F27, alpha: 0.95))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(Color.white.opacity(0.14), lineWidth: 0.75)
            )
    }
}

/// Non-interactive AppKit tracking overlay that reports exact screen coordinates
/// on hover even inside `.nonactivatingPanel` windows above `.screenSaver`.
private struct FloatingTooltipProbe: NSViewRepresentable {
    let text: String
    let placement: FloatingTooltipPlacement

    func makeNSView(context: Context) -> ProbeNSView {
        let view = ProbeNSView()
        view.tooltipText = text
        view.placement = placement
        return view
    }

    func updateNSView(_ nsView: ProbeNSView, context: Context) {
        nsView.tooltipText = text
        nsView.placement = placement
    }

    final class ProbeNSView: NSView {
        var tooltipText: String = ""
        var placement: FloatingTooltipPlacement = .above
        private let ownerToken = UUID()
        private var trackingAreaRef: NSTrackingArea?

        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let existing = trackingAreaRef {
                removeTrackingArea(existing)
            }
            let area = NSTrackingArea(
                rect: bounds,
                options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                owner: self,
                userInfo: nil
            )
            addTrackingArea(area)
            trackingAreaRef = area
        }

        override func mouseEntered(with event: NSEvent) {
            guard let window else { return }
            let rectInWindow = convert(bounds, to: nil)
            let screenRect = window.convertToScreen(rectInWindow)
            FloatingTooltipController.shared.scheduleShow(
                text: tooltipText,
                anchorScreenRect: screenRect,
                placement: placement,
                ownerToken: ownerToken
            )
        }

        override func mouseExited(with event: NSEvent) {
            FloatingTooltipController.shared.hide(ownerToken: ownerToken)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil {
                FloatingTooltipController.shared.hide(ownerToken: ownerToken)
            }
        }

        deinit {
            let token = ownerToken
            Task { @MainActor in
                FloatingTooltipController.shared.hide(ownerToken: token)
            }
        }
    }
}

extension View {
    /// Displays an instant, always-on-top floating tooltip pill on hover,
    /// working reliably inside `.nonactivatingPanel` capture overlays.
    func floatingTooltip(
        _ text: String,
        placement: FloatingTooltipPlacement = .above
    ) -> some View {
        overlay(
            FloatingTooltipProbe(text: text, placement: placement)
                .allowsHitTesting(false)
        )
    }

    func floatingTooltip(
        _ key: LocalizedStringKey,
        placement: FloatingTooltipPlacement = .above
    ) -> some View {
        let resolved = key.resolvedString()
        return overlay(
            FloatingTooltipProbe(text: resolved, placement: placement)
                .allowsHitTesting(false)
        )
    }
}

private extension LocalizedStringKey {
    func resolvedString() -> String {
        let mirror = Mirror(reflecting: self)
        for child in mirror.children where child.label == "key" {
            if let key = child.value as? String {
                return String(localized: String.LocalizationValue(key))
            }
        }
        return ""
    }
}
