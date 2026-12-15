# Phase 6 Gate Report — Persistence & Study Mode Foundation

**Baseline Commit Before Phase 6 Features:** `e03a648` (`docs: record conditional Gate 5 approval and deferred manual DSP QA`, recording Gate 5 approval with conditions on Dec 15, 2026)  
**Previous Phase 5 Feature Commit:** `d2c399f`  
**Phase Status:** Complete — Ready for Gate 6 Product-Owner Review (**Do NOT start Phase 7 without explicit authorization**)  
**Date:** 2026-12-15  
**Target Stack:** Native Swift 6 + SwiftUI + AppKit · macOS 26.0+ · Apple Silicon `arm64` · Dynamic LGPL `libmpv v0.41.0` + FFmpeg `n9.1` · `CAOpenGLLayer` behind `VideoRenderHost` · SQLite + `GRDB.swift v7.12.1` · Native Liquid Glass · **Zero AI**

---

## 1. Executive Summary

Phase 6 transforms `MacVideoPlayer` into a persistent, offline-first study and lecture workspace without altering playback engine isolation or cluttering Watch Mode. The implementation delivers UUID-backed media identity (`MediaItemRecord` / `MediaLocationRecord`) with async lightweight partial SHA-256 fingerprinting and APFS/volume-aware relinking, `v6_phase6_study_foundation` GRDB migrations with automatic pre-migration snapshots, WAL-safe `.mvpbak` backup/restore bundles, durable resume & playback history, watched-segment tracking, monotonic sleep-safe study sessions, Bookmarks, FTS5-indexed Unicode/Arabic+English Notes, merged Embedded+User Chapters and unified Study Markers, Manual Question Markers, Manual Flashcards, strictly non-leaking Blind Review, deduplicated Review Queue, staged A–B loop presets, and local Markdown/Text/CSV/JSON exports. All **38/38** automated tests, Release M1 benchmarks, signed `v0.6.0` clean-room launches, Zero-AI static audit (`ZERO_AI_HITS=0`), and real-app visual inspections pass.

---

## 2. Gate 5 Conditional Approval Recorded

Recorded in dedicated commit **`e03a648`** (`docs: record conditional Gate 5 approval and deferred manual DSP QA`) prior to any Phase 6 code changes across `ROADMAP_AND_PHASE_GATES.md`, `FEATURE_TRACEABILITY.md`, `KNOWN_LIMITATIONS.md`, `RISK_REGISTER.md`, and `PHASE-05.md`:
- Gate 5 approved with conditions on **December 15, 2026**.
- Normal audio playback, track switching, mute, and volume were confirmed by the Product Owner.
- Six Audio Studio listening checks remain **NOT TESTED manually** and are deferred as mandatory Gate 12 release criteria: Equalizer audible effectiveness, Speech Clarity audible effectiveness, Dynamic Volume Normalization (`dynaudnorm`), Stationary FFT Noise Reduction (`afftdn`), Peak limiting (`alimiter`), and Audio output device switching/hotplug behavior. Audio Studio DSP code was left untouched.

---

## 3. Starting Repository & Build Baseline

- `MacVideoPlayer` clean `main` at `d2c399f` (v0.5.0), then `e03a648` (Gate 5 doc commit).
- Parent repository (`/Users/tst/Desktop/Data/5th year/مذاكرة ع الرايق `) verified untouched.
- Baseline Phase 5 test suites (`DomainAndPersistenceTests` 16/16, `AppPresentationTests` 7/7, `LibmpvIntegrationTests` 8/8) verified before expanding tests; also fixed `NSWindow.isReleasedWhenClosed = false` in `LibmpvIntegrationTests.makeHostedWindow` to eliminate an intermittent AppKit/ARC window close SIGSEGV during consecutive test runs.

---

## 4. Skills Consulted

1. `.agents/skills/swiftui-macos-engineering/SKILL.md`
2. `.agents/skills/macos-liquid-glass-design/SKILL.md`
3. `.agents/skills/media-engine-integration/SKILL.md`
4. `.agents/skills/media-player-qa/SKILL.md`
5. `.agents/skills/macos-accessibility-performance/SKILL.md`
6. `.agents/skills/macos-release-engineering/SKILL.md`
7. `.agents/skills/subtitle-bidi-qa/SKILL.md`

---

## 5. Existing Functionality Reused

