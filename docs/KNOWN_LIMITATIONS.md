# MacVideoPlayer — Known Limitations

All limitations observed in Phases 0–4 are recorded honestly without concealment.

---

## 1. Engine & Codec Limitations (Verified on Apple M1, macOS 27.2.1)

1. **No AV1 Hardware Decode on Apple M1:** Apple M1 hardware lacks a dedicated AV1 VideoToolbox decoder (unlike M3+). `libmpv` automatically falls back to software decoding via bundled `libdav1d 1.5.5`, increasing CPU/battery load on high-bitrate AV1 files.
2. **No MPEG-2 Hardware Decode (`sample_mpeg2.ts`):** Decoded in software by FFmpeg (`hwdec=no`); MPEG-TS exact-seek deviation measured `0.343s` in Phase 0 due to TS packet/keyframe structure.
3. **`vo=libmpv` OpenGL `CAOpenGLLayer` Rendering Path (Re-Validated at Gate 1A):** Gate 1A inspected upstream `mpv v0.41.0`, `v0.42.0`, and `master` plus an isolated `-Dmacos-cocoa-cb=enabled` spike (`CocoaCBSpike`). `cocoa-cb` is also OpenGL (`CAOpenGLLayer`), cannot embed inside host `NSView`s (`[vo/libmpv] No render context set.`), ignores `--wid`, and `--cocoa-cb-renderer=gpu-next` is unreleased `master`-only (still using OpenGL `MPV_RENDER_API_TYPE_OPENGL`). MacVideoPlayer therefore retains `CAOpenGLLayer` (OpenGL 3.2 Core Profile) strictly behind `VideoRenderHost`. Apple deprecated OpenGL in macOS 10.14 (`GL_SILENCE_DEPRECATION` compiler warnings remain; future Metal migration tracked under `RSK-11`).
4. **Screen/Frame Capture Under `vo=libmpv`:** `mpv`'s `screenshot-raw` command returns error `-10` under `vo=libmpv` because `vo_libmpv` delegates frame output to host GL FBOs rather than maintaining an internal VO surface. Frame/subtitle PNG capture (`captureRawPNG`) therefore renders the active `mpv_render_context` into an offscreen OpenGL FBO (`glReadPixels`), which accurately captures real GPU video + `libass` subtitle compositing.
5. **Dual-Subtitle Independent Styling (`libmpv`):** `libmpv` renders two simultaneous subtitle tracks cleanly (`sid` + `secondary-sid`), verified in `phase1_dual_subtitles.png`. However, `secondary-sid` styling parity is constrained by `libmpv`'s secondary subtitle options; Phase 4 must audit per-track controls honestly and disable unsupported capabilities via `PlaybackCapabilities`.
6. **HDR Presentation:** Not claimed active on SDR display or `CAOpenGLLayer` in Phase 1; verified SDR presentation only (`pixelFormat` metadata reported accurately in diagnostics).

7. **CoreAudio AudioUnit rejects the stereo channel-layout tag on macOS 27.2.1 (Phase 3 finding):** With `ao=coreaudio`, mpv selects `MacBook Air Speakers` and then fails with `unable to set the input channel layout on the audio unit (-50)` → `Could not open/initialize audio device -> no sound` (reproduced with a standalone C probe against the bundled libmpv). The session now uses `ao=coreaudio,avfoundation`; mpv's `avfoundation` AO opens the same default device (`48000 Hz · stereo · float`). Whether the product owner hears sound on every Mac/output (AirPods, HDMI, 5.1 receivers) is **unverified**; see `PHASE-03.md` manual audio test. Root cause inside the upstream `coreaudio` AO is not investigated further.
8. **Audio output could not be heard by the agent:** Engine commands (track switch, mute, volume, delay) are verified; audible output is not (no listening was possible). Audio-delay direction is **not** conclusively verified: an offline `ao=pcm` probe with the flash/beep clip gave identical output for `0` and `+0.5` (10.0 s) and a 9.5 s stream whose first beep sample appeared at 0.503 s for `-0.5`, which is inconclusive for the `+` direction. mpv's documented convention (positive = audio later) is what the UI labels assume; confirm by ear/eye with `p3_sync_flash_beep.mp4`.
9. **Bitmap subtitles (PGS/DVD/DVB):** shown as selectable "image-based" tracks; no bitmap-specific test fixture exists yet, so rendering of such tracks is not verified.
10. **Sidecar auto-match scope:** only the media's own folder (one `contentsOfDirectory` call per load) and only `srt/vtt/ass/ssa`. In the future App Sandbox build the folder listing may be denied; the manual picker still works (not testable until Phase 12).
11. **External subtitle files are re-attached by path/bookmark.** A moved/deleted file falls back to default tracks with a visible notice; `.withSecurityScope` bookmark resolution is only exercised for non-sandboxed paths today.
12. **Per-media preference identity (`Resolved in Phase 6`):** Replaced legacy URL+size matching with UUID `MediaItemRecord` identity (`v6`), async partial SHA-256 fingerprinting, `(volumeUUID, fileResourceIDHash)` rename/move tracking, legacy preference key migration (`media_key_aliases`), and interactive relink/conflict prompts.
13. **Phase 6 Persistence & Study Mode Boundaries (Honest Accounting):**
    - **Max unsaved progress window on sudden crash/`SIGKILL`:** Playback resume position and watched intervals flush automatically every **5.0 seconds** during continuous playback, plus immediately on pause, stop, media switch, and graceful app termination (`ADR-006`). Active study timer snapshots flush every 10 seconds and orphaned `isActive = 1` rows close cleanly on next launch without inflating elapsed time.
    - **Curated Course → Subject → Lecture Hierarchy (`REQ-STD-006`) & Sentence-Level Transcript Repeat (`REQ-STD-007`):** Study records support editable categories, tags, bookmarks, chapters, flashcards, and Review Queue items in Phase 6; hierarchical `Collection` trees (`Courses → Subjects → Lectures`) belong to Phase 9 Media Library (`REQ-LIB-002`) and transcript-segment sentence repeat belongs to Phase 7 Transcript Workspace (`REQ-TRN-001`).
    - **Security-Scoped Bookmarks Under App Sandbox:** `MediaFingerprintService` + `SecurityScopedAccessSession` create/resolve `.withSecurityScope` bookmarks, while full App Sandbox (`com.apple.security.app-sandbox`) entitlement testing takes place in Phase 12 Release Hardening.

