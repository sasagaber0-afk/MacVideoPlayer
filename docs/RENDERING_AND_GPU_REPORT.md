# MacVideoPlayer RC8 — Rendering & GPU Architecture Report

- **Version:** `v1.0.0-rc8` (Build 20)
- **Hardware / OS:** Apple M1 (`arm64`), macOS 27.2.1, VideoToolbox hardware decoding

---

## 1. Part 7 Rendering Backend Modernization Investigation

An evidence-based evaluation was performed against the pinned media stack (`Vendor/libmpv/include/mpv/render.h` and `Vendor/libmpv/BUILD_PROVENANCE.md`):

1. **Available `libmpv` Render APIs (`render.h:468–470`):**
   - `MPV_RENDER_API_TYPE_OPENGL` (`"opengl"`)
   - `MPV_RENDER_API_TYPE_SW` (`"sw"`)
   - `libmpv v0.41.0` exposes **no** Metal render context API (`MPV_RENDER_API_TYPE_METAL` does not exist in `render.h`).
2. **Pinned Build Configuration (`Vendor/libmpv/BUILD_PROVENANCE.md`):**
   - `mpv v0.41.0` is built with `-Dlibmpv=true -Dcplayer=false -Dgpl=false -Dgl-cocoa=enabled -Dvideotoolbox-gl=enabled`.
   - `libplacebo v7.387.0` is built with `-Dopengl=enabled -Dvulkan=disabled`. MoltenVK is **not** bundled or linked.
3. **Evaluation of `vo=gpu-next` + `gpu-context=macvk` (MoltenVK + `CAMetalLayer`):**
   - Adopting `vo=gpu-next` + `macvk` would require rebuilding the entire native dependency chain to ship MoltenVK + Vulkan loader, replacing the `VideoRenderHost` / `mpv_render_context` embedding model with `wid`-based rendering (which introduces SwiftUI overlay/compositing/z-ordering risks and breaks the existing `captureRawPNG` offscreen FBO capture path).
   - Meanwhile, Apple's macOS OpenGL driver translates `CAOpenGLLayer` CGL textures internally to Metal, and `videotoolbox-gl` already performs zero-copy `CVPixelBuffer` → `IOSurface` texture binding directly from VideoToolbox hardware decode!

### Architectural Decision
**Preserve and deeply optimize `LibmpvCAOpenGLLayer` (`vo=libmpv` + `hwdec=videotoolbox` + `CAOpenGLLayer`)** rather than migrating to `macvk`/MoltenVK. Revisit Metal presentation only if upstream `libmpv` introduces a first-class Metal render API or Apple removes `CAOpenGLLayer` support in a future macOS major release.

---

## 2. RC8 Rendering Pipeline Optimizations (`LibmpvOpenGLLayerView.swift`)

1. **`MPV_RENDER_PARAM_BLOCK_FOR_TARGET_TIME = 0`:**
   - Added to `mpv_render_context_render` parameters inside `draw(inCGLContext:)` so `libmpv` never blocks the Main Thread waiting for target presentation timestamps.
2. **`mpv_render_context_update(mpvCtx)` & `mpv_render_context_report_swap(mpvCtx)`:**
   - Called `mpv_render_context_update` before rendering and `mpv_render_context_report_swap` immediately after rendering so `mpv`'s internal timing feedback loop has accurate swap completion signals.
3. **Event-Driven Context Readiness (`waitForRenderContextReady`):**
   - Eliminated the 4 ms polling + `RunLoop.main.run` spin during `load(media:)`.
4. **Bounded Decoder & Demuxer Configuration (`LibmpvPlaybackSession.swift`):**
   - Added `vd-lavc-threads=0`, `demuxer-max-bytes=67108864` (`64 MiB`), `demuxer-max-back-bytes=33554432` (`32 MiB`), preserving `hwdec=videotoolbox`, `video-timing-offset=0`, and `tls-verify=yes`.

---

## 3. Measured Rendering & Frame Pacing Results (RC7 vs RC8)

| Workload (30s, `1280x720`, visible foreground) | RC7 | RC8 |
|---|---|---|
| **1080p Lecture `1.0x`** | `dropped=0`, `rendered=904–905`, `pacingP50=32.85–33.02ms`, `cpu=19.8–19.9%`, `hwdec=videotoolbox` | `dropped=0`, `rendered=904`, `pacingP50=32.80–33.19ms`, `cpu=20.3–20.4%`, `hwdec=videotoolbox` |
| **4K60 Synthetic `1.0x`** | `dropped=4–9` (`startup=2–7, sustained=2–5`), `rendered=1802–1807`, `pacingP50=16.69ms`, `cpu=31.4–31.9%`, `maxStallMs=12.15–28.64ms` | **`dropped=3–4`** (**`startup=0`**, `sustained=3–4`), `rendered=1802–1804`, `pacingP50=16.69ms`, **`cpu=29.9–30.3%`**, **`maxStallMs=11.09–12.56ms`** |
| **1080p `1.5x` (15s)** | `dropped=0`, `rendered=677`, `pacingP50=21.59ms` | `dropped=0`, `rendered=675`, `pacingP50=21.38ms` |
| **1080p `2.0x` (15s)** | `dropped=2`, `rendered=895`, `pacingP50=16.68ms`, `pacingMax=129.00ms` | `dropped=2`, `rendered=896`, `pacingP50=16.69ms`, **`pacingMax=85.88ms`** |
| **Zoom/Pan Active Pacing (`latency_probe`)** | `rendered=59`, `p50=16.84ms`, `p95=19.21ms`, `max=35.10ms` | **`rendered=61`**, `p50=16.86ms`, **`p95=18.03ms`**, **`max=33.82ms`** |
| **Audio DSP (`Speech Clarity`, 30s)** | — | `dropped=0`, `rendered=903`, `pacingP50=33.09ms`, `cpu=21.1%` |
| **Arabic/English SRT Subtitles (30s)** | — | `dropped=0`, `rendered=904`, `pacingP50=33.10ms`, `cpu=20.4%`, `maxStallMs=15.64ms` |