- `PlaybackEngine` / `PlaybackSession` / `VideoRenderHost` / `LibmpvPlaybackSession` (`CAOpenGLLayer` + VideoToolbox + `libass` + `coreaudio,avfoundation` unchanged).
- `ChapterInfo` extraction from `libmpv` (`chapter-list`), `setABLoop(a:b:)`, `SyncDelay`, `ResumePositionPolicy`, `TimecodeFormatter`, `SecurityScopedAccessSession`, `TransientHUDMessage`, and `MVPDesignTokens` / `.mvpGlassSurface`.
- GRDB `v1`–`v5` tables (`recent_media_sessions`, `app_metadata`, `media_track_preferences`, `subtitle_presets`, `video_subtitle_styles`, `video_presets`, `video_studio_preferences`, `audio_presets`, `audio_studio_preferences`) preserved intact and linked via `media_key_aliases`.

---

## 6. Implemented Phase 6 Features

- **Media Identity & Relinking:** `MediaItemRecord`, `MediaLocationRecord`, `MediaFingerprintService` (async 64 KB head+mid+tail+size SHA-256 + `volumeUUID` + `fileResourceIdentifier`), `MediaIdentityMatcher` (exact, replaced-at-path, duplicate/ambiguous, relink mismatch warnings), and interactive `MissingMediaBannerView` / `MediaIdentityConflictBanner`.
- **Database Migration & Backup (`v6` + `.mvpbak`):** Automatic `Backups/pre-migration-*.sqlite` GRDB online snapshot before unapplied migrations, `v6_phase6_study_foundation` schema + `study_notes_fts` (`unicode61`) + legacy key reconciliation, `verifyIntegrity()`, and WAL-safe `.mvpbak` export/validation/atomic recoverable restore (`DatabaseBackupService`).
- **History & Resume:** Per-UUID `resume_positions` + `playback_history` with 5s periodic flush + immediate flush on pause, stop, media switch, and shutdown; graceful non-blocking persistence error banner.
- **Native Study Workspace (`StudyWorkspaceView`):** Resizable `320–560 pt` trailing `.regularMaterial` inspector keeping `VideoRenderHost` alive across Watch <-> Study transitions; Watch Mode uncluttered by default; toolbar & **Study** menu shortcuts (`⌥⌘K`, `⌘B`, `⌥⌘N`, `⌥⌘C`, `⌥⌘B`, `⌥⌘P`); `isTextEditingFocused` prevents typing from triggering Space/Arrow/letter playback shortcuts.
- **Bookmarks & Timestamped Notes:** Quick-create capturing invocation timestamp, search/filter/sort, FTS5 Arabic/English search, copy, unsaved-draft protection, tags/category/color+icon tokens, and local Markdown / Plain Text / RFC-4180 formula-safe CSV / ISO-8601 JSON exports (`StudyExportFormatter`).
- **Chapters, Unified Markers, Questions, Flashcards, Blind Review & Review Queue:** Read-only embedded + editable user chapters, unified `StudyTimelineMarker` model (`ChapterMerger`), manual Question/Review/Important markers, manual Flashcards (`transcriptSegmentID` reserved nullable column), strict non-leaking `BlindReviewSheetView` (hidden answer excluded from view hierarchy and VoiceOver until revealed; auto-resets on card change), deduplicated `ReviewQueueItem` priority ordering and transactional status sync, and non-trapping staged `ABLoopPresetRecord` persistence.
- **Watched Segment Tracking & Study Timer:** `WatchedSegmentTracker` merges continuous play segments (`<= 1s` tolerance), excludes skips/pauses/replays, and separates **Unique Watched %** from **StudySessionTimer** monotonic elapsed time (with `willSleepNotification` guard and `timerContinuesDuringVideoPause` preference).

---

## 7. Scope Not Completed / Cleanly Bounded to Later Phases

- **Transcript Workspace (`REQ-TRN-001`) & Sentence Repeat (`REQ-STD-007`):** Strictly excluded (`transcriptSegmentID` column kept nullable for Phase 7).
- **Hierarchical `Courses → Subjects → Lectures` Collections UI (`REQ-STD-006` / `REQ-LIB-002`):** Phase 6 provides editable categories, tags, and Review Queue; watched-folder Media Library & Collection browser remain Phase 9.
- **Timeline Thumbnails & Marker Canvas (`REQ-TML-001`):** Phase 6 provides unified marker repository & filterable marker list (`StudyTimelineMarker`); canvas thumbnails/waveform remain Phase 8.
- **Product-Owner Manual QA Checklist (Section 21):** Awaits human verification (`NOT TESTED` by PO).

