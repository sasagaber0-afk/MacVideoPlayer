# MacVideoPlayer — User Experience & Interaction Report (v1.0.0-rc7, Build 19)

**Baseline:** `v1.0.0-rc6`, Build 18, commit `4ec1226`, Schema v12, 89/89 tests
**Release Candidate:** `v1.0.0-rc7`, Build 19, Schema v12 (backward-compatible JSON preferences)
**Final Automated Suite:** **97/97 PASS** (0 failures, 0 skipped, 0 SwiftUI publishing warnings)
**Packaged Artifacts:**
- `Dist/MacVideoPlayer.app` (52 MB, Hardened Runtime signed)
- `Dist/MacVideoPlayer-1.0.0-rc7-arm64.dmg` (22 MB)
- `Dist/MacVideoPlayer-1.0.0-rc7-arm64.zip` (19 MB)

---

## 1. Status of User-Reported Defects & UX Improvements

| Area | Issue / Requirement | Status | Root Cause & Correction |
|---|---|---|---|
| **Bottom Playback Bar** | Controls felt non-native, cluttered, lacked clear hierarchy | **FIXED** | Redesigned `FloatingTransportBarView.swift` into a clean Apple-native 3-zone Liquid Glass layout: Leading Audio (mute + volume), Center Hero Transport (prominent Play/Pause circle, seek ±interval, prev/next), Trailing Quick Tools (speed capsule, Audio Menu, Quick Subtitle Menu, Study toggle, Shortcuts Guide button, More menu, Fullscreen). |
| **Subtitle Duplication** | Duplicate subtitle toggles & delay controls across bar/menus/studio | **FIXED** | Removed redundant `subtitleToggleButton` and `delayPopoverButton` from the primary bar, removed duplicate `Sidecar Subtitles` menu in `MacVideoPlayerApp`, removed `Adjust Subtitle Delay…` from `SubtitleTrackMenuView`, and integrated inline Subtitle Timing & Delay (`−100ms`, `−10ms`, `+10ms`, `+100ms`, `Reset`) into `SubtitleStudioView`. |
| **Keyboard Shortcut System** | Fragmented shortcuts, `⌥⌘T` collision, incomplete coverage | **FIXED** | Expanded `ShortcutAction` in `CustomizationModels.swift` into one authoritative 65-command registry across 8 categories with zero default conflicts. Moved `Import Transcript` from `⌥⌘T` to `⇧⌥⌘T`, stripped conflicting macOS `toggleToolbarShown:` `⌥⌘T`, added unified `.keyDown` monitor + dynamic menu items + native Settings shortcut recorder (`ShortcutRecorderButton` / `ShortcutKeyCaptureHelper`). |
| **Shortcuts Guide** | No quick non-blocking study reference | **FIXED** | Replaced blocking sheet with `ShortcutsGuideOverlayView` (toggleable via `⌘/` or toolbar/transport `keyboard` button), featuring live search, category filter pills, `Unassigned` badges, tooltip hint toggle, `Copy` markdown table, and `Customize…` deep-link to Settings. |
| **Floating Toolbox** | Fixed bottom bar could not be moved or resized | **FIXED** | Added dedicated top drag-handle grip, left/right edge resize handles, viewport-relative `FloatingToolboxLayout` persistence, safe bounds clamping (`clampedCenter`), `Dock to Bottom`, `Lock/Unlock Position`, and `Reset Position & Size (⌥⌘0)`. Local `@State` drag/resize avoids per-pixel ViewModel churn. |
| **Zoom & Pan Smoothness** | Slow, stuttering zoom/pan and delayed movement | **FIXED** | Added `VideoTransformDisplayModel` (`ObservableObject`) so 60–120 Hz gesture updates only invalidate the zoom badge & Video Studio zoom section instead of `PlayerWindowView`. Added lock-protected coalesced `submitInteractiveVideoTransform` in `LibmpvPlaybackSession` calling `attachedLayer?.scheduleDisplay()` directly on `workerQueue`. |
| **Trackpad Gestures** | Lacked coherent Direct Manipulation vs Scroll-to-Zoom modes | **FIXED** | Added `TrackpadGestureMode` (`.directManipulation` default: 2-finger scroll pans, pinch zooms; `.scrollToZoom`: vertical scroll zooms around cursor anchor, horizontal pans, Option+scroll pans vertically) with strict canvas `hitTest` isolation in `MacVideoPlayerApp` so scrollable panels/editors/toolbox are never hijacked. |
| **Reset Zoom & Fit** | Unreliable reset when stale diff cache or pending gestures remained | **FIXED** | `resetZoomAndPan()` increments interaction generation, cancels pending interactive transforms on `LibmpvPlaybackSession`, and calls `applyVideoTransform(..., forceApply: true)` bypassing `lastAppliedVideoTransform` diff cache while preserving crop, rotation, flip, and color adjustments. |
| **Theater Mode & Sidebar** | `⌥⌘T` failed; Theater Mode could trap sidebar/panels | **FIXED** | Resolved `⌥⌘T` collision, added `preTheaterInspector` save/restore in `setLayoutMode`, `toggleSidebarInspector()` (`⌥⌘I`), `restoreStandardLayout()` (`⇧⌥⌘0`), and a floating top-left `Exit Theater | Panels` Liquid Glass recovery pill. |
| **Study Workspace Tabs** | Clicking tabs consecutively without leaving container dropped clicks | **FIXED** | Replaced `ScrollView(.horizontal)` + `.buttonStyle(.plain)` tab strip with `NativePanelTabBar` (`HStack` equal-flex full-hit-area buttons with `NativePanelTabButtonStyle` and `.contentShape(Rectangle())`). Verified 120 alternating tab switches in automated tests. |
| **Video Studio & Subtitle Studio Layouts** | Segmented tab picker & controls overflowed panel into canvas | **FIXED** | Replaced fixed segmented `Picker` with adaptive `NativePanelTabBar`, constrained panel width cleanly (`344pt`, `.clipped()`), and verified zero overflow at `800×520` (minimum) and `1600×960` (wide) in Light and Dark appearances. |
| **Timeline Hover Preview** | Stale thumbnail stayed visible for a long time when moving pointer | **FIXED** | Replaced 55ms cancel-and-restart debounce with a latest-target coalescing pump, `AVAssetImageGenerator` reuse + `playableCache`, `0.25s` tolerance, nonisolated instant `cancelActiveGenerationNonisolated()` on large pointer jumps, and immediate clearing of stale thumbnails whenever `abs(shownTime - target) > maxAcceptableDrift`. |
| **Startup & Shutdown** | Slow app open and quit | **IMPROVED** | Deferred `finalizeOrphanedActiveStudySessions()` DB write off `PlayerViewModel.init`, skipped `ISO8601DateFormatter` allocation when migrations are complete, pre-warmed `ensureSessionStarted()` asynchronously, used nonisolated thumbnail cancellation on quit, and tightened `applicationWillTerminate` RunLoop polling to 2 ms. |

