import Domain
import Foundation
import GRDB

public extension AppDatabase {
    // MARK: - Transcript Persistence (Phase 7)

    func fetchPrimaryTranscript(mediaItemID: UUID) throws -> (document: TranscriptDocument, segments: [TranscriptSegment])? {
        try dbWriter.read { db in
            guard let docRow = try Row.fetchOne(
                db,
                sql: "SELECT * FROM transcripts WHERE mediaItemID = ? ORDER BY isPrimary DESC, updatedAt DESC LIMIT 1",
                arguments: [mediaItemID.uuidString]
            ), let doc = Self.decodeTranscriptDocument(docRow) else {
                return nil
            }
            let segRows = try Row.fetchAll(
                db,
                sql: "SELECT * FROM transcript_segments WHERE transcriptID = ? ORDER BY sortOrder ASC, rowid ASC",
                arguments: [doc.id.uuidString]
            )
            let segments = segRows.compactMap(Self.decodeTranscriptSegment)
            return (doc, segments)
        }
    }

    func fetchTranscriptCount(mediaItemID: UUID) throws -> Int {
        try dbWriter.read { db in
            try Int.fetchOne(
                db,
                sql: "SELECT COUNT(*) FROM transcripts WHERE mediaItemID = ?",
                arguments: [mediaItemID.uuidString]
            ) ?? 0
        }
    }

