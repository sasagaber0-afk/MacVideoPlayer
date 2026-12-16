# MacVideoPlayer `v1.0.0-rc1` (Build 13) Release Notes

**Release Candidate Status:** `COMPLETE WITH CONDITIONS` (pending Product-Owner manual QA & Apple Developer ID notarization before public distribution).  
**Target Platform:** macOS 26.0+ • Apple Silicon (`arm64`) • Native Swift 6 + SwiftUI + AppKit + Liquid Glass.  
**Playback Engine:** `libmpv v0.41.0` + FFmpeg `n9.1` (dynamic LGPL-only build, GPL disabled, TLS verification enabled, VideoToolbox hardware decoding).  
**Persistence:** SQLite + `GRDB.swift v7.12.1` (migrations `v1`–`v10`, `.mvpbak` backup/restore with `SIGKILL` recovery journal).  
**AI Scope:** Strictly Zero AI.

## Highlights Across Phases 1–12
- **Core Player & Liquid Glass UI (Phases 1–2):** Native `CAOpenGLLayer` render host, floating transport bar, Standard/Fullscreen/Theater/Minimal modes, Queue & M3U/M3U8 playlists, A-B loop, frame step, screenshot capture.
- **Audio & Subtitle Foundations + Subtitle Studio (Phases 3–4):** Multi-track audio/subtitle selection, sidecar auto-match, independent A/V delay popover, 7 built-in + custom subtitle presets, dual subtitles, and Arabic RTL/BiDi medical text normalization.
- **Video Studio & Audio Studio (Phase 5):** Real `0.5×–4.0×` zoom & pan, crop, rotation/flip, color/gamma/hue/sharpen, 10-band EQ, Speech Clarity, `dynaudnorm`, `afftdn`, `alimiter`, CoreAudio output selection.
- **Study Mode & Transcript Workspace (Phases 6–7):** Hardened UUID media identity & relinking, bookmarks, FTS5 notes, chapters, question/review markers, manual flashcards & Blind Review, watched intervals, study timer, offline TXT/SRT/VTT/ASS transcript workspace with FTS5 search, sync offset & temporary segment repeat.
- **Smart Timeline & Media Library (Phases 8–9):** Off-actor `AVAssetImageGenerator` hover thumbnails with bounded LRU cache, clustered timeline markers & `1×–8×` zoom, watched folders with cancellable recursive/incremental scanning, Grid/List views, Courses → Subjects → Lectures organization, duplicate reporting.
- **Streaming, Window Modes & Customization (Phases 10–11):** Direct HTTP/HTTPS/HLS/DASH/RTSP/NAS URL validation (`tls-verify=yes`), Floating Mini Player, Always-on-Top, Borderless mode, OLED Pure Black, 8 accent colors, 4 protected built-in Profiles, customizable shortcuts + conflict detector, media keys, Sleep Timer, manual Intro/Outro skip ranges.

## Known Conditions Before Final Public Release
1. **Apple Developer ID Signing & Notarization:** Current RC is signed with a local Apple Development certificate; Developer ID signing, notarization, and stapling require authorized Developer ID credentials.
2. **Deferred Manual Hardware/Human QA:** Gate 5 Audio Studio DSP listening & CoreAudio device hotplug, live VoiceOver walkthrough, multi-monitor physical move, and Product-Owner Study/Transcript/Library QA remain `NOT TESTED` manually.
