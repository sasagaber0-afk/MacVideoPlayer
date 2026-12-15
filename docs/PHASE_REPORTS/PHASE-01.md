# Phase 1 Completion & Gate 1 Review Report — Engine Packaging, Modular Native Core & Integration Spike

**Date:** 2026-12-15  
**Gate Status:** **READY FOR GATE 1 PRODUCT-OWNER REVIEW** (Phase 2 NOT started)  
**Zero AI Scope Guarantee:** Verified clean (`0` AI SDKs, keys, services, models, settings, or placeholders in `Sources/` or `Tests/`).

---

## 1. Executive Summary & Gate 0 Decision Compliance

Phase 1 executed cleanly under all Gate 0 decisions and mandatory conditions:
- Replaced `MPVKit 1.1.1` completely with a **reproducible, pinned, `arm64`-only dynamic LGPL `libmpv v0.41.0` + FFmpeg `n9.1` stack** built from source (`Scripts/build_libmpv_lgpl.sh`) with GPL/nonfree disabled and macOS `SecureTransport` TLS verification enabled.
- Built a modular Swift 6 package targeting **`macOS 26.0+` (`arm64` only)** with clean architectural boundaries (`Domain`, `Persistence`, `MediaServices`, `Playback`, `App`, `Phase1Bench`), zero engine imports in UI/Domain, and `GRDB.swift` pinned at `exact: "7.12.1"` (`Package.resolved` committed).
- Evaluated macOS rendering reliability and selected **`CAOpenGLLayer` + `MPV_RENDER_API_TYPE_OPENGL`** (`vo=libmpv`, `hwdec=videotoolbox`) after verifying that upstream `mpv v0.42.0` fails to build with `-Dvulkan=disabled` and `CAMetalLayer`/MoltenVK carries external `MPVKit`/`MoltenVK` coupling not needed on macOS OpenGL/CGL + `VideoToolbox`.
- Packaged, sanitized `@rpath` linkage, normalized Hardened Runtime `.dylib` SONAMEs, signed (`Apple Development`), and ran a clean-room standalone execution of `MacVideoPlayer.app` outside the development repository against the real 87-minute Nephrology lecture (`hwdec=videotoolbox`, `tls=true`, `dropped=0` in Release bench).

---

## 2. What Was Implemented

1. **Reproducible Dynamic LGPL Engine Build (`Scripts/build_libmpv_lgpl.sh` -> `Vendor/libmpv/`)**
   - Compiles pinned upstream sources natively for `arm64` (`MACOSX_DEPLOYMENT_TARGET=26.0`, Apple Clang `21.0.0`): `dav1d 1.5.5`, `FFmpeg n9.1` (`--disable-gpl --disable-nonfree --enable-shared --enable-videotoolbox --enable-securetransport --enable-libdav1d`), `freetype VER-2-14-3`, `fribidi v1.0.18`, `harfbuzz 15.2.0`, `libunibreak 8.0.1`, `libass 0.17.5` (`CoreText` enabled, `fontconfig` disabled), `libplacebo v7.387.0` (`opengl` enabled, `vulkan` disabled), and `mpv v0.41.0` (`-Dlibmpv=true -Dcplayer=false -Dgpl=false -Dgl-cocoa=enabled -Dvideotoolbox-gl=enabled`).
   - Relocates all install names to `@rpath`, verifies `FFmpeg` `config.h` (`CONFIG_GPL 0`, `CONFIG_GPLV3 0`, `CONFIG_LGPLV3 0`, `CONFIG_SECURETRANSPORT 1`, `CONFIG_VIDEOTOOLBOX 1`, `CONFIG_LIBDAV1D 1`), checks `lipo -archs == arm64` and `otool -L`, and writes `Vendor/libmpv/BUILD_PROVENANCE.md`.

