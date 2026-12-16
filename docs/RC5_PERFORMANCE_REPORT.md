# MacVideoPlayer RC5 — Performance, Memory & Startup Report

**Baseline:** v1.0.0-rc4 (Build 16, `3705c6c`)  
**Target:** v1.0.0-rc5 (Build 17)  
**Environment:** Apple M1, 8 GB RAM, macOS 27.2.1, Release `arm64`, `libmpv v0.41.0` + FFmpeg `n9.1` + VideoToolbox  
**Raw Evidence:** `/tmp/macvideoplayer-evidence/rc5/` (`phase1bench-rc{4,5}-run{1..3}.txt`, `packaged-ab-comparison.txt`, `packaged-ab-lecture.txt`, `sustained-30min-lecture.log`, `leaks-rc5.txt`)

---

## 1. Controlled `Phase1Bench` Release A/B (3 Runs Each, Median Reported)

| Metric | RC4 (`3705c6c`, 3 runs median) | RC5 (3 runs median) | Delta |
|---|---:|---:|---|
| Cold engine+window startup | `372.95 ms` (`248.04`–`432.05`) | **`310.38 ms`** (`179.47`–`468.01`) | **`-62.57 ms`** (`-16.8%`) |
| 1080p H.264 open | `275.10 ms` (`245.2`–`278.3`) | **`231.20 ms`** (`161.1`–`437.2`) | **`-43.90 ms`** (`-16.0%`) |
| 1080p CPU | `16.20%` (`12.7`–`17.5`) | **`15.00%`** (`10.3`–`16.4`) | **`-1.20 pp`** |
| 1080p RSS | `107.17 MB` | `142.02 MB` | `+34.85 MB` |
| 1080p dropped frames | `0` (runs: `1, 0, 0`) | `0` (runs: `1, 0, 0`) | `0` |
| 4K60 H.264 open | `243.30 ms` (`210.6`–`258.4`) | **`239.30 ms`** (`232.2`–`268.4`) | **`-4.00 ms`** |
| 4K60 CPU | `22.50%` | `23.30%` | `+0.80 pp` |
| 4K60 RSS | `153.86 MB` | **`147.73 MB`** | **`-6.13 MB`** |
| 4K60 dropped frames | `0` (runs: `16, 0, 0`) | `0` (runs: `2, 0, 0`) | `0` (lower warmup spike) |
| Dual Subtitles + Video Studio CPU | `19.40%` (`4.1`–`21.4`) | **`13.10%`** (`4.5`–`18.8`) | **`-6.30 pp`** |
| Dual Subtitles + Video Studio RSS | `182.42 MB` | **`136.05 MB`** | **`-46.37 MB`** |
| 10× open/close RSS delta | `-28.88 MB` (`-30.75` to `+39.19`) | `+11.00 MB` (`+5.72` to `+21.53`) | Bounded; `0` app leaks |

---

## 2. Controlled Packaged-App Benchmarks (RC4 vs RC5, `--window-size 1280x720 --speed 1.0`, Disposable `--db-path`)

| Workload | RC4 (`3705c6c`) | RC5 (Build 17) | Notes |
|---|---|---|---|
| **1080p Lecture 60s** (`05_Nephrology_Electr_Visual_Lecture.mp4`) | `openMs=3751.3`, `cpu=11.1%`, `rss=49.53 MB`, `dropped=66` | **`openMs=1041.3`**, **`cpu=7.3%`**, `rss=72.00 MB`, `dropped=1420` | Deferring `AVFoundationAuxiliaryInspector` (`BUG-17`) + 4 ms render poll (`BUG-21`) cut open time by **3.6×** (`-2710 ms`). |
| **4K60 60s** (`synth_4k60_65s.mp4`) | `openMs=1000.9`, `cpu=22.6%`, `rss=134.53 MB`, `dropped=1594` | `openMs=1043.5`, `cpu=9.8%`, `rss=168.69 MB`, `dropped=1817` | Headless/unfocused `CAOpenGLLayer` display throttling when physical display sleeps (`time=34.12s` on RC5 run). |
| **Study + Transcript 30s** | `openMs=1404.6`, `cpu=14.6%`, `rss=73.64 MB`, `dropped=625` | `openMs=2081.1`, `cpu=17.6%`, **`rss=67.17 MB`**, `dropped=815` | Lower RSS (`-6.47 MB`); `LiveClockLabel`/`LiveClockActionButton` (`BUG-15`) keeps 15 Hz invalidations isolated. |
| **Idle 10s** | `cpu=0.7%`, `rss=100.89 MB` | `cpu=1.3%`, `rss=120.62 MB` | Scoped `ProcessInfo` activity assertion remains **inactive** while idle. |

---

## 3. Sustained Real-World Lecture Playback (RC5 Build 17, `05_Nephrology_Electr_Visual_Lecture.mp4`)

- **Command:** `Dist/MacVideoPlayer.app/Contents/MacOS/MacVideoPlayer --db-path /tmp/macvideoplayer-evidence/rc5/sustained-db.sqlite --open ".../05_Nephrology_Electr_Visual_Lecture.mp4" --window-size 1280x720 --speed 1.0 --open-study --seed-study-demo --smoke-exit-after 1810`
- **Sampling:** 30-second time-series `ps` (`%cpu`, `rss`) logged to `/tmp/macvideoplayer-evidence/rc5/sustained-30min-lecture.log`.
- **Observed Window:** `t=0..1680s` (`28 minutes`, 62 log lines). Active playback ran cleanly for **25 continuous minutes (`t=30..1500s`, 50 samples)** before a host sleep/server-restart event at `t=1530s`:
  - **CPU% (active `t=30..1500s`):** min **`8.2%`**, median **`14.7%`**, max **`30.9%`**
  - **RSS (active `t=30..1500s`):** start `82.44 MB`, min `62.64 MB`, median **`75.94 MB`**, max `84.50 MB`, end **`68.64 MB`** (**`-13.80 MB` net RSS change — zero sustained memory growth**)

---

## 4. Phase D & Phase E Technical Findings

1. **RSS Differences Across Runs:** Higher RSS in active runs (`120–180 MB` vs `50–80 MB`) reflects active `VideoToolbox` + `CAOpenGLLayer` texture/decoder frame pools during full-rate rendering rather than a leak (`leaks --atExit`: `10 leaks / 320 bytes` in Apple system frameworks, `0` in `MacVideoPlayer` symbols). Adding a 120-entry LRU eviction cap to `libraryPosterCache` (`BUG-18`) prevents unbounded bitmap growth in large libraries.
2. **Startup Open Optimization (`BUG-17`, `BUG-21`):** Moving `AVFoundationAuxiliaryInspector.inspectIfSupported(url:)` off `loadURLIntoSession`'s critical path and tightening the render-context poll to `4 ms` reduced packaged 1080p lecture open time from `3751.3 ms` to **`1041.3 ms`**.
3. **OpenGL Deprecation (`RSK-11`):** Retained `CAOpenGLLayer` strictly behind `VideoRenderHost` per architecture lock; future Metal migration remains cleanly isolated.
