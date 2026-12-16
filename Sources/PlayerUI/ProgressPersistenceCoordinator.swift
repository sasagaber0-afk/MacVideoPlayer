import Domain
import Foundation
import Persistence

/// Thread-safe sequence and database-generation gate shared between MainActor and background progress writes.
public final class ProgressWriteGateState: @unchecked Sendable {
    private let lock = NSLock()
    private let commitLock = NSLock()
    private var nextSequence: UInt64 = 0
    private var minimumValidSequence: UInt64 = 0
    private var lastCommittedSequence: UInt64 = 0
    private var databaseGeneration: UInt64 = 1

    public init() {}

    public func currentDatabaseGeneration() -> UInt64 {
        lock.withLock { databaseGeneration }
    }

    /// Invalidates all pending/in-flight progress writes targeting an older database instance.
    @discardableResult
    public func advanceDatabaseGeneration() -> UInt64 {
        lock.withLock {
            databaseGeneration &+= 1
            nextSequence &+= 1
            minimumValidSequence = nextSequence
            return databaseGeneration
        }
    }

    /// Reserves a monotonic sequence number. Forced writes immediately invalidate any older periodic write.
    public func allocateSequence(forced: Bool) -> (sequence: UInt64, dbGeneration: UInt64) {
        lock.withLock {
            nextSequence &+= 1
            let seq = nextSequence
            if forced {
                minimumValidSequence = seq
            }
            return (seq, databaseGeneration)
        }
    }

    /// Checks whether a write with `(sequence, dbGeneration)` is still valid to commit.
    public func canCommit(sequence: UInt64, dbGeneration: UInt64, forced: Bool) -> Bool {
        lock.withLock {
            guard dbGeneration == databaseGeneration else { return false }
            if forced {
                return sequence >= minimumValidSequence && sequence >= lastCommittedSequence
            }
            return sequence >= minimumValidSequence && sequence > lastCommittedSequence
        }
    }

    public func markCommitted(sequence: UInt64, dbGeneration: UInt64) {
        lock.withLock {
            guard dbGeneration == databaseGeneration else { return }
            if sequence > lastCommittedSequence {
                lastCommittedSequence = sequence
            }
        }
    }

    /// Atomically checks sequence validity, executes the SQLite write, and advances `lastCommittedSequence` under `commitLock`.
    public func commitUnderLock(_ payload: ProgressWritePayload, database: AppDatabase?) throws -> ProgressCommitResult {
        commitLock.lock()
        defer { commitLock.unlock() }
        guard canCommit(sequence: payload.sequence, dbGeneration: payload.dbGeneration, forced: payload.forced),
              let db = database else {
            return .discardedStale
        }
        try db.upsertRecentSession(payload.recentRecord)
        if let activeID = payload.activeMediaItemID {
            if let resumeRec = payload.resumeRecord {
                try db.saveResumePosition(resumeRec)
            }
            try db.replaceWatchedIntervals(payload.watchedIntervals, for: activeID)
            if let historyEntry = payload.historyEntry {
                try db.recordPlaybackHistory(historyEntry)
            }
        }
        markCommitted(sequence: payload.sequence, dbGeneration: payload.dbGeneration)
        let recent = (try? db.fetchRecentSessions(limit: 12)) ?? []
        return .committed(recentSessions: recent)
    }
}

public struct ProgressWritePayload: Sendable {
    public let sequence: UInt64
    public let dbGeneration: UInt64
    public let forced: Bool
    public let recentRecord: RecentMediaSessionRecord
    public let activeMediaItemID: UUID?
    public let resumeRecord: ResumePositionRecord?
    public let watchedIntervals: [WatchedInterval]
    public let historyEntry: PlaybackHistoryEntry?

    public init(
        sequence: UInt64,
        dbGeneration: UInt64,
        forced: Bool,
        recentRecord: RecentMediaSessionRecord,
        activeMediaItemID: UUID?,
        resumeRecord: ResumePositionRecord?,
        watchedIntervals: [WatchedInterval],
        historyEntry: PlaybackHistoryEntry?
    ) {
        self.sequence = sequence
        self.dbGeneration = dbGeneration
        self.forced = forced
        self.recentRecord = recentRecord
        self.activeMediaItemID = activeMediaItemID
        self.resumeRecord = resumeRecord
        self.watchedIntervals = watchedIntervals
        self.historyEntry = historyEntry
    }
}

public enum ProgressCommitResult: Sendable, Equatable {
    case committed(recentSessions: [RecentMediaSessionRecord])
    case discardedStale
}

/// Serializes all SQLite progress writes and rejects stale periodic writes superseded by forced saves or DB replacement.
public actor ProgressPersistenceCoordinator {
    public nonisolated let gate = ProgressWriteGateState()
    public var beforePeriodicWriteHook: (@Sendable (UInt64) async -> Void)?

    public init() {}

    public func setBeforePeriodicWriteHook(_ hook: (@Sendable (UInt64) async -> Void)?) {
        self.beforePeriodicWriteHook = hook
    }

    public func commit(_ payload: ProgressWritePayload, database: AppDatabase?) async throws -> ProgressCommitResult {
        if !payload.forced, let hook = beforePeriodicWriteHook {
            await hook(payload.sequence)
        }
        return try gate.commitUnderLock(payload, database: database)
    }

    public nonisolated func commitForcedSynchronously(_ payload: ProgressWritePayload, database: AppDatabase?) throws -> ProgressCommitResult {
        try gate.commitUnderLock(payload, database: database)
    }

    /// Barrier ensuring all previously enqueued actor turns have completed.
    public func drain() {}
}
