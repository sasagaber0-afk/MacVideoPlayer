import Domain
import Foundation
import GRDB

public struct RecentMediaSessionRecord: Codable, FetchableRecord, PersistableRecord, Sendable, Equatable {
    public static let databaseTableName = "recent_media_sessions"

    public var id: String
    public var urlString: String
    public var title: String
    public var lastPositionSeconds: Double
    public var durationSeconds: Double
    public var lastOpenedAt: Date
    public var securityBookmarkData: Data?
    public var requiresReauthorization: Bool

    public init(
        id: String = UUID().uuidString,
        urlString: String,
        title: String,
        lastPositionSeconds: Double = 0,
        durationSeconds: Double = 0,
        lastOpenedAt: Date = Date(),
        securityBookmarkData: Data? = nil,
        requiresReauthorization: Bool = false
    ) {
        self.id = id
        self.urlString = urlString
        self.title = title
        self.lastPositionSeconds = lastPositionSeconds
        self.durationSeconds = durationSeconds
        self.lastOpenedAt = lastOpenedAt
        self.securityBookmarkData = securityBookmarkData
        self.requiresReauthorization = requiresReauthorization
    }
}

public final class AppDatabase: @unchecked Sendable {
    public let dbWriter: any DatabaseWriter
    public let interruptedRestoreRecovery: DatabaseBackupService.InterruptedRestoreRecoveryReport?

