# RC6 Playback Regression Recovery, Latency & Sustained Playback Report

- **Version:** `v1.0.0-rc6` (Build `18`) vs `v1.0.0-rc5` (Build `17`) & `v1.0.0-rc4` (Build `16`)
- **Hardware / OS:** Apple M1, 8 GB RAM, macOS 27.2.1 (`arm64`)
- **Test Media (SHA-256 verified in `media-hashes.txt`):**
  - 1080p Lecture: `05_Nephrology_Electr_Visual_Lecture.mp4` (`4471.142s`, H.264, `7e9ea24104b74af3eb33aee45f6982a0da29d29c993ec0c51a14472c45a9d45a`)
  - 4K60 Synthetic: `synth_4k60_65s.mp4` (H.264, `658ae6001c8068eb148f2866377e5ba3f0014394e25b65c881fbf55c40439a1e`)

---

## 1. Root Cause of Reported RC5 Frame-Drop Regression

Controlled visibility-isolation testing (`visibility-isolation.txt`) proved why RC5's raw automated log reported `1420` (1080p) and `1817` (4K60) dropped frames:
- When a `MacVideoPlayer` window is **occluded (`orderOut`) or minimized**, `CAOpenGLLayer` stops receiving `draw(inCGLContext:)` callbacks (`visible=false`), causing `libmpv` to count `360–432` dropped frames in 15s (`~24–30` fps).
- When **foreground visible (`visible=true`)** with `video-timing-offset = "0"` added in RC6 (`LibmpvPlaybackSession.swift`), main-thread render stall dropped from ~58 ms to `9.46–26.48 ms` and sustained foreground frame drops returned to **0**:
  - 1080p Foreground (15s): `dropped=0` (`startup=0, sustained=0`), `rendered=455`, `pacingP50=33.40ms`, `maxStallMs=26.48ms`, `cpu=18.8%`
  - 4K60 Foreground (15s): `dropped=4` (`startup=4, sustained=0`), `rendered=909` (60.5 fps), `pacingP50=16.71ms`, `pacingP95=18.02ms`, `maxStallMs=9.46ms`, `cpu=30.8%`

---

## 2. Controlled 3-Rep A/B Benchmarks (RC4 vs RC5 vs RC6)

Executed via `Scripts/run_rc6_ab_benchmarks.sh` under `caffeinate -d -i -m -s`, `1280×720`, `speed=1.0`. All raw runs (both valid and invalid) are preserved verbatim in `controlled-ab-benchmarks.txt`, `controlled-ab-rc6-extra.txt`, and `controlled-ab-rc6-study-rep4.txt`.

| Workload | RC4 (3 valid reps) | RC5 (3 valid reps) | RC6 (Valid foreground reps) | Notes on Invalid Runs |
| :--- | :--- | :--- | :--- | :--- |
| **1080p Lecture 60s** | `dropped=0, 0, 0`; `cpu=17.5%, 17.6%, 17.5%`; `openMs=471.3, 405.5, 427.6` | `dropped=0, 0, 0`; `cpu=17.7%, 17.8%, 17.6%`; `openMs=441.5, 444.8, 366.8` | `dropped=0, 0, 0` (reps 2, 3, 4); `cpu=17.4–17.9%`; `openMs=357.1–444.9`; `pacingP50=33.26–33.36ms` | RC6 `rep=1` stalled at `time=0.87s` when `osascript` frontmost helper interfered (`dropped=1286`); preserved in raw log and replaced by `rep=4`. |
| **4K60 60s** | `dropped=11, 2, 32`; `cpu=30.0%, 30.8%, 31.1%` | `dropped=4, 15, 4`; `cpu=30.7%, 30.4%, 30.6%` | `dropped=23, 19, 46` (reps 1–3); `rendered=3581–3590` (`59.8 fps`); `cpu=30.9–31.1%`; `pacingP50=16.69ms` | All 3 reps valid; `hwdec=videotoolbox`. |
| **Study + Transcript 30s** | `dropped=0, 14, 0`; `cpu=25.6%, 24.4%, 25.0%` | `dropped=0, 0, 0`; `cpu=25.3%, 25.1%, 24.4%` | `dropped=0, 0, 28` (reps 1, 2, 4); `cpu=22.9–24.9%`; `openMs=665.2–692.7` | RC6 `rep=3` stalled at `time=1.33s` during `osascript` interference (`dropped=695`); preserved in raw log and replaced by `rep=4`. |

