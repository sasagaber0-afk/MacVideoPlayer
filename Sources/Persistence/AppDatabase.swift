import Domain
import Foundation
import GRDB

public struct RecentMediaSessionRecord: Codable, FetchableRecord, PersistableRecord, Sendable, Equatable {
    public static let databaseTableName = "recent_media_sessions"

    public var id: String
    public var urlString: String
    public var title: String
    public var lastPositionSeconds: Double
    public var durationSeconds: Double
    public var lastOpenedAt: Date
    public var securityBookmarkData: Data?

    public init(
        id: String = UUID().uuidString,
        urlString: String,
        title: String,
        lastPositionSeconds: Double = 0,
        durationSeconds: Double = 0,
        lastOpenedAt: Date = Date(),
        securityBookmarkData: Data? = nil
    ) {
        self.id = id
        self.urlString = urlString
        self.title = title
        self.lastPositionSeconds = lastPositionSeconds
        self.durationSeconds = durationSeconds
        self.lastOpenedAt = lastOpenedAt
        self.securityBookmarkData = securityBookmarkData
    }
}

public final class AppDatabase: @unchecked Sendable {
    public let dbWriter: any DatabaseWriter

    public init(_ dbWriter: any DatabaseWriter) throws {
        self.dbWriter = dbWriter
        try Self.migrator.migrate(dbWriter)
    }

    public static func openOnDisk(at url: URL) throws -> AppDatabase {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var config = Configuration()
        config.prepareDatabase { db in
            try db.execute(sql: "PRAGMA foreign_keys = ON")
        }
        let pool = try DatabasePool(path: url.path, configuration: config)
        return try AppDatabase(pool)
    }

    public static func makeInMemory() throws -> AppDatabase {
        var config = Configuration()
        config.prepareDatabase { db in
            try db.execute(sql: "PRAGMA foreign_keys = ON")
        }
        let queue = try DatabaseQueue(configuration: config)
        return try AppDatabase(queue)
    }

    public static var defaultDatabaseURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return appSupport
            .appendingPathComponent("MacVideoPlayer", isDirectory: true)
            .appendingPathComponent("macvideoplayer.sqlite")
    }

    private static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        #if DEBUG
        migrator.eraseDatabaseOnSchemaChange = false
        #endif

        migrator.registerMigration("v1_phase1_foundation") { db in
            try db.create(table: "app_metadata") { t in
                t.column("key", .text).primaryKey()
                t.column("value", .text).notNull()
                t.column("updatedAt", .datetime).notNull()
            }

            try db.create(table: "recent_media_sessions") { t in
                t.column("id", .text).primaryKey()
                t.column("urlString", .text).notNull().unique()
                t.column("title", .text).notNull()
                t.column("lastPositionSeconds", .double).notNull().defaults(to: 0)
                t.column("durationSeconds", .double).notNull().defaults(to: 0)
                t.column("lastOpenedAt", .datetime).notNull()
                t.column("securityBookmarkData", .blob)
            }

            try db.create(
                index: "idx_recent_media_sessions_last_opened",
                on: "recent_media_sessions",
                columns: ["lastOpenedAt"]
            )
        }

        migrator.registerMigration("v2_phase2_preferences") { db in
            let existingCount = try Int.fetchOne(
                db,
                sql: "SELECT COUNT(*) FROM app_metadata WHERE key = ?",
                arguments: ["player_preferences_v1"]
            ) ?? 0
            if existingCount == 0 {
                let data = try JSONEncoder().encode(PlayerPreferences())
                let json = String(decoding: data, as: UTF8.self)
                try db.execute(
                    sql: "INSERT INTO app_metadata (key, value, updatedAt) VALUES (?, ?, ?)",
                    arguments: ["player_preferences_v1", json, Date()]
                )
            }
        }

        return migrator
    }

    public func upsertRecentSession(_ record: RecentMediaSessionRecord) throws {
        try dbWriter.write { db in
            if var existing = try RecentMediaSessionRecord
                .filter(Column("urlString") == record.urlString)
                .fetchOne(db) {
                existing.title = record.title
                existing.lastPositionSeconds = record.lastPositionSeconds
                existing.durationSeconds = record.durationSeconds
                existing.lastOpenedAt = record.lastOpenedAt
                if let bookmark = record.securityBookmarkData {
                    existing.securityBookmarkData = bookmark
                }
                try existing.update(db)
            } else {
                try record.insert(db)
            }
        }
    }

    public func fetchRecentSession(urlString: String) throws -> RecentMediaSessionRecord? {
        try dbWriter.read { db in
            try RecentMediaSessionRecord
                .filter(Column("urlString") == urlString)
                .fetchOne(db)
        }
    }

    public func fetchRecentSessions(limit: Int = 20) throws -> [RecentMediaSessionRecord] {
        try dbWriter.read { db in
            try RecentMediaSessionRecord
                .order(Column("lastOpenedAt").desc)
                .limit(limit)
                .fetchAll(db)
        }
    }

    public func loadPreferences() throws -> PlayerPreferences {
        try dbWriter.read { db in
            guard let json = try String.fetchOne(
                db,
                sql: "SELECT value FROM app_metadata WHERE key = ?",
                arguments: ["player_preferences_v1"]
            ),
                  let data = json.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode(PlayerPreferences.self, from: data) else {
                return PlayerPreferences()
            }
            return decoded
        }
    }

    public func savePreferences(_ preferences: PlayerPreferences) throws {
        let encoded = try JSONEncoder().encode(preferences)
        let json = String(decoding: encoded, as: UTF8.self)
        try dbWriter.write { db in
            try db.execute(
                sql: """
                INSERT INTO app_metadata (key, value, updatedAt) VALUES (?, ?, ?)
                ON CONFLICT(key) DO UPDATE SET value = excluded.value, updatedAt = excluded.updatedAt
                """,
                arguments: ["player_preferences_v1", json, Date()]
            )
        }
    }

    public func schemaVersionCount() throws -> Int {
        try dbWriter.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM grdb_migrations") ?? 0
        }
    }
}