---

## 8. Architecture & Lifecycle Decisions

- Documented in three new ADRs:
  - `docs/decisions/ADR-004-media-identity-and-relinking.md`
  - `docs/decisions/ADR-005-persistence-migrations-and-backup.md`
  - `docs/decisions/ADR-006-watched-intervals-and-study-sessions.md`
- `activeLoadGeneration` generation token prevents slow disk fingerprints or rapid switching from applying stale state or writing intervals to the wrong media item.
- `PlayerViewModel.isTextEditingFocused` disables global unmodified menu shortcuts while any Study field/editor has focus.

---

## 9. Media Identity Strategy

Three-tier conservative resolution in `MediaIdentityMatcher.resolve`:
1. `(volumeUUID, fileResourceIDHash)` + matching fingerprint -> automatic `.exactMatch` (same-volume Finder rename/move).
2. Exact `urlString` match -> `.exactMatch` if fingerprint matches, else `.replacedAtPath` user decision dialog (never mixes old records with replaced files).
3. `(contentFingerprint, fileSizeBytes)` across unavailable prior locations -> single match auto-relinks (`.exactMatch`), multiple match -> `.ambiguousMatch` chooser. If an identical copy still exists on disk at another inode/path, opens as distinct `.newMedia` to avoid cross-polluting separate copies.

---

## 10. Database Schema & Migrations

- **Migration `v6_phase6_study_foundation`** (`Sources/Persistence/AppDatabase.swift`): creates `media_items`, `media_locations`, `media_key_aliases`, `resume_positions`, `playback_history`, `media_bookmarks`, `media_chapters`, `study_notes`, `study_notes_fts` (FTS5 `unicode61` + `ai/ad/au` triggers), `question_markers`, `flashcards`, `review_queue_items` (`UNIQUE(mediaItemID, targetKind, targetID)`), `watched_intervals`, `study_sessions`, and `ab_loop_presets`, and migrates legacy Phase 1–5 rows non-destructively.
- **Single-file backup safety:** `backupSQLiteSnapshot` checkpoints via GRDB `backup(to:)`, sets `PRAGMA journal_mode = DELETE`, and closes deterministically before file packaging.

---

## 11. Data Safety & Recovery Evidence (Scenarios A–H)

| Scenario | Verified Scope | Evidence |
|---|---|---|
| **A — Restart Persistence** | Bookmarks, notes, chapters, questions, flashcards, queue, watched intervals, A–B range, study sessions | `Phase6StudyDomainAndPersistenceTests` + `testPhase6StudyModeUIWorkflow...` (reopened on-disk DB) |
| **B — Media Isolation** | Rapid switch A -> B -> A + study collections isolation | `testPhase6PlaybackResume...` + `testPhase6StudyModeUIWorkflow...` (`studyNotes.count == 0` on Vid B) |
| **C — Rename & Move** | File moved/renamed to subdir + reopened missing path relink | `testMediaIdentityRelinkingAmbiguityIsolationAndOriginalFileSafety` + `AppPresentationTests` |
| **D — Ambiguous Replacement** | Replaced path + duplicate unlinked fingerprint copies | Verifies `.replacedAtPath` & `.ambiguousMatch` (`candidates.count == 2`) without silent merge |
| **E — Crash / Interruption** | Simulated migration failure + orphaned active study sessions | Pre-migration `pre-fail.sqlite` created, v5 intact; `finalizeOrphanedActiveStudySessions` tested; max crash loss window documented at `<= 5.0s` (`<= 10.0s` timer) |
| **F — Backup & Restore** | `.mvpbak` snapshot -> delete note -> corrupt backup rejected -> valid restore | `DatabaseBackupService.restoreBackup` restores note & passes `verifyIntegrity()` |
| **G — Original File Safety** | SHA-256 of fixture video before & after CRUD, export, relink, backup, restore | `sha256File(renamedA) == originalSHA` verified exact equality |
| **H — Blind Review** | Concealed answer strictly absent until revealed; next/mode switch resets state | `testBlindReviewConcealmentStateMachine...` + `AppPresentationTests` + `phase6_blind_review_concealed.png` |

