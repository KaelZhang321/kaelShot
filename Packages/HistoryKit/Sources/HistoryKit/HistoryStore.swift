// Packages/HistoryKit/Sources/HistoryKit/HistoryStore.swift
import Foundation
import GRDB

/// Filter for querying history entries.
public enum HistoryFilter: String, Sendable, Equatable, CaseIterable {
    case all
    case favorites
    case screenshots  // area, fullscreen, window
    case recordings   // recording, gif
    case collections  // PDF decks / collections
    case aiRecords    // entries with AI summary
    case shared       // entries with cloud share URL
    case trash        // soft-deleted entries
}

public enum HistoryTimeRange: String, Sendable, Equatable, CaseIterable {
    case all
    case today
    case last7Days
    case last30Days

    public func cutoffDate(from now: Date = Date()) -> Date? {
        let cal = Calendar.current
        switch self {
        case .all: return nil
        case .today: return cal.startOfDay(for: now)
        case .last7Days: return cal.date(byAdding: .day, value: -7, to: now)
        case .last30Days: return cal.date(byAdding: .day, value: -30, to: now)
        }
    }
}

public struct HistoryStorageBreakdown: Sendable, Equatable {
    public let totalBytes: Int64
    public let screenshotsBytes: Int64
    public let recordingsBytes: Int64
    public let trashBytes: Int64
    public let activeCount: Int
    public let trashCount: Int

    public init(
        totalBytes: Int64 = 0,
        screenshotsBytes: Int64 = 0,
        recordingsBytes: Int64 = 0,
        trashBytes: Int64 = 0,
        activeCount: Int = 0,
        trashCount: Int = 0
    ) {
        self.totalBytes = totalBytes
        self.screenshotsBytes = screenshotsBytes
        self.recordingsBytes = recordingsBytes
        self.trashBytes = trashBytes
        self.activeCount = activeCount
        self.trashCount = trashCount
    }
}

/// Persistent store for capture history backed by SQLite via GRDB.
public final class HistoryStore: Sendable {
    private let dbQueue: DatabaseQueue

    /// The root directory for all history data (database + entry folders).
    public let storageDirectory: URL

    /// Directory where per-entry image folders live.
    public var entriesDirectory: URL {
        storageDirectory.appendingPathComponent("entries", isDirectory: true)
    }

    public init(directory: URL? = nil) throws {
        let base = directory ?? Self.defaultDirectory()
        self.storageDirectory = base

        let fm = FileManager.default
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        try fm.createDirectory(
            at: base.appendingPathComponent("entries", isDirectory: true),
            withIntermediateDirectories: true
        )

        let dbPath = base.appendingPathComponent("history.sqlite").path
        var config = Configuration()
        config.foreignKeysEnabled = true
        dbQueue = try DatabaseQueue(path: dbPath, configuration: config)
        try migrate()
    }

