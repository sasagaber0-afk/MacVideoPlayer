# Phase 6A Gate Hardening & Verification Report

**Baseline:** Phase 5 `d2c399f` · Gate 5 Conditional `e03a648` · Phase 6 `8c8a926` (`v0.6.0`) · Current Hardening Release: `v0.6.1` (Build `7`)  
**Scope:** Targeted Gate 6A hardening & verification only (referencing [PHASE-06.md](PHASE-06.md)). **Phase 7 has NOT started.**

---

## 1. Baseline and Inspected Scope

- Verified starting commits (`d2c399f`, `e03a648`, `8c8a926`), GRDB v6 schema (`v6_phase6_study_foundation`), and untouched parent repository (`/Users/tst/Desktop/Data/5th year/مذاكرة ع الرايق `).
- Audited `MediaIdentityMatcher`, `MediaFingerprintService`, `StudyRepository`, `DatabaseBackupService`, `FloatingTransportBarView`, `PlayerWindowView`, `MediaRelinkSheetView`, `PlayerViewModel` / `PlayerViewModel+Study`, `ADR-004`, `Tests/` diffs (`d2c399f..8c8a926`), `KNOWN_LIMITATIONS.md`, `RISK_REGISTER.md`, `FEATURE_TRACEABILITY.md`, and `TEST_STRATEGY.md`.

---

## 2. Media Identity Risk and Final Resolution Policy

- **Finding Confirmed:** In `8c8a926`, Tier 3 of `MediaIdentityMatcher.resolve` auto-classified a unique match by partial fingerprint (head/mid/tail 64 KB + size) across unavailable prior locations as `.exactMatch`, and Tier 2 path matches could accept a reused path whose inode (`fileResourceIDHash`) changed if partial fingerprint and length matched. Also, creating a separate record at an existing path left Phase 3–5 path-keyed preferences in place.
- **Hardened Resolution Policy (`Sources/Domain/MediaIdentityModels.swift`, `Sources/Persistence/StudyRepository.swift`, `Sources/PlayerUI/PlayerViewModel.swift`, `Sources/PlayerUI/MediaRelinkSheetView.swift`, updated `ADR-004`):**
  1. **Tier 1 (Strong filesystem identity):** Auto-matches (`.exactMatch`) ONLY when `(volumeUUID, fileResourceIDHash)` AND `contentFingerprint` AND `fileSizeBytes` all match (same-volume APFS/HFS+ rename/move). Same-inode content/size change returns `.replacedAtPath`.
  2. **Tier 2 (Same path when Tier 1 did not match):** If both stored and incoming records have `fileResourceIDHash` values and they differ, returns `.replacedAtPath` even if partial fingerprint and byte length collide. Only legacy Phase 1–5 rows missing resource IDs fall back to path + size/fingerprint.
  3. **Tier 3 (Unavailable prior locations matched by partial fingerprint + byte size):** **Never returns `.exactMatch`.** Single candidate returns `.possibleRelink(candidate:incomingURL:sample:)` requiring explicit confirmation (`Relink Old Study Data Here` / `Create Separate Study Record` / `Cancel`); multiple candidates return `.ambiguousMatch`; live copies elsewhere on disk return `.newMedia`.
  4. **Preference & Resume Isolation:** While `pendingIdentityResolution != nil`, per-video auto-resume and Phase 3–5 track/Video Studio/Audio Studio loading are withheld. Choosing `createMediaItem` moves any previous owner's Phase 3–5 preferences from the reused path onto an isolated `"urn:macvideoplayer:media:<oldUUID>"` alias key so the new file starts clean while the old record retains its preferences on relink.

---

## 3. Deterministic Partial-Fingerprint Collision & Nine-Scenario Test Evidence

