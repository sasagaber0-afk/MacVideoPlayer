import CryptoKit
import Domain
import Foundation
import MediaServices
import Persistence
import XCTest

final class Phase8SmartTimelineTests: XCTestCase {
    private var projectRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private var corpusDir: URL {
        projectRoot.appendingPathComponent("Spike/TestCorpus", isDirectory: true)
    }

    func testTimelineZoomWindowMathAndLongLecturePrecision() {
        // 3-hour lecture (10,800 s) zoomed 4x centered at 3600 s
        let window = TimelineZoomWindow(zoomLevel: 4.0, centerSec: 3600, duration: 10_800)
        XCTAssertTrue(window.isZoomed)
        XCTAssertEqual(window.visibleDuration, 2700, accuracy: 0.001)
        XCTAssertEqual(window.visibleStartSec, 2250, accuracy: 0.001)
        XCTAssertEqual(window.visibleEndSec, 4950, accuracy: 0.001)
        XCTAssertEqual(window.normalizedX(forTime: 3600), 0.5, accuracy: 0.001)
        XCTAssertEqual(window.time(forNormalizedX: 0.5), 3600, accuracy: 0.001)
        XCTAssertTrue(window.contains(3600))
        XCTAssertFalse(window.contains(100))

        // Clamping at edges and out-of-range zoom
        let edgeWindow = TimelineZoomWindow(zoomLevel: 99.0, centerSec: 100, duration: 1000)
        XCTAssertEqual(edgeWindow.zoomLevel, TimelineZoomWindow.maxZoom, accuracy: 0.001)
        XCTAssertEqual(edgeWindow.visibleStartSec, 37.5, accuracy: 0.001)
        XCTAssertEqual(edgeWindow.visibleEndSec, 162.5, accuracy: 0.001)
    }

    func testTimelineMarkerClusteringAndFilterState() {
        let mediaID = UUID()
        let markers = [
            StudyTimelineMarker(id: "c1", mediaItemID: mediaID, recordID: UUID(), kind: .chapter, timestampSec: 10.0, title: "Intro"),
            StudyTimelineMarker(id: "n1", mediaItemID: mediaID, recordID: UUID(), kind: .note, timestampSec: 10.4, title: "GFR Note"),
            StudyTimelineMarker(id: "q1", mediaItemID: mediaID, recordID: UUID(), kind: .question, timestampSec: 10.8, title: "High Yield Q"),
            StudyTimelineMarker(id: "b1", mediaItemID: mediaID, recordID: UUID(), kind: .bookmark, timestampSec: 80.0, title: "Summary")
        ]

        let window = TimelineZoomWindow(zoomLevel: 1.0, centerSec: 50, duration: 100)
        let clusters = TimelineMarkerCluster.cluster(markers, in: window, trackWidth: 400, minSeparationPx: 12)
        XCTAssertEqual(clusters.count, 2)
        XCTAssertTrue(clusters[0].isCluster)
        XCTAssertEqual(clusters[0].count, 3)
        XCTAssertEqual(clusters[0].primaryKind, .question) // question > chapter > note priority
        XCTAssertFalse(clusters[1].isCluster)
        XCTAssertEqual(clusters[1].primaryKind, .bookmark)

        var filter = TimelineMarkerFilterState()
        filter.toggleKind(.note)
        XCTAssertFalse(filter.isVisible(markers[1]))
        XCTAssertTrue(filter.isVisible(markers[2]))
        filter.showMarkers = false
        XCTAssertFalse(filter.isVisible(markers[2]))
    }