    public init(
        _ dbWriter: any DatabaseWriter,
        migrateUpTo target: String? = nil,
        preMigrationBackupURL: URL? = nil,
        interruptedRestoreRecovery: DatabaseBackupService.InterruptedRestoreRecoveryReport? = nil,
        testMigrationInjection: (@Sendable (inout DatabaseMigrator) -> Void)? = nil
    ) throws {
        self.dbWriter = dbWriter
        self.interruptedRestoreRecovery = interruptedRestoreRecovery
        var effectiveMigrator = Self.migrator
        if let testMigrationInjection {
            testMigrationInjection(&effectiveMigrator)
        }
        if let preMigrationBackupURL {
            let needsMigration = try dbWriter.read { db in
                !(try effectiveMigrator.hasCompletedMigrations(db))
            }
            if needsMigration {
                try FileManager.default.createDirectory(
                    at: preMigrationBackupURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                let backupQueue = try DatabaseQueue(path: preMigrationBackupURL.path)
                try dbWriter.backup(to: backupQueue)
            }
        }
        if let target {
            try effectiveMigrator.migrate(dbWriter, upTo: target)
        } else {
            try effectiveMigrator.migrate(dbWriter)
        }
    }

    public static func openOnDisk(
        at url: URL,
        migrateUpTo target: String? = nil,
        createPreMigrationBackup: Bool = true,
        runRestoreRecovery: Bool = true
    ) throws -> AppDatabase {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let restoreRecovery: DatabaseBackupService.InterruptedRestoreRecoveryReport? = runRestoreRecovery
            ? try DatabaseBackupService.recoverInterruptedRestoreIfNeeded(for: url)
            : nil
        let existedBefore = FileManager.default.fileExists(atPath: url.path)
        var config = Configuration()
        config.prepareDatabase { db in
            try db.execute(sql: "PRAGMA foreign_keys = ON")
            try db.execute(sql: "PRAGMA busy_timeout = 5000")
            try db.execute(sql: "PRAGMA synchronous = NORMAL")
            try db.execute(sql: "PRAGMA temp_store = MEMORY")
            try db.execute(sql: "PRAGMA cache_size = -16000")
            try db.execute(sql: "PRAGMA mmap_size = 67108864")
        }
        let pool = try DatabasePool(path: url.path, configuration: config)
        var backupURL: URL?
        if existedBefore && createPreMigrationBackup && target == nil {
            let needsMigration = (try? pool.read { db in !(try Self.migrator.hasCompletedMigrations(db)) }) ?? false
            if needsMigration {
                let formatter = ISO8601DateFormatter()
                formatter.formatOptions = [.withInternetDateTime]
                let stamp = formatter.string(from: Date()).replacingOccurrences(of: ":", with: "-")
                let backupsDir = url.deletingLastPathComponent().appendingPathComponent("Backups", isDirectory: true)
                backupURL = backupsDir.appendingPathComponent("pre-migration-\(stamp)-\(UUID().uuidString.prefix(6)).sqlite")
            }
        }
        return try AppDatabase(
            pool,
            migrateUpTo: target,
            preMigrationBackupURL: backupURL,
            interruptedRestoreRecovery: restoreRecovery
        )
    }

    public static func makeInMemory() throws -> AppDatabase {
        var config = Configuration()
        config.prepareDatabase { db in
            try db.execute(sql: "PRAGMA foreign_keys = ON")
            try db.execute(sql: "PRAGMA busy_timeout = 5000")
            try db.execute(sql: "PRAGMA synchronous = NORMAL")
            try db.execute(sql: "PRAGMA temp_store = MEMORY")
            try db.execute(sql: "PRAGMA cache_size = -16000")
            try db.execute(sql: "PRAGMA mmap_size = 67108864")
        }
        let queue = try DatabaseQueue(configuration: config)
        return try AppDatabase(queue)
    }

    public func backupSQLiteSnapshot(to destinationURL: URL) throws {
        try FileManager.default.createDirectory(
            at: destinationURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        if FileManager.default.fileExists(atPath: destinationURL.path) {
            try FileManager.default.removeItem(at: destinationURL)
        }
        let destQueue = try DatabaseQueue(path: destinationURL.path)
        try dbWriter.backup(to: destQueue)
        try destQueue.writeWithoutTransaction { db in
            try db.execute(sql: "PRAGMA journal_mode = DELETE")
        }
        try destQueue.close()
    }

    public func verifyIntegrity() throws -> Bool {
        try dbWriter.read { db in
            let integrity = try String.fetchOne(db, sql: "PRAGMA integrity_check") ?? "error"
            let fkViolations = try Row.fetchAll(db, sql: "PRAGMA foreign_key_check")
            return integrity.lowercased() == "ok" && fkViolations.isEmpty
        }
    }

    public func close() throws {
        try? dbWriter.writeWithoutTransaction { db in
            try db.execute(sql: "PRAGMA optimize")
        }
        try dbWriter.close()
    }

    public static var defaultDatabaseURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return appSupport
            .appendingPathComponent("MacVideoPlayer", isDirectory: true)
            .appendingPathComponent("macvideoplayer.sqlite")
    }

    private static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        #if DEBUG
        migrator.eraseDatabaseOnSchemaChange = false
        #endif

        migrator.registerMigration("v1_phase1_foundation") { db in
            try db.create(table: "app_metadata") { t in
                t.column("key", .text).primaryKey()
                t.column("value", .text).notNull()
                t.column("updatedAt", .datetime).notNull()
            }

            try db.create(table: "recent_media_sessions") { t in
                t.column("id", .text).primaryKey()
                t.column("urlString", .text).notNull().unique()
                t.column("title", .text).notNull()
                t.column("lastPositionSeconds", .double).notNull().defaults(to: 0)
                t.column("durationSeconds", .double).notNull().defaults(to: 0)
                t.column("lastOpenedAt", .datetime).notNull()
                t.column("securityBookmarkData", .blob)
            }

            try db.create(
                index: "idx_recent_media_sessions_last_opened",
                on: "recent_media_sessions",
                columns: ["lastOpenedAt"]
            )
        }

        migrator.registerMigration("v2_phase2_preferences") { db in
            let existingCount = try Int.fetchOne(
                db,
                sql: "SELECT COUNT(*) FROM app_metadata WHERE key = ?",
                arguments: ["player_preferences_v1"]
            ) ?? 0
            if existingCount == 0 {
                let data = try JSONEncoder().encode(PlayerPreferences())
                let json = String(decoding: data, as: UTF8.self)
                try db.execute(
                    sql: "INSERT INTO app_metadata (key, value, updatedAt) VALUES (?, ?, ?)",
                    arguments: ["player_preferences_v1", json, Date()]
                )
            }
        }

        migrator.registerMigration("v3_phase3_track_preferences") { db in
            // Structured, queryable per-media track/sync preferences. Additive only: Phase 1/2 tables
            // and the Phase 2 preferences row are untouched.
            try db.create(table: "media_track_preferences") { t in
                t.column("mediaKey", .text).primaryKey()
                t.column("fileSize", .integer)
                t.column("audioMode", .text).notNull().defaults(to: "default")
                t.column("audioLanguage", .text)
                t.column("audioTitle", .text)
                t.column("audioCodec", .text)
                t.column("audioChannels", .integer)
                t.column("audioOrdinal", .integer).notNull().defaults(to: 0)
                t.column("subtitleMode", .text).notNull().defaults(to: "default")
                t.column("subtitleLanguage", .text)
                t.column("subtitleTitle", .text)
                t.column("subtitleCodec", .text)
                t.column("subtitleOrdinal", .integer).notNull().defaults(to: 0)
                t.column("externalSubtitlePath", .text)
                t.column("externalSubtitleBookmark", .blob)
                t.column("subtitlesEnabled", .boolean).notNull().defaults(to: true)
                t.column("audioDelayMs", .integer).notNull().defaults(to: 0)
                t.column("subtitleDelayMs", .integer).notNull().defaults(to: 0)
                t.column("updatedAt", .datetime).notNull()
            }
            try db.create(index: "idx_media_track_preferences_updated", on: "media_track_preferences", columns: ["updatedAt"])
        }

        migrator.registerMigration("v4_phase4_subtitle_studio") { db in
            try db.create(table: "subtitle_presets") { t in
                t.column("id", .text).primaryKey()
                t.column("name", .text).notNull()
                t.column("isBuiltIn", .boolean).notNull().defaults(to: false)
                t.column("styleJSON", .text).notNull()
                t.column("updatedAt", .datetime).notNull()
            }

            try db.create(table: "video_subtitle_styles") { t in
                t.column("mediaKey", .text).primaryKey()
                t.column("presetID", .text)
                t.column("styleJSON", .text).notNull()
                t.column("secondaryVerticalPos", .integer).notNull().defaults(to: 8)
                t.column("updatedAt", .datetime).notNull()
            }

            for preset in SubtitlePreset.builtInPresets {
                let data = try JSONEncoder().encode(preset.style)
                let json = String(decoding: data, as: UTF8.self)
                try db.execute(
                    sql: "INSERT INTO subtitle_presets (id, name, isBuiltIn, styleJSON, updatedAt) VALUES (?, ?, ?, ?, ?)",
                    arguments: [preset.id, preset.name, true, json, preset.updatedAt]
                )
            }
        }

        migrator.registerMigration("v5_phase5_audio_video_studio") { db in
            try db.create(table: "video_presets") { t in
                t.column("id", .text).primaryKey()
                t.column("name", .text).notNull()
                t.column("isBuiltIn", .boolean).notNull().defaults(to: false)
                t.column("stateJSON", .text).notNull()
                t.column("updatedAt", .datetime).notNull()
            }

            try db.create(table: "video_studio_preferences") { t in
                t.column("mediaKey", .text).primaryKey()
                t.column("presetID", .text)
                t.column("stateJSON", .text).notNull()
                t.column("updatedAt", .datetime).notNull()
            }

            try db.create(table: "audio_presets") { t in
                t.column("id", .text).primaryKey()
                t.column("name", .text).notNull()
                t.column("isBuiltIn", .boolean).notNull().defaults(to: false)
                t.column("stateJSON", .text).notNull()
                t.column("updatedAt", .datetime).notNull()
            }

            try db.create(table: "audio_studio_preferences") { t in
                t.column("mediaKey", .text).primaryKey()
                t.column("presetID", .text)
                t.column("stateJSON", .text).notNull()
                t.column("updatedAt", .datetime).notNull()
            }

            for preset in VideoPreset.builtInPresets {
                let data = try JSONEncoder().encode(preset.state)
                let json = String(decoding: data, as: UTF8.self)
                try db.execute(
                    sql: "INSERT INTO video_presets (id, name, isBuiltIn, stateJSON, updatedAt) VALUES (?, ?, 1, ?, ?)",
                    arguments: [preset.id, preset.name, json, preset.updatedAt]
                )
            }

            for preset in AudioPreset.builtInPresets {
                let data = try JSONEncoder().encode(preset.state)
                let json = String(decoding: data, as: UTF8.self)
                try db.execute(
                    sql: "INSERT INTO audio_presets (id, name, isBuiltIn, stateJSON, updatedAt) VALUES (?, ?, 1, ?, ?)",
                    arguments: [preset.id, preset.name, json, preset.updatedAt]
                )
            }
        }

        migrator.registerMigration("v6_phase6_study_foundation") { db in
            try db.create(table: "media_items") { t in
                t.column("id", .text).primaryKey()
                t.column("title", .text).notNull()
                t.column("contentFingerprint", .text)
                t.column("fileSizeBytes", .integer)
                t.column("modifiedAt", .datetime)
                t.column("isLibraryMember", .boolean).notNull().defaults(to: false)
                t.column("isFavorite", .boolean).notNull().defaults(to: false)
                t.column("createdAt", .datetime).notNull()
                t.column("updatedAt", .datetime).notNull()
            }
            try db.create(index: "idx_media_items_fingerprint", on: "media_items", columns: ["contentFingerprint"])

            try db.create(table: "media_locations") { t in
                t.column("id", .text).primaryKey()
                t.column("mediaItemID", .text).notNull().references("media_items", onDelete: .cascade)
                t.column("urlString", .text).notNull().unique()
                t.column("volumeUUID", .text)
                t.column("fileResourceIDHash", .text)
                t.column("relativePath", .text)
                t.column("securityBookmarkData", .blob)
                t.column("availabilityState", .text).notNull().defaults(to: "available")
                t.column("lastVerifiedAt", .datetime).notNull()
                t.column("isPrimary", .boolean).notNull().defaults(to: true)
            }
            try db.create(index: "idx_media_locations_item_primary", on: "media_locations", columns: ["mediaItemID", "isPrimary"])

            try db.create(table: "media_key_aliases") { t in
                t.column("legacyMediaKey", .text).primaryKey()
                t.column("mediaItemID", .text).notNull().references("media_items", onDelete: .cascade)
                t.column("updatedAt", .datetime).notNull()
            }
            try db.create(index: "idx_media_key_aliases_item", on: "media_key_aliases", columns: ["mediaItemID"])

            try db.create(table: "resume_positions") { t in
                t.column("mediaItemID", .text).primaryKey().references("media_items", onDelete: .cascade)
                t.column("positionSec", .double).notNull().defaults(to: 0)
                t.column("durationSec", .double).notNull().defaults(to: 0)
                t.column("isCompleted", .boolean).notNull().defaults(to: false)
                t.column("updatedAt", .datetime).notNull()
            }
            try db.create(index: "idx_resume_positions_updated", on: "resume_positions", columns: ["updatedAt"])

            try db.create(table: "playback_history") { t in
                t.column("id", .text).primaryKey()
                t.column("mediaItemID", .text).notNull().references("media_items", onDelete: .cascade)
                t.column("startedAt", .datetime).notNull()
                t.column("endedAt", .datetime).notNull()
                t.column("watchedSeconds", .double).notNull().defaults(to: 0)
                t.column("completed", .boolean).notNull().defaults(to: false)
            }
            try db.create(index: "idx_playback_history_item_started", on: "playback_history", columns: ["mediaItemID", "startedAt"])

            try db.create(table: "media_bookmarks") { t in
                t.column("id", .text).primaryKey()
                t.column("mediaItemID", .text).notNull().references("media_items", onDelete: .cascade)
                t.column("timestampSec", .double).notNull()
                t.column("title", .text).notNull()
                t.column("details", .text).notNull().defaults(to: "")
                t.column("category", .text).notNull().defaults(to: "General")
                t.column("colorToken", .text).notNull().defaults(to: "blue")
                t.column("createdAt", .datetime).notNull()
                t.column("updatedAt", .datetime).notNull()
            }
            try db.create(index: "idx_media_bookmarks_item_time", on: "media_bookmarks", columns: ["mediaItemID", "timestampSec"])

            try db.create(table: "media_chapters") { t in
                t.column("id", .text).primaryKey()
                t.column("mediaItemID", .text).notNull().references("media_items", onDelete: .cascade)
                t.column("source", .text).notNull().defaults(to: "user")
                t.column("title", .text).notNull()
                t.column("startSec", .double).notNull()
                t.column("endSec", .double)
                t.column("sortOrder", .integer).notNull().defaults(to: 0)
                t.column("isHidden", .boolean).notNull().defaults(to: false)
            }
            try db.create(index: "idx_media_chapters_item_start", on: "media_chapters", columns: ["mediaItemID", "startSec"])

            try db.create(table: "study_notes") { t in
                t.column("id", .text).primaryKey()
                t.column("mediaItemID", .text).notNull().references("media_items", onDelete: .cascade)
                t.column("timestampSec", .double).notNull()
                t.column("endTimestampSec", .double)
                t.column("title", .text).notNull().defaults(to: "")
                t.column("bodyMarkdown", .text).notNull()
                t.column("category", .text).notNull().defaults(to: "Lecture")
                t.column("tagsJSON", .text).notNull().defaults(to: "[]")
                t.column("colorToken", .text).notNull().defaults(to: "slate")
                t.column("chapterID", .text).references("media_chapters", onDelete: .setNull)
                t.column("bookmarkID", .text).references("media_bookmarks", onDelete: .setNull)
                t.column("transcriptSegmentID", .text)
                t.column("createdAt", .datetime).notNull()
                t.column("updatedAt", .datetime).notNull()
            }
            try db.create(index: "idx_study_notes_item_time", on: "study_notes", columns: ["mediaItemID", "timestampSec"])

            // FTS5 Unicode61 index synchronized by triggers for multilingual Arabic/English note search.
            try db.execute(sql: """
                CREATE VIRTUAL TABLE study_notes_fts USING fts5(
                    title,
                    bodyMarkdown,
                    category,
                    tagsJSON,
                    content='study_notes',
                    content_rowid='rowid',
                    tokenize='unicode61'
                );
                CREATE TRIGGER study_notes_ai AFTER INSERT ON study_notes BEGIN
                    INSERT INTO study_notes_fts(rowid, title, bodyMarkdown, category, tagsJSON)
                    VALUES (new.rowid, new.title, new.bodyMarkdown, new.category, new.tagsJSON);
                END;
                CREATE TRIGGER study_notes_ad AFTER DELETE ON study_notes BEGIN
                    INSERT INTO study_notes_fts(study_notes_fts, rowid, title, bodyMarkdown, category, tagsJSON)
                    VALUES('delete', old.rowid, old.title, old.bodyMarkdown, old.category, old.tagsJSON);
                END;
                CREATE TRIGGER study_notes_au AFTER UPDATE ON study_notes BEGIN
                    INSERT INTO study_notes_fts(study_notes_fts, rowid, title, bodyMarkdown, category, tagsJSON)
                    VALUES('delete', old.rowid, old.title, old.bodyMarkdown, old.category, old.tagsJSON);
                    INSERT INTO study_notes_fts(rowid, title, bodyMarkdown, category, tagsJSON)
                    VALUES (new.rowid, new.title, new.bodyMarkdown, new.category, new.tagsJSON);
                END;
            """)

            try db.create(table: "question_markers") { t in
                t.column("id", .text).primaryKey()
                t.column("mediaItemID", .text).notNull().references("media_items", onDelete: .cascade)
                t.column("timestampSec", .double).notNull()
                t.column("promptText", .text).notNull()
                t.column("answerText", .text).notNull().defaults(to: "")
                t.column("explanationText", .text).notNull().defaults(to: "")
                t.column("markerKind", .text).notNull().defaults(to: "question")
                t.column("status", .text).notNull().defaults(to: "unresolved")
                t.column("category", .text).notNull().defaults(to: "Review")
                t.column("tagsJSON", .text).notNull().defaults(to: "[]")
                t.column("createdAt", .datetime).notNull()
                t.column("updatedAt", .datetime).notNull()
            }
            try db.create(index: "idx_question_markers_item_time", on: "question_markers", columns: ["mediaItemID", "timestampSec"])

            try db.create(table: "flashcards") { t in
                t.column("id", .text).primaryKey()
                t.column("mediaItemID", .text).notNull().references("media_items", onDelete: .cascade)
                t.column("transcriptSegmentID", .text)
                t.column("timestampSec", .double).notNull()
                t.column("frontText", .text).notNull()
                t.column("backText", .text).notNull()
                t.column("category", .text).notNull().defaults(to: "Active Recall")
                t.column("tagsJSON", .text).notNull().defaults(to: "[]")
                t.column("reviewStatus", .text).notNull().defaults(to: "unresolved")
                t.column("blindReviewDefaultHidden", .boolean).notNull().defaults(to: true)
                t.column("createdAt", .datetime).notNull()
                t.column("updatedAt", .datetime).notNull()
            }
            try db.create(index: "idx_flashcards_item_time", on: "flashcards", columns: ["mediaItemID", "timestampSec"])

            try db.create(table: "review_queue_items") { t in
                t.column("id", .text).primaryKey()
                t.column("mediaItemID", .text).notNull().references("media_items", onDelete: .cascade)
                t.column("targetKind", .text).notNull()
                t.column("targetID", .text).notNull()
                t.column("status", .text).notNull().defaults(to: "pending")
                t.column("priorityOrder", .integer).notNull().defaults(to: 0)
                t.column("dueDate", .datetime)
                t.column("lastReviewedAt", .datetime)
                t.column("reviewCount", .integer).notNull().defaults(to: 0)
                t.column("createdAt", .datetime).notNull()
                t.column("updatedAt", .datetime).notNull()
                t.uniqueKey(["mediaItemID", "targetKind", "targetID"])
            }
            try db.create(index: "idx_review_queue_status_priority", on: "review_queue_items", columns: ["status", "priorityOrder", "dueDate"])

            try db.create(table: "watched_intervals") { t in
                t.column("id", .text).primaryKey()
                t.column("mediaItemID", .text).notNull().references("media_items", onDelete: .cascade)
                t.column("startSec", .double).notNull()
                t.column("endSec", .double).notNull()
                t.column("updatedAt", .datetime).notNull()
            }
            try db.create(index: "idx_watched_intervals_item_start", on: "watched_intervals", columns: ["mediaItemID", "startSec"])

            try db.create(table: "study_sessions") { t in
                t.column("id", .text).primaryKey()
                t.column("mediaItemID", .text).notNull().references("media_items", onDelete: .cascade)
                t.column("startedAt", .datetime).notNull()
                t.column("endedAt", .datetime)
                t.column("activeSeconds", .double).notNull().defaults(to: 0)
                t.column("notesCreatedCount", .integer).notNull().defaults(to: 0)
                t.column("flashcardsReviewedCount", .integer).notNull().defaults(to: 0)
                t.column("isActive", .boolean).notNull().defaults(to: false)
            }
            try db.create(index: "idx_study_sessions_item_started", on: "study_sessions", columns: ["mediaItemID", "startedAt"])

            try db.create(table: "ab_loop_presets") { t in
                t.column("id", .text).primaryKey()
                t.column("mediaItemID", .text).notNull().references("media_items", onDelete: .cascade)
                t.column("label", .text).notNull()
                t.column("startSec", .double).notNull()
                t.column("endSec", .double).notNull()
                t.column("createdAt", .datetime).notNull()
            }
            try db.create(index: "idx_ab_loop_presets_item", on: "ab_loop_presets", columns: ["mediaItemID"])

            // Non-destructively reconcile Phase 1-5 path-keyed records into UUID MediaItem + MediaLocation rows.
            var keyToUUID: [String: String] = [:]
            let recentRows = try Row.fetchAll(db, sql: "SELECT * FROM recent_media_sessions ORDER BY lastOpenedAt DESC")
            for row in recentRows {
                guard let urlStr: String = row["urlString"],
                      let title: String = row["title"] else { continue }
                let itemID = UUID().uuidString
                keyToUUID[urlStr] = itemID
                let pos: Double = row["lastPositionSeconds"] ?? 0
                let dur: Double = row["durationSeconds"] ?? 0
                let lastOpened: Date = row["lastOpenedAt"] ?? Date()
                let bookmark: Data? = row["securityBookmarkData"]

                try db.execute(
                    sql: """
                    INSERT INTO media_items (id, title, isLibraryMember, isFavorite, createdAt, updatedAt)
                    VALUES (?, ?, 0, 0, ?, ?)
                    """,
                    arguments: [itemID, title, lastOpened, lastOpened]
                )
                try db.execute(
                    sql: """
                    INSERT INTO media_locations (id, mediaItemID, urlString, securityBookmarkData, availabilityState, lastVerifiedAt, isPrimary)
                    VALUES (?, ?, ?, ?, 'available', ?, 1)
                    """,
                    arguments: [UUID().uuidString, itemID, urlStr, bookmark, lastOpened]
                )
                try db.execute(
                    sql: """
                    INSERT INTO media_key_aliases (legacyMediaKey, mediaItemID, updatedAt)
                    VALUES (?, ?, ?)
                    """,
                    arguments: [urlStr, itemID, lastOpened]
                )
                if pos > 0 || dur > 0 {
                    let completed = dur > 10.0 && pos >= dur * 0.95
                    try db.execute(
                        sql: """
                        INSERT INTO resume_positions (mediaItemID, positionSec, durationSec, isCompleted, updatedAt)
                        VALUES (?, ?, ?, ?, ?)
                        """,
                        arguments: [itemID, max(0, pos), max(0, dur), completed, lastOpened]
                    )
                }
            }

            // Reconcile any mediaKeys present only in Phase 3-5 per-media preference tables.
            let legacyTables = [
                "media_track_preferences",
                "video_subtitle_styles",
                "video_studio_preferences",
                "audio_studio_preferences"
            ]
            for table in legacyTables {
                let rows = try Row.fetchAll(db, sql: "SELECT mediaKey, updatedAt FROM \(table)")
                for row in rows {
                    guard let key: String = row["mediaKey"], keyToUUID[key] == nil else { continue }
                    let itemID = UUID().uuidString
                    keyToUUID[key] = itemID
                    let updated: Date = row["updatedAt"] ?? Date()
                    let parsedTitle = URL(string: key)?.lastPathComponent ?? key
                    let trackSize: Int64? = table == "media_track_preferences"
                        ? try Int64.fetchOne(db, sql: "SELECT fileSize FROM media_track_preferences WHERE mediaKey = ?", arguments: [key])
                        : nil

                    try db.execute(
                        sql: """
                        INSERT INTO media_items (id, title, fileSizeBytes, isLibraryMember, isFavorite, createdAt, updatedAt)
                        VALUES (?, ?, ?, 0, 0, ?, ?)
                        """,
                        arguments: [itemID, parsedTitle, trackSize, updated, updated]
                    )
                    try db.execute(
                        sql: """
                        INSERT INTO media_locations (id, mediaItemID, urlString, availabilityState, lastVerifiedAt, isPrimary)
                        VALUES (?, ?, ?, 'available', ?, 1)
                        """,
                        arguments: [UUID().uuidString, itemID, key, updated]
                    )
                    try db.execute(
                        sql: """
                        INSERT INTO media_key_aliases (legacyMediaKey, mediaItemID, updatedAt)
                        VALUES (?, ?, ?)
                        """,
                        arguments: [key, itemID, updated]
                    )
                }
            }
        }

        migrator.registerMigration("v7_phase7_transcript_workspace") { db in
            try db.create(table: "transcripts") { t in
                t.column("id", .text).primaryKey()
                t.column("mediaItemID", .text).notNull().references("media_items", onDelete: .cascade)
                t.column("title", .text).notNull()
                t.column("sourceFormat", .text).notNull()
                t.column("sourceFilename", .text)
                t.column("sourceFilePath", .text)
                t.column("syncOffsetSec", .double).notNull().defaults(to: 0)
                t.column("isPrimary", .boolean).notNull().defaults(to: true)
                t.column("importDiagnosticsJSON", .text).notNull().defaults(to: "[]")
                t.column("createdAt", .datetime).notNull()
                t.column("updatedAt", .datetime).notNull()
            }
            try db.create(index: "idx_transcripts_media_primary", on: "transcripts", columns: ["mediaItemID", "isPrimary"])

            try db.create(table: "transcript_segments") { t in
                t.column("id", .text).primaryKey()
                t.column("transcriptID", .text).notNull().references("transcripts", onDelete: .cascade)
                t.column("mediaItemID", .text).notNull().references("media_items", onDelete: .cascade)
                t.column("sortOrder", .integer).notNull()
                t.column("startSec", .double)
                t.column("endSec", .double)
                t.column("text", .text).notNull()
                t.column("createdAt", .datetime).notNull()
                t.column("updatedAt", .datetime).notNull()
            }
            try db.create(index: "idx_transcript_segments_doc_order", on: "transcript_segments", columns: ["transcriptID", "sortOrder"])
            try db.create(index: "idx_transcript_segments_media_start", on: "transcript_segments", columns: ["mediaItemID", "startSec"])

            try db.create(index: "idx_study_notes_transcript_segment", on: "study_notes", columns: ["transcriptSegmentID"])
            try db.create(index: "idx_flashcards_transcript_segment", on: "flashcards", columns: ["transcriptSegmentID"])

            // FTS5 Unicode61 index synchronized by triggers for multilingual Arabic/English transcript search.
            try db.execute(sql: """
                CREATE VIRTUAL TABLE transcript_segments_fts USING fts5(
                    text,
                    content='transcript_segments',
                    content_rowid='rowid',
                    tokenize='unicode61'
                );
                CREATE TRIGGER transcript_segments_ai AFTER INSERT ON transcript_segments BEGIN
                    INSERT INTO transcript_segments_fts(rowid, text)
                    VALUES (new.rowid, new.text);
                END;
                CREATE TRIGGER transcript_segments_ad AFTER DELETE ON transcript_segments BEGIN
                    INSERT INTO transcript_segments_fts(transcript_segments_fts, rowid, text)
                    VALUES('delete', old.rowid, old.text);
                END;
                CREATE TRIGGER transcript_segments_au AFTER UPDATE ON transcript_segments BEGIN
                    INSERT INTO transcript_segments_fts(transcript_segments_fts, rowid, text)
                    VALUES('delete', old.rowid, old.text);
                    INSERT INTO transcript_segments_fts(rowid, text)
                    VALUES (new.rowid, new.text);
                END;
            """)
        }

        migrator.registerMigration("v8_phase8_smart_timeline") { db in
            try db.create(table: "thumbnail_cache_entries") { t in
                t.column("cacheKey", .text).primaryKey()
                t.column("mediaIdentityKey", .text).notNull()
                t.column("contentFingerprint", .text).notNull()
                t.column("timestampSec", .double).notNull()
                t.column("fileName", .text).notNull()
                t.column("byteSize", .integer).notNull()
                t.column("width", .integer).notNull()
                t.column("height", .integer).notNull()
                t.column("createdAt", .datetime).notNull()
                t.column("lastAccessedAt", .datetime).notNull()
            }
            try db.create(
                index: "idx_thumbnail_cache_media",
                on: "thumbnail_cache_entries",
                columns: ["mediaIdentityKey"]
            )
            try db.create(
                index: "idx_thumbnail_cache_lru",
                on: "thumbnail_cache_entries",
                columns: ["lastAccessedAt"]
            )
        }

        migrator.registerMigration("v9_phase9_media_library") { db in
            try db.create(table: "watched_folders") { t in
                t.column("id", .text).primaryKey()
                t.column("displayName", .text).notNull()
                t.column("path", .text).notNull().unique()
                t.column("securityBookmarkData", .blob)
                t.column("isRecursive", .boolean).notNull().defaults(to: true)
                t.column("isEnabled", .boolean).notNull().defaults(to: true)
                t.column("lastScannedAt", .datetime)
                t.column("createdAt", .datetime).notNull()
            }

            try db.create(table: "library_collections") { t in
                t.column("id", .text).primaryKey()
                t.column("name", .text).notNull()
                t.column("kind", .text).notNull()
                t.column("parentID", .text).references("library_collections", onDelete: .cascade)
                t.column("colorToken", .text).notNull().defaults(to: "blue")
                t.column("sortOrder", .integer).notNull().defaults(to: 0)
                t.column("createdAt", .datetime).notNull()
                t.column("updatedAt", .datetime).notNull()
            }

            try db.create(table: "library_collection_items") { t in
                t.column("collectionID", .text).notNull().references("library_collections", onDelete: .cascade)
                t.column("mediaItemID", .text).notNull().references("media_items", onDelete: .cascade)
                t.column("sortOrder", .integer).notNull().defaults(to: 0)
                t.column("addedAt", .datetime).notNull()
                t.primaryKey(["collectionID", "mediaItemID"])
            }

            try db.create(index: "idx_media_items_library_title", on: "media_items", columns: ["isLibraryMember", "title"])
            try db.create(index: "idx_media_items_favorite", on: "media_items", columns: ["isFavorite"])
            try db.create(index: "idx_media_items_fingerprint_size", on: "media_items", columns: ["contentFingerprint", "fileSizeBytes"])
            try db.create(index: "idx_library_collections_kind_parent", on: "library_collections", columns: ["kind", "parentID", "sortOrder"])
            try db.create(index: "idx_library_collection_items_media", on: "library_collection_items", columns: ["mediaItemID"])
        }

        migrator.registerMigration("v10_phase11_customization_profiles") { db in
            try db.create(table: "playback_profiles") { t in
                t.column("id", .text).primaryKey()
                t.column("name", .text).notNull()
                t.column("isBuiltIn", .boolean).notNull().defaults(to: false)
                t.column("payloadJSON", .text).notNull()
                t.column("createdAt", .datetime).notNull()
                t.column("updatedAt", .datetime).notNull()
            }

            try db.create(table: "media_skip_ranges") { t in
                t.column("mediaItemID", .text).primaryKey().references("media_items", onDelete: .cascade)
                t.column("introStartSec", .double)
                t.column("introEndSec", .double)
                t.column("outroStartSec", .double)
                t.column("outroEndSec", .double)
                t.column("updatedAt", .datetime).notNull()
            }

            let encoder = JSONEncoder()
            let now = Date()
            for profile in PlaybackProfileRecord.builtInProfiles {
                if let data = try? encoder.encode(profile),
                   let json = String(data: data, encoding: .utf8) {
                    try db.execute(
                        sql: """
                        INSERT OR IGNORE INTO playback_profiles (id, name, isBuiltIn, payloadJSON, createdAt, updatedAt)
                        VALUES (?, ?, 1, ?, ?, ?)
                        """,
                        arguments: [profile.id, profile.name, json, now, now]
                    )
                }
            }
        }

        migrator.registerMigration("v11_gate12a_privacy_and_hardening") { db in
            let recentRows = try Row.fetchAll(
                db,
                sql: "SELECT urlString FROM recent_media_sessions WHERE urlString LIKE 'http://%' OR urlString LIKE 'https://%' OR urlString LIKE 'rtsp://%'"
            )
            for row in recentRows {
                guard let raw: String = row["urlString"],
                      let url = URL(string: raw),
                      NetworkURLValidator.containsSensitiveCredentials(url) else { continue }
                let safe = NetworkURLValidator.sanitize(url)
                let safeTitle = safe
                if let existing = try Row.fetchOne(db, sql: "SELECT * FROM recent_media_sessions WHERE urlString = ?", arguments: [raw]) {
                    let pos: Double = existing["lastPositionSeconds"]
                    let dur: Double = existing["durationSeconds"]
                    let opened: Date = existing["lastOpenedAt"]
                    try db.execute(sql: "DELETE FROM recent_media_sessions WHERE urlString = ?", arguments: [raw])
                    try db.execute(
                        sql: """
                        INSERT OR REPLACE INTO recent_media_sessions (
                            urlString, title, lastPositionSeconds, durationSeconds, lastOpenedAt, securityBookmarkData
                        ) VALUES (?, ?, ?, ?, ?, NULL)
                        """,
                        arguments: [safe, safeTitle, pos, dur, opened]
                    )
                }
            }

            let locRows = try Row.fetchAll(
                db,
                sql: "SELECT id, urlString FROM media_locations WHERE urlString LIKE 'http://%' OR urlString LIKE 'https://%' OR urlString LIKE 'rtsp://%'"
            )
            for row in locRows {
                guard let id: String = row["id"],
                      let raw: String = row["urlString"],
                      let url = URL(string: raw),
                      NetworkURLValidator.containsSensitiveCredentials(url) else { continue }
                let safe = NetworkURLValidator.sanitize(url)
                try db.execute(
                    sql: "UPDATE media_locations SET urlString = ?, securityBookmarkData = NULL WHERE id = ?",
                    arguments: [safe, id]
                )
            }
        }

        migrator.registerMigration("v12_rc3_privacy_hardening") { db in
            try db.alter(table: "recent_media_sessions") { t in
                t.add(column: "requiresReauthorization", .boolean).notNull().defaults(to: false)
            }

            // Rows left with id IS NULL by legacy v11 INSERT OR REPLACE were redacted by v11; mark requiresReauthorization = 1 and backfill id.
            try db.execute(
                sql: "UPDATE recent_media_sessions SET requiresReauthorization = 1, id = lower(hex(randomblob(16))) WHERE id IS NULL OR id = ''"
            )

            // 1. Sanitize recent_media_sessions with collision handling (keep most recent lastOpenedAt).
            let recentRows = try Row.fetchAll(
                db,
                sql: """
                SELECT rowid, id, urlString, title, lastPositionSeconds, durationSeconds, lastOpenedAt
                FROM recent_media_sessions
                WHERE urlString LIKE 'http://%' OR urlString LIKE 'https://%' OR urlString LIKE 'rtsp://%'
                ORDER BY lastOpenedAt DESC
                """
            )
            var seenSafeURLs: Set<String> = []
            for row in recentRows {
                guard let rowID: Int64 = row["rowid"],
                      let raw: String = row["urlString"],
                      let url = URL(string: raw) else { continue }
                let rep = NetworkURLValidator.persistentRepresentation(for: url)
                let needsReauth = rep.requiresReauthorization || NetworkURLValidator.isNonReplayablePersistedURL(url)
                if seenSafeURLs.contains(rep.urlString) {
                    try db.execute(sql: "DELETE FROM recent_media_sessions WHERE rowid = ?", arguments: [rowID])
                    continue
                }
                seenSafeURLs.insert(rep.urlString)
                if rep.urlString != raw {
                    // Delete any pre-existing row that already holds the safe URL with an older timestamp.
                    try db.execute(
                        sql: "DELETE FROM recent_media_sessions WHERE urlString = ? AND rowid != ?",
                        arguments: [rep.urlString, rowID]
                    )
                    try db.execute(
                        sql: """
                        UPDATE recent_media_sessions
                        SET urlString = ?, title = ?, securityBookmarkData = NULL, requiresReauthorization = ?
                        WHERE rowid = ?
                        """,
                        arguments: [rep.urlString, rep.displayTitle, needsReauth, rowID]
                    )
                } else if needsReauth {
                    try db.execute(
                        sql: """
                        UPDATE recent_media_sessions
                        SET title = ?, securityBookmarkData = NULL, requiresReauthorization = 1
                        WHERE rowid = ?
                        """,
                        arguments: [rep.displayTitle, rowID]
                    )
                }
            }

            // 2. Sanitize media_locations remote URLs with unique urlString collision handling.
            let locRows = try Row.fetchAll(
                db,
                sql: """
                SELECT id, urlString
                FROM media_locations
                WHERE urlString LIKE 'http://%' OR urlString LIKE 'https://%' OR urlString LIKE 'rtsp://%'
                ORDER BY lastVerifiedAt DESC
                """
            )
            for row in locRows {
                guard let id: String = row["id"],
                      let raw: String = row["urlString"],
                      let url = URL(string: raw) else { continue }
                let safe = NetworkURLValidator.persistentSafeURLString(for: url)
                if safe != raw {
                    let collision = try Int.fetchOne(
                        db,
                        sql: "SELECT COUNT(*) FROM media_locations WHERE urlString = ? AND id != ?",
                        arguments: [safe, id]
                    ) ?? 0
                    if collision > 0 {
                        try db.execute(sql: "DELETE FROM media_locations WHERE id = ?", arguments: [id])
                    } else {
                        try db.execute(
                            sql: "UPDATE media_locations SET urlString = ?, securityBookmarkData = NULL WHERE id = ?",
                            arguments: [safe, id]
                        )
                    }
                }
            }

            // 3. Sanitize remote URL mediaKey entries across Phase 3-5 preference tables.
            for table in [
                "media_track_preferences",
                "video_subtitle_styles",
                "video_studio_preferences",
                "audio_studio_preferences"
            ] {
                let rows = try Row.fetchAll(
                    db,
                    sql: """
                    SELECT mediaKey
                    FROM \(table)
                    WHERE mediaKey LIKE 'http://%' OR mediaKey LIKE 'https://%' OR mediaKey LIKE 'rtsp://%'
                    ORDER BY updatedAt DESC
                    """
                )
                for row in rows {
                    guard let rawKey: String = row["mediaKey"],
                          let url = URL(string: rawKey) else { continue }
                    let safeKey = NetworkURLValidator.persistentSafeURLString(for: url)
                    if safeKey != rawKey {
                        let exists = try Int.fetchOne(
                            db,
                            sql: "SELECT COUNT(*) FROM \(table) WHERE mediaKey = ?",
                            arguments: [safeKey]
                        ) ?? 0
                        if exists > 0 {
                            try db.execute(sql: "DELETE FROM \(table) WHERE mediaKey = ?", arguments: [rawKey])
                        } else {
                            try db.execute(
                                sql: "UPDATE \(table) SET mediaKey = ? WHERE mediaKey = ?",
                                arguments: [safeKey, rawKey]
                            )
                        }
                    }
                }
            }

            // 4. Sanitize remote URL keys in thumbnail_cache_entries if any exist.
            let thumbRows = try Row.fetchAll(
                db,
                sql: """
                SELECT cacheKey, mediaIdentityKey
                FROM thumbnail_cache_entries
                WHERE mediaIdentityKey LIKE 'http://%' OR mediaIdentityKey LIKE 'https://%' OR mediaIdentityKey LIKE 'rtsp://%'
                """
            )
            for row in thumbRows {
                guard let cacheKey: String = row["cacheKey"],
                      let rawKey: String = row["mediaIdentityKey"],
                      let url = URL(string: rawKey) else { continue }
                let safeKey = NetworkURLValidator.persistentSafeURLString(for: url)
                if safeKey != rawKey {
                    try db.execute(
                        sql: "UPDATE thumbnail_cache_entries SET mediaIdentityKey = ? WHERE cacheKey = ?",
                        arguments: [safeKey, cacheKey]
                    )
                }
            }
        }

        return migrator
    }

