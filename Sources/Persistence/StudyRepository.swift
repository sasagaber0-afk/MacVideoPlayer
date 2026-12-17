import Domain
import Foundation
import GRDB

public extension AppDatabase {
    // MARK: - Media Identity & Relinking

    func fetchAllMediaItemsAndLocations() throws -> (items: [MediaItemRecord], locations: [MediaLocationRecord]) {
        try dbWriter.read { db in
            let itemRows = try Row.fetchAll(db, sql: "SELECT * FROM media_items ORDER BY updatedAt DESC")
            let items = itemRows.compactMap(Self.decodeMediaItem)
            let locRows = try Row.fetchAll(db, sql: "SELECT * FROM media_locations ORDER BY isPrimary DESC, lastVerifiedAt DESC")
            let locations = locRows.compactMap(Self.decodeMediaLocation)
            return (items, locations)
        }
    }

    func fetchMediaItem(id: UUID) throws -> MediaItemRecord? {
        try dbWriter.read { db in
            try Row.fetchOne(db, sql: "SELECT * FROM media_items WHERE id = ?", arguments: [id.uuidString])
                .flatMap(Self.decodeMediaItem)
        }
    }

    func fetchPrimaryLocation(for mediaItemID: UUID) throws -> MediaLocationRecord? {
        try dbWriter.read { db in
            try Row.fetchOne(
                db,
                sql: "SELECT * FROM media_locations WHERE mediaItemID = ? ORDER BY isPrimary DESC, lastVerifiedAt DESC LIMIT 1",
                arguments: [mediaItemID.uuidString]
            ).flatMap(Self.decodeMediaLocation)
        }
    }

    func resolveIncomingMedia(url: URL, sample: MediaFingerprintSample) throws -> MediaResolutionOutcome {
        let normalizedURL = url.standardizedFileURL.absoluteString
        let rawURL = url.absoluteString
        let (items, locations): ([MediaItemRecord], [MediaLocationRecord]) = try dbWriter.read { db in
            var candidateIDs = Set<String>()

            let fpRows = try String.fetchAll(
                db,
                sql: "SELECT id FROM media_items WHERE contentFingerprint = ?",
                arguments: [sample.contentFingerprint]
            )
            candidateIDs.formUnion(fpRows)

            let urlRows = try String.fetchAll(
                db,
                sql: "SELECT mediaItemID FROM media_locations WHERE urlString = ? OR urlString = ?",
                arguments: [normalizedURL, rawURL]
            )
            candidateIDs.formUnion(urlRows)

            if let vol = sample.volumeUUID, let res = sample.fileResourceIDHash {
                let resRows = try String.fetchAll(
                    db,
                    sql: "SELECT mediaItemID FROM media_locations WHERE volumeUUID = ? AND fileResourceIDHash = ?",
                    arguments: [vol, res]
                )
                candidateIDs.formUnion(resRows)
            }

            guard !candidateIDs.isEmpty else {
                return ([], [])
            }

            let placeholders = Array(repeating: "?", count: candidateIDs.count).joined(separator: ",")
            let idArgs = StatementArguments(Array(candidateIDs))
            let itemRows = try Row.fetchAll(
                db,
                sql: "SELECT * FROM media_items WHERE id IN (\(placeholders)) ORDER BY updatedAt DESC",
                arguments: idArgs
            )
            let items = itemRows.compactMap(Self.decodeMediaItem)

            let locRows = try Row.fetchAll(
                db,
                sql: "SELECT * FROM media_locations WHERE mediaItemID IN (\(placeholders)) ORDER BY isPrimary DESC, lastVerifiedAt DESC",
                arguments: idArgs
            )
            let locations = locRows.compactMap(Self.decodeMediaLocation)
            return (items, locations)
        }

        return MediaIdentityMatcher.resolve(
            incomingURL: url,
            sample: sample,
            existingItems: items,
            existingLocations: locations,
            locationExistsOnDisk: { loc in
                guard let parsed = URL(string: loc.urlString), parsed.isFileURL else { return false }
                return FileManager.default.fileExists(atPath: parsed.path)
            }
        )
    }

    struct StudyMediaBundle: Sendable {
        public var bookmarks: [MediaBookmark]
        public var notes: [StudyNote]
        public var userChapters: [MediaChapter]
        public var questionMarkers: [QuestionMarker]
        public var flashcards: [Flashcard]
        public var reviewQueueItems: [ReviewQueueItem]
        public var watchedIntervals: [WatchedInterval]
        public var studySessions: [StudySessionRecord]
        public var savedABLoops: [ABLoopPresetRecord]
    }

    func loadStudyMediaBundle(mediaItemID: UUID) throws -> StudyMediaBundle {
        let idStr = mediaItemID.uuidString
        return try dbWriter.read { db in
            let bookmarks = try Row.fetchAll(
                db,
                sql: "SELECT * FROM media_bookmarks WHERE mediaItemID = ? ORDER BY timestampSec ASC, createdAt ASC",
                arguments: [idStr]
            ).compactMap(Self.decodeBookmark)
            let notes = try Row.fetchAll(
                db,
                sql: "SELECT * FROM study_notes WHERE mediaItemID = ? ORDER BY timestampSec ASC, createdAt ASC",
                arguments: [idStr]
            ).compactMap(Self.decodeStudyNote)
            let userChapters = try Row.fetchAll(
                db,
                sql: "SELECT * FROM media_chapters WHERE mediaItemID = ? ORDER BY startSec ASC, sortOrder ASC",
                arguments: [idStr]
            ).compactMap(Self.decodeMediaChapter)
            let questionMarkers = try Row.fetchAll(
                db,
                sql: "SELECT * FROM question_markers WHERE mediaItemID = ? ORDER BY timestampSec ASC, createdAt ASC",
                arguments: [idStr]
            ).compactMap(Self.decodeQuestionMarker)
            let flashcards = try Row.fetchAll(
                db,
                sql: "SELECT * FROM flashcards WHERE mediaItemID = ? ORDER BY timestampSec ASC, createdAt ASC",
                arguments: [idStr]
            ).compactMap(Self.decodeFlashcard)
            let reviewQueueItems = try Row.fetchAll(
                db,
                sql: "SELECT * FROM review_queue_items WHERE mediaItemID = ? ORDER BY priorityOrder ASC, createdAt ASC",
                arguments: [idStr]
            ).compactMap(Self.decodeReviewQueueItem)
            let watchedIntervals = try Row.fetchAll(
                db,
                sql: "SELECT * FROM watched_intervals WHERE mediaItemID = ? ORDER BY startSec ASC",
                arguments: [idStr]
            ).compactMap { row -> WatchedInterval? in
                guard let idStr: String = row["id"],
                      let id = UUID(uuidString: idStr) else { return nil }
                return WatchedInterval(
                    id: id,
                    startSec: row["startSec"] ?? 0,
                    endSec: row["endSec"] ?? 0
                )
            }
            let studySessions = try Row.fetchAll(
                db,
                sql: "SELECT * FROM study_sessions WHERE mediaItemID = ? ORDER BY startedAt DESC",
                arguments: [idStr]
            ).compactMap(Self.decodeStudySession)
            let savedABLoops = try Row.fetchAll(
                db,
                sql: "SELECT * FROM ab_loop_presets WHERE mediaItemID = ? ORDER BY startSec ASC, createdAt ASC",
                arguments: [idStr]
            ).compactMap { row -> ABLoopPresetRecord? in
                guard let idStr: String = row["id"],
                      let id = UUID(uuidString: idStr),
                      let mStr: String = row["mediaItemID"],
                      let mID = UUID(uuidString: mStr),
                      let label: String = row["label"] else { return nil }
                return ABLoopPresetRecord(
                    id: id,
                    mediaItemID: mID,
                    label: label,
                    startSec: row["startSec"] ?? 0,
                    endSec: row["endSec"] ?? 0,
                    createdAt: row["createdAt"] ?? Date()
                )
            }
            return StudyMediaBundle(
                bookmarks: bookmarks,
                notes: notes,
                userChapters: userChapters,
                questionMarkers: questionMarkers,
                flashcards: flashcards,
                reviewQueueItems: reviewQueueItems,
                watchedIntervals: watchedIntervals,
                studySessions: studySessions,
                savedABLoops: savedABLoops
            )
        }
    }