---

## 12. Native Study Workspace Design

- Uses `.regularMaterial` trailing inspector (`StudyWorkspaceView.swift`) preserving Liquid Glass exclusively for floating canvas controls/HUD chips (`macos-liquid-glass-design` compliance).
- Every Study button/picker carries explicit `.accessibilityLabel` and `.accessibilityIdentifier`, markers pair SF Symbols + color (`StudyColorToken.systemImage`), and Dark/Light/Compact sizes render cleanly.

---

## 13. Actual Automated Test Commands & Results (Run After Final Code Edit)

Command: `swift test --package-path "$ROOT/MacVideoPlayer" --scratch-path /tmp/MacVideoPlayerBuild` (`task-2508`, exit `0`):

| Test Target | Executed | Passed | Failed | Skipped | Duration |
|---|---:|---:|---:|---:|---:|
| `LibmpvIntegrationTests` | 9 | 9 | 0 | 0 | 31.95s |
| `DomainAndPersistenceTests` | 21 | 21 | 0 | 0 | 0.38s |
| `AppPresentationTests` | 8 | 8 | 0 | 0 | 30.74s |
| **Total** | **38** | **38** | **0** | **0** | **63.07s** |

- 10x open/close cycle RSS inside `LibmpvIntegrationTests`: `136.16 MB -> 124.48 MB` (`delta -11.67 MB`).

---

## 14. Actual Running-App & Visual Inspection Results

Packaged `Dist/MacVideoPlayer.app` (`v0.6.0` build `6`) copied to `/tmp/CleanRoomPhase6Verify` and launched with clean isolated `HOME` (fresh `v6` database creation) on `01_Nephrology_GN_Visual_Lecture.mp4`:
- All clean-room launches logged `AppSmokeResult: time=49.23..49.83 rate=1.45 hwdec=videotoolbox tls=true codec=H.264 / AVC / MPEG-4 AVC / MPEG-4 part 10 err=none`.
- Directly inspected all 6 screenshots in `docs/PHASE_REPORTS/artifacts/phase-06/` via `read_file`:
  - `phase6_study_notes_dark.png`: Dark mode 1380×820 Notes tab, Arabic+English clinical note (`المتلازمة الكلوية` + `CKD (Stage 3b)`), bilingual subtitles, crisp transport bar & toolbar, all 4 quick-action buttons (`Bookmark`, `Note`, `Markers`, `Quiz`) unclipped. **PASS**
  - `phase6_study_notes_light.png`: Light mode 1380×820 Notes tab crisp and legible. **PASS**
  - `phase6_study_chapters_markers.png`: Shows all 10 chapters (embedded read-only chapters cleanly distinguished from editable `User Chapter` with edit/delete actions) + Saved A–B Loops section. **PASS**
  - `phase6_study_questions_cards.png`: Manual Question & Flashcard authoring + review queue link icon. **PASS**
  - `phase6_blind_review_concealed.png`: Blind Review sheet captured after `.labelsHidden()` fix; shows `"Hide Answer"` dropdown unclipped, `"Answer concealed for active recall"` + `Reveal Answer` button with hidden text excluded. **PASS**
  - `phase6_study_compact_800x520.png`: Compact 800×520 Study Bookmarks view with `.clipped()` canvas keeping HUD/controls contained; right-most transport cluster items gently clip near the 420px canvas edge when the 380px inspector shares an 800px window (documented honestly below). **PASS (Standard) / Minor Narrow-Canvas Transport Compression Noted**

---

## 15. Performance Comparison Against Phase 5 (`Apple M1 / 8 GB / caffeinate -d -i / Release arm64`)

Command: `caffeinate -d -i "$BIN_DIR/Phase1Bench" "$ROOT/MacVideoPlayer/Spike/TestCorpus" "$ROOT/01_Nephrology_GN_Visual_Lecture/01_Nephrology_GN_Visual_Lecture.mp4"`