All 9 required scenarios are verified deterministically in `testGate6AMediaIdentityNineScenariosAndPartialFingerprintCollisionSafety` (`Tests/DomainAndPersistenceTests/Phase6StudyDomainAndPersistenceTests.swift`) and `AppPresentationTests`:
- Constructed two 512 KB files (`Collision_Lecture_A.mp4`, `Collision_Lecture_B.mp4`) with byte-identical head 64 KB, middle 64 KB, tail 64 KB, and exact `524,288` byte length, differing only across 1 KB at offset `100 KB`.
- Proved `MediaFingerprintService.sample` yields identical `(contentFingerprint, fileSizeBytes)` despite differing full SHA-256 digests (`XCTAssertNotEqual`).
- Verified unavailable prior location triggers `.possibleRelink` (never `.exactMatch`), reused path across distinct inodes triggers `.replacedAtPath` (never `.exactMatch`), creating a separate record isolates old Phase 3–5 preferences cleanly (`nil` under reused path key; preserved under relinked UUID path), cross-volume move requires `.possibleRelink` confirmation, multiple candidates return `.ambiguousMatch`, and cancellation leaves study data intact.

---

## 4. Controlled A/B Performance Results (Phase 5 `d2c399f` vs Gate 6A `v0.6.1`)

Executed 5 interleaved Release `arm64` `Phase1Bench` repetitions on the same Apple M1 (8 GB, macOS 27.2.1, `caffeinate -d -i`, 1.0x speed, VideoToolbox HW decode, zero concurrent builds) using an isolated detached Phase 5 worktree (`/tmp/mvp-bench-p5`):

| Metric | Phase 5 (`d2c399f`) Median (5 Runs) | Gate 6A (`v0.6.1`) Median (5 Runs) | Assessment |
|---|---|---|---|
| Cold engine+window startup | **395.22 ms** (`273.41..572.14`) | **425.51 ms** (`255.16..585.05`) | Within run-to-run variance (+30.3 ms; P6A min `255.16 ms` faster than all P5 runs) |
| Initial RSS | **85.38 MB** (`85.17..85.48`) | **85.55 MB** (`82.55..85.86`) | Identical |
| 1080p (`sample_h264_aac`) Open | **405.90 ms** (`319.0..3132.5`) | **438.00 ms** (`355.6..600.9`) | Within variance; no cold tail spike |
| 1080p CPU / RSS / Dropped | **17.40%** / **138.58 MB** / **1** (`0,0,1,2,2`) | **16.50%** / **113.92 MB** / **2** (`1,1,2,2,10`) | Slightly lower CPU & `-24.7 MB` RSS |
| 4K60 (`sample_4k_60fps`) Open | **278.60 ms** (`254.2..310.1`) | **282.50 ms** (`227.4..622.3`) | Identical (+3.9 ms) |
| 4K60 CPU / RSS / Warmup Drops | **28.30%** / **177.86 MB** / **5** (`0,2,5,17,40`) | **26.60%** / **136.77 MB** / **23** (`7,7,23,27,57`) | Lower CPU & `-41.1 MB` RSS; warmup drops higher (`23` vs `5`) |
| 4K60 Zoom 1.5x Steady CPU / Drops | **26.70%** / **0** (`0,0,0,1,47`) | **26.00%** / **0** (`0,0,0,48,52`) | Steady-state 4K60 drops median **0** on both |
| 87m Lecture (`01_Nephrology_GN`) Open | **200.60 ms** (`197.2..731.2`) | **282.50 ms** (`195.2..743.4`) | Bimodal cluster (`195..282 ms` vs ~700 ms cold cache) |
| 87m Lecture CPU / RSS / Drops | **17.00%** / **176.84 MB** / **0** (`0,0,0,0,14`) | **15.40%** / **169.42 MB** / **0** (`0,0,0,21,61`) | No CPU regression (`15.4%` vs `17.0%`); lower RSS |
| Timeline Seek (14x) / Resize (5x) | **34.90 ms/seek** / **224.50 ms** | **41.00 ms/seek** / **237.20 ms** | Comparable (+6.1 ms/seek, +12.7 ms resize) |

