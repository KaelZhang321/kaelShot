// App/Sources/History/HistoryCoordinator.swift
import AppKit
import AVFoundation
import ImageIO
import UniformTypeIdentifiers
import Observation
import os.log
import PDFKit
import CaptureKit
import ExportKit
import HistoryKit
import OCRKit
import PluginKit
import ShareKit
import SharedKit

@MainActor
@Observable
final class HistoryCoordinator {
    nonisolated private static let logger = Logger(subsystem: "com.kaelzhang.kaelshot", category: "History")
    struct PDFImportProgress: Equatable {
        let fileName: String
        let completedPages: Int
        let totalPages: Int

        var fraction: Double {
            guard totalPages > 0 else { return 0 }
            return Double(completedPages) / Double(totalPages)
        }
    }

    private enum HistorySaveError: Error {
        case pngEncodingFailed
    }

    let settings: AppSettings
    private let store: HistoryStore?
    private(set) var entries: [HistoryEntry] = []
    private(set) var collections: [HistoryCollectionSummary] = []
    private(set) var activeCollectionID: UUID?
    private(set) var activeCollectionEntries: [HistoryEntry] = []
    private(set) var pdfImportProgress: PDFImportProgress?
    private(set) var pdfImportError: String?
    private(set) var totalSize: Int64 = 0
    private(set) var storageBreakdown = HistoryStorageBreakdown()
    private(set) var folders: [String] = []
    private(set) var allTags: [String] = []
    private(set) var ocrBackfillProgress: (done: Int, total: Int)?
    var currentFilter: HistoryFilter = .all
    var searchQuery: String = ""
    var timeRange: HistoryTimeRange = .all
    var selectedFolder: String?
    var selectedTag: String?
    var onlyWithOCR: Bool = false
    var onlyAnnotated: Bool = false
    /// Cloud sharing coordinator — set by AppDelegate after creation.
    /// Non-nil only when cloud sharing is configured.
    var shareCoordinator: ShareCoordinator?
    /// External plugin coordinator — set by AppDelegate after creation.
    var pluginCoordinator: PluginCoordinator?
    /// Opens a recording from history in the video editor.
    var onEditRecording: ((HistoryRecordingSource) -> Void)?
    /// Opens a screenshot from history in the AI Assistant workspace.
    var onOpenAI: ((HistoryEntry, CGImage) -> Void)?

    private var historyWindow: HistoryWindow?
    private var annotationWindow: AnnotationEditorWindow?
    private var pinnedControllers: [PinnedScreenshotController] = []
    private let dragFileStore = QuickAccessDragFileStore()
    private var dragFileURLs: [UUID: URL] = [:]
    private var dragPreparationTasks: [UUID: Task<Void, Never>] = [:]
    private var pendingCloudURLs = PendingHistoryCloudURLTracker()
    private var pdfImportTask: Task<Void, Never>?
    private var loadGeneration: UInt64 = 0
    private var loadTask: Task<Void, Never>?
    private let thumbnailCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 200
        return cache
    }()

    init(settings: AppSettings, store: HistoryStore? = nil) {
        self.settings = settings
        self.store = store ?? (try? HistoryStore())
    }

    var activeCollection: HistoryCollectionSummary? {
        guard let activeCollectionID else { return nil }
        return collections.first { $0.id == activeCollectionID }
    }

    // MARK: - Window

    func showWindow() {
        if let historyWindow {
            historyWindow.show()
            return
        }
        let window = HistoryWindow(coordinator: self)
        self.historyWindow = window
        window.show()
    }

    func toggleWindow() {
        if let historyWindow {
            historyWindow.toggle()
            return
        }
        showWindow()
    }

#if DEBUG
    var isWindowVisibleForTesting: Bool {
        historyWindow?.isVisibleForTesting == true
    }
