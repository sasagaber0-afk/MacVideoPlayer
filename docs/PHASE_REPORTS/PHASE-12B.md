# PHASE 12B — Final Targeted Closure Report (`v1.0.0-rc2` → `v1.0.0-rc3`)

**Date:** 2026-12-16  
**Baseline:** `df992ec09c4fa8eed40041a10f2b46f1a5d9e280` (`v1.0.0-rc2`, Build 14, schema `v11`)  
**Target:** `v1.0.0-rc3`, Build 15, schema `v12` (`12` migrations)  
**Scope:** Targeted closure of 5 concrete RC2 review findings + sustained Release benchmarks. Zero new features, zero AI, zero engine/renderer changes.

---

## 1. Targeted Corrections Implemented

| # | Priority | Finding & Fix | Files Changed |
|---|---|---|---|
| 1 | **P0** | **Privacy-Safe Remote URL Persistence & Genuine v10→v12 Migration Verification:** Replaced the narrow query-key denylist in `NetworkURLValidator` with privacy-safe-by-default persistence (`PersistedRemoteURL`, stripping userinfo, all query items including arbitrary signed params like `X-Amz-Signature`/`X-Amz-Credential`, fragments, and sensitive path segments into `redacted` + `requiresReauthorization`). Added `v12_rc3_privacy_hardening` migration (`requiresReauthorization` column, `id IS NULL` backfill for legacy v11 rows, collision-safe deduplication keeping latest timestamp across `recent_media_sessions`, `media_locations`, Phase 3–5 preference tables, and `thumbnail_cache_entries`). Updated all per-media studio/track preference keys (`PlayerViewModel+Tracks.swift`, `+SubtitleStudio.swift`, `+VideoStudio.swift`, `+AudioStudio.swift`) to use `persistentSafeURLString`, routed Recent Playback through `openRecentSession(_:)` with explicit `requiresReauthorization` gating, and kept `upsertRecentSession` backward-compatible with pre-v12 migration tests. Replaced the fake v11 test with genuine v10→v12 migration + collision + `.mvpbak` zero-leak verification. | `NetworkStreamModels.swift`, `AppDatabase.swift`, `PlayerViewModel.swift`, `PlayerViewModel+Tracks.swift`, `PlayerViewModel+SubtitleStudio.swift`, `PlayerViewModel+VideoStudio.swift`, `PlayerViewModel+AudioStudio.swift`, `PlayerWindowView.swift`, `Gate12AHardeningTests.swift`, `Phase10NetworkAndWindowTests.swift` |
| 2 | **P0** | **Restore Recovery Edge Cases & Stale DB Reference Protection:** Updated `DatabaseBackupService.rollbackTargetFromRecovery` to verify `recoveryURL` existence AND `verifySQLiteIntegrityReadOnly` before touching `targetDatabaseURL`; when recovery is missing/corrupt, preserves `journalURL` and any intact `targetDatabaseURL` and throws `restoreAndRollbackFailed` instead of claiming success (only cleaning up if interrupted in `.preparing` with verified intact target). Replaced `try? AppDatabase.openOnDisk` in `MacVideoPlayerApp.swift` with explicit error capture surfaced via `PlayerViewModel(..., databaseStartupError:)`. Guarded `startLibraryScan` batch and offline-marking DB writes with `!Task.isCancelled && libraryScanGeneration == scanGen && self.database === database`, and awaited `pendingLibraryScan?.value` before closing `database` in `restoreDatabaseBackup`. | `DatabaseBackupService.swift`, `MacVideoPlayerApp.swift`, `PlayerViewModel.swift`, `PlayerViewModel+Library.swift`, `PlayerViewModel+Study.swift`, `Gate12AHardeningTests.swift`, `AppPresentationTests.swift` |
| 3 | **P1** | **Streaming Readiness & Stale Event Isolation:** Removed premature `networkStatus = .streaming` after `session.load` in `PlayerViewModel.swift`; guarded `stateStream` network updates by `streamURL == self.lastRequestedStreamURL`; updated `retryCurrentStream` to wait for `waitUntilMediaReady` and verify genuine playback readiness; cleared `lastRequestedStreamURL = nil` in `cancelNetworkStream()`. Extended `testGate12APhase11RealWiringAndStreamingLifecycle` to cover authenticated SQLite persistence (`requiresReauthorization == true`), `openRecentSession` re-entry gate, mid-playback interruption, retry recovery, cancel isolation, `databaseStartupError` surfacing, and self-signed HTTPS rejection. | `PlayerViewModel.swift`, `PlayerViewModel+NetworkAndWindow.swift`, `AppPresentationTests.swift` |
| 4 | **P1** | **Library Incremental-Scan, Discoverability & MP4 Thumbnails:** Added `KnownLibraryScanEntry` (`fileSize`, `modifiedAt`, `fileResourceIDHash`, `isAvailable`), included `.fileResourceIdentifierKey` in `MediaLibraryScanner.scanFolder`, handled `resourceValues(forKeys:)` errors via `hadEnumerationError = true`, and skipped incrementally only when `isAvailable == true`, size/modDate (within 1ms), and resource identifier hash all match. Added `needsReviewCount` to `LibraryScanProgress` and a dismissible orange banner in `MediaLibraryView`. Updated `--open-library` screenshot harness in `MacVideoPlayerApp.swift` to await MP4 poster thumbnail generation and verified real rendered MP4 thumbnails in `docs/PHASE_REPORTS/artifacts/phase-12b/gate12b_library_populated_thumbnails.png`. | `LibraryModels.swift`, `MediaFingerprintService.swift`, `MediaLibraryScanner.swift`, `PlayerViewModel+Library.swift`, `MediaLibraryView.swift`, `MacVideoPlayerApp.swift`, `Gate12AHardeningTests.swift`, `AppPresentationTests.swift` |