---

## 3. Real Interaction & First-Frame Latency (`Scripts/latency_probe.swift`)

Measured against a visible `NSWindow` + `PlayerWindowView` + `LibmpvPlaybackEngine` (`interaction-latency-rc6.txt`):

| Metric | Classification | Observed Latency (p50 / p95 / max) |
| :--- | :--- | :--- |
| `1_Input_to_UI_state_mutation` | MainActor state mutation | `0.013 ms` / `0.029 ms` / `0.153 ms` (`n=50`) |
| `2_Input_to_visible_UI_presentation_CATransaction` | Real CoreAnimation `CATransaction` commit | `8.458 ms` / `20.569 ms` / `56.346 ms` (`n=30`) |
| `3_Input_to_engine_command_completion_PlayPause` | Engine command completion | `42.049 ms` / `66.030 ms` / `80.944 ms` (`n=20`) |
| `4_Input_to_rendered_GL_video_frame` | Real `LibmpvOpenGLLayerView` GL frame callback | `12.183 ms` / `28.959 ms` / `33.086 ms` (`n=20`) |
| `5_Media_open_to_first_decoded_frame` | Engine first decoded frame (`mpv`) | `56.065 ms` / `356.993 ms` / `356.993 ms` (`n=3`) |
| `6_Media_open_to_first_GL_rendered_frame` | Real first GL frame rendered | `50.428 ms` / `672.274 ms` / `672.274 ms` (`n=3`) |
| `6b_Media_open_to_window_presented_CATransaction` | Real window `CATransaction` presentation | `137.504 ms` / `752.353 ms` / `752.353 ms` (`n=3`) |
| `7_Seek_exact_to_settled_GL_frame` | Exact seek to settled GL frame | `106.540 ms` / `176.992 ms` / `176.992 ms` (`n=10`) |
| `8_ZoomPan_active_frame_pacing` | Active GL frame pacing during zoom/pan | `rendered=28`, `p50=33.27 ms`, `p95=49.79 ms`, `max=51.46 ms` |
| `9_MainThread_stalls` | Main-thread watchdog + DB contention test | `maxWatchdogStallMs=35.45 ms` (`>16ms_count=2`), `forcedSaveUnderBlockedDB_MainActorMs=0.050 ms` |

---

## 4. Sustained Lecture Playback (`Phase E`)

Both uninterrupted sustained runs completed end-to-end on the packaged RC6 app with Study Workspace enabled, seeded demo study records, periodic automated interactions (`zoom_pan`, `bookmark_reset_zoom`, `seek_plus_15s`, `note_eq`, `subtitle_style`), and post-run SQLite verification:

- **30-Minute Run (`sustained-30min-rc6.log`, `sustained-30min-rc6.csv` — 60 rows @ 30s intervals):**
  - Duration: `1805.02s` (`time=1848.10s`, `rate=1.00`, `hwdec=videotoolbox`, `err=none`, `DB Integrity Check: ok`).
  - `cpu=18.8%`, `rss=66.12 MB` (flat `65–88 MB` across all 30 minutes; zero memory growth).
  - **Visibility honesty:** `visible=1` for the first `25` minutes (`t=30s`–`1470s`, `49` intervals: `43,380` rendered frames at `~30 fps`, `~0.5%` interactive drops). At `t=1500.5s`, macOS screen/window occlusion switched `visible=0`, causing `0` rendered frames and `~900` drops/30s for the final 5 minutes (`total dropped=7325`).
- **60-Minute Run (`sustained-60min-rc6.log`, `sustained-60min-rc6.csv` — 120 rows @ 30s intervals):**
  - Duration: `3605.00s` (`time=3232.47s`, `rate=1.00`, `hwdec=videotoolbox`, `err=none`, `DB Integrity Check: ok`).
  - `cpu=11.5%`, `rss=74.59 MB` (`44.94–95.62 MB` across all 60 minutes; zero memory growth), `thermal=nominal`.
  - **Visibility honesty:** `visible=1` for `24` intervals (`~12 min` total) and `visible=0` for `96` intervals due to host display/session occlusion during unattended 1-hour execution (`rendered=5376`, `dropped=7252`).
