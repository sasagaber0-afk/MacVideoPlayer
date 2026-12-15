import CryptoKit
import Domain
import Foundation
import MediaServices
import Persistence
import XCTest

final class Phase9MediaLibraryTests: XCTestCase {
    private var projectRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private var corpusDir: URL {
        projectRoot.appendingPathComponent("Spike/TestCorpus", isDirectory: true)
    }

    private func sha256(_ url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    func testV9MigrationScannerOfflineDuplicateReportingAndSafeLibraryRemoval() async throws {
        let srcMP4 = corpusDir.appendingPathComponent("sample_h264_aac.mp4")
        XCTAssertTrue(FileManager.default.fileExists(atPath: srcMP4.path))

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mvp_p9_lib_\(UUID().uuidString)", isDirectory: true)
        let folderA = dir.appendingPathComponent("Lectures/Nephrology", isDirectory: true)
        let folderB = dir.appendingPathComponent("Lectures/Archive", isDirectory: true)
        try FileManager.default.createDirectory(at: folderA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folderB, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let copy1 = folderA.appendingPathComponent("Lecture01.mp4")
        let copy2 = folderB.appendingPathComponent("Lecture01_Copy.mp4")
        try FileManager.default.copyItem(at: srcMP4, to: copy1)
        try FileManager.default.copyItem(at: srcMP4, to: copy2)
        let origSHA = try sha256(copy1)

        let dbURL = dir.appendingPathComponent("p9.sqlite")
        let db = try AppDatabase.openOnDisk(at: dbURL, createPreMigrationBackup: false)
        XCTAssertGreaterThanOrEqual(try db.schemaVersionCount(), 9)

        let rootWatch = dir.appendingPathComponent("Lectures", isDirectory: true)
        let folderRec = WatchedFolderRecord(displayName: "Lectures", path: rootWatch.path, isRecursive: true)
        try db.upsertWatchedFolder(folderRec)

        let scanner = MediaLibraryScanner()
        let result1 = try await scanner.scanFolder(url: rootWatch, isRecursive: true) { batch, _ in
            let payload = batch.map { ($0.url, $0.sample, Data?.none) }
            _ = try? db.ingestScannedFiles(payload)
        }
        XCTAssertFalse(result1.wasCancelled)
        XCTAssertEqual(result1.scannedFiles, 2)

        // Two copies must remain distinct MediaItemRecords (no silent merge on partial fingerprint)
        let allItems = try db.fetchLibraryItemSummaries(filter: .all)
        XCTAssertEqual(allItems.count, 2)

        // Duplicate reporting detects both copies without deleting files
        let dupGroups = try db.fetchDuplicateMediaGroups()
        XCTAssertEqual(dupGroups.count, 1)
        XCTAssertEqual(dupGroups[0].items.count, 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: copy1.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: copy2.path))

        // Offline marking when a file disappears from disk
        try FileManager.default.removeItem(at: copy2)
        let result2 = try await scanner.scanFolder(url: rootWatch, isRecursive: true) { batch, _ in
            let payload = batch.map { ($0.url, $0.sample, Data?.none) }
            _ = try? db.ingestScannedFiles(payload)
        }
        let markedOffline = try db.markMissingLocationsOffline(
            underFolderPath: rootWatch.path,
            presentFilePaths: result2.presentFilePaths
        )
        XCTAssertEqual(markedOffline, 1)
        let offlineItems = try db.fetchLibraryItemSummaries(filter: .offline)
        XCTAssertEqual(offlineItems.count, 1)

        // Safe remove-from-library keeps disk file & study notes intact
        let keptItem = try XCTUnwrap(allItems.first(where: { $0.primaryLocation?.urlString.hasSuffix("/Lecture01.mp4") == true }))
        try db.saveNote(StudyNote(mediaItemID: keptItem.id, timestampSec: 1.0, title: "Preserved Note", bodyMarkdown: "Keep me"))
        try db.removeMediaFromLibrary(mediaItemID: keptItem.id)
        XCTAssertTrue(FileManager.default.fileExists(atPath: copy1.path))
        XCTAssertEqual(try sha256(copy1), origSHA)
        XCTAssertEqual(try db.fetchNotes(mediaItemID: keptItem.id).count, 1)

        // Backup & restore compatibility at v9
        let backupURL = dir.appendingPathComponent("p9_backup.mvpbak")
        let manifest = try DatabaseBackupService.createBackup(from: db, destinationBundleURL: backupURL, appVersion: "0.9.0")
        XCTAssertGreaterThanOrEqual(manifest.schemaMigrationCount, 9)
        try db.close()

        _ = try DatabaseBackupService.restoreBackup(from: backupURL, to: dbURL)
        let db2 = try AppDatabase.openOnDisk(at: dbURL, createPreMigrationBackup: false)
        XCTAssertTrue(try db2.verifyIntegrity())
        try db2.close()
    }

    func testCoursesSubjectsCollectionsPlaylistsFavoritesAndContinueWatching() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mvp_p9_org_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let db = try AppDatabase.openOnDisk(at: dir.appendingPathComponent("org.sqlite"), createPreMigrationBackup: false)
        let itemID = UUID()
        try db.ingestScannedFiles([(
            url: URL(fileURLWithPath: "/tmp/nonexistent_demo_lecture.mp4"),
            sample: MediaFingerprintSample(contentFingerprint: "fp-demo", fileSizeBytes: 1024, volumeUUID: "v1", fileResourceIDHash: "r1"),
            securityBookmarkData: nil
        )])
        let items = try db.fetchLibraryItemSummaries(filter: .all)
        let realID = try XCTUnwrap(items.first?.id)
        XCTAssertNotEqual(itemID, realID)

        // Courses -> Subjects -> Lectures
        let course = LibraryCollectionRecord(name: "Internal Medicine", kind: .course)
        let subject = LibraryCollectionRecord(name: "Nephrology", kind: .subject, parentID: course.id)
        let playlist = LibraryCollectionRecord(name: "Exam Review", kind: .playlist)
        try db.saveLibraryCollection(course)
        try db.saveLibraryCollection(subject)
        try db.saveLibraryCollection(playlist)
        try db.addMedia(realID, toCollection: subject.id)
        try db.addMedia(realID, toCollection: playlist.id)

        let subjectItems = try db.fetchLibraryItemSummaries(collectionID: subject.id)
        XCTAssertEqual(subjectItems.count, 1)
        XCTAssertEqual(subjectItems[0].collectionIDs.count, 2)

        // Favorites & Continue Watching
        try db.setMediaFavorite(mediaItemID: realID, isFavorite: true)
        XCTAssertEqual(try db.fetchLibraryItemSummaries(filter: .favorites).count, 1)

        try db.saveResumePosition(ResumePositionRecord(mediaItemID: realID, positionSec: 45, durationSec: 120, isCompleted: false))
        let cw = try db.fetchLibraryItemSummaries(filter: .continueWatching)
        XCTAssertEqual(cw.count, 1)
        XCTAssertTrue(cw[0].isContinueWatching)
        try db.close()
    }

