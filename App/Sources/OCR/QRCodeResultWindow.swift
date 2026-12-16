// App/Sources/OCR/QRCodeResultWindow.swift
import AppKit
import OCRKit
import SharedKit
import SwiftUI

/// Compact floating HUD panel showing locally decoded QR / barcode results
/// with one-click Copy and Open Link actions.
@MainActor
final class QRCodeResultWindow {
    private var panel: NSPanel?

    func show(barcodes: [DetectedBarcode], on screen: NSScreen? = nil) {
        dismiss()
        guard !barcodes.isEmpty else { return }

        let targetScreen = screen ?? NSScreen.main ?? NSScreen.screens.first
        let view = QRCodeResultView(
            barcodes: barcodes,
            onDismiss: { [weak self] in self?.dismiss() }
        )
        .environment(\.locale, AppSettings().appLanguage.locale)

        let hosting = NSHostingView(rootView: view)
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize
        let width = max(340, min(460, ceil(size.width)))
        let height = max(110, min(380, ceil(size.height)))

        let visible = targetScreen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let origin = CGPoint(
            x: round(visible.midX - width / 2),
            y: round(visible.midY - height / 2 + 60)
        )

        let newPanel = QRCodeResultPanel(
            contentRect: CGRect(origin: origin, size: CGSize(width: width, height: height)),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.onEscape = { [weak self] in self?.dismiss() }
        newPanel.level = .floating
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.hasShadow = true
        newPanel.isMovableByWindowBackground = true
        newPanel.hidesOnDeactivate = false
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        newPanel.contentView = hosting

        self.panel = newPanel
        newPanel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func dismiss() {
        panel?.close()
        panel = nil
    }
}

private final class QRCodeResultPanel: NSPanel {
    var onEscape: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onEscape?()
            return
        }
        super.keyDown(with: event)
    }
}

private struct QRCodeResultView: View {
    let barcodes: [DetectedBarcode]
    let onDismiss: () -> Void

    @State private var copiedID: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "qrcode.viewfinder")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(DesignTokens.primaryHover)

                Text(barcodes.count == 1 ? "QR Code Detected" : "QR Codes Detected (\(barcodes.count))")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)

                Text("Copied")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(DesignTokens.success)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(DesignTokens.success.opacity(0.16), in: Capsule())

                Spacer()

                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white.opacity(0.7))
                        .frame(width: 22, height: 22)
                        .background(Color.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .help("Close (Esc)")
            }

            VStack(alignment: .leading, spacing: 8) {
                ForEach(barcodes) { barcode in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(barcode.payload)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.94))
                            .textSelection(.enabled)
                            .lineLimit(5)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        HStack(spacing: 8) {
                            Spacer()
                            Button {
                                let pb = NSPasteboard.general
                                pb.clearContents()
                                pb.setString(barcode.payload, forType: .string)
                                copiedID = barcode.id
                                Task {
                                    try? await Task.sleep(for: .seconds(1.2))
                                    if copiedID == barcode.id { copiedID = nil }
                                }
                            } label: {
                                Label(
                                    copiedID == barcode.id ? "Copied" : "Copy",
                                    systemImage: copiedID == barcode.id ? "checkmark" : "doc.on.doc"
                                )
                                .font(.system(size: 11.5, weight: .medium))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            if let url = barcode.url {
                                Button {
                                    NSWorkspace.shared.open(url)
                                    onDismiss()
                                } label: {
                                    Label("Open Link", systemImage: "arrow.up.right.square")
                                        .font(.system(size: 11.5, weight: .semibold))
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(DesignTokens.primary)
                                .controlSize(.small)
                            }
                        }
                    }
                    .padding(10)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .stroke(Color.white.opacity(0.10), lineWidth: 0.75)
                    )
                }
            }
        }
        .padding(14)
        .frame(width: 380)
        .background(Color(hex: 0x17191F, alpha: 0.96), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(DesignTokens.primary.opacity(0.45), lineWidth: 1)
        )
        .environment(\.colorScheme, .dark)
    }
}