    @discardableResult
    func createMediaItem(
        url: URL,
        title: String,
        sample: MediaFingerprintSample,
        securityBookmarkData: Data? = nil,
        isLibraryMember: Bool = false
    ) throws -> MediaItemRecord {
        let now = Date()
        let item = MediaItemRecord(
            id: UUID(),
            title: title,
            contentFingerprint: sample.contentFingerprint,
            fileSizeBytes: sample.fileSizeBytes,
            modifiedAt: sample.modifiedAt,
            isLibraryMember: isLibraryMember,
            isFavorite: false,
            createdAt: now,
            updatedAt: now
        )
        let normalizedURL = url.standardizedFileURL.absoluteString
        let rawURLString = url.absoluteString
        let loc = MediaLocationRecord(
            id: UUID(),
            mediaItemID: item.id,
            urlString: normalizedURL,
            volumeUUID: sample.volumeUUID,
            fileResourceIDHash: sample.fileResourceIDHash,
            relativePath: url.lastPathComponent,
            securityBookmarkData: securityBookmarkData,
            availabilityState: .available,
            lastVerifiedAt: now,
            isPrimary: true
        )
        try dbWriter.write { db in
            // If a prior distinct MediaItemRecord owned this path, move its Phase 3-5 legacy preferences
            // under a stable UUID-isolated alias key BEFORE detaching the URL pointer so the new file
            // at the reused path never accidentally inherits old track/studio settings, while the old
            // record retains its preferences if later relinked.
            let candidateKeys = Array(Set([normalizedURL, rawURLString]))
            var priorIDs = Set<UUID>()
            for key in candidateKeys {
                if let locOwner = try String.fetchOne(
                    db,
                    sql: "SELECT mediaItemID FROM media_locations WHERE urlString = ?",
                    arguments: [key]
                ), let uuid = UUID(uuidString: locOwner) {
                    priorIDs.insert(uuid)
                }
                if let aliasOwner = try String.fetchOne(
                    db,
                    sql: "SELECT mediaItemID FROM media_key_aliases WHERE legacyMediaKey = ?",
                    arguments: [key]
                ), let uuid = UUID(uuidString: aliasOwner) {
                    priorIDs.insert(uuid)
                }
            }
            for oldID in priorIDs where oldID != item.id {
                let isolatedKey = "urn:macvideoplayer:media:\(oldID.uuidString)"
                for oldKey in candidateKeys {
                    try Self.migrateLegacyPreferenceKey(from: oldKey, to: isolatedKey, in: db)
                    try db.execute(sql: "DELETE FROM media_track_preferences WHERE mediaKey = ?", arguments: [oldKey])
                    try db.execute(sql: "DELETE FROM video_subtitle_styles WHERE mediaKey = ?", arguments: [oldKey])
                    try db.execute(sql: "DELETE FROM video_studio_preferences WHERE mediaKey = ?", arguments: [oldKey])
                    try db.execute(sql: "DELETE FROM audio_studio_preferences WHERE mediaKey = ?", arguments: [oldKey])
                    try db.execute(sql: "DELETE FROM media_key_aliases WHERE legacyMediaKey = ? AND mediaItemID = ?", arguments: [oldKey, oldID.uuidString])
                }
                try db.execute(
                    sql: "INSERT OR REPLACE INTO media_key_aliases (legacyMediaKey, mediaItemID, updatedAt) VALUES (?, ?, ?)",
                    arguments: [isolatedKey, oldID.uuidString, now]
                )
            }

            try db.execute(sql: "DELETE FROM media_locations WHERE urlString = ?", arguments: [normalizedURL])
            try Self.insertMediaItem(item, in: db)
            try Self.insertMediaLocation(loc, in: db)
            try db.execute(
                sql: "INSERT OR REPLACE INTO media_key_aliases (legacyMediaKey, mediaItemID, updatedAt) VALUES (?, ?, ?)",
                arguments: [normalizedURL, item.id.uuidString, now]
            )
        }
        return item
    }

