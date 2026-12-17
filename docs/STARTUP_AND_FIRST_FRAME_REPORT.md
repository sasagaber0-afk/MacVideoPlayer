# MacVideoPlayer RC8 — Startup & First-Frame Report

- **Version:** `v1.0.0-rc8` (Build 20) vs `v1.0.0-rc7` (Build 19)
- **Hardware / OS:** Apple M1 (8 GB RAM), macOS 27.2.1 (`arm64`)

---

## 1. Startup Architecture & Optimizations

1. **Single-Transaction `StartupSnapshot` (`AppDatabase.loadStartupSnapshot`):**
   - Replaced 7 separate synchronous MainActor SQLite queries in `PlayerViewModel.init` (`preferences`, `recentSessions`, `studyWorkspacePreferences`, `videoPresets`, `zoomPersistencePolicy`, `audioPresets`, `playbackProfiles`) with one `dbWriter.read` snapshot.
2. **Engine `InitialPlaybackConfig` (`LibmpvPlaybackSession.init`):**
   - Passed `preferredPlaybackSpeed`, `preservePitch`, and `defaultVolume` directly into `initializeEngineOnWorker` before `mpv_initialize`, eliminating 3 extra `workerQueue` async round-trips after launch.
3. **Parallel Media Open (`PlayerViewModel.performSerializedLoad`):**
   - Launched `MediaFingerprintService.sample`, `SecurityScopedAccessSession.makeBookmarkData()`, `db.resolveIncomingMedia` (now $O(1)$ indexed via `urlString`, `contentFingerprint`, `(volumeUUID, fileResourceIDHash)`), and single-transaction `db.loadStudyMediaBundle` in a background `Task.detached` **concurrently** with `session.load(media:)`.
   - Avoided redundant `fetchVideoPresets` / `fetchAudioPresets` DB reads on media open and deferred `refreshAudioOutputDevices()` when output device is `auto`.
4. **Event-Driven Render Context Readiness (`LibmpvCAOpenGLLayer.waitForRenderContextReady`):**
   - Replaced the 4 ms polling + `RunLoop.main.run(until:)` loop in `LibmpvPlaybackSession.load` with a `CheckedContinuation` waiter signaled immediately upon `ensureRenderContext`.
5. **Deduplicated Track/Metadata FFI (`LibmpvPlaybackSession.refreshTracksAndMetadata`):**
   - Added signature check so `FILE_LOADED`, `VIDEO_RECONFIG`, `PLAYBACK_RESTART`, and `track-list/count` events skip redundant full track-list property queries when tracks/resolution/duration are unchanged.
6. **Release Binary Footprint:**
   - WMO + `-dead_strip` + `strip -x` shrunk the executable from `22,996 KB` to `9,676 KB`, reducing page-in footprint on launch.

---

## 2. Measured Startup & First-Frame Comparison (RC7 vs RC8)

### A. Packaged App Smoke Launch (`--smoke-exit-after 2`, fresh DB, 3 reps)
- **RC7:** `WALL_MS = 5358, 4717, 4710` (median `4717 ms`, includes 2000 ms smoke wait + teardown; `cpu=2.1–2.9%`, `rss=131.3–134.6 MB`, `phys=83.7–86.9 MB`).
- **RC8:** `WALL_MS = 5202, 4718, 4697` (median `4718 ms`, `cpu=2.2–3.8%`, `rss=134.7–134.8 MB`, `phys=83.9–84.0 MB`).
- *Honest note:* Cold/warm process launch wall time is dominated by dyld loading 12 dynamic LGPL dylibs (`libmpv`, `libavcodec`, `libavformat`, `libavfilter`, `libplacebo`, `libass`, etc.) and SwiftUI/AppKit window server setup (~2.7 s including the 2.0 s smoke timer and graceful `mpv_terminate_destroy` teardown).

### B. Real `latency_probe` First-Frame Stages (`n=3`, visible `NSWindow`)

| Metric | RC7 (p50 / p95 / max) | RC8 (p50 / p95 / max) |
|---|---|---|
| `5_Media_open_to_first_decoded_frame` | `46.746 ms` / `306.198 ms` / `306.198 ms` | `49.357 ms` / **`225.872 ms`** / **`225.872 ms`** |
| `6_Media_open_to_first_GL_rendered_frame` | `41.193 ms` / `76.513 ms` / `76.513 ms` | `42.916 ms` / `218.701 ms` / `218.701 ms` |
| `6b_Media_open_to_window_presented_CATransaction` | `127.753 ms` / `400.500 ms` / `400.500 ms` | **`109.158 ms`** / **`291.351 ms`** / **`291.351 ms`** |

### C. Packaged App Media Open (`openMs` / `firstDecMs` / `firstRenMs`)

| Workload (3 reps) | RC7 | RC8 |
|---|---|---|
| **1080p Lecture (`1.0x`)** | `openMs=321.3–328.0 ms`, `firstDec=246.0–247.0 ms`, `firstRen=250.8–251.1 ms` | `openMs=325.4–342.4 ms`, `firstDec=283.5–294.9 ms`, `firstRen=249.1–262.6 ms` |
| **4K60 Synthetic (`1.0x`)** | `openMs=357.7–420.0 ms`, `firstDec=190.3–238.2 ms`, `firstRen=264.9–273.5 ms` | `openMs=341.2–391.8 ms`, `firstDec=267.7–308.3 ms`, `firstRen=264.7–304.4 ms` |
| **Study + Transcript (`--open-study --seed-study-demo`)** | `openMs=491.0–551.8 ms`, `firstDec=301.7–307.2 ms`, `firstRen=301.5–334.5 ms` | **`openMs=412.5–428.5 ms`** (-19%), **`firstDec=269.0–288.9 ms`**, **`firstRen=256.0–259.8 ms`** (-17%) |

All ordinary local 1080p, 4K60, and Study+Transcript opens complete well under the `500 ms` target (`325–429 ms` end-to-end `openMs`, `249–304 ms` first rendered GL frame).