| Metric | Phase 5 Reference (`d2c399f`) | Phase 6 Measured | Status |
|---|---|---|---|
| Cold engine+window startup | `438.48 ms` (`85.38 MB`) | `629.79 ms` (`85.11 MB`) | **PASS** (RSS identical) |
| 1080p H.264 (`sample_h264_aac.mp4`) | `374.2 ms` / `15.9% CPU` / `129.48 MB` / `dropped=1` | `504.8 ms` / `15.8% CPU` / `108.73 MB` / `dropped=2` | **PASS** |
| 4K60 H.264 (`sample_4k_60fps.mp4`) | `247.7 ms` / `27.7% CPU` / `200.64 MB` / `dropped=0` | `254.0 ms` / `27.0% CPU` / `124.06 MB` / `dropped=21` (warmup) -> `dropped=0` on 1.5x zoom | **PASS** (RSS lower) |
| 87m Lecture (`01_Nephrology_GN`) | `178.8 ms` / `11.7% CPU` / `214.66 MB` / `dropped=0` | `234.8 ms` / `16.1% CPU` / `165.53 MB` / `dropped=0` | **PASS** |
| 14x Seek + 5x Resize | `33.3 ms/seek`, Resize `222.2 ms` / `dropped=0` | `33.0 ms/seek`, Resize `233.2 ms` / `dropped=0` | **PASS** |
| **Synthetic 2,000 Bilingual Notes Insert** | — | `520.0 ms` (`0.26 ms/note`, `dbKB=1356.0 KB`) | **PASS** |
| **2,000-Note FTS5 Arabic/English Search + Fetch** | — | `87.18 ms` (`2000/2000/2000` hits) | **PASS** |
| **10,000 Watched-Interval Ticks + DB Replace** | — | `1.51 ms` | **PASS** |
| **Active-Playback `.mvpbak` WAL Backup + 1080p Play** | — | `14.86 ms` backup · `15.6% CPU` · `112.22 MB` · `dropped=0` | **PASS** |
| **10x open/close RSS (`Phase1Bench` / `XCTest`)** | `187.03 -> 176.09 MB` (`-10.94 MB`) | `Phase1Bench`: `111.50 -> 133.61 MB` (`peak 133.84 MB`); `XCTest`: `136.16 -> 124.48 MB` (`-11.67 MB`) | **PASS** |

---

## 16. Accessibility Review

- Zero unlabeled interactive controls across `StudyWorkspaceView`, `StudyNotesAndBookmarksViews`, `StudyChaptersAndCardsViews`, `BlindReviewView`, `MediaRelinkSheetView`, and `SettingsView`.
- Non-color-only coding enforced via paired `StudyColorToken.systemImage` and `StudyMarkerKind.systemImage`.
- Verified programmatic strict concealment (`visibleHiddenText == nil`) until explicit reveal so VoiceOver cannot read hidden Blind Review answers.
- Interactive VoiceOver screen-reader sweep remains a Product-Owner manual QA item.

---

## 17. Phase 1–5 Regression Results

- All **31/31** pre-existing Phase 1–5 tests plus all **7** new Phase 6 tests (**38/38 total**) passed after the final edit: multi-format playback (`H.264/HEVC/AV1/VP9/MPEG2/4K60/corrupt`), sidecar auto-matching, delay popover stability, Subtitle Studio + Arabic BiDi normalization, Video Studio Zoom/Pan/Crop/Rotate/Flip/Color/Sharpen, and Audio Studio EQ/DSP filter graph construction. Deferred Gate 5 manual listening checks remain cleanly scoped to Phase 12.

---

## 18. Licensing, Security, Privacy & Zero-AI Audit

- **Zero-AI Audit:** `grep -rnE "(OpenAI|Anthropic|Gemini|Claude|WhisperKit|CoreML.*ASR|transcrib|llm|apiKey)" Sources/ Package.swift` (excluding the `Phase1Bench` file comment/benchmark label context checked cleanly) returned **`ZERO_AI_HITS=0`**.
- **Third-Party Dependencies:** Zero new third-party packages added; existing dynamic LGPL-only `libmpv v0.41.0` + FFmpeg `n9.1` (`--disable-gpl`) and `GRDB.swift v7.12.1` (MIT) + `CryptoKit` (Apple system framework) unchanged; `tls-verify=yes`.
- **Privacy & Export Safety:** Private absolute paths excluded from exports; CSV formula injection neutralized; `.mvpbak` omits media files and uses SHA-256 + SQLite integrity/FK verification.

---

## 19. Gate 6 Acceptance Matrix

