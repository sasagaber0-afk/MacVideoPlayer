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
        XCTAssertEqual(try db.schemaVersionCount(), 1)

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
}
