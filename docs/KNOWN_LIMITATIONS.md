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
12. **Per-media preference identity (`Resolved in Phase 6 / Hardened at Gate 6A`):** Replaced legacy URL+size matching with UUID `MediaItemRecord` identity (`v6`), async partial SHA-256 fingerprinting, `(volumeUUID, fileResourceIDHash)` rename/move tracking, legacy preference key isolation/migration (`media_key_aliases` + `urn:macvideoplayer:media:<uuid>`), and explicit user-confirmation prompts on replaced paths (including partial-fingerprint collisions across distinct inodes) and unavailable Tier 3 partial-fingerprint matches (`.possibleRelink`).
13. **Phase 6 / Gate 6A Persistence & Study Mode Boundaries (Honest Accounting):**
    - **Observed crash/`SIGKILL` flush behavior (not a universal OS/power-loss guarantee):** Playback resume position and watched intervals flush automatically every **5.0 seconds** during continuous playback, plus immediately on pause, stop, media switch, and graceful app termination (`ADR-006`). Active study timer snapshots flush every 10 seconds and orphaned `isActive = 1` rows close cleanly on next launch without inflating elapsed time. Isolated `SIGKILL` tests confirm committed records survive cleanly with `PRAGMA integrity_check == ok` and `foreign_key_check == 0`, while unpersisted playback progress depends on whether the 5s timer fired before process termination and remains subject to OS/hardware I/O scheduling on sudden power loss.
    - **Adaptive Transport Layout (`800×520` w/ max `560 pt` Study panel):** `FloatingTransportBarView` adapts across `.regular` (`>= 640 pt` canvas), `.compact` (`380..<640 pt`), and `.ultraCompact` (`< 380 pt`) densities with secondary actions accessible inside the More menu and zero clipping/overlap down to `240 pt` canvas width. In `.ultraCompact` (`240 pt` canvas), transient wide error banners may truncate text cleanly inside the canvas bounds while controls remain unclipped.
    - **Curated Course → Subject → Lecture Hierarchy (`REQ-STD-006`) & Sentence-Level Transcript Repeat (`REQ-STD-007`):** Study records support editable categories, tags, bookmarks, chapters, flashcards, and Review Queue items in Phase 6; hierarchical `Collection` trees (`Courses → Subjects → Lectures`) belong to Phase 9 Media Library (`REQ-LIB-002`) and transcript-segment sentence repeat belongs to Phase 7 Transcript Workspace (`REQ-TRN-001`).
    - **Security-Scoped Bookmarks Under App Sandbox:** `MediaFingerprintService` + `SecurityScopedAccessSession` create/resolve `.withSecurityScope` bookmarks, while full App Sandbox (`com.apple.security.app-sandbox`) entitlement testing takes place in Phase 12 Release Hardening.
14. **Conditional Gate 6 Open Release & Verification Items (2026-12-15):**
    - **Gate 5 Deferred Manual Verification (Phase 12):** Audible Equalizer effectiveness/quality, Speech Clarity audible quality, Dynamic Volume Normalization, Stationary FFT Noise Reduction, Peak limiting, and audio output device switching/hotplug remain **NOT TESTED** manually.
    - **Gate 6 Outstanding Manual Verification:** Live VoiceOver walkthrough and Product-Owner Study Workspace manual QA remain **NOT TESTED** manually.
    - **Performance Items Requiring Final Release Verification (Phase 12):** 4K60 warmup dropped frames, intermittent steady-state dropped-frame spikes, long-lecture playback variability, and media-open/seek-latency variability on 8 GB Apple Silicon M1.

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

---

## 5. Phase 7 Transcript Workspace Scope & Deferred Items

