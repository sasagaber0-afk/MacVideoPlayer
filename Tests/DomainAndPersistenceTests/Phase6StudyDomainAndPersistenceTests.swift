import CryptoKit
import Domain
import Foundation
import GRDB
import MediaServices
import Persistence
import XCTest

final class Phase6StudyDomainAndPersistenceTests: XCTestCase {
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

    private func sha256File(_ url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Domain Tests

    func testTimestampValidationABLoopAndWatchedIntervalSemantics() {
        XCTAssertEqual(StudyTimestampValidator.sanitize(-12.5), 0)
        XCTAssertEqual(StudyTimestampValidator.sanitize(.nan), 0)
        XCTAssertEqual(StudyTimestampValidator.sanitize(.infinity), 0)
        XCTAssertEqual(StudyTimestampValidator.sanitize(120, duration: 90), 90)
        XCTAssertEqual(StudyTimestampValidator.sanitize(45, duration: 0), 45) // preserves valid timestamps when duration unknown

        let validLoop = ABLoopPresetRecord(mediaItemID: UUID(), label: "Intro", startSec: 10, endSec: 25)
        XCTAssertTrue(validLoop.isValid(duration: 60))
        XCTAssertFalse(validLoop.isValid(duration: 15))
        let invalidLoop = ABLoopPresetRecord(mediaItemID: UUID(), label: "Bad", startSec: 30, endSec: 20)
        XCTAssertFalse(invalidLoop.isValid(duration: 60))

        // Watched interval tracking: skip, pause, replay overlap, variable speed
        let mediaID = UUID()
        var tracker = WatchedSegmentTracker(mediaItemID: mediaID)
        _ = tracker.recordStateSample(mediaItemID: mediaID, status: .playing, currentTime: 0, playbackRate: 1.0)
        _ = tracker.recordStateSample(mediaItemID: mediaID, status: .playing, currentTime: 1.5, playbackRate: 1.0)
        _ = tracker.recordStateSample(mediaItemID: mediaID, status: .playing, currentTime: 3.0, playbackRate: 2.0)
        // Paused time does not advance interval
        _ = tracker.recordStateSample(mediaItemID: mediaID, status: .paused, currentTime: 3.0, playbackRate: 2.0)
        // Forward seek from 3s to 40s MUST NOT count 3..40
        _ = tracker.recordStateSample(mediaItemID: mediaID, status: .playing, currentTime: 40.0, playbackRate: 1.0)
        _ = tracker.recordStateSample(mediaItemID: mediaID, status: .playing, currentTime: 42.0, playbackRate: 1.0)
        // Replaying 1.0..2.5 overlaps existing 0..3.0 -> must NOT double-count!
        _ = tracker.recordStateSample(mediaItemID: mediaID, status: .playing, currentTime: 1.0, playbackRate: 1.0)
        _ = tracker.recordStateSample(mediaItemID: mediaID, status: .playing, currentTime: 2.5, playbackRate: 1.0)
        tracker.closeOpenSegmentIfNeeded()

        // Unique watched duration should be 3.0 + 2.0 = 5.0 seconds
        XCTAssertEqual(tracker.uniqueWatchedSeconds, 5.0, accuracy: 0.05)
        XCTAssertEqual(tracker.watchedFraction(duration: 100.0), 0.05, accuracy: 0.005)
    }

    func testBlindReviewConcealmentStateMachineAndCSVFormulaSafety() throws {
        let mediaID = UUID()
        let entry1 = BlindReviewEntry(
            id: "q1",
            mediaItemID: mediaID,
            targetKind: .flashcard,
            targetID: UUID(),
            timestampSec: 12,
            promptText: "First-line membranous nephropathy test?",
            answerText: "Anti-PLA2R antibodies",
            explanationText: "Primary MN marker",
            status: .unresolved
        )
        let entry2 = BlindReviewEntry(
            id: "q2",
            mediaItemID: mediaID,
            targetKind: .question,
            targetID: UUID(),
            timestampSec: 40,
            promptText: "CKD A2 albuminuria threshold?",
            answerText: "30-300 mg/g",
            status: .unresolved
        )

        var controller = BlindReviewControllerState(entries: [entry1, entry2])
        XCTAssertFalse(controller.isAnswerRevealed)
        XCTAssertNil(controller.visibleHiddenText)
        XCTAssertNil(controller.visibleExplanationText)
        XCTAssertEqual(controller.visibleFrontText, entry1.promptText)

        controller.reveal()
        XCTAssertTrue(controller.isAnswerRevealed)
        XCTAssertEqual(controller.visibleHiddenText, "Anti-PLA2R antibodies")
        XCTAssertEqual(controller.visibleExplanationText, "Primary MN marker")

        // Moving to next card resets reveal state cleanly!
        controller.next()
        XCTAssertFalse(controller.isAnswerRevealed)
        XCTAssertNil(controller.visibleHiddenText)
        XCTAssertEqual(controller.visibleFrontText, entry2.promptText)

        // Reverse conceal mode also starts hidden
        controller.setConcealMode(.concealPrompt)
        XCTAssertFalse(controller.isAnswerRevealed)
        XCTAssertNil(controller.visibleHiddenText)
        XCTAssertEqual(controller.visibleFrontText, "30-300 mg/g")

        // Study Timer monotonic timing
        var timer = StudySessionTimer()
        timer.start(nowUptimeNs: 1_000_000_000)
        timer.pause(nowUptimeNs: 6_500_000_000)
        XCTAssertEqual(timer.currentElapsed(nowUptimeNs: 100_000_000_000), 5.5, accuracy: 0.01)

        // Export formats including Arabic, English, quotes, newlines, and CSV formula injection guard
        let arNote = StudyNote(
            mediaItemID: mediaID,
            timestampSec: 25,
            title: "=CMD|'/C calc'!A0",
            bodyMarkdown: "تشخيص المتلازمة الكلوية: eGFR < 60, \"Stage 3b\"\nLine 2",
            category: "Clinical",
            tags: ["nephrology", "rtl"]
        )
        let bm = MediaBookmark(mediaItemID: mediaID, timestampSec: 15, title: "+Hyperkalemia @6.5", details: "-Urgent ECG")

        let csvData = try StudyExportFormatter.format(.csv, mediaTitle: "Lecture 1", mediaID: mediaID, notes: [arNote], bookmarks: [bm])
        let csvStr = String(decoding: csvData, as: UTF8.self)
        XCTAssertTrue(csvStr.contains("\"'=CMD"))
        XCTAssertTrue(csvStr.contains("\"'+Hyperkalemia"))
        XCTAssertTrue(csvStr.contains("\"'-Urgent ECG\""))
        XCTAssertTrue(csvStr.contains("تشخيص المتلازمة الكلوية"))
        XCTAssertFalse(csvStr.contains("/Users/"))

        let mdData = try StudyExportFormatter.format(.markdown, mediaTitle: "Lecture 1", mediaID: mediaID, notes: [arNote], bookmarks: [bm])
        let mdStr = String(decoding: mdData, as: UTF8.self)
        XCTAssertTrue(mdStr.contains("تشخيص المتلازمة الكلوية"))
        XCTAssertTrue(mdStr.contains("[00:15] +Hyperkalemia @6.5"))

        let jsonData = try StudyExportFormatter.format(.json, mediaTitle: "Lecture 1", mediaID: mediaID, notes: [arNote], bookmarks: [bm])
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decodedBundle = try decoder.decode(StudyExportFormatter.ExportBundlePayload.self, from: jsonData)
        XCTAssertEqual(decodedBundle.notes.count, 1)
        XCTAssertEqual(decodedBundle.bookmarks.count, 1)
    }

    // MARK: - Media Identity, Relinking, Ambiguity & Data Safety Scenarios A-G

    func testMigrationFromV5CreatesPreMigrationBackupPreservesAllDataAndRecoversOnFailure() throws {
        let dir = try makeTempDir("mvp-p6-mig")
        defer { try? FileManager.default.removeItem(at: dir) }
        let dbURL = dir.appendingPathComponent("macvideoplayer.sqlite")

        // Create genuine v5 database with Phase 2/3/4/5 records
        let legacyKey = "file:///tmp/lecture_nephrology.mp4"
        do {
            let v5 = try AppDatabase.openOnDisk(at: dbURL, migrateUpTo: "v5_phase5_audio_video_studio", createPreMigrationBackup: false)
            XCTAssertEqual(try v5.schemaVersionCount(), 5)
            try v5.savePreferences(PlayerPreferences(preferredPlaybackSpeed: 1.5, appearance: .light))
            try v5.upsertRecentSession(RecentMediaSessionRecord(urlString: legacyKey, title: "Nephrology Lecture", lastPositionSeconds: 412.5, durationSeconds: 5220))
            try v5.saveTrackPreference(MediaTrackPreference(mediaKey: legacyKey, fileSize: 123_456, audioDelay: 0.25, subtitleDelay: -0.15))
            try v5.saveVideoSubtitleStyle(mediaKey: legacyKey, presetID: "builtin.arabic_lecture", style: SubtitleStyle(fontSize: 54), secondaryVerticalPos: 12)
            try v5.saveVideoStudioPreference(mediaKey: legacyKey, presetID: "builtin.video.lecture", state: VideoStudioState(adjustments: VideoAdjustmentState(contrast: 22)))
            try v5.saveAudioStudioPreference(mediaKey: legacyKey, presetID: "builtin.audio.lecture", state: AudioPreset.builtInPresets[2].state)
        }

        // First verify failed migration on an isolated copy leaves its v5 data intact and creates pre-migration backup
        let dbFailCopyURL = dir.appendingPathComponent("macvideoplayer_fail_copy.sqlite")
        try FileManager.default.copyItem(at: dbURL, to: dbFailCopyURL)
        let poolFail = try DatabasePool(path: dbFailCopyURL.path)
        let failBackupURL = dir.appendingPathComponent("Backups/pre-fail.sqlite")
        do {
            _ = try AppDatabase(poolFail, preMigrationBackupURL: failBackupURL) { migrator in
                migrator.registerMigration("v99_intentional_failure") { _ in
                    throw PersistenceError.invalidData("Simulated migration crash")
                }
            }
            XCTFail("Expected migration failure")
        } catch {
            XCTAssertTrue(FileManager.default.fileExists(atPath: failBackupURL.path))
        }
        try? poolFail.close()

        // Now perform real v5 -> v6 upgrade via openOnDisk
        let v6 = try AppDatabase.openOnDisk(at: dbURL, createPreMigrationBackup: true)
        XCTAssertEqual(try v6.schemaVersionCount(), 6)
        XCTAssertTrue(try v6.verifyIntegrity())

        // Verify automatic pre-migration backup exists
        let backupsDir = dir.appendingPathComponent("Backups", isDirectory: true)
        let backupFiles = try FileManager.default.contentsOfDirectory(atPath: backupsDir.path)
        XCTAssertTrue(backupFiles.contains { $0.hasPrefix("pre-migration-") })

        // Verify Phase 2–5 preferences + legacy resume survived into v6
        XCTAssertEqual(try v6.loadPreferences().preferredPlaybackSpeed, 1.5)
        XCTAssertEqual(try v6.fetchTrackPreference(mediaKey: legacyKey)?.audioDelay ?? 0, 0.25, accuracy: 0.001)
        XCTAssertEqual(try v6.fetchVideoSubtitleStyle(mediaKey: legacyKey)?.style.fontSize, 54)
        XCTAssertEqual(try v6.fetchVideoStudioPreference(mediaKey: legacyKey)?.state.adjustments.contrast ?? 0, 22, accuracy: 0.1)
        XCTAssertNotNil(try v6.fetchAudioStudioPreference(mediaKey: legacyKey))

        let (items, locs) = try v6.fetchAllMediaItemsAndLocations()
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(locs.first?.urlString, legacyKey)
        let resumed = try v6.fetchResumePosition(mediaItemID: items[0].id)
        XCTAssertEqual(resumed?.positionSec ?? 0, 412.5, accuracy: 0.1)
    }

    func testMediaIdentityRelinkingAmbiguityIsolationAndOriginalFileSafety() async throws {
        let dir = try makeTempDir("mvp-p6-identity")
        defer { try? FileManager.default.removeItem(at: dir) }

        let srcMP4 = corpusDir.appendingPathComponent("sample_h264_aac.mp4")
        let otherMP4 = corpusDir.appendingPathComponent("sample_4k_60fps.mp4")
        let videoA = dir.appendingPathComponent("Lecture_A.mp4")
        let renamedA = dir.appendingPathComponent("Renamed_Subdir/Lecture_A_Moved.mp4")
        let copyA = dir.appendingPathComponent("Duplicate_Copy.mp4")
        try FileManager.default.createDirectory(at: renamedA.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: srcMP4, to: videoA)
        let originalSHA = try sha256File(videoA)

        let dbURL = dir.appendingPathComponent("study.sqlite")
        let db = try AppDatabase.openOnDisk(at: dbURL)

        let sampleA = try await MediaFingerprintService.sample(url: videoA)
        let itemA = try db.createMediaItem(url: videoA, title: "Lecture A", sample: sampleA)
        try db.saveTrackPreference(MediaTrackPreference(mediaKey: videoA.standardizedFileURL.absoluteString, subtitleDelay: 0.35))
        try db.saveBookmark(MediaBookmark(mediaItemID: itemA.id, timestampSec: 18, title: "Podocytes", colorToken: .amber))
        try db.saveNote(StudyNote(mediaItemID: itemA.id, timestampSec: 42, title: "عربي Mixed Note", bodyMarkdown: "CKD (Stage 3b) eGFR < 45", tags: ["nephro"]))
        let chapA = MediaChapter(mediaItemID: itemA.id, title: "Intro Chapter", startSec: 0)
        try db.saveUserChapter(chapA)
        let qA = QuestionMarker(mediaItemID: itemA.id, timestampSec: 55, promptText: "UACR normal?", answerText: "< 30 mg/g")
        try db.saveQuestionMarker(qA)
        let cardA = Flashcard(mediaItemID: itemA.id, timestampSec: 65, frontText: "Nephrotic threshold", backText: "> 3.5 g/day")
        try db.saveFlashcard(cardA)
        let qItem = try db.enqueueForReview(ReviewQueueItem(mediaItemID: itemA.id, targetKind: .flashcard, targetID: cardA.id))
        // Duplicate enqueue must NOT create duplicate queue rows
        _ = try db.enqueueForReview(ReviewQueueItem(mediaItemID: itemA.id, targetKind: .flashcard, targetID: cardA.id))
        XCTAssertEqual(try db.fetchReviewQueue(mediaItemID: itemA.id).count, 1)

        // Scenario C: Move & rename Video A -> automatic identity match + relink preserves UUID & legacy prefs
        try FileManager.default.moveItem(at: videoA, to: renamedA)
        let movedSample = try await MediaFingerprintService.sample(url: renamedA)
        let outcomeMove = try db.resolveIncomingMedia(url: renamedA, sample: movedSample)
        guard case let .exactMatch(matchedID, needsUpdate) = outcomeMove else {
            return XCTFail("Expected exactMatch after move/rename, got \(outcomeMove)")
        }
        XCTAssertEqual(matchedID, itemA.id)
        if needsUpdate {
            _ = try db.relinkMediaItem(mediaItemID: matchedID, to: renamedA, sample: movedSample)
        }
        XCTAssertEqual(try db.fetchNotes(mediaItemID: itemA.id).count, 1)
        XCTAssertEqual(try db.fetchTrackPreference(mediaKey: renamedA.standardizedFileURL.absoluteString)?.subtitleDelay ?? 0, 0.35, accuracy: 0.001)

        // Scenario D: Different file placed at original path -> replacedAtPath (NEVER silently attaches Item A's study data!)
        try FileManager.default.copyItem(at: otherMP4, to: videoA)
        // Also test at moved path with replaced bytes
        let tempBackup = dir.appendingPathComponent("temp_orig.mp4")
        try FileManager.default.moveItem(at: renamedA, to: tempBackup)
        try FileManager.default.copyItem(at: otherMP4, to: renamedA)
        let replacedSample = try await MediaFingerprintService.sample(url: renamedA)
        let replacedOutcome = try db.resolveIncomingMedia(url: renamedA, sample: replacedSample)
        guard case let .replacedAtPath(existingMedia, _, _) = replacedOutcome else {
            return XCTFail("Expected replacedAtPath when a different file takes the stored path, got \(replacedOutcome)")
        }
        XCTAssertEqual(existingMedia.id, itemA.id)

        // Restore original file, make duplicate copy + second MediaItem -> opening another copy detects ambiguity cleanly
        try FileManager.default.removeItem(at: renamedA)
        try FileManager.default.moveItem(at: tempBackup, to: renamedA)
        try FileManager.default.copyItem(at: renamedA, to: copyA)
        let copySample = try await MediaFingerprintService.sample(url: copyA)
        _ = try db.createMediaItem(url: copyA, title: "Duplicate Record", sample: copySample)
        let thirdCopy = dir.appendingPathComponent("ThirdCopy.mp4")
        try FileManager.default.copyItem(at: renamedA, to: thirdCopy)
        // Simulate both original locations being offline/moved so matcher cannot pick uniquely -> ambiguousMatch!
        let offlineBackup = dir.appendingPathComponent("offline_orig.mp4")
        try FileManager.default.moveItem(at: renamedA, to: offlineBackup)
        try FileManager.default.removeItem(at: copyA)
        let thirdSample = try await MediaFingerprintService.sample(url: thirdCopy)
        let ambigOutcome = try db.resolveIncomingMedia(url: thirdCopy, sample: thirdSample)
        guard case let .ambiguousMatch(candidates, _, _) = ambigOutcome else {
            return XCTFail("Expected ambiguousMatch with duplicate unlinked records, got \(ambigOutcome)")
        }
        XCTAssertEqual(candidates.count, 2)
        try FileManager.default.moveItem(at: offlineBackup, to: renamedA)

        // FTS5 Unicode Arabic & English Search + Transactional Queue Status Sync + Safe Queue Removal
        XCTAssertEqual(try db.fetchNotes(mediaItemID: itemA.id, query: "عربي").count, 1)
        XCTAssertEqual(try db.fetchNotes(mediaItemID: itemA.id, query: "Stage 3b").count, 1)
        try db.updateReviewQueueStatus(queueItemID: qItem.id, status: .reviewed)
        XCTAssertEqual(try db.fetchFlashcards(mediaItemID: itemA.id).first?.reviewStatus, .reviewed)
        try db.removeFromReviewQueue(queueItemID: qItem.id)
        XCTAssertEqual(try db.fetchReviewQueue(mediaItemID: itemA.id).count, 0)
        XCTAssertEqual(try db.fetchFlashcards(mediaItemID: itemA.id).count, 1) // removing from queue preserves underlying card!

        // Scenario F: WAL-safe .mvpbak Backup -> Modify -> Corrupt Rejection -> Clean Restore
        let backupBundle = dir.appendingPathComponent("test_backup.mvpbak", isDirectory: true)
        let manifest = try DatabaseBackupService.createBackup(from: db, destinationBundleURL: backupBundle)
        XCTAssertFalse(manifest.includesMediaFiles)
        XCTAssertEqual(manifest.schemaMigrationCount, 6)

        // Modify live DB after backup
        try db.deleteNote(id: try db.fetchNotes(mediaItemID: itemA.id).first!.id)
        XCTAssertEqual(try db.fetchNotes(mediaItemID: itemA.id).count, 0)

        // Close active DB pool deterministically before atomic file replacement during restore tests
        try db.close()

        // Corrupt backup must be rejected without touching current DB
        let badBackup = dir.appendingPathComponent("corrupt.mvpbak", isDirectory: true)
        try FileManager.default.copyItem(at: backupBundle, to: badBackup)
        try Data("tampered".utf8).write(to: badBackup.appendingPathComponent("database.sqlite"))
        XCTAssertThrowsError(try DatabaseBackupService.restoreBackup(from: badBackup, to: dbURL))

        // Valid restore brings note back and verifies FK/integrity
        let restored = try DatabaseBackupService.restoreBackup(from: backupBundle, to: dbURL)
        XCTAssertEqual(restored.manifest.sqliteSHA256, manifest.sqliteSHA256)
        let reopened = try AppDatabase.openOnDisk(at: dbURL, createPreMigrationBackup: false)
        XCTAssertTrue(try reopened.verifyIntegrity())
        XCTAssertEqual(try reopened.fetchNotes(mediaItemID: itemA.id).count, 1)
        try? reopened.close()

        // Scenario G: Original media SHA-256 unchanged throughout all operations!
        XCTAssertEqual(try sha256File(renamedA), originalSHA)
    }

    func testConcurrentWritesAndTransactionRollbackSafety() throws {
        let db = try AppDatabase.makeInMemory()
        let itemA = try db.createMediaItem(
            url: URL(fileURLWithPath: "/tmp/conc_a.mp4"),
            title: "Concurrent A",
            sample: MediaFingerprintSample(contentFingerprint: "abc", fileSizeBytes: 100)
        )

        // Concurrent bookmark/note writes succeed deterministically
        DispatchQueue.concurrentPerform(iterations: 25) { idx in
            let note = StudyNote(mediaItemID: itemA.id, timestampSec: TimeInterval(idx), bodyMarkdown: "Note \(idx)")
            try? db.saveNote(note)
        }
        XCTAssertEqual(try db.fetchNotes(mediaItemID: itemA.id).count, 25)

        // Invalid A-B loop transaction throws and leaves DB clean
        XCTAssertThrowsError(
            try db.saveABLoopPreset(ABLoopPresetRecord(mediaItemID: itemA.id, label: "Invalid", startSec: 20, endSec: 10))
        )
        XCTAssertEqual(try db.fetchABLoopPresets(mediaItemID: itemA.id).count, 0)
    }
}
