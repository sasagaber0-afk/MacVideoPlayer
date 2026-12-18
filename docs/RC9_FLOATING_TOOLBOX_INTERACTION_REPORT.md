# MacVideoPlayer RC9 — Floating Toolbox Interaction Report

## Architecture Changes
- **Coordinate Space:** `FloatingToolboxCoordinateSpace.name` (`"videoCanvasSpace"`) attached to `PlayerWindowView`'s video canvas `ZStack`.
- **Isolated Overlay:** `FloatingToolboxOverlayView` owns `dragOriginCenter`, `dragOriginPointer`, `liveCenterOverride`, `resizeStartWidth`, `liveWidthOverride`, and `measuredSize` (`@State`), preventing unrelated `PlayerWindowView` or `PlayerViewModel` invalidations during pointer movement.
- **Zero-Animation Direct Manipulation:** `.transaction { if isManipulating { $0.animation = nil } }` suppresses implicit SwiftUI position animations only while dragging or resizing.
- **Unified Clamping & Responsive Width:** `FloatingToolboxLayout.resolvedWidth(requested:canvasWidth:safeInset:)` adapts cleanly down to narrow canvases without negative/inverted bounds, and `FloatingToolboxLayout.clampedPoint` + `clampedCenter` share `defaultSafeInset = 12` with measured `.onGeometryChange` height.
- **Manipulation Pin & Hit-Test Cleanup:** `PlayerViewModel.setToolboxManipulating(dragging:resizing:)` prevents auto-hide during manipulation; `WindowFrameReporter` deduplicates updates within `0.5pt` synchronously on `MainActor` and resets `floatingToolboxWindowRect = .zero` on hide/detach/disappear.

## Verification
- `testFloatingToolboxAdaptiveWidthNeverExceedsCanvas` — PASS (`200pt`..`1920pt`).
- `testFloatingToolboxLiveAndCommitClampingMatchExactlyWithMeasuredHeight` — PASS.
- `docs/verification/rc9/09_toolbox_floated_resized.png` — Floated to `(0.28, 0.24)` at `420pt` compact density.
- **Honest Limitation:** Live `osascript` synthetic drag/click automation is blocked/unavailable without manual Accessibility TCC approval; frame-accurate rendering during zoom/pan was measured via `latency_probe` (`p50=17.09ms`, `p95=18.76ms`).
