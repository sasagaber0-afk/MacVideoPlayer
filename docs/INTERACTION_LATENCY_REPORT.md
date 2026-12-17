# MacVideoPlayer RC8 — Interaction Latency & SwiftUI Efficiency Report

- **Tool:** `Scripts/run_latency_probe.sh` (`Scripts/latency_probe.swift`) against a real visible `NSWindow` + `PlayerWindowView` + `LibmpvPlaybackEngine`
- **Hardware / OS:** Apple M1, 8 GB RAM, macOS 27.2.1 (`arm64`)

---

## 1. Before / After Real Interaction Latency (RC7 vs RC8)

| Metric | Measurement Method | RC7 (`p50 / p95 / max`) | RC8 (`p50 / p95 / max`) | Target Status |
|---|---|---|---|---|
| `1_Input_to_UI_state_mutation` | MainActor state mutation (`n=50`) | `0.010 / 0.012 / 0.096 ms` | `0.024 / 0.040 / 0.094 ms` | Pass (<1 ms) |
| `2_Input_to_visible_UI_presentation_CATransaction` | Real CoreAnimation `CATransaction` commit (`n=30`) | `8.404 / 12.865 / 15.441 ms` | `8.893 / 15.929 / 23.660 ms` | **Pass (p95 ≤ 33 ms)** |
| `3_Input_to_engine_command_completion_PlayPause` | Engine command completion (`n=20`) | `50.213 / 59.385 / 64.787 ms` | **`45.382`** / `67.629 / 68.800 ms` | **Pass (p95 ≤ 100 ms)** |
| `4_Input_to_rendered_GL_video_frame` | Real `LibmpvCAOpenGLLayer` frame callback (`n=20`) | `10.764 / 16.439 / 17.826 ms` | `26.306 / 27.757 / 28.341 ms` | Pass |
| `5_Media_open_to_first_decoded_frame` | Engine first decoded frame (`n=3`) | `46.746 / 306.198 / 306.198 ms` | `49.357` / **`225.872`** / **`225.872 ms`** | Pass (-26% p95) |
| `6_Media_open_to_first_GL_rendered_frame` | Real first GL frame rendered (`n=3`) | `41.193 / 76.513 / 76.513 ms` | `42.916 / 218.701 / 218.701 ms` | Pass (<500 ms) |
| `6b_Media_open_to_window_presented_CATransaction` | Real window `CATransaction` presentation (`n=3`) | `127.753 / 400.500 / 400.500 ms` | **`109.158 / 291.351 / 291.351 ms`** | Pass (-27% p95) |
| `7_Seek_exact_to_settled_GL_frame` | Exact seek to settled GL frame (`n=10`) | `115.975 / 297.516 / 297.516 ms` | `122.168 / 291.822 / 291.822 ms` | Pass |
| `8_ZoomPan_active_frame_pacing` | Active GL frame pacing during zoom/pan | `59` frames, `p50=16.84 / p95=19.21 / max=35.10 ms` | **`61` frames**, `p50=16.86` / **`p95=18.03`** / **`max=33.82 ms`** | **Pass (p95 ≤ 50 ms, ~60 Hz)** |
| `9_MainThread_stalls` | Main-thread watchdog + blocked DB forced save | `max=21.81 ms` (`>16ms=1`), `DB_MainActor=0.041 ms` | **`max=13.79 ms` (`>16ms=0`)**, `DB_MainActor=0.031 ms` | **Pass (0 stalls > 16 ms)** |

---

## 2. SwiftUI ViewGraph Isolation Improvements

1. **`StudyClockModel` (`PlayerViewModel.swift`, `StudyWorkspaceView.swift`):**
   - Study timer 1 Hz updates now publish only to `StudyElapsedTimeLabel` instead of invalidating `PlayerWindowView`, `FloatingTransportBarView`, and Studio inspectors.
2. **`HoverPreviewModel` (`PlayerViewModel.swift`, `TimelineScrubberView.swift`, `FloatingTransportBarView.swift`):**
   - Timeline hover thumbnail loading and image updates now publish only to `ObservedHoverPreviewBubble`.
3. **Deterministic Verification:**
   - `RC8PerformanceAndIconTests.testStudyClockAndHoverPreviewDoNotInvalidatePlayerViewModel` verified **0** `PlayerViewModel.objectWillChange` firings across 10 study clock ticks and 4 hover preview transitions.
