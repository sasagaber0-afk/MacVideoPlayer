# MacVideoPlayer RC9 — Keyboard Shortcut Verification

## Centralized Command & Event Pipeline
- **Registry:** `ShortcutAction` + `PlayerPreferences.customShortcuts` drives menu shortcuts, tooltip hints, `ShortcutsGuideOverlayView`, and `MacVideoPlayerApp.swift` local `.keyDown` monitor.
- **RC9 Hardening (`BUG-QA-18`):** Added `MacVideoPlayerApp.isToggleShortcutAction(_:)` so `event.isARepeat` is ignored for toggle actions (`playPause`, `toggleMute`, `toggleControlsVisibility`, `toggleTheaterMode`, `toggleMinimalMode`, `toggleMiniPlayer`, `toggleStudyMode`, `toggleShortcutsGuide`, `toggleSubtitles`, `toggleStudyTimer`, `toggleLibrary`, `toggleSidebarInspector`, `toggleFullscreen`, `toggleFillWindow`, `toggleVideoStudio`, `toggleAudioStudio`, `toggleSubtitleStudio`, `toggleQueue`). Holding a key no longer oscillates toggles.
- **Canvas Gesture Bounds (`BUG-UI-11` & `BUG-UI-10`):** `.scrollWheel` and `.magnify` monitors validate full 2D `videoCanvasWindowRect` and ignore empty `floatingToolboxWindowRect` when controls are hidden.
- **Overlay Responsiveness (`BUG-UI-12`):** `ShortcutsGuideOverlayView` scales cleanly down to `800×520` (`docs/verification/rc9/08_shortcuts_compact_800x520.png`).

## Verification Status
- Unit/registry tests: PASS (`AppPresentationTests` 55/55).
- Live `osascript` synthetic keystroke injection: BLOCKED / NOT VERIFIED via UI scripting (requires interactive macOS Accessibility TCC approval).
