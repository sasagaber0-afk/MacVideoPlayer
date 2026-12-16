import Domain
import Foundation
import GRDB
import MediaServices
import Persistence
import XCTest

final class Gate12AHardeningTests: XCTestCase {
    private var projectRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private var corpusDir: URL {
        projectRoot.appendingPathComponent("Spike/TestCorpus", isDirectory: true)
    }

    func testUnifiedLibraryIdentityInPlaceEditPathReuseCollisionAndNonRecursiveOffline() async throws {
        let srcMP4 = corpusDir.appendingPathComponent("sample_h264_aac.mp4")
        let src4K = corpusDir.appendingPathComponent("sample_4k_60fps.mp4")
        XCTAssertTrue(FileManager.default.fileExists(atPath: srcMP4.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: src4K.path))

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mvp_g12a_id_\(UUID().uuidString)", isDirectory: true)
        let subDir = dir.appendingPathComponent("Nested", isDirectory: true)
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let vidMain = dir.appendingPathComponent("Lecture.mp4")
        let vidNested = subDir.appendingPathComponent("NestedClip.mp4")
        try FileManager.default.copyItem(at: srcMP4, to: vidMain)
        try FileManager.default.copyItem(at: srcMP4, to: vidNested)

        let db = try AppDatabase.openOnDisk(at: dir.appendingPathComponent("id.sqlite"), createPreMigrationBackup: false)
        XCTAssertGreaterThanOrEqual(try db.schemaVersionCount(), 11)

        // 1. Initial scan discovers both
        let scanner = MediaLibraryScanner()
        let res1 = try await scanner.scanFolder(url: dir, isRecursive: true) { batch, _ in
            _ = try? db.ingestScannedFiles(batch.map { ($0.url, $0.sample, nil) })
        }
        XCTAssertTrue(res1.enumerationCompleted)
        XCTAssertEqual(try db.fetchLibraryItemSummaries(filter: .all).count, 2)

        // Attach a study note + legacy track preference to vidMain
        let mainItem = try XCTUnwrap(
            db.fetchLibraryItemSummaries(filter: .all).first(where: { $0.primaryLocation?.urlString.hasSuffix("/Lecture.mp4") == true })
        )
        try db.saveNote(StudyNote(mediaItemID: mainItem.id, timestampSec: 1.5, title: "Original Note", bodyMarkdown: "Must not attach to replaced content"))
        try db.saveTrackPreference(MediaTrackPreference(mediaKey: vidMain.standardizedFileURL.absoluteString, fileSize: mainItem.mediaItem.fileSizeBytes ?? 0, audioDelay: 0.25))

        // 2. Repeated scan updates without creating duplicate MediaItemRecord
        let sMain = try await MediaFingerprintService.sample(url: vidMain)
        let repeatStats = try db.ingestScannedFiles([(vidMain, sMain, nil)])
        XCTAssertEqual(repeatStats.discovered, 0)
        XCTAssertEqual(repeatStats.updated, 1)

        // 3. Same-volume rename preserves UUID & study note
        let vidRenamed = dir.appendingPathComponent("Lecture_Renamed.mp4")
        try FileManager.default.moveItem(at: vidMain, to: vidRenamed)
        let sRenamed = try await MediaFingerprintService.sample(url: vidRenamed)
        let renameStats = try db.ingestScannedFiles([(vidRenamed, sRenamed, nil)])
        XCTAssertEqual(renameStats.updated, 1)
        XCTAssertEqual(try db.fetchNotes(mediaItemID: mainItem.id).count, 1)

        // 4. Different file placed at same path (no UNIQUE urlString crash, old study notes & prefs isolated)
        try FileManager.default.copyItem(at: src4K, to: vidMain)
        let sDifferent = try await MediaFingerprintService.sample(url: vidMain)
        let diffStats = try db.ingestScannedFiles([(vidMain, sDifferent, nil)])
        XCTAssertEqual(diffStats.discovered, 1)
        let newAtPath = try XCTUnwrap(
            db.fetchLibraryItemSummaries(filter: .all).first(where: { $0.primaryLocation?.urlString == vidMain.standardizedFileURL.absoluteString })
        )
        XCTAssertNotEqual(newAtPath.id, mainItem.id)
        XCTAssertEqual(try db.fetchNotes(mediaItemID: newAtPath.id).count, 0)
        XCTAssertEqual(try db.fetchNotes(mediaItemID: mainItem.id).count, 1)

        // 5. In-place content modification preserving inode must NOT overwrite original study item's notes
        let fh = try FileHandle(forUpdating: vidMain)
        try fh.seek(toOffset: 0)
        try fh.write(contentsOf: Data(repeating: 0x5A, count: 64 * 1024))
        try fh.close()
        let sModified = try await MediaFingerprintService.sample(url: vidMain)
        try db.saveNote(StudyNote(mediaItemID: newAtPath.id, timestampSec: 1.0, title: "Before In-Place Edit", bodyMarkdown: "Keep isolated"))
        let modStats = try db.ingestScannedFiles([(vidMain, sModified, nil)])
        XCTAssertEqual(modStats.needsReview, 1)
        let afterMod = try XCTUnwrap(
            db.fetchLibraryItemSummaries(filter: .all).first(where: { $0.primaryLocation?.urlString == vidMain.standardizedFileURL.absoluteString })
        )
        XCTAssertNotEqual(afterMod.id, newAtPath.id)
        XCTAssertEqual(try db.fetchNotes(mediaItemID: afterMod.id).count, 0)
        XCTAssertEqual(try db.fetchNotes(mediaItemID: newAtPath.id).count, 1)

        // 6. Same-size partial fingerprint collision across unavailable location never auto-links
        let fpA = MediaFingerprintSample(contentFingerprint: "same-fp", fileSizeBytes: 500_000, volumeUUID: "vol-A", fileResourceIDHash: "res-A")
        let fpB = MediaFingerprintSample(contentFingerprint: "same-fp", fileSizeBytes: 500_000, volumeUUID: "vol-B", fileResourceIDHash: "res-B")
        _ = try db.ingestScannedFiles([(URL(fileURLWithPath: "/tmp/nonexistent_A_\(UUID().uuidString).mp4"), fpA, nil)])
        let colOutcome = try db.resolveIncomingMedia(url: URL(fileURLWithPath: "/tmp/nonexistent_B_\(UUID().uuidString).mp4"), sample: fpB)
        if case .exactMatch = colOutcome {
            XCTFail("Partial fingerprint collision must never auto-link as exactMatch")
        }

        // 7. Missing resource IDs still validate fingerprint/size and do not collide
        let noResSample1 = MediaFingerprintSample(contentFingerprint: "fp-nores-1", fileSizeBytes: 1000, volumeUUID: nil, fileResourceIDHash: nil)
        let noResSample2 = MediaFingerprintSample(contentFingerprint: "fp-nores-2", fileSizeBytes: 1000, volumeUUID: nil, fileResourceIDHash: nil)
        let noResURL = dir.appendingPathComponent("NoRes.mp4")
        _ = try db.ingestScannedFiles([(noResURL, noResSample1, nil)])
        let noResOutcome = try db.resolveIncomingMedia(url: noResURL, sample: noResSample2)
        if case .exactMatch = noResOutcome {
            XCTFail("Mismatched fingerprint with missing resource ID must not exactMatch")
        }

        // 8. Non-recursive offline marking must NOT mark Nested/NestedClip.mp4 offline
        let nonRecMarked = try db.markMissingLocationsOffline(
            underFolderPath: dir.path,
            isRecursive: false,
            presentFilePaths: [vidMain.path, vidRenamed.path, noResURL.path]
        )
        XCTAssertEqual(nonRecMarked, 0)
        let offlineItems = try db.fetchLibraryItemSummaries(filter: .offline)
        XCTAssertFalse(offlineItems.contains(where: { $0.primaryLocation?.urlString.hasSuffix("/NestedClip.mp4") == true }))

        // 9. Unreadable/missing folder scan returns enumerationCompleted == false
        let missingScan = try await scanner.scanFolder(url: dir.appendingPathComponent("DoesNotExist"), isRecursive: true) { _, _ in }
        XCTAssertFalse(missingScan.enumerationCompleted)

        try db.close()
    }

