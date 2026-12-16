# Phase 12A Report — Gate 12A Independent Audit Corrections (`v1.0.0-rc2`, Build 14)

**Date:** 2026-12-16  
**Baseline:** `f5aebd4` (`v1.0.0-rc1`, Build 13)  
**Target:** `v1.0.0-rc2` (Build `14`), Database Schema `v11_gate12a_privacy_and_hardening`  
**Final Automated Suite:** **69 / 69 PASS** (`LibmpvIntegrationTests` 10, `DomainAndPersistenceTests` 44, `AppPresentationTests` 15), 0 failures, 0 skipped, 0 SwiftUI runtime warnings  
**Disposition:** **COMPLETE WITH CONDITIONS** (All P0/P1 audit defects resolved and verified; public distribution remains conditional on Apple Developer ID notarization & deferred human/hardware manual QA)

---

## 1. Independent Audit Findings & Resolutions

### 1.1 P0 — Unified Library Media Identity Resolution (`3d373e7`)
- **Root cause:** `LibraryRepository.ingestScannedFiles` duplicated identity matching separately from `StudyRepository.resolveIncomingMedia` (`MediaIdentityMatcher.resolve`), risking content-fingerprint overwrites on inode edits, missing-resource-ID ambiguity, `UNIQUE(urlString)` collisions on path reuse, silent `try?` error swallowing in `PlayerViewModel+Library.swift`, and non-recursive offline false positives.
- **Changes:** Refactored `ingestScannedFiles` to call `resolveIncomingMedia(url:sample:)` + `createMediaItem`/`relinkMediaItem`/`markMediaLocationState` + `setMediaLibraryMember`; added `isRecursive` scoping to `markMissingLocationsOffline`; added `enumerationCompleted` & readability checks in `MediaLibraryScanner`; added `libraryScanGeneration` & error surfacing in `PlayerViewModel+Library.swift`.
- **Tests & Status:** **PASS** — `Gate12AHardeningTests.testUnifiedLibraryIdentityInPlaceEditPathReuseCollisionAndNonRecursiveOffline` (9 scenarios: repeated scan, rename, path reuse, in-place inode edit, partial-fingerprint collision, missing resource IDs, non-recursive offline scope, unreadable folder).

### 1.2 P0 — Remote URL Privacy Across All Persistence Paths (`3d373e7`)
- **Root cause:** `PlayerViewModel` (`loadURLIntoSession`, `persistCurrentPositionIfNeeded`) persisted raw `url.absoluteString` (including `user:password@` and `?token=`) into `recent_media_sessions`.
- **Changes:** Added `NetworkURLValidator.containsSensitiveCredentials` & `persistentSafeURLString(for:)` (`NetworkStreamModels.swift`); enforced sanitized persistence & error/title display in `PlayerViewModel.swift`; blocked silent replay of `REDACTED` URLs (opens `OpenNetworkStreamSheetView` with clear privacy prompt); added `v11_gate12a_privacy_and_hardening` migration (`AppDatabase.swift`) to sanitize existing remote rows while preserving local `file://` history.
- **Tests & Status:** **PASS** — `Gate12AHardeningTests.testV11MigrationSanitizesSensitiveRemoteURLsAndPreservesLocalHistory` (verified zero secrets in SQLite & `.mvpbak`).

### 1.3 P1 — Phase 11 UI & Runtime Wiring (`25e7bb2`)
- **Changes:**
  - **Custom Shortcuts & Focus Isolation:** Added interactive shortcut editor (`SettingsView`), live custom bindings in `ShortcutsReferenceSheet`, runtime execution (`handleCustomShortcut`), and local `.keyDown` monitor (`MacVideoPlayerApp`).
  - **Global Shortcuts (Honest Scope):** Removed inert `globalShortcutsOptIn` toggle; documented system-wide global hotkeys as **DEFERRED / BLOCKED** (requires Accessibility daemon outside App Sandbox).
  - **Scroll Wheel:** Connected `ScrollWheelBehavior` (`.volume`, `.seek`, `.disabled`) via `handleVideoSurfaceScroll` and local `.scrollWheel` monitor scoped to video canvas.
  - **Material Fallback:** Wired `EnvironmentValues.mvpMaterialFallback` into `MVPGlassSurfaceModifier` and root views.
  - **Sleep Timer:** Fixed `handleEndOfFile()` so `.endOfCurrentItem` takes precedence over `repeatMode = .one` and `queue.hasNext`; added controllable `sleepTimerTickInterval`.
  - **Manual Intro/Outro UI & Profile Editing:** Added Intro/Outro range buttons & Auto-Skip toggle in `StudyChaptersAndCardsViews.swift`, `"Update"` button for custom profiles, and explicit error surfacing.
