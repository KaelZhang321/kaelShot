// App/Sources/History/HistoryDetailInspectorView.swift
import AppKit
import HistoryKit
import OCRKit
import SwiftUI

struct HistoryDetailInspectorView: View {
    let entry: HistoryEntry
    let coordinator: HistoryCoordinator
    let onClose: () -> Void

    @State private var noteDraft: String = ""
    @State private var folderDraft: String = ""
    @State private var tagDraft: String = ""
    @State private var detectedBarcodes: [DetectedBarcode] = []
    @State private var copiedBarcodeID: String?
    @State private var copiedOCR = false
    @State private var copiedSummary = false
    @State private var copiedLink = false
    @State private var copiedSourceURL = false
    @State private var isRevokingCloud = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                headerRow
                previewCard
                metadataSection
                sourceURLSection
                quickActionBar
                barcodeSection
                folderSection
                tagsSection
                noteSection
                aiSummarySection
                ocrSection
                cloudShareSection
            }
            .padding(14)
        }
        .frame(width: 304)
        .background(DesignTokens.sidebarBackground)
        .onAppear { syncDrafts() }
        .onChange(of: entry.id) { _, _ in syncDrafts() }
        .onChange(of: entry.userNote) { _, newValue in
            if noteDraft != (newValue ?? "") {
                noteDraft = newValue ?? ""
            }
        }
        .task(id: entry.id) {
            await detectBarcodesForEntry()
        }
    }

    private func syncDrafts() {
        noteDraft = entry.userNote ?? ""
        folderDraft = entry.folderName ?? ""
        tagDraft = ""
        detectedBarcodes = []
    }

    private func detectBarcodesForEntry() async {
        guard [.area, .fullscreen, .window, .pdfPage].contains(entry.captureMode),
              let url = coordinator.fullImageURL(for: entry),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return
        }
        let codes = await BarcodeDetector.detect(in: cgImage)
        if !Task.isCancelled {
            detectedBarcodes = codes
        }
    }

    private var headerRow: some View {
        HStack {
            Text("Details")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
            Spacer()
            Button {
                coordinator.toggleFavorite(entry)
            } label: {
                Image(systemName: entry.isFavorite ? "star.fill" : "star")
                    .font(.system(size: 12))
                    .foregroundStyle(entry.isFavorite ? DesignTokens.warning : .secondary)
            }
            .buttonStyle(.plain)
            .help(entry.isFavorite ? "Remove from Favorites" : "Add to Favorites")

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Hide Inspector")
        }
    }

    @ViewBuilder
    private var previewCard: some View {
        if let thumbURL = coordinator.thumbnailURL(for: entry),
           let thumb = NSImage(contentsOf: thumbURL) {
            Image(nsImage: thumb)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: 168)
                .background(Color.black.opacity(0.25))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(DesignTokens.border, lineWidth: 0.75)
                )
        }
    }

    private var metadataSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let app = entry.sourceAppName, !app.isEmpty {
                metaRow(label: "App", value: app)
            }
            if let title = entry.sourceWindowTitle, !title.isEmpty {
                metaRow(label: "Window", value: title)
            }
            if entry.imageWidth > 0 && entry.imageHeight > 0 {
                metaRow(label: "Resolution", value: "\(entry.imageWidth) × \(entry.imageHeight)")
            }
            metaRow(
                label: "Captured",
                value: entry.createdAt.formatted(date: .abbreviated, time: .shortened)
            )
            metaRow(
                label: "Size",
                value: ByteCountFormatter.string(fromByteCount: entry.fileSize, countStyle: .file)
            )
        }
        .padding(10)
        .background(DesignTokens.cardBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(DesignTokens.border, lineWidth: 0.75)
        )
    }

    private func metaRow(label: LocalizedStringKey, value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 64, alignment: .leading)
            Text(value)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
    }

    private var quickActionBar: some View {
        HStack(spacing: 6) {
            if entry.deletedAt != nil {
                Button {
                    coordinator.restoreFromTrash([entry])
                } label: {
                    Label("Restore", systemImage: "arrow.uturn.backward")
                        .font(.system(size: 11.5, weight: .medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            } else {
                Button {
                    coordinator.copyToClipboard(entry)
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                        .font(.system(size: 11.5, weight: .medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                if coordinator.isScreenshot(entry) {
                    Button {
                        coordinator.openInAI(entry)
                    } label: {
                        Label("Ask AI", systemImage: "sparkles")
                            .font(.system(size: 11.5, weight: .medium))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(DesignTokens.primary)
                    .controlSize(.small)
                }
            }
        }
    }

    @ViewBuilder
    private var sourceURLSection: some View {
        if let raw = entry.sourceURL, !raw.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Label("Source Webpage", systemImage: "globe")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    Text(raw)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 4)
                    Button {
                        copyText(raw)
                        copiedSourceURL = true
                        Task {
                            try? await Task.sleep(for: .seconds(1.2))
                            copiedSourceURL = false
                        }
                    } label: {
                        Image(systemName: copiedSourceURL ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 11))
                            .foregroundStyle(copiedSourceURL ? DesignTokens.success : .secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Copy Source URL")

                    if let url = URL(string: raw) {
                        Button {
                            NSWorkspace.shared.open(url)
                        } label: {
                            Image(systemName: "arrow.up.right.square")
                                .font(.system(size: 11))
                                .foregroundStyle(DesignTokens.primaryHover)
                        }
                        .buttonStyle(.plain)
                        .help("Open Link")
                    }
                }
                .padding(8)
                .background(DesignTokens.cardBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(DesignTokens.border, lineWidth: 0.75)
                )
            }
        }
    }

    @ViewBuilder
    private var barcodeSection: some View {
        if !detectedBarcodes.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Label("Detected QR / Barcode", systemImage: "qrcode.viewfinder")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(DesignTokens.primaryHover)

                ForEach(detectedBarcodes) { barcode in
                    HStack(spacing: 6) {
                        Text(barcode.payload)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                        Spacer(minLength: 4)
                        Button {
                            copyText(barcode.payload)
                            copiedBarcodeID = barcode.id
                            Task {
                                try? await Task.sleep(for: .seconds(1.2))
                                if copiedBarcodeID == barcode.id { copiedBarcodeID = nil }
                            }
                        } label: {
                            Image(systemName: copiedBarcodeID == barcode.id ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 11))
                                .foregroundStyle(copiedBarcodeID == barcode.id ? DesignTokens.success : .secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Copy QR Code")

                        if let url = barcode.url {
                            Button {
                                NSWorkspace.shared.open(url)
                            } label: {
                                Image(systemName: "arrow.up.right.square")
                                    .font(.system(size: 11))
                                    .foregroundStyle(DesignTokens.primaryHover)
                            }
                            .buttonStyle(.plain)
                            .help("Open Link")
                        }
                    }
                    .padding(8)
                    .background(DesignTokens.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(DesignTokens.primary.opacity(0.28), lineWidth: 0.75)
                    )
                }
            }
        }
    }

    private var folderSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Folder")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                TextField("e.g. Work, Design, Bugs", text: $folderDraft)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                    .onSubmit {
                        coordinator.assignFolder(folderDraft, for: [entry])
                    }
                Button("Save") {
                    coordinator.assignFolder(folderDraft, for: [entry])
                }
                .controlSize(.small)
            }
        }
    }

    private var tagsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Tags")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)

            if !entry.tags.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 70), spacing: 5)], alignment: .leading, spacing: 5) {
                    ForEach(entry.tags, id: \.self) { tag in
                        HStack(spacing: 4) {
                            Text("#\(tag)")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Button {
                                let updated = entry.tags.filter { $0 != tag }
                                coordinator.setTags(updated, for: entry.id)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 8.5, weight: .bold))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(DesignTokens.cardBackground, in: Capsule())
                        .overlay(Capsule().stroke(DesignTokens.border, lineWidth: 0.75))
                    }
                }
            }

            HStack(spacing: 6) {
                TextField("Add tag (e.g. bug, ui)", text: $tagDraft)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                    .onSubmit { addTagFromDraft() }
                Button("Add") {
                    addTagFromDraft()
                }
                .controlSize(.small)
                .disabled(tagDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private func addTagFromDraft() {
        let separators = CharacterSet(charactersIn: ",， ")
        let newTags = tagDraft
            .components(separatedBy: separators)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "#")) }
            .filter { !$0.isEmpty }
        guard !newTags.isEmpty else { return }
        coordinator.setTags(entry.tags + newTags, for: entry.id)
        tagDraft = ""
    }

    private var noteSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Notes")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if noteDraft != (entry.userNote ?? "") {
                    Button("Save") {
                        coordinator.updateNote(noteDraft, for: entry.id)
                    }
                    .buttonStyle(.borderless)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(DesignTokens.primaryHover)
                }
            }
            TextEditor(text: $noteDraft)
                .font(.system(size: 12))
                .frame(minHeight: 54, maxHeight: 90)
                .padding(6)
                .scrollContentBackground(.hidden)
                .background(DesignTokens.cardBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(DesignTokens.border, lineWidth: 0.75)
                )
        }
    }

    @ViewBuilder
    private var aiSummarySection: some View {
        if let summary = entry.aiSummary, !summary.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("AI Summary", systemImage: "sparkles")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(DesignTokens.primaryHover)
                    Spacer()
                    Button {
                        copyText(summary)
                        copiedSummary = true
                        Task {
                            try? await Task.sleep(for: .seconds(1.2))
                            copiedSummary = false
                        }
                    } label: {
                        Image(systemName: copiedSummary ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 11))
                            .foregroundStyle(copiedSummary ? DesignTokens.success : .secondary)
                    }
                    .buttonStyle(.plain)
                }
                Text(summary)
                    .font(.system(size: 12))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(DesignTokens.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(DesignTokens.primary.opacity(0.28), lineWidth: 0.75)
                    )
            }
        }
    }

    @ViewBuilder
    private var ocrSection: some View {
        if let ocr = entry.ocrText, !ocr.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("Indexed Text (OCR)", systemImage: "text.viewfinder")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        copyText(ocr)
                        copiedOCR = true
                        Task {
                            try? await Task.sleep(for: .seconds(1.2))
                            copiedOCR = false
                        }
                    } label: {
                        Label(copiedOCR ? "Copied" : "Copy", systemImage: copiedOCR ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 11))
                            .foregroundStyle(copiedOCR ? DesignTokens.success : .secondary)
                    }
                    .buttonStyle(.plain)
                }
                Text(ocr)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .lineLimit(10)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(DesignTokens.cardBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(DesignTokens.border, lineWidth: 0.75)
                    )
            }
        }
    }

    @ViewBuilder
    private var cloudShareSection: some View {
        if let cloudURL = entry.cloudURL, !cloudURL.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("Cloud Share Link", systemImage: "icloud.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        isRevokingCloud = true
                        Task {
                            await coordinator.revokeCloudLink(for: entry)
                            isRevokingCloud = false
                        }
                    } label: {
                        if isRevokingCloud {
                            ProgressView().controlSize(.mini)
                        } else {
                            Label("Revoke Link", systemImage: "icloud.slash")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(DesignTokens.danger)
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(isRevokingCloud)
                    .help("Delete cloud copy and revoke share link while keeping the local screenshot")
                }
                HStack(spacing: 6) {
                    Text(cloudURL)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button {
                        copyText(cloudURL)
                        copiedLink = true
                        Task {
                            try? await Task.sleep(for: .seconds(1.2))
                            copiedLink = false
                        }
                    } label: {
                        Image(systemName: copiedLink ? "checkmark" : "link")
                            .font(.system(size: 11))
                            .foregroundStyle(copiedLink ? DesignTokens.success : DesignTokens.primaryHover)
                    }
                    .buttonStyle(.plain)
                    .help("Copy Cloud Link")
                }
                .padding(8)
                .background(DesignTokens.cardBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(DesignTokens.border, lineWidth: 0.75)
                )
            }
        }
    }

    private func copyText(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }
}
