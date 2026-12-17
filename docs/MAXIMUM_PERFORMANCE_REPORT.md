# MacVideoPlayer RC8 — Maximum Performance Report & Scorecard

- **Baseline:** `v1.0.0-rc7` (Build 19, commit `7521e1f`)
- **Optimized:** `v1.0.0-rc8` (Build 20)
- **Hardware / OS:** Apple M1, 8 GB RAM, macOS 27.2.1 (`arm64`), Xcode 27.2
- **Test Conditions:** Identical media (`05_Nephrology_Electr_Visual_Lecture.mp4`, `synth_4k60_65s.mp4`), `1280×720` foreground visible window, `speed=1.0`, `caffeinate -d -i -m -s`, fresh `--db-path` per run, 3 repetitions for short workloads.

---

## Part 15 Performance Acceptance Scorecard (RC7 vs RC8)

| Metric | Conditions / Sample Size | RC7 Baseline | RC8 Optimized | Notes |
|---|---|---|---|---|
| **App Bundle Size** | `Dist/MacVideoPlayer.app` | `53,544 KB` (`52 MB`) | **`42,384 KB` (`41 MB`)** | `-20.8%` |
| **Executable Binary Size** | `Contents/MacOS/MacVideoPlayer` | `22,996 KB` (`22.7 MB`) | **`9,676 KB` (`9.45 MB`)** | `-58.2%` (`WMO + dead_strip + strip -x`, dSYM external) |
| **Idle Launch (`2s` smoke)** | `n=3`, fresh DB | `WALL=4717 ms` med, `cpu=2.1–2.9%`, `phys=83.7–86.9 MB` | `WALL=4718 ms` med, `cpu=2.2–3.8%`, `phys=83.9–84.0 MB` | Dominated by dyld + 2s smoke wait + mpv teardown |
| **1080p Open (`openMs`)** | `n=3`, `30s` | `321.3–328.0 ms` | `325.4–342.4 ms` | `<500 ms` target met |
| **Study+Transcript Open (`openMs`)** | `n=3`, `30s`, `--open-study --seed-study-demo` | `491.0–551.8 ms` | **`412.5–428.5 ms`** | **`-19%`** (parallel identity + `StudyMediaBundle`) |
| **Study+Transcript First GL Frame** | `n=3`, `30s` | `301.5–334.5 ms` | **`256.0–259.8 ms`** | **`-17%`** |
| **Probe: First Decoded Frame** | `n=3` (`latency_probe`) | `p50=46.75 ms`, `p95=306.20 ms` | `p50=49.36 ms`, **`p95=225.87 ms`** | **`-26%` p95** |
| **Probe: Window Presented** | `n=3` (`latency_probe`) | `p50=127.75 ms`, `p95=400.50 ms` | **`p50=109.16 ms`**, **`p95=291.35 ms`** | **`-27%` p95** |
| **1080p Lecture `30s` Playback** | `n=3`, `1.0x`, `hwdec=videotoolbox` | `dropped=0`, `cpu=19.8–19.9%`, `pacingP50=32.85–33.02 ms` | `dropped=0`, `cpu=20.3–20.4%`, `pacingP50=32.80–33.19 ms` | 0 drops, nominal thermal |
| **4K60 `30s` Playback** | `n=3`, `1.0x`, `hwdec=videotoolbox` | `dropped=4–9` (`startup=2–7`), `cpu=31.4–31.9%`, `maxStall=12.15–28.64 ms` | **`dropped=3–4` (`startup=0`)**, **`cpu=29.9–30.3%`**, **`maxStall=11.09–12.56 ms`** | Startup drops eliminated |
| **Study + Transcript `30s` CPU** | `n=3`, `1.0x` | `28.4–29.0%` | **`26.7–27.7%`** | `StudyClockModel` isolation |
| **1080p Paused `15s` CPU / Phys** | `n=1`, paused at `2s` | `cpu=4.2%`, `phys=238.03 MB` | **`cpu=3.8%`**, `phys=237.05 MB` | Activity assertion released |
| **Audio DSP (`Speech Clarity`, 30s)** | `n=1` | — | `dropped=0`, `cpu=21.1%`, `pacingP50=33.09 ms` | Verified clean |
| **Bilingual Arabic/English SRT (30s)** | `n=1` | — | `dropped=0`, `cpu=20.4%`, `maxStall=15.64 ms` | Verified clean |
| **Probe: Visible UI Feedback** | `n=30` (`CATransaction`) | `p50=8.40 ms`, `p95=12.87 ms` | `p50=8.89 ms`, `p95=15.93 ms` | Meets `p95 ≤ 33 ms` |
| **Probe: Play/Pause Engine Cmd** | `n=20` | `p50=50.21 ms`, `p95=59.39 ms` | **`p50=45.38 ms`**, `p95=67.63 ms` | Meets `p95 ≤ 100 ms` |
| **Probe: Exact Seek Settled** | `n=10` | `p50=115.98 ms`, `p95=297.52 ms` | `p50=122.17 ms`, `p95=291.82 ms` | Meets accuracy |
| **Probe: Zoom/Pan Pacing** | active GL frames | `59` frames, `p50=16.84`, `p95=19.21 ms` | **`61` frames**, `p50=16.86`, **`p95=18.03 ms`** | Meets `p95 ≤ 50 ms` (~60 Hz) |
| **Probe: Main-Thread Watchdog** | 50 ms heartbeat + blocked DB | `max=21.81 ms` (`>16ms=1`), `DB=0.041 ms` | **`max=13.79 ms` (`>16ms=0`)**, `DB=0.031 ms` | **Zero stalls > 16 ms** |
| **60-Min Sustained Lecture+Study** | `3600s`, `visible=119/119`, interactions | — | `rendered=107,965`, **`dropped=1`**, `cpu=29.2%`, `rss=193.91 MB`, DB=`ok` | Zero memory leak |
| **Database Hot Query Plans** | `EXPLAIN QUERY PLAN` | `media_locations(vol,res)` was `SCAN` | All 5 hot queries `USING INDEX` | Verified by unit test |