    // MARK: - Per-media track preferences (Phase 3)

    public func saveTrackPreference(_ pref: MediaTrackPreference) throws {
        if pref.isDefault {
            try deleteTrackPreference(mediaKey: pref.mediaKey)
            return
        }
        var audioMode = "default"
        var aFP: TrackFingerprint?
        switch pref.audio {
        case .engineDefault: audioMode = "default"
        case .off: audioMode = "off"
        case let .track(fp): audioMode = "track"; aFP = fp
        }
        var subMode = "default"
        var sFP: TrackFingerprint?
        var ext: ExternalSubtitleRef?
        switch pref.subtitle {
        case .engineDefault: subMode = "default"
        case .off: subMode = "off"
        case let .embedded(fp): subMode = "embedded"; sFP = fp
        case let .external(ref): subMode = "external"; ext = ref
        }
        try dbWriter.write { db in
            try db.execute(
                sql: """
                INSERT INTO media_track_preferences (
                    mediaKey, fileSize, audioMode, audioLanguage, audioTitle, audioCodec, audioChannels, audioOrdinal,
                    subtitleMode, subtitleLanguage, subtitleTitle, subtitleCodec, subtitleOrdinal,
                    externalSubtitlePath, externalSubtitleBookmark, subtitlesEnabled, audioDelayMs, subtitleDelayMs, updatedAt
                ) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
                ON CONFLICT(mediaKey) DO UPDATE SET
                    fileSize=excluded.fileSize, audioMode=excluded.audioMode, audioLanguage=excluded.audioLanguage,
                    audioTitle=excluded.audioTitle, audioCodec=excluded.audioCodec, audioChannels=excluded.audioChannels,
                    audioOrdinal=excluded.audioOrdinal, subtitleMode=excluded.subtitleMode,
                    subtitleLanguage=excluded.subtitleLanguage, subtitleTitle=excluded.subtitleTitle,
                    subtitleCodec=excluded.subtitleCodec, subtitleOrdinal=excluded.subtitleOrdinal,
                    externalSubtitlePath=excluded.externalSubtitlePath, externalSubtitleBookmark=excluded.externalSubtitleBookmark,
                    subtitlesEnabled=excluded.subtitlesEnabled, audioDelayMs=excluded.audioDelayMs,
                    subtitleDelayMs=excluded.subtitleDelayMs, updatedAt=excluded.updatedAt
                """,
                arguments: [
                    pref.mediaKey, pref.fileSize, audioMode, aFP?.language, aFP?.title, aFP?.codec, aFP?.channelCount, aFP?.ordinal ?? 0,
                    subMode, sFP?.language, sFP?.title, sFP?.codec, sFP?.ordinal ?? 0,
                    ext?.path, ext?.bookmark, pref.subtitlesEnabled,
                    Int((SyncDelay.normalize(pref.audioDelay) * 1000).rounded()),
                    Int((SyncDelay.normalize(pref.subtitleDelay) * 1000).rounded()),
                    pref.updatedAt
                ]
            )
        }
    }

