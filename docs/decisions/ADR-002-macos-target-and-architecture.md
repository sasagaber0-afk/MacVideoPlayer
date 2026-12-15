# ADR-002: macOS Deployment Target, CPU Architecture, and UI Foundation

**Status:** Accepted (Approved by Product Owner at Gate 0, 2026-12-15)  
**Date:** 2026-12-15  
**Phase:** Phase 0 → Phase 1

---

## Context

MacVideoPlayer is specified as an exceptionally polished native macOS application featuring Apple's Liquid Glass design language for functional layers, strict Swift concurrency, and reliable native playback without Electron or web wrappers.

Environment discovery on the primary development machine verified:
- **Hardware:** Apple M1 (`arm64`), 8 GB RAM
- **Operating System:** macOS 27.2.1 (`26B131`)
- **Toolchain:** Xcode 27.2 (`27B52`), `MacOSX27.2.sdk`, Swift 6.4.2
- **SDK Verification:** `SwiftUICore.swiftinterface` confirms `GlassEffectContainer`, `View.glassEffect(_:in:)`, `.glassEffectTransition(_:)`, `.glassEffectUnion(id:namespace:)`, and `.glassEffectID(_:in:)` are gated at `@available(macOS 26.0, *)`.
- **PoC Verification:** `MPVWindowPoC` compiled and ran natively with `GlassEffectContainer` + `.glassEffect(.regular, in: Capsule())` over a `CAMetalLayer` host on macOS 27.2.1.

## Decision

1. **Minimum Deployment Target — macOS 26.0+:** Approved baseline deployment target so native Liquid Glass (`glassEffect`, `GlassEffectContainer`), modern SwiftUI window/inspector APIs, and Swift 6 concurrency operate natively without fragile custom blur stacks.
2. **CPU Architecture — Apple Silicon (`arm64`) Only:** Approved `arm64`-only target for this release. Do not spend implementation time on Intel (`x86_64`) or Universal Binaries; keep build scripts and `Playback` boundaries modular enough to revisit `x86_64` in the future if needed.
3. **Native UI Foundation — SwiftUI + AppKit Hybrid with Swift 6:**
   - Primary UI, navigation, inspectors, settings, and Liquid Glass functional bars in **SwiftUI**.
   - Media canvas hosting (`CAOpenGLLayer` render host in Phase 1, abstracted behind `VideoRenderHost`), window management, native menus, drag-and-drop hooks, and backing-scale/display tracking in **AppKit**.
   - Strict concurrency (`@MainActor` UI state, isolated `actor` / serialized worker for media engine and persistence).

## Consequences

- **Positive:** Native Apple ergonomics, zero Electron/Chromium memory overhead, genuine Liquid Glass functional layer, smaller `arm64`-only dynamic engine footprint, first-class VoiceOver/Reduce Transparency/Increase Contrast behavior.
- **Trade-offs (Accepted):** Excludes macOS 15 and earlier and Intel Macs for this release.
