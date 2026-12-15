# Gate 2 Review — Rendering Architecture Validation & Phase 2 Professional Player

**Date:** 2026-12-15  
**Gate Status:** **READY FOR PRODUCT-OWNER REVIEW** (Stopped at Gate 2; Phase 3 NOT started)  
**Baseline Commit:** `eeb4f44` (`MacVideoPlayer` repository only; parent `Paradox IM Quiz` untouched)  
**Zero AI Scope Guarantee:** Clean (`0` AI SDKs, keys, services, models, settings, or placeholders in `Sources/` or `Tests/`).

---

## 1. Rendering Decision (`Gate 1A`)

### Selected Approach
**Retain `CAOpenGLLayer` (`LibmpvOpenGLLayerView`, OpenGL 3.2 Core Profile via `MPV_RENDER_API_TYPE_OPENGL`) strictly behind the `VideoRenderHost` protocol**, per updated `docs/decisions/ADR-001-playback-engine.md` (`Accepted — Gate 1A`).

### Why Selected
Upstream source audit of `mpv v0.41.0` (`41f6a645...`), `v0.42.0` (`b0841e8c...`), and `master`, plus our isolated `CocoaCBSpike` (`-Dmacos-cocoa-cb=enabled` LGPL build inside a host SwiftUI `NSWindow`), proved that:
1. Upstream `cocoa-cb` is **also OpenGL** (`video/out/mac/gl_layer.swift` `GLLayer : CAOpenGLLayer` calling `MPV_RENDER_API_TYPE_OPENGL`).
2. `--cocoa-cb-renderer=gpu-next` does not exist in `v0.41.0` or `v0.42.0` (unreleased `master` only, where it still uses `CAOpenGLLayer` + `MPV_RENDER_API_TYPE_OPENGL`).
3. `AppHub.initCocoaCb()` rejects external host apps (`if !isApplication { return }` checks `NSApp is mpv.Application`) and `--wid` is unread across `cocoa_cb_common.swift` and `video/out/mac/*`. In our SwiftUI spike, `cocoa-cb` failed with `[vo/libmpv] No render context set.` (`hwdec=nil`, `currentVO=nil`).

### Observed Side-by-Side Comparison (`CocoaCBSpike` + Release Measurements)

| Criterion | Retained `CAOpenGLLayer` (`LibmpvOpenGLLayerView`) | Upstream `cocoa-cb` (`v0.41.0` / `v0.42.0`) |
|---|---|---|
| **Native integration** | **PASS:** Direct `VideoRenderHost` (`NSView` hosting `LibmpvCAOpenGLLayer`) inside `NSViewRepresentable` | **FAIL:** Requires `NSApp is mpv.Application`; ignores `--wid`; standalone `Window` only |
| **Rendering backend** | OpenGL 3.2 Core Profile (`MPV_RENDER_API_TYPE_OPENGL`) | Also `CAOpenGLLayer` + `MPV_RENDER_API_TYPE_OPENGL` |
| **Hardware decoding** | **PASS:** `hwdec=videotoolbox` (`videotoolbox-gl`, `dropped=0`) | Failed VO initialization (`hwdec=nil`, `currentVO=nil`) |
| **SwiftUI compatibility** | **PASS:** Persistent `NSView` owned by session; safe across drawer/sheet transitions | **FAIL:** `isApplication == false`, `hostSubviews=0` |
| **Liquid Glass overlays** | **PASS:** Verified in Light/Dark/Compact captures using macOS 26 `.glassEffect` | **FAIL:** No rendered host `NSView` canvas |
| **Resize & Retina** | **PASS:** `backingScaleFactor=2.0`, `viewDidChangeBackingProperties`, 5x resize `dropped=0` | **FAIL:** No layer attached to host `NSView` |
| **Fullscreen** | **PASS:** Host `NSWindow.toggleFullScreen` without dropping playback | Standalone mpv window only |
| **1080p playback** | **PASS:** Open `219.5 ms` (P1) / `340.6 ms` (P2), CPU `11.8–14.5%`, `dropped=0` | **FAIL:** `[vo/libmpv] No render context set.` |
| **4K60 playback** | **PASS:** Open `187.9 ms` (P1) / `196.1 ms` (P2), CPU `21.9–24.0%`, `dropped=0` | **FAIL:** `[vo/libmpv] No render context set.` |
| **CPU (Release M1)** | `11.8%` (1080p), `21.9%` (4K60), `13.0%` (87m lecture) | `3.0–4.1%` idle (no VO active) |
| **Memory (Release M1)** | `91.39–109.19 MB` active RSS; 10x cycle peak `116.30 MB` | `102.8–123.9 MB` (failed VO setup) |
| **Lifecycle stability** | **PASS:** Deterministic `mpv_render_context_free` → `mpv_terminate_destroy` | Relies on global `AppHub.shared` singleton + `mpv.Application` delegate |
| **Dependency footprint** | `libmpv.2.dylib` `3.5 MB`; `38 MB` signed `.app` bundle | Swells `libmpv.2.dylib` to `3.8 MB` (+standalone Chrome code) |
| **Licensing** | LGPL v2.1+ (`--disable-gpl --disable-nonfree`, TLS ON via `SecureTransport`) | LGPL v2.1+ (same GL Cocoa requirement) |
| **Maintenance risk** | Apple OpenGL deprecation (`RSK-11`), mitigated behind `VideoRenderHost` | Same OpenGL deprecation **plus** refuses host embedding **plus** unreleased flags |

