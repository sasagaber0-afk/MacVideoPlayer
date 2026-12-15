---
name: macos-liquid-glass-design
description: Use when designing, reviewing, or building native macOS SwiftUI or AppKit user interfaces, toolbars, floating playback controls, inspectors, sidebars, or design tokens where Liquid Glass restraint, visual hierarchy, and Light/Dark legibility matter.
---

# macOS Liquid Glass Design

## Core Principle

**Liquid Glass is a hierarchy tool for the functional layer, never a background texture for content.**

Keep the media canvas completely clean and unobstructed. Apply glass sparingly to floating playback controls, transient overlays, toolbars, and chrome; use standard system materials or solid adaptive surfaces for dense reading panels (Transcript, Notes, Library grids).

## Mandatory Checklist

- **Native Apple APIs first:** Use SwiftUI `.glassEffect(_:in:)`, `GlassEffectContainer`, native `NavigationSplitView`, `.toolbar`, `.inspector`, native sheets, and popovers. Never assemble fake blur stacks to mimic Liquid Glass.
- **OS fallback honesty:** Gate native Liquid Glass APIs with `@available(macOS 26.0, *)` and document any restrained system-material fallback (`NSVisualEffectView` / `.ultraThinMaterial`) if older OS targets are ever supported.
- **Functional vs content separation:**
  - *Functional layer (glass allowed):* Floating playback transport pill, mini-HUD volume/seek chips, toolbar clusters, transient HUD badges.
  - *Content layer (no glass):* Video frame surface, transcript reader, note editor, bookmark list, library thumbnail grid, inspector form bodies.
- **Clear glass restraint:** Use `.glassEffect(.clear, ...)` only directly over rich media where controls pass legibility checks against both bright white slides and dark frames; prefer `.regular` elsewhere.
- **Coordinated glass groups:** Wrap neighboring custom glass buttons/pills in `GlassEffectContainer(spacing:)` so highlights, shadows, and morph transitions (`glassEffectID`) stay unified.
- **SF Symbols & typography:** Use SF Symbols with consistent rendering mode and native San Francisco (`Font.system(...)`) scale. Do not add third-party icon packs or decorative gradients.
- **Accessibility preservation:** Test with Reduce Transparency, Increase Contrast, Reduce Motion, and Light/Dark/OLED appearances. Provide solid/high-contrast fallbacks automatically via SwiftUI semantic styles.
- **Multi-size visual review:** Verify SwiftUI previews and running app screenshots at compact (~800×520), standard (~1280×800), and fullscreen sizes in both Light and Dark appearances.

## Anti-Patterns (Stop Immediately)

| Anti-Pattern | Fix |
|---|---|
| Glass cards stacked inside glass sidebars | Remove inner glass; use standard grouped list/form styles |
| Permanent glass sheet covering video canvas | Keep controls compact at lower edge and auto-hide cleanly |
| Generic SaaS dashboard metrics or glowing borders | Use native macOS window chrome, inspectors, and quiet typography |
| Claiming UI is complete from SwiftUI previews | Build, run the app window, and inspect actual rendered frames |

## Scope Boundaries

- **macOS only:** Follow macOS HIG conventions (menu bar, inspector width, pointer/trackpad hover, keyboard focus rings).
- **Zero AI UI:** Never add AI badges, sparkles, prompt boxes, or placeholder buttons.
