import CryptoKit
import Foundation
import GRDB

public struct DatabaseBackupManifest: Codable, Sendable, Equatable {
    public var formatVersion: Int
    public var schemaMigrationCount: Int
    public var appVersion: String
    public var createdAt: Date
    public var sqliteSHA256: String
    public var includesMediaFiles: Bool
    public var contentsNote: String

    public init(
        formatVersion: Int = 1,
        schemaMigrationCount: Int,
        appVersion: String,
        createdAt: Date = Date(),
        sqliteSHA256: String,
        includesMediaFiles: Bool = false,
        contentsNote: String = "Personal study notes, bookmarks, chapters, flashcards, review queue, and player preferences. Original media files are NOT bundled."
    ) {
        self.formatVersion = formatVersion
        self.schemaMigrationCount = schemaMigrationCount
        self.appVersion = appVersion
        self.createdAt = createdAt
        self.sqliteSHA256 = sqliteSHA256
        self.includesMediaFiles = includesMediaFiles
        self.contentsNote = contentsNote
    }
}

public enum DatabaseBackupError: Error, LocalizedError, Sendable {
    case missingManifest
    case unsupportedFormatVersion(Int)
    case missingDatabasePayload
    case checksumMismatch
    case integrityCheckFailed
    case newerSchemaVersion(backupCount: Int, currentSupportedCount: Int)
    case restoreFailedRecovered(originalError: String)

    public var errorDescription: String? {
        switch self {
        case .missingManifest:
            return "The selected backup is missing manifest.json."
        case let .unsupportedFormatVersion(ver):
            return "Unsupported backup format version (\(ver))."
        case .missingDatabasePayload:
            return "The selected backup is missing database.sqlite."
        case .checksumMismatch:
            return "Backup integrity verification failed (SHA-256 checksum mismatch)."
        case .integrityCheckFailed:
            return "The backup SQLite database failed integrity or foreign-key checks."
        case let .newerSchemaVersion(backupCount, currentSupportedCount):
            return "Backup schema version (\(backupCount)) is newer than this app supports (\(currentSupportedCount))."
        case let .restoreFailedRecovered(originalError):
            return "Restore failed (\(originalError)); your previous database was automatically restored intact."
        }
    }
}

/// Manages WAL-safe `.mvpbak` local backup bundles (`manifest.json` + consistent SQLite snapshot)
/// and recoverable atomic restores without touching original media or subtitle files.
public enum DatabaseBackupService {
    public enum RestoreStage: Sendable {
        case afterRecoverySnapshot
        case afterTargetRemoval
        case afterPayloadCopyBeforeVerify
    }

    public static let bundleExtension = "mvpbak"
    public static let supportedFormatVersion = 1
    public static let maxSupportedSchemaMigrations = 6

