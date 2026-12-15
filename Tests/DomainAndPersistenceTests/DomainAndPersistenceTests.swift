import Domain
import Foundation
import Persistence
import XCTest

final class DomainAndPersistenceTests: XCTestCase {
    func testTimecodeFormatting() {
        XCTAssertEqual(TimecodeFormatter.format(0), "00:00")
        XCTAssertEqual(TimecodeFormatter.format(65.9), "01:05")
        XCTAssertEqual(TimecodeFormatter.format(3661), "1:01:01")
        XCTAssertEqual(TimecodeFormatter.format(-5), "00:00")
        XCTAssertEqual(TimecodeFormatter.format(.nan), "00:00")
        XCTAssertEqual(TimecodeFormatter.remaining(current: 30, duration: 90), "-01:00")
    }

    func testPlaybackErrorDescriptions() {
        let err = PlaybackError.corruptMedia("unrecognized format")
        XCTAssertTrue(err.localizedDescription.contains("unrecognized format"))
        let perm = PlaybackError.permissionDenied("/tmp/locked.mp4")
        XCTAssertTrue(perm.localizedDescription.contains("/tmp/locked.mp4"))
    }

    func testGRDBMigrationsAndUpsertTransactions() throws {
        let db = try AppDatabase.makeInMemory()
        XCTAssertEqual(try db.schemaVersionCount(), 2)

        let session1 = RecentMediaSessionRecord(
            urlString: "file:///tmp/lecture1.mp4",
            title: "Lecture 1",
            lastPositionSeconds: 120.5,
            durationSeconds: 5220.0
        )
        try db.upsertRecentSession(session1)

        let updated = RecentMediaSessionRecord(
            urlString: "file:///tmp/lecture1.mp4",
            title: "Lecture 1 Updated",
            lastPositionSeconds: 345.0,
            durationSeconds: 5220.0
        )
        try db.upsertRecentSession(updated)

        let fetched = try db.fetchRecentSessions()
        XCTAssertEqual(fetched.count, 1)
        XCTAssertEqual(fetched.first?.title, "Lecture 1 Updated")
        XCTAssertEqual(fetched.first?.lastPositionSeconds, 345.0)
    }

    func testPreferencesPersistenceRoundTrip() throws {
        let db = try AppDatabase.makeInMemory()
        let initial = try db.loadPreferences()
        XCTAssertEqual(initial, PlayerPreferences())

        let updated = PlayerPreferences(
            preferredPlaybackSpeed: 1.5,
            preservePitch: false,
            shortSeekInterval: 10,
            longSeekInterval: 60,
            defaultVolume: 0.72,
            rememberVolume: true,
            showRemainingTime: false,
            autoHideControlsDelay: 5.0,
            appearance: .light,
            doubleClickTogglesFullscreen: false,
            resumePlaybackBehavior: false
        )
        try db.savePreferences(updated)
        XCTAssertEqual(try db.loadPreferences(), updated)
    }

    func testPlaybackSpeedPresetClampingAndFormatting() {
        XCTAssertEqual(PlaybackSpeedPreset.clamp(0.1), 0.25)
        XCTAssertEqual(PlaybackSpeedPreset.clamp(8.0), 4.0)
        XCTAssertEqual(PlaybackSpeedPreset.clamp(.nan), 1.0)
        XCTAssertEqual(PlaybackSpeedPreset.step(from: 1.0, delta: 0.05), 1.05)
        XCTAssertEqual(PlaybackSpeedPreset.format(1.0), "1.0×")
        XCTAssertEqual(PlaybackSpeedPreset.format(1.25), "1.25×")
    }

    func testPlaybackQueueRepeatAndShuffleStateMachine() {
        let items = (1...3).map {
            QueueItem(url: URL(fileURLWithPath: "/tmp/vid\($0).mp4"), title: "Video \($0)", duration: 60)
        }
        var q = PlaybackQueueState(items: items, currentIndex: 0, repeatMode: .off, isShuffleEnabled: false)
        XCTAssertTrue(q.hasNext)
        XCTAssertFalse(q.hasPrevious)
        XCTAssertEqual(q.advanceNext(manual: true)?.title, "Video 2")
        XCTAssertEqual(q.advanceNext(manual: true)?.title, "Video 3")
        XCTAssertFalse(q.hasNext)
        XCTAssertNil(q.advanceNext(manual: true))

        q.repeatMode = .all
        XCTAssertEqual(q.advanceNext(manual: true)?.title, "Video 1")
        XCTAssertEqual(q.advancePrevious()?.title, "Video 3")

        q.repeatMode = .one
        XCTAssertEqual(q.advanceNext(manual: false)?.title, "Video 3")

        q.repeatMode = .off
        q.isShuffleEnabled = true
        let picked = q.advanceNext(manual: true, randomIndex: { _ in 0 })
        XCTAssertEqual(picked?.title, "Video 1")

        q.remove(at: 0)
        XCTAssertEqual(q.items.count, 2)
    }

    func testM3UPlaylistParserAndResumePolicy() {
        let m3u = """
        #EXTM3U
        #EXTINF:125,Part 1 - Glomerulonephritis
        01_intro.mp4

        #EXTINF:240,Part 2 - Nephrotic Syndrome
        /Volumes/Study/02_nephrotic.mkv
        https://example.com/blocked_in_phase2.m3u8
        file:///tmp/03_review.mp4
        """
        let baseDir = URL(fileURLWithPath: "/Users/student/Lectures", isDirectory: true)
        let parsed = M3UPlaylistParser.parse(contents: m3u, baseDirectory: baseDir)
        XCTAssertEqual(parsed.count, 3)
        XCTAssertEqual(parsed[0].title, "Part 1 - Glomerulonephritis")
        XCTAssertEqual(parsed[0].duration, 125)
        XCTAssertEqual(parsed[0].url.path, "/Users/student/Lectures/01_intro.mp4")
        XCTAssertEqual(parsed[1].url.path, "/Volumes/Study/02_nephrotic.mkv")
        XCTAssertEqual(parsed[2].url.path, "/tmp/03_review.mp4")

        XCTAssertFalse(ResumePositionPolicy.shouldResume(position: 4.9, duration: 100))
        XCTAssertTrue(ResumePositionPolicy.shouldResume(position: 25.0, duration: 100))
        XCTAssertFalse(ResumePositionPolicy.shouldResume(position: 96.0, duration: 100))
    }
}