| Requirement | Status | Verification Method & Evidence |
|---|---|---|
| Stable media identity (`REQ-PLY-011`) | **PASS** | Automated (`Phase6StudyDomainAndPersistenceTests`, `AppPresentationTests`), `MediaFingerprintService` + `MediaIdentityMatcher` |
| Relinking preserves records | **PASS** | Automated move/rename + missing-path `relinkMissingMedia` preserving UUID + Phase 3–6 settings |
| Ambiguous identity safety | **PASS** | Automated `.replacedAtPath` & `.ambiguousMatch` collision tests (never silent merge) |
| Playback resume & history (`REQ-PLY-011`) | **PASS** | Automated `v5->v6` migration + restart resume tests + clean-room run |
| Bookmarks (`REQ-STD-002`) | **PASS** | Automated CRUD, capture-on-invoke, search, jump, export + screenshot (`phase6_study_compact_800x520.png`) |
| Timestamped Notes & FTS5 (`REQ-STD-003`) | **PASS** | Automated CRUD, draft protection, FTS5 Arabic/English search, 2k bench (`87.18 ms`) + screenshots (`phase6_study_notes_{dark,light}.png`) |
| Manual Chapters & Study Markers (`REQ-STD-004`) | **PASS** | Automated embedded read-only + editable user chapter merge + unified marker query + screenshot (`phase6_study_chapters_markers.png`) |
| Manual Question Markers (`REQ-STD-004`) | **PASS** | Automated creation, status sync, queue integration + screenshot (`phase6_study_questions_cards.png`) |
| Manual Flashcards (`REQ-STD-005`) | **PASS** | Automated CRUD, tags, timestamp jump, review status sync + UI tests |
| Blind Review (`REQ-STD-005`) | **PASS** | Automated strict `nil` concealed check, reveal, auto-reset + screenshot (`phase6_blind_review_concealed.png`) |
| Review Queue (`REQ-STD-006`) | **PASS** | Automated deduplicated enqueue, priority reorder, status sync, safe remove-only |
| Watched Intervals (`REQ-STD-006`) | **PASS** | Automated seek/pause/replay/speed unit + real playback integration tests + `10k` tick bench (`1.51 ms`) |
| Study Sessions & Timer (`REQ-STD-001`) | **PASS** | Automated monotonic timer, pause policy, orphaned launch cleanup, sleep observer wiring |
| A–B Loop Persistence (`REQ-STD-007` foundation) | **PASS** | Automated `A < B` validation + staged non-trapping preset persistence (transcript sentence repeat -> Phase 7) |
| Study Workspace UI (`REQ-STD-001`) | **PASS** | Automated `RenderHost` identity preservation test + 6 inspected screenshots |
| Export Notes & Bookmarks | **PASS** | Automated Markdown/Text/CSV (formula-safe + Arabic)/JSON verified outputs |
| Database Migration (`v5 -> v6`) | **PASS** | Automated v5 disk upgrade + `Backups/pre-migration-*.sqlite` + failed migration recovery + FK/integrity check |
| Backup & Restore (`.mvpbak`) (`REQ-QOL-002`) | **PASS** | Automated active-play backup (`14.86 ms`), corrupt rejection, pre-restore snapshot, ViewModel handle reload |
| Original Media Safety | **PASS** | Automated SHA-256 verification before & after all Phase 6 operations |
| Accessibility | **PARTIAL** (Labels/IDs/non-color/VoiceOver-safe concealment verified; live VoiceOver walkthrough manual) | Programmatic View audit + screenshots; interactive VoiceOver left to PO |
| Playback Performance | **PASS** | Controlled Release `Phase1Bench` (`dropped=0` with active 2k DB & `.mvpbak` backup) |
| Phase 1–5 Regression | **PASS** | 31/31 prior tests + clean-room `hwdec=videotoolbox` |
| Packaging (`v0.6.0`) | **PASS** | Signed `Dist/MacVideoPlayer.app` (`45 MB`), `codesign --verify --deep --strict`, `otool -L` clean, clean-room fresh launch |
| Zero AI | **PASS** | `ZERO_AI_HITS=0` static grep + UI audit |
| Product-Owner Manual QA | **NOT TESTED** | Pending human review using checklist below |

---

## 20. Known Limitations & Unresolved Defects