    @discardableResult
    public static func createBackup(
        from database: AppDatabase,
        destinationBundleURL: URL,
        appVersion: String = "0.6.1"
    ) throws -> DatabaseBackupManifest {
        let fm = FileManager.default
        let stagingDir = fm.temporaryDirectory.appendingPathComponent("mvpbak-stage-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: stagingDir) }

        let stagedSQLite = stagingDir.appendingPathComponent("database.sqlite")
        try database.backupSQLiteSnapshot(to: stagedSQLite)

        let sqliteData = try Data(contentsOf: stagedSQLite)
        let sha256 = sha256Hex(sqliteData)
        let migrationCount = try database.schemaVersionCount()

        let manifest = DatabaseBackupManifest(
            formatVersion: supportedFormatVersion,
            schemaMigrationCount: migrationCount,
            appVersion: appVersion,
            createdAt: Date(),
            sqliteSHA256: sha256,
            includesMediaFiles: false
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let manifestData = try encoder.encode(manifest)
        try manifestData.write(to: stagingDir.appendingPathComponent("manifest.json"), options: [.atomic])

        let parentDir = destinationBundleURL.deletingLastPathComponent()
        try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)
        if fm.fileExists(atPath: destinationBundleURL.path) {
            try fm.removeItem(at: destinationBundleURL)
        }
        try fm.moveItem(at: stagingDir, to: destinationBundleURL)
        return manifest
    }

    public static func validateBackup(at bundleURL: URL) throws -> DatabaseBackupManifest {
        let fm = FileManager.default
        let manifestURL = bundleURL.appendingPathComponent("manifest.json")
        guard fm.fileExists(atPath: manifestURL.path),
              let manifestData = try? Data(contentsOf: manifestURL) else {
            throw DatabaseBackupError.missingManifest
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let manifest = try? decoder.decode(DatabaseBackupManifest.self, from: manifestData) else {
            throw DatabaseBackupError.missingManifest
        }
        guard manifest.formatVersion == supportedFormatVersion else {
            throw DatabaseBackupError.unsupportedFormatVersion(manifest.formatVersion)
        }
        guard manifest.schemaMigrationCount <= maxSupportedSchemaMigrations else {
            throw DatabaseBackupError.newerSchemaVersion(
                backupCount: manifest.schemaMigrationCount,
                currentSupportedCount: maxSupportedSchemaMigrations
            )
        }

        let sqliteURL = bundleURL.appendingPathComponent("database.sqlite")
        guard fm.fileExists(atPath: sqliteURL.path) else {
            throw DatabaseBackupError.missingDatabasePayload
        }
        let sqliteData = try Data(contentsOf: sqliteURL)
        guard sha256Hex(sqliteData) == manifest.sqliteSHA256 else {
            throw DatabaseBackupError.checksumMismatch
        }

        // Open read-only and verify SQLite integrity & foreign-key consistency before allowing replacement.
        var config = Configuration()
        config.readonly = true
        let checkQueue = try DatabaseQueue(path: sqliteURL.path, configuration: config)
        let isValid = try checkQueue.read { db in
            let integrity = try String.fetchOne(db, sql: "PRAGMA integrity_check") ?? "error"
            let fk = try Row.fetchAll(db, sql: "PRAGMA foreign_key_check")
            return integrity.lowercased() == "ok" && fk.isEmpty
        }
        try? checkQueue.close()
        guard isValid else {
            throw DatabaseBackupError.integrityCheckFailed
        }
        return manifest
    }

    /// Replaces `targetDatabaseURL` with the verified backup payload while keeping an automatic recovery copy.
    /// Callers MUST drop open `AppDatabase` references pointing at `targetDatabaseURL` first and reopen afterward.
    @discardableResult
    public static func restoreBackup(
        from bundleURL: URL,
        to targetDatabaseURL: URL,
        recoveryBackupURL: URL? = nil,
        faultHook: ((RestoreStage) throws -> Void)? = nil
    ) throws -> (manifest: DatabaseBackupManifest, recoveryURL: URL) {
        let manifest = try validateBackup(at: bundleURL)
        let fm = FileManager.default
        let backupSQLite = bundleURL.appendingPathComponent("database.sqlite")

        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let fallbackRecovery = targetDatabaseURL
            .deletingLastPathComponent()
            .appendingPathComponent("Backups", isDirectory: true)
            .appendingPathComponent("pre-restore-\(stamp)-\(UUID().uuidString.prefix(6)).sqlite")
        let effectiveRecovery = recoveryBackupURL ?? fallbackRecovery
        try fm.createDirectory(at: effectiveRecovery.deletingLastPathComponent(), withIntermediateDirectories: true)

        if fm.fileExists(atPath: targetDatabaseURL.path) {
            if let existingPool = try? DatabasePool(path: targetDatabaseURL.path) {
                let recQueue = try DatabaseQueue(path: effectiveRecovery.path)
                try existingPool.backup(to: recQueue)
                try? recQueue.writeWithoutTransaction { db in
                    try db.execute(sql: "PRAGMA journal_mode = DELETE")
                }
                try? recQueue.close()
                try? existingPool.close()
            } else {
                try fm.copyItem(at: targetDatabaseURL, to: effectiveRecovery)
            }
        }

        do {
            try faultHook?(.afterRecoverySnapshot)

            // Remove existing sqlite + stale WAL/SHM sidecars cleanly before copying verified snapshot into place.
            for suffix in ["", "-wal", "-shm"] {
                let path = targetDatabaseURL.path + suffix
                if fm.fileExists(atPath: path) {
                    try fm.removeItem(atPath: path)
                }
            }
            try faultHook?(.afterTargetRemoval)

            try fm.createDirectory(at: targetDatabaseURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: backupSQLite, to: targetDatabaseURL)
            try faultHook?(.afterPayloadCopyBeforeVerify)

            // Verify opening + migrating (e.g. upgrading a v5 backup safely to v6) + full FK/integrity check.
            let opened = try AppDatabase.openOnDisk(at: targetDatabaseURL, createPreMigrationBackup: false)
            let ok = try opened.verifyIntegrity()
            try? opened.close()
            guard ok else {
                throw DatabaseBackupError.integrityCheckFailed
            }
            return (manifest, effectiveRecovery)
        } catch {
            if fm.fileExists(atPath: effectiveRecovery.path) {
                for suffix in ["", "-wal", "-shm"] {
                    let path = targetDatabaseURL.path + suffix
                    if fm.fileExists(atPath: path) {
                        try? fm.removeItem(atPath: path)
                    }
                }
                try? fm.copyItem(at: effectiveRecovery, to: targetDatabaseURL)
                if let recovered = try? AppDatabase.openOnDisk(at: targetDatabaseURL, createPreMigrationBackup: false) {
                    _ = try? recovered.verifyIntegrity()
                    try? recovered.close()
                }
            }
            throw DatabaseBackupError.restoreFailedRecovered(originalError: error.localizedDescription)
        }
    }

    private static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
