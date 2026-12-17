# MacVideoPlayer RC8 — Memory, Energy & Database Efficiency Report

- **Version:** `v1.0.0-rc8` (Build 20) vs `v1.0.0-rc7` (Build 19)
- **Hardware / OS:** Apple M1 (8 GB Unified Memory), macOS 27.2.1

---

## 1. Memory Optimizations Implemented

1. **OS Memory Pressure Handler (`PlayerViewModel.installMemoryPressureMonitor`):**
   - Installed a `DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)` (cleanly cancelled on `shutdown()`).
   - On pressure events, `handleMemoryPressure()` clears `libraryPosterCache`, `libraryPosterOrder`, `hoverPreview.thumbnail` / `thumbnailTime`, and invokes `timelineThumbnailService.clearAllCache()`.
2. **Bounded `libmpv` Demuxer Buffers (`LibmpvPlaybackSession.swift`):**
   - Set `demuxer-max-bytes = 67108864` (`64 MiB`) and `demuxer-max-back-bytes = 33554432` (`32 MiB`) to prevent multi-hundred-megabyte demuxer read-ahead growth on 8 GB Apple Silicon systems during long lectures and 4K60 playback.
3. **Binary & Bundle Size Reduction (`Scripts/package_app.sh`):**
   - Enabled `-Xswiftc -whole-module-optimization -Xlinker -dead_strip`, archived `Dist/Symbols/MacVideoPlayer.dSYM` outside `.app`, and ran `strip -x`.
   - Executable binary: `22,996 KB` → **`9,676 KB`** (-58.2%).
   - `.app` bundle: `53,544 KB` → **`42,384 KB`** (-20.8%).

---

## 2. Energy & Idle/Paused Efficiency

1. **SwiftUI ViewGraph Isolation:**
   - Moved `activeStudyElapsedSeconds` (1 Hz study timer) into `StudyClockModel` and hover thumbnail state into `HoverPreviewModel`.
   - Eliminated whole-window `PlayerWindowView` / `FloatingTransportBarView` invalidations every second during Study sessions (`Study+Transcript` CPU dropped from `28.4–29.0%` to **`26.7–27.7%`**).
2. **Paused & Idle Behavior:**
   - `updatePlaybackActivityAssertion` releases `NSProcessInfo.beginActivity([.userInitiated, .idleDisplaySleepDisabled])` immediately when paused, stopped, ended, or unloaded so system display sleep is never blocked while paused/idle.
   - `1080p Paused 15s` CPU dropped from `4.2%` (RC7) to **`3.8%`** (RC8), `rss=212.52 MB`, `phys=237.05 MB`.
   - `Launch Idle 2s` CPU: `2.2–3.8%`, `rss=134.7–134.8 MB`, `phys=83.9–84.0 MB`.

---

## 3. SQLite Performance (`AppDatabase.swift` & `StudyRepository.swift`)

1. **WAL PRAGMAs (`AppDatabase.openOnDisk`):**
   - `PRAGMA foreign_keys = ON`, `PRAGMA busy_timeout = 5000`, `PRAGMA synchronous = NORMAL`, `PRAGMA temp_store = MEMORY`, `PRAGMA cache_size = -16000`, `PRAGMA mmap_size = 67108864`, and `PRAGMA optimize` on `close()`.
2. **Indexed Identity Resolution & Batched Queries:**
   - `resolveIncomingMedia` now queries indexed candidates (`urlString`, `contentFingerprint`, `(volumeUUID, fileResourceIDHash)`) instead of calling `fetchAllMediaItemsAndLocations()`.
   - `StartupSnapshot` (7 reads → 1) and `StudyMediaBundle` (9 reads → 1) consolidate startup and per-media study loading into single read transactions.
   - Verified via `RC8PerformanceAndIconTests.testSQLiteHotQueriesUseIndexes` (`USING INDEX` on all 5 hot queries).