### Remaining Rendering Risks & Migration Strategy
Tracked in `docs/RISK_REGISTER.md` (`RSK-11`): macOS deprecated OpenGL (`CAOpenGLLayer`) in macOS 10.14 (`GL_SILENCE_DEPRECATION` compiler warnings), and OpenGL lacks native Metal/EDR HDR swapchain presentation. Because zero files outside `Sources/Playback/EngineAdapters/Libmpv/` import OpenGL or `CLibmpv`, future migration requires only a new `VideoRenderHost` adapter once upstream `mpv` exposes a stable non-OpenGL Metal/`libplacebo` render context API (or a `CVPixelBuffer`/`AVSampleBufferDisplayLayer` output bridge).

---

## 2. Implemented Phase 2 Features & Artifacts

All Phase 2 player modules (`DesignSystem`, `PlayerUI`), `Domain` queue/speed/preferences extensions, `GRDB` `v2_phase2_preferences` SQLite persistence, and native macOS AppKit/SwiftUI integration (`MacVideoPlayerApp`) are summarized in [PHASE-02.md](file:///Users/tst/Desktop/Data/5th%20year/%D9%85%D8%B0%D8%A7%D9%83%D8%B1%D8%A9%20%D8%B9%20%D8%A7%D9%84%D8%B1%D8%A7%D9%8A%D9%82%20/MacVideoPlayer/docs/PHASE_REPORTS/PHASE-02.md).

### Verified Clean-Room Phase 2 Screenshots (Visually Inspected via `read_file`)
- [phase2_empty_dark.png](file:///Users/tst/Desktop/Data/5th%20year/%D9%85%D8%B0%D8%A7%D9%83%D8%B1%D8%A9%20%D8%B9%20%D8%A7%D9%84%D8%B1%D8%A7%D9%8A%D9%82%20/MacVideoPlayer/docs/PHASE_REPORTS/artifacts/phase-02/phase2_empty_dark.png) — Dark empty state, Recent Playback item (`00:29`), native toolbar Glass pills.
- [phase2_empty_light.png](file:///Users/tst/Desktop/Data/5th%20year/%D9%85%D8%B0%D8%A7%D9%83%D8%B1%D8%A9%20%D8%B9%20%D8%A7%D9%84%D8%B1%D8%A7%D9%8A%D9%82%20/MacVideoPlayer/docs/PHASE_REPORTS/artifacts/phase-02/phase2_empty_light.png) — Light empty state & unified macOS light toolbar contrast.
- [phase2_nephrology_dark_controls.png](file:///Users/tst/Desktop/Data/5th%20year/%D9%85%D8%B0%D8%A7%D9%83%D8%B1%D8%A9%20%D8%B9%20%D8%A7%D9%84%D8%B1%D8%A7%D9%8A%D9%82%20/MacVideoPlayer/docs/PHASE_REPORTS/artifacts/phase-02/phase2_nephrology_dark_controls.png) — Hardware-decoded `01_Nephrology_GN_Visual_Lecture.mp4` (`1.5x`, `hwdec=videotoolbox`) with Liquid Glass transport capsule, subtitle HUD chip, and Arabic+English `.srt` captions.
- [phase2_nephrology_light_bright.png](file:///Users/tst/Desktop/Data/5th%20year/%D9%85%D8%B0%D8%A7%D9%83%D8%B1%D8%A9%20%D8%B9%20%D8%A7%D9%84%D8%B1%D8%A7%D9%8A%D9%82%20/MacVideoPlayer/docs/PHASE_REPORTS/artifacts/phase-02/phase2_nephrology_light_bright.png) — Light appearance Liquid Glass bar over a bright high-key Endocrine slide (`02:00 / -1:24:59`).
- [phase2_compact_800x520.png](file:///Users/tst/Desktop/Data/5th%20year/%D9%85%D8%B0%D8%A7%D9%83%D8%B1%D8%A9%20%D8%B9%20%D8%A7%D9%84%D8%B1%D8%A7%D9%8A%D9%82%20/MacVideoPlayer/docs/PHASE_REPORTS/artifacts/phase-02/phase2_compact_800x520.png) — Compact `800x520` window verifying zero clipping across toolbar and transport bar.
- [phase2_queue_drawer.png](file:///Users/tst/Desktop/Data/5th%20year/%D9%85%D8%B0%D8%A7%D9%83%D8%B1%D8%A9%20%D8%B9%20%D8%A7%D9%84%D8%B1%D8%A7%D9%8A%D9%82%20/MacVideoPlayer/docs/PHASE_REPORTS/artifacts/phase-02/phase2_queue_drawer.png) — Right-side Up Next Queue drawer open alongside live hardware-decoded video canvas (`hwdec=videotoolbox`).

---

## 3. Full Test Results (`swift test`, Clean-Room, & Accessibility)

### Automated Suites (`13 / 13` PASSED after final source edit, `0` failures)
Executed via `swift test --package-path "$ROOT/MacVideoPlayer" --scratch-path /tmp/MacVideoPlayerBuild`:

- **`LibmpvIntegrationTests` (`4 / 4` PASSED in `11.392s`)**:
  - `testDynamicLibmpvTLSVerifyAndFullCorpus` (`1.866s`): `tls-verify=yes`, H.264, HEVC 8-bit/10-bit, AV1, VP9, MPEG-2 TS, MKV, MP4, WebM, 4K60, `AVFoundation` auxiliary check, corrupt MP4 typed `.error` recovery.
  - `testMultitrackSubtitlesArabicBidiAndDualSubtitles` (`4.456s`): 2 audio + 2 sub track selection, dual subtitles, resize/Retina scale, external SRT/VTT/ASS, 15x rapid seek on 87m lecture.
  - `testPhase2SpeedPitchFrameSteppingSubVisibilityAndABLoop` (`2.350s`): `1.5x`/`2.0x` rate, pitch toggle, forward/backward frame stepping while preserving paused state, subtitle visibility toggle, A-B loop state reset/set/clear.
  - `testRepeatedOpenCloseLifecycleMemoryStability` (`2.720s`): 10x full open/decode/seek/shutdown (`RSS 203.19 MB → 194.98 MB`, delta `-8.20 MB`).
- **`DomainAndPersistenceTests` (`7 / 7` PASSED in `0.018s`)**:
  - `testGRDBMigrationsAndUpsertTransactions` (`0.016s`), `testM3UPlaylistParserAndResumePolicy` (`0.000s`), `testPlaybackErrorDescriptions` (`0.000s`), `testPlaybackQueueRepeatAndShuffleStateMachine` (`0.000s`), `testPlaybackSpeedPresetClampingAndFormatting` (`0.000s`), `testPreferencesPersistenceRoundTrip` (`0.001s`), `testTimecodeFormatting` (`0.000s`).
- **`AppPresentationTests` (`2 / 2` PASSED in `4.690s`)**:
  - `testFullPlayerLifecycleControlsQueueLayoutAndScreenshots` (`4.040s`): hosts `PlayerWindowView` in `NSWindow`, opens corpus clips, verifies queue add/select/next/prev, speed/pitch, frame step, A-B loop, mute/volume, layout toggles, GL PNG screenshot (`> 1 KB`), `WindowSnapshotCapture` UI PNG, resize (`900x540` ↔ `1280x800`), close & reopen second window cleanly.
  - `testWindowLayoutModesPreferencesResetAndSheets` (`0.650s`): hosts `SettingsView`, `ShortcutsReferenceSheet`, `DiagnosticsSheetView`, tests queue Escape dismissal and preferences persistence/reset.

### Accessibility Verification & Preserved Known Limitations
- **Accessibility Semantics Audit:** Verified across `DesignSystem` & `PlayerUI` via static grep: `accessibilityReduceTransparency`, `colorSchemeContrast` (`.increased` high-contrast bordered surfaces), `accessibilityReduceMotion`, `accessibilityIdentifier` across all toolbar/transport/queue controls, and explicit `accessibilityLabel`/`accessibilityValue` on Timeline Scrubber, Volume Slider, Play/Pause, Next/Prev, Mute, Speed, Track menus, and Fullscreen buttons.
- **Preserved Arabic Subtitle Limitations (Unchanged, Assigned to Phase 4):**
  - Raw `.ass` files with `Encoding: 1` default to VSFilter LTR paragraph direction in `libass`.
  - SRT numeric cue `< 30 mg/g` triggers Unicode UAX #9 BiDi mirroring of `<`.

### Tests Not Performable in Headless CLI Environment
1. **Physical External Monitor Drag / Display Change:** Only programmatic `didChangeScreenNotification` / `viewDidChangeBackingProperties` scale updates (`2.0x`) were tested; no physical external monitor was attached.
2. **Physical CoreAudio Listening:** Headless session prints `[ao/coreaudio] unable to set the input channel layout (-50) -> no sound`; playback timing continues cleanly without sound hardware.
3. **Interactive VoiceOver & Manual Trackpad/Fullscreen Space Walk:** Semantics and handlers (`onContinuousHover`, `onTapGesture`, `toggleFullScreen`, macOS menus/shortcuts) are verified via code/tests; interactive macOS Space animation and live VoiceOver rotor cursor navigation were not driven interactively in headless CLI.

---

## 4. Release Performance Comparison (Apple M1 / 8 GB RAM)

Hardware: `MacBookAir10,1` (`Apple M1`, `8,589,934,592` bytes / `8 GB` RAM), `macOS 27.2.1 (26B131)`, Swift `6.4.2`, Release build (`-c release --arch arm64` `Phase1Bench` executed **after final code edit**):

| Metric | Phase 1 Baseline (`eeb4f44`) | Phase 2 Current (Final Code) | Delta / Notes |
|---|---|---|---|
| **Cold engine + window startup** | `225.02 ms` (`84.95 MB`) | `468.00 ms` (`83.70 MB`) | Includes full SwiftUI `PlayerViewModel` + GRDB v2 + Liquid Glass tree |
| **1080p H.264 (`sample_h264_aac.mp4`)** | open `219.5 ms`, CPU `14.5%`, RSS `129.08 MB`, `dropped=0` | open `340.6 ms`, CPU `11.8%`, RSS `98.97 MB`, `hwdec=videotoolbox`, `dropped=0` | Lower CPU (`-2.7%`) and lower RSS (`-30.1 MB`) |
| **4K60 H.264 (`sample_4k_60fps.mp4`)** | open `187.9 ms`, CPU `24.0%`, RSS `163.36 MB`, `dropped=0` | open `196.1 ms`, CPU `21.9%`, RSS `109.19 MB`, `hwdec=videotoolbox`, `dropped=0` | Lower CPU and `-54.2 MB` RSS |
| **87m Lecture 1080p (`01_Nephrology_GN`)** | open `170.5 ms`, CPU `15.1%`, RSS `178.53 MB`, `dropped=0` | open `160.8 ms`, CPU `13.0%`, RSS `91.39 MB`, `hwdec=videotoolbox`, `dropped=0` | Faster open and `-87.1 MB` RSS |
| **Timeline Seek 14x (87m lecture)** | Not measured separately | total `470.1 ms` (**`33.6 ms / seek`**), RSS `98.50 MB` | Responsive scrubbing |
| **Window Resize 5x (`800..1600`)** | Not measured separately | wall `548.7 ms`, CPU `19.0%`, RSS `98.50 MB`, **`dropped=0`** | Zero dropped frames during resize |
| **10x Open/Close Cycle RSS** | `178.69 → 185.44 MB` (peak `185.66`, `+6.75 MB`) | `98.55 → 111.45 MB` (peak `116.30`, `+12.91 MB`) | Peak stays `69 MB` below Phase 1; XCTest 10x cycle `-8.20 MB` |

---

## 5. Code Quality, Security & Packaging

- **Swift 6 Concurrency & Boundaries:** Strict Swift 6 compilation with zero concurrency errors (`sessionStartupTask` coalescing prevents duplicate startup sessions; `@MainActor` UI/ViewModel; background worker queue in `LibmpvPlaybackSession`). `PlayerUI` and `DesignSystem` never import `CLibmpv` or `OpenGL`.
- **Dependencies:** `GRDB.swift` pinned at `7.12.1` (`Package.resolved`); dynamic LGPL `libmpv v0.41.0` + FFmpeg `n9.1` unchanged (15 `.dylib`s, zero `MPVKit`, zero GPL).
- **Bundle Linkage & Signing:** `otool -L` reports only `@rpath/libmpv.2.dylib` + Apple system frameworks; `LC_RPATH` contains only `@loader_path` and `@executable_path/../Frameworks`; `THIRD_PARTY_NOTICES.md` matches byte-for-byte inside bundle; `codesign --verify --deep --strict` passes (`Apple Development`; `Developer ID Application` + notarization + App Sandbox remain Phase 12).

---

## 6. Gate 2 Acceptance Matrix

| Requirement Area | Status | Notes & Evidence |
|---|---|---|
| Gate 1A `cocoa-cb` source audit & isolated spike | **PASS** | Inspected `v0.41.0`/`v0.42.0`/`master`; empirical `CocoaCBSpike` confirmed OpenGL backend & host embed failure |
| Gate 1A decision, `ADR-001` & architecture docs | **PASS** | Retained `CAOpenGLLayer` behind `VideoRenderHost`; updated 6 canonical docs |
| Liquid Glass UI & selective translucency (`REQ-CUS-001` Phase 2 scope) | **PASS** | Light & Dark `.mvpGlassSurface` verified visually in 6 clean-room PNGs (`0` clipping at `800x520`) |
| Core transport, Play/Pause/Stop/Previous/Next, Volume/Mute | **PASS** | Wired end-to-end to `PlaybackSession` (`AppPresentationTests` + UI PNGs) |
| Refined timeline (`hover` preview, click/drag scrub, elapsed/remaining) | **PASS** | `TimelineScrubberView` (`470.1 ms` for 14 seeks = `33.6 ms/seek`) |
| Playback speed presets, custom step & pitch preservation (`REQ-PLY-009`) | **PASS** | Verified in `LibmpvIntegrationTests`, `DomainAndPersistenceTests`, clean-room `1.5x` PNG |
| Frame stepping forward & backward (`REQ-PLY-007`) | **PASS** | Verified in `LibmpvIntegrationTests` & `AppPresentationTests` |
| Audio/Subtitle track menus & external sub load (`REQ-SUB-001`, `002`) | **PASS** | Track pickers + external `.srt`/`.vtt`/`.ass` verified in tests & live UI |
| Queue drawer, M3U/M3U8 parser, Repeat/Shuffle, A-B Loop (`REQ-PLY-008`, `012`) | **PASS** | Verified in `DomainAndPersistenceTests`, `LibmpvIntegrationTests`, `AppPresentationTests`, `phase2_queue_drawer.png` |
| Screenshot capture (`REQ-PLY-013`) | **PASS** | `captureUserScreenshot` GL FBO PNG verified in `AppPresentationTests` |
| Resizable window, min size, Light/Dark, Standard/Theater/Minimal | **PASS** | Verified in `AppPresentationTests` + `800x520` / Light / Dark captures |
| Interactive macOS Fullscreen Space animation (`REQ-WIN-001`) | **PARTIAL** | Menu/button/`F`/double-click wired cleanly to `toggleFullScreen(nil)`; live macOS Space animation not driven in headless shell |
| Physical multi-display monitor transfer | **NOT TESTED** | `didChangeScreenNotification` & Retina `2.0x` backing scale tested programmatically; no external hardware display attached |
| Phase 2 Settings & `GRDB` `v2_phase2_preferences` persistence | **PASS** | Verified in `DomainAndPersistenceTests` + `AppPresentationTests` |
| Accessibility semantics & Reduce Transparency/Contrast/Motion | **PARTIAL** | Environment modifiers & labels/identifiers audited cleanly; live VoiceOver cursor traversal not run interactively |
| Release M1 (`8 GB`) benchmarks & 10x lifecycle stability | **PASS** | Zero dropped frames across 1080p, 4K60, 87m lecture, and 5x window resize |
| Standalone packaged `.app` independent launch | **PASS** | `/tmp/CleanRoomPhase2/MacVideoPlayer.app` ran all 6 scenarios (`hwdec=videotoolbox`, `tls=true`, `err=none`) |
| Zero AI guarantee (`REQ-GOV-001`) | **PASS** | Static grep across `Sources/` and `Tests/` returned `0` hits |

---

## 7. Repository State & Gate Recommendation

All implementation, tests, documentation, and Phase 2 visual artifacts are committed inside `MacVideoPlayer/` on `main` (leaving the parent `Paradox IM Quiz` workspace and lecture directories untouched), and `Dist/MacVideoPlayer.app` builds, signs, and launches cleanly outside the workspace.

**Gate 2 Recommendation:** **PASS (Technical Readiness Achieved — Awaiting Explicit Product-Owner Approval).**  
Per Phase Gate discipline, Phase 2 stops here at Gate 2. Please review the evidence and screenshots above and grant explicit approval to proceed to **Phase 3 (Audio & Subtitle Track Foundations)**.
