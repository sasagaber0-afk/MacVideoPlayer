import Domain
import Foundation
import Persistence

/// Thread-safe sequence and database-generation gate shared between MainActor and background progress writes.
public final class ProgressWriteGateState: @unchecked Sendable {
    private let lock = NSLock()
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
}

public struct ProgressWritePayload: Sendable {
    public let sequence: UInt64
    public let dbGeneration: UInt64
    public let forced: Bool
    public let recentRecord: RecentMediaSessionRecord
    public let activeMediaItemID: UUID?
    public let resumeRecord: ResumePositionRecord?
    public let watchedIntervals: [WatchedInterval]?
    public let historyEntry: PlaybackHistoryEntry?

    public init(
        sequence: UInt64,
        dbGeneration: UInt64,
        forced: Bool,
        recentRecord: RecentMediaSessionRecord,
        activeMediaItemID: UUID?,
        resumeRecord: ResumePositionRecord?,
        watchedIntervals: [WatchedInterval]?,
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

/// Serializes all SQLite progress writes off MainActor, commits atomically, and rejects stale writes superseded by forced saves or DB replacement.
public final class ProgressPersistenceCoordinator: @unchecked Sendable {
    public let gate = ProgressWriteGateState()

    private let hookLock = NSLock()
    private var _beforePeriodicWriteHook: (@Sendable (UInt64) async -> Void)?

    private let chainLock = NSLock()
    private var commitTailTask: Task<Void, Never>?
    private var inFlightTasks: [UUID: Task<Void, Never>] = [:]

    public init() {}

    public func setBeforePeriodicWriteHook(_ hook: (@Sendable (UInt64) async -> Void)?) {
        hookLock.withLock {
            _beforePeriodicWriteHook = hook
        }
    }

    private func currentBeforePeriodicHook() -> (@Sendable (UInt64) async -> Void)? {
        hookLock.withLock { _beforePeriodicWriteHook }
    }

    /// Synchronously registers and dispatches a progress write off MainActor.
    /// Forced writes never wait behind a suspended periodic hook, while all SQLite commits serialize FIFO.
    @discardableResult
    public func enqueue(
        _ payload: ProgressWritePayload,
        database: AppDatabase?
    ) -> Task<ProgressCommitResult, Error> {
        let gate = self.gate
        let hook = payload.forced ? nil : currentBeforePeriodicHook()
        let taskID = UUID()

        let work = Task<ProgressCommitResult, Error>.detached(priority: .utility) { [weak self] in
            if let hook {
                await hook(payload.sequence)
            }
            guard let self else { return .discardedStale }
            let commitTask: Task<ProgressCommitResult, Error> = self.chainLock.withLock {
                let previousCommit = self.commitTailTask
                let nextCommit = Task<ProgressCommitResult, Error>.detached(priority: .utility) {
                    if let previousCommit {
                        await previousCommit.value
                    }
                    guard gate.canCommit(sequence: payload.sequence, dbGeneration: payload.dbGeneration, forced: payload.forced),
                          let db = database else {
                        return .discardedStale
                    }
                    let recent = try db.commitProgressSnapshotAtomically(
                        recentRecord: payload.recentRecord,
                        activeMediaItemID: payload.activeMediaItemID,
                        resumeRecord: payload.resumeRecord,
                        watchedIntervals: payload.watchedIntervals,
                        historyEntry: payload.historyEntry,
                        recentLimit: 12
                    )
                    gate.markCommitted(sequence: payload.sequence, dbGeneration: payload.dbGeneration)
                    return .committed(recentSessions: recent)
                }
                self.commitTailTask = Task<Void, Never>.detached(priority: .utility) {
                    _ = try? await nextCommit.value
                }
                return nextCommit
            }
            return try await commitTask.value
        }

        chainLock.withLock {
            inFlightTasks[taskID] = Task<Void, Never>.detached(priority: .utility) { [weak self] in
                _ = try? await work.value
                self?.chainLock.withLock {
                    _ = self?.inFlightTasks.removeValue(forKey: taskID)
                }
            }
        }
        return work
    }

    public func commit(_ payload: ProgressWritePayload, database: AppDatabase?) async throws -> ProgressCommitResult {
        try await enqueue(payload, database: database).value
    }

    /// Barrier ensuring EVERY previously enqueued background write (including suspended hooks or pending commits) has completed.
    public func drain() async {
        while true {
            let pending = chainLock.withLock { Array(inFlightTasks.values) }
            if pending.isEmpty { break }
            for task in pending {
                await task.value
            }
        }
    }
}

/// Serialized, generation-gated off-MainActor persistence coordinator for StudyWorkspacePreferences (BUG-UI-16).
public actor StudyWorkspacePersistenceCoordinator {
    private let gate: ProgressWriteGateState
    private var latestRequestedGeneration: UInt64 = 0
    private var lastCommittedGeneration: UInt64 = 0
    private var testWriteHook: (@Sendable () async throws -> Void)?

    public init(gate: ProgressWriteGateState) {
        self.gate = gate
    }

    public func setTestWriteHook(_ hook: (@Sendable () async throws -> Void)?) {
        testWriteHook = hook
    }

    public func nextGeneration() -> UInt64 {
        latestRequestedGeneration &+= 1
        return latestRequestedGeneration
    }

    public func save(
        _ preferences: StudyWorkspacePreferences,
        generation: UInt64,
        dbGeneration: UInt64,
        database: AppDatabase?
    ) async throws -> Bool {
        guard dbGeneration == gate.currentDatabaseGeneration() else { return false }
        guard generation >= latestRequestedGeneration, generation > lastCommittedGeneration else {
            return false
        }
        if let hook = testWriteHook {
            try await hook()
        }
        guard dbGeneration == gate.currentDatabaseGeneration() else { return false }
        guard generation >= latestRequestedGeneration, generation > lastCommittedGeneration else {
            return false
        }
        guard let database else {
            throw PersistenceError.recordNotFound("Database unavailable")
        }
        try database.saveStudyWorkspacePreferences(preferences)
        lastCommittedGeneration = max(lastCommittedGeneration, generation)
        return true
    }
}
