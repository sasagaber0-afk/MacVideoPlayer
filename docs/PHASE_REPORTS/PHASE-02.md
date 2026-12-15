# Phase 2 Implementation & Verification Report — Rendering Architecture Validation & Professional Player

**Date:** 2026-12-15  
**Scope:** Combined Execution of Gate 1A (Rendering Investigation) + Phase 2 (Professional Player)  
**Baseline Commit:** `eeb4f44` (Phase 1)  
**Zero AI Scope Guarantee:** Verified clean via static audit (`0` AI SDKs, keys, services, models, settings, or placeholders in `Sources/` or `Tests/`).

---

## 1. Gate 1A Rendering Architecture Investigation Summary

Before building Phase 2 UI, upstream `mpv` Cocoa embedding (`-Dmacos-cocoa-cb=enabled`) was inspected directly in pinned source (`v0.41.0` `41f6a645...`, `v0.42.0` `b0841e8c...`, and `master`) and exercised inside an isolated `SwiftUI` + `AppKit` test harness (`CocoaCBSpike`).

- **Empirical & Source Conclusions:**
  1. `cocoa-cb` is also OpenGL (`GLLayer : CAOpenGLLayer` + `MPV_RENDER_API_TYPE_OPENGL`), not native Metal (`MetalLayer` is wired only under `-Dvulkan=enabled` / MoltenVK for standalone mpv windows).
  2. `--cocoa-cb-renderer=gpu-next` is absent in `v0.41.0` and `v0.42.0`, existing only on unreleased `master` where both `gpu` and `gpu-next` still render via `MPV_RENDER_API_TYPE_OPENGL` onto `GLLayer : CAOpenGLLayer`.
  3. `AppHub.initCocoaCb()` explicitly checks `if !isApplication { return }` (`NSApp is mpv.Application`) and `WinID` (`--wid`) is ignored across `video/out/mac/*` and `cocoa_cb_common.swift`. Embedded SwiftUI/AppKit tests fail with `[vo/libmpv] No render context set.` (`currentVO=nil`, `hwdec=nil`).
  4. Enabling `macos-cocoa-cb` swells `libmpv.2.dylib` (`3.5 MB` → `3.8 MB`) with standalone Chrome code while adding maintenance exposure on an unmerged renderer flag.
- **Decision (`ADR-001` Accepted — Gate 1A):** Retained **`CAOpenGLLayer` (`LibmpvOpenGLLayerView` using OpenGL 3.2 Core Profile)** strictly behind `VideoRenderHost`. Full 15-row empirical comparison is preserved in `docs/PLAYBACK_ENGINE_EVALUATION.md` Section 5 and `GATE-2-RENDERING-AND-PLAYER-REVIEW.md`.

---

## 2. Architecture & Implemented Phase 2 Functionality

### Module Boundaries (Swift 6 Strict Concurrency, macOS 26.0+ arm64)

- **`Domain`** (Pure Swift value models; zero UI/engine imports):
  - `PlaybackModels.swift`: added `bufferedTime`, `isPitchPreserved`, `isSubtitlesVisible`, `abLoopA`, `abLoopB`.
  - `PlaybackErrorAndCapabilities.swift`: added `supportsFrameStepBackward`, `supportsPitchCorrection`, `supportsScreenshotCapture`.
  - `PlayerDomainModels.swift` (new): added `PlaybackSpeedPreset` (`0.25x...4.0x`, discrete presets `0.5x–3.0x`, `0.05x` step), `WindowLayoutMode` (`standard`, `theater`, `minimal`), `RepeatMode` (`off`, `all`, `one`), `AppAppearancePreference` (`system`, `dark`, `light`), `QueueItem`, `PlaybackQueueState` (next/prev, shuffle history, move/remove), `PlayerPreferences`, `ResumePositionPolicy` (`10s–95%` window), and safe local `M3UPlaylistParser`.
- **`Persistence`** (`GRDB.swift` pinned at `7.12.1`):
  - `AppDatabase.swift`: added `v2_phase2_preferences` SQLite migration (`player_preferences` table), `fetchRecentSession(urlString:)`, `loadPreferences()`, and `savePreferences(_:)`.
