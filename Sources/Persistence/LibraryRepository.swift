import Domain
import Foundation
import GRDB

public extension AppDatabase {
    // MARK: - Watched Folders

    func upsertWatchedFolder(_ folder: WatchedFolderRecord) throws {
        try dbWriter.write { db in
            try db.execute(
                sql: """
                INSERT INTO watched_folders (
                    id, displayName, path, securityBookmarkData, isRecursive, isEnabled, lastScannedAt, createdAt
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(path) DO UPDATE SET
                    displayName = excluded.displayName,
                    securityBookmarkData = COALESCE(excluded.securityBookmarkData, watched_folders.securityBookmarkData),
                    isRecursive = excluded.isRecursive,
                    isEnabled = excluded.isEnabled,
                    lastScannedAt = COALESCE(excluded.lastScannedAt, watched_folders.lastScannedAt)
                """,
                arguments: [
                    folder.id.uuidString,
                    folder.displayName,
                    folder.path,
                    folder.securityBookmarkData,
                    folder.isRecursive,
                    folder.isEnabled,
                    folder.lastScannedAt,
                    folder.createdAt
                ]
            )
        }
    }

    func fetchWatchedFolders() throws -> [WatchedFolderRecord] {
        try dbWriter.read { db in
            let rows = try Row.fetchAll(db, sql: "SELECT * FROM watched_folders ORDER BY displayName COLLATE NOCASE ASC")
            return rows.compactMap { row in
                guard let id = UUID(uuidString: row["id"] ?? "") else { return nil }
                return WatchedFolderRecord(
                    id: id,
                    displayName: row["displayName"],
                    path: row["path"],
                    securityBookmarkData: row["securityBookmarkData"],
                    isRecursive: row["isRecursive"],
                    isEnabled: row["isEnabled"],
                    lastScannedAt: row["lastScannedAt"],
                    createdAt: row["createdAt"]
                )
            }
        }
    }

    func updateWatchedFolderLastScanned(id: UUID, date: Date = Date()) throws {
        try dbWriter.write { db in
            try db.execute(
                sql: "UPDATE watched_folders SET lastScannedAt = ? WHERE id = ?",
                arguments: [date, id.uuidString]
            )
        }
    }

    func deleteWatchedFolder(id: UUID) throws {
        try dbWriter.write { db in
            try db.execute(sql: "DELETE FROM watched_folders WHERE id = ?", arguments: [id.uuidString])
        }
    }

    // MARK: - Collections, Playlists, Courses & Subjects

    func saveLibraryCollection(_ collection: LibraryCollectionRecord) throws {
        try dbWriter.write { db in
            try db.execute(
                sql: """
                INSERT INTO library_collections (
                    id, name, kind, parentID, colorToken, sortOrder, createdAt, updatedAt
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    name = excluded.name,
                    kind = excluded.kind,
                    parentID = excluded.parentID,
                    colorToken = excluded.colorToken,
                    sortOrder = excluded.sortOrder,
                    updatedAt = excluded.updatedAt
                """,
                arguments: [
                    collection.id.uuidString,
                    collection.name,
                    collection.kind.rawValue,
                    collection.parentID?.uuidString,
                    collection.colorToken.rawValue,
                    collection.sortOrder,
                    collection.createdAt,
                    collection.updatedAt
                ]
            )
        }
    }

    func fetchLibraryCollections(kind: LibraryCollectionKind? = nil) throws -> [LibraryCollectionRecord] {
        try dbWriter.read { db in
            let sql: String
            let args: StatementArguments
            if let kind {
                sql = "SELECT * FROM library_collections WHERE kind = ? ORDER BY sortOrder ASC, name COLLATE NOCASE ASC"
                args = [kind.rawValue]
            } else {
                sql = "SELECT * FROM library_collections ORDER BY kind ASC, sortOrder ASC, name COLLATE NOCASE ASC"
                args = []
            }
            let rows = try Row.fetchAll(db, sql: sql, arguments: args)
            return rows.compactMap { row in
                guard let id = UUID(uuidString: row["id"] ?? ""),
                      let kindVal = LibraryCollectionKind(rawValue: row["kind"] ?? "") else { return nil }
                let parentID = (row["parentID"] as String?).flatMap(UUID.init(uuidString:))
                let color = StudyColorToken(rawValue: row["colorToken"] ?? "blue") ?? .blue
                return LibraryCollectionRecord(
                    id: id,
                    name: row["name"],
                    kind: kindVal,
                    parentID: parentID,
                    colorToken: color,
                    sortOrder: row["sortOrder"],
                    createdAt: row["createdAt"],
                    updatedAt: row["updatedAt"]
                )
            }
        }
    }

    func deleteLibraryCollection(id: UUID) throws {
        try dbWriter.write { db in
            try db.execute(sql: "DELETE FROM library_collections WHERE id = ?", arguments: [id.uuidString])
        }
    }

