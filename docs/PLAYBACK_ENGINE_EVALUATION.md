# MacVideoPlayer — Playback Engine Evaluation Report (Phase 0)

**Evaluation Date:** 2026-12-15  
**Test Hardware:** Apple M1 (`arm64`), 8 GB RAM  
**OS / Toolchain:** macOS 27.2.1 (`26B131`), Xcode 27.2 (`27B52`), `MacOSX27.2.sdk`, Swift 6.4.2  
**Evaluated Candidates:**
- **Candidate A:** `libmpv` (`mpv v0.42.0-dirty` + `FFmpeg n9.1` + `libass` + `MoltenVK 1.4.2`, evaluated via pinned `MPVKit 1.1.1`)
- **Candidate B:** `VLCKit 4.0` (`4.0.0-dev Otto Chriek`, revision `4.0.0-dev-40305-g7ffc7f2b1f`, official VideoLAN SPM `master` at `84c293abe04ffdbeba8a2de9cab5f199be2cbebd`)
- **Candidate C:** Apple `AVFoundation` / `AVPlayer` (`MacOSX27.2.sdk` system baseline)

---

## 1. Executive Summary

- **Recommended Primary Playback Engine:** **`libmpv`** (behind our domain `PlaybackEngine` abstraction layer), paired with Apple **`AVFoundation`** strictly for lightweight metadata/QuickLook helpers where suitable.
- **Critical Production Packaging Condition:** While `MPVKit 1.1.1` proved `libmpv` + `MoltenVK` + `VideoToolbox` + `libass` stability on macOS 27.2.1, **we must NOT adopt `MPVKit`'s prebuilt binary bundle verbatim for distribution** because:
  1. `MPVKit` statically links LGPL libraries (`Libmpv.framework`, `Libavcodec`, etc.), creating relinking obligations unless distributed dynamically.
  2. `MPVKit`'s `Package.swift` pulls `-GPL` binary targets alongside LGPL targets (324.5 MB total download).
  3. `MPVKit` applies `0004-default-tls-verify-off.patch` (disabling TLS cert verification by default) and disables FFmpeg image encoders (`--disable-encoders`, causing `screenshot-to-file` `-12` error; worked around cleanly using `screenshot-raw` + native `CGImage` PNG encoding).
  4. `MPVKit` explicitly disclaims frequent production maintenance.
  - **Recommended Integration Path:** Build/pin a **reproducible, LGPL-only dynamic `.xcframework`/`.dylib` recipe** of `libmpv` + `FFmpeg` + `libass` + `HarfBuzz` + `FriBidi` + `MoltenVK` (with TLS verification ON using macOS/CA certificates and zero GPL dependencies), OR use pinned `MPVKit` (LGPL product only) strictly during early Phase 1–2 prototyping before switching to our dynamic LGPL build prior to release.

---

## 2. Corpus Coverage & Quantitative Benchmarks

All three harnesses ran on the identical 9-file synthetic legal corpus + real 87-minute lecture (`01_Nephrology_GN_Visual_Lecture.mp4`, 1920×1080 H.264/AAC, 5220.07s, 295 MB).