    /// Transactionally saves/imports a transcript document and its segments.
    /// When `replaceExisting` is true, existing linked `study_notes.transcriptSegmentID` and
    /// `flashcards.transcriptSegmentID` references are explicitly cleared (NOT deleted) before removing prior transcripts.
    func saveImportedTranscript(
        document: TranscriptDocument,
        segments: [TranscriptSegment],
        replaceExisting: Bool = true
    ) throws {
        let diagnosticsData = try JSONEncoder().encode(document.importDiagnostics)
        let diagnosticsJSON = String(decoding: diagnosticsData, as: UTF8.self)

        try dbWriter.write { db in
            if replaceExisting {
                try db.execute(
                    sql: "UPDATE study_notes SET transcriptSegmentID = NULL WHERE mediaItemID = ? AND transcriptSegmentID IS NOT NULL",
                    arguments: [document.mediaItemID.uuidString]
                )
                try db.execute(
                    sql: "UPDATE flashcards SET transcriptSegmentID = NULL WHERE mediaItemID = ? AND transcriptSegmentID IS NOT NULL",
                    arguments: [document.mediaItemID.uuidString]
                )
                try db.execute(
                    sql: "DELETE FROM transcripts WHERE mediaItemID = ?",
                    arguments: [document.mediaItemID.uuidString]
                )
            } else {
                try db.execute(
                    sql: "UPDATE transcripts SET isPrimary = 0 WHERE mediaItemID = ?",
                    arguments: [document.mediaItemID.uuidString]
                )
            }

            try db.execute(
                sql: """
                INSERT INTO transcripts (
                    id, mediaItemID, title, sourceFormat, sourceFilename, sourceFilePath,
                    syncOffsetSec, isPrimary, importDiagnosticsJSON, createdAt, updatedAt
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    title = excluded.title,
                    sourceFormat = excluded.sourceFormat,
                    sourceFilename = excluded.sourceFilename,
                    sourceFilePath = excluded.sourceFilePath,
                    syncOffsetSec = excluded.syncOffsetSec,
                    isPrimary = excluded.isPrimary,
                    importDiagnosticsJSON = excluded.importDiagnosticsJSON,
                    updatedAt = excluded.updatedAt
                """,
                arguments: [
                    document.id.uuidString,
                    document.mediaItemID.uuidString,
                    document.title,
                    document.sourceFormat.rawValue,
                    document.sourceFilename,
                    document.sourceFilePath,
                    document.syncOffsetSec.isFinite ? document.syncOffsetSec : 0,
                    document.isPrimary,
                    diagnosticsJSON,
                    document.createdAt,
                    document.updatedAt
                ]
            )

            let insertStatement = try db.makeStatement(
                sql: """
                INSERT INTO transcript_segments (
                    id, transcriptID, mediaItemID, sortOrder, startSec, endSec, text, createdAt, updatedAt
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                """
            )
            for (idx, seg) in segments.enumerated() {
                let validStart: Double? = (seg.startSec.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil })
                let validEnd: Double?
                if let s = validStart, let e = seg.endSec, e.isFinite, e >= s {
                    validEnd = e
                } else {
                    validEnd = nil
                }
                try insertStatement.execute(arguments: [
                    seg.id.uuidString,
                    document.id.uuidString,
                    document.mediaItemID.uuidString,
                    idx,
                    validStart,
                    validEnd,
                    seg.text,
                    seg.createdAt,
                    seg.updatedAt
                ])
            }
        }
    }

    func upsertTranscriptSegment(_ segment: TranscriptSegment) throws {
        let validStart: Double? = segment.startSec.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        let validEnd: Double? = if let s = validStart, let e = segment.endSec, e.isFinite, e >= s { e } else { nil }

        try dbWriter.write { db in
            try db.execute(
                sql: """
                INSERT INTO transcript_segments (
                    id, transcriptID, mediaItemID, sortOrder, startSec, endSec, text, createdAt, updatedAt
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    sortOrder = excluded.sortOrder,
                    startSec = excluded.startSec,
                    endSec = excluded.endSec,
                    text = excluded.text,
                    updatedAt = excluded.updatedAt
                """,
                arguments: [
                    segment.id.uuidString,
                    segment.transcriptID.uuidString,
                    segment.mediaItemID.uuidString,
                    max(0, segment.sortOrder),
                    validStart,
                    validEnd,
                    segment.text,
                    segment.createdAt,
                    segment.updatedAt
                ]
            )
            try db.execute(
                sql: "UPDATE transcripts SET updatedAt = ? WHERE id = ?",
                arguments: [segment.updatedAt, segment.transcriptID.uuidString]
            )
        }
    }

    func reorderAndPersistTranscriptSegments(
        transcriptID: UUID,
        orderedSegments: [TranscriptSegment]
    ) throws {
        let now = Date()
        try dbWriter.write { db in
            let stmt = try db.makeStatement(
                sql: "UPDATE transcript_segments SET sortOrder = ?, updatedAt = ? WHERE id = ? AND transcriptID = ?"
            )
            for (idx, seg) in orderedSegments.enumerated() {
                try stmt.execute(arguments: [idx, now, seg.id.uuidString, transcriptID.uuidString])
            }
            try db.execute(
                sql: "UPDATE transcripts SET updatedAt = ? WHERE id = ?",
                arguments: [now, transcriptID.uuidString]
            )
        }
    }

    func deleteTranscriptSegment(segmentID: UUID, mediaItemID: UUID) throws {
        try dbWriter.write { db in
            // Preserve linked study notes & flashcards while clearing dangling segment references.
            try db.execute(
                sql: "UPDATE study_notes SET transcriptSegmentID = NULL WHERE mediaItemID = ? AND transcriptSegmentID = ?",
                arguments: [mediaItemID.uuidString, segmentID.uuidString]
            )
            try db.execute(
                sql: "UPDATE flashcards SET transcriptSegmentID = NULL WHERE mediaItemID = ? AND transcriptSegmentID = ?",
                arguments: [mediaItemID.uuidString, segmentID.uuidString]
            )
            try db.execute(
                sql: "DELETE FROM transcript_segments WHERE id = ? AND mediaItemID = ?",
                arguments: [segmentID.uuidString, mediaItemID.uuidString]
            )
        }
    }

    func updateTranscriptSyncOffset(transcriptID: UUID, offsetSec: Double) throws {
        let safeOffset = offsetSec.isFinite ? offsetSec : 0
        try dbWriter.write { db in
            try db.execute(
                sql: "UPDATE transcripts SET syncOffsetSec = ?, updatedAt = ? WHERE id = ?",
                arguments: [safeOffset, Date(), transcriptID.uuidString]
            )
        }
    }

    func deleteTranscript(transcriptID: UUID, mediaItemID: UUID) throws {
        try dbWriter.write { db in
            try db.execute(
                sql: "UPDATE study_notes SET transcriptSegmentID = NULL WHERE mediaItemID = ? AND transcriptSegmentID IS NOT NULL",
                arguments: [mediaItemID.uuidString]
            )
            try db.execute(
                sql: "UPDATE flashcards SET transcriptSegmentID = NULL WHERE mediaItemID = ? AND transcriptSegmentID IS NOT NULL",
                arguments: [mediaItemID.uuidString]
            )
            try db.execute(
                sql: "DELETE FROM transcripts WHERE id = ? AND mediaItemID = ?",
                arguments: [transcriptID.uuidString, mediaItemID.uuidString]
            )
        }
    }

    /// Searches transcript segments using unicode61 FTS5 for word/prefix tokens AND punctuation-safe SQL `LIKE`
    /// fallback so clinical expressions with symbols (`eGFR < 60`, `K+ > 5.5`, `mL/min/1.73m²`) work reliably without raw FTS syntax errors.
    func searchTranscriptSegments(
        transcriptID: UUID,
        query: String,
        limit: Int = 500
    ) throws -> [TranscriptSearchMatch] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        return try dbWriter.read { db in
            let safeLimit = max(1, min(limit, 5000))
            let hasPunctuation = trimmed.unicodeScalars.contains { scalar in
                !CharacterSet.alphanumerics.contains(scalar) && !CharacterSet.whitespaces.contains(scalar)
            }

            var sql = "SELECT id, sortOrder, startSec, text FROM transcript_segments WHERE transcriptID = ?"
            var args: [DatabaseValueConvertible] = [transcriptID.uuidString]

            let likePattern = "%\(trimmed)%"
            if !hasPunctuation, let ftsQuery = Self.buildFTSPrefixQuery(trimmed) {
                sql += """
                 AND (
                    rowid IN (SELECT rowid FROM transcript_segments_fts WHERE transcript_segments_fts MATCH ?)
                    OR text LIKE ?
                 )
                """
                args.append(contentsOf: [ftsQuery, likePattern])
            } else {
                sql += " AND text LIKE ?"
                args.append(likePattern)
            }
            sql += " ORDER BY sortOrder ASC, rowid ASC LIMIT ?"
            args.append(safeLimit)

            let rows = try Row.fetchAll(db, sql: sql, arguments: StatementArguments(args))
            return rows.compactMap { row in
                guard let idStr: String = row["id"], let id = UUID(uuidString: idStr) else { return nil }
                let sortOrder: Int = row["sortOrder"] ?? 0
                let startSec: Double? = row["startSec"]
                let text: String = row["text"] ?? ""
                return TranscriptSearchMatch(
                    segmentID: id,
                    sortOrder: sortOrder,
                    startSec: startSec,
                    snippet: String(text.prefix(140))
                )
            }
        }
    }

    // MARK: - Private Row Decoders

    private static func decodeTranscriptDocument(_ row: Row) -> TranscriptDocument? {
        guard let idStr: String = row["id"], let id = UUID(uuidString: idStr),
              let mediaStr: String = row["mediaItemID"], let mediaID = UUID(uuidString: mediaStr),
              let title: String = row["title"],
              let formatStr: String = row["sourceFormat"],
              let format = TranscriptFormat(rawValue: formatStr) else {
            return nil
        }
        let diagJSON: String = row["importDiagnosticsJSON"] ?? "[]"
        let diagnostics = (diagJSON.data(using: .utf8).flatMap {
            try? JSONDecoder().decode([TranscriptImportDiagnostic].self, from: $0)
        }) ?? []
        return TranscriptDocument(
            id: id,
            mediaItemID: mediaID,
            title: title,
            sourceFormat: format,
            sourceFilename: row["sourceFilename"],
            sourceFilePath: row["sourceFilePath"],
            syncOffsetSec: row["syncOffsetSec"] ?? 0,
            isPrimary: row["isPrimary"] ?? true,
            importDiagnostics: diagnostics,
            createdAt: row["createdAt"] ?? Date(),
            updatedAt: row["updatedAt"] ?? Date()
        )
    }

    private static func decodeTranscriptSegment(_ row: Row) -> TranscriptSegment? {
        guard let idStr: String = row["id"], let id = UUID(uuidString: idStr),
              let transcriptStr: String = row["transcriptID"], let transcriptID = UUID(uuidString: transcriptStr),
              let mediaStr: String = row["mediaItemID"], let mediaID = UUID(uuidString: mediaStr),
              let text: String = row["text"] else {
            return nil
        }
        return TranscriptSegment(
            id: id,
            transcriptID: transcriptID,
            mediaItemID: mediaID,
            sortOrder: row["sortOrder"] ?? 0,
            startSec: row["startSec"],
            endSec: row["endSec"],
            text: text,
            createdAt: row["createdAt"] ?? Date(),
            updatedAt: row["updatedAt"] ?? Date()
        )
    }
}