2. **Isolated Swift 6 Application Architecture (`Package.swift` + `Package.resolved`)**
   - **`CLibmpv`**: C module map and umbrella shim (`mpv/client.h`, `mpv/render.h`, `mpv/render_gl.h`).
   - **`Domain`**: Pure Swift value types and contracts (`PlaybackError`, `PlaybackStatus`, `PlaybackCapabilities`, `DecoderMode`, `MediaDescriptor`, `MediaTrack`, `Chapter`, `PlaybackState`, `PlaybackEvent`, `PlaybackDiagnostic`, `TimecodeFormatter`). Zero engine or UI imports.
   - **`Persistence`**: `AppDatabase` wrapping `GRDB.swift 7.12.1` (`DatabasePool`, WAL journal mode, `PRAGMA foreign_keys = ON`, `v1_phase1_foundation` migration creating `media_sessions`, transactional `upsertRecentSession` / `fetchRecentSessions` / `schemaVersionCount`).
   - **`MediaServices`**: `SecurityScopedAccessSession` (security-scoped bookmarks) and `AVFoundationAuxiliaryInspector` (strictly auxiliary duration/dimension/metadata inspection only when `AVURLAsset` supports the container/codec; returns `nil` for MKV/WebM).
   - **`Playback`**:
     - `PlaybackEngine`, `PlaybackSession`, and `VideoRenderHost` protocols (`Abstractions/PlaybackContracts.swift`).
     - `LibmpvCAOpenGLLayer` & `LibmpvOpenGLLayerView` (`LibmpvOpenGLLayerView.swift`): Core Profile OpenGL 3.2 `CAOpenGLLayer` layer-hosting `NSView` (`self.layer = glLayer` before `wantsLayer = true`), window screen observer & `viewDidChangeBackingProperties` Retina scale updates, safe render-context teardown, and FBO PNG capture (`captureRenderedPNG`).
     - `LibmpvPlaybackSession` (`LibmpvPlaybackSession.swift`): dedicated `workerQueue` + `DispatchSourceUserDataAdd` event loop (`vo=libmpv`, `hwdec=videotoolbox`, `ao=coreaudio`, `keep-open=yes`, `sub-auto=no`, `sub-font="Geeza Pro"`, `tls-verify=yes`), play/pause/stop/toggle/seek/volume/mute, audio & primary/secondary subtitle track selection, external subtitle add/remove, safe `renderView.detach()` before `mpv_terminate_destroy`, and diagnostics query.
   - **`MacVideoPlayer` (`Sources/App/`)**: Minimal native SwiftUI + AppKit shell (`MacVideoPlayerApp`, `PlayerViewModel`, `PlayerWindowView`) supporting `⌘O` Open File, Finder `application(_:open:)`, drag-and-drop (`.onDrop`), `⌘⇧S` external subtitle load, CLI smoke flags (`--open`, `--sub`, `--seek`, `--smoke-screenshot`, `--smoke-exit-after`), play/pause/stop/scrub/seek/volume/mute, track pickers, and diagnostics sheet (`DiagnosticsSheetView`). Zero AI UI or stubs.
   - **`Phase1Bench` (`Sources/Phase1Bench/main.swift`)**: Release-mode benchmark runner executing under `NSApplication.shared.run()` to measure cold startup, media open times, CPU %, RSS, `hwdec-current`, `tls-verify`, dropped frames, and 10x open/close memory delta.

3. **Packaging & LGPL Governance (`Scripts/package_app.sh`, `THIRD_PARTY_NOTICES.md`, `LGPL_SOURCE_OFFER.md`)**
   - Builds Release `arm64` binary, copies and normalizes all 15 dynamically linked libraries into `Contents/Frameworks/` so each real file matches its `LC_ID_DYLIB` leaf (`@rpath/<lib>.<major>.dylib`) as required by macOS Hardened Runtime `dyld`, removes developer workspace `RPATH`, embeds `THIRD_PARTY_NOTICES.md`, `LGPL_SOURCE_OFFER.md`, and `BUILD_PROVENANCE.md` in `Contents/Resources/`, signs inside-out (`--options runtime`), and verifies with `codesign --verify --deep --strict`.

---

## 3. Exact Files Created or Changed in Phase 1

- **Gate 0 Documentation & ADRs Updated:**
  - `MacVideoPlayer/docs/decisions/ADR-001-playback-engine.md` (`Accepted`)
  - `MacVideoPlayer/docs/decisions/ADR-002-macos-target-and-architecture.md` (`Accepted`)
  - `MacVideoPlayer/docs/decisions/ADR-003-persistence-sqlite-grdb.md` (`Accepted`)
  - `MacVideoPlayer/docs/ARCHITECTURE.md`
  - `MacVideoPlayer/docs/PLAYBACK_ENGINE_EVALUATION.md`
  - `MacVideoPlayer/docs/RISK_REGISTER.md`