---

## 2. Additional Bugs Discovered & Fixed During Investigation

1. **Normal-Launch Input Monitor Bug (`MacVideoPlayerApp.swift`):** `bindWindowModes`, `configureMediaKeyHandlers()`, and `installLocalInputMonitors(on:)` were previously only called inside `ensureMainWindow()` (CLI smoke path), never on normal macOS `WindowGroup` GUI launches! Added `NSWindow.didBecomeKeyNotification` / `didBecomeMainNotification` observers calling `attachToMainWindowIfNeeded(_:)` so all keyboard shortcuts, window modes, and trackpad gestures work on normal launches.
2. **Double `⌥⌘T` Collision:** `⌥⌘T` was bound to BOTH `Import Transcript` (`CommandGroup`) and `Toggle Theater Mode` (`CommandMenu("View")`), plus macOS's default `Show/Hide Toolbar` (`toggleToolbarShown:`). Moved `Import Transcript` to `⇧⌥⌘T` and stripped `toggleToolbarShown:`'s key equivalent on launch.
3. **Hover Preview 55ms Starvation:** Rapid pointer motion cancelled and restarted `Task.sleep(55ms)` on every mouse-move event, starving extraction until the pointer stopped completely, while leaving the old slide visible. Fixed via latest-target coalescing + immediate stale-frame clearing.

---

## 3. Before / After Performance & Responsiveness Measurements

### Startup & Shutdown (`Dist/MacVideoPlayer.app`, isolated `--db-path`)
- **RC6 Smoke Launch+Quit Overhead (3 runs):** `3409.2 ms`, `2969.1 ms`, `2956.4 ms` → **median `2969.1 ms`**
- **RC7 Smoke Launch+Quit Overhead (3 runs):** `3584.7 ms`, `2651.8 ms`, `2647.1 ms` → **median `2651.8 ms`** (`-317.3 ms` warm overhead improvement)
- **RC7 Graceful AppleScript Quit (`tell application "MacVideoPlayer" to quit`):** **`276.8 ms`** (`exit_rc=0`, clean DB flush & `libmpv` teardown)

### Real Interaction & First-Frame Latency Probe (`Scripts/run_latency_probe.sh`, Release arm64)
- `1_Input_to_UI_state_mutation`: n=50, p50 = `0.021 ms`, p95 = `0.034 ms`, max = `0.149 ms`
- `2_Input_to_visible_UI_presentation_CATransaction`: n=30, p50 = `8.700 ms`, p95 = `18.107 ms`, max = `26.236 ms` (target ≤ 33 ms)
- `3_Input_to_engine_command_completion_PlayPause`: n=20, p50 = `50.155 ms`, p95 = `60.510 ms`, max = `61.022 ms` (target ≤ 100 ms)
- `4_Input_to_rendered_GL_video_frame`: n=20, p50 = `21.970 ms`, p95 = `27.493 ms`, max = `27.628 ms` (target ≤ 50 ms)
- `5_Media_open_to_first_decoded_frame`: n=3, p50 = `44.011 ms`, p95 = `188.821 ms`
- `6_Media_open_to_first_GL_rendered_frame`: n=3, p50 = `38.917 ms`, p95 = `225.971 ms`
- `7_Seek_exact_to_settled_GL_frame`: n=10, p50 = `110.202 ms`, p95 = `260.279 ms`
- `8_ZoomPan_active_frame_pacing`: rendered=58, p50 = `16.89 ms`, p95 = `33.36 ms`, max = `36.66 ms`
- `9_MainThread_stalls`: `maxWatchdogStallMs = 16.21 ms` (`>16ms_count = 1`), `forcedSaveUnderBlockedDB_MainActorMs = 0.033 ms`

