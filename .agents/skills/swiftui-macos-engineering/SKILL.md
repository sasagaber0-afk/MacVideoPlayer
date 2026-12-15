---
name: swiftui-macos-engineering
description: Use when implementing or reviewing Swift, SwiftUI, AppKit bridges, actors, state management, module boundaries, or deterministic resource lifecycles in the MacVideoPlayer native macOS codebase.
---

# SwiftUI & macOS Engineering

## Core Principle

**Own native playback and persistence lifetimes outside SwiftUI view bodies, enforce strict concurrency boundaries, and keep feature modules decoupled.**

## Mandatory Architecture Rules

- **Feature-based modules:** Keep code organized under `App/`, `DesignSystem/`, `Domain/`, `Playback/`, `MediaServices/`, `Persistence/`, `Platform/`, and `Features/*`. Never collapse features into a giant `ContentView` or monolithic player manager.
- **Swift 6 strict concurrency:** Isolate UI state on `@MainActor`, encapsulate engine FFI/C pointers in a dedicated `actor` or serialized worker queue, and pass only `Sendable` value types (`PlaybackState`, `PlaybackEvent`, `MediaDescriptor`) across boundaries.
- **View vs Engine separation:** SwiftUI views must never import raw C/engine headers (`libmpv`, `VLCKit`) or invoke engine C functions directly. Views observe `PlaybackSession` state and send typed domain commands.
- **Deterministic lifecycle:**
  - Never allocate or tear down a native playback engine inside `NSViewRepresentable.makeNSView` or `updateNSView` on incidental layout/panel toggles.
  - Own engine sessions in an explicit lifecycle-managed coordinator; unregister observers, `CVDisplayLink`, timers, and notification tokens deterministically on close/unload/termination.
- **Off-main-thread heavy work:** Keep folder scanning, FFprobe/AVAsset metadata parsing, thumbnail extraction, waveform computation, and SQLite (`GRDB`) I/O off the main thread.
- **Typed errors & recovery:** Surface domain-typed `PlaybackError` / `PersistenceError` cases with actionable recovery suggestions (relink file, switch to software decode, reload subtitle).
- **UI testability:** Attach stable `.accessibilityIdentifier(...)` strings to every primary playback, library, and study control.
- **File & sandbox hygiene:** Always release `startAccessingSecurityScopedResource()` balanced with `defer` or tracked session scope; never assume transient URLs remain readable after app restart without stored security-scoped bookmarks.

## Common Mistakes

| Mistake | Consequence | Fix |
|---|---|---|
| Creating engine in `View.init` or `makeNSView` | Leaks engines when inspector/sidebar toggles | Inject long-lived `PlaybackSession` into `VideoSurfaceRepresentable` |
| Unchecked C callbacks mutating UI state | Data races / Swift 6 crash | Funnel engine callbacks through `AsyncStream` / actor dispatch to `@MainActor` |
| Deleting source media on library removal | Data loss | Library delete removes DB rows only; original files stay untouched |
| Adding AI abstractions or stub protocols | Violates locked scope | Zero AI interfaces or placeholders in code |