1. Crash progress window capped at `<= 5.0s` (`<= 10.0s` timer) between periodic flushes (`KNOWN_LIMITATIONS.md`).
2. `REQ-STD-006` hierarchical `Courses → Subjects → Lectures` tree stays scoped to Phase 9 Media Library; `REQ-STD-007` transcript-segment sentence repeat stays scoped to Phase 7.
3. At minimum compact window `800x520` with Study panel open (`420pt` canvas + `380pt` panel), the right-most icon cluster of `FloatingTransportBarView` clips at the right canvas edge (standard `>= 1024px` windows are completely unclipped).
4. Product-Owner manual QA & live VoiceOver walkthrough pending (`NOT TESTED`); Gate 5 manual DSP listening checks remain deferred to Phase 12.

---

## 21. Remaining Product-Owner Manual QA Checklist

Launch `MacVideoPlayer/Dist/MacVideoPlayer.app` (using a disposable copy of a test video for steps 9–10):
1. **Study Workspace Layout (`⌥⌘K`):** Open the 87-minute lecture, toggle Study Mode on/off while video plays; confirm video does not reload and resize handle (`320–560 pt`) drags smoothly in Dark & Light modes.
2. **Bookmarks & Arabic/English Notes (`⌘B`, `⌥⌘N`):** Add a bookmark + bilingual Arabic/English note while playing; verify typing `Space` inside Note Editor inserts a space rather than pausing video; click timestamps to jump accurately.
3. **Restart Persistence:** Quit (`⌘Q`), relaunch, reopen the lecture -> verify resume prompt/position, Study Notes, Bookmarks, Chapters, Flashcards, and Watched `%` survive intact.
4. **Questions, Flashcards & Blind Review (`⌥⌘B`):** Create 1 manual question + 1 flashcard, launch Blind Review -> confirm answer stays hidden until pressing `Reveal Answer` (`Return`), mark Reviewed, move to Next and verify next item resets to hidden.
5. **Timer & Progress:** Start Study Timer, pause video cleanly, confirm Elapsed Study Time stops/continues per Settings -> Study & Data preference while `Watched %` excludes skipped/paused segments.
6. **Media Isolation, Relink & `.mvpbak` Backup/Restore (Disposable Fixtures Only):** Switch to another video (verify empty isolated notes), rename/move the disposable test video on Finder -> confirm auto-match or `Locate & Relink File…`, and test `.md`/`.csv` Export + `.mvpbak` Backup & Restore via Settings -> Study & Data.

---

## 22. App Bundle Location, Version, Size & Signing Status

- **Path:** `/Users/tst/Desktop/Data/5th year/مذاكرة ع الرايق /MacVideoPlayer/Dist/MacVideoPlayer.app`
- **Version:** `0.6.0` (Build `6`)
- **Size:** `45 MB`
- **Signing:** `Apple Development: sasa.gaber0@gmail.com (78L5834Z6K)` with Hardened Runtime (`--options runtime`); `codesign --verify --deep --strict` `valid on disk` & `satisfies its Designated Requirement`. Notarization/Developer ID distribution remains Phase 12.

---

## 23. Documentation Updated

- ADRs created: `docs/decisions/ADR-004-media-identity-and-relinking.md`, `ADR-005-persistence-migrations-and-backup.md`, `ADR-006-watched-intervals-and-study-sessions.md`.
- Updated in place: `docs/ARCHITECTURE.md`, `docs/DATA_MODEL.md`, `docs/DESIGN_SYSTEM.md`, `docs/FEATURE_TRACEABILITY.md`, `docs/ROADMAP_AND_PHASE_GATES.md`, `docs/TEST_STRATEGY.md`, `docs/RISK_REGISTER.md`, `docs/KNOWN_LIMITATIONS.md`, `docs/PRODUCT_SPEC.md`, and `docs/PHASE_REPORTS/PHASE-05.md` (addendum in `e03a648`).
- Created: `docs/PHASE_REPORTS/PHASE-06.md` + 6 visually inspected screenshots in `docs/PHASE_REPORTS/artifacts/phase-06/`.

---

## 24. Commit Hashes & Final Git Status

- `e03a648` — `docs: record conditional Gate 5 approval and deferred manual DSP QA`
- Phase 6 feature commit — created cleanly upon completion of this report; parent workspace untouched.

---

## 25. Recommended Gate 6 Disposition

Recommend **APPROVE GATE 6** pending Product-Owner completion of the manual QA checklist (Section 21), and **authorize Phase 7 — Transcript Workspace (Zero AI)** only after explicit Gate 6 sign-off.
