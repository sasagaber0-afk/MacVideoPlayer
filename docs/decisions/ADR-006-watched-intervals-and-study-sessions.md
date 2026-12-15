# ADR-006: Watched Segment Tracking and Monotonic Study Session Semantics

- **Status:** Accepted (Phase 6)
- **Date:** 2026-12-15
- **Context:** Conflating highest seek position, raw video runtime, replayed segments, and wall-clock time misrepresents both actual lecture coverage and active study time.
- **Decision:**
  1. `WatchedSegmentTracker` records continuous `[startSec, endSec]` playback segments ONLY while `PlaybackState.status == .playing`. Paused, loading, buffering, idle, and ended periods never accrue watched intervals.
  2. Seek discontinuities (backward jumps `< -0.5s` or forward skips exceeding `max(2.5s, playbackRate * 2.5s)`) close the current segment without counting skipped frames and open a new segment at the landing timestamp. Replayed overlapping or adjacent (`<= 1.0s`) segments merge cleanly via `WatchedIntervalMerger.merge`, so unique watched duration never exceeds actual content watched.
  3. Playback progress metrics distinguish **Current Position**, **Unique Watched Duration / %**, and **Elapsed Study Session Time**.
  4. `StudySessionTimer` accumulates elapsed study duration using monotonic `DispatchTime.now().uptimeNanoseconds`, pauses automatically on macOS sleep (`NSWorkspace.willSleepNotification`), finalizes any interrupted `isActive = 1` rows on next launch without counting terminated time, and defaults `timerContinuesDuringVideoPause = true` (configurable in Settings -> Study & Data) because students frequently pause slides to write notes.
- **Consequences:** Accurate study metrics without unbounded per-tick DB writes (ticks merge in memory and flush every 5s and on pause/switch/shutdown).