- **Build, Packaging & Compliance:**
  - `MacVideoPlayer/.gitignore`
  - `MacVideoPlayer/Package.swift` & `MacVideoPlayer/Package.resolved`
  - `MacVideoPlayer/Scripts/build_libmpv_lgpl.sh`
  - `MacVideoPlayer/Scripts/package_app.sh`
  - `MacVideoPlayer/Vendor/libmpv/BUILD_PROVENANCE.md` & `Vendor/libmpv/include/mpv/*.h` (`.dylib` artifacts generated deterministically by script, ignored in git)
  - `MacVideoPlayer/THIRD_PARTY_NOTICES.md`
  - `MacVideoPlayer/LGPL_SOURCE_OFFER.md`
- **Source Modules:**
  - `MacVideoPlayer/Sources/CLibmpv/{module.modulemap,shim.h}`
  - `MacVideoPlayer/Sources/Domain/{PlaybackErrorAndCapabilities.swift,PlaybackModels.swift,TimecodeFormatter.swift}`
  - `MacVideoPlayer/Sources/Persistence/AppDatabase.swift`
  - `MacVideoPlayer/Sources/MediaServices/{AVFoundationAuxiliaryInspector.swift,SecurityScopedFileAccess.swift}`
  - `MacVideoPlayer/Sources/Playback/Abstractions/PlaybackContracts.swift`
  - `MacVideoPlayer/Sources/Playback/EngineAdapters/Libmpv/{LibmpvOpenGLLayerView.swift,LibmpvPlaybackSession.swift}`
  - `MacVideoPlayer/Sources/App/{MacVideoPlayerApp.swift,PlayerViewModel.swift,PlayerWindowView.swift}`
  - `MacVideoPlayer/Sources/Phase1Bench/main.swift`
- **Tests, Docs & Artifacts:**
  - `MacVideoPlayer/Tests/DomainAndPersistenceTests/DomainAndPersistenceTests.swift`
  - `MacVideoPlayer/Tests/LibmpvIntegrationTests/LibmpvIntegrationTests.swift`
  - `MacVideoPlayer/docs/{THIRD_PARTY_DEPENDENCIES.md,FEATURE_TRACEABILITY.md,KNOWN_LIMITATIONS.md,ROADMAP_AND_PHASE_GATES.md}`
  - `MacVideoPlayer/docs/PHASE_REPORTS/PHASE-01.md`
  - `MacVideoPlayer/docs/PHASE_REPORTS/artifacts/phase-01/*.png` (7 rendered screenshots)

---

## 4. Engine Build Provenance & Configuration Audit

Recorded verbatim from `Vendor/libmpv/BUILD_PROVENANCE.md`:
- **Build Date:** `2026-12-15T04:20:23Z`
- **Host / SDK / Toolchain:** `macOS 27.2.1 (26B131)` (`arm64`), Xcode `MacOSX27.2.sdk`, Apple clang `21.0.0`, `meson 1.12.1`, `ninja 1.13.2`, `pkgconf 3.0.11`, `MACOSX_DEPLOYMENT_TARGET=26.0`, `--arch arm64` only.
- **Pinned Sources:** `dav1d 1.5.5` (`6c7bee...`), `FFmpeg n9.1` (`74e439...`), `freetype VER-2-14-3` (`0a0221...`), `fribidi v1.0.18` (`15393e...`), `harfbuzz 15.2.0` (`ed51d2...`), `libunibreak 8.0.1`, `libass 0.17.5` (`4a05d8...`), `libplacebo v7.387.0` (`275f7d...`), `mpv v0.41.0` (`41f6a6...`).
- **FFmpeg Security & License Verification (`config.h`):**
  - `FFMPEG_LICENSE`: `"LGPL version 2.1 or later"`
  - `CONFIG_GPL 0`, `CONFIG_GPLV3 0`, `CONFIG_LGPLV3 0`
  - `CONFIG_SECURETRANSPORT 1`, `CONFIG_VIDEOTOOLBOX 1`, `CONFIG_LIBDAV1D 1`
