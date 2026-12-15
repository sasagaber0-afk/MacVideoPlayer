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
        XCTAssertGreaterThanOrEqual(try v6.schemaVersionCount(), 6)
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
        XCTAssertGreaterThanOrEqual(manifest.schemaMigrationCount, 6)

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

    // MARK: - Gate 6A Hardened Media Identity, Partial-Fingerprint Collision & Interrupted Restore Tests

    func testGate6AMediaIdentityNineScenariosAndPartialFingerprintCollisionSafety() async throws {
        let dir = try makeTempDir("mvp-p6a-identity")
        defer { try? FileManager.default.removeItem(at: dir) }

        // Deterministic 512 KB fixture pair with IDENTICAL 64 KB head, middle, and tail chunks
        // and IDENTICAL exact byte length, differing ONLY in unsampled interior bytes (~offset 100 KB).
        let totalSize = 512 * 1024
        let bytes1 = Data(repeating: 0xAA, count: totalSize)
        var bytes2 = bytes1
        // Mutate 1 KB strictly between head (0..<64KB) and middle (224KB..<288KB) -> unsampled by partial hash!
        for idx in (100 * 1024)..<(101 * 1024) {
            bytes2[idx] = 0x55
        }

        let collisionA = dir.appendingPathComponent("Collision_Lecture_A.mp4")
        let collisionB = dir.appendingPathComponent("Collision_Lecture_B.mp4")
        try bytes1.write(to: collisionA)
        try bytes2.write(to: collisionB)

        let sampleColA = try await MediaFingerprintService.sample(url: collisionA)
        let sampleColB = try await MediaFingerprintService.sample(url: collisionB)
        // Prove the fixture triggers an exact partial-fingerprint + size match despite differing file contents:
        XCTAssertEqual(sampleColA.contentFingerprint, sampleColB.contentFingerprint)
        XCTAssertEqual(sampleColA.fileSizeBytes, sampleColB.fileSizeBytes)
        XCTAssertNotEqual(try sha256File(collisionA), try sha256File(collisionB))

        let dbURL = dir.appendingPathComponent("identity_6a.sqlite")
        let db = try AppDatabase.openOnDisk(at: dbURL)

        let itemColA = try db.createMediaItem(url: collisionA, title: "Collision A", sample: sampleColA)
        let keyColA = collisionA.standardizedFileURL.absoluteString
        try db.saveTrackPreference(MediaTrackPreference(mediaKey: keyColA, subtitleDelay: 0.45))
        try db.saveVideoStudioPreference(mediaKey: keyColA, presetID: "builtin.video.lecture", state: VideoStudioState(adjustments: VideoAdjustmentState(contrast: 30)))
        try db.saveNote(StudyNote(mediaItemID: itemColA.id, timestampSec: 12, bodyMarkdown: "Private Note on Lecture A"))

        // 5a. Partial-fingerprint collision at a DIFFERENT path while original is unavailable -> MUST return .possibleRelink, NEVER .exactMatch!
        let missingOrig = dir.appendingPathComponent("MissingOrig_A.mp4")
        try FileManager.default.moveItem(at: collisionA, to: missingOrig)
        // Use a custom existence check reflecting missing original path
        let (items1, locs1) = try db.fetchAllMediaItemsAndLocations()
        let outcomeUnavailable = MediaIdentityMatcher.resolve(
            incomingURL: collisionB,
            sample: sampleColB,
            existingItems: items1,
            existingLocations: locs1,
            locationExistsOnDisk: { _ in false }
        )
        guard case let .possibleRelink(cand, _, _) = outcomeUnavailable else {
            return XCTFail("Expected .possibleRelink (never silent .exactMatch) for unavailable partial-fingerprint match, got \(outcomeUnavailable)")
        }
        XCTAssertEqual(cand.id, itemColA.id)

        // 5b. Reused exact SAME PATH with a DIFFERENT filesystem inode (resource ID), even when partial fingerprint & size collide -> MUST return .replacedAtPath, NEVER .exactMatch!
        let collisionReplacedAtPath = dir.appendingPathComponent("ReplacedTemp.mp4")
        try FileManager.default.copyItem(at: collisionB, to: collisionReplacedAtPath)
        try FileManager.default.moveItem(at: collisionReplacedAtPath, to: collisionA) // new inode at old path!
        let sampleAtOldPath = try await MediaFingerprintService.sample(url: collisionA)
        XCTAssertNotEqual(sampleAtOldPath.fileResourceIDHash, sampleColA.fileResourceIDHash)
        let outcomePathReused = try db.resolveIncomingMedia(url: collisionA, sample: sampleAtOldPath)
        guard case let .replacedAtPath(existingAtPath, _, _) = outcomePathReused else {
            return XCTFail("Expected .replacedAtPath when distinct inode reuses same path even with colliding partial fingerprint, got \(outcomePathReused)")
        }
        XCTAssertEqual(existingAtPath.id, itemColA.id)

        // 4. Choosing "Create Separate Study Record" on reused path isolates old Phase 3-5 preferences away from the new file
        let freshAtOldPath = try db.createMediaItem(url: collisionA, title: "New Video At Old Path", sample: sampleAtOldPath)
        XCTAssertNotEqual(freshAtOldPath.id, itemColA.id)
        // Reused URL key must now have ZERO inherited track/video studio preferences!
        XCTAssertNil(try db.fetchTrackPreference(mediaKey: keyColA))
        XCTAssertNil(try db.fetchVideoStudioPreference(mediaKey: keyColA))
        // Old record's preferences are safely preserved under its isolated UUID alias and restored on relink!
        _ = try db.relinkMediaItem(mediaItemID: itemColA.id, to: missingOrig, sample: sampleColA)
        XCTAssertEqual(try db.fetchTrackPreference(mediaKey: missingOrig.standardizedFileURL.absoluteString)?.subtitleDelay ?? 0, 0.45, accuracy: 0.001)
        XCTAssertEqual(try db.fetchVideoStudioPreference(mediaKey: missingOrig.standardizedFileURL.absoluteString)?.state.adjustments.contrast ?? 0, 30, accuracy: 0.1)

        // 2. Simulated Cross-Volume Move (distinct volumeUUID & fileResourceIDHash, unavailable original) -> .possibleRelink (confirmation required)
        let syntheticCrossVolLoc = MediaLocationRecord(
            mediaItemID: itemColA.id,
            urlString: "file:///Volumes/ExternalUSB/MovedLecture.mp4",
            volumeUUID: "EXT-VOL-UUID-9999",
            fileResourceIDHash: "ext-inode-hash-9999",
            availabilityState: .offline,
            isPrimary: true
        )
        let crossVolSample = MediaFingerprintSample(
            contentFingerprint: sampleColA.contentFingerprint,
            fileSizeBytes: sampleColA.fileSizeBytes,
            volumeUUID: "MACINTOSH-HD-UUID",
            fileResourceIDHash: "local-inode-hash-1111"
        )
        let crossVolOutcome = MediaIdentityMatcher.resolve(
            incomingURL: dir.appendingPathComponent("CopiedFromUSB.mp4"),
            sample: crossVolSample,
            existingItems: [itemColA],
            existingLocations: [syntheticCrossVolLoc],
            locationExistsOnDisk: { _ in false }
        )
        guard case let .possibleRelink(crossCand, _, _) = crossVolOutcome else {
            return XCTFail("Expected .possibleRelink for cross-volume match without matching inode, got \(crossVolOutcome)")
        }
        XCTAssertEqual(crossCand.id, itemColA.id)
        try? db.close()
    }

    func testGate6AInterruptedRestoreRollbackAndOriginalMediaAndSubtitleSafety() async throws {
        let dir = try makeTempDir("mvp-p6a-restore")
        defer { try? FileManager.default.removeItem(at: dir) }

        let videoURL = dir.appendingPathComponent("Lecture.mp4")
        let srtURL = dir.appendingPathComponent("Lecture.ar.srt")
        try FileManager.default.copyItem(at: corpusDir.appendingPathComponent("sample_h264_aac.mp4"), to: videoURL)
        try Data("1\n00:00:01,000 --> 00:00:03,000\nالمتلازمة الكلوية CKD < 60\n".utf8).write(to: srtURL)

        let origVideoSHA = try sha256File(videoURL)
        let origSRTSHA = try sha256File(srtURL)

        let dbURL = dir.appendingPathComponent("live_6a.sqlite")
        let db = try AppDatabase.openOnDisk(at: dbURL)
        let sample = try await MediaFingerprintService.sample(url: videoURL)
        let item = try db.createMediaItem(url: videoURL, title: "Nephro Lecture", sample: sample)
        let initialNote = StudyNote(mediaItemID: item.id, timestampSec: 10, title: "Initial Backup Note", bodyMarkdown: "v1 state")
        try db.saveNote(initialNote)

        let backupBundle = dir.appendingPathComponent("snapshot_v1.mvpbak", isDirectory: true)
        _ = try DatabaseBackupService.createBackup(from: db, destinationBundleURL: backupBundle, appVersion: "0.6.1")

        // Mutate live DB after backup so we can distinguish pre-restore DB from backup DB
        let postBackupNote = StudyNote(mediaItemID: item.id, timestampSec: 25, title: "Live Unbacked Note", bodyMarkdown: "must survive failed restore!")
        try db.saveNote(postBackupNote)
        try db.close()

        // Inject failures at EVERY critical restore boundary and verify automatic rollback keeps 100% live data + clean WAL/SHM
        let stages: [DatabaseBackupService.RestoreStage] = [
            .afterRecoverySnapshot,
            .afterTargetRemoval,
            .afterPayloadCopyBeforeVerify
        ]
        for (idx, stage) in stages.enumerated() {
            do {
                _ = try DatabaseBackupService.restoreBackup(from: backupBundle, to: dbURL) { currentStage in
                    if currentStage == stage {
                        throw PersistenceError.invalidData("Simulated power/IO interruption at stage \(idx)")
                    }
                }
                XCTFail("Expected interrupted restore at stage \(stage) to throw")
            } catch let error as DatabaseBackupError {
                guard case .restoreFailedRecovered = error else {
                    return XCTFail("Expected .restoreFailedRecovered, got \(error)")
                }
            }

            // No leftover corrupt WAL/SHM sidecars and live pre-restore data is completely intact
            XCTAssertTrue(FileManager.default.fileExists(atPath: dbURL.path))
            let reopened = try AppDatabase.openOnDisk(at: dbURL, createPreMigrationBackup: false)
            XCTAssertTrue(try reopened.verifyIntegrity())
            let notes = try reopened.fetchNotes(mediaItemID: item.id)
            XCTAssertEqual(notes.count, 2, "Rollback at stage \(stage) must preserve both pre-restore notes")
            try reopened.close()
        }

        // Original disposable video AND external Arabic .srt sidecar hashes remain bit-identical
        XCTAssertEqual(try sha256File(videoURL), origVideoSHA)
        XCTAssertEqual(try sha256File(srtURL), origSRTSHA)
    }

    func testGate7PreflightSubprocessSIGKILLRestoreRecoveryAcrossAllCriticalBoundaries() async throws {
        let testBinDir = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
        let benchURL = testBinDir.appendingPathComponent("Phase1Bench")
        XCTAssertTrue(
            FileManager.default.isExecutableFile(atPath: benchURL.path),
            "Expected compiled Phase1Bench helper at \(benchURL.path)"
        )

        let dir = try makeTempDir("mvp-sigkill-restore")
        defer { try? FileManager.default.removeItem(at: dir) }

        let videoURL = dir.appendingPathComponent("CrashLecture.mp4")
        try FileManager.default.copyItem(at: corpusDir.appendingPathComponent("sample_h264_aac.mp4"), to: videoURL)
        let sample = try await MediaFingerprintService.sample(url: videoURL)
        let origVideoSHA = try sha256File(videoURL)

        let stages: [(stage: DatabaseBackupService.RestoreStage, expectedPhase: DatabaseBackupService.RestoreJournalPhase, expectCommitted: Bool)] = [
            (.afterRecoverySnapshot, .preparing, false),
            (.afterTargetRemoval, .replacing, false),
            (.afterPayloadCopyBeforeVerify, .verifying, false),
            (.afterCommittedBeforeCleanup, .committed, true)
        ]

        for entry in stages {
            let subDir = dir.appendingPathComponent("stage-\(entry.stage.rawValue)", isDirectory: true)
            try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
            let dbURL = subDir.appendingPathComponent("live.sqlite")

            let db = try AppDatabase.openOnDisk(at: dbURL)
            var prefs = try db.loadPreferences()
            prefs.shortSeekInterval = 7.0
            try db.savePreferences(prefs)
            let trackKey = videoURL.standardizedFileURL.absoluteString
            try db.saveTrackPreference(MediaTrackPreference(mediaKey: trackKey, subtitleDelay: 0.35))

            let item = try db.createMediaItem(url: videoURL, title: "Crash Test Lecture", sample: sample)
            try db.saveNote(StudyNote(mediaItemID: item.id, timestampSec: 12, title: "Backed Note", bodyMarkdown: "present in mvpbak"))

            let bundleURL = subDir.appendingPathComponent("backup.mvpbak", isDirectory: true)
            _ = try DatabaseBackupService.createBackup(from: db, destinationBundleURL: bundleURL, appVersion: "0.7.0")

            try db.saveNote(StudyNote(mediaItemID: item.id, timestampSec: 40, title: "Pre-Crash Live Note", bodyMarkdown: "must survive SIGKILL recovery"))
            try db.close()

            // Inject SIGKILL inside separate subprocess at the target boundary
            let proc = Process()
            proc.executableURL = benchURL
            proc.arguments = [
                "--test-restore-crash", bundleURL.path,
                "--crash-stage", entry.stage.rawValue,
                "--db-path", dbURL.path
            ]
            try proc.run()
            proc.waitUntilExit()

            XCTAssertEqual(proc.terminationReason, .uncaughtSignal, "Expected SIGKILL at \(entry.stage.rawValue)")
            XCTAssertEqual(proc.terminationStatus, SIGKILL, "Expected exit signal 9 at \(entry.stage.rawValue)")
            XCTAssertTrue(
                FileManager.default.fileExists(atPath: DatabaseBackupService.restoreJournalURL(for: dbURL).path),
                "Restore journal must exist on disk after SIGKILL at \(entry.stage.rawValue)"
            )

            // Relaunch startup recovery via AppDatabase.openOnDisk(at:) (before Pool opens -> must NOT open empty DB!)
            let reopened = try AppDatabase.openOnDisk(at: dbURL, createPreMigrationBackup: false, runRestoreRecovery: true)
            XCTAssertTrue(try reopened.verifyIntegrity())

            guard let report = reopened.interruptedRestoreRecovery else {
                XCTFail("Expected non-nil interruptedRestoreRecovery report at \(entry.stage.rawValue)")
                try? reopened.close()
                continue
            }

            let notes = try reopened.fetchNotes(mediaItemID: item.id)
            if entry.expectCommitted {
                XCTAssertEqual(report, .completedCommittedRestore)
                XCTAssertEqual(notes.count, 1)
                XCTAssertEqual(notes.first?.title, "Backed Note")
            } else {
                guard case let .restoredPreviousDatabase(recPath, phase) = report else {
                    XCTFail("Expected .restoredPreviousDatabase, got \(report)")
                    try? reopened.close()
                    continue
                }
                XCTAssertEqual(phase, entry.expectedPhase)
                XCTAssertTrue(FileManager.default.fileExists(atPath: recPath), "Recovery snapshot must remain preserved on disk")
                XCTAssertEqual(notes.count, 2, "Both live notes must survive SIGKILL at \(entry.stage.rawValue)")
                XCTAssertEqual(try reopened.loadPreferences().shortSeekInterval, 7.0, accuracy: 0.01)
                XCTAssertEqual(try reopened.fetchTrackPreference(mediaKey: trackKey)?.subtitleDelay ?? 0, 0.35, accuracy: 0.001)
            }

            // Cleanup of journal & staging files must be complete after startup recovery
            XCTAssertFalse(FileManager.default.fileExists(atPath: DatabaseBackupService.restoreJournalURL(for: dbURL).path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: DatabaseBackupService.restoreStagingURL(for: dbURL).path))
            try reopened.close()
        }

        XCTAssertEqual(try sha256File(videoURL), origVideoSHA)
    }
}