    func addMedia(_ mediaItemID: UUID, toCollection collectionID: UUID, sortOrder: Int = 0) throws {
        try dbWriter.write { db in
            try db.execute(
                sql: """
                INSERT INTO library_collection_items (collectionID, mediaItemID, sortOrder, addedAt)
                VALUES (?, ?, ?, ?)
                ON CONFLICT(collectionID, mediaItemID) DO UPDATE SET sortOrder = excluded.sortOrder
                """,
                arguments: [collectionID.uuidString, mediaItemID.uuidString, sortOrder, Date()]
            )
        }
    }

    func removeMedia(_ mediaItemID: UUID, fromCollection collectionID: UUID) throws {
        try dbWriter.write { db in
            try db.execute(
                sql: "DELETE FROM library_collection_items WHERE collectionID = ? AND mediaItemID = ?",
                arguments: [collectionID.uuidString, mediaItemID.uuidString]
            )
        }
    }

    func fetchMediaIDs(inCollection collectionID: UUID) throws -> [UUID] {
        try dbWriter.read { db in
            let rows = try Row.fetchAll(
                db,
                sql: "SELECT mediaItemID FROM library_collection_items WHERE collectionID = ? ORDER BY sortOrder ASC, addedAt ASC",
                arguments: [collectionID.uuidString]
            )
            return rows.compactMap { UUID(uuidString: $0["mediaItemID"] ?? "") }
        }
    }

    // MARK: - Safe Scan Ingestion & Library Mutations

    /// Ingests scanned folder candidates using the single authoritative Gate 6A
    /// `resolveIncomingMedia` (`MediaIdentityMatcher.resolve`) policy.
    /// Never overwrites old content identity or merges distinct files on partial fingerprint alone.
    @discardableResult
    func ingestScannedFiles(
        _ candidates: [(url: URL, sample: MediaFingerprintSample, securityBookmarkData: Data?)]
    ) throws -> (discovered: Int, updated: Int, needsReview: Int) {
        var discovered = 0
        var updated = 0
        var needsReview = 0

        for item in candidates {
            let outcome = try resolveIncomingMedia(url: item.url, sample: item.sample)
            let title = item.url.deletingPathExtension().lastPathComponent

            switch outcome {
            case let .exactMatch(mediaID, needsLocationUpdate):
                if needsLocationUpdate {
                    _ = try relinkMediaItem(
                        mediaItemID: mediaID,
                        to: item.url,
                        title: nil,
                        sample: item.sample,
                        securityBookmarkData: item.securityBookmarkData
                    )
                } else {
                    try markMediaLocationState(mediaItemID: mediaID, availability: .available)
                }
                try setMediaLibraryMember(mediaItemID: mediaID, isLibraryMember: true)
                updated += 1

            case .newMedia:
                _ = try createMediaItem(
                    url: item.url,
                    title: title,
                    sample: item.sample,
                    securityBookmarkData: item.securityBookmarkData,
                    isLibraryMember: true
                )
                discovered += 1

            case .replacedAtPath, .possibleRelink, .ambiguousMatch:
                // Never auto-merge or attach existing study records/preferences to unconfirmed
                // or replaced content. `createMediaItem` isolates prior path preferences under
                // `urn:macvideoplayer:media:<oldUUID>` and detaches the old urlString cleanly.
                _ = try createMediaItem(
                    url: item.url,
                    title: title,
                    sample: item.sample,
                    securityBookmarkData: item.securityBookmarkData,
                    isLibraryMember: true
                )
                discovered += 1
                needsReview += 1
            }
        }
        return (discovered, updated, needsReview)
    }

    func setMediaLibraryMember(mediaItemID: UUID, isLibraryMember: Bool) throws {
        try dbWriter.write { db in
            try db.execute(
                sql: "UPDATE media_items SET isLibraryMember = ?, updatedAt = ? WHERE id = ?",
                arguments: [isLibraryMember, Date(), mediaItemID.uuidString]
            )
        }
    }