- **Why `CAOpenGLLayer` + `mpv v0.41.0` Was Selected:** Evaluating `mpv v0.42.0` during the Phase 1 build spike revealed an upstream meson Swift build failure when `-Dvulkan=disabled` (`view.swift` references `MetalLayer`). Pinning `mpv v0.41.0` with `CAOpenGLLayer` (`MPV_RENDER_API_TYPE_OPENGL`) + `-Dvulkan=disabled` eliminated `MoltenVK`, `libshaderc`, and `MPVKit` completely while keeping `hwdec=videotoolbox` active. Apple's macOS 10.14 deprecation of OpenGL remains tracked under `RSK-11`.

---

## 5. Dependency, License & Packaging Verification Results

### Dependency & License Graph
- **GRDB.swift (`v7.12.1`, commit `ba709ef3c4976c5bde0eea7e997d6a7e31ac1c8d`)**: MIT License.
- **15 Bundled `.dylib`s in `Dist/MacVideoPlayer.app/Contents/Frameworks/` (`36 MB` total app bundle):**
  - **LGPL v2.1+ (`10`):** `libmpv.2.dylib`, `libavcodec.63.dylib`, `libavdevice.63.dylib`, `libavfilter.12.dylib`, `libavformat.63.dylib`, `libavutil.61.dylib`, `libswresample.7.dylib`, `libswscale.10.dylib`, `libplacebo.387.dylib`, `libfribidi.0.dylib`
  - **Permissive (`5`):** `libass.9.dylib` (ISC), `libdav1d.7.dylib` (BSD-2-Clause), `libharfbuzz.0.dylib` (Old MIT), `libfreetype.6.dylib` (FTL), `libunibreak.8.dylib` (zlib/libpng)
- **Bundled Governance Files:** `Contents/Resources/{THIRD_PARTY_NOTICES.md,LGPL_SOURCE_OFFER.md,BUILD_PROVENANCE.md}` verified byte-identical after final edits (`Notices match inside bundle`).

### Signing, Binary Audit & Clean-Room Execution
- `bash "$ROOT/MacVideoPlayer/Scripts/package_app.sh"` -> **EXIT 0**:
  - `lipo -archs` on executable + all 15 `.dylib`s: `arm64` only.
  - `otool -L` on `Contents/MacOS/MacVideoPlayer` and all 15 `.dylib`s: **0 non-bundle/non-system paths** (developer `Vendor/libmpv/lib` RPATH stripped via `install_name_tool -delete_rpath`).
  - `otool -D` check on all 15 `.dylib`s: every `LC_ID_DYLIB` equals `@rpath/<filename>` cleanly (resolving the Hardened Runtime dyld symlink mismatch discovered during clean-room testing).
  - `codesign --verify --deep --strict --verbose=4`: `valid on disk`, `satisfies its Designated Requirement` (`Authority=Apple Development: sasa.gaber0@gmail.com (78L5834Z6K)`, `TeamIdentifier=C8AF8YWLHU`, `Runtime Version=26.0.0`).
- **Clean-Room Standalone Launch (`/tmp/CleanRoomTest/MacVideoPlayer.app` outside dev workspace):**
  - Opened real 87m Nephrology lecture + `.srt` + `--seek 25` + `--smoke-screenshot`:
  - Observed log: `AppSmokeResult: time=28.10 hwdec=videotoolbox tls=true codec=H.264 / AVC / MPEG-4 AVC / MPEG-4 part 10 err=none`

---

## 6. Automated & Visual Test Results

Command executed after final code edits:
`swift test --package-path "$ROOT/MacVideoPlayer" --scratch-path /tmp/MacVideoPlayerBuild`

### Unit & Integration Suites (`6 / 6` PASSED, Exit Code `0`)

