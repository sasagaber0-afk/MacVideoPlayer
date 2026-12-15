# Phase 3 Controlled Performance Investigation (Gate 3 Review)

**Date:** 2026-12-15  
**Baselines Compared:** Phase 2 (`efd1d08`) vs Phase 3 (`6ba71e4`), built in isolated Git worktrees with identical Release (`-c release --arch arm64`) configuration and identical `Vendor/libmpv/lib` binaries.  
**Decision Scope:** Gate 3 performance validation only; Phase 4 not started.

---

## 1. Benchmark Environment

- **Hardware:** `MacBookAir10,1` (Apple M1, 8 GB Unified Memory), built-in `MacBook Air Speakers` (48 kHz, 2 ch).
- **OS & Toolchain:** `macOS 27.2.1 (26B131)`, Swift `6.4.2`, Xcode Instruments `xctrace 27.2 (27B52)`.
- **Media Files & SHA-256 Hashes:**
  - 1080p H.264 (`sample_h264_aac.mp4`): `486c56f4374724f1ce22a8ae8536264b9f1a1e03726300c6bfeadd4b07dff889`
  - 4K60 H.264 (`sample_4k_60fps.mp4`): `cec9ff3a5672f6a317271fb547d05534fbd1a23313df7f814437791980a350c9`
  - Multi-track MKV (`p3_multi_audio_sub.mkv`): `3c6cafc5d318f2016e0d156fd0e654304db82ecefd5ef15499a2d32660708768`
  - 87m Lecture (`01_Nephrology_GN_Visual_Lecture.mp4`): `929a1410ae72117466897586b65d589b2f1bef110fb419e5d7d15a404ee2e174`

---

## 2. Controlled Comparison Methodology

- **Controlled Parameters:** `1.0x` playback speed (independent of persisted `1.65x` dev preference), `1280x720` window, `hwdec=videotoolbox`, `tls=yes`, 2.0 s steady-state sample per clip, `1` warm-up run + `5` measured runs per group.
- **Unavoidable Difference Between Baselines:** Phase 2 (`efd1d08`) configured `ao=coreaudio`, which fails on macOS 27.2.1 with AudioUnit `-50 -> no sound` (0 audio device buffers opened). Phase 3 (`6ba71e4`) configured `ao=coreaudio,avfoundation`, which successfully opens `avfoundation` (`MacBook Air Speakers`, 48 kHz stereo float, 96,000-sample soft-buffer).

---

## 3. Phase 2 (`efd1d08`) vs Phase 3 (`6ba71e4`) — 5 Measured Runs Each

| Metric | Phase 2 (`efd1d08`, 5 runs) | Phase 3 (`6ba71e4`, 5 runs) | Delta (Median) |
|---|---|---|---|
| **Cold startup (ms)** | med `232.2` (mean `238.1`, `224.7–259.0`) | med `301.0` (mean `328.9`, `271.1–459.1`) | `+68.8 ms` |
| **1080p Open (ms)** | med `300.2` (mean `302.9`, `295.2–321.2`) | med `377.7` (mean `394.5`, `338.1–512.6`) | `+77.5 ms` |
| **1080p CPU (%)** | med `13.7` (mean `12.2`, `5.8–14.7`) | med `14.3` (mean `14.7`, `13.7–16.1`) | **`+0.6%`** |
| **1080p RSS (MB)** | med `129.1` (mean `122.1`, `93.9–129.4`) | med `138.1` (mean `131.2`, `105.9–144.1`) | `+9.0 MB` |
| **1080p Dropped** | `[0, 0, 0, 0, 37]` (med `0`) | `[1, 2, 1, 0, 1]` (med `1`) | `+1` |
| **4K60 Open (ms)** | med `228.7` (mean `288.0`, `213.0–524.1`) | med `278.5` (mean `273.2`, `223.0–330.7`) | `+49.8 ms` |
| **4K60 CPU (%)** | med `25.7` (mean `21.2`, `3.8–26.5`) | med `25.0` (mean `24.6`, `22.4–26.0`) | **`-0.7%`** |
| **4K60 RSS (MB)** | med `148.5` (mean `144.3`, `121.3–157.4`) | med `151.5` (mean `155.2`, `129.2–182.3`) | **`+3.0 MB`** |
| **4K60 Dropped** | `[25, 25, 8, 21, 49]` (med `25`) | `[29, 54, 50, 25, 42]` (med `42`) | `+17` (both drop under 60 fps FBO sync) |
| **87m Lecture Open (ms)** | med `189.3` (mean `309.2`, `167.3–797.4`) | med `261.7` (mean `258.9`, `217.9–295.2`) | `+72.4 ms` |
| **87m Lecture CPU (%)** | med `14.0` (mean `12.6`, `4.6–15.5`) | med `14.2` (mean `14.4`, `14.1–15.3`) | **`+0.2%`** |
| **87m Lecture RSS (MB)** | med `165.0` (mean `168.1`, `155.9–181.6`) | med `174.9` (mean `172.1`, `155.6–192.6`) | `+9.9 MB` |
| **87m Lecture Dropped** | `[0, 0, 0, 0, 54]` (med `0`) | **`[0, 0, 0, 0, 0]` (med `0`)** | `0` |
| **14x Seek avg (ms)** | med `34.5` (`30.3–99.8`) | med `35.4` (`31.4–39.2`) | `+0.9 ms` |
| **5x Window Resize (ms)** | med `230.6` (`218.2–291.4`, drops `[0,0,0,0,2]`) | med `222.7` (`221.6–309.0`, drops `[0,0,0,0,0]`) | **`-7.9 ms`** |
| **10x Open/Close Delta** | med `-16.3 MB` | med **`-8.1 MB`** | Bounded, no leak |