- **`DesignSystem`** (New module; macOS 26 Liquid Glass tokens & modifiers):
  - `DesignTokens.swift`: spacing, radii, typography (`.monospacedDigit()`), adaptive scrim/surface tokens, and reduced-motion springs.
  - `GlassSurfaceModifiers.swift`: `.mvpGlassSurface(...)` wrapping macOS 26 `.glassEffect(.regular.interactive(), in: ...)` while adapting automatically to `@Environment(\.accessibilityReduceTransparency)` and `@Environment(\.colorSchemeContrast) == .increased`.
  - `TransientHUDChip.swift`: centered non-interactive Liquid Glass feedback chip.
- **`Playback`** (`Libmpv` engine isolation):
  - `PlaybackContracts.swift`: extended `PlaybackSession` with `stepFrameForward()`, `stepFrameBackward()`, `setPlaybackRate(_:)`, `setPitchPreservation(_:)`, `setSubtitlesVisible(_:)`, `setABLoop(a:b:)`, and `currentState()`.
  - `LibmpvPlaybackSession.swift`: implemented speed (`speed`), pitch preservation (`audio-pitch-correction`), forward/backward frame stepping (`frame-step`/`frame-back-step`), subtitle visibility toggle (`sub-visibility`), A-B loop (`ab-loop-a`/`ab-loop-b`, cleared cleanly on media reload), `demuxer-cache-time` observation, and early `.loading`/`.media` publication before waiting for `isRenderContextReady` so SwiftUI reveals the OpenGL layer cleanly on first open.
- **`PlayerUI`** (New isolated presentation module; zero `CLibmpv`/OpenGL imports):
  - `PlayerViewModel.swift`: coalesced session startup (`sessionStartupTask`), queue/M3U8 orchestration, repeat/shuffle/auto-advance, resume policy, auto-hide controls, speed/pitch, frame stepping, A-B loop cycling, GL FBO user screenshots (`captureUserScreenshot`), preference persistence/reset, and lifecycle cleanup.
  - `PlayerWindowView.swift`: clean calm video canvas (`VideoSurfaceContainerView`), empty state with recent playback click-to-resume, error recovery banner, hover/click/double-click-fullscreen & canvas context menu, toolbar actions, Queue drawer sidebar, and Settings/Shortcuts/Diagnostics sheets.
  - `TimelineScrubberView.swift`: buffered progress bar, A-B loop markers, hover floating timecode badge, click & drag scrubbing without excessive SwiftUI state thrashing.
  - `FloatingTransportBarView.swift`: floating Liquid Glass capsule containing prev/next, `-5s`/`+5s` seek, Play/Pause, Volume slider & mute, tabular elapsed / click-to-toggle remaining-vs-duration timecodes, speed menu (`0.5x..2.5x`, custom step, pitch toggle), audio track menu, quick subtitle toggle & track/external-sub menu, `...` overflow (frame step, A-B loop, repeat/shuffle, screenshot, layout modes, shortcuts, diagnostics), and fullscreen toggle.
  - `QueueDrawerView.swift`, `SettingsView.swift`, `ShortcutsReferenceSheet.swift`, `DiagnosticsSheetView.swift`, `WindowSnapshotCapture.swift`.