- **Tests & Status:** **PASS** — `AppPresentationTests.testGate12APhase11RealWiringAndStreamingLifecycle`.

### 1.4 P1 — Streaming Lifecycle Integration & TLS Rejection (`25e7bb2`)
- **Changes:** Mapped `stateStream` into `networkStatus` (`connecting`/`buffering`/`streaming`/`failed`), wired real `"Retry Stream"` + `"Cancel"` buttons in `PlayerWindowView.errorOverlay`, added `lastRequestedStreamURL == targetURL` guard in `retryCurrentStream`, and cancelled `networkRetryTask` on media switch.
- **Tests & Status:** **PASS** — `testGate12APhase11RealWiringAndStreamingLifecycle` (HTTP server stop -> failure -> restart -> `retryCurrentStream` recovery, stale retry cancel, AND self-signed HTTPS rejection under `tls-verify=yes`).

### 1.5 P1 — Restore Integration & Rollback Failure Handling (`3d373e7`)
- **Changes:** Added `DatabaseBackupError.restoreAndRollbackFailed`; `restoreBackup` no longer swallows rollback failures; `restoreDatabaseBackup` cancels all DB-dependent tasks before closing DB, avoids silently creating an empty DB on rollback failure, and reloads Phase 9–11 state in `reloadViewModelState`.
- **Tests & Status:** **PASS** — `Gate12AHardeningTests.testRestoreRollbackFailureThrowsRestoreAndRollbackFailedWithoutCreatingEmptyDB`.

### 1.6 P1 — Populated Library Screenshots & Smart Timeline Limitations
- **Populated Library Screenshots:** Seeded real corpus items (`sample_h264_aac.mp4`, `sample_4k_60fps.mp4`, `sample_multitrack.mkv`), offline copy, duplicate copy, resume bars, favorites, and Course/Subject/Collection/Playlist; captured & visually inspected `gate12a_library_populated_grid_dark.png`, `gate12a_library_populated_list_light.png`, `gate12a_library_populated_compact_800x520.png` in `docs/PHASE_REPORTS/artifacts/phase-12a/`.
- **Smart Timeline Limitations:** Preserved `AVAssetImageGenerator` off-actor thumbnailer and honest MKV/WebM timestamp-pill fallback without introducing unbounded secondary decoders.

---

## 2. Final RC2 Verification, Packaging & Sustained Benchmarks

- **Full Suite (`/tmp/macvideoplayer-evidence/gate-12a/final-tests.txt`):** **69 / 69 PASS**, 0 failures, 0 skipped, 0 SwiftUI warnings.
- **Sustained Benchmarks (`v1.0.0-rc2` Build 14, `/tmp/macvideoplayer-evidence/gate-12a/sustained-performance.txt`):**
  - 1080p (5s, 3 runs): `openMs` median `370.6`, CPU `28.0%`, RSS `181.62 MB`, dropped `[0, 1, 0]`, `hwdec=videotoolbox`
  - 4K60 (5s, 3 runs): `openMs` median `456.6`, CPU `27.5%`, RSS `249.27 MB`, dropped `[9, 5, 3]`, `hwdec=videotoolbox`
  - Long Lecture Watch (15s): `openMs=585.4`, CPU `27.1%`, RSS `231.22 MB`, `dropped=5`, `hwdec=videotoolbox`
  - Long Lecture Study+Transcript (15s): `openMs=660.0`, CPU `34.2%`, RSS `223.34 MB`, `dropped=0`, `hwdec=videotoolbox`
- **Packaging & Audit:** `Dist/MacVideoPlayer.app` (`v1.0.0-rc2` Build 14), `.zip` (`19M`, SHA-256 `d36f0e214eeb73c958596692699f7b10ad86f7373d93e619a881423f902b0f50`), `.dmg` (`21M`, SHA-256 `c94cba9fabf1638b9e06d2381d8fe6c59c5d4022a719ae20169c95bb5624881f`). `codesign --verify --deep --strict` valid (`Apple Development`), `otool -L` clean, `ZERO_AI_HITS=0`, clean-room `v11` launch `ok` (11 migrations, 0 FK violations).

## 3. Remaining Human / External Prerequisites (`NOT TESTED` / `BLOCKED`)
- Apple Developer ID Application signing & notarization (`BLOCKED` — credentials unavailable).
- Gate 5 Audio Studio DSP listening & physical CoreAudio device switching/hotplug (`NOT TESTED`).
- Live interactive VoiceOver walkthrough, physical multi-monitor move, and Product-Owner manual QA (`NOT TESTED`).