    func testLargeLibrary3000ItemsPerformance() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mvp_p9_3k_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let db = try AppDatabase.openOnDisk(at: dir.appendingPathComponent("3k.sqlite"), createPreMigrationBackup: false)
        var batch: [(url: URL, sample: MediaFingerprintSample, securityBookmarkData: Data?)] = []
        batch.reserveCapacity(3000)
        for i in 0..<3000 {
            let url = URL(fileURLWithPath: "/tmp/synthetic_lib/Course_\(i % 12)/Lecture_\(i).mp4")
            let sample = MediaFingerprintSample(
                contentFingerprint: "fp-\(i % 2950)",
                fileSizeBytes: Int64(1_000_000 + (i % 2950) * 1024),
                volumeUUID: "vol-synth",
                fileResourceIDHash: "res-\(i)"
            )
            batch.append((url: url, sample: sample, securityBookmarkData: nil))
        }

        let t0 = DispatchTime.now().uptimeNanoseconds
        let ingest = try db.ingestScannedFiles(batch)
        let t1 = DispatchTime.now().uptimeNanoseconds
        XCTAssertEqual(ingest.discovered, 3000)

        let fetchedAll = try db.fetchLibraryItemSummaries(filter: .all, sort: .titleAscending, limit: 3000)
        let t2 = DispatchTime.now().uptimeNanoseconds
        XCTAssertEqual(fetchedAll.count, 3000)

        let searchRes = try db.fetchLibraryItemSummaries(filter: .all, searchQuery: "Lecture_249", sort: .fileSizeDescending)
        let t3 = DispatchTime.now().uptimeNanoseconds
        XCTAssertGreaterThanOrEqual(searchRes.count, 1)

        let dupGroups = try db.fetchDuplicateMediaGroups()
        let t4 = DispatchTime.now().uptimeNanoseconds
        XCTAssertEqual(dupGroups.count, 50)

        let ingestMs = Double(t1 - t0) / 1_000_000
        let fetch3kMs = Double(t2 - t1) / 1_000_000
        let searchMs = Double(t3 - t2) / 1_000_000
        let dupMs = Double(t4 - t3) / 1_000_000

        XCTAssertLessThan(fetch3kMs, 500)
        XCTAssertLessThan(searchMs, 250)

        try? FileManager.default.createDirectory(atPath: "/tmp/macvideoplayer-evidence/phase-09", withIntermediateDirectories: true)
        let line = String(
            format: "Library3kPerf: ingestMs=%.2f fetch3kMs=%.2f searchMs=%.2f dupMs=%.2f dupGroups=%d\n",
            ingestMs, fetch3kMs, searchMs, dupMs, dupGroups.count
        )
        try? line.write(toFile: "/tmp/macvideoplayer-evidence/phase-09/library-3k-perf.txt", atomically: true, encoding: .utf8)
        try db.close()
    }
}
