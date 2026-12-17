# RC6 Correctness Verification Report (`BUG-22` – `BUG-27`)

- **Version:** `v1.0.0-rc6` (Build `18`), Schema `v12`
- **Baseline:** `v1.0.0-rc5` (`59c9d8a1b85cb033437c055e36b96b927ad6a65d`)
- **Date:** 2026-12-17
- **Automated Suite:** **89 / 89 PASS** (`LibmpvIntegrationTests` 10/10, `DomainAndPersistenceTests` 46/46, `AppPresentationTests` 33/33 including 6/6 `RC6CorrectnessRemediationTests`, `0` failures, `0` skipped, `0` SwiftUI `"Publishing changes"` warnings).

---

## 1. Remediated Defects (`BUG-22` – `BUG-27`)

| ID | Defect | Root Cause in RC5 | Fix Implemented in RC6 | Deterministic Verification |
| :--- | :--- | :--- | :--- | :--- |
| **BUG-22** | Volume pending intent generation leak | Volume pump captured the starting `intentGen` and cleared `pendingIntents.volume` using that stale ID even after coalescing newer targets, leaving `pendingIntents.volume` stuck or clearing a newer intent prematurely. | Stored `(volume, intentGen, loadGen)` in `pendingVolumeTarget`; pump clears only matching `intentGen` on completion and reconciles authoritative engine volume via `syncStateFromSession()`. | `testBug22VolumePendingIntentGenerationLeakAndReconciliation` (barrier-delayed worker, overlapping updates, engine failure, media switch). **PASS** |
| **BUG-23** | Exact seek pending intent generation leak | `activeSeekChainTask` consumed newer `pendingExactSeekTarget` values while retaining the original chain's `intentGen`, leaving `pendingIntents.currentTime` stuck and masking playback clock ticks. | Replaced `activeSeekChainTask` with a single bounded `runSeekPumpIfNeeded()` carrying per-target `(seconds, exact, intentGen, seekGen, loadGen)`; exact seeks preempt preview seeks; `stopPlayback`/`restartCurrentMedia` await `seekPumpTask`. | `testBug23ExactSeekPendingIntentGenerationLeakAndClockResumption` (overlapping exact/preview seeks, clock advancement verification). **PASS** |
| **BUG-24** | In-flight cross-media command contamination | Generation checks before `await` did not stop already-dispatched worker commands or direct track/studio restores from mutating a newly loaded media item. | Added `activeMediaGeneration` + `generationLock` inside `LibmpvPlaybackSession`, `onWorkerForGeneration`, generation-tagged `PlaybackSession` contract methods, `detachAllPumpsForMediaTransition()` + serialized `activeSessionLoadTask`, and `mediaGeneration != activeLoadGeneration` filtering on `stateStream`. | `testBug24InFlightCrossMediaCommandContaminationBlocked` (blocked studio/track/volume/seek commands released after media switch verify zero contamination). **PASS** |
| **BUG-25** | MainActor persistence blocking & non-atomic progress writes | Forced progress saves used synchronous locking and multiple SQLite operations on `MainActor`, risking UI stalls and out-of-order writes during contention or DB replacement. | Refactored `ProgressPersistenceCoordinator` to execute 100% off `MainActor` (`Task.detached`) with separate periodic `hook` vs serialized FIFO `commitTailTask`, `inFlightTasks` tracking in `drain()`, `AppDatabase.commitProgressSnapshotAtomically(...)` single-transaction writes, `lastAppliedProgressUISequence` UI guard, and non-deadlocking `RunLoop.main` pump in `MacVideoPlayerApp.applicationWillTerminate`. | `testBug25OffMainActorProgressPersistenceAtomicityContentionAndDBReplacement` + latency probe `forcedSaveUnderBlockedDB_MainActorMs=0.050ms`. **PASS** |
| **BUG-26** | Authoritative Study Timer transition ordering | Both `syncStateFromSession()` and `stateStream` updated `lastAuthoritativeEngineStatus`, allowing one path to consume a transition before the Study Timer observed it. | Unified `handleAuthoritativeStatusTransition(from:to:)` inside `applyAuthoritativeEngineState(_:)`, removed duplicate transition tracking in `startObserving`, and added `handleSystemWillSleep()` / `handleSystemDidWake()`. | `testBug26UnifiedAuthoritativeStudyTimerTransitionOrdering` (interleaved direct sync + stream delivery, rapid toggles, sleep/wake, pause settings). **PASS** |
| **BUG-27** | Persistence failure & dirty-state loss | Studio/track/volume persistence helpers cleared dirty flags before DB writes succeeded and suppressed errors with `try?`. | Dirty flags (`isTrackPrefsDirty`, `isGeneralPreferencesDirty`, `studyPrefsDirtyVersion`, video/audio/subtitle/volume dirty states) are cleared only after confirmed DB commit; failures preserve pending changes, surface `persistenceWarningBanner`, and support `retryPendingPersistence()`. | `testBug27PersistenceFailurePreservesDirtyStateAndRetriesCleanly`. **PASS** |

---

## 2. Strengthened RC5 Regression Tests (`Phase D`)

Updated `Tests/AppPresentationTests/RC5AuditRemediationTests.swift`:
- `testBug13OptimisticIntentIsolationAndRollback`: removed the extra corrective `await vm.pause()` so the final engine and ViewModel transport state is verified directly.
- `testBug15PlaybackClockLiveClockLabelsAndCaptureDistinction`: added `NSHostingView` hosting check on `LiveClockLabel` to verify real live UI updates without global `PlayerViewModel` invalidation.
- `testBug10ProgressCoordinatorOrderingAndForcedFlush`: updated for off-MainActor non-blocking forced flush (`await vm.positionPersistTask?.value`).

---

## 3. Clean-Room DB, Integrity, Static & Linkage Verification

- **Clean-room launch & Schema `v12`:** Executed `Dist/MacVideoPlayer.app` against a fresh `--db-path`; verified all 12 GRDB migrations (`v1`..`v12`), `PRAGMA integrity_check` = `ok`, `PRAGMA foreign_key_check` = 0 rows (`clean-room-and-db-integrity.txt`).
- **Signature & Linkage:** `codesign --verify --deep --strict --verbose=4 Dist/MacVideoPlayer.app` valid; `otool -L` confirms system frameworks + `@rpath/libmpv.2.dylib` only (`static-and-linkage-audit.txt`).
- **Zero-AI Audit:** `grep -rnEi "(openai|anthropic|gemini|whisper|coreml|ollama|chatgpt)" Sources/` returned 0 hits (`ZERO_AI_CLEAN`).