    func testV10ToV12MigrationSanitizesArbitrarySignedRemoteURLsHandlesCollisionsAndPreservesLocalHistory() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mvp_g12b_priv_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let dbURL = dir.appendingPathComponent("priv.sqlite")

        // 1. Create a genuine v10 database (before v11/v12 privacy migrations).
        let v10DB = try AppDatabase.openOnDisk(
            at: dbURL,
            migrateUpTo: "v10_phase11_customization_profiles",
            createPreMigrationBackup: false
        )
        XCTAssertEqual(try v10DB.schemaVersionCount(), 10)

        let signedURL1 = "https://userA:passA@cdn.example.edu/live.m3u8?X-Amz-Signature=sigAAA111&X-Amz-Credential=credAAA#fragSecret1"
        let signedURL2 = "https://userB:passB@cdn.example.edu/live.m3u8?X-Amz-Signature=sigBBB222&custom_tok=tokBBB"
        let pathTokenURL = "https://cdn.example.edu/token/eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjMifQ.sigXYZ/lecture.mp4"
        let localURL = "file:///Users/student/Lectures/Renal.mp4"

        let tOlder = Date(timeIntervalSince1970: 1_700_000_000)
        let tNewer = Date(timeIntervalSince1970: 1_700_000_500)
        try v10DB.dbWriter.write { db in
            try db.execute(
                sql: """
                INSERT INTO recent_media_sessions (id, urlString, title, lastPositionSeconds, durationSeconds, lastOpenedAt)
                VALUES (?, ?, ?, ?, ?, ?)
                """,
                arguments: [UUID().uuidString, signedURL1, signedURL1, 12.0, 60.0, tOlder]
            )
            try db.execute(
                sql: """
                INSERT INTO recent_media_sessions (id, urlString, title, lastPositionSeconds, durationSeconds, lastOpenedAt)
                VALUES (?, ?, ?, ?, ?, ?)
                """,
                arguments: [UUID().uuidString, signedURL2, signedURL2, 24.0, 60.0, tNewer]
            )
            try db.execute(
                sql: """
                INSERT INTO recent_media_sessions (id, urlString, title, lastPositionSeconds, durationSeconds, lastOpenedAt)
                VALUES (?, ?, ?, ?, ?, ?)
                """,
                arguments: [UUID().uuidString, pathTokenURL, pathTokenURL, 5.0, 30.0, tNewer]
            )
            try db.execute(
                sql: """
                INSERT INTO recent_media_sessions (id, urlString, title, lastPositionSeconds, durationSeconds, lastOpenedAt)
                VALUES (?, ?, ?, ?, ?, ?)
                """,
                arguments: [UUID().uuidString, localURL, "Renal.mp4", 30.0, 120.0, tNewer]
            )
            try db.execute(
                sql: """
                INSERT INTO media_track_preferences (mediaKey, subtitlesEnabled, audioDelayMs, subtitleDelayMs, updatedAt)
                VALUES (?, 1, 200, 0, ?)
                """,
                arguments: [signedURL1, tOlder]
            )
            try db.execute(
                sql: """
                INSERT INTO media_track_preferences (mediaKey, subtitlesEnabled, audioDelayMs, subtitleDelayMs, updatedAt)
                VALUES (?, 1, 350, 0, ?)
                """,
                arguments: [signedURL2, tNewer]
            )
        }
        try v10DB.close()

