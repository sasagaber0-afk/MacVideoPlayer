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

    /// - Parameter migrateUpTo: Stops after the named migration. Used only by migration-upgrade tests
    ///   to build a genuine older-schema database before reopening it with the full migrator.
    public init(_ dbWriter: any DatabaseWriter, migrateUpTo target: String? = nil) throws {
        self.dbWriter = dbWriter
        if let target {
            try Self.migrator.migrate(dbWriter, upTo: target)
        } else {
            try Self.migrator.migrate(dbWriter)
        }
    }

    public static func openOnDisk(at url: URL, migrateUpTo target: String? = nil) throws -> AppDatabase {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var config = Configuration()
        config.prepareDatabase { db in
            try db.execute(sql: "PRAGMA foreign_keys = ON")
        }
        let pool = try DatabasePool(path: url.path, configuration: config)
        return try AppDatabase(pool, migrateUpTo: target)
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

        migrator.registerMigration("v3_phase3_track_preferences") { db in
            // Structured, queryable per-media track/sync preferences. Additive only: Phase 1/2 tables
            // and the Phase 2 preferences row are untouched.
            try db.create(table: "media_track_preferences") { t in
                t.column("mediaKey", .text).primaryKey()
                t.column("fileSize", .integer)
                t.column("audioMode", .text).notNull().defaults(to: "default")
                t.column("audioLanguage", .text)
                t.column("audioTitle", .text)
                t.column("audioCodec", .text)
                t.column("audioChannels", .integer)
                t.column("audioOrdinal", .integer).notNull().defaults(to: 0)
                t.column("subtitleMode", .text).notNull().defaults(to: "default")
                t.column("subtitleLanguage", .text)
                t.column("subtitleTitle", .text)
                t.column("subtitleCodec", .text)
                t.column("subtitleOrdinal", .integer).notNull().defaults(to: 0)
                t.column("externalSubtitlePath", .text)
                t.column("externalSubtitleBookmark", .blob)
                t.column("subtitlesEnabled", .boolean).notNull().defaults(to: true)
                t.column("audioDelayMs", .integer).notNull().defaults(to: 0)
                t.column("subtitleDelayMs", .integer).notNull().defaults(to: 0)
                t.column("updatedAt", .datetime).notNull()
            }
            try db.create(index: "idx_media_track_preferences_updated", on: "media_track_preferences", columns: ["updatedAt"])
        }

        migrator.registerMigration("v4_phase4_subtitle_studio") { db in
            try db.create(table: "subtitle_presets") { t in
                t.column("id", .text).primaryKey()
                t.column("name", .text).notNull()
                t.column("isBuiltIn", .boolean).notNull().defaults(to: false)
                t.column("styleJSON", .text).notNull()
                t.column("updatedAt", .datetime).notNull()
            }

            try db.create(table: "video_subtitle_styles") { t in
                t.column("mediaKey", .text).primaryKey()
                t.column("presetID", .text)
                t.column("styleJSON", .text).notNull()
                t.column("secondaryVerticalPos", .integer).notNull().defaults(to: 8)
                t.column("updatedAt", .datetime).notNull()
            }

            for preset in SubtitlePreset.builtInPresets {
                let data = try JSONEncoder().encode(preset.style)
                let json = String(decoding: data, as: UTF8.self)
                try db.execute(
                    sql: "INSERT INTO subtitle_presets (id, name, isBuiltIn, styleJSON, updatedAt) VALUES (?, ?, ?, ?, ?)",
                    arguments: [preset.id, preset.name, true, json, preset.updatedAt]
                )
            }
        }

        migrator.registerMigration("v5_phase5_audio_video_studio") { db in
            try db.create(table: "video_presets") { t in
                t.column("id", .text).primaryKey()
                t.column("name", .text).notNull()
                t.column("isBuiltIn", .boolean).notNull().defaults(to: false)
                t.column("stateJSON", .text).notNull()
                t.column("updatedAt", .datetime).notNull()
            }

            try db.create(table: "video_studio_preferences") { t in
                t.column("mediaKey", .text).primaryKey()
                t.column("presetID", .text)
                t.column("stateJSON", .text).notNull()
                t.column("updatedAt", .datetime).notNull()
            }

            try db.create(table: "audio_presets") { t in
                t.column("id", .text).primaryKey()
                t.column("name", .text).notNull()
                t.column("isBuiltIn", .boolean).notNull().defaults(to: false)
                t.column("stateJSON", .text).notNull()
                t.column("updatedAt", .datetime).notNull()
            }

            try db.create(table: "audio_studio_preferences") { t in
                t.column("mediaKey", .text).primaryKey()
                t.column("presetID", .text)
                t.column("stateJSON", .text).notNull()
                t.column("updatedAt", .datetime).notNull()
            }

            for preset in VideoPreset.builtInPresets {
                let data = try JSONEncoder().encode(preset.state)
                let json = String(decoding: data, as: UTF8.self)
                try db.execute(
                    sql: "INSERT INTO video_presets (id, name, isBuiltIn, stateJSON, updatedAt) VALUES (?, ?, 1, ?, ?)",
                    arguments: [preset.id, preset.name, json, preset.updatedAt]
                )
            }

            for preset in AudioPreset.builtInPresets {
                let data = try JSONEncoder().encode(preset.state)
                let json = String(decoding: data, as: UTF8.self)
                try db.execute(
                    sql: "INSERT INTO audio_presets (id, name, isBuiltIn, stateJSON, updatedAt) VALUES (?, ?, 1, ?, ?)",
                    arguments: [preset.id, preset.name, json, preset.updatedAt]
                )
            }
        }

        return migrator
    }

    // MARK: - Per-media track preferences (Phase 3)

    public func saveTrackPreference(_ pref: MediaTrackPreference) throws {
        if pref.isDefault {
            try deleteTrackPreference(mediaKey: pref.mediaKey)
            return
        }
        var audioMode = "default"
        var aFP: TrackFingerprint?
        switch pref.audio {
        case .engineDefault: audioMode = "default"
        case .off: audioMode = "off"
        case let .track(fp): audioMode = "track"; aFP = fp
        }
        var subMode = "default"
        var sFP: TrackFingerprint?
        var ext: ExternalSubtitleRef?
        switch pref.subtitle {
        case .engineDefault: subMode = "default"
        case .off: subMode = "off"
        case let .embedded(fp): subMode = "embedded"; sFP = fp
        case let .external(ref): subMode = "external"; ext = ref
        }
        try dbWriter.write { db in
            try db.execute(
                sql: """
                INSERT INTO media_track_preferences (
                    mediaKey, fileSize, audioMode, audioLanguage, audioTitle, audioCodec, audioChannels, audioOrdinal,
                    subtitleMode, subtitleLanguage, subtitleTitle, subtitleCodec, subtitleOrdinal,
                    externalSubtitlePath, externalSubtitleBookmark, subtitlesEnabled, audioDelayMs, subtitleDelayMs, updatedAt
                ) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
                ON CONFLICT(mediaKey) DO UPDATE SET
                    fileSize=excluded.fileSize, audioMode=excluded.audioMode, audioLanguage=excluded.audioLanguage,
                    audioTitle=excluded.audioTitle, audioCodec=excluded.audioCodec, audioChannels=excluded.audioChannels,
                    audioOrdinal=excluded.audioOrdinal, subtitleMode=excluded.subtitleMode,
                    subtitleLanguage=excluded.subtitleLanguage, subtitleTitle=excluded.subtitleTitle,
                    subtitleCodec=excluded.subtitleCodec, subtitleOrdinal=excluded.subtitleOrdinal,
                    externalSubtitlePath=excluded.externalSubtitlePath, externalSubtitleBookmark=excluded.externalSubtitleBookmark,
                    subtitlesEnabled=excluded.subtitlesEnabled, audioDelayMs=excluded.audioDelayMs,
                    subtitleDelayMs=excluded.subtitleDelayMs, updatedAt=excluded.updatedAt
                """,
                arguments: [
                    pref.mediaKey, pref.fileSize, audioMode, aFP?.language, aFP?.title, aFP?.codec, aFP?.channelCount, aFP?.ordinal ?? 0,
                    subMode, sFP?.language, sFP?.title, sFP?.codec, sFP?.ordinal ?? 0,
                    ext?.path, ext?.bookmark, pref.subtitlesEnabled,
                    Int((SyncDelay.normalize(pref.audioDelay) * 1000).rounded()),
                    Int((SyncDelay.normalize(pref.subtitleDelay) * 1000).rounded()),
                    pref.updatedAt
                ]
            )
        }
    }

    public func fetchTrackPreference(mediaKey: String) throws -> MediaTrackPreference? {
        try dbWriter.read { db in
            guard let row = try Row.fetchOne(db, sql: "SELECT * FROM media_track_preferences WHERE mediaKey = ?", arguments: [mediaKey]) else {
                return nil
            }
            func fp(_ kind: TrackKind, _ prefix: String) -> TrackFingerprint {
                TrackFingerprint(
                    kind: kind,
                    language: row[prefix + "Language"], title: row[prefix + "Title"], codec: row[prefix + "Codec"],
                    channelCount: kind == .audio ? row["audioChannels"] : nil,
                    ordinal: row[prefix + "Ordinal"] ?? 0
                )
            }
            let audio: AudioTrackChoice
            switch (row["audioMode"] as String?) ?? "default" {
            case "track": audio = .track(fp(.audio, "audio"))
            case "off": audio = .off
            default: audio = .engineDefault
            }
            let subtitle: SubtitleTrackChoice
            switch (row["subtitleMode"] as String?) ?? "default" {
            case "embedded": subtitle = .embedded(fp(.subtitle, "subtitle"))
            case "external":
                if let path: String = row["externalSubtitlePath"] {
                    subtitle = .external(ExternalSubtitleRef(path: path, bookmark: row["externalSubtitleBookmark"]))
                } else {
                    subtitle = .engineDefault
                }
            case "off": subtitle = .off
            default: subtitle = .engineDefault
            }
            return MediaTrackPreference(
                mediaKey: mediaKey,
                fileSize: row["fileSize"],
                audio: audio,
                subtitle: subtitle,
                subtitlesEnabled: row["subtitlesEnabled"] ?? true,
                audioDelay: Double((row["audioDelayMs"] as Int?) ?? 0) / 1000,
                subtitleDelay: Double((row["subtitleDelayMs"] as Int?) ?? 0) / 1000,
                updatedAt: row["updatedAt"] ?? Date()
            )
        }
    }

    public func deleteTrackPreference(mediaKey: String) throws {
        try dbWriter.write { db in
            try db.execute(sql: "DELETE FROM media_track_preferences WHERE mediaKey = ?", arguments: [mediaKey])
        }
    }

    public func trackPreferenceCount() throws -> Int {
        try dbWriter.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM media_track_preferences") ?? 0
        }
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

    // MARK: - Phase 4 Subtitle Studio Persistence

    public func fetchSubtitlePresets() throws -> [SubtitlePreset] {
        try dbWriter.read { db in
            let rows = try Row.fetchAll(db, sql: "SELECT * FROM subtitle_presets ORDER BY isBuiltIn DESC, name ASC")
            return rows.compactMap { row in
                guard let id: String = row["id"],
                      let name: String = row["name"],
                      let json: String = row["styleJSON"],
                      let data = json.data(using: .utf8),
                      let style = try? JSONDecoder().decode(SubtitleStyle.self, from: data) else {
                    return nil
                }
                return SubtitlePreset(
                    id: id,
                    name: name,
                    isBuiltIn: row["isBuiltIn"] ?? false,
                    style: style,
                    updatedAt: row["updatedAt"] ?? Date()
                )
            }
        }
    }

    public func saveCustomSubtitlePreset(_ preset: SubtitlePreset) throws {
        guard !preset.isBuiltIn else { return }
        let data = try JSONEncoder().encode(preset.style)
        let json = String(decoding: data, as: UTF8.self)
        try dbWriter.write { db in
            try db.execute(
                sql: """
                INSERT INTO subtitle_presets (id, name, isBuiltIn, styleJSON, updatedAt)
                VALUES (?, ?, 0, ?, ?)
                ON CONFLICT(id) DO UPDATE SET name=excluded.name, styleJSON=excluded.styleJSON, updatedAt=excluded.updatedAt
                WHERE subtitle_presets.isBuiltIn = 0
                """,
                arguments: [preset.id, preset.name, json, preset.updatedAt]
            )
        }
    }

    public func renameCustomSubtitlePreset(id: String, newName: String) throws {
        try dbWriter.write { db in
            try db.execute(
                sql: "UPDATE subtitle_presets SET name = ?, updatedAt = ? WHERE id = ? AND isBuiltIn = 0",
                arguments: [newName, Date(), id]
            )
        }
    }

    public func deleteCustomSubtitlePreset(id: String) throws {
        try dbWriter.write { db in
            try db.execute(sql: "DELETE FROM subtitle_presets WHERE id = ? AND isBuiltIn = 0", arguments: [id])
        }
    }

    public func restoreBuiltInSubtitlePresets() throws {
        try dbWriter.write { db in
            for preset in SubtitlePreset.builtInPresets {
                let data = try JSONEncoder().encode(preset.style)
                let json = String(decoding: data, as: UTF8.self)
                try db.execute(
                    sql: """
                    INSERT INTO subtitle_presets (id, name, isBuiltIn, styleJSON, updatedAt)
                    VALUES (?, ?, 1, ?, ?)
                    ON CONFLICT(id) DO UPDATE SET name=excluded.name, styleJSON=excluded.styleJSON, updatedAt=excluded.updatedAt
                    """,
                    arguments: [preset.id, preset.name, json, Date()]
                )
            }
        }
    }

    public func fetchVideoSubtitleStyle(mediaKey: String) throws -> (presetID: String?, style: SubtitleStyle, secondaryVerticalPos: Int)? {
        try dbWriter.read { db in
            guard let row = try Row.fetchOne(db, sql: "SELECT * FROM video_subtitle_styles WHERE mediaKey = ?", arguments: [mediaKey]),
                  let json: String = row["styleJSON"],
                  let data = json.data(using: .utf8),
                  let style = try? JSONDecoder().decode(SubtitleStyle.self, from: data) else {
                return nil
            }
            return (row["presetID"], style, row["secondaryVerticalPos"] ?? 8)
        }
    }

    public func saveVideoSubtitleStyle(mediaKey: String, presetID: String?, style: SubtitleStyle, secondaryVerticalPos: Int) throws {
        let data = try JSONEncoder().encode(style)
        let json = String(decoding: data, as: UTF8.self)
        try dbWriter.write { db in
            try db.execute(
                sql: """
                INSERT INTO video_subtitle_styles (mediaKey, presetID, styleJSON, secondaryVerticalPos, updatedAt)
                VALUES (?, ?, ?, ?, ?)
                ON CONFLICT(mediaKey) DO UPDATE SET
                    presetID=excluded.presetID, styleJSON=excluded.styleJSON,
                    secondaryVerticalPos=excluded.secondaryVerticalPos, updatedAt=excluded.updatedAt
                """,
                arguments: [mediaKey, presetID, json, secondaryVerticalPos, Date()]
            )
        }
    }

    public func deleteVideoSubtitleStyle(mediaKey: String) throws {
        try dbWriter.write { db in
            try db.execute(sql: "DELETE FROM video_subtitle_styles WHERE mediaKey = ?", arguments: [mediaKey])
        }
    }

    public func loadProfileSubtitleStyle() throws -> SubtitleStyle {
        try dbWriter.read { db in
            guard let json = try String.fetchOne(db, sql: "SELECT value FROM app_metadata WHERE key = ?", arguments: ["active_subtitle_profile_v1"]),
                  let data = json.data(using: .utf8),
                  let style = try? JSONDecoder().decode(SubtitleStyle.self, from: data) else {
                return SubtitleStyle()
            }
            return style
        }
    }

    public func saveProfileSubtitleStyle(_ style: SubtitleStyle) throws {
        let data = try JSONEncoder().encode(style)
        let json = String(decoding: data, as: UTF8.self)
        try dbWriter.write { db in
            try db.execute(
                sql: """
                INSERT INTO app_metadata (key, value, updatedAt) VALUES (?, ?, ?)
                ON CONFLICT(key) DO UPDATE SET value=excluded.value, updatedAt=excluded.updatedAt
                """,
                arguments: ["active_subtitle_profile_v1", json, Date()]
            )
        }
    }

    // MARK: - Phase 5 Video Studio Persistence

    public func fetchVideoPresets() throws -> [VideoPreset] {
        try dbWriter.read { db in
            let rows = try Row.fetchAll(db, sql: "SELECT * FROM video_presets ORDER BY isBuiltIn DESC, name ASC")
            return rows.compactMap { row in
                guard let id: String = row["id"],
                      let name: String = row["name"],
                      let json: String = row["stateJSON"],
                      let data = json.data(using: .utf8),
                      let state = try? JSONDecoder().decode(VideoStudioState.self, from: data) else {
                    return nil
                }
                return VideoPreset(
                    id: id,
                    name: name,
                    isBuiltIn: row["isBuiltIn"] ?? false,
                    state: state,
                    updatedAt: row["updatedAt"] ?? Date()
                )
            }
        }
    }

    public func saveCustomVideoPreset(_ preset: VideoPreset) throws {
        guard !preset.isBuiltIn else { return }
        let data = try JSONEncoder().encode(preset.state)
        let json = String(decoding: data, as: UTF8.self)
        try dbWriter.write { db in
            try db.execute(
                sql: """
                INSERT INTO video_presets (id, name, isBuiltIn, stateJSON, updatedAt)
                VALUES (?, ?, 0, ?, ?)
                ON CONFLICT(id) DO UPDATE SET name=excluded.name, stateJSON=excluded.stateJSON, updatedAt=excluded.updatedAt
                WHERE video_presets.isBuiltIn = 0
                """,
                arguments: [preset.id, preset.name, json, preset.updatedAt]
            )
        }
    }

    public func renameCustomVideoPreset(id: String, newName: String) throws {
        try dbWriter.write { db in
            try db.execute(
                sql: "UPDATE video_presets SET name = ?, updatedAt = ? WHERE id = ? AND isBuiltIn = 0",
                arguments: [newName, Date(), id]
            )
        }
    }

    public func deleteCustomVideoPreset(id: String) throws {
        try dbWriter.write { db in
            try db.execute(sql: "DELETE FROM video_presets WHERE id = ? AND isBuiltIn = 0", arguments: [id])
        }
    }

    public func restoreBuiltInVideoPresets() throws {
        try dbWriter.write { db in
            for preset in VideoPreset.builtInPresets {
                let data = try JSONEncoder().encode(preset.state)
                let json = String(decoding: data, as: UTF8.self)
                try db.execute(
                    sql: """
                    INSERT INTO video_presets (id, name, isBuiltIn, stateJSON, updatedAt)
                    VALUES (?, ?, 1, ?, ?)
                    ON CONFLICT(id) DO UPDATE SET name=excluded.name, stateJSON=excluded.stateJSON, updatedAt=excluded.updatedAt
                    """,
                    arguments: [preset.id, preset.name, json, Date()]
                )
            }
        }
    }

    public func fetchVideoStudioPreference(mediaKey: String) throws -> (presetID: String?, state: VideoStudioState)? {
        try dbWriter.read { db in
            guard let row = try Row.fetchOne(db, sql: "SELECT * FROM video_studio_preferences WHERE mediaKey = ?", arguments: [mediaKey]),
                  let json: String = row["stateJSON"],
                  let data = json.data(using: .utf8),
                  let state = try? JSONDecoder().decode(VideoStudioState.self, from: data) else {
                return nil
            }
            return (row["presetID"], state)
        }
    }

    public func saveVideoStudioPreference(mediaKey: String, presetID: String?, state: VideoStudioState) throws {
        if state.isDefault && presetID == nil {
            try deleteVideoStudioPreference(mediaKey: mediaKey)
            return
        }
        let data = try JSONEncoder().encode(state)
        let json = String(decoding: data, as: UTF8.self)
        try dbWriter.write { db in
            try db.execute(
                sql: """
                INSERT INTO video_studio_preferences (mediaKey, presetID, stateJSON, updatedAt)
                VALUES (?, ?, ?, ?)
                ON CONFLICT(mediaKey) DO UPDATE SET
                    presetID=excluded.presetID, stateJSON=excluded.stateJSON, updatedAt=excluded.updatedAt
                """,
                arguments: [mediaKey, presetID, json, Date()]
            )
        }
    }

    public func deleteVideoStudioPreference(mediaKey: String) throws {
        try dbWriter.write { db in
            try db.execute(sql: "DELETE FROM video_studio_preferences WHERE mediaKey = ?", arguments: [mediaKey])
        }
    }

    public func loadProfileVideoStudioState() throws -> (presetID: String?, state: VideoStudioState) {
        try dbWriter.read { db in
            guard let json = try String.fetchOne(db, sql: "SELECT value FROM app_metadata WHERE key = ?", arguments: ["active_video_profile_v1"]),
                  let data = json.data(using: .utf8),
                  let payload = try? JSONDecoder().decode(VideoProfilePayload.self, from: data) else {
                return ("builtin.video.standard", VideoStudioState())
            }
            return (payload.presetID, payload.state)
        }
    }

    public func saveProfileVideoStudioState(presetID: String?, state: VideoStudioState) throws {
        let data = try JSONEncoder().encode(VideoProfilePayload(presetID: presetID, state: state))
        let json = String(decoding: data, as: UTF8.self)
        try dbWriter.write { db in
            try db.execute(
                sql: """
                INSERT INTO app_metadata (key, value, updatedAt) VALUES (?, ?, ?)
                ON CONFLICT(key) DO UPDATE SET value=excluded.value, updatedAt=excluded.updatedAt
                """,
                arguments: ["active_video_profile_v1", json, Date()]
            )
        }
    }

    public func loadZoomPersistencePolicy() throws -> ZoomPersistencePolicy {
        try dbWriter.read { db in
            guard let raw = try String.fetchOne(db, sql: "SELECT value FROM app_metadata WHERE key = ?", arguments: ["zoom_persistence_policy_v1"]),
                  let policy = ZoomPersistencePolicy(rawValue: raw) else {
                return .resetOnNewVideo
            }
            return policy
        }
    }

    public func saveZoomPersistencePolicy(_ policy: ZoomPersistencePolicy) throws {
        try dbWriter.write { db in
            try db.execute(
                sql: """
                INSERT INTO app_metadata (key, value, updatedAt) VALUES (?, ?, ?)
                ON CONFLICT(key) DO UPDATE SET value=excluded.value, updatedAt=excluded.updatedAt
                """,
                arguments: ["zoom_persistence_policy_v1", policy.rawValue, Date()]
            )
        }
    }

    // MARK: - Phase 5 Audio Studio Persistence

    public func fetchAudioPresets() throws -> [AudioPreset] {
        try dbWriter.read { db in
            let rows = try Row.fetchAll(db, sql: "SELECT * FROM audio_presets ORDER BY isBuiltIn DESC, name ASC")
            return rows.compactMap { row in
                guard let id: String = row["id"],
                      let name: String = row["name"],
                      let json: String = row["stateJSON"],
                      let data = json.data(using: .utf8),
                      let state = try? JSONDecoder().decode(AudioProcessingState.self, from: data) else {
                    return nil
                }
                return AudioPreset(
                    id: id,
                    name: name,
                    isBuiltIn: row["isBuiltIn"] ?? false,
                    state: state,
                    updatedAt: row["updatedAt"] ?? Date()
                )
            }
        }
    }

    public func saveCustomAudioPreset(_ preset: AudioPreset) throws {
        guard !preset.isBuiltIn else { return }
        let data = try JSONEncoder().encode(preset.state)
        let json = String(decoding: data, as: UTF8.self)
        try dbWriter.write { db in
            try db.execute(
                sql: """
                INSERT INTO audio_presets (id, name, isBuiltIn, stateJSON, updatedAt)
                VALUES (?, ?, 0, ?, ?)
                ON CONFLICT(id) DO UPDATE SET name=excluded.name, stateJSON=excluded.stateJSON, updatedAt=excluded.updatedAt
                WHERE audio_presets.isBuiltIn = 0
                """,
                arguments: [preset.id, preset.name, json, preset.updatedAt]
            )
        }
    }

    public func renameCustomAudioPreset(id: String, newName: String) throws {
        try dbWriter.write { db in
            try db.execute(
                sql: "UPDATE audio_presets SET name = ?, updatedAt = ? WHERE id = ? AND isBuiltIn = 0",
                arguments: [newName, Date(), id]
            )
        }
    }

    public func deleteCustomAudioPreset(id: String) throws {
        try dbWriter.write { db in
            try db.execute(sql: "DELETE FROM audio_presets WHERE id = ? AND isBuiltIn = 0", arguments: [id])
        }
    }

    public func restoreBuiltInAudioPresets() throws {
        try dbWriter.write { db in
            for preset in AudioPreset.builtInPresets {
                let data = try JSONEncoder().encode(preset.state)
                let json = String(decoding: data, as: UTF8.self)
                try db.execute(
                    sql: """
                    INSERT INTO audio_presets (id, name, isBuiltIn, stateJSON, updatedAt)
                    VALUES (?, ?, 1, ?, ?)
                    ON CONFLICT(id) DO UPDATE SET name=excluded.name, stateJSON=excluded.stateJSON, updatedAt=excluded.updatedAt
                    """,
                    arguments: [preset.id, preset.name, json, Date()]
                )
            }
        }
    }

    public func fetchAudioStudioPreference(mediaKey: String) throws -> (presetID: String?, state: AudioProcessingState)? {
        try dbWriter.read { db in
            guard let row = try Row.fetchOne(db, sql: "SELECT * FROM audio_studio_preferences WHERE mediaKey = ?", arguments: [mediaKey]),
                  let json: String = row["stateJSON"],
                  let data = json.data(using: .utf8),
                  let state = try? JSONDecoder().decode(AudioProcessingState.self, from: data) else {
                return nil
            }
            return (row["presetID"], state)
        }
    }

    public func saveAudioStudioPreference(mediaKey: String, presetID: String?, state: AudioProcessingState) throws {
        if state.isDefault && presetID == nil {
            try deleteAudioStudioPreference(mediaKey: mediaKey)
            return
        }
        let data = try JSONEncoder().encode(state)
        let json = String(decoding: data, as: UTF8.self)
        try dbWriter.write { db in
            try db.execute(
                sql: """
                INSERT INTO audio_studio_preferences (mediaKey, presetID, stateJSON, updatedAt)
                VALUES (?, ?, ?, ?)
                ON CONFLICT(mediaKey) DO UPDATE SET
                    presetID=excluded.presetID, stateJSON=excluded.stateJSON, updatedAt=excluded.updatedAt
                """,
                arguments: [mediaKey, presetID, json, Date()]
            )
        }
    }

    public func deleteAudioStudioPreference(mediaKey: String) throws {
        try dbWriter.write { db in
            try db.execute(sql: "DELETE FROM audio_studio_preferences WHERE mediaKey = ?", arguments: [mediaKey])
        }
    }

    public func loadProfileAudioStudioState() throws -> (presetID: String?, state: AudioProcessingState) {
        try dbWriter.read { db in
            guard let json = try String.fetchOne(db, sql: "SELECT value FROM app_metadata WHERE key = ?", arguments: ["active_audio_profile_v1"]),
                  let data = json.data(using: .utf8),
                  let payload = try? JSONDecoder().decode(AudioProfilePayload.self, from: data) else {
                return ("builtin.audio.standard", AudioProcessingState())
            }
            return (payload.presetID, payload.state)
        }
    }

    public func saveProfileAudioStudioState(presetID: String?, state: AudioProcessingState) throws {
        let data = try JSONEncoder().encode(AudioProfilePayload(presetID: presetID, state: state))
        let json = String(decoding: data, as: UTF8.self)
        try dbWriter.write { db in
            try db.execute(
                sql: """
                INSERT INTO app_metadata (key, value, updatedAt) VALUES (?, ?, ?)
                ON CONFLICT(key) DO UPDATE SET value=excluded.value, updatedAt=excluded.updatedAt
                """,
                arguments: ["active_audio_profile_v1", json, Date()]
            )
        }
    }
}

private struct VideoProfilePayload: Codable {
    var presetID: String?
    var state: VideoStudioState
}

private struct AudioProfilePayload: Codable {
    var presetID: String?
    var state: AudioProcessingState
}
