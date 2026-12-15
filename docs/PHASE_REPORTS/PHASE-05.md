# Phase 5 Gate Report — Audio Studio & Video Studio

**Commit:** Recorded in Git upon commit (parent `MacVideoPlayer` HEAD before Phase 5 commit: `66e4d04`)  
**Phase Status:** Ready for Gate 5 Product-Owner Review (**Do NOT start Phase 6 without approval**)  
**Date:** 2026-12-15  
**Platform / Stack:** Native Swift 6 + SwiftUI + AppKit · macOS 26.0+ · Apple Silicon `arm64` · Dynamic LGPL `libmpv v0.41.0` + FFmpeg `n9.1` · `CAOpenGLLayer` isolated behind `VideoRenderHost` · SQLite + `GRDB.swift v7.12.1` · **Zero AI**

---

## 1. Summary of What Was Implemented

### 1.1 Video Studio & Interactive Zoom / Pan System
- **`Sources/Domain/VideoStudioModels.swift`**:
  - `ZoomState` (`0.50x`–`4.00x`, step `0.10x`, `log2(scale)` mapping to `libmpv` `video-zoom`) and `ZoomPresetMode` (`.fit`, `.fill`, `.fitToWidth`, `.fitToHeight`, `.original`, `.custom`).
  - `PanState` & `ZoomPanGeometry`: anchor-preserving cursor/center zoom math (`zoomAroundAnchor`), scale-aware boundary clamping (`clampedPan` / `maxPan`), and `effectiveZoomForFitMode` for Fit Width / Fit Height without aspect stretching.
  - `ZoomPersistencePolicy`: `.resetOnNewVideo` (default so previous video's zoom never leaks onto unrelated videos), `.perVideo`, and `.profile`.
  - `AspectRatioMode` (`.source` `"-1"`, `.ratio16x9`, `.ratio4x3`, `.ratio21x9`, `.ratio1x1`, `.ratio9x16`, `.custom(width:height:)`).
  - `CropState`: percentage crop (`top`, `bottom`, `left`, `right`, clamped `0...45%` and opposing sum `<= 80%`) formatted as integer percentages (`"80%x80%+5%+10%"`) required by `libmpv`'s `video-crop` parser.
  - `VideoRotation` (`0° / 90° / 180° / 270°` CW/CCW), horizontal/vertical flip (`vf=lavfi=[hflip]` / `vflip`, resetting cleanly to `""` when unflipped to keep zero-copy `videotoolbox` active).
  - `VideoAdjustmentState`: genuine GPU shader controls for `brightness`, `contrast`, `saturation`, `gamma`, `hue` (`-100...100`), and `sharpen` (`0.0...1.5`).
  - 5 distinct built-in `VideoPreset`s (`Standard`, `Lecture`, `Dark Room`, `High Contrast`, `Presentation`) plus Custom preset Save / Rename / Delete / Restore Built-ins and `Reset All` / `Save Profile`.
  - Explicit Medical Viewing Boundary disclaimer: *"Display convenience adjustments only — not intended for diagnostic medical imaging."*
- **Interactive Canvas Gestures & Status Chip (`PlayerWindowView.swift`)**:
  - Real video-image scaling & panning inside the GL render surface (`VideoSurfaceContainerView`) while floating controls, toolbar, badges, and subtitle overlays stay cleanly positioned and untransformed.
  - Direct canvas `DragGesture` to pan when zoomed/Fill/Original and `MagnifyGesture` for trackpad pinch-to-zoom.
  - Floating top-trailing glass Zoom Badge chip (`canvas.zoomBadge`) showing current zoom mode/percentage + one-click `Reset`.
  - Native macOS **Video** menu bar commands & shortcuts (`⌘=`/`⌘-`/`⌘0`/`⌥⌘1`/`⌥⌘2`/`⌥⌘R`/`⌥⌘V`) documented in `ShortcutsReferenceSheet.swift`.

### 1.2 Audio Studio & Verified LGPL FFmpeg DSP Pipeline
- **`Sources/Domain/AudioStudioModels.swift`**:
  - `AudioEqualizerState`: 10-band parametric EQ (`31, 62, 125, 250, 500, 1k, 2k, 4k, 8k, 16k Hz`, `±12 dB`), preamp (`±12 dB`), Enable toggle, and `Reset to Flat`.
  - `SpeechClarityLevel` (`Off`, `Mild`, `Moderate`, `Strong`): honest, non-AI DSP voice shaping using FFmpeg `highpass`, parametric `equalizer` mud cut (`320 Hz`) & presence boost (`2.8 kHz`), plus `acompressor` on Moderate/Strong.
  - Dynamic Volume Normalization toggle: FFmpeg `dynaudnorm=f=150:g=15:p=0.90:m=10.0`.
  - Stationary FFT Noise Reduction (`Off`, `Light 6 dB`, `Moderate 12 dB`, `Strong 18 dB`): FFmpeg `afftdn=nr=<dB>:nf=-25:tn=1` (explicitly documented as spectral subtraction for static room/fan noise, not AI speech separation).
  - Automatic peak limiter (`alimiter=limit=0.95:attack=5:release=50`) appended automatically whenever boosting/leveling DSP stages are active to prevent clipping.
  - `AudioFilterGraphBuilder`: emits `""` when all DSP stages are neutral/disabled so zero overhead is added during normal playback.
  - `AudioChannelMode` (`Auto` `"auto-safe"`, `Stereo` `"stereo"`, `Mono Downmix` `"mono"`) and synchronized `audio-pitch-correction` toggle.
  - `AudioOutputDevice`: enumerates `libmpv` `audio-device-list`, deduplicates redundant `avfoundation/*` mirror entries when a `coreaudio/*` entry shares the same UID, switches `audio-device` live, and falls back to `"auto"` cleanly on unavailable saved devices.
  - 4 distinct built-in `AudioPreset`s (`Standard`, `Speech`, `Lecture`, `Headphones`) plus Custom preset Save / Rename / Delete / Restore Built-ins.

### 1.3 Persistence (`v5_phase5_audio_video_studio` GRDB Migration)
- **`Sources/Persistence/AppDatabase.swift`**:
  - Added migration `v5_phase5_audio_video_studio` creating `video_presets`, `video_studio_preferences`, `audio_presets`, and `audio_studio_preferences` without modifying Phase 1–4 tables or existing rows.
  - Protected built-in presets at the SQL level (`WHERE isBuiltIn = 0` on update/delete) plus `restoreBuiltInVideoPresets()` and `restoreBuiltInAudioPresets()`.
  - Persists `zoom_persistence_policy_v1`, `active_video_profile_v1`, and `active_audio_profile_v1` in `app_metadata`.

### 1.4 Files Created & Modified
- **Created:**
  - `Sources/Domain/VideoStudioModels.swift`
  - `Sources/Domain/AudioStudioModels.swift`
  - `Sources/PlayerUI/PlayerViewModel+VideoStudio.swift`
  - `Sources/PlayerUI/PlayerViewModel+AudioStudio.swift`
  - `Sources/PlayerUI/VideoStudioView.swift`
  - `Sources/PlayerUI/AudioStudioView.swift`
- **Modified:**
  - `Sources/Playback/Abstractions/PlaybackContracts.swift`
  - `Sources/Playback/EngineAdapters/Libmpv/LibmpvPlaybackSession.swift`
  - `Sources/Persistence/AppDatabase.swift`
  - `Sources/PlayerUI/PlayerViewModel.swift`
  - `Sources/PlayerUI/PlayerWindowView.swift`
  - `Sources/PlayerUI/ShortcutsReferenceSheet.swift`
  - `Sources/App/MacVideoPlayerApp.swift`
  - `Sources/Phase1Bench/main.swift`
  - `Scripts/package_app.sh` (version `0.5.0`, build `5`)
  - `Tests/DomainAndPersistenceTests/DomainAndPersistenceTests.swift`
  - `Tests/LibmpvIntegrationTests/LibmpvIntegrationTests.swift`
  - `Tests/AppPresentationTests/AppPresentationTests.swift`

---

## 2. Verification Results

### 2.1 Automated Test Suite (Run After Final Code Edit)
Command: `swift test --package-path "$ROOT/MacVideoPlayer" --scratch-path /tmp/MacVideoPlayerBuild`

| Target | Executed | Passed | Failed | Skipped | Notes |
|---|---|---|---|---|---|
| `DomainAndPersistenceTests` | 16 | 16 | 0 | 0 | Includes Phase 5 domain geometry/DSP graph tests + `v4 -> v5` DB migration & CRUD tests |
| `LibmpvIntegrationTests` | 8 | 8 | 0 | 0 | Includes real `libmpv` zoom/pan/crop/rotate/flip/color/sharpen + Audio DSP (`eq`, `afftdn`, `dynaudnorm`, `mono/stereo`, pitch, devices) + Arabic SRT BiDi under zoom |
| `AppPresentationTests` | 7 | 7 | 0 | 0 | Includes Phase 5 Video & Audio Studio UI workflow, `ZoomPersistencePolicy` isolation, presets, Reset All, Delay popover & Subtitle Studio non-regression |
| **Total** | **31** | **31** | **0** | **0** | **PASS** |

### 2.2 Controlled Release Benchmarks (`Apple M1 / 8 GB / caffeinate -d -i / Release arm64`)
Comparing `Phase1Bench` Release output against the Phase 4 baseline (`66e4d04`):

| Benchmark Case | Phase 4 (`66e4d04`) | Phase 5 (Current) | Status |
|---|---|---|---|
| Cold engine + window startup | `530.39 ms` (`85.48 MB`) | `438.48 ms` (`85.38 MB`) | **PASS** |
| 1080p H.264 (`sample_h264_aac.mp4`) | `512.2 ms` / `16.2% CPU` / `139.06 MB` / `dropped=2` | `374.2 ms` / `15.9% CPU` / `129.48 MB` / `videotoolbox` / `dropped=1` | **PASS** |
| 4K60 H.264 (`sample_4k_60fps.mp4`) | `242.9 ms` / `26.4% CPU` / `200.36 MB` / `dropped=0` | `247.7 ms` / `27.7% CPU` / `200.64 MB` / `videotoolbox` / `dropped=0` | **PASS** |
| 87m Lecture (`01_Nephrology_GN`) | `190.4 ms` / `13.7% CPU` / `210.83 MB` / `dropped=0` | `178.8 ms` / `11.7% CPU` / `214.66 MB` / `videotoolbox` / `dropped=0` | **PASS** |
| 14x Timeline Seek + 5x Resize | Seek `497.0 ms` (`35.5 ms/seek`), Resize `225.3 ms` / `dropped=0` | Seek `465.9 ms` (`33.3 ms/seek`), Resize `222.2 ms` (`58.9% CPU`) / `dropped=0` | **PASS** |
| **1080p Zoom 2.0x + Color + Sharpen** | — | `filterApply=37.45 ms` / `17.1% CPU` / `194.75 MB` / `videotoolbox` / `dropped=0` | **PASS** |
| **1080p Zoom 2.0x + Color + Full Audio DSP** | — | `afApply=30.37 ms` / `16.7% CPU` / `152.72 MB` / `dropped=0` | **PASS** |
| **4K60 Zoom 1.5x + Pan** | — | `25.7% CPU` / `183.02 MB` / `videotoolbox` / `dropped=0` | **PASS** |
| **Dual Subtitles + Video Studio Active** | — | `18.1% CPU` / `188.02 MB` / `dropped=0` | **PASS** |
| **10x open/close RSS leak check** | `214.31 MB -> 190.86 MB` (`-23.45 MB`) | `187.03 MB -> 176.09 MB` (`-10.94 MB`) | **PASS** |

*Note:* When an earlier benchmark ran while display sleep/occlusion triggered on `.accessory` activation policy, CoreAnimation throttled `CAOpenGLLayer` draw callbacks. Running under `caffeinate -d -i` with the display active reflects real playback cleanly (`dropped=0` across all Phase 5 cases).

### 2.3 Packaging, Clean-Room Launch & Zero-AI Audit
- **Bundle build:** `Scripts/package_app.sh` produced signed `Dist/MacVideoPlayer.app` (v0.5.0, `42 MB`), `arm64`-only slices, `@rpath/` linkage only (`otool -L` clean).
- **Code signing:** `codesign --verify --deep --strict --verbose=4` returned `valid on disk` and `satisfies its Designated Requirement`.
- **Clean-room launch:** Copied to `/tmp/CleanRoomPhase5Verify/MacVideoPlayer.app`; all 6 smoke launches logged `hwdec=videotoolbox tls=true err=none` against the 87-minute Nephrology lecture (`47.03s–47.33s` seek). Temp bundle removed after verification.
- **Zero-AI static grep:** `grep -rnE "(OpenAI|Anthropic|Gemini|Claude|WhisperKit|CoreML.*ASR|transcrib|llm|apiKey)" Sources/ Package.swift` returned `0` hits (`ZERO_AI_HITS=0`).

---

## 3. Visual QA Inspection (`docs/PHASE_REPORTS/artifacts/phase-05/`)

Every screenshot was inspected directly via `read_file`:

| Screenshot | Mode / Scenario | Inspected Findings | Status |
|---|---|---|---|
| `phase5_video_studio_zoom_dark.png` | Dark, Video Studio (`Zoom & Pan`), 170% zoomed + panned `(0.12, -0.06)`, Zoom Badge, controls visible | Video diagram genuinely enlarged & panned; floating transport pill, toolbar, `Custom 170% Reset` badge, and 340pt inspector remain crisp and unclipped | **PASS** |
| `phase5_video_studio_transform_crop_rotate.png` | Dark, Video Studio (`Transform`), `Crop 10/10/8/8%` + `Rotate 90°` | Frame visibly cropped and rotated 90° CW cleanly; controls stay upright and accessible | **PASS** |
| `phase5_video_studio_image_light.png` | Light, Video Studio (`Image`), `Lecture` preset | Subtle slide contrast/sharpening visible; Light appearance controls, sliders, numeric readouts, and medical disclaimer crisp and legible | **PASS** |
| `phase5_audio_studio_eq_dark.png` | Dark, Audio Studio (`Equalizer`), `Lecture` preset | 10-band EQ (`31 Hz–16 kHz`), Preamp, enable toggle, `Flat`, `Reset All`, and `Save Profile` aligned cleanly in Dark mode | **PASS** |
| `phase5_audio_studio_dsp_light.png` | Light, Audio Studio (`DSP & Channels`), `Lecture` preset | Segmented Speech Clarity & Channels pickers render single-line cleanly after `.labelsHidden()` polish; Normalization, `afftdn` noise reduction, and Pitch toggle clear | **PASS** |
| `phase5_audio_studio_output_dark.png` | Dark, Audio Studio (`Output`) | Displays deduplicated `System Default (Auto)` + `MacBook Air Speakers (coreaudio/BuiltInSpeakerDevice)` with active checkmark & `Refresh` | **PASS** |
| `phase5_arabic_subtitle_with_video_studio.png` | Real engine GL capture during 1.6x zoom + pan + adjustments + `sample_arabic_mixed.srt` | Connected cursive Arabic RTL + un-mirrored `< 30 mg/g`, `>= 6.5%`, `130/80 mmHg`, and English medical terms intact under zoom | **PASS** |

---

## 4. Phase 5 Acceptance Matrix

| Requirement | Status | Verification Evidence |
|---|---|---|
| Zoom In / Out / Slider / Shortcuts / Fit / Fill / Fit Width / Fit Height / 100% Original | **PASS** | `VideoStudioModels.swift`, `VideoStudioView.swift`, `MacVideoPlayerApp.swift`, `LibmpvIntegrationTests`, `AppPresentationTests`, `phase5_video_studio_zoom_dark.png` |
| Pan + Drag-to-Pan + Clamped Boundaries + Reset + Pinch-to-Zoom | **PASS** | `ZoomPanGeometry`, `PlayerWindowView.swift` gestures, `DomainAndPersistenceTests`, `AppPresentationTests` |
| Zoom Persistence Policy (`Reset on New Video` / `Per Video` / `Profile`) | **PASS** | `AppDatabase` + `PlayerViewModel+VideoStudio.swift` + `testPhase5VideoAndAudioStudioUIWorkflowAndZoomPersistence` |
| Aspect Ratio (`Source`, `16:9`, `4:3`, `21:9`, `1:1`, `9:16`, Custom) | **PASS** | `AspectRatioMode`, `applyVideoTransform`, `VideoStudioView`, `LibmpvIntegrationTests` |
| Display Crop + Reset (integer `%` `video-crop` non-destructive) | **PASS** | `CropState` + `phase5_video_studio_transform_crop_rotate.png` + `LibmpvIntegrationTests` |
| Rotation (`0/90/180/270`, CW/CCW) & Horizontal/Vertical Flip (`lavfi hflip/vflip`) | **PASS** | `VideoTransformState` + `LibmpvPlaybackSession` + `phase5_video_studio_transform_crop_rotate.png` |
| Color & Clarity (`Brightness`, `Contrast`, `Saturation`, `Gamma`, `Hue`, `Sharpen`) | **PASS** | Real `libmpv` GL shaders + `phase5_video_studio_image_light.png` + `Phase1Bench` |
| Video Presets (`Standard`, `Lecture`, `Dark Room`, `High Contrast`, `Presentation`, Custom CRUD) | **PASS** | `v5` DB migration + `VideoStudioView` + `DomainAndPersistenceTests` + `AppPresentationTests` |
| Medical Viewing Disclaimer (non-diagnostic boundary) | **PASS** | Displayed in `Image` & `Presets` tabs (`phase5_video_studio_image_light.png`) |
| 10-Band Equalizer + Preamp + Flat Reset (connected to FFmpeg `equalizer`) | **PASS** | `AudioFilterGraphBuilder` + `LibmpvIntegrationTests` + `phase5_audio_studio_eq_dark.png` |
| Audio Presets (`Standard`, `Speech`, `Lecture`, `Headphones`, Custom CRUD) | **PASS** | Seeded in `v5` migration + built-in delete protection tests |
| Documented DSP Speech Clarity, Dynamic Normalization (`dynaudnorm`), FFT NR (`afftdn`) | **PASS** | Symbol-verified in bundled `libavfilter.12.dylib` + `LibmpvIntegrationTests` + `Phase1Bench` |
| Stereo / Mono / Auto Channel Routing & Pitch Preservation | **PASS** | Tested in `LibmpvIntegrationTests` across `0.5x/1.0x/2.0x` |
| Audio Output Device Discovery, Switching & Auto Fallback | **PASS** (Device List & `auto` tested; external USB/BT plug test manual) | `availableAudioOutputDevices()` (`auto`, `coreaudio/BuiltInSpeakerDevice`); `phase5_audio_studio_output_dark.png`; physical multi-device hotplug requires hardware ear/plug check |
| Audible Output Verification of EQ / DSP / Delay | **PARTIAL** (Engine pipeline verified; headless agent cannot hear speaker audio) | Requires Product-Owner ear check during manual review |
| Phase 1–4 Non-Regression (Playback, Delay Popover, Subtitle Studio, Arabic BiDi) | **PASS** | All 31 tests PASS + `phase5_arabic_subtitle_with_video_studio.png` |

---

## 5. Gate 5 Recommendation

Phase 5 implementation, tests (**31/31 passing**), controlled Release benchmarks, standalone signed `0.5.0` bundle, clean-room launches, Zero-AI audit, and visual screenshots are complete with **no critical blockers**.

---

## 6. Product-Owner Gate 5 Disposition Addendum (2026-12-15)

> **Decision:** Gate 5 is **APPROVED WITH CONDITIONS**. Phase 6 is authorized. Outstanding manual listening verification of Audio Studio DSP effects and audio output device switching/hotplug is deferred to **Phase 12** and remains mandatory before final release acceptance.

### Manual Verification Accounting
- **Manually confirmed by Product Owner (Phase 3/5):** Normal audio playback, audio track switching, mute, and volume.
- **Explicitly NOT TESTED manually (Deferred to Phase 12 Mandatory Acceptance):**
  1. Equalizer audible effectiveness and quality — **NOT TESTED** (manually)
  2. Speech Clarity audible effectiveness and quality — **NOT TESTED** (manually)
  3. Dynamic Volume Normalization (`dynaudnorm`) — **NOT TESTED** (manually)
  4. Stationary FFT Noise Reduction (`afftdn`) — **NOT TESTED** (manually)
  5. Peak limiting (`alimiter`) — **NOT TESTED** (manually)
  6. Audio output device switching and hotplug behavior — **NOT TESTED** (manually)