    public func fetchTrackPreference(mediaKey: String) throws -> MediaTrackPreference? {
        try dbWriter.read { db in
            guard let row = try Row.fetchOne(db, sql: "SELECT * FROM media_track_preferences WHERE mediaKey = ?", arguments: [mediaKey]) else {
                return nil
            }
            func fp(_ kind: TrackKind, _ prefix: String) -> TrackFingerprint {
                TrackFingerprint(
                    kind: kind,
                    language: row[prefix + "Language"], title: row[prefix + "Title"], codec: row[prefix + "Codec"],
                    channelCount: kind == .audio ? row["audioChannels"] : nil,
                    ordinal: row[prefix + "Ordinal"] ?? 0
                )
            }
            let audio: AudioTrackChoice
            switch (row["audioMode"] as String?) ?? "default" {
            case "track": audio = .track(fp(.audio, "audio"))
            case "off": audio = .off
            default: audio = .engineDefault
            }
            let subtitle: SubtitleTrackChoice
            switch (row["subtitleMode"] as String?) ?? "default" {
            case "embedded": subtitle = .embedded(fp(.subtitle, "subtitle"))
            case "external":
                if let path: String = row["externalSubtitlePath"] {
                    subtitle = .external(ExternalSubtitleRef(path: path, bookmark: row["externalSubtitleBookmark"]))
                } else {
                    subtitle = .engineDefault
                }
            case "off": subtitle = .off
            default: subtitle = .engineDefault
            }
            return MediaTrackPreference(
                mediaKey: mediaKey,
                fileSize: row["fileSize"],
                audio: audio,
                subtitle: subtitle,
                subtitlesEnabled: row["subtitlesEnabled"] ?? true,
                audioDelay: Double((row["audioDelayMs"] as Int?) ?? 0) / 1000,
                subtitleDelay: Double((row["subtitleDelayMs"] as Int?) ?? 0) / 1000,
                updatedAt: row["updatedAt"] ?? Date()
            )
        }
    }

