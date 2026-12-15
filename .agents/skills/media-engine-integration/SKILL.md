---
name: media-engine-integration
description: Use when building, wrapping, upgrading, debugging, or testing the native playback engine adapter, render surface, hardware decoding, track discovery, or engine binary packaging for MacVideoPlayer.
---

# Media Engine Integration

## Core Principle

**Every playback capability must be routed through the domain Playback Abstraction Layer, proven on real media, and honestly gated by runtime `PlaybackCapabilities`.**

## Mandatory Integration Rules

1. **Abstraction boundary:** All engine specifics live under `Playback/EngineAdapters/<Engine>/`. Expose only domain contracts (`PlaybackEngine`, `PlaybackSession`, `PlaybackState`, `PlaybackEvent`, `MediaTrack`, `SubtitleTrack`, `PlaybackCapabilities`, `PlaybackDiagnostic`, `PlaybackError`).
2. **Reproducible, pinned native binaries:** Never rely on undeclared Homebrew `/opt/homebrew` dylibs. Pin exact versions, verify architectures (`arm64` / universal if approved), check `otool -L` and `@rpath` linkage, and confirm hardened-runtime compatibility.
3. **Render-view lifecycle:**
   - Initialize the native video layer (`CAMetalLayer` / `NSOpenGLView` / engine drawable) cleanly inside a dedicated `NSView` subclass.
   - Guard against zero-size bounds during initial layout and window miniaturization.
   - Support dynamic window backing-scale changes (Retina/external display transitions).
   - Tear down render context before destroying the engine handle (`mpv_render_context_free` before `mpv_terminate_destroy`, or equivalent).
4. **Serialized command & event bridge:**
   - Run the engine event loop on a dedicated background thread or serial queue (never polling on the main thread).
   - Map engine errors, end-of-file reasons, buffering states, and property changes into typed `PlaybackEvent` streams.
5. **Honest capability & hardware decode reporting:**
   - Query active decoder state at runtime (e.g., `hwdec-current`) instead of assuming VideoToolbox is active.
   - Automatically or manually allow software decode fallback when VideoToolbox rejects a profile/codec (e.g., 10-bit edge cases or AV1 on M1).
   - Never report HDR active unless both the stream metadata and output display/layer path confirm HDR presentation.
6. **Track & filter correctness:**
   - Handle missing language tags, unknown codecs, and dynamically loaded external subtitles cleanly.
   - Validate audio/video filters (`eq`, `lavfi`, `sub-delay`) return verified status; disable unsupported controls in UI via `PlaybackCapabilities`.
7. **Repeated open/close & leak discipline:** Every adapter change must pass a multi-cycle open → play → seek → switch track → close stress check with bounded RSS memory and zero orphaned threads.
8. **License & notices inventory:** Update `docs/THIRD_PARTY_DEPENDENCIES.md` and `THIRD_PARTY_NOTICES.md` whenever engine binaries or transitive codecs change (respecting LGPL dynamic linking / source offer duties and avoiding unintentional GPL contamination).
