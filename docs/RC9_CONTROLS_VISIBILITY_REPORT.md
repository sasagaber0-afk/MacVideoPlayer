# MacVideoPlayer RC9 — Controls Visibility Report

## State Model (`ControlsVisibilityState`)
- `.visible`: All applicable chrome visible; auto-hide timer scheduled when `canAutoHideControls` is true.
- `.autoHidden`: Playback chrome hidden during `.playing`, automatically revealed on `.paused`, `.ended`, `.loading`, or pointer hover activity.
- `.explicitlyHidden`: User invoked Hide Controls (`H` or menu). `shouldShowPlaybackChrome` returns `false` across ALL playback states (`.idle`, `.loading`, `.buffering`, `.playing`, `.paused`, `.ended`, `.failed`). Passive pointer hover (`notifyUserHoverActivity`, `setPointerHoveringControls`) does NOT undo explicit hiding. Restored reliably via `H`, canvas click, or `Esc` (`restoreStandardLayout`).

## Chrome Gating
- `PlayerWindowView`: `.toolbar(...)` visibility, `ToolbarItemGroup` items, `theaterRecoveryPill` (no residual 25% opacity pill), `ZoomStatusOverlayView`, `IntroOutroSkipOverlay`, `sleepTimerOption` badge, Mini Player controls, and `FloatingToolboxOverlayView`.
- `MacVideoPlayerApp.bindWindowModes`: Synchronizes `win.title`, `win.titleVisibility`, `win.titlebarAppearsTransparent`, `win.toolbar?.isVisible`, and standard window buttons (`close`, `miniaturize`, `zoom`).
- Critical error banners, missing/relink banners, and active network-stream status remain visible even when controls are hidden.

## Verification
- `testExplicitHideControlsAcrossAllPlaybackStatesAndHoverIsolation` — PASS.
- `testAutoHidePredicateIncludesOverlaysAndToolboxManipulation` — PASS.
- Visual screenshots: `02_theater_visible_1280x720.png`, `02b_standard_hide_controls_1280x720.png`, `02c_theater_hide_controls_1280x720.png`.
