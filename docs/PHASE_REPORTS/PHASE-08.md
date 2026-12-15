# Phase 8 Report — Smart Timeline

**Date:** 2026-12-16  
**Application Version:** `v0.8.0` (Build `9`)  
**Baseline:** `5b74665` (Phase 7 Transcript Workspace)  
**Database Schema:** `v8_phase8_smart_timeline`  
**Automated Tests:** **54 / 54 PASS** (0 failures, 0 skipped, 0 SwiftUI runtime warnings)  
**Technical Gate 8:** **PASS** (advancing automatically to Phase 9 under the 2026-12-16 `/goal` continuous autonomous execution authorization)

---

## 1. Implemented Scope

### 1.1 Domain Models (`Sources/Domain/TimelineModels.swift` & `PlayerDomainModels.swift`)
- `TimelineMarkerFilterState`: visibility toggle, per-kind `StudyMarkerKind` filters, A-B loop range toggle, hover thumbnail toggle.
- `TimelineZoomWindow`: `1×–8×` zoom window math with clamped center, visible start/end mapping, and millisecond-accurate normalized coordinate conversion for 1–3+ hour lectures.
- `TimelineMarkerCluster`: groups markers whose pixel positions fall within `minSeparationPx` (default `12 pt`) with priority-based primary kind and `+N` cluster badge.
- `ThumbnailCachePolicy`: adaptive timestamp quantization (`0.5s` / `1.0s` / `2.0s` / `5.0s`), `128 MB` disk cap, `120` in-memory LRU cap, `320 px` max width, `0.78` JPEG quality.
- Added backward-compatible `showHoverThumbnails: Bool = true` to `PlayerPreferences`.

### 1.2 Background Thumbnail Extraction & Bounded Cache (`Sources/MediaServices/TimelineThumbnailService.swift`)
- Implemented `public actor TimelineThumbnailService` using `AVAssetImageGenerator` off-main-actor (`Task.detached`) so active `libmpv` playback is never disturbed and unbounded secondary decoders are never spawned.
- Two-tier cache (in-memory LRU + `<sha256>.jpg` disk cache keyed by `mediaIdentityKey + contentFingerprint + fileSize + quantizedSec`) with automatic LRU disk eviction, fingerprint invalidation, immediate cancellation on hover exit/media switch, `clearAllCache()`, and reusable `extractPosterThumbnail(...)` for Phase 9 Media Library.
- **Honest format fallback:** Checks `AVURLAsset.load(.isPlayable)` and video tracks first; containers not supported natively by AVFoundation (e.g., MKV/WebM/TS) return `.unsupportedFormat(...)` cleanly and fall back to the timestamp/marker preview pill without faking thumbnails.

### 1.3 Persistence Migration `v8_phase8_smart_timeline` (`AppDatabase.swift`, `DatabaseBackupService.swift`)
- Added `v8_phase8_smart_timeline` creating `thumbnail_cache_entries` with indexes on `mediaIdentityKey` and `lastAccessedAt`, plus upsert/fetch/delete/clear/LRU-prune helpers.
- Updated `DatabaseBackupService` (`maxSupportedSchemaMigrations = 8`, `appVersion = "0.8.0"`), preserving `.mvpbak` v6/v7 restore compatibility.

### 1.4 Smart Timeline UI & Controls (`TimelineScrubberView.swift`, `PlayerViewModel+Timeline.swift`, `FloatingTransportBarView.swift`, `SettingsView.swift`, `MacVideoPlayerApp.swift`)
- Upgraded `TimelineScrubberView` with clustered color-coded marker ticks, `+N` badges, interactive click-to-seek, `160×90` Liquid Glass hover thumbnail preview + nearest marker label, and `1×–8×` zoom window coordinate mapping.
- Added Smart Timeline menu in `FloatingTransportBarView` (regular density) and inside the `...` overflow menu (compact `800×520` density, zero clipping), Settings toggles + cache size readout + Clear Thumbnail Cache button, and Playback menu shortcuts (`⌥[` / `⌥]` prev/next marker, Timeline Zoom In/Out/Reset, `--timeline-zoom` CLI flag).

---

## 2. Optional Waveform Evaluation (Honest Architectural Decision)