---

## 4. Authoritative Keyboard Shortcut Registry (Zero Default Conflicts)

| Category | Command | Default Shortcut |
|---|---|---|
| **Playback** | Play / Pause | `Space` |
| Playback | Stop Playback | `⌘.` |
| Playback | Seek Backward / Forward | `←` / `→` |
| Playback | Seek Backward / Forward (Long) | `⇧←` / `⇧→` |
| Playback | Previous / Next Media | `⌥⌘←` / `⌥⌘→` |
| Playback | Previous / Next Frame | `,` / `.` |
| Playback | Volume Up / Down | `↑` / `↓` |
| Playback | Mute / Unmute | `M` |
| Playback | Increase / Decrease / Reset Speed | `]` / `[` / `\` |
| Playback | Cycle / Clear A–B Loop | `L` / `⇧L` |
| Playback | Skip Intro / Outro | `⌥I` |
| **Study** | Toggle Study Workspace | `⌥⌘K` |
| Study | Show Notes / Transcript / Bookmarks / Chapters / Q&Cards / Review | `⌃1` … `⌃6` |
| Study | Quick Bookmark / Timestamped Note / Chapter / Question / Flashcard | `⌘B` / `⌥⌘N` / `⌥⌘C` / `⌥⌘J` / `⌥⌘F` |
| Study | Repeat Selected Transcript Segment | `⌥R` |
| Study | Open Blind Review / Toggle Study Timer / Import Transcript | `⌥⌘B` / `⌥⌘P` / `⇧⌥⌘T` |
| **Timeline** | Previous / Next Timeline Marker | `⌥[` / `⌥]` |
| Timeline | Timeline Zoom In / Out / Reset | `⇧=` / `⇧-` / `⇧0` |
| **Video** | Zoom In / Out / Reset Zoom & Pan | `⌘=` / `⌘-` / `⌘0` |
| Video | Fit / Fill / 100% Original | `⌥⌘1` / `⌥⌘2` / `⌥⌘3` |
| Video | Pan Left / Right / Up / Down | `⌃⌥←` / `⌃⌥→` / `⌃⌥↑` / `⌃⌥↓` |
| Video | Rotate 90° CW / Video Studio / Screenshot | `⌥⌘R` / `⌥⌘V` / `⇧⌘S` |
| **Audio** | Toggle Audio Studio | `⌥⌘A` |
| **Subtitles** | Toggle Subtitles / Subtitle Studio / Load External | `S` / `⌥⌘S` / `⌥⌘O` |
| **Library** | Media Library / Open Network Stream / Queue | `⌘L` / `⌘U` / `⌥⌘Q` |
| **Window** | Toggle Theater Mode / Minimal Mode / Sidebar | `⌥⌘T` / `⌥⌘M` / `⌥⌘I` |
| Window | Restore Standard Layout / Reset Toolbox / Shortcuts Guide | `⇧⌥⌘0` / `⌥⌘0` / `⌘/` |
| Window | Fullscreen / Mini Player / Show-Hide Controls / Escape | `F` / `⌃⌘M` / `H` / `Esc` |

---

## 5. Verification, Screenshots & Remaining Limitations

- **Real-App Screenshots Captured (12 PNGs):** Redesigned Dark/Light transport bar, moved/resized floating toolbox (`0.34,0.18,500`), Video Studio & Subtitle Studio at `800×520` and `1600×960`, Shortcuts Guide overlay, Study Workspace `NativePanelTabBar`, Theater Mode recovery pill, and Hover Preview at 15s & 45s on `slides_60s.mp4`.
- **Clean-Room & Security Checks:** Schema v12 `PRAGMA integrity_check = ok`, `foreign_key_check = 0`, `codesign --verify --deep --strict` valid on disk, `otool -L` `@rpath/libmpv.2.dylib` LGPL-only, `ZERO_AI_CLEAN`.
- **Remaining Limitations & External Prerequisites:**
  1. **Accessibility TCC (`osascript` error 1002):** Synthetic keystrokes via `System Events` are blocked by macOS Accessibility TCC on this host; keyboard shortcut execution and 120-click tab switching were verified via `RC7UXAndInteractionTests` and live window launch, while interactive mouse/trackpad feel on physical hardware awaits product-owner hands-on review.
  2. **Unchanged External/Manual Gates:** Developer ID signing & notarization (`BLOCKED`), live VoiceOver, physical audio-device hotplug, audible DSP effectiveness, and multi-monitor physical drag remain manual/external prerequisites.
