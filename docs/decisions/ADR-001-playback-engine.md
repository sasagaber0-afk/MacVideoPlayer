# ADR-001: Primary Playback Engine Selection (`libmpv`)

**Status:** Proposed — Awaiting Product-Owner Approval  
**Date:** 2026-12-15  
**Phase:** Phase 0 (Gate 0 Decision)  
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
   - Retained strictly for fast non-playback OS tasks where Apple frameworks excel (e.g., QuickLook / thumbnail/metadata fallback for native MP4/MOV assets). Never used as a primary multi-format player.

3. **Abstraction Rule (`PlaybackEngine` / `PlaybackSession`):**
   - No UI, Study, or Library code may import `Libmpv` or C pointers directly. All calls cross the domain `Playback` abstraction layer.

4. **Packaging & Licensing Mitigation (Critical):**
   - `MPVKit 1.1.1` was used **only** for the Phase 0 feasibility spike. It must **not** be shipped unmodified to users because it links statically (`.a`), bundles `-GPL` targets in `Package.swift`, disables FFmpeg image encoders, disables TLS certificate verification by default (`0004-default-tls-verify-off.patch`), and is flagged by its author as learning-only.
   - For production delivery, MacVideoPlayer will transition to a **reproducible, pinned, LGPL-only dynamically linked build** (`Libmpv.xcframework` / `.dylib`s) with TLS verification enabled against macOS/CA certificates and zero GPL modules.

## Consequences

- **Positive:** Broadest format coverage, superior Arabic RTL subtitle rendering, deep Audio/Video/Subtitle Studio capabilities, Metal-backed `CAMetalLayer` windowing.
- **Known Risks to Track:**
  - Raw `.ass` files without explicit Unicode Bidi isolates (`RLI`/`PDI`) or Arabic encoding can default to LTR base direction in `libass`, and mixed RTL+unit strings (`< 30 mg/g albumin...`) require explicit Unicode Bidi isolation/normalization QA in Phase 4.
  - Native macOS `AVPictureInPictureController` does not natively consume a `CAMetalLayer`; Phase 10 must evaluate `AVSampleBufferDisplayLayer` bridging vs floating Always-on-Top Mini Player.
  - Dynamic LGPL build pipeline requires build tooling (`meson`, `ninja`, `cmake`, `pkg-config`) and formal LGPL notices/source-offer compliance.
