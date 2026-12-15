import Domain
import Foundation
import Persistence
import XCTest

final class Phase11CustomizationTests: XCTestCase {
    func testV10MigrationProfilesProtectionSkipRangesAndBackupCompatibility() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mvp_p11_db_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let dbURL = dir.appendingPathComponent("p11.sqlite")
        let db = try AppDatabase.openOnDisk(at: dbURL, createPreMigrationBackup: false)
        XCTAssertGreaterThanOrEqual(try db.schemaVersionCount(), 10)

        // 4 built-in profiles seeded and protected against deletion
        let builtIns = try db.fetchPlaybackProfiles()
        XCTAssertEqual(builtIns.count, 4)
        XCTAssertFalse(try db.deletePlaybackProfile(id: "builtin.cinema"))

        // Custom profile CRUD
        let custom = PlaybackProfileRecord(
            name: "Board Prep",
            isBuiltIn: false,
            playbackSpeed: 1.75,
            preservePitch: true,
            layoutMode: .standard,
            openStudyPanel: true,
            appearance: .oled,
            accentColor: .teal
        )
        try db.savePlaybackProfile(custom)
        XCTAssertEqual(try db.fetchPlaybackProfiles().count, 5)
        XCTAssertTrue(try db.deletePlaybackProfile(id: custom.id))
        XCTAssertEqual(try db.fetchPlaybackProfiles().count, 4)

        // Skip range validation & persistence
        try db.ingestScannedFiles([(
            url: URL(fileURLWithPath: "/tmp/p11_sample.mp4"),
            sample: MediaFingerprintSample(contentFingerprint: "fp-p11", fileSizeBytes: 1024, volumeUUID: "v1", fileResourceIDHash: "r-p11"),
            securityBookmarkData: nil
        )])
        let media = try XCTUnwrap(db.fetchLibraryItemSummaries(filter: .all).first?.mediaItem)
        let invalidSkip = MediaSkipRangeRecord(mediaItemID: media.id, introStartSec: 10, introEndSec: 5)
        XCTAssertNil(invalidSkip.introStartSec)

        let validSkip = MediaSkipRangeRecord(mediaItemID: media.id, introStartSec: 0, introEndSec: 12.5, outroStartSec: 50, outroEndSec: 60)
        try db.saveMediaSkipRange(validSkip)
        let fetchedSkip = try db.fetchMediaSkipRange(mediaItemID: media.id)
        XCTAssertEqual(fetchedSkip?.introEndSec, 12.5)
        XCTAssertEqual(fetchedSkip?.activeSkipTarget(at: 4.0)?.label, "Skip Intro")
        XCTAssertEqual(fetchedSkip?.activeSkipTarget(at: 55.0)?.label, "Skip Outro")

        // Backup & restore at v10
        let backupURL = dir.appendingPathComponent("p11.mvpbak")
        let manifest = try DatabaseBackupService.createBackup(from: db, destinationBundleURL: backupURL, appVersion: "0.11.0")
        XCTAssertGreaterThanOrEqual(manifest.schemaMigrationCount, 10)
        try db.close()

        _ = try DatabaseBackupService.restoreBackup(from: backupURL, to: dbURL)
        let db2 = try AppDatabase.openOnDisk(at: dbURL, createPreMigrationBackup: false)
        XCTAssertTrue(try db2.verifyIntegrity())
        XCTAssertEqual(try db2.fetchMediaSkipRange(mediaItemID: media.id)?.outroEndSec, 60)
        try db2.close()
    }

    func testShortcutConflictDetectionAndPreferencesBackwardCompatibility() throws {
        // Conflict detection
        var map: [ShortcutAction: CustomShortcutBinding] = [:]
        map[.playPause] = CustomShortcutBinding(key: "m", modifiers: [])
        let conflicts = ShortcutConflictDetector.conflicts(in: map)
        XCTAssertEqual(conflicts.count, 1)
        XCTAssertTrue(conflicts[0].actions.contains(.playPause))
        XCTAssertTrue(conflicts[0].actions.contains(.toggleMute))

        // Backward-compatible JSON decoding of legacy PlayerPreferences without Phase 11 keys
        let legacyJSON = """
        {
          "preferredPlaybackSpeed": 1.25,
          "preservePitch": true,
          "shortSeekInterval": 5,
          "longSeekInterval": 30,
          "defaultVolume": 0.8,
          "rememberVolume": true,
          "showRemainingTime": true,
          "autoHideControlsDelay": 3,
          "appearance": "dark",
          "doubleClickTogglesFullscreen": true,
          "resumePlaybackBehavior": true
        }
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(PlayerPreferences.self, from: legacyJSON)
        XCTAssertEqual(decoded.preferredPlaybackSpeed, 1.25)
        XCTAssertEqual(decoded.accentColor, .system)
        XCTAssertEqual(decoded.scrollWheelBehavior, .volume)
        XCTAssertFalse(decoded.globalShortcutsOptIn)
        XCTAssertTrue(decoded.mediaKeysEnabled)
    }
}
