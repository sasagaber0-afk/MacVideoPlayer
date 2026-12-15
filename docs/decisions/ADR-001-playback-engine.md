# ADR-001: Primary Playback Engine Selection (`libmpv`) & Dynamic LGPL Packaging

**Status:** Accepted (Approved by Product Owner at Gate 0, 2026-12-15)  
**Date:** 2026-12-15  
**Phase:** Phase 0 → Phase 1  
**Supporting Data:** [PLAYBACK_ENGINE_EVALUATION.md](../PLAYBACK_ENGINE_EVALUATION.md)

---

## Context

MacVideoPlayer requires broad media container/codec coverage (`MP4`, `MKV`, `MOV`, `WebM`, `TS`, `HEVC 10-bit`, `AV1`, `VP9`, `Opus`, `MPEG-2`), VideoToolbox hardware decoding with software fallback, Subtitle Studio with **release-blocker Arabic RTL + mixed English medical terminology** accuracy, dual-subtitle capability, Audio/Video Studio DSP filters, accurate frame stepping, and clean integration inside a native SwiftUI + AppKit (`Liquid Glass`) macOS window.

Three candidates were benchmarked empirically on Apple M1 (macOS 27.2.1): `libmpv` (`MPVKit 1.1.1`), `VLCKit 4.0` (`4.0.0-dev`), and Apple `AVFoundation`/`AVPlayer`.

## Decision

1. **Primary Playback Engine — `libmpv` (`mpv` C API):**
   - Passed 8/8 valid corpus files plus the 87-minute Nephrology lecture (`hwdec=videotoolbox` active on H.264, HEVC 8-bit, HEVC 10-bit, VP9, 4K60; clean software fallback on AV1 and MPEG-2).
   - Passed instant corrupt-file error detection (`18.6 ms` vs `6006 ms` timeout in VLCKit 4.0).
   - Rendered SRT Arabic RTL + mixed English medical sentences in proper RTL visual order (`mpv_sub_srt_mixed.png`, `mpv_sub_real_nephrology_25s.png`), whereas VLCKit 4.0's SRT renderer laid out Arabic clauses left-to-right.
   - Exposes full programmatic control over Subtitle Studio (`libass`), dual tracks (`sid` + `secondary-sid`), Video Studio properties/shaders, and Audio Studio `lavfi` equalizer graphs.
   - Verified clean Retina `2.0x` `CAMetalLayer` (`MoltenVK` + `libplacebo`) embedding under SwiftUI `GlassEffectContainer` + `.glassEffect` in `MPVWindowPoC`.

2. **Secondary Native Helper — `AVFoundation` / `AVAsset`:**
   - Retained strictly for native auxiliary operations (e.g., QuickLook / lightweight metadata inspection) **only when the particular media format is supported** by `AVFoundation`. Never used as a primary multi-format player.

3. **Abstraction Rule (`PlaybackEngine` / `PlaybackSession`):**
   - No UI, Study, or Library code may import `Libmpv`, `CLibmpv`, or C pointers directly. All calls cross the domain `Playback` abstraction layer.

4. **Approved Packaging & LGPL Compliance Mandate (Zero `MPVKit`):**
   - `MPVKit 1.1.1` was used **strictly** for the Phase 0 feasibility spike and is **explicitly rejected** as a production or temporary application dependency.
   - Before app integration in Phase 1, establish a **reproducible, pinned, `arm64`-only dynamically linked LGPL `libmpv` build** (`Scripts/build_libmpv_lgpl.sh`) against LGPL-compatible FFmpeg dependencies (`--disable-gpl --disable-nonfree`), with GPL components disabled, TLS certificate verification enabled (`SecureTransport` / verified trust store), complete linkage & license audits (`BUILD_PROVENANCE.md`), and required LGPL notices + source/offer materials (`THIRD_PARTY_NOTICES.md`, `LGPL_SOURCE_OFFER.md`).
   - Dynamic linking does **not** eliminate LGPL compliance obligations; end-user library relinkability, copyright notices, build scripts/flags, and corresponding source availability remain mandatory.

5. **Phase 1 Rendering Strategy (`CAOpenGLLayer` + `MPV_RENDER_API_TYPE_OPENGL` vs `MoltenVK` PR #7857):**
   - Phase 0 `MPVWindowPoC` relied on `MPVKit`'s unmerged `0001-player-add-moltenvk-context.patch` (`wid` → `CAMetalLayer`). Upstream `mpv v0.42.0` does **not** ship `context_moltenvk.m`, and `libmpv`'s `mpv_render_context` officially supports `MPV_RENDER_API_TYPE_OPENGL` with `videotoolbox-gl` hardware interop.
   - Therefore, Phase 1 adopts upstream **`MPV_RENDER_API_TYPE_OPENGL`** hosted in a dedicated **`CAOpenGLLayer`** subclass (`LibmpvOpenGLLayerView`) behind `VideoRenderHost` — zero unmerged mpv patches, full VideoToolbox zero-copy decode, clean Retina/display backing-scale tracking, and deterministic `mpv_render_context_free` teardown — while keeping `VideoRenderHost` abstracted to evaluate upstream `gpu-next`/Metal render APIs in future phases without leaking into UI or Domain.

## Consequences

- **Positive:** Broadest format coverage, superior Arabic RTL subtitle rendering, deep Audio/Video/Subtitle Studio capabilities, Metal-backed `CAMetalLayer` windowing.
- **Known Risks to Track:**
  - Raw `.ass` files without explicit Unicode Bidi isolates (`RLI`/`PDI`) or Arabic encoding can default to LTR base direction in `libass`, and mixed RTL+unit strings (`< 30 mg/g albumin...`) require explicit Unicode Bidi isolation/normalization QA in Phase 4.
  - Native macOS `AVPictureInPictureController` does not natively consume a `CAMetalLayer`; Phase 10 must evaluate `AVSampleBufferDisplayLayer` bridging vs floating Always-on-Top Mini Player.
  - Dynamic LGPL build pipeline requires build tooling (`meson`, `ninja`, `cmake`, `pkg-config`) and formal LGPL notices/source-offer compliance.