| Corpus File | `libmpv` (`MPVKit 1.1.1`) | `VLCKit 4.0` (`4.0.0-dev`) | `AVFoundation` (`AVPlayer`) |
|---|---|---|---|
| `sample_h264_aac.mp4` | **PASS** — 208.1 ms load, `hwdec=videotoolbox`, seek err `0.000s` (270 ms) | **PASS** — 87.3 ms load, `videotoolbox`, seek err `0.004s` (261 ms) | **PASS** — 507.5 ms cold load, seek err `0.000s` (46.7 ms) |
| `sample_hevc_8bit.mov` | **PASS** — 33.9 ms, `hwdec=videotoolbox`, seek err `0.000s` | **PASS** — 49.6 ms, `videotoolbox`, seek err `0.001s` | **PASS** — 56.6 ms, seek err `0.000s` |
| `sample_hevc_10bit.mkv` | **PASS** — 74.1 ms, `hwdec=videotoolbox`, `opus`, seek err `0.029s` | **PASS** — 21.7 ms, `videotoolbox`, `opus`, seek err `0.033s` | **FAIL** — `-11828 Cannot Open` (5.6 ms) |
| `sample_av1.mkv` | **PASS** — 90.3 ms, `hwdec=no` (SW `dav1d` fallback), seek err `0.029s` | **PASS** — 78.7 ms, SW `dav1d`, seek err `0.032s` | **FAIL** — `-11828 Cannot Open` (4.6 ms) |
| `sample_vp9.webm` | **PASS** — 71.8 ms, `hwdec=videotoolbox`, `opus`, seek err `0.029s` | **PASS** — 43.1 ms, `avcodec` (SW), seek err `0.028s` | **FAIL** — `-11828 Cannot Open` (3.3 ms) |
| `sample_mpeg2.ts` | **PASS** — 54.4 ms, `hwdec=no` (SW fallback), `mp2`, seek err `0.343s` | **PASS** — 20.8 ms, `avcodec` (SW), seek err `0.000s` | **PASS** — 44.2 ms, seek err `0.001s` |
| `sample_multitrack.mkv` | **PASS** — 46.8 ms, `hwdec=videotoolbox`, 2A+2S+3 chapters, seek err `0.000s` | **PASS** — 33.0 ms, 2A+2S+3 chapters, seek err `0.035s` | **FAIL** — `-11828 Cannot Open` (6.1 ms) |
| `sample_4k_60fps.mp4` | **PASS** — 125.8 ms, `hwdec=videotoolbox`, seek err `0.017s` | **PASS** — 21.6 ms, `videotoolbox`, seek err `0.000s` | **PASS** — 48.5 ms, seek err `0.000s` |
| `sample_corrupt.mp4` | **FAIL (Clean)** — 18.6 ms, `MPV_END_FILE_REASON_ERROR (-17): unrecognized file format` | **FAIL (Slow timeout)** — 6006.0 ms wait before `state=4 (Stopped)` | **FAIL (Clean)** — 5.8 ms, `-11829 Cannot Open` |
| `01_Nephrology_GN_Visual_Lecture.mp4` (87m) | **PASS** — 79.9 ms, `hwdec=videotoolbox`, 9 chapters, `mov_text(ara)`, seek err `0.033s` (63.9 ms) | **PASS** — 43.7 ms, `videotoolbox`, 9 chapters, seek err `0.002s` | **PASS** — 59.3 ms, 9 chapters, seek err `0.000s` (54.8 ms) |

---

## 3. Feature & Capability Matrix (All 16 Section 9 Criteria)

