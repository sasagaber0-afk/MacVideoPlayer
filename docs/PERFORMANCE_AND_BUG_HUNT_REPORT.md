# MacVideoPlayer — Deep Bug Hunt, Performance Optimization & UX Hardening Report (`v1.0.0-rc3` → `v1.0.0-rc4`)

**Date:** 2026-12-16  
**Baseline:** `v1.0.0-rc3`, Build 15 (`7a42f651700ebc20b721a10ef3a6782b3b72e024`), Schema `v12`  
**Target:** `v1.0.0-rc4`, Build 16, Schema `v12`  
**Platform:** Apple Silicon (`arm64`), macOS 27.2.1 (26B131), Apple M1 8 GB RAM  

---

## 1. Discovered Bug & Bottleneck Ledger

| ID | Severity | Area | Symptom / Reproduction | Root Cause | Fix & Verification | Status |
|---|---|---|---|---|---|---|
| **BUG-01** | **Critical** | SwiftUI / `PlayerViewModel` | Study + Transcript playback felt sluggish; `sample` profile showed `50.5%` (234/463) of Main Thread samples in `NSHostingView.beginTransaction -> AG::Subgraph::update` | `PlayerViewModel.state` was `@Published` across a 114-property `ObservableObject`, invalidating `PlayerWindowView`, `StudyWorkspaceView`, `StudyNotesTabView`, `FloatingTransportBarView.actionsMenu`, and `TranscriptSegmentRowView` at 15 Hz on every `time-pos` tick | Extracted `PlaybackClockModel` (`currentTime`, `bufferedTime`, `duration`) + `setState(_:)` structural diffing; isolated `TransportTimelineRow`, `IntroOutroSkipOverlay`, and `NoteDraftTimestampLabel`. Verified `0` `PlayerViewModel.objectWillChange` events across 40 clock ticks (`RC4PerformanceAndBugHardeningTests`) and `sample` ViewGraph drop from `50.5%` to `1.5%` (28/1841 samples) | **FIXED** |
| **BUG-02** | **Critical** | Playback / Sustained Frame Pacing | Unattended 182s lecture dropped `3,377` frames (`RC3`); 60s 1080p lecture dropped `761` frames | No scoped `ProcessInfo` playback activity assertion, plus `VideoSurfaceContainerView.updateNSView` forced `nsView.needsLayout = true` on every SwiftUI pass and `LibmpvCAOpenGLLayer.scheduleDisplay()` queued uncoalesced `DispatchQueue.main.async` blocks | Removed `nsView.needsLayout = true`; added lock-protected `displayScheduled` coalescing in `LibmpvCAOpenGLLayer` + frame-change guard in `layout()`; added strictly scoped `ProcessInfo.beginActivity([.userInitiated, .idleDisplaySleepDisabled])` active only during `.playing` with `media != nil`. Verified `0` drops on 60s 1080p and `0` drops on 180s lecture | **FIXED** |
| **BUG-03** | **Major** | `LibmpvPlaybackSession` | Idle `LibmpvPlaybackSession` acquired playback activity assertion before any media opened | `mpv_initialize` emits initial `MPV_EVENT_PROPERTY_CHANGE("pause")` (`0`), flipping `.idle` to `.playing` when `currentState.media == nil` | Guarded `handlePropertyChange("pause")` and `updatePlaybackActivityAssertion` on `currentState.media != nil && status != .idle`. Verified in `testLibmpvPlaybackActivityAssertionLifecycle` | **FIXED** |
| **BUG-04** | **Major** | Transport Controls / Latency | Delayed button responses and missed clicks near transparent padding on `.plain` transport icons | `togglePlayPause`, `play`, `pause`, `seek`, `setPlaybackRate`, `setMuted`, `setVolume` waited for worker round-trips before updating UI; `.buttonStyle(.plain)` lacked `.contentShape(Rectangle())` and press feedback | Added optimistic UI state updates (with rollback on error) before awaiting worker execution; added `MVPTransportIconButtonStyle` with `.contentShape(Rectangle())` and immediate press scale/opacity feedback | **FIXED** |
| **BUG-05** | **Major** | Video / Audio / Subtitle Studio | Rapid zoom, pan, volume, EQ, and subtitle slider drags queued unbounded `Task`s and wrote SQLite on every tick; `applyVideoTransform` re-set unchanged `vf`, `video-crop`, `video-rotate`, `panscan` | `commitVideoStudioState` / `commitAudioProcessingState` / `updateSubtitleStyle` / `setVolume` spawned a `Task` per event and called synchronous `database?.save*` on `@MainActor` | Added latest-value coalescing pumps (`pendingVideoTransform`, `pendingVideoAdjustments`, `pendingAudioProcessing`, `pendingSubtitleStyle`, `pendingVolumeTarget`), 250ms debounced persistence (flushed on media switch/shutdown), and worker-side property diffing in `LibmpvPlaybackSession`. Verified in `testZoomPanAndSliderCoalescingSettlesToExactFinalStateWithoutBacklog` | **FIXED** |
| **BUG-06** | **Major** | Timeline Scrubber | Clicking a timeline marker triggered **two** consecutive seeks (`onMarkerSelected` + `onSeek`); scrubber drag lacked preview seeks; `scrubPreviewSeek` could overwrite final `.exact` seek | `TimelineScrubberView.markerTickView` invoked both `onMarkerSelected` and `onSeek`; `scrubPreviewSeek` was not cancelled by `seek(to:mode:)` | Fixed `markerTickView` to invoke `onMarkerSelected` exclusively when provided; added throttled `scrubPreviewSeek` (`.approximate`) cancelled cleanly by `seek(to:mode:)`; cached `cachedTimelineMarkers`; deduplicated `requestHoverThumbnail` by quantized bucket and removed directory `cacheStats()` scan on hover | **FIXED** |
| **BUG-07** | **Major** | Main Thread I/O & Gestures | Every 5s playback tick regenerated security-scoped bookmark data and ran SQLite writes on `@MainActor`; `StudyWorkspaceView.resizeDivider` wrote SQLite on every drag pixel; `onContinuousHover` spawned auto-hide `Task` on every mouse pixel | Synchronous persistence & unthrottled hover/drag callbacks on `@MainActor` | Cached `cachedSecurityBookmarkData` on open; offloaded periodic `persistCurrentPositionIfNeeded(force: false)` to `.utility` background task; debounced `StudyWorkspaceView` panel resize & `toggleInspector` DB saves; throttled `notifyUserHoverActivity()` to `>= 250ms` | **FIXED** |
| **BUG-08** | **Major** | Media Library | Library folder scanning (`fetchLibraryItemSummaries`, `ingestScannedFiles`, `markMissingLocationsOffline`) ran inside `@MainActor` `Task`; unbounded poster extractions competed with playback | `PlayerViewModel+Library.swift` lacked `Task.detached` for DB ingestion and concurrency bounding for `libraryPosterTasks` | Offloaded scan DB reads/writes to `Task.detached(priority: .utility)` while preserving generation + DB-identity safety guards; added `scheduleLibrarySearchQuery` 150ms debounce; bounded `libraryPosterQueue` to max 2 concurrent `.utility` extractions | **FIXED** |