    func testTimelineThumbnailServiceExtractionCachingEvictionAndMKVFallback() async throws {
        let mp4 = corpusDir.appendingPathComponent("sample_h264_aac.mp4")
        let mkv = corpusDir.appendingPathComponent("sample_multitrack.mkv")
        XCTAssertTrue(FileManager.default.fileExists(atPath: mp4.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: mkv.path))

        let cacheDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mvp_p8_thumbs_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: cacheDir) }

        let service = TimelineThumbnailService(
            cacheDirectory: cacheDir,
            policy: ThumbnailCachePolicy(maxDiskBytes: 256 * 1024, maxMemoryEntries: 8, maxImageWidth: 240, jpegQuality: 0.72)
        )

        // 1. Extract at two distinct timestamps
        let r1 = await service.thumbnail(
            for: mp4,
            at: 0.5,
            duration: 6.0,
            mediaIdentityKey: "media-1",
            contentFingerprint: "fp-1",
            fileSizeBytes: 1024,
            exact: true
        )
        let r2 = await service.thumbnail(
            for: mp4,
            at: 4.5,
            duration: 6.0,
            mediaIdentityKey: "media-1",
            contentFingerprint: "fp-1",
            fileSizeBytes: 1024,
            exact: true
        )
        guard case let .image(data1, _, w1, h1) = r1,
              case let .image(data2, _, _, _) = r2 else {
            return XCTFail("Expected valid JPEG thumbnail extraction for MP4")
        }
        XCTAssertGreaterThan(data1.count, 100)
        XCTAssertGreaterThan(w1, 0)
        XCTAssertGreaterThan(h1, 0)
        XCTAssertNotEqual(data1, data2, "Distinct timestamps should produce distinct thumbnail frames")

        // 2. Cache hit returns identical bytes
        let r1Cached = await service.thumbnail(
            for: mp4,
            at: 0.5,
            duration: 6.0,
            mediaIdentityKey: "media-1",
            contentFingerprint: "fp-1",
            fileSizeBytes: 1024,
            exact: true
        )
        if case let .image(data1Hit, _, _, _) = r1Cached {
            XCTAssertEqual(data1Hit, data1)
        } else {
            XCTFail("Expected cached thumbnail hit")
        }

        let statsBeforeClear = await service.cacheStats()
        XCTAssertGreaterThanOrEqual(statsBeforeClear.entryCount, 2)
        XCTAssertGreaterThan(statsBeforeClear.totalBytes, 0)

        // 3. Cancellation safety
        let cancelTask = Task {
            await service.thumbnail(
                for: mp4,
                at: 2.5,
                duration: 6.0,
                mediaIdentityKey: "media-1",
                contentFingerprint: "fp-1",
                fileSizeBytes: 1024,
                exact: true
            )
        }
        cancelTask.cancel()
        _ = await cancelTask.value

        // 4. MKV returns honest unsupportedFormat without hanging
        let mkvRes = await service.thumbnail(
            for: mkv,
            at: 1.0,
            duration: 5.0,
            mediaIdentityKey: "media-mkv",
            contentFingerprint: "fp-mkv",
            fileSizeBytes: 2048
        )
        if case .image = mkvRes {
            // If a future macOS adds AVFoundation MKV support that's also fine, otherwise verify unsupportedFormat
        } else if case .unsupportedFormat = mkvRes {
            // Expected honest fallback
        } else {
            XCTFail("Unexpected MKV result: \(mkvRes)")
        }

        // 5. Clear cache removes all files and resets stats
        let cleared = await service.clearAllCache()
        XCTAssertEqual(cleared.entryCount, 0)
        XCTAssertEqual(cleared.totalBytes, 0)
    }

    func testV8MigrationThumbnailCacheCRUDAndBackupCompatibility() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mvp_p8_db_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let dbURL = dir.appendingPathComponent("test_v8.sqlite")
        let db = try AppDatabase.openOnDisk(at: dbURL, createPreMigrationBackup: false)
        XCTAssertGreaterThanOrEqual(try db.schemaVersionCount(), 8)

        let e1 = ThumbnailCacheEntryRecord(
            cacheKey: "k1",
            mediaIdentityKey: "m1",
            contentFingerprint: "fp1",
            timestampSec: 1.0,
            fileName: "k1.jpg",
            byteSize: 500,
            width: 320,
            height: 180,
            lastAccessedAt: Date(timeIntervalSince1970: 100)
        )
        let e2 = ThumbnailCacheEntryRecord(
            cacheKey: "k2",
            mediaIdentityKey: "m1",
            contentFingerprint: "fp1",
            timestampSec: 5.0,
            fileName: "k2.jpg",
            byteSize: 600,
            width: 320,
            height: 180,
            lastAccessedAt: Date(timeIntervalSince1970: 200)
        )
        try db.upsertThumbnailCacheEntry(e1)
        try db.upsertThumbnailCacheEntry(e2)
        XCTAssertEqual(try db.fetchThumbnailCacheEntries(mediaIdentityKey: "m1").count, 2)

        let pruned = try db.pruneThumbnailCacheEntries(keepingMaxBytes: 700)
        XCTAssertEqual(pruned, ["k1.jpg"])
        let remaining = try db.fetchThumbnailCacheEntries(mediaIdentityKey: "m1")
        XCTAssertEqual(remaining.map(\.cacheKey), ["k2"])

        let backupURL = dir.appendingPathComponent("v8_backup.mvpbak")
        let manifest = try DatabaseBackupService.createBackup(from: db, destinationBundleURL: backupURL, appVersion: "0.8.0")
        XCTAssertGreaterThanOrEqual(manifest.schemaMigrationCount, 8)
        try db.close()

        let db2 = try AppDatabase.openOnDisk(at: dbURL, createPreMigrationBackup: false)
        try db2.clearThumbnailCacheEntries()
        XCTAssertEqual(try db2.fetchThumbnailCacheEntries(mediaIdentityKey: "m1").count, 0)
        try db2.close()

        _ = try DatabaseBackupService.restoreBackup(from: backupURL, to: dbURL)
        let db3 = try AppDatabase.openOnDisk(at: dbURL, createPreMigrationBackup: false)
        XCTAssertEqual(try db3.fetchThumbnailCacheEntries(mediaIdentityKey: "m1").count, 1)
        XCTAssertTrue(try db3.verifyIntegrity())
        try db3.close()
    }
}
