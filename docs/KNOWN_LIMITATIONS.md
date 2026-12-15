# MacVideoPlayer — Known Limitations

All limitations observed in Phase 0 and Phase 1 are recorded honestly without concealment.

---

## 1. Engine & Codec Limitations (Verified on Apple M1, macOS 27.2.1)

1. **No AV1 Hardware Decode on Apple M1:** Apple M1 hardware lacks a dedicated AV1 VideoToolbox decoder (unlike M3+). `libmpv` automatically falls back to software decoding via bundled `libdav1d 1.5.5`, increasing CPU/battery load on high-bitrate AV1 files.
2. **No MPEG-2 Hardware Decode (`sample_mpeg2.ts`):** Decoded in software by FFmpeg (`hwdec=no`); MPEG-TS exact-seek deviation measured `0.343s` in Phase 0 due to TS packet/keyframe structure.
3. **`vo=libmpv` OpenGL `CAOpenGLLayer` Rendering Path (Re-Validated at Gate 1A):** Gate 1A inspected upstream `mpv v0.41.0`, `v0.42.0`, and `master` plus an isolated `-Dmacos-cocoa-cb=enabled` spike (`CocoaCBSpike`). `cocoa-cb` is also OpenGL (`CAOpenGLLayer`), cannot embed inside host `NSView`s (`[vo/libmpv] No render context set.`), ignores `--wid`, and `--cocoa-cb-renderer=gpu-next` is unreleased `master`-only (still using OpenGL `MPV_RENDER_API_TYPE_OPENGL`). MacVideoPlayer therefore retains `CAOpenGLLayer` (OpenGL 3.2 Core Profile) strictly behind `VideoRenderHost`. Apple deprecated OpenGL in macOS 10.14 (`GL_SILENCE_DEPRECATION` compiler warnings remain; future Metal migration tracked under `RSK-11`).
4. **Screen/Frame Capture Under `vo=libmpv`:** `mpv`'s `screenshot-raw` command returns error `-10` under `vo=libmpv` because `vo_libmpv` delegates frame output to host GL FBOs rather than maintaining an internal VO surface. Frame/subtitle PNG capture (`captureRawPNG`) therefore renders the active `mpv_render_context` into an offscreen OpenGL FBO (`glReadPixels`), which accurately captures real GPU video + `libass` subtitle compositing.
5. **Dual-Subtitle Independent Styling (`libmpv`):** `libmpv` renders two simultaneous subtitle tracks cleanly (`sid` + `secondary-sid`), verified in `phase1_dual_subtitles.png`. However, `secondary-sid` styling parity is constrained by `libmpv`'s secondary subtitle options; Phase 4 must audit per-track controls honestly and disable unsupported capabilities via `PlaybackCapabilities`.
6. **HDR Presentation:** Not claimed active on SDR display or `CAOpenGLLayer` in Phase 1; verified SDR presentation only (`pixelFormat` metadata reported accurately in diagnostics).

---

## 2. Subtitle & Arabic/Bilingual Limitations Found in Phase 0–1

1. **Raw `.ass` Base Paragraph Direction (`sample_arabic_mixed.ass` -> `phase1_arabic_ass_mixed.png`):** When an `.ass` style uses `Encoding: 1` (ANSI/Default) without `Encoding: 178` (Arabic) or Unicode RLE controls, `libass` renders connected Arabic glyphs without tofu boxes but defaults the **paragraph base direction to LTR** (reordering trailing `CKD (Stage 3b)` and `mmHg` vs Arabic clauses). Plain SRT and VTT subtitles apply RTL paragraph base direction automatically (`phase1_arabic_srt_mixed.png`, `phase1_arabic_vtt_mixed.png`). Phase 4 must evaluate automatic ASS RTL normalization/override policies cleanly without breaking intentional styled ASS scripts.
2. **Unicode UAX #9 BiDi Mirroring on `<` (`sample_arabic_mixed.srt` cue 3 -> `phase1_arabic_srt_numbers.png`):** In `النسبة الطبيعية: < 30 mg/g albumin-to-creatinine ratio`, Unicode UAX #9 resolves `<` (`Bidi_Mirrored=Yes`) at the RTL colon-to-digit boundary, mirroring `<` visually (`> 30` when scanned LTR next to `mg/g`, while meaning `< 30` RTL). Phase 4 (`subtitle-bidi-qa`) will evaluate Bidi isolate handling (`LRI`/`PDI`) or authoring guidance.

---

## 3. Platform, Sandbox & Release Limitations

1. **macOS 26+ Apple Silicon Baseline:** Target locked at `macOS 26.0+` (`arm64` only). Intel (`x86_64`) and pre-macOS 26 systems are not supported.
2. **Signing Certificate & Notarization:** Bundle is currently signed cleanly with `Apple Development: sasa.gaber0@gmail.com (78L5834Z6K)` under Hardened Runtime (`--options runtime`). Gatekeeper `Developer ID Application` signing + `notarytool` notarization/stapling remain Phase 12 deliverables.
3. **App Sandbox Entitlements:** Phase 1 builds validate Hardened Runtime outside Apple's App Sandbox (`com.apple.security.app-sandbox` not enabled yet); `SecurityScopedAccessSession` is already wired in `MediaServices` ahead of Phase 12 sandbox/DMG finalization.
4. **Hardened Runtime `@rpath` Leaf Matching:** `Scripts/package_app.sh` normalizes FFmpeg major-SONAME symlinks into real files whose filename matches `LC_ID_DYLIB` (`@rpath/libavcodec.63.dylib`, etc.) because macOS Hardened Runtime `dyld` rejects mismatched symlink leaf names (`libavcodec.63.dylib` -> `libavcodec.63.24.100.dylib`).
5. **Picture-in-Picture (`AVPictureInPictureController`):** Apple's native PiP controller expects `AVPlayerLayer` or `AVSampleBufferDisplayLayer`, not `CAOpenGLLayer`. Deferred for Phase 10 evaluation.
6. **Zero AI in Current Scope:** Automatic transcription, AI summaries, AI flashcards, and AI semantic search are strictly excluded from Phases 1–13.