---

## 2. Subtitle & Arabic/Bilingual Status & Remaining Limitations (Phase 4 Updated)

1. **Resolved in Phase 4 (`SubtitleBidiNormalizer`) — ASS `Encoding: 1` LTR Fallback & SRT/ASS `<`/`>`/Parenthesis Ordering:**
   - **Original cause:** `libass` defaults styles with `Encoding: 0` or `Encoding: 1` to `FRIBIDI_PAR_LTR` (ignoring Unicode `RLM`), while UAX #9 mirrors un-isolated `<`/`>` and detaches trailing closing parentheses on mixed tokens like `CKD (Stage 3b)`. Additionally, passing non-zero `sub-spacing` to `libmpv` maps to horizontal character tracking (`\fsp`), which broke HarfBuzz Arabic cursive glyph joining in early Phase 4 testing.
   - **Phase 4 resolution:** When `bidiNormalizationEnabled` is active on subtitles containing Arabic scalars, `SubtitleBidiNormalizer` writes a reversible UTF-8 temporary file under `/tmp/MacVideoPlayerSubCache` (never modifying the user's source file) that: (a) upgrades `[V4+ Styles]` `Encoding: 0/1` to `-1` (`FRIBIDI_PAR_ON` UAX #9 auto-direction per line while preserving UTF-8 HarfBuzz shaping and keeping pure-English styles LTR), (b) anchors Arabic segments with `RLM` (`U+200F`), and (c) wraps mixed comparison tokens (`< 30 mg/g`, `>= 6.5%`, `< 130/80 mmHg`) and trailing parenthesized Latin terms (`CKD (Stage 3b)`) in `LRI`/`PDI` (`U+2066`..`U+2069`). `LibmpvPlaybackSession` keeps `sub-spacing = 0` so Arabic cursive ligatures remain unbroken.
   - **Verified visually** in `phase4_arabic_ass_fixed.png`, `phase4_arabic_srt_bidi_fixed.png`, `phase4_subtitle_studio_dark.png`, and `phase4_subtitle_studio_light.png`.
2. **Remaining Dual-Subtitle Secondary Styling Limitation (`libmpv`):** `libmpv` renders primary (`sid`) and secondary (`secondary-sid`) subtitles concurrently and exposes independent vertical positioning (`secondary-sub-pos`), verified in `phase4_dual_subtitles_styled.png`. However, `libmpv` shares font family, font size, colors, outline, shadow, and background options across both subtitle slots (`supportsIndependentSecondarySubtitleStyle` remains `false`). `SubtitleStudioView` discloses this limitation explicitly and exposes only the genuinely independent secondary vertical position control.
3. **Line-Spacing Slider Under HarfBuzz Arabic Constraints:** Because `libmpv`'s `sub-spacing` maps to `\fsp` (horizontal glyph tracking rather than vertical leading) and non-zero values disconnect Arabic cursive letters, `LibmpvPlaybackSession` forces `sub-spacing = 0`. `SubtitleStyle.lineSpacing` continues to persist cleanly in SQLite so future ASS override rewriting or custom rendering can apply safe vertical leading without breaking Arabic shaping.
4. **Complex ASS Override Tags & Un-isolated Standalone Tokens:** Normalization targets external `SRT`/`VTT`/`ASS`/`SSA` text streams when loaded (`bidiNormalizationEnabled` toggle in Subtitle Studio). Embedded binary PGS/VOBSUB bitmaps or embedded ASS tracks remain rendered as muxed unless exported, and custom inline ASS positioning (`\pos(...)`) or overridden style settings under `sub-ass-override=force` apply uniformly without altering original subtitle files on disk.
5. **Subtitle Font Preview & Color Picker Scope:** The Subtitle Studio provides recommended verified Arabic/Latin system fonts (`Geeza Pro`, `SF Arabic`, `Helvetica Neue`, `Arial`, `Menlo`) plus arbitrary installed font name selection, and curated legible color swatches; full OS font-panel/eyedropper integration is not required here.

---

## 3. Platform, Sandbox & Release Limitations

1. **macOS 26+ Apple Silicon Baseline:** Target locked at `macOS 26.0+` (`arm64` only). Intel (`x86_64`) and pre-macOS 26 systems are not supported.
2. **Signing Certificate & Notarization:** Bundle is currently signed cleanly with `Apple Development: sasa.gaber0@gmail.com (78L5834Z6K)` under Hardened Runtime (`--options runtime`). Gatekeeper `Developer ID Application` signing + `notarytool` notarization/stapling remain Phase 12 deliverables.
3. **App Sandbox Entitlements:** Phase 1 builds validate Hardened Runtime outside Apple's App Sandbox (`com.apple.security.app-sandbox` not enabled yet); `SecurityScopedAccessSession` is already wired in `MediaServices` ahead of Phase 12 sandbox/DMG finalization.
4. **Hardened Runtime `@rpath` Leaf Matching:** `Scripts/package_app.sh` normalizes FFmpeg major-SONAME symlinks into real files whose filename matches `LC_ID_DYLIB` (`@rpath/libavcodec.63.dylib`, etc.) because macOS Hardened Runtime `dyld` rejects mismatched symlink leaf names (`libavcodec.63.dylib` -> `libavcodec.63.24.100.dylib`).
5. **Picture-in-Picture (`AVPictureInPictureController`):** Apple's native PiP controller expects `AVPlayerLayer` or `AVSampleBufferDisplayLayer`, not `CAOpenGLLayer`. Deferred for Phase 10 evaluation.
6. **Zero AI in Current Scope:** Automatic transcription, AI summaries, AI flashcards, and AI semantic search are strictly excluded from Phases 1–13.

---

## 4. Phase 5 Audio & Video Studio Technical Findings

1. **Video Flip & Hardware Decode Interaction (`vf=lavfi=[hflip/vflip]`):** `libmpv` does not allow negative `video-scale-x` (`rc=-9`). Horizontal and vertical flips therefore route through FFmpeg's `lavfi` filters (`hflip`, `vflip`) only while a flip toggle is active. When both flips are off (default), `vf` is cleared back to `""` so zero-copy `videotoolbox` rendering resumes automatically.
2. **Crop Precision (`video-crop`):** `libmpv` rejects fractional percentage crop strings (`-9`); `CropState.mpvVideoCropString` rounds percentages to whole integers (`80%x80%+5%+10%`).
3. **Speech Clarity & Noise Reduction Scope:** Speech Clarity uses deterministic FFmpeg `highpass`, parametric `equalizer`, and `acompressor`; Noise Reduction uses stationary FFT spectral subtraction (`afftdn`) plus automatic peak limiting (`alimiter`). Neither claims neural source separation.
4. **Audio Output Device Enumeration & Deferred Manual DSP/Hotplug Listening (Gate 5 Condition -> Phase 12):** `AudioOutputDevice.parseMpvDeviceListJSON` deduplicates duplicate `avfoundation/*` mirror entries when a matching `coreaudio/*` UID exists. Normal audio playback, audio track switching, mute, and volume were manually confirmed by the Product Owner. The following 6 items remain **NOT TESTED manually** and were explicitly deferred by the Product Owner on 2026-12-15 as mandatory Gate 12 release acceptance criteria:
   - Equalizer audible effectiveness and quality (`NOT TESTED` manually).
   - Speech Clarity audible effectiveness and quality (`NOT TESTED` manually).
   - Dynamic Volume Normalization (`dynaudnorm`) (`NOT TESTED` manually).
   - Stationary FFT Noise Reduction (`afftdn`) (`NOT TESTED` manually).
   - Peak limiting (`alimiter`) (`NOT TESTED` manually).
   - Audio output device switching and hotplug behavior (`NOT TESTED` manually).