        // 2. Reopen with latest migrations (v11 + v12) — NO manual deletion or insertion!
        let db2 = try AppDatabase.openOnDisk(at: dbURL, createPreMigrationBackup: false)
        XCTAssertEqual(try db2.schemaVersionCount(), 12)
        XCTAssertTrue(try db2.verifyIntegrity())

        // 3. Verify all secrets removed automatically, collision kept newest row, and local history preserved.
        let sessions = try db2.fetchRecentSessions(limit: 20)
        XCTAssertEqual(sessions.count, 3) // signedURL1 & signedURL2 collided into 1 safe URL + pathTokenURL + localURL
        let liveSession = try XCTUnwrap(sessions.first(where: { $0.urlString == "https://cdn.example.edu/live.m3u8" }))
        XCTAssertTrue(liveSession.requiresReauthorization)
        XCTAssertEqual(liveSession.lastPositionSeconds, 24.0, accuracy: 0.01) // newer colliding row won

        let pathSession = try XCTUnwrap(sessions.first(where: { $0.urlString.contains("/redacted/lecture.mp4") }))
        XCTAssertTrue(pathSession.requiresReauthorization)
        XCTAssertFalse(pathSession.urlString.contains("eyJhbGci"))

        let localSession = try XCTUnwrap(sessions.first(where: { $0.urlString == localURL }))
        XCTAssertFalse(localSession.requiresReauthorization)
        XCTAssertEqual(localSession.title, "Renal.mp4")