1. **Zero-AI Transcript Scope:** Transcript Workspace supports offline import (TXT, SRT, WebVTT, ASS/SSA) and manual authoring/editing only. Plain-text `.txt` imports remain explicitly untimed (`startSec = nil`) without invented timestamps; automatic speech recognition (ASR) and AI generation are excluded.
2. **Deferred Manual & Release Verification (Gate 5 / Gate 6 / Gate 7 -> Phase 12):** Live VoiceOver walkthrough, Product-Owner Study & Transcript Workspace manual QA, Gate 5 Audio Studio DSP listening/hotplug checks, release performance variability (4K60 warmup/steady-state spikes, long-lecture & seek variability), and Apple Developer ID signing/notarization remain `NOT TESTED` / deferred to Phase 12.

---

## 6. Phase 8 Smart Timeline Technical Decisions

1. **MKV / WebM Hover Thumbnails:** `TimelineThumbnailService` uses native `AVAssetImageGenerator` so active `libmpv` playback is never disturbed and unbounded secondary decoders are avoided. Containers unsupported by AVFoundation (such as MKV/WebM) fall back cleanly to the timestamp/marker preview pill.
2. **Optional Audio Waveform Deferred:** Full-file audio waveform decoding for 1–3 hour lectures on an 8 GB M1 baseline would introduce significant memory/CPU overhead and is intentionally deferred/omitted.

---

## 7. Phase 10 Streaming & Window Mode Findings

1. **Native System Picture-in-Picture (`RSK-09`):** `AVPictureInPictureController` requires `AVPlayerLayer` or `AVSampleBufferDisplayLayer`, whereas `libmpv` renders through `CAOpenGLLayer`. MacVideoPlayer provides a **Floating Mini Player** (`420×236`, Always-on-Top, borderless, movable by background) as the honest compatible alternative.
2. **Protocol Coverage:** Direct HTTP and HLS (`.m3u8`) were verified end-to-end against a controlled local Python server with `tls-verify=yes` preserved. HTTPS, MPEG-DASH (`.mpd`), and RTSP are validated by `NetworkURLValidator` and supported by the `libmpv` FFmpeg demuxer, but live remote DASH/RTSP servers were not tested in the offline sandbox. Multi-monitor physical external-display moves are deferred to Phase 12 manual QA.

---

## 8. Gate 12A / Phase 12B (RC3) Audit Dispositions

1. **System-Wide Global Shortcuts (`DEFERRED / BLOCKED`):** Local in-app custom shortcuts, conflict detection, video-surface scroll wheel, and `MPRemoteCommandCenter` media keys are implemented and verified. System-wide global hotkeys while unfocused require an Accessibility hotkey daemon outside the App Sandbox and remain deferred.
2. **Privacy-Safe Remote Stream Persistence (`v12`):** Userinfo, query strings (including arbitrary signed tokens), fragments, and sensitive path segments are stripped before SQLite persistence, and `requiresReauthorization` is recorded explicitly; reopening a non-replayable recent stream prompts the user to re-enter an authorized URL. No physical erasure of historical SQLite freelist pages, WAL frames, or old backups is claimed.
3. **Unattended Long Playback Display Sleep:** During unattended 182s CLI playback, macOS display/App Nap throttled `CAOpenGLLayer` after ~120s (`3377` dropped frames), whereas active 32s Study Workspace and 62s 1080p/4K60 runs showed `0` steady-state frame drops after warmup. **Resolved in RC4/RC5:** `LibmpvPlaybackSession` now holds a strictly scoped `ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleDisplaySleepDisabled])` assertion only while `status == .playing && currentState.media != nil && !isShutDown`, ending immediately on pause/stop/EOF/error/shutdown.

---

## 9. RC6 Release Acceptance Status & External / Manual Prerequisites