| Criterion | `libmpv` (`MPVKit 1.1.1`) | `VLCKit 4.0` (`4.0.0-dev`) | `AVFoundation` / `AVPlayer` |
|---|---|---|---|
| **1. Container & codec coverage** | **Excellent:** Passed 8/8 valid clips including MKV, WebM, HEVC 10-bit, AV1, VP9, MPEG-2 TS, 4K60 | **Excellent:** Passed 8/8 valid clips | **Limited:** Failed 4/8 clips (all MKV and WebM) |
| **2. Hardware decode + SW fallback** | **Verified:** `VideoToolbox` active on H.264, HEVC 8/10-bit, VP9, 4K60; clean SW fallback (`dav1d` / `ffmpeg`) on AV1/MPEG-2 | **Verified:** `VideoToolbox` on H.264/HEVC 8&10-bit/4K60; `dav1d`/`avcodec` SW on AV1/VP9/MPEG-2 (VP9 ran SW instead of VT) | **Apple-only formats:** Hardware decode on MP4/MOV; zero MKV/WebM |
| **3. External SRT/VTT/ASS** | **Full:** `sub-add` loads SRT, VTT, ASS live (`rc=0`); full `libass` styling API | **Partial:** `addPlaybackSlave` loads SRT/ASS, but Subtitle Studio styling properties are minimal (`scale` + `delay` only) | **None natively:** Rejects standalone SRT/VTT/ASS |
| **4. Arabic RTL & Mixed Bilingual (Visual PNG Inspection)** | **Stronger for SRT, nuanced for raw ASS:** SRT rendered true RTL paragraph order (`يتم حساب معدل` on right -> `eGFR` -> `CKD (Stage 3b)` on left; real lecture `.nephron` on left). *Caveat found:* `sample_arabic_mixed.srt` line 2 (`< 30 mg/g albumin...`) reordered `mg/g` to left of `albumin-to-creatinine`, and raw `.ass` defaulted to LTR base direction without `\fe178`/Unicode isolates — addressable in Phase 4 via explicit Unicode Bidi isolates / `libass` formatting | **Defective on SRT:** Visual inspection of `vlc_sub_srt_mixed.png` and `vlc_sub_real_nephrology_25s.png` proved VLC's `freetype` SRT renderer places Arabic clauses in **LTR visual order** (`يتم حساب معدل` on left, `mL/min/1.73m²` on right; `nephron.` on right instead of left) | **Not applicable** (no SRT/ASS) |
| **5. Dual subtitles & independent style** | **Supported:** `sid` + `secondary-sid` rendered simultaneously in `mpv_sub_dual_tracks.png` (top English + bottom Arabic). Independent secondary styling is partially constrained (`secondary-sub-ass-override` / plain text properties) | **Supported in v4 only:** `selectTextTracks([t1, t2])` exists in v4 API, but lacks independent secondary positioning/styling controls | **Unsupported** |
| **6. Multi-track audio & chapters** | **Full:** Track codecs/languages/titles (`aid`, `sid`) and chapters (`chapter-list/count`) accurate | **Full:** `audioTracks`/`textTracks`, `selectTextTracks`, chapters | **Partial:** Only MP4/MOV; fails MKV |
| **7. Accurate seek & frame step** | **Verified:** `seek absolute+exact` err `0.000s–0.033s` (MPEG-2 TS `0.343s`), `frame-step` verified (`+0.034s`) | **Verified:** `time = VLCTime(...)` err `0.000s–0.035s`, `gotoNextFrame` -> `Pending(1)` | **Verified:** `0.000s` tolerance zero on MP4/MOV |
| **8. Speed + Audio/Video Studio DSP** | **Full:** `speed` + `audio-pitch-correction`, `brightness`/`contrast`/`saturation`/`gamma`/`hue`/zoom/pan/rotate/crop/flip, live `af=lavfi=[equalizer=...]` | **Partial:** `rate`, `VLCAdjustFilter` (brightness/contrast/hue/sat/gamma), `VLCAudioEqualizer` (18 presets); lacks libmpv's flexible `lavfi` filter graph / sharpness / custom crop-pan shaders | **Minimal:** Requires building custom `AVAudioMix` / `AVVideoComposition` |
| **9. 4K60 & HDR posture** | **Verified 4K60 VT:** `libplacebo` + `VK_EXT_hdr_metadata` + `VK_EXT_swapchain_colorspace` supported via MoltenVK; requires EDR/display check in Phase 2/5 | **Verified 4K60 VT:** Uses OpenGL `CVPX` interop in `VLCVideoView`; lacks `libplacebo` Vulkan/Metal HDR tone-mapping pipeline | **Native EDR/HDR:** Best native macOS EDR pipeline for MP4/MOV only |
| **10. HLS / DASH / RTSP / Network** | **Supported** via FFmpeg demuxers (`HLS`, `HTTPS`, `RTSP`, `DASH` where built with `libxml2`); requires fixing `MPVKit`'s `tls-verify=false` patch! | **Supported** natively via libVLC access/demux modules | **HLS & HTTP only** (no RTSP, no DASH) |
| **11. macOS embedding & Liquid Glass** | **Verified (`MPVWindowPoC`):** `CAMetalLayer` + `MoltenVK` (`2240×1320` Retina @ `2.0x`) under SwiftUI `GlassEffectContainer` + `.glassEffect(.regular, in: Capsule())` compiled, played 87m lecture at `27.50s`, and terminated cleanly | **Verified (`VLCVideoView`):** Embeds easily via `NSViewRepresentable`, backed by OpenGL `VLCVideoView` | **Native:** `AVPlayerLayer` / `AVPictureInPictureController` |
| **12. Memory, CPU & clean teardown** | **Measured:** Initial 34.3 MB; 5× full create/open/seek/destroy RSS `300.55 → 304.95 MB` (`+4.41 MB`), clean `VkDevice`/`VkInstance` destroy | **Measured:** Initial 35.9 MB; 5× create/play/stop RSS `255.33 → 257.55 MB` (`+2.22 MB`) | **Measured:** Initial 6.7 MB; 5× cycle `55.62 → 58.28 MB` (`+2.66 MB`) |
| **13. Binary size & packaging** | `MPVWindowPoC` debug binary **40 MB** (`otool -L`: Apple system frameworks only); `MPVKit` LGPL universal slice **165 MB** (static `.a`) | `VLCKitSpikeRunner` 162 KB + `VLCKit.framework` universal dynamic slice **105 MB**; SPM zip **874.2 MB** multi-platform | **0 MB** (Apple OS frameworks) |
| **14. Maintenance & release maturity** | **Upstream `mpv` / `FFmpeg`: Healthy & active.** *Wrapper caveat:* `MPVKit` warns it is for learning/infrequent maintenance -> adopt reproducible own dynamic build before release | **Pre-release caveat:** Official SPM currently points to `VLCKit 4.0.0-dev` unstable snapshots (`unstable/VLCKit-4.0-...zip`) with umbrella header warning (`VLCVideoCommon.h`) | **OS-maintained** by Apple |
| **15. Licensing & patents** | **LGPL v2.1+ / LGPL v3** (excluding `-GPL` slices). *Static `.a` in MPVKit requires relinking objects or switching to dynamic `.framework`/`.dylib`!* Patent notice applies to H.264/HEVC decoders if not delegating to Apple VideoToolbox | **LGPL v2.1+** (dynamic `VLCKit.framework` satisfies LGPL relinkability out of the box) | **Apple Proprietary SDK** |

