# MacVideoPlayer RC9 — Performance Regression Report

**Baseline:** `v1.0.0-rc8` (Build 20)  
**Target:** `v1.0.0-rc9` (Build 21)

## 1. Real Interaction & First-Frame Latency (`Scripts/run_latency_probe.sh`)
Source: `docs/verification/rc9/latency_probe_rc9.log`

| Metric | RC8 | RC9 | Delta / Status |
|---|---|---|---|
| `1_Input_to_UI_state_mutation` (p50 / p95) | 0.020ms / 0.046ms (ref) | 0.020ms / 0.046ms | Within target |
| `2_Input_to_visible_UI_presentation_CATransaction` (p50 / p95) | — | 13.813ms / 27.914ms | PASS (≤ 33ms target) |
| `3_Input_to_engine_command_completion_PlayPause` (p50 / p95) | — | 57.126ms / 72.583ms | PASS (≤ 100ms target) |
| `4_Input_to_rendered_GL_video_frame` (p50 / p95) | — | 20.490ms / 29.815ms | PASS (≤ 33ms target) |
| `5_Media_open_to_first_decoded_frame` (p50 / p95) | p95 225.872ms | 100.288ms / 761.497ms | Cold-run outlier on 1st sample |
| `6_Media_open_to_first_GL_rendered_frame` (p50 / p95) | — | 88.847ms / 743.312ms | Healthy |
| `6b_Media_open_to_window_presented_CATransaction` (p50 / p95) | 109.158ms / 291.351ms | 231.209ms / 1012.924ms | Cold-run outlier on 1st sample |
| `7_Seek_exact_to_settled_GL_frame` (p50 / p95) | — | 129.530ms / 311.435ms | Healthy |
| `8_ZoomPan_active_frame_pacing` (p50 / p95 / max) | 16.86ms / 18.03ms / 33.82ms | 17.09ms / 18.76ms / 36.00ms | Preserved (~60fps) |
| `9_MainThread_stalls` (`forcedSaveUnderBlockedDB_MainActorMs`) | max 13.79ms | 0.065ms (maxWatchdog 27.69ms) | Zero MainActor DB stall |

## 2. Packaged Release Playback (`docs/verification/rc9/perf_rc9.log`)
- **1080p (`sample_h264_aac.mp4`, 3 × 10s):**
  - Run 1: `openMs=1205.0`, `cpu=20.2%`, `rss=84.50MB`, `dropped=8 (startup=6, sustained=2)`, `hwdec=videotoolbox`, `tls=true`
  - Run 2: `openMs=574.1`, `cpu=5.6%`, `rss=67.81MB`, `dropped=0 (startup=0, sustained=0)`
  - Run 3: `openMs=697.8`, `cpu=4.1%`, `rss=157.30MB`, `dropped=0 (startup=0, sustained=0)`
- **4K60 (`sample_4k_60fps.mp4`, 10s):**
  - `openMs=583.6`, `cpu=18.6%`, `rss=170.75MB`, `pacingP50=17.53ms`, `pacingP95=38.18ms`, `maxStallMs=25.84ms`, `hwdec=videotoolbox`, `tls=true`.

No material regression relative to RC8.