- **`MacVideoPlayer` (`Sources/App/MacVideoPlayerApp.swift`)**:
  - Complete macOS CommandMenus (`File`, `Playback` incl. Space/Arrows/Shift+Arrows/`,`/`.`/`[`/`]`/`\`/`L`/`↑`/`↓`/`M`/`S`, `View` incl. `F`/`⌥⌘T`/`⌥⌘M`/`H`/`⌥⌘Q`, `Help` `⌘/`, and `Settings` `⌘,`).
  - Added `ensureMainWindow(size:)` deterministic AppKit window fallback so shell/CLI standalone launches reliably create a visible host `NSWindow` before media loading and initialize `CAOpenGLLayer` + `VideoToolbox`.

---

## 3. Exact Files Created, Modified, and Removed

### Modified
- `Package.swift` (added `DesignSystem`, `PlayerUI`, `AppPresentationTests`; kept `GRDB.swift` pinned at `7.12.1`)
- `Scripts/package_app.sh` (bumped bundle version `0.1.0` (`1`) → `0.2.0` (`2`))
- `Sources/App/MacVideoPlayerApp.swift`
- `Sources/Domain/PlaybackErrorAndCapabilities.swift`, `Sources/Domain/PlaybackModels.swift`
- `Sources/Persistence/AppDatabase.swift`
- `Sources/Playback/Abstractions/PlaybackContracts.swift`, `Sources/Playback/EngineAdapters/Libmpv/LibmpvPlaybackSession.swift`
- `Sources/Phase1Bench/main.swift`
- `Tests/DomainAndPersistenceTests/DomainAndPersistenceTests.swift`
- `Tests/LibmpvIntegrationTests/LibmpvIntegrationTests.swift`
- `docs/{ARCHITECTURE,FEATURE_TRACEABILITY,KNOWN_LIMITATIONS,PLAYBACK_ENGINE_EVALUATION,RISK_REGISTER,ROADMAP_AND_PHASE_GATES}.md`
- `docs/decisions/ADR-001-playback-engine.md`

### Added
- `Sources/Domain/PlayerDomainModels.swift`
- `Sources/DesignSystem/{DesignTokens,GlassSurfaceModifiers,TransientHUDChip}.swift`
- `Sources/PlayerUI/{DiagnosticsSheetView,FloatingTransportBarView,PlayerViewModel,PlayerWindowView,QueueDrawerView,SettingsView,ShortcutsReferenceSheet,TimelineScrubberView,WindowSnapshotCapture}.swift`
- `Tests/AppPresentationTests/AppPresentationTests.swift`
- `docs/PHASE_REPORTS/{PHASE-02,GATE-2-RENDERING-AND-PLAYER-REVIEW}.md`
- `docs/PHASE_REPORTS/artifacts/phase-02/*.png` (6 standalone screenshots)

### Removed (Moved into `PlayerUI` Module)
- `Sources/App/PlayerViewModel.swift` → superseded by `Sources/PlayerUI/PlayerViewModel.swift`
- `Sources/App/PlayerWindowView.swift` → superseded by `Sources/PlayerUI/PlayerWindowView.swift`

*(Phase 1 report `docs/PHASE_REPORTS/PHASE-01.md` and `docs/PHASE_REPORTS/artifacts/phase-01/*` preserved untouched.)*

---

## 4. Clean-Room Bundle & Visual Verification

Running `Scripts/package_app.sh` assembled `/Users/tst/Desktop/Data/5th year/مذاكرة ع الرايق /MacVideoPlayer/Dist/MacVideoPlayer.app` (`38 MB`), stripped developer RPATHs, embedded byte-identical `THIRD_PARTY_NOTICES.md`, `LGPL_SOURCE_OFFER.md`, and `BUILD_PROVENANCE.md`, and passed `codesign --verify --deep --strict --verbose=4` (`valid on disk`, `satisfies its Designated Requirement`).

Copying `Dist/MacVideoPlayer.app` to `/tmp/CleanRoomPhase2/MacVideoPlayer.app` (outside the repository) and launching directly verified:
- **Empty Dark (`1280x800`):** `time=0.00 rate=1.00 hwdec=none tls=true codec=— err=none`
- **Empty Light (`1280x800`):** `time=0.00 rate=1.00 hwdec=none tls=true codec=— err=none`
- **Nephrology Lecture Dark Controls (`--seek 25 --speed 1.5`):** `time=29.03 rate=1.50 hwdec=videotoolbox tls=true codec=H.264 / AVC / MPEG-4 AVC / MPEG-4 part 10 err=none`
- **Nephrology Lecture Bright Slide Light Controls (`--seek 120`):** `time=122.50 rate=1.00 hwdec=videotoolbox tls=true codec=H.264 / AVC / MPEG-4 AVC / MPEG-4 part 10 err=none`
- **Compact Window (`800x520`):** `time=27.33 rate=1.00 hwdec=videotoolbox tls=true codec=H.264 / AVC / MPEG-4 AVC / MPEG-4 part 10 err=none`
- **Queue Drawer Open (`1280x800`):** `time=27.47 rate=1.00 hwdec=videotoolbox tls=true codec=H.264 / AVC / MPEG-4 AVC / MPEG-4 part 10 err=none`

Every PNG in `docs/PHASE_REPORTS/artifacts/phase-02/` was visually inspected directly: Liquid Glass refraction over light and dark medical slides keeps all icons/timecodes legible with zero clipping down to `800x520`.
