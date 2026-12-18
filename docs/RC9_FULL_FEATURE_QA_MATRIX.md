# MacVideoPlayer RC9 — Full Feature QA Matrix

| Workflow Area | Automated Coverage | Packaged-App / Visual Verification | Status |
|---|---|---|---|
| Playback & Transport | `LibmpvIntegrationTests` (10/10), `AppPresentationTests` (55/55) | 1080p & 4K60 `AppSmokeResult` (`hwdec=videotoolbox`, `tls=true`) | PASS |
| Floating Toolbox | `RC9InteractionAndLayoutTests` (adaptive width, live/commit clamping, auto-hide pin) | `01_standard`, `02_theater_visible`, `09_toolbox_floated_resized` | PASS |
| Controls Visibility | `testExplicitHideControlsAcrossAllPlaybackStatesAndHoverIsolation`, `testAutoHidePredicateIncludesOverlaysAndToolboxManipulation` | `02b_standard_hide_controls`, `02c_theater_hide_controls` | PASS |
| Timeline & Markers | `TimelineMarkersLayer` equatable clustering + existing RC4–RC8 tests | `01_standard`, `04_study_cards_light` | PASS |
| Video Studio | RC5–RC8 studio tests + no outer `.clipped()` | `05_video_studio_1024x640` | PASS |
| Audio Studio | RC5–RC8 DSP command tests + no outer `.clipped()` | `06_audio_studio_1024x640` (audible DSP remains manual) | PASS (Command) / NOT TESTED (Audible) |
| Subtitle & Transcript | Arabic RTL/BiDi + transcript tests | `07_subtitle_studio_1024x640` | PASS |
| Study Workspace | `StudyWorkspacePersistenceCoordinator` + RC7–RC8 study tests | `03_study_notes_compact_900x600`, `04_study_cards_light` | PASS |
| Media Library & Drop | `DomainAndPersistenceTests` (46/46) + batched multi-file drop | `10_library_1280x720` | PASS |
| Window Modes & Mini Player | `testMiniPlayerPreservesAndRestoresEveryInspectorKind` | `02_theater_visible`, `02c_theater_hide_controls` | PASS |
| Settings & Shortcuts | `ShortcutsGuideOverlayView.resolvedOverlaySize` + RC7 shortcut tests | `08_shortcuts_compact_800x520` | PASS |
