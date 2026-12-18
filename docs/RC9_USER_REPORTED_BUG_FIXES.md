# MacVideoPlayer RC9 — User-Reported Bug Fixes

1. **BUG-UI-01 — Floating Toolbox Jitter and Unsmooth Dragging**
   - **Root Cause:** `DragGesture` used `.local` coordinates while the dragged view moved, creating coordinate feedback oscillation, combined with implicit SwiftUI position animations, `PlayerViewModel`-level drag state, and hardcoded height clamping (`94pt` vs `14pt`/`12pt` inset mismatch).
   - **Fix:** Switched drag and resize handles to `.named(FloatingToolboxCoordinateSpace.name)` (`"videoCanvasSpace"`), isolated all transient drag/resize `@State` inside `FloatingToolboxOverlayView`, disabled implicit animations during active manipulation (`.transaction { if isManipulating { $0.animation = nil } }`), measured real toolbox size via `.onGeometryChange`, unified clamping via `FloatingToolboxLayout.clampedPoint`, and persisted once on gesture end.
   - **Evidence:** `RC9InteractionAndLayoutTests` (live/commit parity & adaptive sizing) and `docs/verification/rc9/09_toolbox_floated_resized.png`.

2. **BUG-UI-02 — Upper Bar Does Not Completely Hide**
   - **Root Cause:** Two distinct leaks: (a) `theaterRecoveryPill` used `.opacity(... ? 0.96 : 0.25)` leaving a 25% translucent pill, and (b) `ToolbarItemGroup` remained populated and `NSWindow` kept `title`, `titleVisibility`, `titlebarAppearsTransparent = false`, `toolbar.isVisible = true`, and standard window buttons visible even when `.toolbar(.hidden, for: .windowToolbar)` was set.
   - **Fix:** Introduced `ControlsVisibilityState` (`.visible`, `.autoHidden`, `.explicitlyHidden`) + `shouldShowPlaybackChrome`, removed the 25% opacity pill entirely when hidden, gated `ToolbarItemGroup` contents, and synchronized `NSWindow` `title`, `titleVisibility`, `titlebarAppearsTransparent`, `toolbar?.isVisible`, and standard window buttons in `MacVideoPlayerApp.bindWindowModes`.
   - **Evidence:** `RC9InteractionAndLayoutTests.testExplicitHideControlsAcrossAllPlaybackStatesAndHoverIsolation`, `docs/verification/rc9/02b_standard_hide_controls_1280x720.png`, and `docs/verification/rc9/02c_theater_hide_controls_1280x720.png`.

3. **BUG-UI-03 — Clipped or Overflowing Tab Design**
   - **Root Cause:** `NativePanelTabBar` selected `.iconOnly` / `.compact` / `.full` density from a nominal `panelWidth` rather than the actual available content width; Studio panels applied `.clipped()` on top of fixed `344pt` frames; `StudyWorkspaceView` quick-action & metrics strips compressed horizontally on narrow panels.
   - **Fix:** `NativePanelTabBar` now measures real width via `.onGeometryChange` and computes per-tab budget (`availableWidth`, `itemCount`); `StudyWorkspaceView` switches to a 2×2 `LazyVGrid` below `370pt` and compact timer spacing below `360pt`; outer `.clipped()` was removed from `AudioStudioView`, `VideoStudioView`, and `SubtitleStudioView`.
   - **Evidence:** `RC9InteractionAndLayoutTests.testNativePanelTabBarDensityAdaptsToMeasuredWidth` and screenshots `03_study_notes_compact_900x600.png` through `07_subtitle_studio_1024x640.png`.