#endif

    // MARK: - Data Loading

    private struct HistorySnapshot: Sendable {
        let entries: [HistoryEntry]
        let collections: [HistoryCollectionSummary]
        let activeCollectionID: UUID?
        let activeCollectionEntries: [HistoryEntry]
        let totalSize: Int64
        let storageBreakdown: HistoryStorageBreakdown
        let folders: [String]
        let allTags: [String]
    }

    func loadEntries() {
        guard let store else { return }
        persistHeldCloudURLs(using: store)

        loadGeneration &+= 1
        let generation = loadGeneration
        let filter = currentFilter
        let query = searchQuery
        let range = timeRange
        let folder = selectedFolder
        let tag = selectedTag
        let withOCR = onlyWithOCR
        let withAnnotations = onlyAnnotated
        let requestedCollectionID = activeCollectionID

        loadTask?.cancel()
        loadTask = Task { @MainActor [weak self] in
            do {
                let snapshot = try await Task.detached(priority: .userInitiated) { () throws -> HistorySnapshot in
                    let fetchedEntries = try store.fetchAll(
                        filter: filter,
                        query: query,
                        timeRange: range,
                        folderName: folder,
                        tag: tag,
                        onlyWithOCR: withOCR,
                        onlyAnnotated: withAnnotations
                    )
                    let fetchedCollections = try store.fetchCollectionSummaries()
                    let resolvedCollectionID: UUID?
                    let fetchedCollectionEntries: [HistoryEntry]
                    if let requestedCollectionID,
                       fetchedCollections.contains(where: { $0.id == requestedCollectionID }) {
                        resolvedCollectionID = requestedCollectionID
                        fetchedCollectionEntries = try store.fetchCollectionEntries(collectionID: requestedCollectionID)
                    } else {
                        resolvedCollectionID = nil
                        fetchedCollectionEntries = []
                    }
                    let size = try store.totalFileSize()
                    let breakdown = try store.storageBreakdown()
                    let folders = try store.fetchFolders()
                    let tags = try store.fetchAllTags()
                    return HistorySnapshot(
                        entries: fetchedEntries,
                        collections: fetchedCollections,
                        activeCollectionID: resolvedCollectionID,
                        activeCollectionEntries: fetchedCollectionEntries,
                        totalSize: size,
                        storageBreakdown: breakdown,
                        folders: folders,
                        allTags: tags
                    )
                }.value

                guard let self, self.loadGeneration == generation, !Task.isCancelled else { return }
                self.entries = snapshot.entries
                self.collections = snapshot.collections
                self.activeCollectionID = snapshot.activeCollectionID
                self.activeCollectionEntries = snapshot.activeCollectionEntries
                self.totalSize = snapshot.totalSize
                self.storageBreakdown = snapshot.storageBreakdown
                self.folders = snapshot.folders
                self.allTags = snapshot.allTags
            } catch {
                guard !Task.isCancelled else { return }
                Self.logger.error("Failed to load history: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    func setFilter(_ filter: HistoryFilter) {
        currentFilter = filter
        selectedFolder = nil
        selectedTag = nil
        activeCollectionID = nil
        loadEntries()
    }

    func setSearchQuery(_ query: String) {
        guard searchQuery != query else { return }
        searchQuery = query
        loadEntries()
    }

    func setTimeRange(_ range: HistoryTimeRange) {
        guard timeRange != range else { return }
        timeRange = range
        loadEntries()
    }

    func setOnlyWithOCR(_ enabled: Bool) {
        guard onlyWithOCR != enabled else { return }
        onlyWithOCR = enabled
        loadEntries()
    }

    func setOnlyAnnotated(_ enabled: Bool) {
        guard onlyAnnotated != enabled else { return }
        onlyAnnotated = enabled
        loadEntries()
    }

    func setSelectedFolder(_ folder: String?) {
        selectedFolder = folder
        if folder != nil {
            selectedTag = nil
            currentFilter = .all
            activeCollectionID = nil
        }
        loadEntries()
    }

    func setSelectedTag(_ tag: String?) {
        selectedTag = tag
        if tag != nil {
            selectedFolder = nil
            currentFilter = .all
            activeCollectionID = nil
        }
        loadEntries()
    }

    func setTags(_ tags: [String], for entryID: UUID) {
        guard let store else { return }
        _ = try? store.setTags(tags, id: entryID)
        loadEntries()
    }

    /// Revokes a cloud share link by deleting the remote object (if configured)
    /// and clearing `cloudURL` while preserving the local history entry intact.
    func revokeCloudLink(for entry: HistoryEntry) async {
        guard let store, entry.cloudURL != nil else { return }
        await deleteCloudCopy(for: entry)
        _ = try? store.clearCloudURL(id: entry.id)
        loadEntries()
    }

    /// Permanently removes non-favorited active captures older than `days` days.
    @discardableResult
    func purgeUnfavoritedOlderThan(days: Int) -> Int {
        guard let store else { return 0 }
        guard let removed = try? store.purgeUnfavoritedOlderThan(days: days) else { return 0 }
        if !removed.isEmpty {
            removeEntryDirectories(for: removed, in: store)
            thumbnailCache.removeAllObjects()
            loadEntries()
        }
        return removed.count
    }

    /// Deletes full-resolution PNG originals for non-favorited screenshots older than
    /// `days` days while preserving lightweight thumbnails and all OCR/AI/tag metadata.
    @discardableResult
    func compactOldOriginalsToThumbnails(olderThanDays days: Int) -> (count: Int, freedBytes: Int64) {
        guard let store,
              let candidates = try? store.fetchCompactableOriginalEntries(olderThanDays: days),
              !candidates.isEmpty else {
            return (0, 0)
        }
        let fm = FileManager.default
        var compactedCount = 0
        var freedBytes: Int64 = 0

        for entry in candidates {
            let entryDir = store.entriesDirectory.appendingPathComponent(entry.id.uuidString, isDirectory: true)
            let fullURL = entryDir.appendingPathComponent(entry.fullImageFileName)
            let thumbURL = entryDir.appendingPathComponent(entry.thumbnailFileName)
            guard fm.fileExists(atPath: thumbURL.path),
                  fullURL != thumbURL,
                  fm.fileExists(atPath: fullURL.path) else {
                continue
            }
            let originalSize = (try? fm.attributesOfItem(atPath: fullURL.path)[.size] as? NSNumber)?.int64Value ?? entry.fileSize
            let thumbSize = (try? fm.attributesOfItem(atPath: thumbURL.path)[.size] as? NSNumber)?.int64Value ?? 0
            do {
                try fm.removeItem(at: fullURL)
                _ = try store.markCompactedToThumbnail(
                    id: entry.id,
                    thumbnailFileName: entry.thumbnailFileName,
                    fileSize: thumbSize
                )
                compactedCount += 1
                freedBytes += max(0, originalSize - thumbSize)
            } catch {
                Self.logger.warning("Failed to compact original for \(entry.id, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }

        if compactedCount > 0 {
            loadEntries()
        }
        return (compactedCount, freedBytes)
    }

    /// Indexes OCR text for existing historical screenshots that don't have OCR text yet.
    func backfillMissingOCRIndexes() {
        guard ocrBackfillProgress == nil, let store else { return }
        let ocrLanguages = OCRTextFormatter.recognitionLanguages(primaryLanguage: settings.ocrPrimaryLanguage)
            ?? ["zh-Hans", "en-US"]
        Task { @MainActor [weak self] in
            guard let self else { return }
            let missing = (try? store.fetchEntriesMissingOCR(limit: 500)) ?? []
            guard !missing.isEmpty else {
                self.ocrBackfillProgress = (0, 0)
                try? await Task.sleep(for: .seconds(1.2))
                self.ocrBackfillProgress = nil
                return
            }
            self.ocrBackfillProgress = (0, missing.count)
            for (idx, entry) in missing.enumerated() {
                if let url = self.fullImageURL(for: entry),
                   let image = Self.loadCGImage(from: url),
                   let regions = try? await TextRecognizer.recognize(
                       image: image,
                       languages: ocrLanguages,
                       level: .accurate
                   ),
                   !regions.isEmpty {
                    let text = OCRTextFormatter.join(regions, keepLineBreaks: true)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !text.isEmpty {
                        _ = try? store.setOCRText(id: entry.id, text: text)
                    }
                }
                self.ocrBackfillProgress = (idx + 1, missing.count)
            }
            self.loadEntries()
            try? await Task.sleep(for: .seconds(1.5))
            self.ocrBackfillProgress = nil
        }
    }

    func toggleFavorite(_ entry: HistoryEntry) {
        guard let store else { return }
        _ = try? store.setFavorite(id: entry.id, isFavorite: !entry.isFavorite)
        loadEntries()
    }

    func setFavorite(_ isFavorite: Bool, for entries: [HistoryEntry]) {
        guard let store else { return }
        for entry in entries {
            _ = try? store.setFavorite(id: entry.id, isFavorite: isFavorite)
        }
        loadEntries()
    }

    func updateNote(_ note: String, for entryID: UUID) {
        guard let store else { return }
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        _ = try? store.setUserNote(id: entryID, note: trimmed.isEmpty ? nil : trimmed)
        loadEntries()
    }

    func updateAISummary(_ summary: String, for entryID: UUID) {
        guard let store else { return }
        let trimmed = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        _ = try? store.setAISummary(id: entryID, summary: trimmed.isEmpty ? nil : trimmed)
        loadEntries()
    }

    func assignFolder(_ folderName: String?, for entries: [HistoryEntry]) {
        guard let store else { return }
        for entry in entries {
            _ = try? store.setFolderName(id: entry.id, folderName: folderName)
        }
        loadEntries()
    }

    func moveToTrash(_ entries: [HistoryEntry]) {
        guard let store, !entries.isEmpty else { return }
        for entry in entries {
            _ = try? store.moveToTrash(id: entry.id)
        }
        loadEntries()
    }

    func restoreFromTrash(_ entries: [HistoryEntry]) {
        guard let store, !entries.isEmpty else { return }
        for entry in entries {
            _ = try? store.restoreFromTrash(id: entry.id)
        }
        loadEntries()
    }

    func emptyTrash() {
        guard let store else { return }
        if let deleted = try? store.emptyTrash() {
            removeEntryDirectories(for: deleted, in: store)
            thumbnailCache.removeAllObjects()
            loadEntries()
        }
    }

    func openInAI(_ entry: HistoryEntry) {
        guard isScreenshot(entry),
              let url = fullImageURL(for: entry),
              let cgImage = ImageFileReader.image(at: url) else { return }
        onOpenAI?(entry, cgImage)
    }

    /// Returns all regular screenshots in history (used by the "Add Screenshots to Deck" picker).
    func availableScreenshots() -> [HistoryEntry] {
        guard let store else { return [] }
        return (try? store.fetchAll(filter: .screenshots)) ?? []
    }

    // MARK: - PDF Collections

    func openCollection(_ id: UUID) {
        activeCollectionID = id
        loadEntries()
    }

    func closeCollection() {
        activeCollectionID = nil
        activeCollectionEntries = []
    }

    func dismissPDFImportError() {
        pdfImportError = nil
    }

    func renameCollection(_ id: UUID, to title: String) {
        guard let store else { return }
        do {
            try store.renameCollection(id: id, title: title)
            loadEntries()
        } catch {
            Self.logger.error("Failed to rename collection: \(error.localizedDescription, privacy: .public)")
        }
    }

    func deleteCollection(_ id: UUID) {
        guard let store else { return }
        do {
            let orphanedPages = try store.deleteCollection(id: id)
            removeEntryDirectories(for: orphanedPages, in: store)
            thumbnailCache.removeAllObjects()
            if activeCollectionID == id {
                activeCollectionID = nil
                activeCollectionEntries = []
            }
            loadEntries()
        } catch {
            Self.logger.error("Failed to delete collection: \(error.localizedDescription, privacy: .public)")
        }
    }

    func addEntries(_ entries: [HistoryEntry], toCollection collectionID: UUID, insertAt index: Int? = nil) {
        guard let store else { return }
        let screenshotIDs = entries.filter { isScreenshot($0) }.map(\.id)
        guard !screenshotIDs.isEmpty else { return }
        do {
            try store.addEntries(screenshotIDs, toCollection: collectionID, insertAt: index)
            loadEntries()
        } catch {
            Self.logger.error("Failed to add entries to collection: \(error.localizedDescription, privacy: .public)")
        }
    }

    func reorderCollection(_ collectionID: UUID, orderedEntryIDs: [UUID]) {
        guard let store else { return }
        do {
            try store.reorderCollection(collectionID: collectionID, orderedEntryIDs: orderedEntryIDs)
            loadEntries()
        } catch {
            Self.logger.error("Failed to reorder collection: \(error.localizedDescription, privacy: .public)")
        }
    }

    func moveEntry(
        _ entryID: UUID,
        before targetEntryID: UUID,
        inCollection collectionID: UUID
    ) {
        guard entryID != targetEntryID else { return }
        var ids = (try? store?.fetchCollectionEntries(collectionID: collectionID).map(\.id)) ?? []
        guard let sourceIndex = ids.firstIndex(of: entryID),
              let targetIndex = ids.firstIndex(of: targetEntryID) else { return }
        ids.remove(at: sourceIndex)
        ids.insert(entryID, at: targetIndex)
        reorderCollection(collectionID, orderedEntryIDs: ids)
    }

    func moveEntry(
        _ entryID: UUID,
        by offset: Int,
        inCollection collectionID: UUID
    ) {
        var ids = (try? store?.fetchCollectionEntries(collectionID: collectionID).map(\.id)) ?? []
        guard let sourceIndex = ids.firstIndex(of: entryID) else { return }
        let targetIndex = max(0, min(ids.count - 1, sourceIndex + offset))
        guard targetIndex != sourceIndex else { return }
        ids.remove(at: sourceIndex)
        ids.insert(entryID, at: targetIndex)
        reorderCollection(collectionID, orderedEntryIDs: ids)
    }

    func removeEntries(_ entries: [HistoryEntry], fromCollection collectionID: UUID) {
        guard let store, !entries.isEmpty else { return }
        do {
            let orphanedPages = try store.removeEntries(entries.map(\.id), fromCollection: collectionID)
            removeEntryDirectories(for: orphanedPages, in: store)
            loadEntries()
        } catch {
            Self.logger.error("Failed to remove entries from collection: \(error.localizedDescription, privacy: .public)")
        }
    }

    @discardableResult
    func pasteImageIntoCollection(_ collectionID: UUID, insertAt index: Int? = nil) -> Bool {
        guard let cgImage = ClipboardImageReader.image(from: .general) else { return false }
        addImage(cgImage, displayName: String(localized: "Pasted Image"), toCollection: collectionID, insertAt: index)
        return true
    }

    func addImageFiles(_ urls: [URL], toCollection collectionID: UUID, insertAt index: Int? = nil) {
        let supported = urls.filter { ImageFileReader.isSupported($0) }
        guard !supported.isEmpty else { return }
        var currentIndex = index
        for url in supported {
            guard let cgImage = ImageFileReader.image(at: url) else { continue }
            let title = url.deletingPathExtension().lastPathComponent
            addImage(cgImage, displayName: title, toCollection: collectionID, insertAt: currentIndex)
            if let idx = currentIndex {
                currentIndex = idx + 1
            }
        }
    }

    func addImage(_ image: CGImage, displayName: String, toCollection collectionID: UUID, insertAt index: Int? = nil) {
        guard let store else { return }
        let entryID = UUID()
        let entryDir = store.entriesDirectory.appendingPathComponent(entryID.uuidString, isDirectory: true)
        Task.detached(priority: .userInitiated) {
            do {
                try FileManager.default.createDirectory(at: entryDir, withIntermediateDirectories: true)
                let fullImageName = "capture.png"
                let fullImageURL = entryDir.appendingPathComponent(fullImageName)
                guard let pngData = ImageUtilities.pngData(from: image) else {
                    throw HistorySaveError.pngEncodingFailed
                }
                try pngData.write(to: fullImageURL, options: [.atomic])

                let thumbName = "thumbnail.jpg"
                let thumbURL = entryDir.appendingPathComponent(thumbName)
                if let thumbData = ThumbnailGenerator.generateThumbnail(from: image) {
                    try thumbData.write(to: thumbURL, options: [.atomic])
                }

                let entry = HistoryEntry(
                    id: entryID,
                    captureMode: .pdfPage,
                    imageWidth: image.width,
                    imageHeight: image.height,
                    sourceAppName: displayName,
                    thumbnailFileName: thumbName,
                    fullImageFileName: fullImageName,
                    fileSize: Int64(pngData.count)
                )
                try store.insertEntryAndAddToCollection(entry, collectionID: collectionID, insertAt: index)
                await MainActor.run { self.loadEntries() }
            } catch {
                try? FileManager.default.removeItem(at: entryDir)
                Self.logger.error("Failed to add image to collection: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    func importPDFWithPanel(intoCollectionID: UUID? = nil, insertAt index: Int? = nil) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.title = String(localized: "Import PDF")
        panel.prompt = String(localized: "Import")
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        importPDFFiles(panel.urls, openHistoryWindow: false, intoCollectionID: intoCollectionID, insertAt: index)
    }

    func importPDFFiles(
        _ urls: [URL],
        openHistoryWindow: Bool = false,
        intoCollectionID: UUID? = nil,
        insertAt index: Int? = nil
    ) {
        let pdfURLs = urls.filter { $0.isFileURL && $0.pathExtension.lowercased() == "pdf" }
        guard !pdfURLs.isEmpty else { return }
        if openHistoryWindow {
            showWindow()
        }

        pdfImportTask?.cancel()
        pdfImportError = nil
        pdfImportTask = Task { @MainActor [weak self] in
            guard let self else { return }
            var currentInsertIndex = index
            var lastCreatedCollectionID: UUID?
            for url in pdfURLs {
                if Task.isCancelled { break }
                if let collectionID = await self.importPDF(
                    from: url,
                    intoCollectionID: intoCollectionID,
                    insertAt: currentInsertIndex
                ) {
                    lastCreatedCollectionID = collectionID
                    if let idx = currentInsertIndex, let count = PDFDocument(url: url)?.pageCount {
                        currentInsertIndex = idx + count
                    }
                }
            }
            self.pdfImportProgress = nil
            self.pdfImportTask = nil
            if let lastCreatedCollectionID, intoCollectionID == nil {
                self.openCollection(lastCreatedCollectionID)
            }
        }
    }

    func cancelPDFImport() {
        pdfImportTask?.cancel()
        pdfImportTask = nil
        pdfImportProgress = nil
    }

    /// Imports every page of `url` into a new collection (or into `intoCollectionID` when provided).
    /// Returns the target collection ID on success.
    @discardableResult
    func importPDF(
        from url: URL,
        intoCollectionID: UUID? = nil,
        insertAt index: Int? = nil,
        password: String? = nil
    ) async -> UUID? {
        guard let store else { return nil }
        guard let document = PDFDocument(url: url) else {
            pdfImportError = String(localized: "Could not open PDF file \"\(url.lastPathComponent)\".")
            return nil
        }

        let resolvedPassword: String?
        if document.isLocked {
            if let password {
                resolvedPassword = password
            } else if let prompted = promptForPDFPassword(fileName: url.lastPathComponent) {
                resolvedPassword = prompted
            } else {
                return nil
            }
            guard let resolvedPassword, document.unlock(withPassword: resolvedPassword) else {
                pdfImportError = String(localized: "Incorrect password for \"\(url.lastPathComponent)\".")
                return nil
            }
        } else {
            resolvedPassword = nil
        }

        let pageCount = document.pageCount
        guard pageCount > 0 else {
            pdfImportError = String(localized: "PDF file \"\(url.lastPathComponent)\" has no pages.")
            return nil
        }

        let title = url.deletingPathExtension().lastPathComponent
        let collectionID: UUID
        let createdNewCollection: Bool
        if let intoCollectionID {
            collectionID = intoCollectionID
            createdNewCollection = false
        } else {
            let collection = HistoryCollection(title: title)
            do {
                try store.createCollection(collection)
                collectionID = collection.id
                createdNewCollection = true
            } catch {
                pdfImportError = error.localizedDescription
                return nil
            }
        }

        let fileName = url.lastPathComponent
        pdfImportProgress = PDFImportProgress(fileName: fileName, completedPages: 0, totalPages: pageCount)
        loadEntries()

        let entriesDirectory = store.entriesDirectory
        var importedAnyPage = false

        for pageIndex in 0..<pageCount {
            if Task.isCancelled { break }
            let targetInsertIndex = index.map { $0 + pageIndex }
            let renderedSuccess: Bool = await Task.detached(priority: .userInitiated) {
                autoreleasepool {
                    guard let doc = PDFDocument(url: url) else { return false }
                    if doc.isLocked, let resolvedPassword {
                        guard doc.unlock(withPassword: resolvedPassword) else { return false }
                    }
                    guard let page = doc.page(at: pageIndex),
                          let image = Self.renderPDFPage(page),
                          let pngData = ImageUtilities.pngData(from: image) else {
                        return false
                    }

                    let entryID = UUID()
                    let entryDir = entriesDirectory.appendingPathComponent(entryID.uuidString, isDirectory: true)
                    do {
                        try FileManager.default.createDirectory(at: entryDir, withIntermediateDirectories: true)
                        let fullImageName = "capture.png"
                        try pngData.write(to: entryDir.appendingPathComponent(fullImageName), options: [.atomic])

                        let thumbName = "thumbnail.jpg"
                        if let thumbData = ThumbnailGenerator.generateThumbnail(from: image) {
                            try thumbData.write(to: entryDir.appendingPathComponent(thumbName), options: [.atomic])
                        }

                        let entry = HistoryEntry(
                            id: entryID,
                            captureMode: .pdfPage,
                            imageWidth: image.width,
                            imageHeight: image.height,
                            sourceAppName: title,
                            sourceWindowTitle: String(localized: "Page \(pageIndex + 1)"),
                            thumbnailFileName: thumbName,
                            fullImageFileName: fullImageName,
                            fileSize: Int64(pngData.count)
                        )
                        try store.insertEntryAndAddToCollection(
                            entry,
                            collectionID: collectionID,
                            insertAt: targetInsertIndex
                        )
                        return true
                    } catch {
                        try? FileManager.default.removeItem(at: entryDir)
                        return false
                    }
                }
            }.value

            if renderedSuccess {
                importedAnyPage = true
            }
            pdfImportProgress = PDFImportProgress(
                fileName: fileName,
                completedPages: pageIndex + 1,
                totalPages: pageCount
            )
            if pageIndex == 0 || (pageIndex + 1) % 5 == 0 || pageIndex + 1 == pageCount {
                loadEntries()
            }
        }

        if !importedAnyPage, createdNewCollection {
            _ = try? store.deleteCollection(id: collectionID)
            loadEntries()
            return nil
        }

        loadEntries()
        return collectionID
    }

    /// Renders a PDF page onto an opaque white sRGB bitmap suitable for annotation.
    nonisolated static func renderPDFPage(
        _ page: PDFPage,
        scale: CGFloat = 2.0,
        maxDimension: CGFloat = 2400
    ) -> CGImage? {
        let cropBounds = page.bounds(for: .cropBox)
        let rawBounds = cropBounds.isEmpty ? page.bounds(for: .mediaBox) : cropBounds
        guard rawBounds.width > 0, rawBounds.height > 0 else { return nil }

        let rotation = ((page.rotation % 360) + 360) % 360
        let rotatedSize = (rotation == 90 || rotation == 270)
            ? CGSize(width: rawBounds.height, height: rawBounds.width)
            : rawBounds.size

        let longest = max(rotatedSize.width, rotatedSize.height)
        let effectiveScale = min(scale, maxDimension / longest)
        let pixelWidth = max(1, Int((rotatedSize.width * effectiveScale).rounded()))
        let pixelHeight = max(1, Int((rotatedSize.height * effectiveScale).rounded()))

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: nil,
                width: pixelWidth,
                height: pixelHeight,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }

        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
        ctx.interpolationQuality = .high
        ctx.scaleBy(
            x: CGFloat(pixelWidth) / rotatedSize.width,
            y: CGFloat(pixelHeight) / rotatedSize.height
        )
        let box: PDFDisplayBox = cropBounds.isEmpty ? .mediaBox : .cropBox
        let transform = page.transform(for: box)
        ctx.concatenate(transform)
        page.draw(with: box, to: ctx)
        return ctx.makeImage()
    }

    private func promptForPDFPassword(fileName: String) -> String? {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = String(localized: "Password Required")
        alert.informativeText = String(localized: "Enter the password to unlock \"\(fileName)\".")
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        alert.accessoryView = field
        alert.addButton(withTitle: String(localized: "Unlock"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return field.stringValue
    }

    private func removeEntryDirectories(for entries: [HistoryEntry], in store: HistoryStore) {
        let fm = FileManager.default
        for entry in entries {
            let entryDir = store.entriesDirectory.appendingPathComponent(entry.id.uuidString, isDirectory: true)
            try? fm.removeItem(at: entryDir)
            clearDragFileCache(for: entry)
        }
    }

    // MARK: - Cloud URL

    /// Persist the cloud-share URL for a history entry after a successful upload.
    /// Can be called from any context (e.g. QuickAccess upload callback).
    func setCloudURL(id: UUID, url: String) {
        guard let store else { return }
        do {
            if try store.setCloudURL(id: id, url: url) {
                pendingCloudURLs.completePersistence(id: id)
                // Refresh in-memory list so the History UI reflects the change.
                loadEntries()
            } else if pendingCloudURLs.hold(url: url, for: id) {
                // A fast upload can finish before the detached history insert.
                // Hold the URL until that specific insert completes.
            }
        } catch {
            _ = pendingCloudURLs.hold(url: url, for: id)
            Self.logger.error("Failed to persist cloud URL: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Upload a history entry to the cloud and persist the resulting URL.
    /// Returns the cloud URL on success. Throws on failure.
    ///
    /// For recordings and GIFs, transcodes the on-disk .mov to a web-friendly
    /// format (H.264 .mp4 or actual .gif) BEFORE upload. Without this, Chrome
    /// and Firefox often fail to play .mov inline even when the codec is H.264 —
    /// the user gets a blank page when opening the share link. Screenshots
    /// upload as-is in their stored format.
    func uploadEntry(_ entry: HistoryEntry) async throws -> URL {
        guard let coord = shareCoordinator else {
            throw ShareError.notConfigured
        }
        guard let sourceURL = fullImageURL(for: entry) else {
            throw ShareError.unknown("Source file not found")
        }

        let prepared = try await prepareUpload(sourceURL: sourceURL, mode: entry.captureMode)
        defer { prepared.removeTemporaryFile() }

        let cloudURL = try await coord.upload(file: prepared.url, contentType: prepared.contentType)
        setCloudURL(id: entry.id, url: cloudURL.absoluteString)
        return cloudURL
    }

    /// Upload a just-completed recording without waiting for its asynchronous
    /// history insert. The pending-entry bridge above persists the URL once the
    /// row exists, while history-disabled users still get the share link.
    func uploadRecording(url: URL, mode: HistoryCaptureMode, entryID: UUID) async throws -> URL {
        guard let coord = shareCoordinator else {
            throw ShareError.notConfigured
        }

        let prepared = try await prepareUpload(sourceURL: url, mode: mode)
        defer { prepared.removeTemporaryFile() }

        let cloudURL = try await coord.upload(file: prepared.url, contentType: prepared.contentType)
        setCloudURL(id: entryID, url: cloudURL.absoluteString)
        return cloudURL
    }

    private struct PreparedUpload {
        let url: URL
        let contentType: String
        let temporaryURL: URL?

        func removeTemporaryFile() {
            if let temporaryURL {
                try? FileManager.default.removeItem(at: temporaryURL)
            }
        }
    }

    private func prepareUpload(sourceURL: URL, mode: HistoryCaptureMode) async throws -> PreparedUpload {
        let format: ExportFormat
        let fileExtension: String
        let contentType: String

        switch mode {
        case .recording:
            format = .mp4
            fileExtension = "mp4"
            contentType = "video/mp4"
        case .gif:
            format = .gif
            fileExtension = "gif"
            contentType = "image/gif"
        case .area, .fullscreen, .window, .pdfPage:
            let type = UTType(filenameExtension: sourceURL.pathExtension.lowercased())
            return PreparedUpload(
                url: sourceURL,
                contentType: type?.preferredMIMEType ?? "image/png",
                temporaryURL: nil
            )
        }

        let quality = settings.exportQuality
        let temporaryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(fileExtension)
        try await Task.detached(priority: .userInitiated) {
            try await Self.exportVideo(
                from: sourceURL,
                to: temporaryURL,
                format: format,
                exportQuality: quality
            )
        }.value
        return PreparedUpload(
            url: temporaryURL,
            contentType: contentType,
            temporaryURL: temporaryURL
        )
    }

    /// Delete the cloud copy for an entry using the last path component of its cloudURL as the key.
    /// Failure is silently swallowed — the local delete proceeds regardless.
    func deleteCloudCopy(for entry: HistoryEntry) async {
        guard let coord = shareCoordinator,
              let cloudURLString = entry.cloudURL,
              let key = URL(string: cloudURLString)?.lastPathComponent,
              !key.isEmpty else { return }
        do {
            try await coord.destination.delete(key: key)
        } catch {
            Self.logger.warning("Cloud delete failed (proceeding with local delete): \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Save Capture to History

    /// Save a capture result to history.
    /// - Parameter entryID: A pre-generated UUID so the caller can reference
    ///   this entry before the async save completes (e.g. to wire the cloud URL).
    /// - Returns: The UUID used for the new entry.
    @discardableResult
    func saveCapture(result: CaptureResult, entryID: UUID = UUID()) -> UUID {
        guard settings.historyEnabled, let store else { return entryID }

        pendingCloudURLs.begin(id: entryID)
        let entryDir = store.entriesDirectory.appendingPathComponent(entryID.uuidString, isDirectory: true)
        let fm = FileManager.default
        let shouldIndexOCR = settings.historyAutoOCRIndex
        let ocrLanguages = OCRTextFormatter.recognitionLanguages(primaryLanguage: settings.ocrPrimaryLanguage)
            ?? ["zh-Hans", "en-US"]

        Task.detached(priority: .utility) {
            do {
                try fm.createDirectory(at: entryDir, withIntermediateDirectories: true)

                // Save full image
                let fullImageName = "capture.png"
                let fullImageURL = entryDir.appendingPathComponent(fullImageName)
                let rep = NSBitmapImageRep(cgImage: result.image)
                guard let pngData = rep.representation(using: .png, properties: [:]) else {
                    throw HistorySaveError.pngEncodingFailed
                }
                try pngData.write(to: fullImageURL)

                // Generate and save thumbnail
                let thumbName = "thumbnail.jpg"
                let thumbURL = entryDir.appendingPathComponent(thumbName)
                if let thumbData = ThumbnailGenerator.generateThumbnail(from: result.image) {
                    try thumbData.write(to: thumbURL)
                }

                let mode: HistoryCaptureMode = switch result.mode {
                case .area: .area
                case .fullscreen: .fullscreen
                case .window: .window
                case .scrolling: .area
                }

                let appName = result.appName
                    ?? NSWorkspace.shared.frontmostApplication?.localizedName
                let bundleID = result.appBundleIdentifier
                    ?? NSWorkspace.shared.frontmostApplication?.bundleIdentifier
                let resolvedSourceURL = BrowserURLResolver.resolveActiveURL(forBundleID: bundleID)

                let entry = HistoryEntry(
                    id: entryID,
                    captureMode: mode,
                    imageWidth: result.image.width,
                    imageHeight: result.image.height,
                    sourceAppName: appName,
                    sourceAppBundleID: bundleID,
                    sourceWindowTitle: result.windowName,
                    thumbnailFileName: thumbName,
                    fullImageFileName: fullImageName,
                    fileSize: Int64(pngData.count),
                    sourceURL: resolvedSourceURL
                )

                try store.insert(entry)

                await MainActor.run { self.finishPendingHistoryInsert(id: entryID) }

                if shouldIndexOCR {
                    if let regions = try? await TextRecognizer.recognize(
                        image: result.image,
                        languages: ocrLanguages,
                        level: .accurate
                    ), !regions.isEmpty {
                        let text = OCRTextFormatter.join(regions, keepLineBreaks: true)
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        if !text.isEmpty {
                            _ = try? store.setOCRText(id: entryID, text: text)
                            await MainActor.run { self.loadEntries() }
                        }
                    }
                }
            } catch {
                Self.logger.error("Failed to save capture to history: \(error.localizedDescription, privacy: .public)")
                await MainActor.run { self.cancelPendingHistoryInsert(id: entryID) }
            }
        }
        return entryID
    }

    // MARK: - Save Recording to History

    @discardableResult
    func saveRecording(
        url: URL,
        mode: HistoryCaptureMode,
        entryID: UUID = UUID(),
        cursorTelemetryURL: URL? = nil,
        info: HistoryRecordingInfo? = nil
    ) -> UUID {
        guard settings.historyEnabled, let store else { return entryID }

        pendingCloudURLs.begin(id: entryID)
        let entryDir = store.entriesDirectory.appendingPathComponent(entryID.uuidString, isDirectory: true)
        let fm = FileManager.default

        Task.detached(priority: .utility) {
            do {
                try fm.createDirectory(at: entryDir, withIntermediateDirectories: true)

                let fileName = url.lastPathComponent
                let destURL = entryDir.appendingPathComponent(fileName)
                try fm.copyItem(at: url, to: destURL)

                let fileSize = (try? fm.attributesOfItem(atPath: destURL.path)[.size] as? Int64) ?? 0
                if let cursorTelemetryURL {
                    try? fm.copyItem(at: cursorTelemetryURL, to: entryDir.appendingPathComponent(HistoryRecordingSource.cursorFileName))
                }
                if let info, let data = try? JSONEncoder().encode(info) {
                    try? data.write(to: entryDir.appendingPathComponent(HistoryRecordingSource.infoFileName))
                }

                let thumbName = "thumbnail.jpg"
                let thumbURL = entryDir.appendingPathComponent(thumbName)
                if let thumbImage = await Self.extractFirstFrame(from: destURL),
                   let thumbData = ThumbnailGenerator.generateThumbnail(from: thumbImage) {
                    try thumbData.write(to: thumbURL)
                }

                let entry = HistoryEntry(
                    id: entryID,
                    captureMode: mode,
                    imageWidth: 0,
                    imageHeight: 0,
                    sourceAppName: NSWorkspace.shared.frontmostApplication?.localizedName,
                    sourceAppBundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
                    thumbnailFileName: thumbName,
                    fullImageFileName: fileName,
                    fileSize: fileSize
                )

                try store.insert(entry)
                await MainActor.run { self.finishPendingHistoryInsert(id: entryID) }
            } catch {
                await MainActor.run { self.cancelPendingHistoryInsert(id: entryID) }
            }
        }
        return entryID
    }

    private func finishPendingHistoryInsert(id: UUID) {
        _ = pendingCloudURLs.finish(id: id)
        loadEntries()
    }

    private func cancelPendingHistoryInsert(id: UUID) {
        pendingCloudURLs.cancel(id: id)
    }

    private func persistHeldCloudURLs(using store: HistoryStore) {
        for (id, cloudURL) in pendingCloudURLs.heldURLsForPersistence {
            do {
                if try store.setCloudURL(id: id, url: cloudURL) {
                    pendingCloudURLs.completePersistence(id: id)
                }
            } catch {
                // Keep the URL in the tracker so a later load can retry.
                Self.logger.error("Failed to persist pending cloud URL: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private static func extractFirstFrame(from videoURL: URL) async -> CGImage? {
        let asset = AVAsset(url: videoURL)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 640, height: 640)
        do {
            let (image, _) = try await generator.image(at: .zero)
            return image
        } catch {
            return nil
        }
    }

    // MARK: - Actions

    func deleteEntry(_ entry: HistoryEntry) {
        guard let store else { return }
        do {
            try store.delete(id: entry.id)
            let entryDir = store.entriesDirectory.appendingPathComponent(entry.id.uuidString, isDirectory: true)
            try? FileManager.default.removeItem(at: entryDir)
            clearDragFileCache(for: entry)
            thumbnailCache.removeObject(forKey: thumbnailCacheKey(for: entry))
            loadEntries()
        } catch {
            Self.logger.error("Failed to delete history entry: \(error.localizedDescription, privacy: .public)")
        }
    }

    func clearAll() {
        guard let store else { return }
        do {
            try HistoryCleanup.clearAll(store: store)
            clearDragFileCaches()
            thumbnailCache.removeAllObjects()
            loadEntries()
        } catch {
            Self.logger.error("Failed to clear history: \(error.localizedDescription, privacy: .public)")
        }
    }

    func fullImageURL(for entry: HistoryEntry) -> URL? {
        guard let store else { return nil }
        let url = store.entriesDirectory
            .appendingPathComponent(entry.id.uuidString, isDirectory: true)
            .appendingPathComponent(entry.fullImageFileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func thumbnailURL(for entry: HistoryEntry) -> URL? {
        guard let store else { return nil }
        let url = store.entriesDirectory
            .appendingPathComponent(entry.id.uuidString, isDirectory: true)
            .appendingPathComponent(entry.thumbnailFileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private func thumbnailCacheKey(for entry: HistoryEntry) -> NSString {
        "\(entry.id.uuidString)-\(entry.fileSize)-\(entry.imageWidth)x\(entry.imageHeight)" as NSString
    }

    /// Synchronous in-memory cache lookup (0ms, no disk I/O).
    func cachedThumbnail(for entry: HistoryEntry) -> NSImage? {
        thumbnailCache.object(forKey: thumbnailCacheKey(for: entry))
    }

    /// Loads and decodes a history thumbnail off the main thread, caching the
    /// result in a bounded `NSCache` for smooth History grid scrolling.
    func loadThumbnail(for entry: HistoryEntry) async -> NSImage? {
        let cacheKey = thumbnailCacheKey(for: entry)
        if let cached = thumbnailCache.object(forKey: cacheKey) {
            return cached
        }
        guard let url = thumbnailURL(for: entry) else { return nil }
        let decoded: NSImage? = await Task.detached(priority: .utility) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                return NSImage(contentsOf: url)
            }
            return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        }.value
        if let decoded {
            thumbnailCache.setObject(decoded, forKey: cacheKey)
        }
        return decoded
    }

    func loadFullImage(for entry: HistoryEntry) -> CGImage? {
        guard let url = fullImageURL(for: entry) else { return nil }
        return Self.loadCGImage(from: url)
    }

    func prepareDragFile(for entry: HistoryEntry) {
        guard isScreenshot(entry) else { return }
        if let cachedURL = dragFileURLs[entry.id] {
            if FileManager.default.isReadableFile(atPath: cachedURL.path) {
                return
            }
            dragFileURLs[entry.id] = nil
        }

        guard dragFileURLs[entry.id] == nil,
              dragPreparationTasks[entry.id] == nil,
              let fullURL = fullImageURL(for: entry) else { return }

        let id = entry.id
        let output = settings.screenshotOutputOptions
        let date = entry.createdAt
        let sourceAppName = entry.sourceAppName
        let sourceWindowTitle = entry.sourceWindowTitle
        let template = settings.screenshotFilenameTemplate

        dragPreparationTasks[id] = Task { [weak self] in
            let preparedURL = await Task.detached(priority: .utility) { () -> URL? in
                guard let image = Self.loadCGImage(from: fullURL) else { return nil }
                let store = QuickAccessDragFileStore()
                return try? store.fileURL(
                    for: image,
                    id: id,
                    output: output,
                    date: date,
                    sourceAppName: sourceAppName,
                    sourceWindowTitle: sourceWindowTitle,
                    template: template
                )
            }.value
            let wasCancelled = Task.isCancelled

            await MainActor.run {
                guard let self else {
                    if let preparedURL {
                        try? FileManager.default.removeItem(at: preparedURL)
                    }
                    return
                }

                self.dragPreparationTasks[id] = nil
                guard let preparedURL else { return }
                if wasCancelled || self.dragFileURLs[id] != nil {
                    try? FileManager.default.removeItem(at: preparedURL)
                    return
                }
                self.dragFileURLs[id] = preparedURL
            }
        }
    }

    func dragFileURL(for entry: HistoryEntry) -> URL? {
        guard isScreenshot(entry) else { return nil }
        if let cachedURL = dragFileURLs[entry.id] {
            if FileManager.default.isReadableFile(atPath: cachedURL.path) {
                return cachedURL
            }
            dragFileURLs[entry.id] = nil
        }

        dragPreparationTasks[entry.id]?.cancel()
        dragPreparationTasks[entry.id] = nil

        guard let image = loadFullImage(for: entry) else { return nil }

        do {
            let fileURL = try dragFileStore.fileURL(
                for: image,
                id: entry.id,
                output: settings.screenshotOutputOptions,
                date: entry.createdAt,
                sourceAppName: entry.sourceAppName,
                sourceWindowTitle: entry.sourceWindowTitle,
                template: settings.screenshotFilenameTemplate
            )
            dragFileURLs[entry.id] = fileURL
            return fileURL
        } catch {
            return nil
        }
    }

    func editEntry(_ entry: HistoryEntry) {
        if !isScreenshot(entry) {
            if let videoURL = fullImageURL(for: entry) {
                onEditRecording?(HistoryRecordingSource(entry: entry, videoURL: videoURL))
            }
            return
        }
        guard let image = loadFullImage(for: entry) else { return }

        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }
            ?? NSScreen.main

        annotationWindow?.close()
        annotationWindow = nil
        let window = AnnotationEditorWindow(
            image: image,
            anchorScreen: screen,
            sourceAppName: entry.sourceAppName,
            sourceWindowTitle: entry.sourceWindowTitle,
            captureDate: entry.createdAt,
            screenshotOutput: settings.screenshotOutputOptions,
            screenshotFilenameTemplate: settings.screenshotFilenameTemplate,
            onSave: { [weak self] rendered in
                self?.replaceImage(for: entry, with: rendered)
                self?.annotationWindow = nil
                return true
            },
            onCopy: { [weak self] rendered in
                self?.copyScreenshotToClipboard(rendered)
                self?.annotationWindow = nil
            },
            onPin: { [weak self] rendered, frame in
                self?.pinImage(
                    rendered,
                    anchor: frame,
                    sourceAppName: entry.sourceAppName,
                    sourceWindowTitle: entry.sourceWindowTitle,
                    date: entry.createdAt
                )
                self?.annotationWindow = nil
            },
            onClose: { [weak self] in
                self?.annotationWindow = nil
            }
        )
        annotationWindow = window
        window.show()
    }

    private func replaceImage(for entry: HistoryEntry, with image: CGImage) {
        guard isScreenshot(entry),
              let store,
              let fullURL = fullImageURL(for: entry),
              let thumbnailURL = thumbnailURL(for: entry) else { return }

        Task.detached(priority: .utility) {
            guard let pngData = ImageUtilities.pngData(from: image) else { return }
            do {
                try pngData.write(to: fullURL, options: [.atomic])
                if let thumbnailData = ThumbnailGenerator.generateThumbnail(from: image) {
                    try thumbnailData.write(to: thumbnailURL, options: [.atomic])
                }

                let updated = HistoryEntry(
                    id: entry.id,
                    createdAt: entry.createdAt,
                    captureMode: entry.captureMode,
                    imageWidth: image.width,
                    imageHeight: image.height,
                    sourceAppName: entry.sourceAppName,
                    sourceAppBundleID: entry.sourceAppBundleID,
                    sourceWindowTitle: entry.sourceWindowTitle,
                    thumbnailFileName: entry.thumbnailFileName,
                    fullImageFileName: entry.fullImageFileName,
                    annotationFileName: entry.annotationFileName,
                    fileSize: Int64(pngData.count),
                    // The edited bitmap no longer matches any existing uploaded object.
                    cloudURL: nil
                )
                try store.update(updated)
                await MainActor.run {
                    self.clearDragFileCache(for: entry)
                    self.loadEntries()
                }
            } catch {
                return
            }
        }
    }

    func isScreenshot(_ entry: HistoryEntry) -> Bool {
        switch entry.captureMode {
        case .area, .fullscreen, .window, .pdfPage:
            return true
        case .recording, .gif:
            return false
        }
    }

    nonisolated private static func loadCGImage(from url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private func clearDragFileCache(for entry: HistoryEntry) {
        clearDragFileCache(for: entry.id)
    }

    private func clearDragFileCache(for id: UUID) {
        dragPreparationTasks[id]?.cancel()
        dragPreparationTasks[id] = nil
        if let fileURL = dragFileURLs.removeValue(forKey: id) {
            try? FileManager.default.removeItem(at: fileURL)
        }
        try? dragFileStore.removeFile(for: id)
    }

    private func clearDragFileCaches() {
        for task in dragPreparationTasks.values {
            task.cancel()
        }
        dragPreparationTasks.removeAll()
        for fileURL in dragFileURLs.values {
            try? FileManager.default.removeItem(at: fileURL)
        }
        dragFileURLs.removeAll()
    }

    @discardableResult
    func copyScreenshotToClipboard(
        _ image: CGImage,
        preferredFileURL: URL? = nil,
        pasteboard: NSPasteboard = .general
    ) -> Bool {
        let temporaryFileStore = QuickAccessDragFileStore()
        return ScreenshotClipboard.copy(
            image,
            content: settings.screenshotClipboardContent,
            imageFormat: settings.screenshotClipboardFormat,
            pasteboard: pasteboard
        ) {
            if let preferredFileURL,
               FileManager.default.isReadableFile(atPath: preferredFileURL.path) {
                return preferredFileURL
            }
            return try temporaryFileStore.fileURL(
                for: image,
                id: UUID(),
                output: self.settings.screenshotOutputOptions,
                template: self.settings.screenshotFilenameTemplate
            )
        }
    }

    private func pinImage(
        _ image: CGImage,
        anchor: CGRect?,
        sourceAppName: String?,
        sourceWindowTitle: String?,
        date: Date
    ) {
        let controller = PinnedScreenshotController(
            image: image,
            anchorRect: anchor,
            cornerRadius: settings.pinCornerRadius,
            defaultOpacity: settings.pinDefaultOpacity,
            onCopy: { [weak self] in
                self?.copyScreenshotToClipboard(image)
            },
            onSave: { [weak self] in
                self?.saveImageToExportLocation(
                    image,
                    sourceAppName: sourceAppName,
                    sourceWindowTitle: sourceWindowTitle,
                    date: date
                )
            },
            onDidClose: { [weak self] controllerID in
                self?.pinnedControllers.removeAll { $0.id == controllerID }
            }
        )
        pinnedControllers.append(controller)
        controller.show()
    }

    private func saveImageToExportLocation(
        _ image: CGImage,
        sourceAppName: String?,
        sourceWindowTitle: String?,
        date: Date
    ) {
        let output = settings.screenshotOutputOptions
        guard let data = ImageEncoders.default.encode(
            image, format: output.format, quality: output.quality
        ) else { return }

        let directory = settings.screenshotMonthlyFolders
            ? FileNaming.monthlyDirectory(in: settings.exportLocation)
            : settings.exportLocation
        let url = FileNaming.generateFileURL(
            in: directory,
            type: .screenshot,
            format: output.format.fileFormat,
            date: date,
            sourceAppName: sourceAppName,
            sourceWindowTitle: sourceWindowTitle,
            template: settings.screenshotFilenameTemplate
        )
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: url)
    }

    func copyToClipboard(_ entry: HistoryEntry) {
        guard let sourceURL = fullImageURL(for: entry) else { return }

        switch entry.captureMode {
        case .recording, .gif:
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.writeObjects([sourceURL as NSURL])

        case .area, .fullscreen, .window, .pdfPage:
            guard let image = Self.loadCGImage(from: sourceURL) else { return }
            copyScreenshotToClipboard(image, preferredFileURL: sourceURL)
        }
    }

    func saveToFile(_ entry: HistoryEntry) {
        guard let sourceURL = fullImageURL(for: entry) else { return }
        let fileFormat = preferredFileFormat(for: entry, sourceURL: sourceURL)
        let captureType = preferredCaptureType(for: entry)
        let sourceAppName: String? = switch captureType {
        case .screenshot:
            entry.sourceAppName
        case .recording:
            nil
        }
        let sourceWindowTitle: String? = switch captureType {
        case .screenshot:
            entry.sourceWindowTitle
        case .recording:
            nil
        }
        let filenameTemplate: String? = switch captureType {
        case .screenshot:
            settings.screenshotFilenameTemplate
        case .recording:
            nil
        }

        let panel = NSSavePanel()
        panel.nameFieldStringValue = FileNaming.generateFileName(
            for: captureType,
            format: fileFormat,
            date: entry.createdAt,
            sourceAppName: sourceAppName,
            sourceWindowTitle: sourceWindowTitle,
            template: filenameTemplate
        )
        panel.allowedContentTypes = [fileFormat.contentType]
        panel.canCreateDirectories = true

        if panel.runModal() == .OK, let destURL = panel.url {
            let exportQuality = settings.exportQuality
            Task.detached(priority: .utility) {
                do {
                    try await Self.writeHistoryEntry(
                        from: sourceURL,
                        to: destURL,
                        as: fileFormat,
                        exportQuality: exportQuality
                    )
                } catch {
                    Self.logger.error("Failed to save history entry to file: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
    }

    /// Combines the screenshots among `entries` into one PDF, one capture per page.
    /// By default sorts oldest-first (for chronological history groups); pass `preserveOrder: true`
    /// for ordered PDF collections.
    func exportAsPDF(
        _ entries: [HistoryEntry],
        preserveOrder: Bool = false,
        defaultFileName: String? = nil
    ) {
        let filtered = entries.filter { preferredCaptureType(for: $0) == .screenshot }
        let screenshots = preserveOrder ? filtered : filtered.sorted { $0.createdAt < $1.createdAt }
        let imageURLs = screenshots.compactMap { fullImageURL(for: $0) }
        guard let first = screenshots.first, !imageURLs.isEmpty else { return }

        let panel = NSSavePanel()
        if let defaultFileName, !defaultFileName.isEmpty {
            panel.nameFieldStringValue = defaultFileName.lowercased().hasSuffix(".pdf")
                ? defaultFileName
                : "\(defaultFileName).pdf"
        } else {
            panel.nameFieldStringValue = "Kael Shot \(first.createdAt.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())).pdf"
        }
        panel.allowedContentTypes = [.pdf]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let destURL = panel.url else { return }

        Task.detached(priority: .utility) {
            if !Self.writePDF(pages: imageURLs, to: destURL) {
                Self.logger.error("Failed to export history as PDF")
            }
        }
    }

    func exportCollectionAsPDF(_ collection: HistoryCollection) {
        guard let store,
              let entries = try? store.fetchCollectionEntries(collectionID: collection.id),
              !entries.isEmpty else { return }
        exportAsPDF(entries, preserveOrder: true, defaultFileName: collection.title)
    }

    /// Writes `collection`'s ordered pages directly to `destinationURL`. Used by export and tests.
    @discardableResult
    func writeCollectionPDF(_ collectionID: UUID, to destinationURL: URL) -> Bool {
        guard let store,
              let entries = try? store.fetchCollectionEntries(collectionID: collectionID) else {
            return false
        }
        let urls = entries.compactMap { fullImageURL(for: $0) }
        return Self.writePDF(pages: urls, to: destinationURL)
    }

    nonisolated static func writePDF(pages imageURLs: [URL], to destinationURL: URL) -> Bool {
        let document = PDFDocument()
        for url in imageURLs {
            guard let image = NSImage(contentsOf: url), let page = PDFPage(image: image) else { continue }
            document.insert(page, at: document.pageCount)
        }
        return document.pageCount > 0 && document.write(to: destinationURL)
    }

    func showInFinder(_ entry: HistoryEntry) {
        guard let url = fullImageURL(for: entry) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func enabledHistoryPlugins() -> [InstalledPlugin] {
        pluginCoordinator?.enabledPlugins(for: .history) ?? []
    }

    func sendToPlugin(_ plugin: InstalledPlugin, entry: HistoryEntry) {
        guard isScreenshot(entry),
              let imageURL = fullImageURL(for: entry),
              let pluginCoordinator else { return }
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }
            ?? NSScreen.main
        pluginCoordinator.run(
            plugin: plugin,
            imageURL: imageURL,
            width: entry.imageWidth,
            height: entry.imageHeight,
            sourceAppName: entry.sourceAppName,
            sourceWindowTitle: entry.sourceWindowTitle,
            capturedAt: entry.createdAt,
            screen: screen
        )
    }

    func sendToPlugin(_ plugin: InstalledPlugin, entries: [HistoryEntry]) {
        for entry in entries where isScreenshot(entry) {
            sendToPlugin(plugin, entry: entry)
        }
    }

    private func preferredCaptureType(for entry: HistoryEntry) -> CaptureType {
        switch entry.captureMode {
        case .recording, .gif:
            return .recording
        case .area, .fullscreen, .window, .pdfPage:
            return .screenshot
        }
    }

    private func preferredFileFormat(for entry: HistoryEntry, sourceURL: URL) -> FileFormat {
        switch entry.captureMode {
        case .gif:
            return .gif
        case .recording:
            return .mp4
        case .area, .fullscreen, .window, .pdfPage:
            return FileFormat(pathExtension: sourceURL.pathExtension) ?? .png
        }
    }

    private static func writeHistoryEntry(
        from sourceURL: URL,
        to destinationURL: URL,
        as fileFormat: FileFormat,
        exportQuality: ExportQuality
    ) async throws {
        switch fileFormat {
        case .gif:
            if FileFormat(pathExtension: sourceURL.pathExtension) == .gif {
                try copyItemReplacingExisting(from: sourceURL, to: destinationURL)
            } else {
                try await exportVideo(from: sourceURL, to: destinationURL, format: .gif, exportQuality: exportQuality)
            }
        case .mp4:
            if FileFormat(pathExtension: sourceURL.pathExtension) == .mp4 {
                try copyItemReplacingExisting(from: sourceURL, to: destinationURL)
            } else {
                try await exportVideo(from: sourceURL, to: destinationURL, format: .mp4, exportQuality: exportQuality)
            }
        case .png, .jpeg, .heic, .mov:
            try copyItemReplacingExisting(from: sourceURL, to: destinationURL)
        }
    }

    private static func exportVideo(
        from sourceURL: URL,
        to destinationURL: URL,
        format: ExportFormat,
        exportQuality: ExportQuality
    ) async throws {
        try removeExistingItemIfNeeded(at: destinationURL)
        _ = try await VideoExporter.export(
            source: sourceURL,
            options: ExportOptions(
                format: format,
                quality: exportQuality,
                destination: destinationURL
            )
        )
    }

    private static func copyItemReplacingExisting(from sourceURL: URL, to destinationURL: URL) throws {
        try removeExistingItemIfNeeded(at: destinationURL)
        try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
    }

    private static func removeExistingItemIfNeeded(at url: URL) throws {
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: url.path) {
            try fileManager.removeItem(at: url)
        }
    }

    func runCleanup() {
        guard let store else { return }
        let retention = HistoryRetention(rawValue: settings.historyRetention) ?? .oneMonth
        do {
            let removed = try HistoryCleanup.enforce(store: store, retention: retention)
            if removed > 0 {
                Self.logger.info("History cleanup: removed \(removed, privacy: .public) expired entries")
                loadEntries()
            }
        } catch {
            Self.logger.error("History cleanup failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func entryCount(for filter: HistoryFilter) -> Int {
        guard let store else { return 0 }
        return (try? store.count(filter: filter)) ?? 0
    }
}

/// How a recording was made, kept next to it in history so it can be edited again later.
struct HistoryRecordingInfo: Codable, Equatable {
    var showsCursor: Bool
    var recordingAreaWidth: Double
    var recordingAreaHeight: Double
}

/// A recording in history, with whatever the editor needs that was saved alongside it.
struct HistoryRecordingSource {
    static let cursorFileName = "cursor.json"
    static let infoFileName = "recording.json"

    let videoURL: URL
    let mode: HistoryCaptureMode
    let cursorTelemetryURL: URL?
    let info: HistoryRecordingInfo?

    init(entry: HistoryEntry, videoURL: URL) {
        let dir = videoURL.deletingLastPathComponent()
        let cursorURL = dir.appendingPathComponent(Self.cursorFileName)
        self.videoURL = videoURL
        self.mode = entry.captureMode
        self.cursorTelemetryURL = FileManager.default.fileExists(atPath: cursorURL.path) ? cursorURL : nil
        self.info = (try? Data(contentsOf: dir.appendingPathComponent(Self.infoFileName)))
            .flatMap { try? JSONDecoder().decode(HistoryRecordingInfo.self, from: $0) }
    }
}