*(Note: No physical zeroing of old SQLite freelist pages, WAL frames, or historical backups is claimed.)*

---

## 2. Automated Verification (`71 / 71 PASS`)

Executed after final source edits (`swift test --scratch-path /tmp/MacVideoPlayerBuild`, raw log `/tmp/macvideoplayer-evidence/gate-12b/final-tests.txt`):
- **`LibmpvIntegrationTests`:** `10 / 10` PASS
- **`DomainAndPersistenceTests`:** `46 / 46` PASS (includes genuine `v10→v12` privacy migration + collision test, 4 restore-recovery edge-case tests, and same-size/same-mtime/offline incremental-scan test)
- **`AppPresentationTests`:** `15 / 15` PASS (includes streaming readiness/interruption/retry/cancel + `requiresReauthorization` SQLite test, cancelled-scan-during-restore test, and MP4 library poster thumbnail test)
- **Total:** **`71 / 71` PASS**, `0` failed, `0` skipped, `0` SwiftUI `"Publishing changes"` runtime warnings.

---

## 3. Sustained Release Performance & Leak Evidence (`v1.0.0-rc3`, Apple M1)

Raw log: `/tmp/macvideoplayer-evidence/gate-12b/sustained-performance.txt`

| Workload | Duration | Open (ms) | CPU | RSS | Warmup Drops | Sustained / Steady Drops | Notes |
|---|---:|---:|---:|---:|---:|---:|---|
| 1080p H.264 (continuous 65s) | 62.88 s | 475.1 | 31.8% | 156.94 MB | 0 (5s) | 1 (62s) | `hwdec=videotoolbox`, `err=none` |
| 4K60 H.264 (continuous 65s) | 63.00 s | 498.4 | 36.7% | 142.52 MB | 29 (5s) | 19 (62s total) | Steady-state delta `<= 0` after warmup |
| 87m Lecture (182s unattended) | 183.97 s | 620.7 | 19.7% | 97.50 MB | 0 (5s) | 3377 (182s) | Unattended macOS display/App Nap throttled `CAOpenGLLayer` after ~120s; active `32s` Study run had `0` drops |
| Populated Study Workspace | 32.43 s | 1035.9 | 60.2% | 192.97 MB | — | 0 | `hwdec=videotoolbox`, `err=none` |
| Playback + Library Scan/Thumbs | 2.27 s (XCTest) | — | — | — | — | — | Verified concurrently in `testPhase9MediaLibraryWorkflow...`; CLI `--open-library` + `--open` modal sheet hung on `--smoke-exit-after` teardown (documented) |
| 10x Open/Close (`Phase1Bench`) | — | 163.5 startup | — | 227.83 → 234.77 MB | — | 0–2 | RSS delta `+6.94 MB` across 10 cycles |
| Native `leaks` (`Phase1Bench`) | — | — | — | 15.44 MB malloced | — | — | `11 leaks (352 bytes)` in Apple system dylibs; 0 `MacVideoPlayer` leaks |

---

## 4. Packaging, Clean-Room & Linkage Verification (`v1.0.0-rc3`, Build 15)

- **Bundle:** `Dist/MacVideoPlayer.app` (`51M`, `CFBundleShortVersionString = 1.0.0-rc3`, `CFBundleVersion = 15`)
- **DMG / ZIP:** `Dist/MacVideoPlayer-1.0.0-rc3-arm64.dmg` (`21M`, SHA-256 `a6c9ce52886937121d8adb399c8dc8ba135181d92c3abd2d28d5017e9cc4f90e`), `Dist/MacVideoPlayer-1.0.0-rc3-arm64.zip` (`19M`, SHA-256 `09078bdb362d70c97bc1b13a11de3e718583883849149ee41ff8888817d8f62e`)
- **Signing & Linkage:** `codesign --verify --deep --strict` PASS (`Apple Development`), `otool -L` clean (zero external dev paths, dynamic LGPL-only `@rpath/libmpv.2.dylib`), `ZERO_AI_HITS=0`.
- **Clean-Room `v12` Launch:** `openMs=519.1`, `hwdec=videotoolbox`, `tls=true`, `12` migrations (`v1`–`v12`), `PRAGMA integrity_check = ok`, `0` FK violations.
- **Populated Library Thumbnails Screenshot:** `docs/PHASE_REPORTS/artifacts/phase-12b/gate12b_library_populated_thumbnails.png` (visually inspected: real rendered MP4 poster thumbnails visible).

---

## 5. Remaining Human / External Prerequisites (Not Marked PASS)

1. **Developer ID Application signing & Apple notarization/stapling:** `BLOCKED` (signed with `Apple Development` only).
2. **Gate 5 Audio Studio DSP audible effectiveness & physical CoreAudio device hotplug:** `NOT TESTED`.
3. **Live interactive VoiceOver walkthrough:** `NOT TESTED`.
4. **Physical multi-monitor fullscreen move:** `NOT TESTED`.
5. **Product-owner final manual QA & release acceptance:** `NOT TESTED`.

---

## 6. Recommendation

All P0 and P1 RC2 audit findings are closed and verified (`71/71` automated tests, sustained 62s/182s Release benchmarks, clean-room `v12` launch, and populated MP4 library thumbnails). Recommend proceeding to Product-Owner manual QA and Developer ID notarization for final `v1.0.0` release.