Audio waveform visualization was evaluated and **intentionally deferred/omitted** in Phase 8:
- Generating an accurate timeline waveform for 1–3 hour lecture videos requires decoding full-file PCM audio streams, which introduces significant CPU/memory pressure on the 8 GB Apple Silicon M1 baseline and risks violating non-blocking playback startup and RSS budgets.
- Rather than shipping a fake decorative waveform or risking 8 GB memory pressure, Phase 8 keeps the default timeline clean and focuses on zero-impact `AVAssetImageGenerator` hover thumbnails and study/chapter markers.

---

## 3. Verification Evidence

- **Automated Test Suite (`54 / 54 PASS`, 0 SwiftUI warnings):** Logged in `/tmp/macvideoplayer-evidence/phase-08/final-tests.txt`:
  - `LibmpvIntegrationTests`: **10 / 10 PASS**
  - `DomainAndPersistenceTests`: **33 / 33 PASS** (includes 4 new suites in `Phase8SmartTimelineTests`: `1×–8×` 3h zoom math, marker clustering/filtering, real MP4 thumbnail extraction + cache hit + cancellation + honest MKV fallback + cache clear, `v8` migration + LRU prune + `.mvpbak` restore)
  - `AppPresentationTests`: **11 / 11 PASS** (includes `testPhase8SmartTimelineMarkersHoverThumbnailZoomAndZeroSwiftUIWarnings`)
- **Packaging, Linkage & Zero-AI (`/tmp/macvideoplayer-evidence/phase-08/`):**
  - `Dist/MacVideoPlayer.app`: `48M`, `v0.8.0` Build `9`, `codesign --verify --deep --strict`: valid & satisfies Designated Requirement.
  - `otool -L`: zero external `/opt/homebrew`, `/usr/local`, or workspace paths; dynamic LGPL-only stack.
  - Zero-AI static grep: `ZERO_AI_HITS=0`.
  - Clean-room launch (`--timeline-zoom 2.0 --smoke-exit-after 4`): `openMs=541.1`, `cpu=30.4%`, `rss=153.31MB`, `dropped=1`, `hwdec=videotoolbox`, `tls=true`, `err=none`, all 8 GRDB migrations present, `PRAGMA integrity_check = ok`, 0 FK violations.
- **Screenshots (`docs/PHASE_REPORTS/artifacts/phase-08/`):** Inspected `phase8_timeline_markers_dark.png`, `phase8_timeline_zoom_light.png` (`4×` zoom), and `phase8_timeline_compact_800x520.png` (zero clipping).

---

## 4. Acceptance Matrix & Gate 8 Assessment

| Criterion | Status | Evidence |
|---|---|---|
| Time-accurate background thumbnail extraction & bounded LRU cache | **PASS** | `Phase8SmartTimelineTests` (real MP4 extraction, hit, clear, LRU prune) |
| Non-blocking playback & cancellation on hover exit / media switch | **PASS** | `TimelineThumbnailService` off-actor + `AppPresentationTests` |
| Unified chapter/bookmark/note/question/review markers + clustering + filters | **PASS** | `Phase8SmartTimelineTests` + `AppPresentationTests` |
| A-B loop range visualization & `1×–8×` timeline zoom / fine seek | **PASS** | `TimelineZoomWindow` tests + `phase8_timeline_zoom_light.png` |
| Honest MKV/WebM thumbnail fallback & optional waveform evaluation | **PASS** | `.unsupportedFormat` verified on MKV; waveform decision documented |
| `v7→v8` migration, `.mvpbak` compatibility & zero Phase 1–7 regressions | **PASS** | 54 / 54 PASS, 0 SwiftUI warnings, clean-room `v8` launch |
| Compact `800×520` layout & Zero-AI / LGPL packaging | **PASS** | `phase8_timeline_compact_800x520.png`, `ZERO_AI_HITS=0`, `codesign` |
| Deferred manual checks (Gate 5 DSP, live VoiceOver, PO QA, Developer ID) | **NOT TESTED** | Tracked for Phase 12 / Product Owner |

**Technical Gate 8:** **PASS** — Advancing automatically to Phase 9 (Media Library & Organization) per `/goal` authorization.