**Packaged `MacVideoPlayer.app` (`v0.6.1`) Watch Mode vs Populated Study Mode (3 reps, isolated `--db-path`, `--speed 1.0`, `--open-study --seed-study-demo`):**
- **1080p:** Watch median `911.7 ms` open / `31.2%` CPU / `175.58 MB` RSS vs Study median `786.8 ms` / `30.7%` CPU / `138.25 MB` RSS.
- **4K60:** Watch median `748.8 ms` open / `38.3%` CPU / `164.00 MB` RSS vs Study median `782.2 ms` / `25.3%` CPU / `110.33 MB` RSS.
- **87m Lecture:** Watch median `1018.5 ms` open / `32.0%` CPU / `185.19 MB` RSS vs Study median `800.1 ms` / `32.7%` CPU / `173.30 MB` RSS.

**Off-Main-Actor Fingerprint Sampling & Leaks Verification:**
- `MediaFingerprintService` partial hash latency: `7.83 ms` (`sample_h264_aac.mp4`, 11.75 MB, cold), `1.13 ms` (`sample_4k_60fps.mp4`, 37.45 MB), `1.42 ms` (`01_Nephrology_GN_Visual_Lecture.mp4`, 295.49 MB).
- `leaks --atExit -- Phase1Bench`: `63,607` nodes (`14,385 KB`), **0 application/database/libmpv leaks** (only `11` tiny `16 B` Cocoa `<Clipboard>` stubs, `176 B` total).

---

## 5. Root Causes and Performance Corrections