    public func deleteTrackPreference(mediaKey: String) throws {
        try dbWriter.write { db in
            try db.execute(sql: "DELETE FROM media_track_preferences WHERE mediaKey = ?", arguments: [mediaKey])
        }
    }

    public func trackPreferenceCount() throws -> Int {
        try dbWriter.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM media_track_preferences") ?? 0
        }
    }

    public func upsertRecentSession(_ record: RecentMediaSessionRecord) throws {
        try dbWriter.write { db in
            try Self.upsertRecentSession(record, in: db)
        }
    }

    static func upsertRecentSession(_ record: RecentMediaSessionRecord, in db: Database) throws {
        let hasReauthCol = (try? db.columns(in: "recent_media_sessions").contains(where: { $0.name == "requiresReauthorization" })) ?? false
        if hasReauthCol {
            if var existing = try RecentMediaSessionRecord
                .filter(Column("urlString") == record.urlString)
                .fetchOne(db) {
                existing.title = record.title
                existing.lastPositionSeconds = record.lastPositionSeconds
                existing.durationSeconds = record.durationSeconds
                existing.lastOpenedAt = record.lastOpenedAt
                if let bookmark = record.securityBookmarkData {
                    existing.securityBookmarkData = bookmark
                }
                existing.requiresReauthorization = record.requiresReauthorization
                try existing.update(db)
            } else {
                try record.insert(db)
            }
        } else {
            // Backward-compatible write for pre-v12 migration test databases.
            try db.execute(
                sql: """
                INSERT INTO recent_media_sessions (
                    id, urlString, title, lastPositionSeconds, durationSeconds, lastOpenedAt, securityBookmarkData
                ) VALUES (?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(urlString) DO UPDATE SET
                    title = excluded.title,
                    lastPositionSeconds = excluded.lastPositionSeconds,
                    durationSeconds = excluded.durationSeconds,
                    lastOpenedAt = excluded.lastOpenedAt,
                    securityBookmarkData = COALESCE(excluded.securityBookmarkData, recent_media_sessions.securityBookmarkData)
                """,
                arguments: [
                    record.id,
                    record.urlString,
                    record.title,
                    record.lastPositionSeconds,
                    record.durationSeconds,
                    record.lastOpenedAt,
                    record.securityBookmarkData
                ]
            )
        }
    }

    public func fetchRecentSession(urlString: String) throws -> RecentMediaSessionRecord? {
        try dbWriter.read { db in
            try RecentMediaSessionRecord
                .filter(Column("urlString") == urlString)
                .fetchOne(db)
        }
    }

    public func fetchRecentSessions(limit: Int = 20) throws -> [RecentMediaSessionRecord] {
        try dbWriter.read { db in
            try RecentMediaSessionRecord
                .order(Column("lastOpenedAt").desc)
                .limit(limit)
                .fetchAll(db)
        }
    }

    public func loadPreferences() throws -> PlayerPreferences {
        try dbWriter.read { db in
            guard let json = try String.fetchOne(
                db,
                sql: "SELECT value FROM app_metadata WHERE key = ?",
                arguments: ["player_preferences_v1"]
            ),
                  let data = json.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode(PlayerPreferences.self, from: data) else {
                return PlayerPreferences()
            }
            return decoded
        }
    }

    public func savePreferences(_ preferences: PlayerPreferences) throws {
        let encoded = try JSONEncoder().encode(preferences)
        let json = String(decoding: encoded, as: UTF8.self)
        try dbWriter.write { db in
            try db.execute(
                sql: """
                INSERT INTO app_metadata (key, value, updatedAt) VALUES (?, ?, ?)
                ON CONFLICT(key) DO UPDATE SET value = excluded.value, updatedAt = excluded.updatedAt
                """,
                arguments: ["player_preferences_v1", json, Date()]
            )
        }
    }

    public struct StartupSnapshot: Sendable {
        public var preferences: PlayerPreferences
        public var recentSessions: [RecentMediaSessionRecord]
        public var studyWorkspacePreferences: StudyWorkspacePreferences
        public var videoPresets: [VideoPreset]
        public var zoomPersistencePolicy: ZoomPersistencePolicy
        public var audioPresets: [AudioPreset]
        public var playbackProfiles: [PlaybackProfileRecord]
    }

    public func loadStartupSnapshot(recentLimit: Int = 12) throws -> StartupSnapshot {
        try dbWriter.read { db in
            let decoder = JSONDecoder()

            let metaRows = try Row.fetchAll(
                db,
                sql: "SELECT key, value FROM app_metadata WHERE key IN ('player_preferences_v1', 'study_workspace_prefs_v1', 'zoom_persistence_policy_v1')"
            )
            var meta: [String: String] = [:]
            for row in metaRows {
                if let k: String = row["key"], let v: String = row["value"] {
                    meta[k] = v
                }
            }

            let preferences: PlayerPreferences = meta["player_preferences_v1"]
                .flatMap { $0.data(using: .utf8) }
                .flatMap { try? decoder.decode(PlayerPreferences.self, from: $0) }
                ?? PlayerPreferences()

            let studyWorkspacePreferences: StudyWorkspacePreferences = meta["study_workspace_prefs_v1"]
                .flatMap { $0.data(using: .utf8) }
                .flatMap { try? decoder.decode(StudyWorkspacePreferences.self, from: $0) }
                ?? StudyWorkspacePreferences()

            let zoomPolicy: ZoomPersistencePolicy = meta["zoom_persistence_policy_v1"]
                .flatMap(ZoomPersistencePolicy.init(rawValue:))
                ?? .resetOnNewVideo

            let recentSessions = try RecentMediaSessionRecord
                .order(Column("lastOpenedAt").desc)
                .limit(recentLimit)
                .fetchAll(db)

            let vRows = try Row.fetchAll(db, sql: "SELECT * FROM video_presets ORDER BY isBuiltIn DESC, name ASC")
            let videoPresets: [VideoPreset] = vRows.compactMap { row in
                guard let id: String = row["id"],
                      let name: String = row["name"],
                      let json: String = row["stateJSON"],
                      let data = json.data(using: .utf8),
                      let state = try? decoder.decode(VideoStudioState.self, from: data) else {
                    return nil
                }
                return VideoPreset(
                    id: id,
                    name: name,
                    isBuiltIn: row["isBuiltIn"] ?? false,
                    state: state,
                    updatedAt: row["updatedAt"] ?? Date()
                )
            }

            let aRows = try Row.fetchAll(db, sql: "SELECT * FROM audio_presets ORDER BY isBuiltIn DESC, name ASC")
            let audioPresets: [AudioPreset] = aRows.compactMap { row in
                guard let id: String = row["id"],
                      let name: String = row["name"],
                      let json: String = row["stateJSON"],
                      let data = json.data(using: .utf8),
                      let state = try? decoder.decode(AudioProcessingState.self, from: data) else {
                    return nil
                }
                return AudioPreset(
                    id: id,
                    name: name,
                    isBuiltIn: row["isBuiltIn"] ?? false,
                    state: state,
                    updatedAt: row["updatedAt"] ?? Date()
                )
            }

            let pRows = try Row.fetchAll(
                db,
                sql: "SELECT payloadJSON FROM playback_profiles ORDER BY isBuiltIn DESC, name COLLATE NOCASE ASC"
            )
            let playbackProfiles: [PlaybackProfileRecord] = pRows.compactMap { row in
                guard let json: String = row["payloadJSON"],
                      let data = json.data(using: .utf8) else { return nil }
                return try? decoder.decode(PlaybackProfileRecord.self, from: data)
            }

            return StartupSnapshot(
                preferences: preferences,
                recentSessions: recentSessions,
                studyWorkspacePreferences: studyWorkspacePreferences,
                videoPresets: videoPresets,
                zoomPersistencePolicy: zoomPolicy,
                audioPresets: audioPresets,
                playbackProfiles: playbackProfiles
            )
        }
    }

    public func schemaVersionCount() throws -> Int {
        try dbWriter.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM grdb_migrations") ?? 0
        }
    }

    // MARK: - Phase 4 Subtitle Studio Persistence

    public func fetchSubtitlePresets() throws -> [SubtitlePreset] {
        try dbWriter.read { db in
            let rows = try Row.fetchAll(db, sql: "SELECT * FROM subtitle_presets ORDER BY isBuiltIn DESC, name ASC")
            return rows.compactMap { row in
                guard let id: String = row["id"],
                      let name: String = row["name"],
                      let json: String = row["styleJSON"],
                      let data = json.data(using: .utf8),
                      let style = try? JSONDecoder().decode(SubtitleStyle.self, from: data) else {
                    return nil
                }
                return SubtitlePreset(
                    id: id,
                    name: name,
                    isBuiltIn: row["isBuiltIn"] ?? false,
                    style: style,
                    updatedAt: row["updatedAt"] ?? Date()
                )
            }
        }
    }

    public func saveCustomSubtitlePreset(_ preset: SubtitlePreset) throws {
        guard !preset.isBuiltIn else { return }
        let data = try JSONEncoder().encode(preset.style)
        let json = String(decoding: data, as: UTF8.self)
        try dbWriter.write { db in
            try db.execute(
                sql: """
                INSERT INTO subtitle_presets (id, name, isBuiltIn, styleJSON, updatedAt)
                VALUES (?, ?, 0, ?, ?)
                ON CONFLICT(id) DO UPDATE SET name=excluded.name, styleJSON=excluded.styleJSON, updatedAt=excluded.updatedAt
                WHERE subtitle_presets.isBuiltIn = 0
                """,
                arguments: [preset.id, preset.name, json, preset.updatedAt]
            )
        }
    }

    public func renameCustomSubtitlePreset(id: String, newName: String) throws {
        try dbWriter.write { db in
            try db.execute(
                sql: "UPDATE subtitle_presets SET name = ?, updatedAt = ? WHERE id = ? AND isBuiltIn = 0",
                arguments: [newName, Date(), id]
            )
        }
    }

    public func deleteCustomSubtitlePreset(id: String) throws {
        try dbWriter.write { db in
            try db.execute(sql: "DELETE FROM subtitle_presets WHERE id = ? AND isBuiltIn = 0", arguments: [id])
        }
    }

    public func restoreBuiltInSubtitlePresets() throws {
        try dbWriter.write { db in
            for preset in SubtitlePreset.builtInPresets {
                let data = try JSONEncoder().encode(preset.style)
                let json = String(decoding: data, as: UTF8.self)
                try db.execute(
                    sql: """
                    INSERT INTO subtitle_presets (id, name, isBuiltIn, styleJSON, updatedAt)
                    VALUES (?, ?, 1, ?, ?)
                    ON CONFLICT(id) DO UPDATE SET name=excluded.name, styleJSON=excluded.styleJSON, updatedAt=excluded.updatedAt
                    """,
                    arguments: [preset.id, preset.name, json, Date()]
                )
            }
        }
    }

    public func fetchVideoSubtitleStyle(mediaKey: String) throws -> (presetID: String?, style: SubtitleStyle, secondaryVerticalPos: Int)? {
        try dbWriter.read { db in
            guard let row = try Row.fetchOne(db, sql: "SELECT * FROM video_subtitle_styles WHERE mediaKey = ?", arguments: [mediaKey]),
                  let json: String = row["styleJSON"],
                  let data = json.data(using: .utf8),
                  let style = try? JSONDecoder().decode(SubtitleStyle.self, from: data) else {
                return nil
            }
            return (row["presetID"], style, row["secondaryVerticalPos"] ?? 8)
        }
    }

    public func saveVideoSubtitleStyle(mediaKey: String, presetID: String?, style: SubtitleStyle, secondaryVerticalPos: Int) throws {
        let data = try JSONEncoder().encode(style)
        let json = String(decoding: data, as: UTF8.self)
        try dbWriter.write { db in
            try db.execute(
                sql: """
                INSERT INTO video_subtitle_styles (mediaKey, presetID, styleJSON, secondaryVerticalPos, updatedAt)
                VALUES (?, ?, ?, ?, ?)
                ON CONFLICT(mediaKey) DO UPDATE SET
                    presetID=excluded.presetID, styleJSON=excluded.styleJSON,
                    secondaryVerticalPos=excluded.secondaryVerticalPos, updatedAt=excluded.updatedAt
                """,
                arguments: [mediaKey, presetID, json, secondaryVerticalPos, Date()]
            )
        }
    }

    public func deleteVideoSubtitleStyle(mediaKey: String) throws {
        try dbWriter.write { db in
            try db.execute(sql: "DELETE FROM video_subtitle_styles WHERE mediaKey = ?", arguments: [mediaKey])
        }
    }

    public func loadProfileSubtitleStyle() throws -> SubtitleStyle {
        try dbWriter.read { db in
            guard let json = try String.fetchOne(db, sql: "SELECT value FROM app_metadata WHERE key = ?", arguments: ["active_subtitle_profile_v1"]),
                  let data = json.data(using: .utf8),
                  let style = try? JSONDecoder().decode(SubtitleStyle.self, from: data) else {
                return SubtitleStyle()
            }
            return style
        }
    }

    public func saveProfileSubtitleStyle(_ style: SubtitleStyle) throws {
        let data = try JSONEncoder().encode(style)
        let json = String(decoding: data, as: UTF8.self)
        try dbWriter.write { db in
            try db.execute(
                sql: """
                INSERT INTO app_metadata (key, value, updatedAt) VALUES (?, ?, ?)
                ON CONFLICT(key) DO UPDATE SET value=excluded.value, updatedAt=excluded.updatedAt
                """,
                arguments: ["active_subtitle_profile_v1", json, Date()]
            )
        }
    }

    // MARK: - Phase 5 Video Studio Persistence

    public func fetchVideoPresets() throws -> [VideoPreset] {
        try dbWriter.read { db in
            let rows = try Row.fetchAll(db, sql: "SELECT * FROM video_presets ORDER BY isBuiltIn DESC, name ASC")
            return rows.compactMap { row in
                guard let id: String = row["id"],
                      let name: String = row["name"],
                      let json: String = row["stateJSON"],
                      let data = json.data(using: .utf8),
                      let state = try? JSONDecoder().decode(VideoStudioState.self, from: data) else {
                    return nil
                }
                return VideoPreset(
                    id: id,
                    name: name,
                    isBuiltIn: row["isBuiltIn"] ?? false,
                    state: state,
                    updatedAt: row["updatedAt"] ?? Date()
                )
            }
        }
    }

    public func saveCustomVideoPreset(_ preset: VideoPreset) throws {
        guard !preset.isBuiltIn else { return }
        let data = try JSONEncoder().encode(preset.state)
        let json = String(decoding: data, as: UTF8.self)
        try dbWriter.write { db in
            try db.execute(
                sql: """
                INSERT INTO video_presets (id, name, isBuiltIn, stateJSON, updatedAt)
                VALUES (?, ?, 0, ?, ?)
                ON CONFLICT(id) DO UPDATE SET name=excluded.name, stateJSON=excluded.stateJSON, updatedAt=excluded.updatedAt
                WHERE video_presets.isBuiltIn = 0
                """,
                arguments: [preset.id, preset.name, json, preset.updatedAt]
            )
        }
    }

    public func renameCustomVideoPreset(id: String, newName: String) throws {
        try dbWriter.write { db in
            try db.execute(
                sql: "UPDATE video_presets SET name = ?, updatedAt = ? WHERE id = ? AND isBuiltIn = 0",
                arguments: [newName, Date(), id]
            )
        }
    }

    public func deleteCustomVideoPreset(id: String) throws {
        try dbWriter.write { db in
            try db.execute(sql: "DELETE FROM video_presets WHERE id = ? AND isBuiltIn = 0", arguments: [id])
        }
    }

    public func restoreBuiltInVideoPresets() throws {
        try dbWriter.write { db in
            for preset in VideoPreset.builtInPresets {
                let data = try JSONEncoder().encode(preset.state)
                let json = String(decoding: data, as: UTF8.self)
                try db.execute(
                    sql: """
                    INSERT INTO video_presets (id, name, isBuiltIn, stateJSON, updatedAt)
                    VALUES (?, ?, 1, ?, ?)
                    ON CONFLICT(id) DO UPDATE SET name=excluded.name, stateJSON=excluded.stateJSON, updatedAt=excluded.updatedAt
                    """,
                    arguments: [preset.id, preset.name, json, Date()]
                )
            }
        }
    }

    public func fetchVideoStudioPreference(mediaKey: String) throws -> (presetID: String?, state: VideoStudioState)? {
        try dbWriter.read { db in
            guard let row = try Row.fetchOne(db, sql: "SELECT * FROM video_studio_preferences WHERE mediaKey = ?", arguments: [mediaKey]),
                  let json: String = row["stateJSON"],
                  let data = json.data(using: .utf8),
                  let state = try? JSONDecoder().decode(VideoStudioState.self, from: data) else {
                return nil
            }
            return (row["presetID"], state)
        }
    }

    public func saveVideoStudioPreference(mediaKey: String, presetID: String?, state: VideoStudioState) throws {
        if state.isDefault && presetID == nil {
            try deleteVideoStudioPreference(mediaKey: mediaKey)
            return
        }
        let data = try JSONEncoder().encode(state)
        let json = String(decoding: data, as: UTF8.self)
        try dbWriter.write { db in
            try db.execute(
                sql: """
                INSERT INTO video_studio_preferences (mediaKey, presetID, stateJSON, updatedAt)
                VALUES (?, ?, ?, ?)
                ON CONFLICT(mediaKey) DO UPDATE SET
                    presetID=excluded.presetID, stateJSON=excluded.stateJSON, updatedAt=excluded.updatedAt
                """,
                arguments: [mediaKey, presetID, json, Date()]
            )
        }
    }

    public func deleteVideoStudioPreference(mediaKey: String) throws {
        try dbWriter.write { db in
            try db.execute(sql: "DELETE FROM video_studio_preferences WHERE mediaKey = ?", arguments: [mediaKey])
        }
    }

    public func loadProfileVideoStudioState() throws -> (presetID: String?, state: VideoStudioState) {
        try dbWriter.read { db in
            guard let json = try String.fetchOne(db, sql: "SELECT value FROM app_metadata WHERE key = ?", arguments: ["active_video_profile_v1"]),
                  let data = json.data(using: .utf8),
                  let payload = try? JSONDecoder().decode(VideoProfilePayload.self, from: data) else {
                return ("builtin.video.standard", VideoStudioState())
            }
            return (payload.presetID, payload.state)
        }
    }

    public func saveProfileVideoStudioState(presetID: String?, state: VideoStudioState) throws {
        let data = try JSONEncoder().encode(VideoProfilePayload(presetID: presetID, state: state))
        let json = String(decoding: data, as: UTF8.self)
        try dbWriter.write { db in
            try db.execute(
                sql: """
                INSERT INTO app_metadata (key, value, updatedAt) VALUES (?, ?, ?)
                ON CONFLICT(key) DO UPDATE SET value=excluded.value, updatedAt=excluded.updatedAt
                """,
                arguments: ["active_video_profile_v1", json, Date()]
            )
        }
    }

    public func loadZoomPersistencePolicy() throws -> ZoomPersistencePolicy {
        try dbWriter.read { db in
            guard let raw = try String.fetchOne(db, sql: "SELECT value FROM app_metadata WHERE key = ?", arguments: ["zoom_persistence_policy_v1"]),
                  let policy = ZoomPersistencePolicy(rawValue: raw) else {
                return .resetOnNewVideo
            }
            return policy
        }
    }

    public func saveZoomPersistencePolicy(_ policy: ZoomPersistencePolicy) throws {
        try dbWriter.write { db in
            try db.execute(
                sql: """
                INSERT INTO app_metadata (key, value, updatedAt) VALUES (?, ?, ?)
                ON CONFLICT(key) DO UPDATE SET value=excluded.value, updatedAt=excluded.updatedAt
                """,
                arguments: ["zoom_persistence_policy_v1", policy.rawValue, Date()]
            )
        }
    }

    // MARK: - Phase 5 Audio Studio Persistence

    public func fetchAudioPresets() throws -> [AudioPreset] {
        try dbWriter.read { db in
            let rows = try Row.fetchAll(db, sql: "SELECT * FROM audio_presets ORDER BY isBuiltIn DESC, name ASC")
            return rows.compactMap { row in
                guard let id: String = row["id"],
                      let name: String = row["name"],
                      let json: String = row["stateJSON"],
                      let data = json.data(using: .utf8),
                      let state = try? JSONDecoder().decode(AudioProcessingState.self, from: data) else {
                    return nil
                }
                return AudioPreset(
                    id: id,
                    name: name,
                    isBuiltIn: row["isBuiltIn"] ?? false,
                    state: state,
                    updatedAt: row["updatedAt"] ?? Date()
                )
            }
        }
    }

    public func saveCustomAudioPreset(_ preset: AudioPreset) throws {
        guard !preset.isBuiltIn else { return }
        let data = try JSONEncoder().encode(preset.state)
        let json = String(decoding: data, as: UTF8.self)
        try dbWriter.write { db in
            try db.execute(
                sql: """
                INSERT INTO audio_presets (id, name, isBuiltIn, stateJSON, updatedAt)
                VALUES (?, ?, 0, ?, ?)
                ON CONFLICT(id) DO UPDATE SET name=excluded.name, stateJSON=excluded.stateJSON, updatedAt=excluded.updatedAt
                WHERE audio_presets.isBuiltIn = 0
                """,
                arguments: [preset.id, preset.name, json, preset.updatedAt]
            )
        }
    }

    public func renameCustomAudioPreset(id: String, newName: String) throws {
        try dbWriter.write { db in
            try db.execute(
                sql: "UPDATE audio_presets SET name = ?, updatedAt = ? WHERE id = ? AND isBuiltIn = 0",
                arguments: [newName, Date(), id]
            )
        }
    }

    public func deleteCustomAudioPreset(id: String) throws {
        try dbWriter.write { db in
            try db.execute(sql: "DELETE FROM audio_presets WHERE id = ? AND isBuiltIn = 0", arguments: [id])
        }
    }

    public func restoreBuiltInAudioPresets() throws {
        try dbWriter.write { db in
            for preset in AudioPreset.builtInPresets {
                let data = try JSONEncoder().encode(preset.state)
                let json = String(decoding: data, as: UTF8.self)
                try db.execute(
                    sql: """
                    INSERT INTO audio_presets (id, name, isBuiltIn, stateJSON, updatedAt)
                    VALUES (?, ?, 1, ?, ?)
                    ON CONFLICT(id) DO UPDATE SET name=excluded.name, stateJSON=excluded.stateJSON, updatedAt=excluded.updatedAt
                    """,
                    arguments: [preset.id, preset.name, json, Date()]
                )
            }
        }
    }

    public func fetchAudioStudioPreference(mediaKey: String) throws -> (presetID: String?, state: AudioProcessingState)? {
        try dbWriter.read { db in
            guard let row = try Row.fetchOne(db, sql: "SELECT * FROM audio_studio_preferences WHERE mediaKey = ?", arguments: [mediaKey]),
                  let json: String = row["stateJSON"],
                  let data = json.data(using: .utf8),
                  let state = try? JSONDecoder().decode(AudioProcessingState.self, from: data) else {
                return nil
            }
            return (row["presetID"], state)
        }
    }

    public func saveAudioStudioPreference(mediaKey: String, presetID: String?, state: AudioProcessingState) throws {
        if state.isDefault && presetID == nil {
            try deleteAudioStudioPreference(mediaKey: mediaKey)
            return
        }
        let data = try JSONEncoder().encode(state)
        let json = String(decoding: data, as: UTF8.self)
        try dbWriter.write { db in
            try db.execute(
                sql: """
                INSERT INTO audio_studio_preferences (mediaKey, presetID, stateJSON, updatedAt)
                VALUES (?, ?, ?, ?)
                ON CONFLICT(mediaKey) DO UPDATE SET
                    presetID=excluded.presetID, stateJSON=excluded.stateJSON, updatedAt=excluded.updatedAt
                """,
                arguments: [mediaKey, presetID, json, Date()]
            )
        }
    }

    public func deleteAudioStudioPreference(mediaKey: String) throws {
        try dbWriter.write { db in
            try db.execute(sql: "DELETE FROM audio_studio_preferences WHERE mediaKey = ?", arguments: [mediaKey])
        }
    }

    public func loadProfileAudioStudioState() throws -> (presetID: String?, state: AudioProcessingState) {
        try dbWriter.read { db in
            guard let json = try String.fetchOne(db, sql: "SELECT value FROM app_metadata WHERE key = ?", arguments: ["active_audio_profile_v1"]),
                  let data = json.data(using: .utf8),
                  let payload = try? JSONDecoder().decode(AudioProfilePayload.self, from: data) else {
                return ("builtin.audio.standard", AudioProcessingState())
            }
            return (payload.presetID, payload.state)
        }
    }

    public func saveProfileAudioStudioState(presetID: String?, state: AudioProcessingState) throws {
        let data = try JSONEncoder().encode(AudioProfilePayload(presetID: presetID, state: state))
        let json = String(decoding: data, as: UTF8.self)
        try dbWriter.write { db in
            try db.execute(
                sql: """
                INSERT INTO app_metadata (key, value, updatedAt) VALUES (?, ?, ?)
                ON CONFLICT(key) DO UPDATE SET value=excluded.value, updatedAt=excluded.updatedAt
                """,
                arguments: ["active_audio_profile_v1", json, Date()]
            )
        }
    }
}

