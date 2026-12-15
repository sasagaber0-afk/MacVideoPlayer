---
name: macos-accessibility-performance
description: Use when auditing VoiceOver semantics, keyboard navigation, contrast/transparency/motion accessibility settings, main-thread responsiveness, thumbnail/transcript rendering performance, or memory/energy usage on macOS.
---

# macOS Accessibility & Performance

## Core Principle

**A Mac media app must remain effortless to navigate by keyboard or VoiceOver, readable under every system accessibility preference, and gentle on CPU, memory, and battery.**

## Accessibility Checklist

- **VoiceOver labels & hints:** Every button, slider, timeline scrubber, track picker, bookmark row, and marker must expose a meaningful `.accessibilityLabel`, `.accessibilityValue` (e.g., `"12 minutes 40 seconds of 87 minutes"`), and `.accessibilityHint` where action isn't self-evident. Tooltips (`.help`) never substitute for accessibility labels.
- **Keyboard-first control:** Every core playback and study action must be reachable via keyboard focus (`Tab`/arrow keys) and standard macOS menu commands (`⌘O`, `Space`, `⌘←`/`⌘→`, `⌘F`, `⌘B`, etc.). Verify logical focus order across player, sidebar, and inspector.
- **Visual accessibility preferences:**
  - `@Environment(\.accessibilityReduceTransparency)`: Switch floating Liquid Glass surfaces cleanly to legible opaque/high-contrast backing.
  - `@Environment(\.colorSchemeContrast)` (`.increased`): Strengthen borders, divider hairlines, and control foreground contrast over bright/dark video.
  - `@Environment(\.accessibilityReduceMotion)`: Replace animated glass morphs/slides with immediate fades or instant transitions.
- **Color-blind safety:** Never convey chapter/note/question/review marker categories by color alone; pair with distinct SF Symbols, badges, or shapes.
- **Hit targets:** Maintain comfortable macOS click targets (minimum ~28×28 pt for transport buttons, clean scrubber hit-padding).

## Performance Checklist

- **Main-thread purity:** Zero synchronous file I/O, folder enumeration, thumbnail decoding, FFprobe calls, or large SQLite queries on `@MainActor`.
- **Virtualization:** Use lazy lists/tables (`List`, `LazyVStack`, `NSTableView`) for 10,000+ transcript segments or large libraries so scrolling remains 60fps.
- **Media/thumbnail caching:** Bound decoded thumbnail caches in memory (`NSCache` with cost limits) and disk, and cancel stale hover-thumbnail tasks immediately on pointer exit.
- **Hardware decode & thermals:** Measure CPU %, GPU usage, RSS memory, and energy impact on real Apple Silicon hardware during 1080p and 4K playback; confirm VideoToolbox offload rather than silent software decoding.