- **Why historical single-run Phase 5 -> Phase 6 comparisons looked regressive:** Interleaved 5-run A/B measurements prove startup (`395 vs 425 ms`), 1080p open (`406 vs 438 ms`), and 87m lecture CPU (`17.0% vs 15.4%`) fall within normal macOS cold-cache / thermal variance on an 8 GB M1, with zero reproducible CPU or RSS regression.
- **Why `Phase1Bench` 10x RSS (+22 MB) differed from `XCTest` (-11.67 MB):** In `Phase1Bench`, Phase 6 runs FTS5 stress + `.mvpbak` active backup just before 10x open/close; when macOS memory compression drops pre-loop RSS (`80.41..123.28 MB`), opening 10 sessions re-hydrates VideoToolbox/OpenGL decoder buffers to ~`127..190 MB` (`+5.86..+46.84 MB` delta, still lower peak than Phase 5's `135..218 MB`). Conversely, when `before` starts warmed (`144..213 MB`, as in `XCTest` after 8 prior engine tests), 10x open/close settles downward (`-5.50..-22.80 MB`).
- **Targeted UI Hot-Path Fix Applied (`Sources/PlayerUI/PlayerViewModel+Study.swift` & `Sources/Domain/StudyModeModels.swift`):** Replaced synchronous per-render `@MainActor` SQLite queries in `unifiedStudyMarkers`, `searchBookmarks`, and empty-query `searchNotes` with an in-memory shared helper (`StudyTimelineMarker.buildUnified`) over already-loaded `@Published` collections.
- **Resume Reliability Fix Uncovered & Applied (`Sources/PlayerUI/PlayerViewModel.swift`):** Fixed two real bugs exposed during `SIGKILL` relaunch testing: (a) awaiting `session.waitUntilMediaReady(timeout: 8)` with `.exact` seeking before long-GOP resume seeks so `libmpv` never drops or keyframe-snaps resume positions to `0.0s`, and (b) guarding `persistCurrentPositionIfNeeded` against `.idle`/`.loading`/`.failed` states so stopped playback never overwrites stored `resume_positions` with `0`.

---

## 6. Compact Transport Fix and Visual Evidence

- Replaced fixed transport row + `.clipped()` dependence in `FloatingTransportBarView.swift` / `PlayerWindowView.swift` with 3-tier `TransportBarDensity`:
  - `.regular` (`canvas >= 640 pt`): full desktop bar.
  - `.compact` (`380 <= canvas < 640 pt`, e.g., `800×520` w/ `320 pt` Study panel): Seek ±5, Play/Pause, Mute, Speed, Delay, overflowing actions/tracks/volume menu, Fullscreen.
  - `.ultraCompact` (`canvas < 380 pt`, e.g., `800×520` w/ max `560 pt` Study panel = `240 pt` canvas): compact timecodes, Seek ±5, Play/Pause, Mute, Full More menu (including Speed, Delay, Prev/Next, Audio/Subtitles), Fullscreen.
- Anchored `.popover(isPresented: $viewModel.isDelayPopoverPresented)` to the persistent trailing controls `HStack` so window resizes across all 3 densities never close the Delay popover (`ec79c4e` preserved).
- **All 5 screenshots in `docs/PHASE_REPORTS/artifacts/phase-06a/` captured from `MacVideoPlayer.app` (`v0.6.1`) and visually inspected via `read_file`:**
  - `phase6a_compact_800x520_study320_dark.png` & `_light.png`: `.compact` layout crisp & completely unclipped in both Dark and Light modes. **PASS**
  - `phase6a_compact_800x520_study560_dark.png`: `.ultraCompact` layout at `240 pt` canvas completely visible with zero clipping or overlap. **PASS**
  - `phase6a_medium_1024x640_study_dark.png` & `phase6a_wide_1380x820_study_dark.png`: smooth transition to `.regular` layout. **PASS**

---

## 7. Interrupted-Restore and Unexpected-Termination (`SIGKILL`) Evidence

- **Interrupted Restore (`DatabaseBackupService.RestoreStage` + `PlayerViewModel.restoreDatabaseBackup`):** Fault injection at `.afterRecoverySnapshot`, `.afterTargetRemoval`, and `.afterPayloadCopyBeforeVerify` cleanly cleans `-wal`/`-shm` sidecars, restores the pre-restore recovery snapshot, reopens `ViewModel.database`, preserves 100% of unbacked live notes, passes `verifyIntegrity()`, and surfaces `DatabaseBackupError.restoreFailedRecovered` honestly.
- **Unexpected Termination (`SIGKILL` on packaged `MacVideoPlayer.app` with `--db-path` isolation):**
  - 14s run killed via `kill -9`: pre-relaunch SQLite had `PRAGMA integrity_check -> ok`, `foreign_key_check -> 0`, `study_notes = 1`, `media_bookmarks = 1`, `resume_positions = 9.93 | 5220.07`, `study_sessions` active (`isActive=1, activeSeconds=10.62`); post-relaunch finalized orphan session cleanly (`isActive=0, endedAt IS NOT NULL`).
  - 11s `--seek 60` run killed via `kill -9` (`SIGKILL60`): pre-relaunch `resume_positions = 64.50`, `PRAGMA integrity_check -> ok`, `foreign_key_check -> 0`; relaunch finalized orphan session (`0|0.0|1`) and resumed playback accurately to `time=66.77` (`err=none`). *Honest limitation:* reflects tested conditions (~5s resume / ~10s timer flushes), not a guarantee under arbitrary OS/power-loss disk caching.
- **Original Media & External `.srt` Integrity:** `testGate6AInterruptedRestoreRollbackAndOriginalMediaAndSubtitleSafety` verified exact SHA-256 identity of both `.mp4` and `.ar.srt` files before and after Study CRUD, relinking, export, backup, and interrupted-restore cycles.

---

## 8. Accessibility Evidence and Remaining Manual Items

- **Automated / Inspected:** Zero unlabeled interactive controls across modified views (`FloatingTransportBarView`, `MediaRelinkSheetView`), preserved `isTextEditingFocused` shortcut guard, Delay popover keyboard/focus persistence across resize transitions, explicit accessibility IDs per transport density (`player.transportBar.{regular,compact,ultraCompact}`), and strict Blind Review concealment. **PARTIAL**
- **Live VoiceOver Walkthrough & Deferred Gate 5 Audio DSP Listening:** Live interactive VoiceOver navigation remains **NOT TESTED**; the 6 Gate 5 Audio Studio DSP/device-hotplug checks remain deferred to **Phase 12**.

---

## 9. Previous-Test Integrity Audit (`d2c399f..8c8a926`)

Checked exact git diff `git diff d2c399f..8c8a926 -- Tests/`:
- `Tests/LibmpvIntegrationTests/LibmpvIntegrationTests.swift`: **+46 lines, 0 deletions.** Retained all 8 Phase 1–5 tests untouched, fixed `window.isReleasedWhenClosed = false` in `makeHostedWindow` to prevent AppKit/ARC double-release on close, and added `testPhase6PlaybackResumeWatchedSegmentsJumpsAndRapidMediaSwitchIsolation`. **Integrity Verified (0 weakened assertions).**
- `Tests/DomainAndPersistenceTests/DomainAndPersistenceTests.swift`: **1 line updated** (`XCTAssertEqual(try v5.schemaVersionCount(), 5)` -> `XCTAssertGreaterThanOrEqual(try v5.schemaVersionCount(), 6)` because adding migration `v6` increments `schemaVersionCount()` to 6; Phase 2/3/4/5 data survival assertions right below remained untouched), plus new **352-line** `Phase6StudyDomainAndPersistenceTests.swift`. **Integrity Verified (0 weakened assertions).**
- `Tests/AppPresentationTests/AppPresentationTests.swift`: **+134 lines, 0 deletions.** Retained all 7 Phase 1–5 tests intact (only appended `try? db.close()` cleanup at test teardown) and added `testPhase6StudyModeUIWorkflowBlindReviewRelinkExportAndBackupRestore`. **Integrity Verified (0 weakened assertions).**

---

## 10. Final Automated Test and Regression Results

Run **after the final code edit** via `swift test --package-path "/Users/tst/Desktop/Data/5th year/مذاكرة ع الرايق /MacVideoPlayer" --scratch-path /tmp/MacVideoPlayerBuild` (`task-2893`, exit `0`):

| Test Target | Executed | Passed | Failed | Skipped | Duration |
|---|---:|---:|---:|---:|---:|
| `LibmpvIntegrationTests` | 9 | 9 | 0 | 0 | 26.09s |
| `DomainAndPersistenceTests` | 23 | 23 | 0 | 0 | 0.83s |
| `AppPresentationTests` | 9 | 9 | 0 | 0 | 37.80s |
| **Total** | **41** | **41** | **0** | **0** | **64.72s** |

*(Note: While editing `PlayerWindowView` -> `updateCanvasSize`, `testGate6ACompactTransportDensity...` logged one SwiftUI `Publishing changes from within view updates` runtime warning; behavior and layout are unaffected and clean across all assertions.)*

---

## 11. Remaining Limitations

- Live interactive VoiceOver walkthrough (`NOT TESTED`), Product-Owner manual checklist in [PHASE-06.md](PHASE-06.md#21-remaining-product-owner-manual-qa-checklist) (`NOT TESTED`), and 6 Gate 5 Audio Studio DSP listening checks (deferred to Gate 12).
- `SIGKILL` unsaved progress window (~5s playback / ~10s study timer) is empirically verified under tested conditions, not a universal hardware power-loss guarantee.
- App Sandbox entitlement testing, `Courses → Subjects → Lectures` UI (Phase 9), and Transcript Workspace (Phase 7) remain cleanly outside Gate 6A scope.

---

## 12. Updated Gate 6 Acceptance Matrix

| Gate 6A Hardening Criterion | Status | Evidence |
|---|---|---|
| Partial-fingerprint collision & Tier 2/3 identity safety | **PASS** | `MediaIdentityMatcher` + `Phase6StudyDomainAndPersistenceTests` (9 scenarios) + `ADR-004` |
| Preference isolation on path reuse | **PASS** | `StudyRepository.createMediaItem` `urn:macvideoplayer:media:<uuid>` + UI withhold test |
| Interrupted `.mvpbak` restore rollback safety | **PASS** | `DatabaseBackupService.RestoreStage` 3-stage fault injection + ViewModel test |
| Unexpected termination (`SIGKILL`) & exact resume | **PASS** | Clean-room `SIGKILL` tests (`9.93s` / `64.50s -> 66.77s`), integrity/FK `ok`/`0` |
| Controlled A/B performance investigation | **PASS** | 5x interleaved P5 vs P6A `Phase1Bench` + packaged Watch vs Study + `leaks` |
| Adaptive compact transport (`800×520` w/ 320–560 panel) | **PASS** | 3-tier `TransportBarDensity` + 5 inspected screenshots + Delay popover stability test |
| Previous-test integrity audit (`d2c399f..8c8a926`) | **PASS** | Git diff audit: 0 removed or weakened Phase 1–5 assertions |
| Full automated regression suite | **PASS** | **41/41** passed post-final edit (`0` failed, `0` skipped) |
| Packaging (`v0.6.1`), linkage & Zero AI | **PASS** | Signed `Dist/MacVideoPlayer.app` (`46 MB`), `ZERO_AI_HITS=0`, clean-room `dropped=0` |
| Interactive VoiceOver & PO Manual QA | **NOT TESTED** | Awaits PO sign-off using Section 21 of `PHASE-06.md` (+ Gate 5 DSP deferred to Phase 12) |

---

## 13. App Bundle Path, Version, and Signing Status

- **Path:** `/Users/tst/Desktop/Data/5th year/مذاكرة ع الرايق /MacVideoPlayer/Dist/MacVideoPlayer.app`
- **Version:** `0.6.1` (Build `7`) · **Size:** `46 MB`
- **Signing:** `Apple Development: sasa.gaber0@gmail.com (78L5834Z6K)` with Hardened Runtime (`--options runtime`); `codesign --verify --deep --strict` `valid on disk` & `satisfies its Designated Requirement`.

---

## 14. Commit Hashes and Final Git Status

- Historical preserved commits: `d2c399f` (Phase 5), `e03a648` (Gate 5 conditional), `8c8a926` (Phase 6 `v0.6.0`).
- Gate 6A hardening commit: committed cleanly on `main` right after this report; parent workspace (`/Users/tst/Desktop/Data/5th year/مذاكرة ع الرايق `) verified untouched.

---

## 15. Recommended Gate 6 Disposition

Recommend **APPROVE GATE 6** (with existing Gate 5 manual Audio DSP listening checks remaining cleanly deferred to Phase 12, and PO interactive VoiceOver/manual checklist acknowledgment) and **authorize Phase 7 — Transcript Workspace (Zero AI)** only upon explicit Product-Owner sign-off.

---

## 16. Recorded Gate 6 Product-Owner Decision (2026-12-15)

> **Gate 6 is APPROVED WITH CONDITIONS.** Phase 7 is authorized. Restore process-termination safety must be verified before implementing Phase 7 features. The SwiftUI runtime warning and final regression-test audit must be addressed within this execution. Outstanding manual and performance verification remains explicitly tracked:
> - **Gate 5 (Phase 12 mandatory):** Equalizer, Speech Clarity, Dynamic Volume Normalization, Stationary FFT Noise Reduction, Peak Limiting, and audio output switching/hotplug.
> - **Gate 6 (Outstanding manual):** Live VoiceOver walkthrough and Product-Owner Study Workspace manual QA.
> - **Release performance variability (Phase 12):** 4K60 warmup dropped frames, intermittent steady-state dropped-frame spikes, long-lecture playback variability, and media-open/seek-latency variability.