        let trackPref = try XCTUnwrap(try db2.fetchTrackPreference(mediaKey: "https://cdn.example.edu/live.m3u8"))
        XCTAssertEqual(trackPref.audioDelay, 0.35, accuracy: 0.01)

        // 4. Verify newly generated .mvpbak backup contains zero secret substrings.
        let backupURL = dir.appendingPathComponent("priv_check.mvpbak")
        _ = try DatabaseBackupService.createBackup(from: db2, destinationBundleURL: backupURL, appVersion: "1.0.0-rc3")
        let backupSQLiteData = try Data(contentsOf: backupURL.appendingPathComponent("database.sqlite"))
        let backupText = String(decoding: backupSQLiteData, as: UTF8.self)
        for secret in ["passA", "passB", "sigAAA111", "sigBBB222", "credAAA", "fragSecret1", "tokBBB", "eyJhbGci"] {
            XCTAssertFalse(backupText.contains(secret), "Backup leaked secret \(secret)")
        }
        try db2.close()
    }

    func testRestoreRollbackFailureThrowsRestoreAndRollbackFailedWithoutCreatingEmptyDB() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mvp_g12a_rst_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let dbURL = dir.appendingPathComponent("active.sqlite")
        let db = try AppDatabase.openOnDisk(at: dbURL, createPreMigrationBackup: false)
        let media = try db.createMediaItem(
            url: URL(fileURLWithPath: "/tmp/g12a_rst.mp4"),
            title: "Original",
            sample: MediaFingerprintSample(contentFingerprint: "fp-rst", fileSizeBytes: 100)
        )
        try db.saveNote(StudyNote(mediaItemID: media.id, timestampSec: 1, title: "Keep", bodyMarkdown: "Note"))
        let backupURL = dir.appendingPathComponent("good.mvpbak")
        _ = try DatabaseBackupService.createBackup(from: db, destinationBundleURL: backupURL, appVersion: "1.0.0-rc2")
        try db.close()

        // Fault at afterTargetRemoval AND delete the recovery snapshot inside the fault hook -> rollback must throw restoreAndRollbackFailed!
        do {
            _ = try DatabaseBackupService.restoreBackup(from: backupURL, to: dbURL) { stage in
                if stage == .afterTargetRemoval {
                    let backupsDir = dbURL.deletingLastPathComponent().appendingPathComponent("Backups", isDirectory: true)
                    let snaps = (try? FileManager.default.contentsOfDirectory(at: backupsDir, includingPropertiesForKeys: nil)) ?? []
                    for s in snaps { try? FileManager.default.removeItem(at: s) }
                    throw NSError(domain: "TestFault", code: 99, userInfo: [NSLocalizedDescriptionKey: "Simulated failure after target removal"])
                }
            }
            XCTFail("Expected restoreAndRollbackFailed")
        } catch DatabaseBackupError.restoreAndRollbackFailed {
            XCTAssertFalse(FileManager.default.fileExists(atPath: dbURL.path), "Must not silently create an empty database when rollback fails")
        }
    }

    func testRecoverInterruptedRestoreEdgeCasesAndJournalPreservation() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mvp_g12b_rec_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let fm = FileManager.default
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601

        // Helper to create a valid SQLite DB with 1 study note
        func makeValidDB(at url: URL, title: String) throws {
            let db = try AppDatabase.openOnDisk(at: url, createPreMigrationBackup: false)
            let media = try db.createMediaItem(
                url: URL(fileURLWithPath: "/tmp/\(UUID().uuidString).mp4"),
                title: title,
                sample: MediaFingerprintSample(contentFingerprint: UUID().uuidString, fileSizeBytes: 123)
            )
            try db.saveNote(StudyNote(mediaItemID: media.id, timestampSec: 1, title: title, bodyMarkdown: "Body"))
            try db.close()
        }

        // Case 1: Missing recovery snapshot + valid target in .replacing phase -> must NOT claim rollback succeeded,
        // must preserve journal AND preserve the existing valid target.
        let target1 = dir.appendingPathComponent("t1.sqlite")
        let recovery1 = dir.appendingPathComponent("missing_rec1.sqlite")
        let staging1 = dir.appendingPathComponent("stg1.sqlite")
        let journal1 = URL(fileURLWithPath: target1.path + ".restore-state.json")
        try makeValidDB(at: target1, title: "ValidTarget1")
        let rec1 = DatabaseBackupService.RestoreJournalRecord(
            phase: .replacing,
            targetDatabasePath: target1.path,
            recoverySnapshotPath: recovery1.path,
            stagedPayloadPath: staging1.path,
            expectedRestoredSHA256: "abc",
            startedAt: Date()
        )
        try encoder.encode(rec1).write(to: journal1)
        XCTAssertThrowsError(try AppDatabase.openOnDisk(at: target1, createPreMigrationBackup: false))
        XCTAssertTrue(fm.fileExists(atPath: journal1.path), "Journal must be preserved when recovery is uncertain")
        XCTAssertTrue(fm.fileExists(atPath: target1.path), "Valid target must be preserved")

        // Case 2: Corrupt recovery snapshot + valid target -> must NOT overwrite valid target, must preserve journal.
        let target2 = dir.appendingPathComponent("t2.sqlite")
        let recovery2 = dir.appendingPathComponent("corrupt_rec2.sqlite")
        let journal2 = URL(fileURLWithPath: target2.path + ".restore-state.json")
        try makeValidDB(at: target2, title: "ValidTarget2")
        try Data("not-sqlite".utf8).write(to: recovery2)
        let rec2 = DatabaseBackupService.RestoreJournalRecord(
            phase: .verifying,
            targetDatabasePath: target2.path,
            recoverySnapshotPath: recovery2.path,
            stagedPayloadPath: staging1.path,
            expectedRestoredSHA256: "abc",
            startedAt: Date()
        )
        try encoder.encode(rec2).write(to: journal2)
        XCTAssertThrowsError(try AppDatabase.openOnDisk(at: target2, createPreMigrationBackup: false))
        XCTAssertTrue(fm.fileExists(atPath: journal2.path), "Journal must be preserved on corrupt recovery snapshot")
        let check2 = try AppDatabase.openOnDisk(at: target2, createPreMigrationBackup: false, runRestoreRecovery: false)
        XCTAssertTrue(try check2.verifyIntegrity())
        try check2.close()

        // Case 3: Missing recovery snapshot + corrupt target -> must fail honestly & preserve journal.
        let target3 = dir.appendingPathComponent("t3.sqlite")
        let journal3 = URL(fileURLWithPath: target3.path + ".restore-state.json")
        try Data("corrupt-target".utf8).write(to: target3)
        let rec3 = DatabaseBackupService.RestoreJournalRecord(
            phase: .replacing,
            targetDatabasePath: target3.path,
            recoverySnapshotPath: dir.appendingPathComponent("missing3.sqlite").path,
            stagedPayloadPath: staging1.path,
            expectedRestoredSHA256: "abc",
            startedAt: Date()
        )
        try encoder.encode(rec3).write(to: journal3)
        XCTAssertThrowsError(try AppDatabase.openOnDisk(at: target3, createPreMigrationBackup: false))
        XCTAssertTrue(fm.fileExists(atPath: journal3.path))

        // Case 4: Valid committed target -> recoverInterruptedRestoreIfNeeded returns .completedCommittedRestore and cleans journal.
        let target4 = dir.appendingPathComponent("t4.sqlite")
        let journal4 = URL(fileURLWithPath: target4.path + ".restore-state.json")
        try makeValidDB(at: target4, title: "CommittedTarget4")
        let rec4 = DatabaseBackupService.RestoreJournalRecord(
            phase: .committed,
            targetDatabasePath: target4.path,
            recoverySnapshotPath: dir.appendingPathComponent("rec4.sqlite").path,
            stagedPayloadPath: staging1.path,
            expectedRestoredSHA256: "abc",
            startedAt: Date()
        )
        try encoder.encode(rec4).write(to: journal4)
        let reopened4 = try AppDatabase.openOnDisk(at: target4, createPreMigrationBackup: false)
        XCTAssertEqual(reopened4.interruptedRestoreRecovery, .completedCommittedRestore)
        XCTAssertFalse(fm.fileExists(atPath: journal4.path))
        try reopened4.close()
    }

    func testIncrementalScanDoesNotSkipSameSizeSameMtimeReplacementOrOfflineFile() async throws {
        let srcMP4 = corpusDir.appendingPathComponent("sample_h264_aac.mp4")
        XCTAssertTrue(FileManager.default.fileExists(atPath: srcMP4.path))

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mvp_g12b_scan_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let targetURL = dir.appendingPathComponent("Lecture.mp4")
        try FileManager.default.copyItem(at: srcMP4, to: targetURL)
        let origData = try Data(contentsOf: targetURL)
        let fixedDate = Date(timeIntervalSince1970: 1_700_001_000)
        try FileManager.default.setAttributes([.modificationDate: fixedDate], ofItemAtPath: targetURL.path)

        let db = try AppDatabase.openOnDisk(at: dir.appendingPathComponent("scan.sqlite"), createPreMigrationBackup: false)
        let scanner = MediaLibraryScanner()
        _ = try await scanner.scanFolder(url: dir, isRecursive: true) { batch, _ in
            _ = try? db.ingestScannedFiles(batch.map { ($0.url, $0.sample, nil) })
        }
        let initial = try XCTUnwrap(db.fetchLibraryItemSummaries(filter: .all).first)
        let knownSame = [
            targetURL.path: KnownLibraryScanEntry(
                fileSize: initial.mediaItem.fileSizeBytes ?? 0,
                modifiedAt: initial.mediaItem.modifiedAt,
                fileResourceIDHash: initial.primaryLocation?.fileResourceIDHash,
                isAvailable: true
            )
        ]

        actor ScanCounter {
            var count = 0
            var needsReview = 0
            func add(_ c: Int, _ r: Int = 0) { count += c; needsReview += r }
        }

        // 1. Unchanged file with matching size, modDate, and inode IS skipped incrementally
        let c1 = ScanCounter()
        _ = try await scanner.scanFolder(url: dir, isRecursive: true, knownEntriesByPath: knownSame) { batch, _ in
            await c1.add(batch.count)
        }
        let batchCount1 = await c1.count
        XCTAssertEqual(batchCount1, 0)

        // 2. Replace at same path with DIFFERENT content of EXACT SAME byte size and EXACT SAME modDate (new inode) -> MUST NOT skip!
        var modifiedData = origData
        modifiedData[0] = modifiedData[0] ^ 0xFF
        let tmpReplacement = dir.appendingPathComponent("tmp_replace.mp4")
        try modifiedData.write(to: tmpReplacement)
        try FileManager.default.removeItem(at: targetURL)
        try FileManager.default.moveItem(at: tmpReplacement, to: targetURL)
        try FileManager.default.setAttributes([.modificationDate: fixedDate], ofItemAtPath: targetURL.path)

        let c2 = ScanCounter()
        _ = try await scanner.scanFolder(url: dir, isRecursive: true, knownEntriesByPath: knownSame) { batch, _ in
            let r = (try? db.ingestScannedFiles(batch.map { ($0.url, $0.sample, nil) }))?.needsReview ?? 0
            await c2.add(batch.count, r)
        }
        let batchCount2 = await c2.count
        let statsNeedsReview = await c2.needsReview
        XCTAssertEqual(batchCount2, 1, "Same-size/same-mtime replacement with new inode must not be skipped")
        XCTAssertEqual(statsNeedsReview, 1)

        // 3. Previously offline file (isAvailable == false) -> MUST NOT be skipped even if size/mtime/inode match!
        let current = try XCTUnwrap(db.fetchLibraryItemSummaries(filter: .all).first(where: { $0.primaryLocation?.urlString == targetURL.standardizedFileURL.absoluteString }))
        let knownOffline = [
            targetURL.path: KnownLibraryScanEntry(
                fileSize: current.mediaItem.fileSizeBytes ?? 0,
                modifiedAt: current.mediaItem.modifiedAt,
                fileResourceIDHash: current.primaryLocation?.fileResourceIDHash,
                isAvailable: false
            )
        ]
        let c3 = ScanCounter()
        _ = try await scanner.scanFolder(url: dir, isRecursive: true, knownEntriesByPath: knownOffline) { batch, _ in
            await c3.add(batch.count)
        }
        let batchCount3 = await c3.count
        XCTAssertEqual(batchCount3, 1, "Previously offline file becoming available must not be skipped")
        try db.close()
    }
}
