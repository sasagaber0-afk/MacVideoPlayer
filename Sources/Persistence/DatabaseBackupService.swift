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
    case restoreAndRollbackFailed(originalError: String, rollbackError: String)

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
        case let .restoreAndRollbackFailed(originalError, rollbackError):
            return "Restore failed (\(originalError)) AND automatic rollback failed (\(rollbackError)). No empty database was created; inspect Backups/pre-restore-*.sqlite for manual recovery."
        }
    }
}

/// Manages WAL-safe `.mvpbak` local backup bundles (`manifest.json` + consistent SQLite snapshot)
/// and recoverable atomic restores without touching original media or subtitle files.
public enum DatabaseBackupService {
    public enum RestoreStage: String, Sendable {
        case afterRecoverySnapshot
        case afterTargetRemoval
        case afterPayloadCopyBeforeVerify
        case afterCommittedBeforeCleanup
    }

    public enum RestoreJournalPhase: String, Codable, Sendable {
        case preparing
        case replacing
        case verifying
        case committed
    }

    public struct RestoreJournalRecord: Codable, Sendable, Equatable {
        public var phase: RestoreJournalPhase
        public var targetDatabasePath: String
        public var recoverySnapshotPath: String
        public var stagedPayloadPath: String
        public var expectedRestoredSHA256: String
        public var startedAt: Date

        public init(
            phase: RestoreJournalPhase,
            targetDatabasePath: String,
            recoverySnapshotPath: String,
            stagedPayloadPath: String,
            expectedRestoredSHA256: String,
            startedAt: Date
        ) {
            self.phase = phase
            self.targetDatabasePath = targetDatabasePath
            self.recoverySnapshotPath = recoverySnapshotPath
            self.stagedPayloadPath = stagedPayloadPath
            self.expectedRestoredSHA256 = expectedRestoredSHA256
            self.startedAt = startedAt
        }
    }

    public enum InterruptedRestoreRecoveryReport: Sendable, Equatable {
        case restoredPreviousDatabase(recoveryPath: String, interruptedPhase: RestoreJournalPhase)
        case completedCommittedRestore

        public var userMessage: String {
            switch self {
            case let .restoredPreviousDatabase(recoveryPath, phase):
                let snapName = URL(fileURLWithPath: recoveryPath).lastPathComponent
                return "Recovered previous database after interrupted restore (stage: \(phase.rawValue)). Recovery snapshot preserved at \(snapName)."
            case .completedCommittedRestore:
                return "Finalized previously committed database restore cleanly."
            }
        }
    }

    public static func restoreJournalURL(for targetDatabaseURL: URL) -> URL {
        URL(fileURLWithPath: targetDatabaseURL.path + ".restore-state.json")
    }

    public static func restoreStagingURL(for targetDatabaseURL: URL) -> URL {
        URL(fileURLWithPath: targetDatabaseURL.path + ".restore-staging.sqlite")
    }

    public static let bundleExtension = "mvpbak"
    public static let supportedFormatVersion = 1
    public static let maxSupportedSchemaMigrations = 12

    @discardableResult
    public static func createBackup(
        from database: AppDatabase,
        destinationBundleURL: URL,
        appVersion: String = "1.0.0-rc2"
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

    /// Replaces `targetDatabaseURL` with the verified backup payload while maintaining a durable restore journal
    /// (`.restore-state.json`) + verified recovery copy so abrupt process termination or in-process errors recover safely.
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
        let journalURL = restoreJournalURL(for: targetDatabaseURL)
        let stagingURL = restoreStagingURL(for: targetDatabaseURL)

        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let fallbackRecovery = targetDatabaseURL
            .deletingLastPathComponent()
            .appendingPathComponent("Backups", isDirectory: true)
            .appendingPathComponent("pre-restore-\(stamp)-\(UUID().uuidString.prefix(6)).sqlite")
        let effectiveRecovery = recoveryBackupURL ?? fallbackRecovery
        try fm.createDirectory(at: effectiveRecovery.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: targetDatabaseURL.deletingLastPathComponent(), withIntermediateDirectories: true)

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

        // Stage backup payload beside target before touching the active database.
        removeSQLiteWithSidecars(at: stagingURL)
        try fm.copyItem(at: backupSQLite, to: stagingURL)

        var journal = RestoreJournalRecord(
            phase: .preparing,
            targetDatabasePath: targetDatabaseURL.path,
            recoverySnapshotPath: effectiveRecovery.path,
            stagedPayloadPath: stagingURL.path,
            expectedRestoredSHA256: manifest.sqliteSHA256,
            startedAt: Date()
        )
        try writeRestoreJournal(journal, to: journalURL)

        do {
            try faultHook?(.afterRecoverySnapshot)

            journal.phase = .replacing
            try writeRestoreJournal(journal, to: journalURL)

            // Remove existing sqlite + stale WAL/SHM sidecars cleanly before placing verified snapshot.
            removeSQLiteWithSidecars(at: targetDatabaseURL)
            try faultHook?(.afterTargetRemoval)

            try fm.copyItem(at: stagingURL, to: targetDatabaseURL)
            journal.phase = .verifying
            try writeRestoreJournal(journal, to: journalURL)
            try faultHook?(.afterPayloadCopyBeforeVerify)

            // Verify opening + migrating + full FK/integrity check before marking restore committed.
            let opened = try AppDatabase.openOnDisk(
                at: targetDatabaseURL,
                createPreMigrationBackup: false,
                runRestoreRecovery: false
            )
            let ok = try opened.verifyIntegrity()
            try? opened.close()
            guard ok else {
                throw DatabaseBackupError.integrityCheckFailed
            }

            journal.phase = .committed
            try writeRestoreJournal(journal, to: journalURL)
            try faultHook?(.afterCommittedBeforeCleanup)

            removeSQLiteWithSidecars(at: stagingURL)
            try? fm.removeItem(at: journalURL)
            return (manifest, effectiveRecovery)
        } catch {
            do {
                try rollbackTargetFromRecovery(
                    targetDatabaseURL: targetDatabaseURL,
                    recoveryURL: effectiveRecovery,
                    stagingURL: stagingURL,
                    journalURL: journalURL,
                    interruptedPhase: journal.phase
                )
            } catch let rollbackError {
                throw DatabaseBackupError.restoreAndRollbackFailed(
                    originalError: error.localizedDescription,
                    rollbackError: rollbackError.localizedDescription
                )
            }
            throw DatabaseBackupError.restoreFailedRecovered(originalError: error.localizedDescription)
        }
    }

