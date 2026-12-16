# MacVideoPlayer RC5 — Concurrency & Data Integrity Report

**Version:** v1.0.0-rc5 (Build 17)  
**Database Schema:** v12 (SQLite + GRDB.swift 7.12.1; all migrations `v1`–`v12` preserved unchanged)

---

## 1. Concurrency Architecture Hardening

### 1.1 Serialized Sequence-Gated Progress Persistence (`ProgressPersistenceCoordinator`)
- **Component:** `Sources/PlayerUI/ProgressPersistenceCoordinator.swift`
- **Mechanism:**
  - `ProgressWriteGateState` maintains a lock-protected monotonic `nextSequence`, `minimumValidSequence`, `lastCommittedSequence`, `databaseGeneration`, and a `commitLock` (`NSLock`).
  - Periodic writes (`force: false`) allocate `(sequence, dbGeneration)` and execute through `actor ProgressPersistenceCoordinator.commit(_:database:)`.
  - Forced writes (`force: true` on pause, stop, media switch, shutdown, database restore) allocate `(sequence, dbGeneration)`, immediately set `minimumValidSequence = sequence` (synchronously invalidating all older periodic writes, even those already executing off-main-actor), and execute under `commitLock` via `commitForcedSynchronously(_:database:)`.
  - Database closure/replacement (`restoreDatabase`, `reloadViewModelState`) calls `gate.advanceDatabaseGeneration()` and `await progressPersistenceCoordinator.drain()`, guaranteeing no in-flight periodic write can touch a closed or replaced `AppDatabase`.

### 1.2 Dirty-State Shutdown Flushing (BUG-09)
- `PlayerViewModel` tracks explicit dirty booleans (`isVideoStudioDirty`, `isAudioStudioDirty`, `isSubtitleStyleDirty`, `isVolumePrefsDirty`, `isStudyWorkspacePrefsDirty`).
- `shutdown()` flushes all dirty preferences synchronously **before** setting `isShutDown = true` or cancelling debounce tasks, then awaits `persistCurrentPositionAndFlush(force: true)`.

### 1.3 Generation-Tagged Studio & Seek Pipelines (BUG-11, BUG-12, BUG-16)
- Every studio coalescing pump (`VideoTransform`, `VideoAdjustments`, `AudioProcessing`, `SubtitleStyle`, `SecondarySubtitlePosition`, `Volume`) tags each queued item with `activeLoadGeneration`.
- `loadURLIntoSession` increments `activeLoadGeneration &+= 1`, clears all pending studio/seek/transport queues, and increments `seekGeneration &+= 1`.
- Canvas resize (`updateCanvasSize`) routes `fitToWidth` / `fitToHeight` updates through `enqueueVideoTransform`, eliminating unbounded `Task` spawns.
- Timeline scrubbing (`scrubPreviewSeek` and `seek(to:mode:)`) chains seeks onto `activeSeekChainTask` and tags preview tasks with `activePreviewSeekTaskID` + `seekGeneration`, preventing out-of-order `.approximate` seeks from superseding a final `.exact` seek.

### 1.4 Per-Field Optimistic Intent Tracking & Authoritative Study Timer Transitions (BUG-13, BUG-14)
- `PendingPlaybackIntents` tracks per-field `(value, generation)` for `status`, `currentTime`, `playbackRate`, `isPitchPreserved`, `volume`, and `isMuted`.
- `enqueueTransportIntent` + `runTransportPumpIfNeeded` serialize transport status commands (`play`, `pause`, `stop`, `restart`) so overlapping commands converge deterministically to the final user intent.
- Command failures roll back only the failed field's intent and reconcile from `session.currentState()`, never clobbering unrelated fields.
- `lastAuthoritativeEngineStatus` is updated exclusively from `session.stateStream` / `syncStateFromSession()` and drives `studyTimerPausedByVideoPause`, ensuring optimistic UI updates never consume Study Timer transitions and manual pauses are never overridden by video resume.

---

## 2. Database & Data Integrity Verification

- **Schema & Migrations:** `v1` through `v12` untouched; backward-compatible.
- **Post-Stress SQLite Integrity (`testRC5HighVolumeStressAndDatabaseIntegrity`):**
  - `PRAGMA integrity_check` → **`ok`**
  - `PRAGMA foreign_key_check` → **`0` violations**
- **Deterministic Concurrency Tests (`RC5AuditRemediationTests` — 8/8 PASS):**
  1. `testBug09ShutdownPersistenceAcrossAllDelaysAndPolicies` (0, 10, 50, 100, 249 ms × 3 policies)
  2. `testBug10StalePeriodicProgressWriteCannotOverwriteForcedSaveOrReplacedDB`
  3. `testBug11And16CrossMediaStudioIsolationAndBoundedResize`
  4. `testBug12ScrubbingConcurrencyAndExactSeekPrecedence`
  5. `testBug13OptimisticSync100OverlappingCommandsAndPerFieldErrorRollback`
  6. `testBug14StudyTimerAuthoritativeTransitionsAndManualPause`
  7. `testBug15PlaybackClockLiveUpdatesWithoutParentInvalidation`
  8. `testRC5HighVolumeStressAndDatabaseIntegrity` (1,000 zoom/pan + 1,000 mixed sliders + 50 rapid media switches)