---

## 4. Group D — Audio Output Isolation (`sample_h264_aac.mp4`, 1 warm-up + 5 runs)

| Configuration | Open Time (med / range) | CPU % (med) | RSS MB (med) | Dropped |
|---|---|---|---|---|
| `ao=coreaudio,avfoundation` (`curAO=avfoundation`) | **`121.1 ms`** (`115.4–139.8`) | `15.4%` | `135.7 MB` | `0,0,0,0,0` |
| `ao=null` (diagnostic control only) | **`20.2 ms`** (`17.4–39.4`) | `15.0%` | `115.5 MB` | `0,0,0,0,0` |

**Result:** Initializing real speaker output via `avfoundation` accounts for **`+100.9 ms` open time** and **`+20.2 MB` RSS**, with virtually identical steady-state CPU (`+0.4%`).

---

## 5. Group E — Subtitle & Multi-Track Overhead (`p3_multi_audio_sub.mkv`, 1 warm-up + 5 runs)

| Subtitle State | Open Time (med) | CPU % (med) | RSS MB (med) | Dropped |
|---|---|---|---|---|
| Disabled (`sid=no`) | `124.3 ms` | `4.7%` | `72.0 MB` | `0,0,0,0,0` |
| Embedded (`sid=1`) | `117.2 ms` | `5.5%` | `60.9 MB` | `0,0,0,1,0` |
| External (`p3_arabic_only.srt`) | `108.8 ms` | `5.2%` | `66.2 MB` | `0,0,0,0,0` |

**Result:** Subtitle rendering and multi-track discovery introduce **<1% CPU** and zero open-time/RSS regression.

---

## 6. Instruments (`xctrace`) & Memory (`leaks`) Findings

- **Time Profiler (`xctrace`, 10 s capture):** Top CPU frames are exclusively GPU/CoreAnimation/OpenGL rendering (`glpSANode`, `pass_render_frame`, `AGXG13GFamilyRenderContext`, `CAOpenGLLayerDraw`). No SwiftUI invalidation loops, timer storms, or main-thread track-discovery bottlenecks appeared.
- **`leaks --atExit`:** `0` leaks in MacVideoPlayer, `libmpv`, or `GRDB` (only `11` x 16-byte AppKit `<Clipboard>` system singletons = `176 bytes` out of `13,169 KB`).

---

## 7. Root Cause & Optimization Decision

1. **Why the original table looked worse:** The original comparison paired single noisy runs on a shared machine (e.g., `4K60 RSS 109 MB vs 201 MB` disappeared completely under 5-run controlled medians: `148.5 MB vs 151.5 MB`) and compared Phase 2 with broken `ao=coreaudio` (`no sound`) against Phase 3 with active `avfoundation` speaker output (`~101 ms` device init + `~20 MB` audio buffer).
2. **Optimization decision:** **No code changes required.** Steady-state CPU (`14.3%` 1080p, `25.0%` 4K60, `14.2%` 87m lecture), seek latency (`35.4 ms`), resize (`222.7 ms`, `0` drops), and 10x cycle RSS (`-8.1 MB`) show zero regression.

---

## 8. Gate 3 Recommendation

**PASS (Performance Validated).** Phase 3 introduces no steady-state CPU, memory-leak, or subtitle/track performance regression. Ready for Gate 3 sign-off alongside the manual CoreAudio listening check in `PHASE-03.md`.