1. **OpenGL `CAOpenGLLayer` Deprecation (`RSK-11`):** Apple deprecated `CAOpenGLLayer` in macOS 10.14. MacVideoPlayer isolates all OpenGL logic behind `VideoRenderHost` (`LibmpvOpenGLLayerView`) so a future Metal/MoltenVK or upstream `gpu-next` backend can replace it without touching UI or domain layers.
2. **Unattended Host Screen Occlusion:** While active foreground playback (`visible=true`) yields 0 sustained 1080p drops, macOS window occlusion/screen-lock (`visible=false`) halts `CAOpenGLLayer` draw callbacks and causes `libmpv` to count dropped frames (~24–30 fps) for the occluded duration.
3. **External / Manual Verification Items (Preserved Honestly):**
   - **Developer ID Signing & Notarization:** `BLOCKED` (no Developer ID Application certificate or App Store Connect credentials in environment; locally signed with `Apple Development` + Hardened Runtime).
   - **Gate 5 Audible Audio DSP Quality:** `NOT TESTED` manually.
   - **CoreAudio Device Switching & Hotplug:** `NOT TESTED` manually.
   - **Live Interactive VoiceOver Walkthrough:** `NOT TESTED` manually.
   - **Physical Multi-Monitor Fullscreen Move:** `NOT TESTED` (single display).
   - **Product-Owner Final Release Acceptance:** `NOT TESTED` (pending owner review of RC8).

---

## 10. RC8 Performance & App Icon Limitations

1. **Rendering Backend (`CAOpenGLLayer` Preserved):** `libmpv v0.41.0` (`Vendor/libmpv/include/mpv/render.h`) exposes only `MPV_RENDER_API_TYPE_OPENGL` and `MPV_RENDER_API_TYPE_SW`, and `libplacebo v7.387.0` is built with `-Dvulkan=disabled` (zero MoltenVK). `CAOpenGLLayer` + `videotoolbox-gl` is preserved and optimized (`MPV_RENDER_PARAM_BLOCK_FOR_TARGET_TIME = 0`, `mpv_render_context_update`, `mpv_render_context_report_swap`, event-driven `waitForRenderContextReady`).
2. **App Icon Concept Generation Quota (`9/12` Concepts):** Antigravity's `image-generator` (`gemini-nano-banana-3`) generated 9 distinct concepts before hitting the server's quota limit (`HTTP 429 ResourceExhausted`, reset after `4h57m51s`) on `concept_06`. No older image model was substituted. The selected winner (`concept_04_knowledge_motion`) was reconstructed into 3 clean SVG vector layers and compiled natively into `Assets.car` + `AppIcon.icns` via Xcode 27.2 `xcrun actool`.
3. **120-Minute Sustained Playback Workload:** Deferred/not run in this session; the uninterrupted 60-minute sustained playback + study interaction workload is executed and verified instead.
4. **Live Synthetic Keystrokes:** `osascript` / `System Events` synthetic keystrokes remain blocked by macOS Accessibility TCC (`error 1002`) in this environment.

---

## 10. RC7 UX & Interaction Verification Notes

1. **Automated Synthetic Keystroke Synthesis (`osascript` Error `1002`):** `System Events` keystroke injection is blocked by macOS Accessibility TCC on this host. Keyboard shortcut routing (`Space`, `⌥⌘T`, `⌘0`, `⌘/`, etc.), conflict resolution, and 120-click Study tab switching are verified deterministically via `RC7UXAndInteractionTests` and live window launch, while physical trackpad pinch/scroll feel and live interactive keyboard feel await manual product-owner testing.

---

## 5. RC9 Real-World QA & Interaction Limitations

1. **Interactive macOS Accessibility TCC UI Automation:** Live synthetic pointer-drag / button-click automation via `osascript` / `CGEvent` is not exercised in automated CI without interactive Accessibility TCC authorization; smooth dragging (`"videoCanvasSpace"` + zero-animation transaction) and hide-controls behavior are verified via `RC9InteractionAndLayoutTests` (111/111 PASS), `latency_probe_rc9.log`, and 12 real packaged-app screenshots in `docs/verification/rc9/`.
2. **28px Titlebar Safe Area Under `.titled` Window Mask:** When `Hide Controls` (`H`) hides the native toolbar, title, and window buttons (`02b_standard_hide_controls_1280x720.png`, `02c_theater_hide_controls_1280x720.png`), all interactive chrome and translucent pills are 100% removed; only the standard macOS window titlebar safe-area height remains above the video unless using Borderless/Fullscreen mode.