    private static func defaultDirectory() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return appSupport
            .appendingPathComponent("com.kaelzhang.kaelshot", isDirectory: true)
            .appendingPathComponent("history", isDirectory: true)
    }

    private func migrate() throws {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1_create_history") { db in
            try db.create(table: HistoryEntry.databaseTableName) { t in
                t.column("id", .text).primaryKey()
                t.column("createdAt", .datetime).notNull().indexed()
                t.column("captureMode", .text).notNull()
                t.column("imageWidth", .integer).notNull()
                t.column("imageHeight", .integer).notNull()
                t.column("sourceAppName", .text)
                t.column("sourceAppBundleID", .text)
                t.column("sourceWindowTitle", .text)
                t.column("thumbnailFileName", .text).notNull()
                t.column("fullImageFileName", .text).notNull()
                t.column("annotationFileName", .text)
                t.column("fileSize", .integer).notNull()
            }
        }
        migrator.registerMigration("v2_add_cloud_url") { db in
            try db.alter(table: HistoryEntry.databaseTableName) { t in
                t.add(column: "cloudURL", .text)
            }
        }
        migrator.registerMigration("v3_add_history_collections") { db in
            try db.create(table: HistoryCollection.databaseTableName) { t in
                t.column("id", .text).primaryKey()
                t.column("title", .text).notNull()
                t.column("createdAt", .datetime).notNull().indexed()
                t.column("updatedAt", .datetime).notNull().indexed()
            }
            try db.create(table: HistoryCollectionItem.databaseTableName) { t in
                t.column("id", .text).primaryKey()
                t.column("collectionID", .text).notNull()
                    .references(HistoryCollection.databaseTableName, onDelete: .cascade)
                    .indexed()
                t.column("entryID", .text).notNull()
                    .references(HistoryEntry.databaseTableName, onDelete: .cascade)
                    .indexed()
                t.column("sortOrder", .integer).notNull()
            }
        }
        migrator.registerMigration("v4_add_search_and_management") { db in
            try db.alter(table: HistoryEntry.databaseTableName) { t in
                t.add(column: "ocrText", .text)
                t.add(column: "aiSummary", .text)
                t.add(column: "userNote", .text)
                t.add(column: "isFavorite", .boolean).notNull().defaults(to: false)
                t.add(column: "folderName", .text)
                t.add(column: "deletedAt", .datetime)
            }
            try db.execute(sql: """
                CREATE VIRTUAL TABLE IF NOT EXISTS history_entries_fts USING fts5(
                    entryID UNINDEXED,
                    sourceAppName,
                    sourceWindowTitle,
                    ocrText,
                    aiSummary,
                    userNote,
                    folderName,
                    tokenize = 'unicode61'
                )
                """)
            try db.execute(sql: """
                INSERT INTO history_entries_fts(entryID, sourceAppName, sourceWindowTitle, ocrText, aiSummary, userNote, folderName)
                SELECT id, COALESCE(sourceAppName, ''), COALESCE(sourceWindowTitle, ''), COALESCE(ocrText, ''), COALESCE(aiSummary, ''), COALESCE(userNote, ''), COALESCE(folderName, '')
                FROM \(HistoryEntry.databaseTableName)
                """)
        }
        migrator.registerMigration("v5_add_tags") { db in
            try db.alter(table: HistoryEntry.databaseTableName) { t in
                t.add(column: "tagsJSON", .text)
            }
            try db.execute(sql: "DROP TABLE IF EXISTS history_entries_fts")
            try db.execute(sql: """
                CREATE VIRTUAL TABLE history_entries_fts USING fts5(
                    entryID UNINDEXED,
                    sourceAppName,
                    sourceWindowTitle,
                    ocrText,
                    aiSummary,
                    userNote,
                    folderName,
                    tagsText,
                    tokenize = 'unicode61'
                )
                """)
            try db.execute(sql: """
                INSERT INTO history_entries_fts(entryID, sourceAppName, sourceWindowTitle, ocrText, aiSummary, userNote, folderName, tagsText)
                SELECT id, COALESCE(sourceAppName, ''), COALESCE(sourceWindowTitle, ''), COALESCE(ocrText, ''), COALESCE(aiSummary, ''), COALESCE(userNote, ''), COALESCE(folderName, ''), COALESCE(tagsJSON, '')
                FROM \(HistoryEntry.databaseTableName)
                """)
        }
        migrator.registerMigration("v6_add_source_url") { db in
            try db.alter(table: HistoryEntry.databaseTableName) { t in
                t.add(column: "sourceURL", .text)
            }
            try db.execute(sql: "DROP TABLE IF EXISTS history_entries_fts")
            try db.execute(sql: """
                CREATE VIRTUAL TABLE history_entries_fts USING fts5(
                    entryID UNINDEXED,
                    sourceAppName,
                    sourceWindowTitle,
                    ocrText,
                    aiSummary,
                    userNote,
                    folderName,
                    tagsText,
                    sourceURL,
                    tokenize = 'unicode61'
                )
                """)
            try db.execute(sql: """
                INSERT INTO history_entries_fts(entryID, sourceAppName, sourceWindowTitle, ocrText, aiSummary, userNote, folderName, tagsText, sourceURL)
                SELECT id, COALESCE(sourceAppName, ''), COALESCE(sourceWindowTitle, ''), COALESCE(ocrText, ''), COALESCE(aiSummary, ''), COALESCE(userNote, ''), COALESCE(folderName, ''), COALESCE(tagsJSON, ''), COALESCE(sourceURL, '')
                FROM \(HistoryEntry.databaseTableName)
                """)
        }
        try migrator.migrate(dbQueue)
    }

    private static func syncFTS(for entry: HistoryEntry, in db: Database) throws {
        try db.execute(sql: "DELETE FROM history_entries_fts WHERE entryID = ?", arguments: [entry.id])
        try db.execute(
            sql: """
                INSERT INTO history_entries_fts(entryID, sourceAppName, sourceWindowTitle, ocrText, aiSummary, userNote, folderName, tagsText, sourceURL)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
            arguments: [
                entry.id,
                entry.sourceAppName ?? "",
                entry.sourceWindowTitle ?? "",
                entry.ocrText ?? "",
                entry.aiSummary ?? "",
                entry.userNote ?? "",
                entry.folderName ?? "",
                entry.tags.joined(separator: " "),
                entry.sourceURL ?? "",
            ]
        )
    }

    private static func syncFTS(entryID: UUID, in db: Database) throws {
        if let entry = try HistoryEntry.fetchOne(db, id: entryID) {
            try syncFTS(for: entry, in: db)
        } else {
            try db.execute(sql: "DELETE FROM history_entries_fts WHERE entryID = ?", arguments: [entryID])
        }
    }

    // MARK: - Entry CRUD

    public func insert(_ entry: HistoryEntry) throws {
        try dbQueue.write { db in
            try entry.insert(db)
            try Self.syncFTS(for: entry, in: db)
        }
    }

    public func fetchAll(
        filter: HistoryFilter = .all,
        query: String = "",
        timeRange: HistoryTimeRange = .all,
        folderName: String? = nil,
        tag: String? = nil,
        onlyWithOCR: Bool = false,
        onlyAnnotated: Bool = false
    ) throws -> [HistoryEntry] {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return try dbQueue.read { db in
            if filter == .collections {
                return []
            }

            var request = HistoryEntry.all()

            switch filter {
            case .all:
                request = request
                    .filter(Column("deletedAt") == nil)
                    .filter(Column("captureMode") != HistoryCaptureMode.pdfPage.rawValue)
            case .favorites:
                request = request
                    .filter(Column("deletedAt") == nil)
                    .filter(Column("isFavorite") == true)
            case .screenshots:
                let modes: [HistoryCaptureMode] = [.area, .fullscreen, .window]
                request = request
                    .filter(Column("deletedAt") == nil)
                    .filter(modes.map(\.rawValue).contains(Column("captureMode")))
            case .recordings:
                let modes: [HistoryCaptureMode] = [.recording, .gif]
                request = request
                    .filter(Column("deletedAt") == nil)
                    .filter(modes.map(\.rawValue).contains(Column("captureMode")))
            case .aiRecords:
                request = request
                    .filter(Column("deletedAt") == nil)
                    .filter(Column("aiSummary") != nil && Column("aiSummary") != "")
            case .shared:
                request = request
                    .filter(Column("deletedAt") == nil)
                    .filter(Column("cloudURL") != nil && Column("cloudURL") != "")
            case .trash:
                request = request
                    .filter(Column("deletedAt") != nil)
            case .collections:
                return []
            }

            if let folderName, !folderName.isEmpty, filter != .trash {
                request = request.filter(Column("folderName") == folderName)
            }

            if onlyWithOCR, filter != .trash {
                request = request.filter(Column("ocrText") != nil && Column("ocrText") != "")
            }

            if onlyAnnotated, filter != .trash {
                request = request.filter(Column("annotationFileName") != nil && Column("annotationFileName") != "")
            }

            if let cutoff = timeRange.cutoffDate(), filter != .trash {
                request = request.filter(Column("createdAt") >= cutoff)
            }

            if !trimmedQuery.isEmpty {
                // Combine FTS5 prefix match + substring LIKE fallback so CJK partial queries always match.
                let ftsTokens = trimmedQuery
                    .split(whereSeparator: { $0.isWhitespace })
                    .map { token -> String in
                        let escaped = token.replacingOccurrences(of: "\"", with: "\"\"")
                        return "\"\(escaped)\"*"
                    }
                    .joined(separator: " ")

                var matchedIDs = Set<UUID>()
                if !ftsTokens.isEmpty,
                   let ftsIDs = try? UUID.fetchSet(
                       db,
                       sql: "SELECT entryID FROM history_entries_fts WHERE history_entries_fts MATCH ?",
                       arguments: [ftsTokens]
                   ) {
                    matchedIDs.formUnion(ftsIDs)
                }

                let likePattern = "%\(trimmedQuery)%"
                let likeIDs = try UUID.fetchSet(
                    db,
                    sql: """
                        SELECT id FROM \(HistoryEntry.databaseTableName)
                        WHERE COALESCE(ocrText, '') LIKE ?
                           OR COALESCE(aiSummary, '') LIKE ?
                           OR COALESCE(userNote, '') LIKE ?
                           OR COALESCE(sourceAppName, '') LIKE ?
                           OR COALESCE(sourceWindowTitle, '') LIKE ?
                           OR COALESCE(folderName, '') LIKE ?
                           OR COALESCE(tagsJSON, '') LIKE ?
                           OR COALESCE(sourceURL, '') LIKE ?
                           OR COALESCE(cloudURL, '') LIKE ?
                        """,
                    arguments: [likePattern, likePattern, likePattern, likePattern, likePattern, likePattern, likePattern, likePattern, likePattern]
                )
                matchedIDs.formUnion(likeIDs)

                guard !matchedIDs.isEmpty else { return [] }
                request = request.filter(matchedIDs.contains(Column("id")))
            }

            let rows = try request
                .order(Column("createdAt").desc)
                .fetchAll(db)

            if let tag, !tag.isEmpty, filter != .trash {
                return rows.filter { $0.tags.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) }
            }
            return rows
        }
    }

    /// Returns every entry row in the database, including `.pdfPage` rows. Used by cleanup.
    public func fetchAllIncludingCollectionPages() throws -> [HistoryEntry] {
        try dbQueue.read { db in
            try HistoryEntry
                .order(Column("createdAt").desc)
                .fetchAll(db)
        }
    }

    public func delete(id: UUID) throws {
        try dbQueue.write { db in
            _ = try HistoryEntry.deleteOne(db, id: id)
            try db.execute(sql: "DELETE FROM history_entries_fts WHERE entryID = ?", arguments: [id])
        }
    }

    @discardableResult
    public func setOCRText(id: UUID, text: String?) throws -> Bool {
        try dbQueue.write { db in
            let updated = try HistoryEntry
                .filter(id: id)
                .updateAll(db, Column("ocrText").set(to: text)) > 0
            if updated { try Self.syncFTS(entryID: id, in: db) }
            return updated
        }
    }

    @discardableResult
    public func setAISummary(id: UUID, summary: String?) throws -> Bool {
        try dbQueue.write { db in
            let updated = try HistoryEntry
                .filter(id: id)
                .updateAll(db, Column("aiSummary").set(to: summary)) > 0
            if updated { try Self.syncFTS(entryID: id, in: db) }
            return updated
        }
    }

    @discardableResult
    public func setUserNote(id: UUID, note: String?) throws -> Bool {
        try dbQueue.write { db in
            let updated = try HistoryEntry
                .filter(id: id)
                .updateAll(db, Column("userNote").set(to: note)) > 0
            if updated { try Self.syncFTS(entryID: id, in: db) }
            return updated
        }
    }

    @discardableResult
    public func setFavorite(id: UUID, isFavorite: Bool) throws -> Bool {
        try dbQueue.write { db in
            try HistoryEntry
                .filter(id: id)
                .updateAll(db, Column("isFavorite").set(to: isFavorite)) > 0
        }
    }

    @discardableResult
    public func setFolderName(id: UUID, folderName: String?) throws -> Bool {
        let normalized = folderName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = (normalized?.isEmpty == false) ? normalized : nil
        return try dbQueue.write { db in
            let updated = try HistoryEntry
                .filter(id: id)
                .updateAll(db, Column("folderName").set(to: value)) > 0
            if updated { try Self.syncFTS(entryID: id, in: db) }
            return updated
        }
    }

    @discardableResult
    public func setTags(_ tags: [String], id: UUID) throws -> Bool {
        var seen = Set<String>()
        var cleaned: [String] = []
        for raw in tags {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
            guard !trimmed.isEmpty else { continue }
            let key = trimmed.lowercased()
            if seen.insert(key).inserted {
                cleaned.append(trimmed)
            }
        }
        let encoded: String?
        if cleaned.isEmpty {
            encoded = nil
        } else if let data = try? JSONEncoder().encode(cleaned) {
            encoded = String(data: data, encoding: .utf8)
        } else {
            encoded = nil
        }
        return try dbQueue.write { db in
            let updated = try HistoryEntry
                .filter(id: id)
                .updateAll(db, Column("tagsJSON").set(to: encoded)) > 0
            if updated { try Self.syncFTS(entryID: id, in: db) }
            return updated
        }
    }

    public func fetchAllTags() throws -> [String] {
        try dbQueue.read { db in
            let jsons = try String.fetchAll(
                db,
                sql: """
                    SELECT tagsJSON
                    FROM \(HistoryEntry.databaseTableName)
                    WHERE deletedAt IS NULL AND tagsJSON IS NOT NULL AND tagsJSON != ''
                    """
            )
            var seen = Set<String>()
            var result: [String] = []
            for json in jsons {
                guard let data = json.data(using: .utf8),
                      let decoded = try? JSONDecoder().decode([String].self, from: data) else { continue }
                for tag in decoded {
                    let key = tag.lowercased()
                    if seen.insert(key).inserted {
                        result.append(tag)
                    }
                }
            }
            return result.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        }
    }

    @discardableResult
    public func clearCloudURL(id: UUID) throws -> Bool {
        try dbQueue.write { db in
            try HistoryEntry
                .filter(id: id)
                .updateAll(db, Column("cloudURL").set(to: nil)) > 0
        }
    }

    /// Returns active screenshot entries whose `ocrText` has not been indexed yet.
    public func fetchEntriesMissingOCR(limit: Int = 500) throws -> [HistoryEntry] {
        try dbQueue.read { db in
            let modes: [HistoryCaptureMode] = [.area, .fullscreen, .window]
            return try HistoryEntry
                .filter(Column("deletedAt") == nil)
                .filter(modes.map(\.rawValue).contains(Column("captureMode")))
                .filter(Column("ocrText") == nil || Column("ocrText") == "")
                .order(Column("createdAt").desc)
                .limit(limit)
                .fetchAll(db)
        }
    }

    /// Permanently deletes active, non-favorited entries older than `days` days
    /// (excluding collection pages) and returns them so disk files can be removed.
    public func purgeUnfavoritedOlderThan(days: Int, referenceDate: Date = Date()) throws -> [HistoryEntry] {
        guard days > 0,
              let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: referenceDate) else {
            return []
        }
        return try dbQueue.write { db in
            let targets = try HistoryEntry
                .filter(Column("deletedAt") == nil)
                .filter(Column("isFavorite") == false)
                .filter(Column("captureMode") != HistoryCaptureMode.pdfPage.rawValue)
                .filter(Column("createdAt") < cutoff)
                .fetchAll(db)
            for entry in targets {
                _ = try HistoryEntry.deleteOne(db, id: entry.id)
                try db.execute(sql: "DELETE FROM history_entries_fts WHERE entryID = ?", arguments: [entry.id])
            }
            return targets
        }
    }

    /// Returns active, non-favorited screenshots older than `days` days whose full-res
    /// original image is still distinct from their thumbnail file.
    public func fetchCompactableOriginalEntries(
        olderThanDays days: Int,
        referenceDate: Date = Date()
    ) throws -> [HistoryEntry] {
        guard days > 0,
              let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: referenceDate) else {
            return []
        }
        return try dbQueue.read { db in
            let modes: [HistoryCaptureMode] = [.area, .fullscreen, .window]
            return try HistoryEntry
                .filter(Column("deletedAt") == nil)
                .filter(Column("isFavorite") == false)
                .filter(modes.map(\.rawValue).contains(Column("captureMode")))
                .filter(Column("createdAt") < cutoff)
                .filter(Column("fullImageFileName") != Column("thumbnailFileName"))
                .fetchAll(db)
        }
    }

    /// Rewrites an entry to point `fullImageFileName` at its lightweight thumbnail
    /// after the full-resolution original PNG has been removed to save disk space.
    @discardableResult
    public func markCompactedToThumbnail(
        id: UUID,
        thumbnailFileName: String,
        fileSize: Int64
    ) throws -> Bool {
        try dbQueue.write { db in
            try HistoryEntry
                .filter(id: id)
                .updateAll(
                    db,
                    Column("fullImageFileName").set(to: thumbnailFileName),
                    Column("fileSize").set(to: fileSize)
                ) > 0
        }
    }

    @discardableResult
    public func moveToTrash(id: UUID, date: Date = Date()) throws -> Bool {
        try dbQueue.write { db in
            try HistoryEntry
                .filter(id: id)
                .updateAll(db, Column("deletedAt").set(to: date)) > 0
        }
    }

    @discardableResult
    public func restoreFromTrash(id: UUID) throws -> Bool {
        try dbQueue.write { db in
            try HistoryEntry
                .filter(id: id)
                .updateAll(db, Column("deletedAt").set(to: nil)) > 0
        }
    }

    /// Permanently deletes all soft-deleted entries from Trash and returns them for disk cleanup.
    public func emptyTrash() throws -> [HistoryEntry] {
        try dbQueue.write { db in
            let trashed = try HistoryEntry
                .filter(Column("deletedAt") != nil)
                .fetchAll(db)
            for entry in trashed {
                _ = try HistoryEntry.deleteOne(db, id: entry.id)
                try db.execute(sql: "DELETE FROM history_entries_fts WHERE entryID = ?", arguments: [entry.id])
            }
            return trashed
        }
    }

    public func fetchFolders() throws -> [String] {
        try dbQueue.read { db in
            try String.fetchAll(
                db,
                sql: """
                    SELECT DISTINCT folderName
                    FROM \(HistoryEntry.databaseTableName)
                    WHERE deletedAt IS NULL AND folderName IS NOT NULL AND folderName != ''
                    ORDER BY folderName COLLATE NOCASE ASC
                    """
            )
        }
    }

    public func storageBreakdown() throws -> HistoryStorageBreakdown {
        try dbQueue.read { db in
            let screenshotModes: [HistoryCaptureMode] = [.area, .fullscreen, .window]
            let recordingModes: [HistoryCaptureMode] = [.recording, .gif]
            let all = try HistoryEntry.fetchAll(db)
            var total: Int64 = 0
            var screenshots: Int64 = 0
            var recordings: Int64 = 0
            var trash: Int64 = 0
            var activeCount = 0
            var trashCount = 0
            for entry in all {
                total += entry.fileSize
                if entry.deletedAt != nil {
                    trash += entry.fileSize
                    trashCount += 1
                } else {
                    if entry.captureMode != .pdfPage {
                        activeCount += 1
                    }
                    if screenshotModes.contains(entry.captureMode) {
                        screenshots += entry.fileSize
                    } else if recordingModes.contains(entry.captureMode) {
                        recordings += entry.fileSize
                    }
                }
            }
            return HistoryStorageBreakdown(
                totalBytes: total,
                screenshotsBytes: screenshots,
                recordingsBytes: recordings,
                trashBytes: trash,
                activeCount: activeCount,
                trashCount: trashCount
            )
        }
    }

    /// Set or clear the cloud share URL for a capture.
    /// Returns whether a row matched `id`. Callers can use a `false` result to
    /// defer an update while an asynchronous history insert is still pending.
    @discardableResult
    public func setCloudURL(id: UUID, url: String?) throws -> Bool {
        try dbQueue.write { db in
            try HistoryEntry
                .filter(id: id)
                .updateAll(db, Column("cloudURL").set(to: url)) > 0
        }
    }

    /// Deletes entries older than `date`, excluding favorites and any entry currently
    /// referenced by a collection so imported PDFs and starred captures are protected
    /// from automatic retention cleanup.
    public func deleteOlderThan(_ date: Date) throws -> [HistoryEntry] {
        try dbQueue.write { db in
            let protectedIDs = try UUID.fetchSet(
                db,
                sql: "SELECT DISTINCT entryID FROM \(HistoryCollectionItem.databaseTableName)"
            )
            let candidates = try HistoryEntry
                .filter(Column("createdAt") < date)
                .filter(Column("isFavorite") == false)
                .fetchAll(db)
            let expired = candidates.filter { !protectedIDs.contains($0.id) }
            for entry in expired {
                _ = try HistoryEntry.deleteOne(db, id: entry.id)
                try db.execute(sql: "DELETE FROM history_entries_fts WHERE entryID = ?", arguments: [entry.id])
            }
            return expired
        }
    }

    public func count(filter: HistoryFilter = .all) throws -> Int {
        try dbQueue.read { db in
            switch filter {
            case .all:
                let nonPDFCount = try HistoryEntry
                    .filter(Column("deletedAt") == nil)
                    .filter(Column("captureMode") != HistoryCaptureMode.pdfPage.rawValue)
                    .fetchCount(db)
                let collectionCount = try HistoryCollection.fetchCount(db)
                return nonPDFCount + collectionCount
            case .favorites:
                return try HistoryEntry
                    .filter(Column("deletedAt") == nil)
                    .filter(Column("isFavorite") == true)
                    .fetchCount(db)
            case .screenshots:
                let modes: [HistoryCaptureMode] = [.area, .fullscreen, .window]
                return try HistoryEntry
                    .filter(Column("deletedAt") == nil)
                    .filter(modes.map(\.rawValue).contains(Column("captureMode")))
                    .fetchCount(db)
            case .recordings:
                let modes: [HistoryCaptureMode] = [.recording, .gif]
                return try HistoryEntry
                    .filter(Column("deletedAt") == nil)
                    .filter(modes.map(\.rawValue).contains(Column("captureMode")))
                    .fetchCount(db)
            case .collections:
                return try HistoryCollection.fetchCount(db)
            case .aiRecords:
                return try HistoryEntry
                    .filter(Column("deletedAt") == nil)
                    .filter(Column("aiSummary") != nil && Column("aiSummary") != "")
                    .fetchCount(db)
            case .shared:
                return try HistoryEntry
                    .filter(Column("deletedAt") == nil)
                    .filter(Column("cloudURL") != nil && Column("cloudURL") != "")
                    .fetchCount(db)
            case .trash:
                return try HistoryEntry
                    .filter(Column("deletedAt") != nil)
                    .fetchCount(db)
            }
        }
    }

    public func totalFileSize() throws -> Int64 {
        try dbQueue.read { db in
            let row = try Row.fetchOne(db, sql: "SELECT COALESCE(SUM(fileSize), 0) FROM \(HistoryEntry.databaseTableName)")
            return row?[0] as? Int64 ?? 0
        }
    }

    public func update(_ entry: HistoryEntry) throws {
        try dbQueue.write { db in
            try entry.update(db)
            try Self.syncFTS(for: entry, in: db)
        }
    }

    // MARK: - Collection CRUD

    public func createCollection(_ collection: HistoryCollection) throws {
        try dbQueue.write { db in
            try collection.insert(db)
        }
    }

    public func fetchCollectionSummaries() throws -> [HistoryCollectionSummary] {
        try dbQueue.read { db in
            let collections = try HistoryCollection
                .order(Column("updatedAt").desc, Column("createdAt").desc)
                .fetchAll(db)
            return try collections.map { collection in
                let items = try HistoryCollectionItem
                    .filter(Column("collectionID") == collection.id)
                    .order(Column("sortOrder").asc)
                    .fetchAll(db)
                let coverEntry: HistoryEntry?
                if let firstEntryID = items.first?.entryID {
                    coverEntry = try HistoryEntry.fetchOne(db, id: firstEntryID)
                } else {
                    coverEntry = nil
                }
                return HistoryCollectionSummary(
                    collection: collection,
                    pageCount: items.count,
                    coverEntry: coverEntry
                )
            }
        }
    }

    public func fetchCollectionEntries(collectionID: UUID) throws -> [HistoryEntry] {
        try dbQueue.read { db in
            let sql = """
                SELECT e.*
                FROM \(HistoryEntry.databaseTableName) e
                INNER JOIN \(HistoryCollectionItem.databaseTableName) ci
                    ON ci.entryID = e.id
                WHERE ci.collectionID = ?
                ORDER BY ci.sortOrder ASC
                """
            return try HistoryEntry.fetchAll(db, sql: sql, arguments: [collectionID])
        }
    }

    public func renameCollection(id: UUID, title: String) throws {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        try dbQueue.write { db in
            _ = try HistoryCollection
                .filter(id: id)
                .updateAll(
                    db,
                    Column("title").set(to: trimmed),
                    Column("updatedAt").set(to: Date())
                )
        }
    }

    /// Inserts `entry` and adds it to `collectionID` in a single atomic transaction.
    public func insertEntryAndAddToCollection(
        _ entry: HistoryEntry,
        collectionID: UUID,
        insertAt index: Int? = nil
    ) throws {
        try dbQueue.write { db in
            try entry.insert(db)
            try Self.addEntryIDs([entry.id], toCollection: collectionID, insertAt: index, in: db)
        }
    }

    /// Appends or inserts existing history entry IDs into `collectionID`, skipping duplicates already in the collection.
    public func addEntries(
        _ entryIDs: [UUID],
        toCollection collectionID: UUID,
        insertAt index: Int? = nil
    ) throws {
        guard !entryIDs.isEmpty else { return }
        try dbQueue.write { db in
            try Self.addEntryIDs(entryIDs, toCollection: collectionID, insertAt: index, in: db)
        }
    }

    /// Reorders all items in `collectionID` to match `orderedEntryIDs`.
    public func reorderCollection(collectionID: UUID, orderedEntryIDs: [UUID]) throws {
        try dbQueue.write { db in
            let existing = try HistoryCollectionItem
                .filter(Column("collectionID") == collectionID)
                .order(Column("sortOrder").asc)
                .fetchAll(db)
            let existingByEntryID = Dictionary(uniqueKeysWithValues: existing.map { ($0.entryID, $0) })

            var finalOrder: [HistoryCollectionItem] = []
            var seen = Set<UUID>()
            for entryID in orderedEntryIDs {
                if let item = existingByEntryID[entryID], seen.insert(entryID).inserted {
                    finalOrder.append(item)
                }
            }
            for item in existing where seen.insert(item.entryID).inserted {
                finalOrder.append(item)
            }

            for (idx, var item) in finalOrder.enumerated() {
                if item.sortOrder != idx {
                    item.sortOrder = idx
                    try item.update(db)
                }
            }
            _ = try HistoryCollection
                .filter(id: collectionID)
                .updateAll(db, Column("updatedAt").set(to: Date()))
        }
    }

    /// Removes `entryIDs` from `collectionID`. Returns any `.pdfPage` entries that are no longer
    /// referenced by any collection and have been removed from `history_entries` so the caller
    /// can remove their files on disk.
    @discardableResult
    public func removeEntries(
        _ entryIDs: [UUID],
        fromCollection collectionID: UUID
    ) throws -> [HistoryEntry] {
        guard !entryIDs.isEmpty else { return [] }
        return try dbQueue.write { db in
            _ = try HistoryCollectionItem
                .filter(Column("collectionID") == collectionID)
                .filter(entryIDs.contains(Column("entryID")))
                .deleteAll(db)

            try Self.renumberCollectionItems(collectionID: collectionID, in: db)
            _ = try HistoryCollection
                .filter(id: collectionID)
                .updateAll(db, Column("updatedAt").set(to: Date()))

            return try Self.deleteOrphanedPDFPages(candidateEntryIDs: entryIDs, in: db)
        }
    }

    /// Deletes a collection and returns any `.pdfPage` entries that are no longer referenced
    /// by any other collection so the caller can remove their files on disk.
    /// Regular screenshots linked into the collection remain untouched in History.
    @discardableResult
    public func deleteCollection(id: UUID) throws -> [HistoryEntry] {
        try dbQueue.write { db in
            let linkedEntryIDs = try UUID.fetchAll(
                db,
                sql: "SELECT entryID FROM \(HistoryCollectionItem.databaseTableName) WHERE collectionID = ?",
                arguments: [id]
            )
            _ = try HistoryCollection.deleteOne(db, id: id)
            return try Self.deleteOrphanedPDFPages(candidateEntryIDs: linkedEntryIDs, in: db)
        }
    }

    public func deleteAllCollections() throws {
        try dbQueue.write { db in
            _ = try HistoryCollection.deleteAll(db)
        }
    }

    private static func addEntryIDs(
        _ entryIDs: [UUID],
        toCollection collectionID: UUID,
        insertAt index: Int?,
        in db: Database
    ) throws {
        var items = try HistoryCollectionItem
            .filter(Column("collectionID") == collectionID)
            .order(Column("sortOrder").asc)
            .fetchAll(db)

        var existingIDs = Set(items.map(\.entryID))
        var toInsert: [HistoryCollectionItem] = []
        for entryID in entryIDs where existingIDs.insert(entryID).inserted {
            toInsert.append(HistoryCollectionItem(
                collectionID: collectionID,
                entryID: entryID,
                sortOrder: 0
            ))
        }
        guard !toInsert.isEmpty else { return }

        let targetIndex = max(0, min(index ?? items.count, items.count))
        items.insert(contentsOf: toInsert, at: targetIndex)

        for (idx, var item) in items.enumerated() {
            item.sortOrder = idx
            try item.save(db)
        }
        _ = try HistoryCollection
            .filter(id: collectionID)
            .updateAll(db, Column("updatedAt").set(to: Date()))
    }

    private static func renumberCollectionItems(collectionID: UUID, in db: Database) throws {
        let remaining = try HistoryCollectionItem
            .filter(Column("collectionID") == collectionID)
            .order(Column("sortOrder").asc)
            .fetchAll(db)
        for (idx, var item) in remaining.enumerated() where item.sortOrder != idx {
            item.sortOrder = idx
            try item.update(db)
        }
    }

    private static func deleteOrphanedPDFPages(
        candidateEntryIDs: [UUID],
        in db: Database
    ) throws -> [HistoryEntry] {
        guard !candidateEntryIDs.isEmpty else { return [] }
        var deleted: [HistoryEntry] = []
        for entryID in Set(candidateEntryIDs) {
            guard let entry = try HistoryEntry.fetchOne(db, id: entryID),
                  entry.captureMode == .pdfPage else { continue }
            let remainingRefs = try HistoryCollectionItem
                .filter(Column("entryID") == entryID)
                .fetchCount(db)
            if remainingRefs == 0 {
                _ = try HistoryEntry.deleteOne(db, id: entryID)
                deleted.append(entry)
            }
        }
        return deleted
    }
}