---

## 2. Controlled Before/After Performance Benchmarks (`RC3` vs `RC4`)

Measured on the same Apple M1 (8 GB RAM, macOS 27.2.1), Release `arm64`, speed `1.0x`, VideoToolbox enabled, TLS enabled, disposable `--db-path`.

| Workload | Metric | RC3 (`7a42f65`, Build 15) | RC4 (Build 16) | Delta |
|---|---|---|---|---|
| **1080p Lecture 60s** (`05_Nephrology_Electr`) | Cold Open | 6,153.8 ms | 3,403.4 ms | **-44.7%** |
| | Dropped Frames | **761** | **0** | **-100%** (0 drops) |
| **4K60 60s** (`synth_4k60_65s.mp4`) | Cold Open | 1,366.3 ms | 487.0 ms | **-64.4%** |
| | Dropped Frames | **182** | **25** | **-86.3%** |
| **Study + Transcript 35s** (`--open-study`) | Cold Open | 1,555.1 ms | 796.4 ms | **-48.8%** |
| | CPU | 18.1% | 15.8% | **-12.7%** |
| | Dropped Frames | **784** | **1** | **-99.9%** |
| | `sample` Main Thread ViewGraph | **50.5%** (234/463) | **1.5%** (28/1,841) | **-97.0% share** (33× reduction) |
| **Sustained Lecture >= 180s** (`05_Nephrology_Electr`) | Elapsed Playback | 183.97 s | 180.47 s | Equivalent |
| | CPU | 19.7% | 13.0% | **-34.0%** |
| | Dropped Frames | **3,377** | **0** | **-100%** (0 drops) |
| **`Phase1Bench` Release** | Cold Engine+Window Startup | 904.51 ms | 429.39 ms | **-52.5%** |
| | 4K60 Dropped | 17 | **0** | **-100%** |
| | 4K60 Zoom 1.5x + Pan Dropped | 4 | **0** | **-100%** |
| | Window Resize 5x (800..1600) | 355.1 ms | 283.8 ms | **-20.1%** |
| | 10x Open/Close RSS Delta | +17.30 MB | **-13.38 MB** | Stable / no growth |

### Native Memory, Linkage, Integrity & Zero-AI Checks (RC4)
- **Native `leaks` (`Phase1Bench`):** `11 leaks for 352 total leaked bytes` (all in Apple system frameworks, 0 in `MacVideoPlayer`).
- **Database Integrity (Clean-Room Launch):** `12` migrations (`v1`–`v12`), `PRAGMA integrity_check = ok`, `0` foreign-key violations.
- **Linkage (`otool -L`):** Zero external Homebrew/workspace paths (`ZERO_EXTERNAL_LINKS`).
- **Zero-AI Verification:** `ZERO_AI_HITS=0` across `Sources/`.

---

## 3. Automated Test Suite Results (Post-Final Edit)

- **Suite:** `swift test` (75 / 75 PASS, 0 failures, 0 skipped, 0 SwiftUI `"Publishing changes"` warnings)
  - `LibmpvIntegrationTests`: **10 / 10 PASS**
  - `DomainAndPersistenceTests`: **46 / 46 PASS**
  - `AppPresentationTests`: **19 / 19 PASS** (15 existing + 4 new RC4 performance/coalescing/stress/activity-lifecycle tests in `RC4PerformanceAndBugHardeningTests`)

---

## 4. Remaining Human / External Prerequisites (Not Marked Verified)

1. **Apple Developer ID Signing & Notarization (`BLOCKED`):** Signed locally with `Apple Development`; Developer ID Application cert + `notarytool` notarization/stapling required for public distribution.
2. **Audio Studio DSP Audible Effectiveness & CoreAudio Hotplug (`NOT TESTED`):** Deferred Gate 5 manual listening checks.
3. **Live Interactive VoiceOver Walkthrough (`NOT TESTED`):** Deferred Gate 6 accessibility check.
4. **Physical Multi-Monitor Fullscreen Move (`NOT TESTED`):** Requires physical secondary display.
5. **Product-Owner Final Manual QA & Release Acceptance (`NOT TESTED`).**
