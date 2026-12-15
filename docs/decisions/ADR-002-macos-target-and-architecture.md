# ADR-002: macOS Deployment Target, CPU Architecture, and UI Foundation

**Status:** Proposed — Awaiting Product-Owner Approval  
**Date:** 2026-12-15  
**Phase:** Phase 0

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

1. **Minimum Deployment Target — macOS 26.0+:** Adopt **macOS 26.0** as the baseline deployment target so native Liquid Glass (`glassEffect`, `GlassEffectContainer`), modern SwiftUI window/inspector APIs, and modern Swift concurrency operate natively without maintaining fragile custom blur stacks. *(Contingency: If broader macOS 15 support is requested by the Product Owner, gate Liquid Glass with `@available(macOS 26.0, *)` and provide an honest `NSVisualEffectView`/`.ultraThinMaterial` fallback without promising Liquid Glass parity.)*
2. **Primary CPU Architecture — Apple Silicon (`arm64`):** Prioritize `arm64` builds and VideoToolbox hardware acceleration (`H.264`, `HEVC 8/10-bit`, `VP9` verified active on M1). Universal `arm64 + x86_64` binaries are deferred pending explicit Product-Owner confirmation of whether Intel Mac support is required (universal native media libraries double app bundle footprint).
3. **Native UI Foundation — SwiftUI + AppKit Hybrid with Swift 6:**
   - Primary UI, navigation, inspectors, settings, and Liquid Glass functional bars in **SwiftUI**.
   - Media canvas hosting (`CAMetalLayer`), window management, native menus, drag-and-drop hooks, and display-link/backing-scale tracking in **AppKit**.
   - Strict concurrency (`@MainActor` UI state, isolated `actor` / serialized worker for media engine and persistence).

## Consequences

- **Positive:** Native Apple ergonomics, zero Electron/Chromium memory overhead, genuine Liquid Glass functional layer, first-class VoiceOver/Reduce Transparency/Increase Contrast behavior.
- **Trade-off / PO Sign-off Required:** Excludes macOS 15 and earlier unless a fallback is explicitly authorized; Intel (`x86_64`) support requires explicit PO confirmation before Phase 12 universal packaging.