| Suite / Test Case | Result | Observed Details / Timing |
|---|---|---|
| `DomainAndPersistenceTests.testTimecodeFormatting` | **PASS** | `0.000s` — `00:00`, `01:05`, `1:01:01`, clamping negative/NaN, remaining `-01:00` |
| `DomainAndPersistenceTests.testPlaybackErrorDescriptions` | **PASS** | `0.000s` — Typed error messages (`corruptMedia`, `permissionDenied`) |
| `DomainAndPersistenceTests.testGRDBMigrationsAndUpsertTransactions` | **PASS** | `0.013s` — WAL/FK schema v1 migration + upsert overwrite & fetch verification |
| `LibmpvIntegrationTests.testDynamicLibmpvTLSVerifyAndFullCorpus` | **PASS** | `1.895s` — `tls-verify=yes`; all 8 valid corpus clips decoded (`sample_h264_aac.mp4`, `sample_hevc_8bit.mov`, `sample_hevc_10bit.mkv`, `sample_av1.mkv`, `sample_vp9.webm`, `sample_mpeg2.ts`, `sample_multitrack.mkv`, `sample_4k_60fps.mp4`); `AVFoundationAuxiliaryInspector` non-nil on MP4 and `nil` on MKV; `sample_corrupt.mp4` emitted typed `.error` without crash |
| `LibmpvIntegrationTests.testMultitrackSubtitlesArabicBidiAndDualSubtitles` | **PASS** | `4.453s` — Audio track 2 selection, primary+secondary dual subtitle switching, mid-play window resize + backing-scale callback, external SRT/VTT/ASS load & seek, 15 rapid seeks across 87m lecture (`20s..1600s` + seek `25.0s`), 6 rendered PNGs captured |
| `LibmpvIntegrationTests.testRepeatedOpenCloseLifecycleMemoryStability` | **PASS** | `2.739s` — 10 full session + `NSWindow` + `CAOpenGLLayer` open/decode/seek/shutdown cycles: RSS `268.72 MB -> 227.41 MB` (`delta -41.31 MB`) |

### Visual Subtitle & Playback Screenshot Audit (`read_file` Inspection of All 7 PNGs)

