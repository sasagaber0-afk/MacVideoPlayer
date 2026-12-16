# MacVideoPlayer RC5 — Interaction Latency Report

**Build:** v1.0.0-rc5 (Build 17, Release arm64)  
**Machine:** Apple M1, 8 GB RAM, macOS 27.2.1  
**Raw Evidence:** `/tmp/macvideoplayer-evidence/rc5/interaction-latency.txt`

---

## 1. Measured Release Latency vs Targets

Measurements were collected using a Release `-O` arm64 probe (`latency_probe.swift`) linked directly against the Release `Domain`, `Persistence`, `Playback`, `PlayerUI`, `MediaServices`, and `DesignSystem` modules and live `LibmpvPlaybackEngine` / `LibmpvPlaybackSession` playing `sample_h264_aac.mp4`.

| Metric | Samples (`n`) | p50 | p95 | Max | Target | Status |
|---|---:|---:|---:|---:|---:|---|
| **Input-to-visible-feedback** (`Zoom UI` synchronous `MainActor` state update) | 50 | `0.002 ms` | **`0.004 ms`** | `0.022 ms` | p95 ≤ 33 ms | **PASS** |
| **Local control command** (`Play/Pause` round-trip through `PlayerViewModel` + `LibmpvPlaybackSession`) | 30 | `38.282 ms` | **`42.519 ms`** | `42.555 ms` | p95 ≤ 100 ms | **PASS** |
| **Exact Seek command** (`Libmpv` round-trip via `PlayerViewModel.seek`) | 20 | `18.705 ms` | **`21.802 ms`** | `52.638 ms` | p95 ≤ 100 ms | **PASS** |
| **Zoom/Pan engine apply** (`LibmpvPlaybackSession.applyVideoTransform` property diffing) | 50 | `0.054 ms` | **`0.070 ms`** | `0.253 ms` | p95 ≤ 50 ms | **PASS** |

---

## 2. Architectural Mechanisms Achieving Low Latency

1. **Per-Field Optimistic Intent Tracking (`BUG-13`):** `PlayerViewModel` updates UI state synchronously (`0.002 ms` median) before awaiting `LibmpvPlaybackSession`, while `PendingPlaybackIntents` prevents stale `stateStream` frames from flickering the UI back before the engine finishes.
2. **Coalesced Latest-Value Pumps (`BUG-11`, `BUG-16`):** Continuous zoom, pan, canvas resize (`fitToWidth`/`fitToHeight`), video adjustments, audio DSP, subtitle style, and volume sliders coalesce to the latest value per pump turn, eliminating command backlog.
3. **Worker-Side Property Diffing (`LibmpvPlaybackSession`):** `applyVideoTransform` diffs against `lastAppliedVideoTransform` so zoom/pan gestures only touch `video-zoom`, `video-pan-x`, and `video-pan-y` (`0.054 ms` median).
4. **Isolated `PlaybackClockModel` (`BUG-15`):** 15 Hz playback clock updates only invalidate clock-observing subviews (`TransportTimelineRow`, `IntroOutroSkipOverlay`, `LiveClockLabel`, `LiveClockActionButton`, `NoteDraftTimestampLabel`), keeping the main thread free for user input.
5. **Non-Blocking Open Critical Path (`BUG-17`):** Deferring `AVFoundationAuxiliaryInspector` off the critical path of `loadURLIntoSession` reduced 1080p lecture open time in the packaged app from `3751.3 ms` (RC4) to `1041.3 ms` (RC5).

---

## 3. Honest Scope Note

- `latency_probe` measures `PlayerViewModel` and `LibmpvPlaybackSession` command round-trips in Release arm64; AppKit/CoreAnimation compositor-to-glass display photon latency is not measured without a high-speed camera or hardware frame-capture rig (`NOT TESTED` at hardware-photon level).