    /// Inspects `<targetDatabaseURL.path>.restore-state.json` on startup and recovers atomically
    /// if a previous process terminated mid-restore. Never deletes `recoverySnapshotPath`.
    public static func recoverInterruptedRestoreIfNeeded(
        for targetDatabaseURL: URL
    ) throws -> InterruptedRestoreRecoveryReport? {
        let fm = FileManager.default
        let journalURL = restoreJournalURL(for: targetDatabaseURL)
        guard fm.fileExists(atPath: journalURL.path) else {
            return nil
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let journalData = try? Data(contentsOf: journalURL),
              let journal = try? decoder.decode(RestoreJournalRecord.self, from: journalData) else {
            throw DatabaseBackupError.integrityCheckFailed
        }

        let stagingURL = URL(fileURLWithPath: journal.stagedPayloadPath)
        let recoveryURL = URL(fileURLWithPath: journal.recoverySnapshotPath)

        if journal.phase == .committed,
           fm.fileExists(atPath: targetDatabaseURL.path),
           verifySQLiteIntegrityReadOnly(at: targetDatabaseURL) {
            removeSQLiteWithSidecars(at: stagingURL)
            try? fm.removeItem(at: journalURL)
            return .completedCommittedRestore
        }

        try rollbackTargetFromRecovery(
            targetDatabaseURL: targetDatabaseURL,
            recoveryURL: recoveryURL,
            stagingURL: stagingURL,
            journalURL: journalURL,
            interruptedPhase: journal.phase
        )
        return .restoredPreviousDatabase(
            recoveryPath: journal.recoverySnapshotPath,
            interruptedPhase: journal.phase
        )
    }

    private static func rollbackTargetFromRecovery(
        targetDatabaseURL: URL,
        recoveryURL: URL,
        stagingURL: URL,
        journalURL: URL,
        interruptedPhase: RestoreJournalPhase
    ) throws {
        let fm = FileManager.default
        let recoveryExists = fm.fileExists(atPath: recoveryURL.path)
        let recoveryValid = recoveryExists && verifySQLiteIntegrityReadOnly(at: recoveryURL)

        guard recoveryValid else {
            // If interrupted before target replacement began and the existing target is verified intact,
            // it is safe to clean up staging/journal. Otherwise preserve the journal and any valid target
            // without claiming rollback succeeded.
            if interruptedPhase == .preparing,
               fm.fileExists(atPath: targetDatabaseURL.path),
               verifySQLiteIntegrityReadOnly(at: targetDatabaseURL) {
                removeSQLiteWithSidecars(at: stagingURL)
                try? fm.removeItem(at: journalURL)
                return
            }
            let detail = recoveryExists
                ? "Recovery snapshot failed integrity verification."
                : "Recovery snapshot is missing."
            throw DatabaseBackupError.restoreAndRollbackFailed(
                originalError: "Interrupted during \(interruptedPhase.rawValue)",
                rollbackError: detail
            )
        }

        removeSQLiteWithSidecars(at: targetDatabaseURL)
        try fm.copyItem(at: recoveryURL, to: targetDatabaseURL)
        let reopened = try AppDatabase.openOnDisk(
            at: targetDatabaseURL,
            createPreMigrationBackup: false,
            runRestoreRecovery: false
        )
        let ok = try reopened.verifyIntegrity()
        try? reopened.close()
        guard ok else {
            throw DatabaseBackupError.integrityCheckFailed
        }
        removeSQLiteWithSidecars(at: stagingURL)
        try? fm.removeItem(at: journalURL)
    }

    private static func verifySQLiteIntegrityReadOnly(at url: URL) -> Bool {
        var config = Configuration()
        config.readonly = true
        guard let queue = try? DatabaseQueue(path: url.path, configuration: config) else {
            return false
        }
        defer { try? queue.close() }
        return (try? queue.read { db in
            let integrity = try String.fetchOne(db, sql: "PRAGMA integrity_check") ?? "error"
            let fk = try Row.fetchAll(db, sql: "PRAGMA foreign_key_check")
            return integrity.lowercased() == "ok" && fk.isEmpty
        }) ?? false
    }

    private static func removeSQLiteWithSidecars(at url: URL) {
        let fm = FileManager.default
        for suffix in ["", "-wal", "-shm"] {
            let path = url.path + suffix
            if fm.fileExists(atPath: path) {
                try? fm.removeItem(atPath: path)
            }
        }
    }

    private static func writeRestoreJournal(_ journal: RestoreJournalRecord, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(journal)
        try data.write(to: url, options: [.atomic])
    }

    private static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