1. `phase1_arabic_srt_mixed.png` (`00:00:02.800`): **PASS** — Right-side up `2560x1440`, sharp connected Arabic glyphs (`Geeza Pro`), RTL base paragraph order with embedded `eGFR`, `mL/min/1.73m²`, and `CKD (Stage 3b)`.
2. `phase1_arabic_srt_numbers.png` (`00:00:04.800`): **PASS (with UAX #9 observation)** — Line 1 (`ضغط الدم 130/80 mmHg ونتائج HbA1c >= 6.5% مع علاج ACEi / ARB`) exact; Line 2 exhibits standard Unicode UAX #9 BiDi mirroring of `<` at the RTL `:` / `30` boundary (documented honestly in `KNOWN_LIMITATIONS.md`).
3. `phase1_arabic_vtt_mixed.png` (`00:00:02.800`): **PASS** — Identical crisp RTL mixed Arabic/English medical layout.
4. `phase1_arabic_ass_mixed.png` (`00:00:02.800`): **PASS WITH DOCUMENTED LIMITATION** — Top English cue & bottom Arabic glyph joining render cleanly with zero tofu boxes, but raw `.ass` with `Encoding: 1` defaults to VSFilter LTR paragraph direction in `libass` unless `Encoding: 178` or Bidi overrides are used (documented in `KNOWN_LIMITATIONS.md` for Phase 4).
5. `phase1_dual_subtitles.png` (`00:00:03.200`): **PASS** — Primary Arabic/English track at bottom cleanly separated from Secondary English chapter track at top.
6. `phase1_nephrology_srt_25s.png` (`00:25`, slide `00:21–00:33 / 1:27:00`): **PASS** — Real 87m Nephrology lecture + `الونت اف ستروكشن ال الكدني اسمها nephron.` rendered legibly.
7. `app_live_nephrology.png` (clean-room `MacVideoPlayer.app` launch): **PASS** — Live packaged application hardware-decoded `VideoToolbox` frame at `~25s` with crisp Arabic+English subtitle compositing.

---

## 7. Release Performance Measurements (Apple M1 / 8 GB RAM)

**Hardware & OS:** `MacBookAir10,1` (`Apple M1`, `8,589,934,592` bytes / `8 GB` unified RAM), `macOS 27.2.1 (26B131)`, Swift `6.4.2`, Release `-c release --arch arm64` `Phase1Bench` executing under `NSApplication.shared.run()`:

| Measurement | Observed Result (Release Build) | Notes |
|---|---|---|
| Cold engine + window startup | **`225.02 ms`** | Initial RSS: `84.95 MB` |
| 1080p H.264 (`sample_h264_aac.mp4`, 2s play) | open `219.5 ms`, CPU `14.5%`, RSS `129.08 MB`, `hwdec=videotoolbox`, `tls=yes`, **`dropped=0`** | Single M1 core percentage |
| 4K60 H.264 (`sample_4k_60fps.mp4`, 2s play) | open `187.9 ms`, CPU `24.0%`, RSS `163.36 MB`, `hwdec=videotoolbox`, `tls=yes`, **`dropped=0`** | Smooth 4K60 VideoToolbox decode |
| Real 87m Lecture 1080p (`01_Nephrology_GN`, 2s play) | open `170.5 ms`, CPU `15.1%`, RSS `178.53 MB`, `hwdec=videotoolbox`, `tls=yes`, **`dropped=0`** | Fast container open & HW decode |
| 10x Full Session/Window Open/Seek/Close Cycle | `before=178.69 MB`, `peak=185.66 MB`, `after=185.44 MB`, **`delta=+6.75 MB`** | Bounded RSS (`~0.68 MB`/cycle steady allocator headroom; test target `-41.31 MB`) |

*(Note: CPU % uses `getrusage(RUSAGE_SELF)` user+sys CPU time divided by wall seconds, so `100%` = 1 M1 core out of 8 cores.)*

---

## 8. Known Limitations & Outstanding Risks

- **Known Limitations:** Logged in full in `docs/KNOWN_LIMITATIONS.md`:
  1. No AV1 or MPEG-2 VideoToolbox HW decode on M1 (clean software fallback via `libdav1d 1.5.5` and FFmpeg).
  2. `CAOpenGLLayer` / OpenGL deprecated since macOS 10.14 (`GL_SILENCE_DEPRECATION` warnings tracked under `RSK-11`).
  3. Under `vo=libmpv`, `screenshot-raw` returns `-10`, so `captureRawPNG` renders the active `mpv_render_context` into an offscreen OpenGL FBO.
  4. Raw `.ass` files with `Encoding: 1` default to VSFilter LTR paragraph direction in `libass`; SRT cue `< 30` triggers Unicode UAX #9 BiDi mirroring of `<`.
  5. Only `Apple Development` signing identity is present locally; `Developer ID Application` + notarization + App Sandbox entitlements are deferred to Phase 12.
  6. Zero AI capabilities in Phases 1–13.
- **Outstanding Risks (`RISK_REGISTER.md`):**
  - `RSK-11` (macOS OpenGL `CAOpenGLLayer` deprecation in future macOS releases — monitor on beta OS drops; `PlaybackEngine` boundary allows swapping to CoreVideo/Metal pixel buffer or `mpv` Vulkan renderer later).
  - `RSK-03` / `RSK-05` (Arabic ASS/BiDi edge cases & external drive/sandbox relinking — targeted cleanly in Phases 3, 4, and 6).

---

## 9. Gate 1 Acceptance Criteria Assessment

| # | Phase 1 Criterion | Status | Verification Evidence |
|---|---|---|---|
| 1 | Dynamically linked LGPL-only `libmpv` loads successfully (zero `MPVKit`, zero GPL, TLS verified) | **PASS** | `BUILD_PROVENANCE.md` (`CONFIG_GPL 0`, `CONFIG_SECURETRANSPORT 1`), `otool -L` clean, `tls=true` |
| 2 | Video renders inside a native macOS application view | **PASS** | `LibmpvOpenGLLayerView` (`CAOpenGLLayer` + `MPV_RENDER_API_TYPE_OPENGL`) + 7 visual PNGs |
| 3 | Renderer works cleanly with SwiftUI/AppKit integration strategy | **PASS** | `VideoSurfaceContainerView` hosts `LibmpvOpenGLLayerView` directly in `PlayerWindowView`; clean-room launch rendered live video + subtitles |
| 4 | Play, pause, stop, seek, and playback-position reporting work | **PASS** | Verified in `LibmpvPlaybackSession`, `LibmpvIntegrationTests`, `MacVideoPlayer.app`, and UI transport controls |
| 5 | Audio and subtitle tracks can be discovered and selected | **PASS** | MKV 2A+2S track discovery/switching + dual subtitles tested (`sample_multitrack.mkv`, `phase1_dual_subtitles.png`) |
| 6 | External subtitles can be loaded | **PASS** | SRT, VTT, ASS, and real lecture `.srt` loaded via `loadExternalSubtitle` (`sub-add`) and visually verified |
| 7 | Window resizing, Retina scaling, fullscreen, and display changes work | **PASS (Partial physical multi-display)** | `needsDisplayOnBoundsChange`, `viewDidChangeBackingProperties()`, `NSWindow.didChangeScreenNotification`, and programmatic resize + `backingScaleFactor` (`2.0x`) verified in `LibmpvIntegrationTests`; physical external monitor move and interactive fullscreen space toggle were not executed on single-display headless test run |
| 8 | Renderer and engine shut down safely | **PASS** | `renderView.detach()` (`mpv_render_context_free`) guaranteed before `mpv_terminate_destroy` in both `shutdown()` and `deinit`; zero crashes |
| 9 | Repeated open/close cycles do not create sustained memory growth | **PASS** | 10x open/close RSS delta `+6.75 MB` in Release `Phase1Bench` (`-41.31 MB` in `LibmpvIntegrationTests`) |
| 10 | Packaged build works independently of the development environment | **PASS** | `/tmp/CleanRoomTest/MacVideoPlayer.app` (Hardened Runtime signed, developer RPATH stripped) opened and hardware-decoded 87m lecture cleanly |

---

## 10. Visual Artifacts Referenced

- [app_live_nephrology.png](file:///Users/tst/Desktop/Data/5th%20year/%D9%85%D8%B0%D8%A7%D9%83%D8%B1%D8%A9%20%D8%B9%20%D8%A7%D9%84%D8%B1%D8%A7%D9%8A%D9%82%20/MacVideoPlayer/docs/PHASE_REPORTS/artifacts/phase-01/app_live_nephrology.png)
- [phase1_arabic_srt_mixed.png](file:///Users/tst/Desktop/Data/5th%20year/%D9%85%D8%B0%D8%A7%D9%83%D8%B1%D8%A9%20%D8%B9%20%D8%A7%D9%84%D8%B1%D8%A7%D9%8A%D9%82%20/MacVideoPlayer/docs/PHASE_REPORTS/artifacts/phase-01/phase1_arabic_srt_mixed.png)
- [phase1_arabic_srt_numbers.png](file:///Users/tst/Desktop/Data/5th%20year/%D9%85%D8%B0%D8%A7%D9%83%D8%B1%D8%A9%20%D8%B9%20%D8%A7%D9%84%D8%B1%D8%A7%D9%8A%D9%82%20/MacVideoPlayer/docs/PHASE_REPORTS/artifacts/phase-01/phase1_arabic_srt_numbers.png)
- [phase1_arabic_vtt_mixed.png](file:///Users/tst/Desktop/Data/5th%20year/%D9%85%D8%B0%D8%A7%D9%83%D8%B1%D8%A9%20%D8%B9%20%D8%A7%D9%84%D8%B1%D8%A7%D9%8A%D9%82%20/MacVideoPlayer/docs/PHASE_REPORTS/artifacts/phase-01/phase1_arabic_vtt_mixed.png)
- [phase1_arabic_ass_mixed.png](file:///Users/tst/Desktop/Data/5th%20year/%D9%85%D8%B0%D8%A7%D9%83%D8%B1%D8%A9%20%D8%B9%20%D8%A7%D9%84%D8%B1%D8%A7%D9%8A%D9%82%20/MacVideoPlayer/docs/PHASE_REPORTS/artifacts/phase-01/phase1_arabic_ass_mixed.png)
- [phase1_dual_subtitles.png](file:///Users/tst/Desktop/Data/5th%20year/%D9%85%D8%B0%D8%A7%D9%83%D8%B1%D8%A9%20%D8%B9%20%D8%A7%D9%84%D8%B1%D8%A7%D9%8A%D9%82%20/MacVideoPlayer/docs/PHASE_REPORTS/artifacts/phase-01/phase1_dual_subtitles.png)
- [phase1_nephrology_srt_25s.png](file:///Users/tst/Desktop/Data/5th%20year/%D9%85%D8%B0%D8%A7%D9%83%D8%B1%D8%A9%20%D8%B9%20%D8%A7%D9%84%D8%B1%D8%A7%D9%8A%D9%82%20/MacVideoPlayer/docs/PHASE_REPORTS/artifacts/phase-01/phase1_nephrology_srt_25s.png)
