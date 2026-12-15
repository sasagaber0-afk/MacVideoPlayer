import CryptoKit
import Domain
import Foundation
import GRDB
import MediaServices
import Persistence
import XCTest

final class Phase7TranscriptTests: XCTestCase {
    private var corpusDir: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Spike/TestCorpus", isDirectory: true)
    }

    private func makeTempDir(_ prefix: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: - Parser Tests

    func testTranscriptParserTXTUntimedSRTVTTASSBOMArabicEnglishMalformedAndEncoding() throws {
        let txID = UUID()
        let mediaID = UUID()

        // 1. Plain UTF-8 TXT stays honestly untimed with zero fabricated timestamps
        let txtInput = "\u{FEFF}Glomerular filtration rate (eGFR < 60 mL/min/1.73m²)\r\n\r\nالمتلازمة الكلوية تتطلب تقييم الزلال في البول.\r\n"
        let txtResult = try TranscriptParser.parse(
            data: Data(txtInput.utf8),
            fileExtension: "txt",
            transcriptID: txID,
            mediaItemID: mediaID
        )
        XCTAssertEqual(txtResult.format, .txt)
        XCTAssertFalse(txtResult.hasTiming)
        XCTAssertEqual(txtResult.segments.count, 2)
        XCTAssertTrue(txtResult.segments.allSatisfy { $0.startSec == nil && $0.endSec == nil })
        XCTAssertTrue(txtResult.segments[0].text.contains("eGFR < 60"))
        XCTAssertTrue(txtResult.segments[1].text.contains("المتلازمة الكلوية"))

        // 2. SRT: BOM, CRLF, comma ms, inline tag stripping preserving '<'/'>', empty/reversed/overlapping/duplicate cues, >100h
        let srtInput = """
        \u{FEFF}1\r
        00:00:01,250 --> 00:00:04,500\r
        <i>المتلازمة الكلوية</i> مع eGFR < 60 و K+ > 5.5\r
        Stage 3b CKD (Albuminuria)\r
        \r
        2\r
        00:00:04,500 --> 00:00:06,000\r
           \r
        \r
        3\r
        00:00:03,000 --> 00:00:07,000\r
        Overlapping note &amp; diagnostic threshold\r
        \r
        4\r
        00:00:03,000 --> 00:00:05,000\r
        Duplicate start timestamp cue\r
        \r
        5\r
        00:00:12,000 --> 00:00:08,000\r
        Reversed timestamp preserves meaningful text safely\r
        \r
        6\r
        102:15:30,500 --> 102:15:35,000\r
        Long archive cue\r
        """
        let srtRes = try TranscriptParser.parse(
            data: Data(srtInput.utf8),
            fileExtension: "srt",
            transcriptID: txID,
            mediaItemID: mediaID
        )
        XCTAssertEqual(srtRes.format, .srt)
        XCTAssertEqual(srtRes.segments.count, 5, "Empty cue should be skipped with diagnostic; other 5 preserved")
        XCTAssertEqual(srtRes.segments[0].startSec ?? -1, 1.25, accuracy: 0.001)
        XCTAssertEqual(srtRes.segments[0].endSec ?? -1, 4.5, accuracy: 0.001)
        XCTAssertEqual(srtRes.segments[0].text, "المتلازمة الكلوية مع eGFR < 60 و K+ > 5.5\nStage 3b CKD (Albuminuria)")
        // Reversed cue preserves text and startSec without invalid endSec
        XCTAssertEqual(srtRes.segments[3].startSec ?? -1, 12.0, accuracy: 0.001)
        XCTAssertNil(srtRes.segments[3].endSec)
        XCTAssertTrue(srtRes.segments[3].text.contains("Reversed timestamp"))
        // Long duration > 100 hours
        XCTAssertEqual(srtRes.segments[4].startSec ?? -1, 102 * 3600 + 15 * 60 + 30.5, accuracy: 0.001)
        XCTAssertTrue(srtRes.diagnostics.contains { $0.message.contains("Reversed cue timestamps") })
        XCTAssertTrue(srtRes.diagnostics.contains { $0.message.contains("overlapping") })

        // 3. WebVTT: header, NOTE/STYLE, MM:SS.mmm & HH:MM:SS.mmm, cue settings, multiline, <c> tags stripped cleanly
        let vttInput = """
        WEBVTT - Nephrology Lecture

        STYLE
        ::cue { color: white; }

        NOTE Internal editorial comment ignored

        intro-cue
        00:10.500 --> 00:14.250 align:middle line:85%
        <v Dr. Ahmed>Acute kidney injury (<00:11.000>AKI)</v>

        01:02:03.750 --> 01:02:08.000
        <c.ar>ارتفاع الكرياتينين > 1.5x baseline</c>
        line two
        """
        let vttRes = try TranscriptParser.parse(
            data: Data(vttInput.utf8),
            fileExtension: "vtt",
            transcriptID: txID,
            mediaItemID: mediaID
        )
        XCTAssertEqual(vttRes.format, .vtt)
        XCTAssertEqual(vttRes.segments.count, 2)
        XCTAssertEqual(vttRes.segments[0].startSec ?? -1, 10.5, accuracy: 0.001)
        XCTAssertEqual(vttRes.segments[0].endSec ?? -1, 14.25, accuracy: 0.001)
        XCTAssertEqual(vttRes.segments[0].text, "Acute kidney injury (AKI)")
        XCTAssertEqual(vttRes.segments[1].startSec ?? -1, 3723.75, accuracy: 0.001)
        XCTAssertEqual(vttRes.segments[1].text, "ارتفاع الكرياتينين > 1.5x baseline\nline two")

        // 4. ASS/SSA parsing preserves text with override braces stripped and \N turned into newline
        let assInput = """
        [Script Info]
        Title: Demo

        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Dialogue: 0,0:00:05.50,0:00:09.25,Default,,0,0,0,,{\\b1}CKD Stage 4{\\b0}\\NeGFR 15–29 mL/min
        """
        let assRes = try TranscriptParser.parse(
            data: Data(assInput.utf8),
            fileExtension: "ass",
            transcriptID: txID,
            mediaItemID: mediaID
        )
        XCTAssertEqual(assRes.format, .ass)
        XCTAssertEqual(assRes.segments.count, 1)
        XCTAssertEqual(assRes.segments[0].startSec ?? -1, 5.5, accuracy: 0.001)
        XCTAssertEqual(assRes.segments[0].endSec ?? -1, 9.25, accuracy: 0.001)
        XCTAssertEqual(assRes.segments[0].text, "CKD Stage 4\neGFR 15–29 mL/min")

        // 5. Unsupported encoding & unsupported format errors
        XCTAssertThrowsError(
            try TranscriptParser.parse(
                data: Data([0xFF, 0xFE, 0x00, 0x41]),
                fileExtension: "srt",
                transcriptID: txID,
                mediaItemID: mediaID
            )
        ) { err in
            XCTAssertEqual(err as? TranscriptParseError, .unsupportedEncoding)
        }
        XCTAssertThrowsError(try TranscriptParser.detectFormat(for: URL(fileURLWithPath: "/tmp/doc.pdf"))) { err in
            XCTAssertEqual(err as? TranscriptParseError, .unsupportedFormat("pdf"))
        }
    }

    func testTranscriptTimelineIndexBoundariesOverlapsGapsAndSyncOffset() {
        let txID = UUID()
        let mediaID = UUID()
        let s1 = TranscriptSegment(transcriptID: txID, mediaItemID: mediaID, sortOrder: 0, startSec: 2, endSec: 5, text: "First")
        let s2 = TranscriptSegment(transcriptID: txID, mediaItemID: mediaID, sortOrder: 1, startSec: 4, endSec: 7, text: "Overlap Later Start")
        let s3 = TranscriptSegment(transcriptID: txID, mediaItemID: mediaID, sortOrder: 2, startSec: 10, endSec: 12, text: "After Gap")
        let s4 = TranscriptSegment(transcriptID: txID, mediaItemID: mediaID, sortOrder: 3, startSec: 15, endSec: nil, text: "Open-ended Manual")
        let s5Untimed = TranscriptSegment(transcriptID: txID, mediaItemID: mediaID, sortOrder: 4, startSec: nil, endSec: nil, text: "Untimed")

        let index = TranscriptTimelineIndex(segments: [s1, s2, s3, s4, s5Untimed])

        // Before first cue & in explicit gap -> nil (do not highlight unrelated segment)
        XCTAssertNil(index.activeSegmentID(at: 1.0, offset: 0))
        XCTAssertNil(index.activeSegmentID(at: 8.5, offset: 0))

        // Segment 1 active cleanly; overlap [4, 5) picks latest-starting (s2) deterministically
        XCTAssertEqual(index.activeSegmentID(at: 2.5, offset: 0), s1.id)
        XCTAssertEqual(index.activeSegmentID(at: 4.5, offset: 0), s2.id)
        XCTAssertEqual(index.activeSegmentID(at: 10.0, offset: 0), s3.id)
        XCTAssertEqual(index.activeSegmentID(at: 18.0, offset: 0, mediaDuration: 30), s4.id)

        // Positive sync offset (+2.0s): source [2,5) shifts to effective [4,7)
        XCTAssertEqual(s1.effectiveStart(offset: 2.0), 4.0)
        XCTAssertEqual(s1.effectiveEnd(offset: 2.0), 7.0)
        XCTAssertNil(index.activeSegmentID(at: 3.0, offset: 2.0))
        XCTAssertEqual(index.activeSegmentID(at: 4.5, offset: 2.0), s1.id)

        // Negative sync offset (-3.0s): source [2,5) shifts to effective [-1, 2); repeat clamps safely to [0, 2]
        let clampedRepeat = s1.effectiveRepeatInterval(offset: -3.0, mediaDuration: 30.0)
        XCTAssertEqual(clampedRepeat?.start ?? -1, 0.0, accuracy: 0.001)
        XCTAssertEqual(clampedRepeat?.end ?? -1, 2.0, accuracy: 0.001)
        XCTAssertNil(s5Untimed.effectiveRepeatInterval(offset: 0, mediaDuration: 30.0))
        XCTAssertNil(s4.effectiveRepeatInterval(offset: 0, mediaDuration: 30.0))
        XCTAssertNil(s3.effectiveRepeatInterval(offset: -15.0, mediaDuration: 30.0))
    }

    // MARK: - v6 -> v7 Migration & Persistence Safety

    func testV7MigrationFromV6PreservesAllPhase1To6DataAndFailedMigrationRecovery() throws {
        let dir = try makeTempDir("mvp-p7-migration")
        defer { try? FileManager.default.removeItem(at: dir) }

        let dbURL = dir.appendingPathComponent("upgrade_v6_to_v7.sqlite")
        let mediaID = UUID()
        let v6NoteID = UUID()
        let v6CardID = UUID()

        do {
            let dbV6 = try AppDatabase.openOnDisk(at: dbURL, migrateUpTo: "v6_phase6_study_foundation", createPreMigrationBackup: false)
            XCTAssertEqual(try dbV6.schemaVersionCount(), 6)

            var prefs = PlayerPreferences()
            prefs.preferredPlaybackSpeed = 1.35
            try dbV6.savePreferences(prefs)
            try dbV6.saveTrackPreference(MediaTrackPreference(mediaKey: "file:///tmp/Nephro.mp4", subtitleDelay: 0.25))
            try dbV6.saveVideoSubtitleStyle(mediaKey: "file:///tmp/Nephro.mp4", presetID: "builtin.arabic_lecture", style: SubtitleStyle(), secondaryVerticalPos: 12)
            try dbV6.saveVideoStudioPreference(mediaKey: "file:///tmp/Nephro.mp4", presetID: "builtin.video.lecture", state: VideoStudioState())
            try dbV6.saveAudioStudioPreference(mediaKey: "file:///tmp/Nephro.mp4", presetID: "builtin.audio.speech", state: AudioProcessingState())

            try dbV6.dbWriter.write { db in
                try db.execute(
                    sql: "INSERT INTO media_items (id, title, fileSizeBytes, isLibraryMember, isFavorite, createdAt, updatedAt) VALUES (?, ?, ?, 0, 1, ?, ?)",
                    arguments: [mediaID.uuidString, "Nephro.mp4", 123456, Date(), Date()]
                )
            }
            try dbV6.saveNote(StudyNote(id: v6NoteID, mediaItemID: mediaID, timestampSec: 42, title: "v6 Note", bodyMarkdown: "Preserved across v7 migration"))
            try dbV6.saveBookmark(MediaBookmark(mediaItemID: mediaID, timestampSec: 15, title: "v6 Mark"))
            try dbV6.saveFlashcard(Flashcard(id: v6CardID, mediaItemID: mediaID, timestampSec: 44, frontText: "Q", backText: "A"))
            try dbV6.saveABLoopPreset(ABLoopPresetRecord(mediaItemID: mediaID, label: "Loop", startSec: 10, endSec: 20))
            try dbV6.saveResumePosition(ResumePositionRecord(mediaItemID: mediaID, positionSec: 75, durationSec: 500, isCompleted: false))
            try dbV6.close()
        }

        // Upgrade v6 -> v7 on disk (must automatically write a pre-migration recovery backup)
        let dbV7 = try AppDatabase.openOnDisk(at: dbURL, createPreMigrationBackup: true)
        XCTAssertGreaterThanOrEqual(try dbV7.schemaVersionCount(), 7)
        XCTAssertTrue(try dbV7.verifyIntegrity())

        let backupsDir = dir.appendingPathComponent("Backups", isDirectory: true)
        let preMigrationBackups = try FileManager.default.contentsOfDirectory(atPath: backupsDir.path)
        XCTAssertFalse(preMigrationBackups.isEmpty, "Upgrading v6->v7 must create pre-migration recovery backup")

        XCTAssertEqual(try dbV7.loadPreferences().preferredPlaybackSpeed, 1.35, accuracy: 0.001)
        XCTAssertEqual(try dbV7.fetchTrackPreference(mediaKey: "file:///tmp/Nephro.mp4")?.subtitleDelay ?? 0, 0.25, accuracy: 0.001)
        XCTAssertEqual(try dbV7.fetchVideoSubtitleStyle(mediaKey: "file:///tmp/Nephro.mp4")?.secondaryVerticalPos, 12)
        XCTAssertEqual(try dbV7.fetchNotes(mediaItemID: mediaID).first?.id, v6NoteID)
        XCTAssertEqual(try dbV7.fetchBookmarks(mediaItemID: mediaID).count, 1)
        XCTAssertEqual(try dbV7.fetchFlashcards(mediaItemID: mediaID).first?.id, v6CardID)
        XCTAssertEqual(try dbV7.fetchABLoopPresets(mediaItemID: mediaID).count, 1)
        XCTAssertEqual(try dbV7.fetchResumePosition(mediaItemID: mediaID)?.positionSec ?? 0, 75, accuracy: 0.01)

        // Verify v6 .mvpbak restore onto v7 app safely migrates and passes integrity
        let v6BackupBundle = dir.appendingPathComponent("legacy_v6.mvpbak", isDirectory: true)
        try FileManager.default.createDirectory(at: v6BackupBundle, withIntermediateDirectories: true)
        let preBackupFile = backupsDir.appendingPathComponent(preMigrationBackups[0])
        let destSQLite = v6BackupBundle.appendingPathComponent("database.sqlite")
        try FileManager.default.copyItem(at: preBackupFile, to: destSQLite)
        let q = try DatabaseQueue(path: destSQLite.path)
        try q.writeWithoutTransaction { try $0.execute(sql: "PRAGMA journal_mode = DELETE") }
        try q.close()
        let sha = SHA256.hash(data: try Data(contentsOf: destSQLite)).map { String(format: "%02x", $0) }.joined()
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        let mData = try enc.encode(DatabaseBackupManifest(schemaMigrationCount: 6, appVersion: "0.6.1", sqliteSHA256: sha))
        try mData.write(to: v6BackupBundle.appendingPathComponent("manifest.json"))

        try dbV7.close()
        _ = try DatabaseBackupService.restoreBackup(from: v6BackupBundle, to: dbURL)
        let reopenedAfterV6Restore = try AppDatabase.openOnDisk(at: dbURL, createPreMigrationBackup: false)
        XCTAssertTrue(try reopenedAfterV6Restore.verifyIntegrity())
        XCTAssertEqual(try reopenedAfterV6Restore.fetchNotes(mediaItemID: mediaID).count, 1)
        try reopenedAfterV6Restore.close()

        // Failed future migration rollback keeps prior schema intact
        let badURL = dir.appendingPathComponent("failed_v7_migration.sqlite")
        let seeded = try AppDatabase.openOnDisk(at: badURL, migrateUpTo: "v6_phase6_study_foundation", createPreMigrationBackup: false)
        try seeded.close()
        let pool = try DatabasePool(path: badURL.path)
        XCTAssertThrowsError(
            try AppDatabase(pool, testMigrationInjection: { migrator in
                migrator.registerMigration("v8_forced_failure") { _ in
                    throw PersistenceError.invalidData("Simulated schema error")
                }
            })
        )
        try? pool.close()
        let healthy = try AppDatabase.openOnDisk(at: badURL, createPreMigrationBackup: false)
        XCTAssertTrue(try healthy.verifyIntegrity())
        try healthy.close()
    }

    func testTranscriptPersistenceCRUDFTS5ReplaceDeleteBackupRestoreAndMediaIsolation() async throws {
        let dir = try makeTempDir("mvp-p7-crud")
        defer { try? FileManager.default.removeItem(at: dir) }

        let vidA = dir.appendingPathComponent("VidA.mp4")
        let vidB = dir.appendingPathComponent("VidB.mp4")
        try FileManager.default.copyItem(at: corpusDir.appendingPathComponent("sample_h264_aac.mp4"), to: vidA)
        try FileManager.default.copyItem(at: corpusDir.appendingPathComponent("sample_4k_60fps.mp4"), to: vidB)

        let dbURL = dir.appendingPathComponent("transcripts.sqlite")
        let db = try AppDatabase.openOnDisk(at: dbURL)
        let itemA = try db.createMediaItem(url: vidA, title: "Lecture A", sample: try await MediaFingerprintService.sample(url: vidA))
        let itemB = try db.createMediaItem(url: vidB, title: "Lecture B", sample: try await MediaFingerprintService.sample(url: vidB))

        let txID = UUID()
        let seg1 = TranscriptSegment(transcriptID: txID, mediaItemID: itemA.id, sortOrder: 0, startSec: 1.0, endSec: 4.0, text: "Chronic kidney disease eGFR < 60 mL/min")
        let seg2 = TranscriptSegment(transcriptID: txID, mediaItemID: itemA.id, sortOrder: 1, startSec: 5.0, endSec: 9.0, text: "المتلازمة الكلوية تشخص بزلال > 3.5 جم")
        let doc = TranscriptDocument(id: txID, mediaItemID: itemA.id, title: "Lecture A Transcript", sourceFormat: .srt, syncOffsetSec: -0.5)
        try db.saveImportedTranscript(document: doc, segments: [seg1, seg2], replaceExisting: true)

        // FTS5 English, Arabic, AND punctuation fallback ('< 60') searches
        XCTAssertEqual(try db.searchTranscriptSegments(transcriptID: txID, query: "kidney").first?.segmentID, seg1.id)
        XCTAssertEqual(try db.searchTranscriptSegments(transcriptID: txID, query: "الكلوية").first?.segmentID, seg2.id)
        XCTAssertEqual(try db.searchTranscriptSegments(transcriptID: txID, query: "eGFR < 60").first?.segmentID, seg1.id)

        // Media B has complete isolation
        XCTAssertNil(try db.fetchPrimaryTranscript(mediaItemID: itemB.id))

        // Link a note and flashcard to seg1 & seg2
        let note = StudyNote(mediaItemID: itemA.id, timestampSec: 1.0, title: "Linked", bodyMarkdown: "Detail", transcriptSegmentID: seg1.id)
        let card = Flashcard(mediaItemID: itemA.id, transcriptSegmentID: seg2.id, timestampSec: 5.0, frontText: "Front", backText: "Back")
        try db.saveNote(note)
        try db.saveFlashcard(card)

        // Update seg1 keeps same UUID and updates FTS5 index via AU trigger
        var editedSeg1 = seg1
        editedSeg1.text = "Updated Glomerulonephritis eGFR < 45"
        try db.upsertTranscriptSegment(editedSeg1)
        XCTAssertTrue(try db.searchTranscriptSegments(transcriptID: txID, query: "kidney").isEmpty)
        XCTAssertEqual(try db.searchTranscriptSegments(transcriptID: txID, query: "Glomerulonephritis").first?.segmentID, seg1.id)

        // Offset update persists cleanly
        try db.updateTranscriptSyncOffset(transcriptID: txID, offsetSec: 1.25)
        XCTAssertEqual(try db.fetchPrimaryTranscript(mediaItemID: itemA.id)?.document.syncOffsetSec ?? 0, 1.25, accuracy: 0.001)

        // .mvpbak backup & restore retains transcripts + FTS + study records
        let backupURL = dir.appendingPathComponent("with_transcript.mvpbak", isDirectory: true)
        _ = try DatabaseBackupService.createBackup(from: db, destinationBundleURL: backupURL, appVersion: "0.7.0")
        try db.close()
        _ = try DatabaseBackupService.restoreBackup(from: backupURL, to: dbURL)

        let restored = try AppDatabase.openOnDisk(at: dbURL, createPreMigrationBackup: false)
        XCTAssertTrue(try restored.verifyIntegrity())
        let loaded = try restored.fetchPrimaryTranscript(mediaItemID: itemA.id)
        XCTAssertEqual(loaded?.segments.count, 2)
        XCTAssertEqual(loaded?.document.syncOffsetSec ?? 0, 1.25, accuracy: 0.001)
        XCTAssertEqual(try restored.searchTranscriptSegments(transcriptID: txID, query: "Glomerulonephritis").count, 1)

        // Deleting a segment or entire transcript MUST preserve user notes & flashcards and clear transcriptSegmentID safely
        try restored.deleteTranscriptSegment(segmentID: seg1.id, mediaItemID: itemA.id)
        let preservedNotes = try restored.fetchNotes(mediaItemID: itemA.id)
        XCTAssertEqual(preservedNotes.count, 1)
        XCTAssertNil(preservedNotes[0].transcriptSegmentID)

        try restored.deleteTranscript(transcriptID: txID, mediaItemID: itemA.id)
        XCTAssertNil(try restored.fetchPrimaryTranscript(mediaItemID: itemA.id))
        let preservedCards = try restored.fetchFlashcards(mediaItemID: itemA.id)
        XCTAssertEqual(preservedCards.count, 1)
        XCTAssertNil(preservedCards[0].transcriptSegmentID)
        XCTAssertEqual(preservedCards[0].timestampSec, 5.0, accuracy: 0.001)
        try restored.close()
    }

    // MARK: - 10,000-Segment Stress Performance Test

    func testTenThousandSegmentTranscriptImportIndexAndSearchPerformance() throws {
        let dir = try makeTempDir("mvp-p7-10k")
        defer { try? FileManager.default.removeItem(at: dir) }

        var srtBuilder = ""
        srtBuilder.reserveCapacity(1_100_000)
        for i in 0..<10_000 {
            let start = i * 2
            let end = start + 1
            let sh = start / 3600, sm = (start % 3600) / 60, ss = start % 60
            let eh = end / 3600, em = (end % 3600) / 60, es = end % 60
            if i % 5 == 0 {
                srtBuilder += "\(i + 1)\n\(String(format: "%02d:%02d:%02d,000 --> %02d:%02d:%02d,800", sh, sm, ss, eh, em, es))\nتشخيص القصور الكلوي المزمن segment \(i) eGFR < 60\n\n"
            } else {
                srtBuilder += "\(i + 1)\n\(String(format: "%02d:%02d:%02d,000 --> %02d:%02d:%02d,800", sh, sm, ss, eh, em, es))\nNephrology clinical concept cue number \(i) serum potassium discussion\n\n"
            }
        }

        let txID = UUID()
        let mediaID = UUID()
        let dbURL = dir.appendingPathComponent("stress10k.sqlite")
        let db = try AppDatabase.openOnDisk(at: dbURL)
        try db.dbWriter.write { d in
            try d.execute(
                sql: "INSERT INTO media_items (id, title, isLibraryMember, isFavorite, createdAt, updatedAt) VALUES (?, ?, 0, 0, ?, ?)",
                arguments: [mediaID.uuidString, "10k Stress Lecture", Date(), Date()]
            )
        }

        let t0 = DispatchTime.now().uptimeNanoseconds
        let parsed = try TranscriptParser.parse(
            data: Data(srtBuilder.utf8),
            fileExtension: "srt",
            transcriptID: txID,
            mediaItemID: mediaID
        )
        let parseMs = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000.0
        XCTAssertEqual(parsed.segments.count, 10_000)

        let doc = TranscriptDocument(id: txID, mediaItemID: mediaID, title: "10k Lecture", sourceFormat: .srt)
        let t1 = DispatchTime.now().uptimeNanoseconds
        try db.saveImportedTranscript(document: doc, segments: parsed.segments, replaceExisting: true)
        let importMs = Double(DispatchTime.now().uptimeNanoseconds - t1) / 1_000_000.0

        let loaded = try db.fetchPrimaryTranscript(mediaItemID: mediaID)
        XCTAssertEqual(loaded?.segments.count, 10_000)

        let index = TranscriptTimelineIndex(segments: loaded?.segments ?? [])
        let t2 = DispatchTime.now().uptimeNanoseconds
        for step in 0..<1_000 {
            let probeTime = Double(step * 18) + 0.4
            XCTAssertNotNil(index.activeSegmentID(at: probeTime, offset: 0))
        }
        let lookup1kMs = Double(DispatchTime.now().uptimeNanoseconds - t2) / 1_000_000.0

        let t3 = DispatchTime.now().uptimeNanoseconds
        let ftsMatches = try db.searchTranscriptSegments(transcriptID: txID, query: "الكلوي")
        let arabicSearchMs = Double(DispatchTime.now().uptimeNanoseconds - t3) / 1_000_000.0
        XCTAssertGreaterThanOrEqual(ftsMatches.count, 100)

        let t4 = DispatchTime.now().uptimeNanoseconds
        let punctMatches = try db.searchTranscriptSegments(transcriptID: txID, query: "eGFR < 60")
        let punctSearchMs = Double(DispatchTime.now().uptimeNanoseconds - t4) / 1_000_000.0
        XCTAssertEqual(punctMatches.count, 500) // capped by default limit 500

        let dbSizeMB = Double((try FileManager.default.attributesOfItem(atPath: dbURL.path)[.size] as? NSNumber)?.int64Value ?? 0) / (1024.0 * 1024.0)
        XCTAssertTrue(try db.verifyIntegrity())
        try db.close()

        let report = String(
            format: "Transcript10kStress: parseMs=%.2f importMs=%.2f lookup1000Ms=%.3f arabicFTSMs=%.2f punctLikeMs=%.2f dbSizeMB=%.2f\n",
            parseMs, importMs, lookup1kMs, arabicSearchMs, punctSearchMs, dbSizeMB
        )
        try? FileManager.default.createDirectory(atPath: "/tmp/phase7-evidence", withIntermediateDirectories: true)
        try? Data(report.utf8).write(to: URL(fileURLWithPath: "/tmp/phase7-evidence/transcript-10k-stress.txt"))
        XCTAssertLessThan(importMs, 5000.0)
        XCTAssertLessThan(lookup1kMs, 50.0)
        XCTAssertLessThan(arabicSearchMs, 500.0)
    }
}