    @discardableResult
    func markMissingLocationsOffline(
        underFolderPath folderPath: String,
        isRecursive: Bool = true,
        presentFilePaths: Set<String>
    ) throws -> Int {
        func canonical(_ p: String) -> String {
            let std = URL(fileURLWithPath: p).standardizedFileURL.path
            if std.hasPrefix("/private/var/") || std.hasPrefix("/private/tmp/") {
                return String(std.dropFirst("/private".count))
            }
            return std
        }
        let resolvedFolder = canonical(folderPath)
        let normalizedPrefix = resolvedFolder.hasSuffix("/") ? resolvedFolder : resolvedFolder + "/"
        let resolvedPresent = Set(presentFilePaths.map(canonical))
        return try dbWriter.write { db in
            let rows = try Row.fetchAll(
                db,
                sql: "SELECT id, urlString FROM media_locations WHERE isPrimary = 1 AND availabilityState = 'available'"
            )
            var marked = 0
            for row in rows {
                guard let locID: String = row["id"],
                      let urlStr: String = row["urlString"],
                      let url = URL(string: urlStr),
                      url.isFileURL else { continue }
                let path = canonical(url.path)
                let inScope: Bool
                if isRecursive {
                    inScope = (path == resolvedFolder || path.hasPrefix(normalizedPrefix))
                } else {
                    let parentPath = canonical(url.deletingLastPathComponent().path)
                    inScope = (parentPath == resolvedFolder)
                }
                if inScope && !resolvedPresent.contains(path) {
                    try db.execute(
                        sql: "UPDATE media_locations SET availabilityState = 'offline', lastVerifiedAt = ? WHERE id = ?",
                        arguments: [Date(), locID]
                    )
                    marked += 1
                }
            }
            return marked
        }
    }

    func setMediaFavorite(mediaItemID: UUID, isFavorite: Bool) throws {
        try dbWriter.write { db in
            try db.execute(
                sql: "UPDATE media_items SET isFavorite = ?, updatedAt = ? WHERE id = ?",
                arguments: [isFavorite, Date(), mediaItemID.uuidString]
            )
        }
    }

    /// Removes an item from the library view without touching study records or deleting files on disk.
    func removeMediaFromLibrary(mediaItemID: UUID) throws {
        try dbWriter.write { db in
            try db.execute(
                sql: "DELETE FROM library_collection_items WHERE mediaItemID = ?",
                arguments: [mediaItemID.uuidString]
            )
            try db.execute(
                sql: "UPDATE media_items SET isLibraryMember = 0, updatedAt = ? WHERE id = ?",
                arguments: [Date(), mediaItemID.uuidString]
            )
        }
    }

    // MARK: - Indexed Library Queries