    /// Updates an existing `MediaItemRecord`'s location, fingerprint, security bookmark, and legacy
    /// Phase 3–5 preference keys (`mediaKey`) so rename/move/manual-relink preserves 100% of study & studio data.
    func relinkMediaItem(
        mediaItemID: UUID,
        to newURL: URL,
        title: String? = nil,
        sample: MediaFingerprintSample,
        securityBookmarkData: Data? = nil
    ) throws -> MediaItemRecord {
        let now = Date()
        let normalizedNewKey = newURL.standardizedFileURL.absoluteString
        return try dbWriter.write { db in
            guard let row = try Row.fetchOne(db, sql: "SELECT * FROM media_items WHERE id = ?", arguments: [mediaItemID.uuidString]),
                  var item = Self.decodeMediaItem(row) else {
                throw PersistenceError.recordNotFound("Media item \(mediaItemID.uuidString) not found for relinking.")
            }

            let existingLocations = try Row.fetchAll(
                db,
                sql: "SELECT urlString FROM media_locations WHERE mediaItemID = ?",
                arguments: [mediaItemID.uuidString]
            ).compactMap { $0["urlString"] as String? }

            let aliasKeys = try String.fetchAll(
                db,
                sql: "SELECT legacyMediaKey FROM media_key_aliases WHERE mediaItemID = ?",
                arguments: [mediaItemID.uuidString]
            )
            let candidateOldKeys = Array(Set(existingLocations + aliasKeys)).filter { $0 != normalizedNewKey }

            item.contentFingerprint = sample.contentFingerprint
            item.fileSizeBytes = sample.fileSizeBytes
            item.modifiedAt = sample.modifiedAt
            if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                item.title = title
            }
            item.updatedAt = now

            try db.execute(
                sql: """
                UPDATE media_items
                SET title = ?, contentFingerprint = ?, fileSizeBytes = ?, modifiedAt = ?, updatedAt = ?
                WHERE id = ?
                """,
                arguments: [
                    item.title,
                    item.contentFingerprint,
                    item.fileSizeBytes,
                    item.modifiedAt,
                    item.updatedAt,
                    mediaItemID.uuidString
                ]
            )

            // Mark previous locations non-primary and remove any conflicting row at the destination URL.
            try db.execute(
                sql: "UPDATE media_locations SET isPrimary = 0 WHERE mediaItemID = ?",
                arguments: [mediaItemID.uuidString]
            )
            try db.execute(
                sql: "DELETE FROM media_locations WHERE urlString = ?",
                arguments: [normalizedNewKey]
            )

            let loc = MediaLocationRecord(
                id: UUID(),
                mediaItemID: mediaItemID,
                urlString: normalizedNewKey,
                volumeUUID: sample.volumeUUID,
                fileResourceIDHash: sample.fileResourceIDHash,
                relativePath: newURL.lastPathComponent,
                securityBookmarkData: securityBookmarkData,
                availabilityState: .available,
                lastVerifiedAt: now,
                isPrimary: true
            )
            try Self.insertMediaLocation(loc, in: db)
            try db.execute(
                sql: "INSERT OR REPLACE INTO media_key_aliases (legacyMediaKey, mediaItemID, updatedAt) VALUES (?, ?, ?)",
                arguments: [normalizedNewKey, mediaItemID.uuidString, now]
            )

            // Carry forward Phase 3–5 path-keyed preferences if not already present under the new URL key.
            for oldKey in candidateOldKeys {
                try Self.migrateLegacyPreferenceKey(from: oldKey, to: normalizedNewKey, in: db)
            }

            return item
        }
    }

    func markMediaLocationState(mediaItemID: UUID, availability: MediaAvailabilityState) throws {
        try dbWriter.write { db in
            try db.execute(
                sql: "UPDATE media_locations SET availabilityState = ?, lastVerifiedAt = ? WHERE mediaItemID = ? AND isPrimary = 1",
                arguments: [availability.rawValue, Date(), mediaItemID.uuidString]
            )
        }
    }

    // MARK: - Resume Position & Playback History

    func fetchResumePosition(mediaItemID: UUID) throws -> ResumePositionRecord? {
        try dbWriter.read { db in
            guard let row = try Row.fetchOne(db, sql: "SELECT * FROM resume_positions WHERE mediaItemID = ?", arguments: [mediaItemID.uuidString]) else {
                return nil
            }
            return ResumePositionRecord(
                mediaItemID: mediaItemID,
                positionSec: row["positionSec"] ?? 0,
                durationSec: row["durationSec"] ?? 0,
                isCompleted: row["isCompleted"] ?? false,
                updatedAt: row["updatedAt"] ?? Date()
            )
        }
    }

    func saveResumePosition(_ record: ResumePositionRecord) throws {
        try dbWriter.write { db in
            try Self.saveResumePosition(record, in: db)
        }
    }

    static func saveResumePosition(_ record: ResumePositionRecord, in db: Database) throws {
        try db.execute(
            sql: """
            INSERT INTO resume_positions (mediaItemID, positionSec, durationSec, isCompleted, updatedAt)
            VALUES (?, ?, ?, ?, ?)
            ON CONFLICT(mediaItemID) DO UPDATE SET
                positionSec = excluded.positionSec,
                durationSec = CASE
                    WHEN excluded.durationSec > 0 THEN excluded.durationSec
                    ELSE resume_positions.durationSec
                END,
                isCompleted = excluded.isCompleted,
                updatedAt = excluded.updatedAt
            """,
            arguments: [
                record.mediaItemID.uuidString,
                StudyTimestampValidator.sanitize(record.positionSec),
                StudyTimestampValidator.sanitize(record.durationSec),
                record.isCompleted,
                record.updatedAt
            ]
        )
    }

    func recordPlaybackHistory(_ entry: PlaybackHistoryEntry) throws {
        try dbWriter.write { db in
            try Self.recordPlaybackHistory(entry, in: db)
        }
    }

    static func recordPlaybackHistory(_ entry: PlaybackHistoryEntry, in db: Database) throws {
        try db.execute(
            sql: """
            INSERT INTO playback_history (id, mediaItemID, startedAt, endedAt, watchedSeconds, completed)
            VALUES (?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                endedAt = excluded.endedAt,
                watchedSeconds = excluded.watchedSeconds,
                completed = excluded.completed
            """,
            arguments: [
                entry.id.uuidString,
                entry.mediaItemID.uuidString,
                entry.startedAt,
                entry.endedAt,
                max(0, entry.watchedSeconds),
                entry.completed
            ]
        )
    }

    /// Atomically persists recent media history, resume position, watched intervals, and playback history in a single SQLite transaction.
    func commitProgressSnapshotAtomically(
        recentRecord: RecentMediaSessionRecord,
        activeMediaItemID: UUID?,
        resumeRecord: ResumePositionRecord?,
        watchedIntervals: [WatchedInterval]?,
        historyEntry: PlaybackHistoryEntry?,
        recentLimit: Int = 12
    ) throws -> [RecentMediaSessionRecord] {
        try dbWriter.write { db in
            try Self.upsertRecentSession(recentRecord, in: db)
            if let activeMediaItemID {
                if let resumeRecord {
                    try Self.saveResumePosition(resumeRecord, in: db)
                }
                if let watchedIntervals {
                    try Self.replaceWatchedIntervals(watchedIntervals, for: activeMediaItemID, in: db)
                }
                if let historyEntry {
                    try Self.recordPlaybackHistory(historyEntry, in: db)
                }
            }
            return try RecentMediaSessionRecord
                .order(Column("lastOpenedAt").desc)
                .limit(recentLimit)
                .fetchAll(db)
        }
    }

    func fetchPlaybackHistory(mediaItemID: UUID? = nil, limit: Int = 50) throws -> [PlaybackHistoryEntry] {
        try dbWriter.read { db in
            let rows: [Row]
            if let mediaItemID {
                rows = try Row.fetchAll(
                    db,
                    sql: "SELECT * FROM playback_history WHERE mediaItemID = ? ORDER BY startedAt DESC LIMIT ?",
                    arguments: [mediaItemID.uuidString, limit]
                )
            } else {
                rows = try Row.fetchAll(
                    db,
                    sql: "SELECT * FROM playback_history ORDER BY startedAt DESC LIMIT ?",
                    arguments: [limit]
                )
            }
            return rows.compactMap { row in
                guard let idStr: String = row["id"], let id = UUID(uuidString: idStr),
                      let mediaStr: String = row["mediaItemID"], let mID = UUID(uuidString: mediaStr) else { return nil }
                return PlaybackHistoryEntry(
                    id: id,
                    mediaItemID: mID,
                    startedAt: row["startedAt"] ?? Date(),
                    endedAt: row["endedAt"] ?? Date(),
                    watchedSeconds: row["watchedSeconds"] ?? 0,
                    completed: row["completed"] ?? false
                )
            }
        }
    }

    // MARK: - Bookmarks

    func fetchBookmarks(
        mediaItemID: UUID,
        query: String = "",
        category: String? = nil,
        sort: StudySortOrder = .timestampAscending
    ) throws -> [MediaBookmark] {
        try dbWriter.read { db in
            var sql = "SELECT * FROM media_bookmarks WHERE mediaItemID = ?"
            var args: [DatabaseValueConvertible] = [mediaItemID.uuidString]
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                let pattern = "%\(trimmed)%"
                sql += " AND (title LIKE ? OR details LIKE ? OR category LIKE ?)"
                args.append(contentsOf: [pattern, pattern, pattern])
            }
            if let category, !category.isEmpty, category != "All" {
                sql += " AND category = ?"
                args.append(category)
            }
            sql += " ORDER BY " + Self.orderClause(for: sort, timestampColumn: "timestampSec", dateColumn: "updatedAt")
            let rows = try Row.fetchAll(db, sql: sql, arguments: StatementArguments(args))
            return rows.compactMap(Self.decodeBookmark)
        }
    }

    func saveBookmark(_ bookmark: MediaBookmark) throws {
        try dbWriter.write { db in
            try db.execute(
                sql: """
                INSERT INTO media_bookmarks (id, mediaItemID, timestampSec, title, details, category, colorToken, createdAt, updatedAt)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    timestampSec = excluded.timestampSec,
                    title = excluded.title,
                    details = excluded.details,
                    category = excluded.category,
                    colorToken = excluded.colorToken,
                    updatedAt = excluded.updatedAt
                """,
                arguments: [
                    bookmark.id.uuidString,
                    bookmark.mediaItemID.uuidString,
                    StudyTimestampValidator.sanitize(bookmark.timestampSec),
                    bookmark.title,
                    bookmark.details,
                    bookmark.category,
                    bookmark.colorToken.rawValue,
                    bookmark.createdAt,
                    bookmark.updatedAt
                ]
            )
        }
    }

    func deleteBookmark(id: UUID) throws {
        try dbWriter.write { db in
            try db.execute(
                sql: "DELETE FROM review_queue_items WHERE targetKind = 'bookmark' AND targetID = ?",
                arguments: [id.uuidString]
            )
            try db.execute(sql: "DELETE FROM media_bookmarks WHERE id = ?", arguments: [id.uuidString])
        }
    }

    // MARK: - Timestamped Notes & FTS5 Search

    func fetchNotes(
        mediaItemID: UUID,
        query: String = "",
        category: String? = nil,
        tag: String? = nil,
        sort: StudySortOrder = .timestampAscending
    ) throws -> [StudyNote] {
        try dbWriter.read { db in
            let order = Self.orderClause(for: sort, timestampColumn: "study_notes.timestampSec", dateColumn: "study_notes.updatedAt")
            let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)

            var sql = "SELECT study_notes.* FROM study_notes WHERE study_notes.mediaItemID = ?"
            var args: [DatabaseValueConvertible] = [mediaItemID.uuidString]

            if let category, !category.isEmpty, category != "All" {
                sql += " AND study_notes.category = ?"
                args.append(category)
            }

            if !trimmedQuery.isEmpty {
                // Combine FTS5 prefix matching (when query has clean tokens) with LIKE fallback so punctuation,
                // Arabic substrings, or medical comparisons like `< 30` always match accurately.
                let pattern = "%\(trimmedQuery)%"
                if let ftsQuery = Self.buildFTSPrefixQuery(trimmedQuery) {
                    sql += """
                     AND (
                        study_notes.rowid IN (SELECT rowid FROM study_notes_fts WHERE study_notes_fts MATCH ?)
                        OR study_notes.title LIKE ?
                        OR study_notes.bodyMarkdown LIKE ?
                        OR study_notes.tagsJSON LIKE ?
                     )
                    """
                    args.append(contentsOf: [ftsQuery, pattern, pattern, pattern])
                } else {
                    sql += " AND (study_notes.title LIKE ? OR study_notes.bodyMarkdown LIKE ? OR study_notes.category LIKE ? OR study_notes.tagsJSON LIKE ?)"
                    args.append(contentsOf: [pattern, pattern, pattern, pattern])
                }
            }

            sql += " ORDER BY " + order
            let rows = try Row.fetchAll(db, sql: sql, arguments: StatementArguments(args))
            var notes = rows.compactMap(Self.decodeStudyNote)
            if let tag, !tag.isEmpty, tag != "All" {
                let target = tag.lowercased()
                notes = notes.filter { note in note.tags.contains { $0.lowercased() == target } }
            }
            return notes
        }
    }

    func saveNote(_ note: StudyNote) throws {
        let tagsData = try JSONEncoder().encode(StudyTimestampValidator.normalizedTags(note.tags))
        let tagsJSON = String(decoding: tagsData, as: UTF8.self)
        try dbWriter.write { db in
            try db.execute(
                sql: """
                INSERT INTO study_notes (
                    id, mediaItemID, timestampSec, endTimestampSec, title, bodyMarkdown, category,
                    tagsJSON, colorToken, chapterID, bookmarkID, transcriptSegmentID, createdAt, updatedAt
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    timestampSec = excluded.timestampSec,
                    endTimestampSec = excluded.endTimestampSec,
                    title = excluded.title,
                    bodyMarkdown = excluded.bodyMarkdown,
                    category = excluded.category,
                    tagsJSON = excluded.tagsJSON,
                    colorToken = excluded.colorToken,
                    chapterID = excluded.chapterID,
                    bookmarkID = excluded.bookmarkID,
                    transcriptSegmentID = excluded.transcriptSegmentID,
                    updatedAt = excluded.updatedAt
                """,
                arguments: [
                    note.id.uuidString,
                    note.mediaItemID.uuidString,
                    StudyTimestampValidator.sanitize(note.timestampSec),
                    note.endTimestampSec.map { StudyTimestampValidator.sanitize($0) },
                    note.title,
                    note.bodyMarkdown,
                    note.category,
                    tagsJSON,
                    note.colorToken.rawValue,
                    note.chapterID?.uuidString,
                    note.bookmarkID?.uuidString,
                    note.transcriptSegmentID?.uuidString,
                    note.createdAt,
                    note.updatedAt
                ]
            )
        }
    }

    func deleteNote(id: UUID) throws {
        try dbWriter.write { db in
            try db.execute(
                sql: "DELETE FROM review_queue_items WHERE targetKind = 'note' AND targetID = ?",
                arguments: [id.uuidString]
            )
            try db.execute(sql: "DELETE FROM study_notes WHERE id = ?", arguments: [id.uuidString])
        }
    }

    // MARK: - User Chapters & Unified Markers

    func fetchUserChapters(mediaItemID: UUID) throws -> [MediaChapter] {
        try dbWriter.read { db in
            let rows = try Row.fetchAll(
                db,
                sql: "SELECT * FROM media_chapters WHERE mediaItemID = ? ORDER BY startSec ASC, sortOrder ASC",
                arguments: [mediaItemID.uuidString]
            )
            return rows.compactMap(Self.decodeMediaChapter)
        }
    }

    func saveUserChapter(_ chapter: MediaChapter) throws {
        try dbWriter.write { db in
            try db.execute(
                sql: """
                INSERT INTO media_chapters (id, mediaItemID, source, title, startSec, endSec, sortOrder, isHidden)
                VALUES (?, ?, 'user', ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    title = excluded.title,
                    startSec = excluded.startSec,
                    endSec = excluded.endSec,
                    sortOrder = excluded.sortOrder,
                    isHidden = excluded.isHidden
                """,
                arguments: [
                    chapter.id.uuidString,
                    chapter.mediaItemID.uuidString,
                    chapter.title,
                    StudyTimestampValidator.sanitize(chapter.startSec),
                    chapter.endSec.map { StudyTimestampValidator.sanitize($0) },
                    chapter.sortOrder,
                    chapter.isHidden
                ]
            )
        }
    }

    func deleteUserChapter(id: UUID) throws {
        try dbWriter.write { db in
            try db.execute(sql: "DELETE FROM media_chapters WHERE id = ? AND source = 'user'", arguments: [id.uuidString])
        }
    }

    func fetchStudyTimelineMarkers(
        mediaItemID: UUID,
        embeddedChapters: [ChapterInfo] = []
    ) throws -> [StudyTimelineMarker] {
        let userChapters = try fetchUserChapters(mediaItemID: mediaItemID)
        let mergedChapters = ChapterMerger.merge(
            embedded: embeddedChapters,
            userChapters: userChapters,
            mediaItemID: mediaItemID
        )
        let bookmarks = try fetchBookmarks(mediaItemID: mediaItemID)
        let notes = try fetchNotes(mediaItemID: mediaItemID)
        let questions = try fetchQuestionMarkers(mediaItemID: mediaItemID)
        return StudyTimelineMarker.buildUnified(
            mediaItemID: mediaItemID,
            mergedChapters: mergedChapters,
            bookmarks: bookmarks,
            notes: notes,
            questions: questions
        )
    }

    // MARK: - Question Markers & Flashcards

    func fetchQuestionMarkers(mediaItemID: UUID) throws -> [QuestionMarker] {
        try dbWriter.read { db in
            let rows = try Row.fetchAll(
                db,
                sql: "SELECT * FROM question_markers WHERE mediaItemID = ? ORDER BY timestampSec ASC, updatedAt DESC",
                arguments: [mediaItemID.uuidString]
            )
            return rows.compactMap(Self.decodeQuestionMarker)
        }
    }

    func saveQuestionMarker(_ marker: QuestionMarker) throws {
        let tagsData = try JSONEncoder().encode(StudyTimestampValidator.normalizedTags(marker.tags))
        let tagsJSON = String(decoding: tagsData, as: UTF8.self)
        try dbWriter.write { db in
            try db.execute(
                sql: """
                INSERT INTO question_markers (
                    id, mediaItemID, timestampSec, promptText, answerText, explanationText,
                    markerKind, status, category, tagsJSON, createdAt, updatedAt
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    timestampSec = excluded.timestampSec,
                    promptText = excluded.promptText,
                    answerText = excluded.answerText,
                    explanationText = excluded.explanationText,
                    markerKind = excluded.markerKind,
                    status = excluded.status,
                    category = excluded.category,
                    tagsJSON = excluded.tagsJSON,
                    updatedAt = excluded.updatedAt
                """,
                arguments: [
                    marker.id.uuidString,
                    marker.mediaItemID.uuidString,
                    StudyTimestampValidator.sanitize(marker.timestampSec),
                    marker.promptText,
                    marker.answerText,
                    marker.explanationText,
                    marker.markerKind.rawValue,
                    marker.status.rawValue,
                    marker.category,
                    tagsJSON,
                    marker.createdAt,
                    marker.updatedAt
                ]
            )
        }
    }

    func deleteQuestionMarker(id: UUID) throws {
        try dbWriter.write { db in
            try db.execute(
                sql: "DELETE FROM review_queue_items WHERE targetKind = 'question' AND targetID = ?",
                arguments: [id.uuidString]
            )
            try db.execute(sql: "DELETE FROM question_markers WHERE id = ?", arguments: [id.uuidString])
        }
    }

    func fetchFlashcards(mediaItemID: UUID, query: String = "") throws -> [Flashcard] {
        try dbWriter.read { db in
            var sql = "SELECT * FROM flashcards WHERE mediaItemID = ?"
            var args: [DatabaseValueConvertible] = [mediaItemID.uuidString]
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                let pattern = "%\(trimmed)%"
                sql += " AND (frontText LIKE ? OR backText LIKE ? OR category LIKE ? OR tagsJSON LIKE ?)"
                args.append(contentsOf: [pattern, pattern, pattern, pattern])
            }
            sql += " ORDER BY timestampSec ASC, updatedAt DESC"
            let rows = try Row.fetchAll(db, sql: sql, arguments: StatementArguments(args))
            return rows.compactMap(Self.decodeFlashcard)
        }
    }

    func saveFlashcard(_ card: Flashcard) throws {
        let tagsData = try JSONEncoder().encode(StudyTimestampValidator.normalizedTags(card.tags))
        let tagsJSON = String(decoding: tagsData, as: UTF8.self)
        try dbWriter.write { db in
            try db.execute(
                sql: """
                INSERT INTO flashcards (
                    id, mediaItemID, transcriptSegmentID, timestampSec, frontText, backText,
                    category, tagsJSON, reviewStatus, blindReviewDefaultHidden, createdAt, updatedAt
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    transcriptSegmentID = excluded.transcriptSegmentID,
                    timestampSec = excluded.timestampSec,
                    frontText = excluded.frontText,
                    backText = excluded.backText,
                    category = excluded.category,
                    tagsJSON = excluded.tagsJSON,
                    reviewStatus = excluded.reviewStatus,
                    blindReviewDefaultHidden = excluded.blindReviewDefaultHidden,
                    updatedAt = excluded.updatedAt
                """,
                arguments: [
                    card.id.uuidString,
                    card.mediaItemID.uuidString,
                    card.transcriptSegmentID?.uuidString,
                    StudyTimestampValidator.sanitize(card.timestampSec),
                    card.frontText,
                    card.backText,
                    card.category,
                    tagsJSON,
                    card.reviewStatus.rawValue,
                    card.blindReviewDefaultHidden,
                    card.createdAt,
                    card.updatedAt
                ]
            )
        }
    }

    func deleteFlashcard(id: UUID) throws {
        try dbWriter.write { db in
            try db.execute(
                sql: "DELETE FROM review_queue_items WHERE targetKind = 'flashcard' AND targetID = ?",
                arguments: [id.uuidString]
            )
            try db.execute(sql: "DELETE FROM flashcards WHERE id = ?", arguments: [id.uuidString])
        }
    }

    // MARK: - Review Queue (Deduplicated & Transactionally Synchronized)

    func fetchReviewQueue(mediaItemID: UUID? = nil, statusFilter: ReviewQueueStatus? = nil) throws -> [ReviewQueueItem] {
        try dbWriter.read { db in
            var sql = "SELECT * FROM review_queue_items WHERE 1=1"
            var args: [DatabaseValueConvertible] = []
            if let mediaItemID {
                sql += " AND mediaItemID = ?"
                args.append(mediaItemID.uuidString)
            }
            if let statusFilter {
                sql += " AND status = ?"
                args.append(statusFilter.rawValue)
            }
            sql += " ORDER BY CASE status WHEN 'pending' THEN 0 ELSE 1 END, priorityOrder ASC, createdAt ASC"
            let rows = try Row.fetchAll(db, sql: sql, arguments: StatementArguments(args))
            return rows.compactMap(Self.decodeReviewQueueItem)
        }
    }

    @discardableResult
    func enqueueForReview(_ item: ReviewQueueItem) throws -> ReviewQueueItem {
        try dbWriter.write { db in
            if let existingRow = try Row.fetchOne(
                db,
                sql: "SELECT * FROM review_queue_items WHERE mediaItemID = ? AND targetKind = ? AND targetID = ?",
                arguments: [item.mediaItemID.uuidString, item.targetKind.rawValue, item.targetID.uuidString]
            ), var existing = Self.decodeReviewQueueItem(existingRow) {
                existing.priorityOrder = item.priorityOrder
                existing.dueDate = item.dueDate ?? existing.dueDate
                existing.updatedAt = Date()
                try db.execute(
                    sql: "UPDATE review_queue_items SET priorityOrder = ?, dueDate = ?, updatedAt = ? WHERE id = ?",
                    arguments: [existing.priorityOrder, existing.dueDate, existing.updatedAt, existing.id.uuidString]
                )
                return existing
            }
            let maxOrder = try Int.fetchOne(
                db,
                sql: "SELECT COALESCE(MAX(priorityOrder), -1) FROM review_queue_items WHERE mediaItemID = ?",
                arguments: [item.mediaItemID.uuidString]
            ) ?? -1
            var inserted = item
            if inserted.priorityOrder == 0 {
                inserted.priorityOrder = maxOrder + 1
            }
            try db.execute(
                sql: """
                INSERT INTO review_queue_items (
                    id, mediaItemID, targetKind, targetID, status, priorityOrder, dueDate, lastReviewedAt, reviewCount, createdAt, updatedAt
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                arguments: [
                    inserted.id.uuidString,
                    inserted.mediaItemID.uuidString,
                    inserted.targetKind.rawValue,
                    inserted.targetID.uuidString,
                    inserted.status.rawValue,
                    inserted.priorityOrder,
                    inserted.dueDate,
                    inserted.lastReviewedAt,
                    inserted.reviewCount,
                    inserted.createdAt,
                    inserted.updatedAt
                ]
            )
            return inserted
        }
    }

    func updateReviewQueueStatus(
        queueItemID: UUID,
        status: ReviewQueueStatus,
        dueDate: Date? = nil,
        incrementReviewCount: Bool = true
    ) throws {
        let now = Date()
        try dbWriter.write { db in
            guard let row = try Row.fetchOne(db, sql: "SELECT * FROM review_queue_items WHERE id = ?", arguments: [queueItemID.uuidString]),
                  let existing = Self.decodeReviewQueueItem(row) else {
                throw PersistenceError.recordNotFound("Review queue item \(queueItemID.uuidString) not found.")
            }
            let nextCount = incrementReviewCount ? (existing.reviewCount + 1) : existing.reviewCount
            let nextLastReviewed = incrementReviewCount ? now : existing.lastReviewedAt
            let resolvedDueDate = dueDate ?? existing.dueDate
            try db.execute(
                sql: """
                UPDATE review_queue_items
                SET status = ?, dueDate = ?, lastReviewedAt = ?, reviewCount = ?, updatedAt = ?
                WHERE id = ?
                """,
                arguments: [status.rawValue, resolvedDueDate, nextLastReviewed, nextCount, now, queueItemID.uuidString]
            )
            let underlyingStatus: ReviewStatus = (status == .reviewed) ? .reviewed : .needsReview
            switch existing.targetKind {
            case .question:
                try db.execute(
                    sql: "UPDATE question_markers SET status = ?, updatedAt = ? WHERE id = ?",
                    arguments: [underlyingStatus.rawValue, now, existing.targetID.uuidString]
                )
            case .flashcard:
                try db.execute(
                    sql: "UPDATE flashcards SET reviewStatus = ?, updatedAt = ? WHERE id = ?",
                    arguments: [underlyingStatus.rawValue, now, existing.targetID.uuidString]
                )
            case .bookmark, .note:
                break
            }
        }
    }

    func updateReviewQueuePriority(queueItemID: UUID, priorityOrder: Int) throws {
        try dbWriter.write { db in
            try db.execute(
                sql: "UPDATE review_queue_items SET priorityOrder = ?, updatedAt = ? WHERE id = ?",
                arguments: [priorityOrder, Date(), queueItemID.uuidString]
            )
        }
    }

    /// Removes the item from the review queue ONLY without deleting its underlying question/flashcard/note/bookmark.
    func removeFromReviewQueue(queueItemID: UUID) throws {
        try dbWriter.write { db in
            try db.execute(sql: "DELETE FROM review_queue_items WHERE id = ?", arguments: [queueItemID.uuidString])
        }
    }

    // MARK: - Watched Intervals & Study Sessions

    func fetchWatchedIntervals(mediaItemID: UUID) throws -> [WatchedInterval] {
        try dbWriter.read { db in
            let rows = try Row.fetchAll(
                db,
                sql: "SELECT * FROM watched_intervals WHERE mediaItemID = ? ORDER BY startSec ASC",
                arguments: [mediaItemID.uuidString]
            )
            return rows.compactMap { row in
                guard let idStr: String = row["id"], let id = UUID(uuidString: idStr) else { return nil }
                return WatchedInterval(id: id, startSec: row["startSec"] ?? 0, endSec: row["endSec"] ?? 0)
            }
        }
    }

    func replaceWatchedIntervals(_ intervals: [WatchedInterval], for mediaItemID: UUID) throws {
        try dbWriter.write { db in
            try Self.replaceWatchedIntervals(intervals, for: mediaItemID, in: db)
        }
    }

    static func replaceWatchedIntervals(_ intervals: [WatchedInterval], for mediaItemID: UUID, in db: Database) throws {
        let merged = WatchedIntervalMerger.merge(intervals)
        let now = Date()
        try db.execute(sql: "DELETE FROM watched_intervals WHERE mediaItemID = ?", arguments: [mediaItemID.uuidString])
        for interval in merged {
            try db.execute(
                sql: """
                INSERT INTO watched_intervals (id, mediaItemID, startSec, endSec, updatedAt)
                VALUES (?, ?, ?, ?, ?)
                """,
                arguments: [interval.id.uuidString, mediaItemID.uuidString, interval.startSec, interval.endSec, now]
            )
        }
    }

    func fetchStudySessions(mediaItemID: UUID, limit: Int = 30) throws -> [StudySessionRecord] {
        try dbWriter.read { db in
            let rows = try Row.fetchAll(
                db,
                sql: "SELECT * FROM study_sessions WHERE mediaItemID = ? ORDER BY startedAt DESC LIMIT ?",
                arguments: [mediaItemID.uuidString, limit]
            )
            return rows.compactMap(Self.decodeStudySession)
        }
    }

    func saveStudySession(_ session: StudySessionRecord) throws {
        try dbWriter.write { db in
            try db.execute(
                sql: """
                INSERT INTO study_sessions (
                    id, mediaItemID, startedAt, endedAt, activeSeconds, notesCreatedCount, flashcardsReviewedCount, isActive
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    endedAt = excluded.endedAt,
                    activeSeconds = excluded.activeSeconds,
                    notesCreatedCount = excluded.notesCreatedCount,
                    flashcardsReviewedCount = excluded.flashcardsReviewedCount,
                    isActive = excluded.isActive
                """,
                arguments: [
                    session.id.uuidString,
                    session.mediaItemID.uuidString,
                    session.startedAt,
                    session.endedAt,
                    max(0, session.activeSeconds),
                    max(0, session.notesCreatedCount),
                    max(0, session.flashcardsReviewedCount),
                    session.isActive
                ]
            )
        }
    }

    /// Marks previously open active sessions closed after an abrupt quit without inflating elapsed duration.
    func finalizeOrphanedActiveStudySessions() throws {
        try dbWriter.write { db in
            try db.execute(
                sql: "UPDATE study_sessions SET isActive = 0, endedAt = COALESCE(endedAt, ?) WHERE isActive = 1",
                arguments: [Date()]
            )
        }
    }

    // MARK: - A-B Loop Presets & Workspace Preferences

    func fetchABLoopPresets(mediaItemID: UUID) throws -> [ABLoopPresetRecord] {
        try dbWriter.read { db in
            let rows = try Row.fetchAll(
                db,
                sql: "SELECT * FROM ab_loop_presets WHERE mediaItemID = ? ORDER BY startSec ASC, createdAt ASC",
                arguments: [mediaItemID.uuidString]
            )
            return rows.compactMap { row in
                guard let idStr: String = row["id"], let id = UUID(uuidString: idStr),
                      let mediaStr: String = row["mediaItemID"], let mID = UUID(uuidString: mediaStr),
                      let label: String = row["label"] else { return nil }
                return ABLoopPresetRecord(
                    id: id,
                    mediaItemID: mID,
                    label: label,
                    startSec: row["startSec"] ?? 0,
                    endSec: row["endSec"] ?? 0,
                    createdAt: row["createdAt"] ?? Date()
                )
            }
        }
    }

    func saveABLoopPreset(_ preset: ABLoopPresetRecord) throws {
        guard preset.isValid(duration: nil) else {
            throw PersistenceError.invalidData("A-B Loop range requires A < B.")
        }
        try dbWriter.write { db in
            try db.execute(
                sql: """
                INSERT INTO ab_loop_presets (id, mediaItemID, label, startSec, endSec, createdAt)
                VALUES (?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    label = excluded.label,
                    startSec = excluded.startSec,
                    endSec = excluded.endSec
                """,
                arguments: [
                    preset.id.uuidString,
                    preset.mediaItemID.uuidString,
                    preset.label,
                    preset.startSec,
                    preset.endSec,
                    preset.createdAt
                ]
            )
        }
    }

    func deleteABLoopPreset(id: UUID) throws {
        try dbWriter.write { db in
            try db.execute(sql: "DELETE FROM ab_loop_presets WHERE id = ?", arguments: [id.uuidString])
        }
    }

    func loadStudyWorkspacePreferences() throws -> StudyWorkspacePreferences {
        try dbWriter.read { db in
            guard let json = try String.fetchOne(db, sql: "SELECT value FROM app_metadata WHERE key = ?", arguments: ["study_workspace_prefs_v1"]),
                  let data = json.data(using: .utf8),
                  let prefs = try? JSONDecoder().decode(StudyWorkspacePreferences.self, from: data) else {
                return StudyWorkspacePreferences()
            }
            return prefs
        }
    }

    func saveStudyWorkspacePreferences(_ prefs: StudyWorkspacePreferences) throws {
        let data = try JSONEncoder().encode(prefs)
        let json = String(decoding: data, as: UTF8.self)
        try dbWriter.write { db in
            try db.execute(
                sql: """
                INSERT INTO app_metadata (key, value, updatedAt) VALUES (?, ?, ?)
                ON CONFLICT(key) DO UPDATE SET value = excluded.value, updatedAt = excluded.updatedAt
                """,
                arguments: ["study_workspace_prefs_v1", json, Date()]
            )
        }
    }

    // MARK: - Private Row Helpers

    private static func insertMediaItem(_ item: MediaItemRecord, in db: Database) throws {
        try db.execute(
            sql: """
            INSERT INTO media_items (id, title, contentFingerprint, fileSizeBytes, modifiedAt, isLibraryMember, isFavorite, createdAt, updatedAt)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            arguments: [
                item.id.uuidString,
                item.title,
                item.contentFingerprint,
                item.fileSizeBytes,
                item.modifiedAt,
                item.isLibraryMember,
                item.isFavorite,
                item.createdAt,
                item.updatedAt
            ]
        )
    }

    private static func insertMediaLocation(_ loc: MediaLocationRecord, in db: Database) throws {
        try db.execute(
            sql: """
            INSERT INTO media_locations (
                id, mediaItemID, urlString, volumeUUID, fileResourceIDHash, relativePath,
                securityBookmarkData, availabilityState, lastVerifiedAt, isPrimary
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            arguments: [
                loc.id.uuidString,
                loc.mediaItemID.uuidString,
                loc.urlString,
                loc.volumeUUID,
                loc.fileResourceIDHash,
                loc.relativePath,
                loc.securityBookmarkData,
                loc.availabilityState.rawValue,
                loc.lastVerifiedAt,
                loc.isPrimary
            ]
        )
    }

    private static func migrateLegacyPreferenceKey(from oldKey: String, to newKey: String, in db: Database) throws {
        // Carry forward Phase 3 track preferences, Phase 4 subtitle styles, Phase 5 video/audio studio preferences.
        if let row = try Row.fetchOne(db, sql: "SELECT * FROM media_track_preferences WHERE mediaKey = ?", arguments: [oldKey]) {
            let existsNew = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM media_track_preferences WHERE mediaKey = ?", arguments: [newKey]) ?? 0
            if existsNew == 0 {
                try db.execute(
                    sql: """
                    INSERT INTO media_track_preferences (
                        mediaKey, fileSize, audioMode, audioLanguage, audioTitle, audioCodec, audioChannels, audioOrdinal,
                        subtitleMode, subtitleLanguage, subtitleTitle, subtitleCodec, subtitleOrdinal,
                        externalSubtitlePath, externalSubtitleBookmark, subtitlesEnabled, audioDelayMs, subtitleDelayMs, updatedAt
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    arguments: [
                        newKey, row["fileSize"], row["audioMode"], row["audioLanguage"], row["audioTitle"],
                        row["audioCodec"], row["audioChannels"], row["audioOrdinal"], row["subtitleMode"],
                        row["subtitleLanguage"], row["subtitleTitle"], row["subtitleCodec"], row["subtitleOrdinal"],
                        row["externalSubtitlePath"], row["externalSubtitleBookmark"], row["subtitlesEnabled"],
                        row["audioDelayMs"], row["subtitleDelayMs"], Date()
                    ]
                )
            }
        }
        if let row = try Row.fetchOne(db, sql: "SELECT * FROM video_subtitle_styles WHERE mediaKey = ?", arguments: [oldKey]) {
            try db.execute(
                sql: """
                INSERT OR IGNORE INTO video_subtitle_styles (mediaKey, presetID, styleJSON, secondaryVerticalPos, updatedAt)
                VALUES (?, ?, ?, ?, ?)
                """,
                arguments: [newKey, row["presetID"], row["styleJSON"], row["secondaryVerticalPos"], Date()]
            )
        }
        if let row = try Row.fetchOne(db, sql: "SELECT * FROM video_studio_preferences WHERE mediaKey = ?", arguments: [oldKey]) {
            try db.execute(
                sql: """
                INSERT OR IGNORE INTO video_studio_preferences (mediaKey, presetID, stateJSON, updatedAt)
                VALUES (?, ?, ?, ?)
                """,
                arguments: [newKey, row["presetID"], row["stateJSON"], Date()]
            )
        }
        if let row = try Row.fetchOne(db, sql: "SELECT * FROM audio_studio_preferences WHERE mediaKey = ?", arguments: [oldKey]) {
            try db.execute(
                sql: """
                INSERT OR IGNORE INTO audio_studio_preferences (mediaKey, presetID, stateJSON, updatedAt)
                VALUES (?, ?, ?, ?)
                """,
                arguments: [newKey, row["presetID"], row["stateJSON"], Date()]
            )
        }
    }

    private static func decodeMediaItem(_ row: Row) -> MediaItemRecord? {
        guard let idStr: String = row["id"], let id = UUID(uuidString: idStr),
              let title: String = row["title"] else { return nil }
        return MediaItemRecord(
            id: id,
            title: title,
            contentFingerprint: row["contentFingerprint"],
            fileSizeBytes: row["fileSizeBytes"],
            modifiedAt: row["modifiedAt"],
            isLibraryMember: row["isLibraryMember"] ?? false,
            isFavorite: row["isFavorite"] ?? false,
            createdAt: row["createdAt"] ?? Date(),
            updatedAt: row["updatedAt"] ?? Date()
        )
    }

    private static func decodeMediaLocation(_ row: Row) -> MediaLocationRecord? {
        guard let idStr: String = row["id"], let id = UUID(uuidString: idStr),
              let itemStr: String = row["mediaItemID"], let itemID = UUID(uuidString: itemStr),
              let urlStr: String = row["urlString"] else { return nil }
        let stateRaw: String = row["availabilityState"] ?? "available"
        return MediaLocationRecord(
            id: id,
            mediaItemID: itemID,
            urlString: urlStr,
            volumeUUID: row["volumeUUID"],
            fileResourceIDHash: row["fileResourceIDHash"],
            relativePath: row["relativePath"],
            securityBookmarkData: row["securityBookmarkData"],
            availabilityState: MediaAvailabilityState(rawValue: stateRaw) ?? .available,
            lastVerifiedAt: row["lastVerifiedAt"] ?? Date(),
            isPrimary: row["isPrimary"] ?? false
        )
    }

    private static func decodeBookmark(_ row: Row) -> MediaBookmark? {
        guard let idStr: String = row["id"], let id = UUID(uuidString: idStr),
              let mediaStr: String = row["mediaItemID"], let mediaID = UUID(uuidString: mediaStr),
              let title: String = row["title"] else { return nil }
        return MediaBookmark(
            id: id,
            mediaItemID: mediaID,
            timestampSec: row["timestampSec"] ?? 0,
            title: title,
            details: row["details"] ?? "",
            category: row["category"] ?? "General",
            colorToken: StudyColorToken(rawValue: row["colorToken"] ?? "blue") ?? .blue,
            createdAt: row["createdAt"] ?? Date(),
            updatedAt: row["updatedAt"] ?? Date()
        )
    }

    private static func decodeStudyNote(_ row: Row) -> StudyNote? {
        guard let idStr: String = row["id"], let id = UUID(uuidString: idStr),
              let mediaStr: String = row["mediaItemID"], let mediaID = UUID(uuidString: mediaStr),
              let body: String = row["bodyMarkdown"] else { return nil }
        let tagsJSON: String = row["tagsJSON"] ?? "[]"
        let tags = (try? JSONDecoder().decode([String].self, from: Data(tagsJSON.utf8))) ?? []
        return StudyNote(
            id: id,
            mediaItemID: mediaID,
            timestampSec: row["timestampSec"] ?? 0,
            endTimestampSec: row["endTimestampSec"],
            title: row["title"] ?? "",
            bodyMarkdown: body,
            category: row["category"] ?? "Lecture",
            tags: tags,
            colorToken: StudyColorToken(rawValue: row["colorToken"] ?? "slate") ?? .slate,
            chapterID: (row["chapterID"] as String?).flatMap(UUID.init(uuidString:)),
            bookmarkID: (row["bookmarkID"] as String?).flatMap(UUID.init(uuidString:)),
            transcriptSegmentID: (row["transcriptSegmentID"] as String?).flatMap(UUID.init(uuidString:)),
            createdAt: row["createdAt"] ?? Date(),
            updatedAt: row["updatedAt"] ?? Date()
        )
    }

    private static func decodeMediaChapter(_ row: Row) -> MediaChapter? {
        guard let idStr: String = row["id"], let id = UUID(uuidString: idStr),
              let mediaStr: String = row["mediaItemID"], let mediaID = UUID(uuidString: mediaStr),
              let title: String = row["title"] else { return nil }
        let src = ChapterSource(rawValue: row["source"] ?? "user") ?? .user
        return MediaChapter(
            id: id,
            mediaItemID: mediaID,
            source: src,
            title: title,
            startSec: row["startSec"] ?? 0,
            endSec: row["endSec"],
            sortOrder: row["sortOrder"] ?? 0,
            isHidden: row["isHidden"] ?? false
        )
    }

    private static func decodeQuestionMarker(_ row: Row) -> QuestionMarker? {
        guard let idStr: String = row["id"], let id = UUID(uuidString: idStr),
              let mediaStr: String = row["mediaItemID"], let mediaID = UUID(uuidString: mediaStr),
              let prompt: String = row["promptText"] else { return nil }
        let tagsJSON: String = row["tagsJSON"] ?? "[]"
        let tags = (try? JSONDecoder().decode([String].self, from: Data(tagsJSON.utf8))) ?? []
        return QuestionMarker(
            id: id,
            mediaItemID: mediaID,
            timestampSec: row["timestampSec"] ?? 0,
            promptText: prompt,
            answerText: row["answerText"] ?? "",
            explanationText: row["explanationText"] ?? "",
            markerKind: QuestionMarkerKind(rawValue: row["markerKind"] ?? "question") ?? .question,
            status: ReviewStatus(rawValue: row["status"] ?? "unresolved") ?? .unresolved,
            category: row["category"] ?? "Review",
            tags: tags,
            createdAt: row["createdAt"] ?? Date(),
            updatedAt: row["updatedAt"] ?? Date()
        )
    }

    private static func decodeFlashcard(_ row: Row) -> Flashcard? {
        guard let idStr: String = row["id"], let id = UUID(uuidString: idStr),
              let mediaStr: String = row["mediaItemID"], let mediaID = UUID(uuidString: mediaStr),
              let front: String = row["frontText"],
              let back: String = row["backText"] else { return nil }
        let tagsJSON: String = row["tagsJSON"] ?? "[]"
        let tags = (try? JSONDecoder().decode([String].self, from: Data(tagsJSON.utf8))) ?? []
        return Flashcard(
            id: id,
            mediaItemID: mediaID,
            transcriptSegmentID: (row["transcriptSegmentID"] as String?).flatMap(UUID.init(uuidString:)),
            timestampSec: row["timestampSec"] ?? 0,
            frontText: front,
            backText: back,
            category: row["category"] ?? "Active Recall",
            tags: tags,
            reviewStatus: ReviewStatus(rawValue: row["reviewStatus"] ?? "unresolved") ?? .unresolved,
            blindReviewDefaultHidden: row["blindReviewDefaultHidden"] ?? true,
            createdAt: row["createdAt"] ?? Date(),
            updatedAt: row["updatedAt"] ?? Date()
        )
    }

    private static func decodeReviewQueueItem(_ row: Row) -> ReviewQueueItem? {
        guard let idStr: String = row["id"], let id = UUID(uuidString: idStr),
              let mediaStr: String = row["mediaItemID"], let mediaID = UUID(uuidString: mediaStr),
              let kindStr: String = row["targetKind"], let kind = ReviewQueueTargetKind(rawValue: kindStr),
              let targetStr: String = row["targetID"], let targetID = UUID(uuidString: targetStr) else { return nil }
        return ReviewQueueItem(
            id: id,
            mediaItemID: mediaID,
            targetKind: kind,
            targetID: targetID,
            status: ReviewQueueStatus(rawValue: row["status"] ?? "pending") ?? .pending,
            priorityOrder: row["priorityOrder"] ?? 0,
            dueDate: row["dueDate"],
            lastReviewedAt: row["lastReviewedAt"],
            reviewCount: row["reviewCount"] ?? 0,
            createdAt: row["createdAt"] ?? Date(),
            updatedAt: row["updatedAt"] ?? Date()
        )
    }

    private static func decodeStudySession(_ row: Row) -> StudySessionRecord? {
        guard let idStr: String = row["id"], let id = UUID(uuidString: idStr),
              let mediaStr: String = row["mediaItemID"], let mediaID = UUID(uuidString: mediaStr) else { return nil }
        return StudySessionRecord(
            id: id,
            mediaItemID: mediaID,
            startedAt: row["startedAt"] ?? Date(),
            endedAt: row["endedAt"],
            activeSeconds: row["activeSeconds"] ?? 0,
            notesCreatedCount: row["notesCreatedCount"] ?? 0,
            flashcardsReviewedCount: row["flashcardsReviewedCount"] ?? 0,
            isActive: row["isActive"] ?? false
        )
    }

    private static func orderClause(for sort: StudySortOrder, timestampColumn: String, dateColumn: String) -> String {
        switch sort {
        case .timestampAscending: return "\(timestampColumn) ASC, \(dateColumn) DESC"
        case .timestampDescending: return "\(timestampColumn) DESC, \(dateColumn) DESC"
        case .newestFirst: return "\(dateColumn) DESC"
        case .titleAscending: return "title COLLATE NOCASE ASC, \(timestampColumn) ASC"
        }
    }

    static func buildFTSPrefixQuery(_ query: String) -> String? {
        let tokens = query
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count >= 2 }
        guard !tokens.isEmpty else { return nil }
        return tokens.map { "\"\($0)\"*" }.joined(separator: " AND ")
    }
}

public enum PersistenceError: Error, LocalizedError, Sendable {
    case recordNotFound(String)
    case invalidData(String)

    public var errorDescription: String? {
        switch self {
        case let .recordNotFound(msg): return msg
        case let .invalidData(msg): return msg
        }
    }
}
