# MacVideoPlayer

**MacVideoPlayer** (`v1.0.0-rc8`, Build 20) is a native macOS 26+ Apple Silicon (`arm64`) video player and lecture-study workspace built with **Swift 6**, **SwiftUI + AppKit**, **Native Liquid Glass UI**, **libmpv `v0.41.0` + FFmpeg `n9.1`** (dynamic LGPL) with **VideoToolbox** hardware decoding, and **SQLite + GRDB**.

It is designed to be **local-first** with **Zero AI** inside the application—focused on smooth playback, Arabic/English bilingual study workflows, and fast native macOS ergonomics.

---

## Key Features

- **Hardware-Accelerated Playback (`libmpv v0.41.0` + `FFmpeg n9.1` + VideoToolbox):** Smooth 1080p/4K60 playback, bounded demuxer buffering, accurate seeking, A-B loops, variable speed with pitch correction, and per-media resume state.
- **Video, Audio & Subtitle Studios:**
  - Real-time zoom, pan, crop, rotation, flipping, Fit/Fill/Width/Height presets, and color adjustments.
  - Multi-band equalizer, DSP toggles, and output device selection.
  - Full subtitle styling, delay adjustment, external subtitle loading, dual subtitles, and **Arabic RTL / mixed BiDi** support.
- **Study & Transcript Workspace:**
  - Timestamped notes, bookmarks, chapters, question markers, manual flashcards, Blind Review, Review Queue, and a study timer.
  - TXT, SRT, and WebVTT transcript import/authoring, search navigation, Follow Playback, segment repeat, and persistent synchronization offset.
- **Smart Timeline & Media Library:**
  - Asynchronous thumbnail extraction with hover previews, marker overlays, and timeline zoom.
  - Folder scanning, collections, playlists, grid/list views, duplicate/identity protection, and safe media relinking.
- **Native macOS UX & Customization:**
  - Movable and resizable Liquid Glass floating playback toolbox, Theater Mode (`⌥⌘T`), Floating Mini Player, customizable keyboard shortcuts with conflict detection, and an interactive Shortcuts Guide.
  - Native multi-layer **Liquid Glass App Icon** compiled via `actool` (`Assets.car` + `AppIcon.icns`).

---

## Installation

Download the latest release from [GitHub Releases](https://github.com/sasagaber0-afk/MacVideoPlayer/releases/latest):

- **`MacVideoPlayer-1.0.0-rc8-arm64.dmg`** — Drag `MacVideoPlayer.app` into `/Applications`.
- **`MacVideoPlayer-1.0.0-rc8-arm64.zip`** — Unzip and move `MacVideoPlayer.app` into `/Applications`.

### Requirements
- **macOS 26+** on **Apple Silicon (`arm64`)**

### Gatekeeper / Ad-Hoc Signing Note
This release is currently **ad-hoc signed** (not Developer ID notarized). When installing on another Mac, macOS Gatekeeper may block the first launch. You can allow it via **System Settings → Privacy & Security**, or clear the quarantine attribute after moving it to `/Applications`:

```bash
xattr -dr com.apple.quarantine /Applications/MacVideoPlayer.app
```

---

## Building from Source

1. Build the dynamic LGPL `libmpv` + `FFmpeg` dependencies:
   ```bash
   ./Scripts/build_libmpv_lgpl.sh
   ```
2. Run the automated test suite:
   ```bash
   swift test
   ```
3. Build and package the Release `.app`, `.dmg`, and `.zip`:
   ```bash
   ./Scripts/package_app.sh
   ```

---

## Licensing & Third-Party Notices

- [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)
- [LGPL_SOURCE_OFFER.md](LGPL_SOURCE_OFFER.md)