    func fetchLibraryItemSummaries(
        filter: LibrarySmartFilter = .all,
        searchQuery: String = "",
        collectionID: UUID? = nil,
        sort: LibrarySortOption = .titleAscending,
        limit: Int = 5000,
        offset: Int = 0
    ) throws -> [LibraryItemSummary] {
        try dbWriter.read { db in
            var whereClauses: [String] = []
            var args: [DatabaseValueConvertible?] = []

            if collectionID != nil {
                whereClauses.append("EXISTS (SELECT 1 FROM library_collection_items lci WHERE lci.collectionID = ? AND lci.mediaItemID = m.id)")
                args.append(collectionID!.uuidString)
            } else {
                switch filter {
                case .all, .duplicates:
                    whereClauses.append("m.isLibraryMember = 1")
                case .favorites:
                    whereClauses.append("m.isFavorite = 1")
                case .continueWatching:
                    whereClauses.append("rp.isCompleted = 0 AND rp.positionSec >= 5.0 AND (rp.durationSec <= 10.0 OR rp.positionSec < rp.durationSec * 0.95)")
                case .recentlyPlayed, .history:
                    whereClauses.append("EXISTS (SELECT 1 FROM playback_history ph WHERE ph.mediaItemID = m.id)")
                case .offline:
                    whereClauses.append("m.isLibraryMember = 1 AND COALESCE(ml.availabilityState, 'missing') != 'available'")
                }
            }

            let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                whereClauses.append("(m.title LIKE ? ESCAPE '\\' OR COALESCE(ml.urlString, '') LIKE ? ESCAPE '\\')")
                let escaped = trimmed
                    .replacingOccurrences(of: "\\", with: "\\\\")
                    .replacingOccurrences(of: "%", with: "\\%")
                    .replacingOccurrences(of: "_", with: "\\_")
                let pattern = "%\(escaped)%"
                args.append(pattern)
                args.append(pattern)
            }

            let whereSQL = whereClauses.isEmpty ? "" : "WHERE " + whereClauses.joined(separator: " AND ")
            let orderSQL: String
            switch sort {
            case .titleAscending:
                orderSQL = "m.title COLLATE NOCASE ASC"
            case .titleDescending:
                orderSQL = "m.title COLLATE NOCASE DESC"
            case .recentlyAdded:
                orderSQL = "m.createdAt DESC"
            case .recentlyPlayed:
                orderSQL = "COALESCE(lastPlayedAt, m.updatedAt) DESC"
            case .fileSizeDescending:
                orderSQL = "COALESCE(m.fileSizeBytes, 0) DESC"
            }

            let sql = """
            SELECT
                m.id AS m_id,
                m.title AS m_title,
                m.contentFingerprint AS m_fp,
                m.fileSizeBytes AS m_size,
                m.modifiedAt AS m_mod,
                m.isLibraryMember AS m_lib,
                m.isFavorite AS m_fav,
                m.createdAt AS m_created,
                m.updatedAt AS m_updated,
                ml.id AS loc_id,
                ml.urlString AS loc_url,
                ml.volumeUUID AS loc_vol,
                ml.fileResourceIDHash AS loc_res,
                ml.relativePath AS loc_rel,
                ml.availabilityState AS loc_avail,
                ml.lastVerifiedAt AS loc_verified,
                ml.isPrimary AS loc_primary,
                rp.positionSec AS rp_pos,
                rp.durationSec AS rp_dur,
                rp.isCompleted AS rp_done,
                rp.updatedAt AS rp_updated,
                (SELECT MAX(ph.startedAt) FROM playback_history ph WHERE ph.mediaItemID = m.id) AS lastPlayedAt,
                (SELECT COUNT(*) FROM study_notes sn WHERE sn.mediaItemID = m.id) AS noteCount,
                (SELECT COUNT(*) FROM media_bookmarks mb WHERE mb.mediaItemID = m.id) AS bookmarkCount
            FROM media_items m
            LEFT JOIN media_locations ml ON ml.mediaItemID = m.id AND ml.isPrimary = 1
            LEFT JOIN resume_positions rp ON rp.mediaItemID = m.id
            \(whereSQL)
            ORDER BY \(orderSQL)
            LIMIT ? OFFSET ?
            """
            args.append(limit)
            args.append(offset)

            let rows = try Row.fetchAll(db, sql: sql, arguments: StatementArguments(args))

            var collectionMap: [UUID: [UUID]] = [:]
            if !rows.isEmpty {
                let colRows = try Row.fetchAll(db, sql: "SELECT collectionID, mediaItemID FROM library_collection_items")
                for colRow in colRows {
                    if let cid = UUID(uuidString: colRow["collectionID"] ?? ""),
                       let mid = UUID(uuidString: colRow["mediaItemID"] ?? "") {
                        collectionMap[mid, default: []].append(cid)
                    }
                }
            }

            return rows.compactMap { row in
                guard let id = UUID(uuidString: row["m_id"] ?? "") else { return nil }
                let media = MediaItemRecord(
                    id: id,
                    title: row["m_title"],
                    contentFingerprint: row["m_fp"],
                    fileSizeBytes: row["m_size"],
                    modifiedAt: row["m_mod"],
                    isLibraryMember: row["m_lib"],
                    isFavorite: row["m_fav"],
                    createdAt: row["m_created"],
                    updatedAt: row["m_updated"]
                )
                var loc: MediaLocationRecord?
                if let locIDStr: String = row["loc_id"], let locID = UUID(uuidString: locIDStr) {
                    loc = MediaLocationRecord(
                        id: locID,
                        mediaItemID: id,
                        urlString: row["loc_url"],
                        volumeUUID: row["loc_vol"],
                        fileResourceIDHash: row["loc_res"],
                        relativePath: row["loc_rel"],
                        securityBookmarkData: nil,
                        availabilityState: MediaAvailabilityState(rawValue: row["loc_avail"] ?? "available") ?? .available,
                        lastVerifiedAt: row["loc_verified"] ?? Date(),
                        isPrimary: row["loc_primary"] ?? true
                    )
                }
                var resume: ResumePositionRecord?
                if let pos: Double = row["rp_pos"] {
                    resume = ResumePositionRecord(
                        mediaItemID: id,
                        positionSec: pos,
                        durationSec: row["rp_dur"] ?? 0,
                        isCompleted: row["rp_done"] ?? false,
                        updatedAt: row["rp_updated"] ?? Date()
                    )
                }
                return LibraryItemSummary(
                    mediaItem: media,
                    primaryLocation: loc,
                    resumePosition: resume,
                    lastPlayedAt: row["lastPlayedAt"],
                    noteCount: row["noteCount"] ?? 0,
                    bookmarkCount: row["bookmarkCount"] ?? 0,
                    collectionIDs: collectionMap[id] ?? []
                )
            }
        }
    }

    func fetchDuplicateMediaGroups() throws -> [DuplicateMediaGroup] {
        let allItems = try fetchLibraryItemSummaries(filter: .all, sort: .titleAscending, limit: 10_000)
        var grouped: [String: [LibraryItemSummary]] = [:]
        for item in allItems {
            guard let fp = item.mediaItem.contentFingerprint, !fp.isEmpty,
                  let size = item.mediaItem.fileSizeBytes, size > 0 else { continue }
            grouped["\(fp)|\(size)", default: []].append(item)
        }
        return grouped.compactMap { key, items in
            guard items.count > 1 else { return nil }
            let size = items[0].mediaItem.fileSizeBytes ?? 0
            return DuplicateMediaGroup(id: key, fileSizeBytes: size, items: items)
        }
        .sorted { $0.fileSizeBytes > $1.fileSizeBytes }
    }
}
