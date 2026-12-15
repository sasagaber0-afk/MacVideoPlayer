import Domain
import Foundation
import GRDB

public extension AppDatabase {
    func fetchPlaybackProfiles() throws -> [PlaybackProfileRecord] {
        try dbWriter.read { db in
            let rows = try Row.fetchAll(
                db,
                sql: "SELECT payloadJSON FROM playback_profiles ORDER BY isBuiltIn DESC, name COLLATE NOCASE ASC"
            )
            let decoder = JSONDecoder()
            return rows.compactMap { row in
                guard let json: String = row["payloadJSON"],
                      let data = json.data(using: .utf8) else { return nil }
                return try? decoder.decode(PlaybackProfileRecord.self, from: data)
            }
        }
    }

    func savePlaybackProfile(_ profile: PlaybackProfileRecord) throws {
        let data = try JSONEncoder().encode(profile)
        guard let json = String(data: data, encoding: .utf8) else { return }
        try dbWriter.write { db in
            try db.execute(
                sql: """
                INSERT INTO playback_profiles (id, name, isBuiltIn, payloadJSON, createdAt, updatedAt)
                VALUES (?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    name = excluded.name,
                    payloadJSON = excluded.payloadJSON,
                    updatedAt = excluded.updatedAt
                """,
                arguments: [profile.id, profile.name, profile.isBuiltIn, json, profile.createdAt, profile.updatedAt]
            )
        }
    }

    @discardableResult
    func deletePlaybackProfile(id: String) throws -> Bool {
        try dbWriter.write { db in
            try db.execute(
                sql: "DELETE FROM playback_profiles WHERE id = ? AND isBuiltIn = 0",
                arguments: [id]
            )
            return db.changesCount > 0
        }
    }

    func restoreBuiltInPlaybackProfiles() throws {
        let encoder = JSONEncoder()
        let now = Date()
        try dbWriter.write { db in
            for profile in PlaybackProfileRecord.builtInProfiles {
                let data = try encoder.encode(profile)
                guard let json = String(data: data, encoding: .utf8) else { continue }
                try db.execute(
                    sql: """
                    INSERT INTO playback_profiles (id, name, isBuiltIn, payloadJSON, createdAt, updatedAt)
                    VALUES (?, ?, 1, ?, ?, ?)
                    ON CONFLICT(id) DO UPDATE SET
                        name = excluded.name,
                        payloadJSON = excluded.payloadJSON,
                        updatedAt = excluded.updatedAt
                    """,
                    arguments: [profile.id, profile.name, json, now, now]
                )
            }
        }
    }

    func fetchMediaSkipRange(mediaItemID: UUID) throws -> MediaSkipRangeRecord? {
        try dbWriter.read { db in
            guard let row = try Row.fetchOne(
                db,
                sql: "SELECT * FROM media_skip_ranges WHERE mediaItemID = ?",
                arguments: [mediaItemID.uuidString]
            ) else { return nil }
            return MediaSkipRangeRecord(
                mediaItemID: mediaItemID,
                introStartSec: row["introStartSec"],
                introEndSec: row["introEndSec"],
                outroStartSec: row["outroStartSec"],
                outroEndSec: row["outroEndSec"],
                updatedAt: row["updatedAt"]
            )
        }
    }

    func saveMediaSkipRange(_ range: MediaSkipRangeRecord) throws {
        try dbWriter.write { db in
            try db.execute(
                sql: """
                INSERT INTO media_skip_ranges (
                    mediaItemID, introStartSec, introEndSec, outroStartSec, outroEndSec, updatedAt
                ) VALUES (?, ?, ?, ?, ?, ?)
                ON CONFLICT(mediaItemID) DO UPDATE SET
                    introStartSec = excluded.introStartSec,
                    introEndSec = excluded.introEndSec,
                    outroStartSec = excluded.outroStartSec,
                    outroEndSec = excluded.outroEndSec,
                    updatedAt = excluded.updatedAt
                """,
                arguments: [
                    range.mediaItemID.uuidString,
                    range.introStartSec,
                    range.introEndSec,
                    range.outroStartSec,
                    range.outroEndSec,
                    range.updatedAt
                ]
            )
        }
    }

    func deleteMediaSkipRange(mediaItemID: UUID) throws {
        try dbWriter.write { db in
            try db.execute(
                sql: "DELETE FROM media_skip_ranges WHERE mediaItemID = ?",
                arguments: [mediaItemID.uuidString]
            )
        }
    }
}