private struct VideoProfilePayload: Codable {
    var presetID: String?
    var state: VideoStudioState
}

private struct AudioProfilePayload: Codable {
    var presetID: String?
    var state: AudioProcessingState
}

// MARK: - Phase 8: Thumbnail Cache Metadata

public extension AppDatabase {
    func upsertThumbnailCacheEntry(_ entry: ThumbnailCacheEntryRecord) throws {
        try dbWriter.write { db in
            try db.execute(
                sql: """
                INSERT INTO thumbnail_cache_entries (
                    cacheKey, mediaIdentityKey, contentFingerprint, timestampSec,
                    fileName, byteSize, width, height, createdAt, lastAccessedAt
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(cacheKey) DO UPDATE SET
                    mediaIdentityKey = excluded.mediaIdentityKey,
                    contentFingerprint = excluded.contentFingerprint,
                    timestampSec = excluded.timestampSec,
                    fileName = excluded.fileName,
                    byteSize = excluded.byteSize,
                    width = excluded.width,
                    height = excluded.height,
                    lastAccessedAt = excluded.lastAccessedAt
                """,
                arguments: [
                    entry.cacheKey,
                    entry.mediaIdentityKey,
                    entry.contentFingerprint,
                    entry.timestampSec,
                    entry.fileName,
                    entry.byteSize,
                    entry.width,
                    entry.height,
                    entry.createdAt,
                    entry.lastAccessedAt
                ]
            )
        }
    }