---

## 4. Gate 0 Approved Decision & Rendering Strategy Evaluation

**Gate 0 Outcome (2026-12-15):** Product Owner approved **`libmpv`** behind `PlaybackEngine` and mandated:
- **Zero `MPVKit 1.1.1` dependency** (not even temporarily).
- **Reproducible, pinned, `arm64`-only dynamic LGPL `libmpv` build** (`--disable-gpl --disable-nonfree`, TLS verification ON via Apple `SecureTransport`, audited linkage and license notices).
- **`AVFoundation`** strictly for native auxiliary operations when the particular media format is supported.

### Rendering Strategy Comparison (`libmpv` on macOS 26+)

| Criterion | `MPV_RENDER_API_TYPE_OPENGL` + `CAOpenGLLayer` (Phase 1 Choice) | `vo=gpu-next` + `MoltenVK` PR #7857 `CAMetalLayer` (Phase 0 PoC) |
|---|---|---|
| **Upstream mpv support** | **Official upstream `libmpv/render_gl.h` API** (zero unmerged mpv patches) | Requires unmerged `MPVKit` `0001-player-add-moltenvk-context.patch` (`wid` → `CAMetalLayer`) |
| **VideoToolbox HW decode** | Supported (`-Dvideotoolbox-gl=enabled`, `CVOpenGLTextureCache` zero-copy) | Supported (`videotoolbox-pl` + Vulkan interop) |
| **SwiftUI / AppKit embedding** | Native `CAOpenGLLayer` inside `NSViewRepresentable` with deterministic `mpv_render_context_free` | Uses raw `WinID` (`intptr_t` pointer to `CAMetalLayer`) outside `mpv_render_context` |
| **macOS SDK status** | OpenGL is deprecated by Apple (still functional in macOS 27.2.1); monitor in `RSK-11` | Translates Vulkan → Metal via MoltenVK + shaderc (`~50 MB` extra dependencies) |
| **HDR / `libplacebo` readiness** | Uses `mpv` OpenGL renderer (`vo=libmpv`); sufficient for Phase 1–4 SDR/study; HDR EDR requires future render API update | Modern `libplacebo` Vulkan path, but depends on non-upstream patch or waiting for upstream `vo_libmpv` `gpu-next` |

**Phase 1 Engineering Choice:** Use **`MPV_RENDER_API_TYPE_OPENGL` + `CAOpenGLLayer`** behind `VideoRenderHost` so our dynamic LGPL `libmpv` build stays 100% upstream-clean, avoids `MoltenVK`/`shaderc` bloat and unmerged patches, and cleanly abstracts the render surface for future Metal/Vulkan upgrades.
