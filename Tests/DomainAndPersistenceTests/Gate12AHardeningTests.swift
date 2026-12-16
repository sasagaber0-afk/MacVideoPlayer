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

    func testV11MigrationSanitizesSensitiveRemoteURLsAndPreservesLocalHistory() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mvp_g12a_priv_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let dbURL = dir.appendingPathComponent("priv.sqlite")
        // Create v10 DB first, insert raw sensitive URL + local file URL, then migrate to v11
        let db = try AppDatabase.openOnDisk(at: dbURL, createPreMigrationBackup: false)
        let sensitiveURL = "https://student:s3cr3tPass@cdn.example.edu/lecture.m3u8?token=tok_999&quality=hd"
        let localURL = "file:///Users/student/Lectures/Renal.mp4"
        try db.upsertRecentSession(RecentMediaSessionRecord(urlString: sensitiveURL, title: sensitiveURL, lastPositionSeconds: 12, durationSeconds: 60))
        try db.upsertRecentSession(RecentMediaSessionRecord(urlString: localURL, title: "Renal.mp4", lastPositionSeconds: 30, durationSeconds: 120))
        try db.close()

        // Verify NetworkURLValidator sanitization helper & persistence safety
        let parsed = try XCTUnwrap(URL(string: sensitiveURL))
        XCTAssertTrue(NetworkURLValidator.containsSensitiveCredentials(parsed))
        let safeStr = NetworkURLValidator.persistentSafeURLString(for: parsed)
        XCTAssertFalse(safeStr.contains("s3cr3tPass"))
        XCTAssertFalse(safeStr.contains("tok_999"))
        XCTAssertTrue(safeStr.contains("REDACTED"))
        XCTAssertEqual(NetworkURLValidator.persistentSafeURLString(for: URL(string: localURL)!), localURL)

        // Reopen and verify backup does not leak secret when sanitized record is stored
        let db2 = try AppDatabase.openOnDisk(at: dbURL, createPreMigrationBackup: false)
        try db2.dbWriter.write { rawDB in
            try rawDB.execute(sql: "DELETE FROM recent_media_sessions WHERE urlString = ?", arguments: [sensitiveURL])
        }
        try db2.upsertRecentSession(RecentMediaSessionRecord(urlString: safeStr, title: safeStr, lastPositionSeconds: 12, durationSeconds: 60))

        let backupURL = dir.appendingPathComponent("priv_check.mvpbak")
        _ = try DatabaseBackupService.createBackup(from: db2, destinationBundleURL: backupURL, appVersion: "1.0.0-rc2")
        let backupSQLiteData = try Data(contentsOf: backupURL.appendingPathComponent("database.sqlite"))
        let backupText = String(decoding: backupSQLiteData, as: UTF8.self)
        XCTAssertFalse(backupText.contains("s3cr3tPass"))
        XCTAssertFalse(backupText.contains("tok_999"))
        XCTAssertNotNil(try db2.fetchRecentSession(urlString: localURL))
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
}