    func fetchThumbnailCacheEntries(mediaIdentityKey: String) throws -> [ThumbnailCacheEntryRecord] {
        try dbWriter.read { db in
            let rows = try Row.fetchAll(
                db,
                sql: "SELECT * FROM thumbnail_cache_entries WHERE mediaIdentityKey = ? ORDER BY timestampSec ASC",
                arguments: [mediaIdentityKey]
            )
            return rows.map { row in
                ThumbnailCacheEntryRecord(
                    cacheKey: row["cacheKey"],
                    mediaIdentityKey: row["mediaIdentityKey"],
                    contentFingerprint: row["contentFingerprint"],
                    timestampSec: row["timestampSec"],
                    fileName: row["fileName"],
                    byteSize: row["byteSize"],
                    width: row["width"],
                    height: row["height"],
                    createdAt: row["createdAt"],
                    lastAccessedAt: row["lastAccessedAt"]
                )
            }
        }
    }

    func deleteThumbnailCacheEntries(mediaIdentityKey: String) throws {
        try dbWriter.write { db in
            try db.execute(
                sql: "DELETE FROM thumbnail_cache_entries WHERE mediaIdentityKey = ?",
                arguments: [mediaIdentityKey]
            )
        }
    }

    func clearThumbnailCacheEntries() throws {
        try dbWriter.write { db in
            try db.execute(sql: "DELETE FROM thumbnail_cache_entries")
        }
    }

    @discardableResult
    func pruneThumbnailCacheEntries(keepingMaxBytes maxBytes: Int64) throws -> [String] {
        try dbWriter.write { db in
            let totalBytes = try Int64.fetchOne(db, sql: "SELECT COALESCE(SUM(byteSize), 0) FROM thumbnail_cache_entries") ?? 0
            guard totalBytes > maxBytes else { return [] }

            let rows = try Row.fetchAll(
                db,
                sql: "SELECT cacheKey, fileName, byteSize FROM thumbnail_cache_entries ORDER BY lastAccessedAt ASC"
            )
            var currentTotal = totalBytes
            var keysToDelete: [String] = []
            var filesToDelete: [String] = []
            for row in rows {
                if currentTotal <= maxBytes { break }
                let key: String = row["cacheKey"]
                let fileName: String = row["fileName"]
                let byteSize: Int64 = row["byteSize"]
                keysToDelete.append(key)
                filesToDelete.append(fileName)
                currentTotal -= byteSize
            }
            for key in keysToDelete {
                try db.execute(sql: "DELETE FROM thumbnail_cache_entries WHERE cacheKey = ?", arguments: [key])
            }
            return filesToDelete
        }
    }
}
