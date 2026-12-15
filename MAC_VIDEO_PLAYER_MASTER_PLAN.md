# MAC VIDEO PLAYER — MASTER PRODUCT PLAN & ANTIGRAVITY BUILD PROMPT

**Document type:** Product specification, architecture brief, phased implementation plan, QA/review protocol, and agent execution prompt  
**Prepared:** 15 December 2026  
**Product status:** Greenfield planning baseline; inspect the workspace before assuming it is empty  
**Current target:** macOS only  
**AI in current scope:** Explicitly excluded  
**Future platforms:** Not in this project phase; do not build them now

---

# PART I — PRODUCT NORTH STAR

## 1. The mission

Build an exceptionally polished, dependable, native macOS video player that combines the playback flexibility of a serious media engine with the refinement of a first-party Apple application and a genuinely useful lecture/study environment.

This is not a web dashboard wrapped in a desktop window. It must feel like a thoughtfully engineered Mac application: native menus, native window behavior, predictable keyboard interaction, excellent trackpad support, high-quality typography, restrained motion, accessibility, and careful use of Apple's Liquid Glass design language.

The application must support two equally intentional experiences:

1. **Watch:** Open a video quickly and enjoy a fast, unobtrusive, reliable player.
2. **Study:** Turn a recording into an organized learning workspace with chapters, transcript, notes, bookmarks, repeat tools, and review markers.

The product principle is:

> **Simple at first glance. Deep when you need it. Reliable all the time.**

The feature set in this document is intentionally broad. Do not silently remove, merge away, or forget any listed feature. Implement the features in controlled stages, with a hard quality gate between stages.

## 2. Locked product decisions

These decisions are binding unless the product owner explicitly changes them.

| Decision | Locked direction |
|---|---|
| Current platform | macOS only |
| Current build | Native Mac desktop application |
| Windows | Out of scope for now |
| Android / iOS | Out of scope for now |
| AI | No AI features, no AI UI, no model/API integration in the current product scope |
| Future AI | May be considered later through a separately approved feature phase; do not implement now |
| Product scope | All non-AI features in this document remain in scope, staged over time |
| Visual direction | Premium Apple-inspired Liquid Glass, implemented with native Apple frameworks where available |
| Product quality | Reliability and usability before feature count or decorative effects |
| Delivery | Native macOS app, with a properly signed/notarized distribution plan where possible |
| Development method | One phase at a time; finish, test, review, document, and obtain approval before starting the next phase |

### Important interpretation of “all features”

“All features” means every non-AI capability in this document must remain on the product roadmap and be accounted for in requirements traceability. It does **not** mean shipping every capability in the first release or placing every control on the main screen.

AI features are explicitly excluded from implementation. Do not add transcription models, AI summaries, generated chapters, generated questions, semantic search, AI chat, API-key settings, AI providers, or AI placeholders in the UI. Keep ordinary playback and all manual study tools fully functional without network access.

## 3. Product quality priorities

Use this priority order when trade-offs are necessary:

1. Correct and reliable playback.
2. Native Mac quality and responsive interaction.
3. Data integrity for notes, bookmarks, progress, and library records.
4. Accurate subtitle rendering, especially Arabic RTL and mixed Arabic-English.
5. Performance, thermals, memory use, and battery efficiency.
6. Complete and discoverable study workflows.
7. Advanced customization.
8. Decorative polish.

A visual feature must never be allowed to destabilize playback or obscure the video.

---

# PART II — DESIGN DIRECTION: PREMIUM APPLE LIQUID GLASS

## 4. Visual direction

The intended visual language is a premium interpretation of Apple's modern media-player experience, using the platform's real materials and interaction conventions rather than a superficial imitation.

Target qualities:

- Refined, quiet, confident, and tactile.
- Visually light controls floating over a focused media surface.
- Clear distinction between content and controls.
- Depth created by layering, translucency, and subtle elevation—not by stacking many cards.
- Minimal visual noise.
- Strong typography and intentional spacing.
- Fluid, restrained transitions.
- Consistent SF Symbols usage.
- High contrast and legibility in both Light and Dark appearances.
- Native-feeling window chrome, toolbars, menus, popovers, sheets, and keyboard behavior.

Do not create a generic “AI-generated SaaS dashboard.” Do not use random gradients, excessive rounded cards, decorative blobs, fake glass, arbitrary icon packs, or excessive glowing borders.

## 5. Liquid Glass implementation rules

Use Apple's native SwiftUI/AppKit materials and controls wherever available. Evaluate the current macOS SDK and use supported native APIs such as `glassEffect`, `GlassEffectContainer`, native toolbars, sidebars, popovers, and system materials where appropriate.

**The glass treatment is a hierarchy tool, not a background texture.**

- Use Liquid Glass for the functional layer: navigation, floating playback controls, toolbars, inspectors, and transient controls over media.
- Keep the actual video/content plane visually clean. Do not put a glass panel over the entire video surface.
- Use standard system materials or solid surfaces for content areas and dense reading panels.
- Use the clear glass variant only over visually rich backgrounds where controls remain legible.
- Avoid applying glass to every card, row, label, and panel.
- Prefer native controls that automatically adopt system behavior over hand-built replicas.
- Use a `GlassEffectContainer` when several nearby custom glass elements need coordinated rendering or morphing, after verifying the effect and performance.
- Preserve user accessibility settings, increased contrast, reduced transparency, and reduced motion.
- Never simulate the Apple glass look with a permanent blur overlay if a native API is available.
- On OS versions without native Liquid Glass APIs, use a deliberately restrained native-material fallback. Do not promise pixel-identical Liquid Glass on unsupported OS versions.

Apple's guidance explicitly separates the Liquid Glass functional layer from the content layer and recommends using glass sparingly. Follow that guidance even though the product is intentionally glass-forward.

## 6. Recommended visual composition

### Main player window

- Native Mac window with a clean title/toolbar area.
- Main media canvas receives the majority of attention.
- Controls form a floating, compact, translucent control cluster near the lower media edge when visible.
- Timeline is precise, easy to scrub, and not visually bulky.
- Sidebar and inspector are optional and resizable.
- Panels can be shown or hidden without losing the current playback session.
- The default view is calm and uncluttered.

### Library window/state

- A native-feeling sidebar for Library, Continue Watching, Recently Played, Favorites, Playlists, and user-created Collections.
- A content area with Grid/List modes, search, sorting, and filters.
- Clear file availability states and scan progress.
- No unnecessary dashboard metrics.

### Study workspace

- Video remains the primary anchor.
- Transcript, Notes, Chapters, and Bookmarks are contextual panels.
- The user can show one or more panels without overwhelming the window.
- Notes and transcript are optimized for reading, not glass decoration.
- The selected transcript sentence follows the video without aggressive auto-scrolling.

### Advanced studios

Subtitle Studio, Audio Studio, and Video Studio should feel like focused professional inspectors. Organize settings into clear groups, preview changes immediately where possible, and offer reset-to-default actions.

## 7. Design system deliverables

Create and maintain:

- Color and semantic color tokens.
- Typography scale using native system fonts by default.
- Spacing scale.
- Corner-radius scale.
- Elevation and material rules.
- Animation and transition rules.
- Icon rules using SF Symbols.
- Control sizing and hit-area rules.
- Light/Dark appearance rules.
- Accessibility rules.
- Empty, loading, disabled, warning, and error states.

Use native system fonts and SF Symbols first. Custom fonts may be offered for subtitle rendering, but do not bundle fonts without checking license, file size, shaping support, and redistribution rights.

Before implementing the full interface, produce high-quality SwiftUI previews for the main player, library, study workspace, and subtitle inspector. Review them at multiple window sizes and in both appearances. Visual previews are not a substitute for a running app or functional tests.

---

# PART III — TECHNICAL ARCHITECTURE

## 8. Recommended application technology

### Primary direction

Build a native macOS application with:

- **Swift** using strict concurrency practices.
- **SwiftUI** for the primary interface.
- **AppKit** where mature Mac-specific capabilities or fine control are required.
- **Xcode** as the primary build and debugging environment.
- **Swift Package Manager** for dependencies where appropriate.
- **SQLite** for durable local application data.
- A media-engine adapter layer so the UI and study features do not depend directly on a specific playback engine.

Do not use Electron, React, a web view, or a browser-based player as the primary application architecture. The target is a native Mac product.

### macOS deployment target

The visual target assumes a macOS release that supports Apple's native Liquid Glass APIs. During Phase 0, confirm the user's actual deployment and distribution requirements. The recommended initial target is **macOS 26 or later** if native Liquid Glass is a hard requirement for the baseline experience.

If broader compatibility is required, document the exact fallback behavior and test it. Never imitate a missing system feature with a fragile custom blur stack and claim it is native Liquid Glass.

### CPU architectures

Prioritize Apple Silicon. In Phase 0, determine whether Intel Mac support is required and whether every selected native media dependency can be distributed for the required architectures. Do not let an unverified universal-binary assumption leak into the release plan.

## 9. Playback-engine decision: a mandatory feasibility spike

Playback quality and format coverage depend heavily on the selected engine. Do not choose an engine solely because its marketing page lists many formats.

Evaluate at least these candidates:

### Candidate A — libmpv / mpv (preferred candidate)

Why it is a strong candidate:
- Broad support for containers, codecs, subtitle formats, and media sources.
- A command/property/event model suited to a custom player interface.
- Hardware decoding options including VideoToolbox on macOS when compatible with the codec and render path.
- A render API and macOS-specific output paths that can be evaluated for embedding.

Risks to validate:
- Embedding the renderer cleanly inside a SwiftUI/AppKit view hierarchy.
- Rendering API and GPU compatibility on current macOS releases.
- VideoToolbox behavior for each codec/profile/bit depth.
- Audio output integration and track management.
- Subtitle styling and Arabic shaping/bidirectional behavior.
- Build reproducibility for a signed, notarized Mac application.
- Licensing for mpv and every enabled FFmpeg/library component.
- Maintenance of any Swift wrapper or binary distribution used.

**Do not assume that MPVKit is a production-ready official integration.** Its public repository describes itself as mainly suitable for learning and says it is not maintained frequently; it also notes that its Metal support is not officially supported. Investigate its present state, but do not adopt it blindly. Prefer a reproducible, pinned, audited native build of the required libraries or another integration with a demonstrated maintenance story.

### Candidate B — VLCKit / libVLC

Evaluate as a serious alternative because it is designed for media playback on macOS and documents support beyond the basic QuickTime/AVFoundation path, including streaming and additional subtitle/media flexibility.

Validate:
- Current macOS packaging and build instructions.
- Swift integration quality.
- Actual release and maintenance cadence.
- Native rendering and custom-view integration.
- Track selection, subtitle styling, seeking accuracy, and hardware decode.
- Binary size and startup cost.
- LGPL obligations and redistribution requirements.

Do not rely only on older CocoaPods-era instructions; verify the current supported integration route.

### Candidate C — AVFoundation / AVKit

Use Apple's native media frameworks where they are the right technical choice, including media inspection and native playback capabilities.

AVPlayer supports file-based media and HLS and can be presented with AVKit or a custom AVPlayerLayer. However, do not assume it alone satisfies the product's broad-format, advanced-subtitle, and specialized playback requirements.

### Required decision output

Create a playback-engine comparison report covering:

- Representative file coverage.
- Codec/profile/bit-depth results.
- Embedded and external subtitle behavior.
- ASS/SSA support.
- Arabic RTL and mixed-direction subtitle correctness.
- Multiple audio/subtitle track selection.
- Accurate seek and frame stepping.
- Hardware decoding and software fallback.
- 4K/high-frame-rate playback where hardware allows.
- HDR detection/rendering behavior where supported.
- HLS, DASH, and network protocols.
- macOS integration quality.
- Memory, CPU, startup, battery, and thermal behavior.
- Binary size and packaging.
- Licensing, patents, and redistribution constraints.
- Maintenance health and update process.

Build a working proof of concept for at least the leading candidate and the alternative that appears most viable. Test real media, not only synthetic demos.

**No full product implementation may begin until the product owner approves the engine decision and the feasibility report.**

## 10. Playback abstraction

Define a stable domain-facing playback contract. The UI must never call raw libmpv/libVLC/AVPlayer APIs directly.

Suggested interfaces (names are illustrative; improve them as needed):

- `PlaybackEngine`
- `PlaybackSession`
- `PlaybackEvent`
- `PlaybackState`
- `MediaDescriptor`
- `MediaTrack`
- `SubtitleTrack`
- `PlaybackCapabilities`
- `PlaybackDiagnostic`
- `PlaybackError`

The contract should support, when the chosen engine provides the capability:

- Initialize / shutdown.
- Load / unload media.
- Play / pause / toggle.
- Seek accurately and seek approximately where appropriate.
- Current time and duration.
- Playback speed and pitch behavior.
- Volume and mute.
- Audio track selection.
- Subtitle track selection.
- Load/remove external subtitles.
- Subtitle delay and styling controls supported by the engine.
- Audio delay.
- Video adjustments.
- Frame stepping.
- Chapter discovery.
- Playback events.
- End-of-file and errors.
- Track discovery.
- Capability reporting.
- Diagnostic information.

### Capability-based UI

Every engine reports what it can really do on the current device and for the current media. The UI must:
- Show supported features.
- Disable unsupported features with a useful explanation when appropriate.
- Avoid showing controls that can never work.
- Never claim hardware decoding, HDR, or a specific protocol is active without evidence.
- Offer software decoding fallback where the engine supports it.

### Lifecycle and concurrency

- Own the playback engine in a dedicated, explicit session object/service.
- Do not tie native player initialization and destruction to incidental SwiftUI view reconstruction.
- Avoid repeated native-engine creation when panels open/close or views redraw.
- Serialize commands in a predictable way.
- Use actors or another disciplined concurrency boundary for engine interaction.
- Keep expensive file scanning, metadata reads, thumbnail extraction, and database work off the main thread.
- Ensure callbacks and observers are removed on shutdown.
- Handle app backgrounding, window closing, media replacement, and application termination safely.

## 11. Suggested project structure

Use feature modules with explicit boundaries. A possible structure:

```text
MacVideoPlayer/
├── App/
│   ├── ApplicationEntry.swift
│   ├── AppLifecycle/
│   ├── Commands/
│   └── WindowManagement/
├── DesignSystem/
│   ├── Tokens/
│   ├── Components/
│   ├── Materials/
│   ├── Typography/
│   ├── Motion/
│   └── Accessibility/
├── Features/
│   ├── Player/
│   ├── Library/
│   ├── Playlist/
│   ├── SubtitleStudio/
│   ├── AudioStudio/
│   ├── VideoStudio/
│   ├── StudyWorkspace/
│   ├── Transcript/
│   ├── SmartTimeline/
│   ├── Settings/
│   └── BackupRestore/
├── Domain/
│   ├── Models/
│   ├── Protocols/
│   ├── UseCases/
│   └── Errors/
├── Playback/
│   ├── Abstractions/
│   ├── EngineAdapters/
│   ├── Rendering/
│   ├── Tracks/
│   └── Diagnostics/
├── MediaServices/
│   ├── FileAccess/
│   ├── Metadata/
│   ├── Thumbnailing/
│   ├── SubtitleMatching/
│   ├── Streaming/
│   └── Waveform/
├── Persistence/
│   ├── Database/
│   ├── Migrations/
│   ├── Repositories/
│   └── Backups/
├── Platform/
│   ├── Menus/
│   ├── Keyboard/
│   ├── MediaKeys/
│   ├── Notifications/
│   ├── PictureInPicture/
│   └── FileAssociations/
├── Resources/
├── Tests/
└── docs/
```

This is a guide, not a mandate to create empty folders. Build only the structure needed for implemented features. Keep feature-specific code together and avoid one giant `ContentView` or one giant playback manager.

## 12. Data architecture

Use a local-first persistent store. SQLite is recommended because the product has related entities, indexing, migrations, and a need for robust backup/restore.

Evaluate **GRDB.swift** as the preferred Swift SQLite toolkit. It is an actively maintained Swift package with macOS compatibility and a documented MIT license; verify the current release and Swift/Xcode compatibility before pinning it.

Use a migration-managed schema. Candidate entities:

- `MediaItem`
- `MediaLocation`
- `MediaMetadata`
- `PlaybackHistory`
- `ResumePosition`
- `Playlist`
- `PlaylistEntry`
- `Collection`
- `CollectionItem`
- `Chapter`
- `Bookmark`
- `StudyNote`
- `StudySession`
- `TranscriptDocument`
- `TranscriptSegment`
- `QuestionMarker`
- `Flashcard` (manual front/back content, tags, linked media timestamp/transcript segment, review state)
- `ReviewQueueItem` (user-controlled status and scheduling metadata; no AI-generated recommendations)
- `ABLoopPreset`
- `SubtitlePreference`
- `AudioPreference`
- `VideoPreference`
- `PlaybackProfile`
- `StudyProfile`
- `UserSetting`
- `ThumbnailCacheEntry`

Requirements:
- Stable IDs independent of file paths.
- Foreign-key integrity.
- Explicit migrations.
- Transactions for multi-record operations.
- Indexes for library search and timestamp queries.
- Safe writes and crash recovery.
- Export/import and backup/restore.
- No loss of notes, bookmarks, or progress during app upgrades.
- Handle files moved or renamed with a relinking workflow.
- Do not delete the user's original media when removing a library record.
- Store security-scoped bookmark data where required by the Mac sandbox/file-access model.

Direct file opening must work even if the user never imports the file into the library.

## 13. Media-file and storage strategy

- Use native file import/open panels and drag-and-drop.
- Respect sandbox access and security-scoped URLs if the app is sandboxed.
- Do not assume a file URL remains permanently accessible after the security scope ends.
- Persist durable access in a documented, user-approved way.
- Support removable drives and network locations with unavailable/offline states.
- Do not copy large video files into the app container by default.
- Cache thumbnails and generated auxiliary data separately from originals.
- Allow the user to choose cache location and clear caches safely.

---

# PART IV — COMPLETE NON-AI FEATURE REQUIREMENTS

All features below must be represented in the requirements tracker and assigned to a phase. Some are conditional on engine, operating system, or hardware capabilities; those constraints must be documented honestly.

## 14. Core playback

### Media formats and containers to validate

MP4, MKV, MOV, AVI, WebM, MPEG/MPG, TS, MTS/M2TS, FLV, WMV, and other formats exposed by the selected engine.

### Video codecs to validate

H.264/AVC, H.265/HEVC, AV1, VP8, VP9, MPEG-2, and other codecs actually built into the selected engine.

### Audio codecs to validate

AAC, MP3, FLAC, WAV, Opus, AC3, DTS, and other engine-supported formats.

Do not publish a blanket compatibility claim without a tested media matrix. Container support does not guarantee codec/profile/bit-depth support.

### Core controls

- Open file and Open With integration where supported.
- Drag-and-drop media.
- Play, pause, toggle.
- Seek forward/backward by configurable intervals.
- Precise timeline seeking.
- Frame-by-frame stepping, where supported.
- Previous/next item.
- Playback queue and playlists.
- Playback speed presets and custom speed.
- Volume, mute, audio track selection.
- Subtitle enable/disable and track selection.
- Fullscreen and native window modes.
- Remaining-time and elapsed-time display.
- Resume, restart, and remember last position.
- Screenshot capture.
- Repeat and shuffle.
- A-B loop.
- Sleep timer.
- Playback diagnostics and clear error explanations.

### Playback quality

- Hardware decoding when truly supported and verified.
- Software decoding fallback.
- Accurate seeking where the engine permits it.
- 4K and high-frame-rate playback where hardware and codec permit.
- HDR detection and correct presentation where supported; do not fake HDR.
- Robust audio/video synchronization.
- Memory and resource cleanup.
- Recovery from unsupported or corrupt media with actionable messages.

### Playlists and subtitle files

Evaluate M3U/M3U8 playlists and external SRT, VTT, ASS/SSA subtitles. Embedded subtitles and multiple tracks must be tested.

## 15. Subtitle Studio

This is a signature feature and must receive dedicated QA.

### Supported subtitle sources/formats

- Embedded subtitle tracks.
- External SRT.
- WebVTT/VTT.
- ASS/SSA.
- Other formats supported by the selected engine.

### Controls

- Enable/disable subtitles.
- Select track.
- Load/unload external subtitle.
- Subtitle delay/synchronization.
- Font family, size, weight, color.
- Outline, shadow, background and opacity.
- Position and margins.
- Alignment and line spacing.
- Maximum line width.
- Reset to default.
- Save presets.
- Remember preferences per video and per profile.
- Automatic matching of likely sidecar subtitle files, with user override.
- Dual subtitle display when engine rendering permits it.
- Independent style settings for two tracks when technically possible.
- Subtitle preview and live changes.
- Soft subtitles remain separate from video frames; do not burn them into the source.

### Arabic and bilingual correctness — release blocker

Test real examples containing:
- Arabic RTL text.
- English LTR text.
- Arabic with English medical terminology.
- Latin abbreviations inside Arabic sentences.
- Numbers, parentheses, punctuation, slashes, and units.
- Multiple subtitle lines and mixed-direction line fragments.

Validate shaping, ligatures, bidirectional ordering, punctuation, number placement, alignment, line wrapping, font fallback, and baseline/line-height behavior.

Do not assume `.environment(.layoutDirection, .rightToLeft)` or CSS-style right alignment solves bidirectional text. The engine's subtitle renderer, shaping libraries, selected font, and actual output must be validated. If the chosen engine cannot render the required Arabic cases correctly, resolve the issue or revisit the engine decision before calling Subtitle Studio complete.

### Presets

- Arabic Lecture.
- English Lecture.
- Arabic + English.
- Medical Lecture.
- Large Text.
- High Contrast.
- Minimal.

## 16. Audio Studio

- Select embedded audio track.
- Audio delay/synchronization.
- Volume and mute.
- Output device selection where available.
- Stereo/mono options where supported.
- Equalizer and custom EQ presets.
- Speech clarity enhancement only if implemented with a documented DSP method.
- Loudness/volume normalization where supported.
- Pitch-preserving speed adjustment where supported.
- Optional noise reduction if technically sound and not disruptive.
- Remember settings per video/profile.

Do not create decorative EQ sliders that are disconnected from the playback engine. Explain when a filter is unavailable or has a performance cost.

Suggested profiles: Standard, Speech, Lecture, Headphones, Custom.

## 17. Video Studio

- Brightness.
- Contrast.
- Saturation.
- Gamma.
- Hue.
- Sharpness, only if the engine offers a genuine supported filter.
- Zoom and pan.
- Aspect-ratio choices.
- Rotation.
- Crop.
- Flip, where supported.
- Screenshot capture.
- Reset to original.
- Per-video and per-profile preferences.

Suggested profiles: Standard, Lecture, Dark, High Contrast, Presentation, Custom.

**Medical-use boundary:** These are convenience/display adjustments only. They are not validated diagnostic image processing and must never be marketed or labeled as a diagnostic tool. Preserve a one-action return to original playback and never alter source files silently.

## 18. Study Mode

Study Mode must convert the player into a practical lecture workspace without turning ordinary playback into a complicated process.

### Study controls

- Study Mode toggle.
- Distraction-free and focus layouts.
- Study session timer and elapsed study duration.
- Lecture progress.
- Resume last study position.
- Configurable speed presets.
- A-B loop.
- Sentence/short-segment repeat where timestamp data supports it.
- Frame-by-frame navigation where supported.
- Quick bookmark.
- Timestamped note.
- Manual question marker.
- Watched-segment state and review queue.
- **Blind Review mode** for user-authored questions/flashcards: allow prompts or answers to remain concealed until the user chooses to reveal them; keep this mode configurable and never generate the underlying content automatically.
- **Manual flashcard creation from the current timestamp** or a selected transcript segment, with user-authored front/back content, tags, and a link back to the relevant video moment.

### Notes

- Add at current timestamp.
- Edit/delete.
- Search and filter.
- Categories, tags, and color labels.
- Jump to timestamp.
- Copy note text.
- Export notes.
- Optional note links to chapter/bookmark/transcript segment.
- Preserve notes if a file is moved or renamed after relinking.

### Bookmarks

- Timestamp.
- Title.
- Description.
- Category/color.
- Search.
- Edit/delete.
- Jump to time.
- Export.

### Chapters and markers

- Read embedded chapters when available.
- Create, rename, reorder, and delete user chapters.
- Add manual question markers.
- Add review/important markers.
- Jump directly to any marker.

### Study organization

Support user-configurable groups such as Courses → Subjects → Lectures, but do not hardcode a medical curriculum. Example categories may include Internal Medicine, Cardiology, Gastroenterology, Nephrology, and Neurology; all labels and hierarchy must remain editable.

## 19. Transcript workspace — manual/imported only in current scope

Implement a transcript reader and synchronization layer, but do not implement automatic AI transcription.

Support:
- Import transcript files where practical (TXT, SRT, VTT, and supported timed-text sources).
- Manually create/edit transcript segments where appropriate.
- Timestamped segments.
- Current segment highlighting.
- Click a segment to seek.
- Search transcript text.
- Navigate results.
- Copy selected text.
- Add a bookmark or note from a segment.
- Keep transcript data independent of the original media file.
- Efficient handling of long transcripts.
- Optional user-controlled synchronization offset.

Do not invent transcript content. Show an honest empty state when no transcript has been imported or created.

## 20. Smart Timeline

Build an extensible timeline with:
- Accurate seek interaction.
- Hover preview thumbnails.
- Timeline thumbnails cached efficiently.
- Chapter markers.
- Bookmark markers.
- Note markers.
- Manual question markers.
- Review/important markers.
- A-B loop range visualization.
- Timeline zoom or fine-seek mode.
- Optional audio waveform when feasible.
- Marker visibility filters.
- Good behavior on very long videos.

Keep the default timeline visually simple. Let users enable advanced marker layers and waveform views when needed.

## 21. Media Library

Opening a file directly must not require library import. Library indexing is optional and user-controlled.

Features:
- Add/remove watched folders.
- Scan/rescan folders.
- Grid and list views.
- Search.
- Filters and sorting.
- Favorites.
- Recently played.
- Continue Watching.
- Playback history.
- User-created collections.
- Playlists and queue.
- Basic metadata (title, duration, resolution, codecs where available, file location, last played).
- Thumbnails.
- File availability/offline states.
- Duplicate detection/reporting (do not delete automatically).
- External drives and removable media.
- Large-library performance.
- Do not delete original files when removing library entries.

Support choosing thumbnail quality/cache behavior and clearing caches.

## 22. Smart media behavior and quality of life

- Remember playback position.
- Remember audio track per video.
- Remember subtitle track and styling per video.
- Remember playback speed per profile.
- Remember zoom/aspect/video adjustments per video.
- Auto-load matching external subtitle files, with clear manual override.
- Drag-and-drop files and folders where supported.
- Open With and file associations where supported and properly registered.
- Queue management.
- Sleep timer.
- Manual skip-intro/skip-outro markers or intervals.
- Playlist repeat and shuffle.
- Keyboard-shortcut reference sheet.
- Corrupt/unsupported file detection and meaningful diagnostics.
- Backup/restore.
- No ads.
- No mandatory account.
- No mandatory cloud.
- Offline local playback.
- Optional portable-data-location mode only if compatible with macOS conventions, security, and sandboxing; do not call an ordinary macOS app bundle “portable” without explaining the behavior.

## 23. Window and playback modes

Implement and validate where appropriate:
- Standard windowed player.
- Fullscreen.
- Theater/focused viewing layout.
- Minimal player layout.
- Compact/mini player.
- Picture-in-Picture using native macOS capabilities where feasible.
- Always-on-top window behavior where appropriate.
- Borderless presentation mode where appropriate.
- Resizable sidebar and inspector.
- External-display behavior and correct fullscreen handling.

Avoid unnecessary custom window chrome that breaks standard Mac controls or accessibility.

## 24. Customization and profiles

### Appearance

- Light.
- Dark.
- System.
- OLED/pure-black option if visually and technically useful.
- Accent color customization.
- Native-material fallback preferences where supported.

### Layouts

- Standard Player.
- Minimal Player.
- Theater.
- Study Workspace.
- Compact.
- Fullscreen.
- Mini Player.
- Picture-in-Picture.

### Input

- Customizable in-app keyboard shortcuts.
- Optional global shortcuts only with explicit user choice.
- Mouse/trackpad gestures.
- Scroll-wheel behavior.
- Media keys.
- Configurable seek intervals.
- Optional controller support if feasible and tested.
- A discoverable shortcuts panel.

### Profiles

- Cinema.
- Lecture.
- Medical Study.
- Minimal.
- Custom.

Profiles may store playback speed, subtitle appearance, audio settings, video settings, panel layout, and other relevant preferences. Profiles must not overwrite unrelated per-video study data.

## 25. Streaming and network media

Evaluate and support the following where the chosen engine genuinely supports them:
- Direct HTTP/HTTPS media URLs.
- HLS.
- MPEG-DASH.
- RTSP where feasible.
- Supported network streams.
- NAS/network folders.
- External drives.
- Stream subtitles and external subtitle loading where supported.

Clearly distinguish direct media URLs and supported stream protocols from arbitrary websites, authenticated services, and DRM-protected services. Do not claim universal website playback. Do not bypass DRM, login, or access restrictions.

Network playback must handle buffering, reconnect/error states, changing network availability, and user cancellation.

## 26. AI exclusion and future boundary

The current product must contain **zero AI features**.

Do not implement:
- Automatic transcription.
- Automatic chapter generation.
- AI summaries.
- AI-generated questions.
- AI-generated flashcards.
- Semantic search.
- LLM chat.
- AI term explanations.
- AI provider settings.
- Model downloads.
- API-key management.
- Cloud AI upload flows.

Manual transcripts, user-authored chapters, bookmarks, question markers, notes, and flashcards are allowed and are part of the current product.

Future AI may be evaluated in a separate, explicitly approved roadmap. For now, preserve clean boundaries between imported/manual study data and playback data; do not create unused AI abstractions or placeholder controls.

---

# PART V — LIBRARIES, FRAMEWORKS, AND ENGINEERING TOOLS

## 27. Apple-native frameworks — preferred before third-party UI kits

Use the system frameworks for the capabilities they are designed to provide:

| Framework | Intended use |
|---|---|
| SwiftUI | Main interface, navigation, panels, settings, previews |
| AppKit | Mac windowing, menus, native view integration, advanced Mac behavior |
| AVFoundation | Media metadata/asset inspection and native media capabilities where suitable |
| AVKit | Native playback presentation and native player-related behavior where appropriate |
| CoreMedia / CoreVideo | Media timing and video primitives as needed |
| VideoToolbox | Hardware video decoding/encoding capabilities where relevant |
| CoreAudio / AudioToolbox | Audio-device and processing integration where needed |
| Metal | Rendering/compute integration if proven necessary and compatible with the chosen engine |
| UniformTypeIdentifiers | File-type handling and document/open panels |
| QuickLook | Native previews where appropriate |
| XCTest / Swift Testing | Automated tests |

Do not add a third-party visual component kit merely to obtain a glass look. Native SwiftUI and AppKit are the preferred UI foundation.

## 28. Recommended third-party packages and tools

These are candidates, not automatic dependencies. Before adding any package, inspect its current maintenance state, supported macOS/Xcode/Swift versions, license, transitive dependencies, security posture, and binary impact. Pin versions and document why the dependency exists.

| Package/tool | URL | Purpose | Policy |
|---|---|---|---|
| GRDB.swift | https://github.com/groue/GRDB.swift | SQLite access, migrations, observation, persistence | Preferred database candidate; verify current Swift/Xcode compatibility |
| Sparkle | https://github.com/sparkle-project/Sparkle | macOS app updates | Use for release updates if distribution plan needs it; follow signing/notarization guidance |
| KeyboardShortcuts | https://github.com/sindresorhus/KeyboardShortcuts | User-configurable global hotkeys | Optional; only for explicitly user-enabled global shortcuts. In-app shortcuts should use native Commands first |
| swift-snapshot-testing | https://github.com/pointfreeco/swift-snapshot-testing | UI and data snapshot regression tests | Test dependency only; do not treat snapshots as a substitute for interaction tests |
| SwiftLint | https://github.com/realm/SwiftLint | Swift linting | Development tool; configure rules intentionally rather than blindly adopting every default |
| SwiftFormat | https://github.com/nicklockwood/SwiftFormat | Swift formatting | Development tool; pin and document formatting configuration |
| libmpv / mpv | https://github.com/mpv-player/mpv | Primary media-engine candidate | Must pass feasibility, packaging, and license review |
| mpv examples | https://github.com/mpv-player/mpv-examples | Official-style embedding/rendering examples | Use as technical reference; verify current macOS-relevant path |
| VLCKit | https://code.videolan.org/videolan/VLCKit | Alternative media-engine candidate | Evaluate; do not add alongside libmpv without a demonstrated need |

### Dependency restraint

- Avoid adding multiple packages that solve the same problem.
- Do not install a large third-party UI kit to imitate Apple controls.
- Prefer SF Symbols and native controls over an icon package.
- Avoid `ViewInspector` or other brittle testing dependencies unless a concrete coverage gap justifies them.
- Do not add analytics, crash reporting, telemetry, or external services without a separate privacy decision.
- Maintain `THIRD_PARTY_NOTICES.md` and a dependency/license inventory.

## 29. Skills Antigravity must create and use

Antigravity supports directory-based Agent Skills with a `SKILL.md` file and optional references/scripts. Create project-scoped skills under `.agents/skills/` so they live with the repository.

Create these focused skills. Keep each main `SKILL.md` concise, with deeper references in a `references/` folder.

### Skill 1 — `macos-liquid-glass-design`

**Purpose:** Design and review high-quality native macOS interfaces using SwiftUI, AppKit, Human Interface Guidelines, and Liquid Glass.

Must enforce:
- Native Mac visual language and interaction conventions.
- Correct separation between functional glass layer and content layer.
- Restraint; no glass on every surface.
- Native toolbars, menus, sidebars, panels, sheets, and popovers.
- SF Symbols and native typography.
- Excellent light/dark appearances.
- Accessibility, contrast, reduce-transparency, and reduce-motion behavior.
- No generic SaaS/AI dashboard styling.
- Preview and review at several window sizes.

### Skill 2 — `swiftui-macos-engineering`

**Purpose:** Implement robust, maintainable macOS software with Swift, SwiftUI, AppKit, Swift concurrency, and testable architecture.

Must enforce:
- Feature-based modular architecture.
- Small, focused views and models.
- Explicit state ownership.
- Safe AppKit bridges.
- Main-thread correctness.
- Actor/concurrency discipline.
- Lifecycle-safe native resources.
- Typed errors and dependency boundaries.
- Accessibility identifiers for UI tests.
- No giant view files or hidden side effects.

### Skill 3 — `media-engine-integration`

**Purpose:** Integrate and maintain the selected native media engine on macOS.

Must enforce:
- Work through the Playback Abstraction Layer.
- Reproducible pinned native builds.
- Correct render-view lifecycle.
- Safe command/event/property bridging.
- Track discovery and capability reporting.
- Hardware-decode verification and fallback.
- Media unload and shutdown cleanup.
- Accurate error propagation and diagnostics.
- Real media-corpus testing.
- License and redistribution inventory.

### Skill 4 — `subtitle-bidi-qa`

**Purpose:** Validate subtitle formats, timing, Arabic RTL, English LTR, and mixed-direction text.

Must enforce:
- Real SRT/VTT/ASS test files.
- Arabic shaping and bidi tests.
- Medical terminology and Latin abbreviations.
- Numbers, punctuation, parentheses, units, and mixed scripts.
- Font fallback and line wrapping.
- Dual-subtitle layout tests where supported.
- Screenshots plus human visual review.
- Platform/engine-specific known limitations.

### Skill 5 — `media-player-qa`

**Purpose:** Run functional, regression, performance, and reliability validation for a desktop media player.

Must enforce:
- Test matrix by container, codec, subtitle, audio, and engine capability.
- Open/play/pause/seek/repeat/speed/track-change scenarios.
- Long playback and repeated open/close tests.
- Library scan and large-library tests.
- Database integrity and migration tests.
- Memory/CPU/thermal observations.
- Reproducible bug reports.
- Explicit pass/fail/block status; never invent test results.

### Skill 6 — `macos-release-engineering`

**Purpose:** Prepare, sign, package, notarize, update, and verify a Mac application release.

Must enforce:
- Release configuration and entitlements review.
- Hardened runtime and code-signing checks.
- Notarization/stapling verification where applicable.
- DMG/ZIP packaging and clean-install tests.
- Sparkle update signature validation if used.
- Dependency inclusion and license notices.
- Fresh-user-machine install test.
- Versioning and rollback/recovery notes.

### Skill 7 — `macos-accessibility-performance`

**Purpose:** Review native Mac accessibility, responsiveness, rendering cost, and resource use.

Must enforce:
- VoiceOver labels and control semantics.
- Keyboard navigation and focus order.
- Increased contrast and reduced transparency.
- Reduced motion.
- Dynamic text/layout resilience.
- No main-thread file/media work.
- Efficient thumbnail/transcript rendering.
- Memory cleanup and observer lifecycle checks.
- Real device performance measurements.

### Skills installation rules

- Create all project skills in `.agents/skills/<skill-name>/SKILL.md`.
- Each `SKILL.md` must begin with valid YAML frontmatter containing `name` and a clear `description`.
- Add references only where they materially improve repeatability.
- Do not copy untrusted third-party skill code without reviewing its source and license.
- Use these project-specific skills as the source of truth for this product.
- The master prompt and root project rules must state that these skills should be consulted for relevant tasks.

---

# PART VI — PHASED IMPLEMENTATION PLAN AND HARD QUALITY GATES

## 30. Non-negotiable phase protocol

Implement **one phase at a time**.

For every phase:

1. Read the product spec, architecture, root rules, and relevant skills.
2. Inspect current repository state and identify the exact baseline.
3. Write a small phase plan with files/modules expected to change.
4. Implement only that phase's scope.
5. Run unit, integration, UI, manual, and platform tests relevant to the phase.
6. Perform a code review and design review.
7. Fix all blocking and high-severity defects.
8. Update documentation, screenshots/previews, and the traceability matrix.
9. Produce a phase completion report with actual commands and actual outcomes.
10. Stop and request explicit product-owner approval before beginning the next phase.

**Do not automatically continue into the next phase after passing tests.** A test pass is necessary but is not approval to expand scope. Wait for the user's explicit approval at each phase gate.

If a gate fails, remain in the current phase. Fix the problems, rerun the failed tests, and report the new results. Never hide failing tests by deleting them, weakening assertions, or marking them as expected failures without approval.

## 31. Phase 0 — Discovery, product contract, and risk reduction

### Objectives
- Inspect the workspace and machine/toolchain.
- Confirm whether a project already exists; preserve existing work if present.
- Verify Xcode, Swift, macOS SDK, signing setup, available hardware, and target macOS assumptions.
- Validate feasibility of native SwiftUI/AppKit and Liquid Glass target.
- Compare media engine candidates.
- Map licensing and distribution risks.
- Create project documents and skills.

### Required outputs
- `docs/PRODUCT_SPEC.md`
- `docs/ARCHITECTURE.md`
- `docs/PLAYBACK_ENGINE_EVALUATION.md`
- `docs/DATA_MODEL.md`
- `docs/DESIGN_SYSTEM.md`
- `docs/FEATURE_TRACEABILITY.md`
- `docs/ROADMAP_AND_PHASE_GATES.md`
- `docs/TEST_STRATEGY.md`
- `docs/RISK_REGISTER.md`
- `docs/THIRD_PARTY_DEPENDENCIES.md`
- `THIRD_PARTY_NOTICES.md` (initial inventory)
- `AGENTS.md` or the appropriate Antigravity root instruction file
- The seven project skills described above

### Required technical spike
Create a minimal native Mac prototype to evaluate the leading engine candidate(s). It must open representative files, render video inside an application view, play/pause/seek, expose tracks, and shut down cleanly.

### Gate 0 acceptance
- Product scope has no forgotten non-AI feature.
- AI exclusion is explicit in the spec and root rules.
- macOS deployment baseline is documented.
- Engine selection is backed by actual tests, not guesswork.
- License/dependency risks are documented.
- Native rendering integration is demonstrated.
- Product owner approves the architecture and selected playback engine.

**Stop here until approval.**

## 32. Phase 1 — Native foundation and playback core

### Scope
- Create clean native macOS application shell.
- Configure app lifecycle and native window management.
- Implement secure file opening and drag-and-drop.
- Integrate the approved playback engine.
- Implement playback abstraction and engine lifecycle.
- Display a video in the native Mac window.
- Implement play, pause, seek, current time, duration, volume, mute, and playback events.
- Add basic error/unsupported-file states.
- Add basic playback diagnostics.
- Create a tiny but real media test corpus.

### Explicitly out of scope
- Full library.
- Advanced studios.
- AI.
- Fancy timeline effects.
- Large settings screens.

### Gate 1 acceptance
- Real files open and play.
- Play/pause/seek/volume are reliable.
- App can open, close, replace, and reopen media repeatedly without resource leaks or stuck engine sessions.
- Unsupported/corrupt media produces understandable errors.
- No fake controls.
- No unresolved critical or high-severity playback defects.
- Basic performance measurements are recorded.
- macOS build runs on the declared target environment.

**Stop for product-owner review.**

## 33. Phase 2 — Core player experience

### Scope
- Premium player layout and first complete Liquid Glass control treatment.
- Native menu commands and keyboard shortcuts.
- Configurable seek intervals.
- Playback speed presets and fine adjustment.
- Timeline scrubbing and remaining/elapsed time.
- Fullscreen, minimal, and theater layouts.
- Previous/next and queue basics.
- Repeat, shuffle, A-B loop.
- Frame stepping where supported.
- Basic screenshot capture.
- Show/hide controls and panels.

### Gate 2 acceptance
- Main controls work from both UI and keyboard.
- Player remains visually quiet and polished.
- Controls remain legible over bright and dark videos.
- Glass is limited to the functional layer.
- Fullscreen/window transitions are stable.
- A user can complete ordinary viewing without opening Settings.
- Automated UI tests and manual interaction review pass.

**Stop for product-owner review.**

## 34. Phase 3 — Audio/subtitle track foundations

### Scope
- Embedded audio track discovery and selection.
- Embedded subtitle track discovery and selection.
- External subtitle loading.
- Subtitle enable/disable.
- Basic subtitle and audio delay.
- Track metadata display.
- Sidecar subtitle auto-match with manual override.
- Persist per-media track preferences.

### Gate 3 acceptance
- Representative multi-track files work.
- Track switches do not desynchronize playback or crash the app.
- External subtitle loading/unloading works.
- Settings persist and can be reset.
- Unsupported subtitle tracks are reported clearly.

**Stop for product-owner review.**

## 35. Phase 4 — Subtitle Studio and Arabic/bilingual QA

### Scope
- Full subtitle styling controls.
- Font, size, weight, color, outline, shadow, background, opacity, position, margins, line spacing, alignment, and reset.
- Presets.
- Dual subtitle display if engine allows.
- Separate styling for each track if engine allows.
- Arabic RTL and mixed-language verification.
- Subtitle preview and synchronization tools.

### Gate 4 acceptance — strict release blocker
- SRT/VTT/ASS files tested.
- Arabic text shaping and bidi order verified on real examples.
- Mixed Arabic-English medical terminology remains readable and correctly ordered.
- Punctuation and number placement pass visual review.
- Font fallback works.
- Dual-subtitle limitations are documented honestly.
- No unsupported feature is shown as working.

**Stop for product-owner review.**

## 36. Phase 5 — Audio Studio and Video Studio

### Scope
- Audio EQ and presets.
- Audio delay and output controls where supported.
- Stereo/mono where supported.
- Speech clarity/normalization/noise reduction only after a technical proof.
- Pitch-preserving speed behavior where supported.
- Brightness, contrast, saturation, gamma, hue.
- Zoom, pan, aspect ratio, rotation, crop, flip where supported.
- Video presets and reset-to-original.
- Per-media/profile settings.

### Gate 5 acceptance
- Every visible control maps to a real engine operation.
- Filter combinations do not cause instability.
- Performance impact measured.
- Original presentation can be restored with one action.
- Medical-use disclaimer is visible in relevant help/settings context.
- Settings persistence works.

**Stop for product-owner review.**

## 37. Phase 6 — Persistence and Study Mode foundation

### Scope
- Database setup and migrations.
- Media identity and relinking foundations.
- Playback history and resume position.
- Bookmarks.
- Timestamped notes.
- Manual chapters and markers.
- Manual question markers.
- Manual flashcards linked to timestamps or transcript segments.
- Blind Review mode with reveal-on-demand for user-authored content.
- Review queue and watched-segment tracking.
- Study timer/session.
- A-B loop persistence if useful.
- Study workspace panels.
- Export notes/bookmarks.

### Gate 6 acceptance
- Notes, bookmarks, manual flashcards, and review state survive restart.
- Blind Review hides/reveals the intended user-authored content correctly.
- Data remains associated with the correct media item.
- Moved/renamed files can be relinked without losing study data.
- Database migration and backup/restore tests pass.
- No original media is deleted by library actions.
- Study actions are quick and keyboard-accessible.

**Stop for product-owner review.**

## 38. Phase 7 — Transcript workspace (no AI)

### Scope
- Import TXT/SRT/VTT and supported timed transcript sources.
- Manually author/edit segments where appropriate.
- Timestamp navigation.
- Current segment tracking.
- Search and result navigation.
- Copy selected text.
- Create note/bookmark/question marker from selected segment.
- Sync offset.
- Long transcript performance.

### Gate 7 acceptance
- Clicking a timed segment seeks accurately.
- Search results navigate correctly.
- Long transcript scrolling remains responsive.
- Imported data is preserved.
- Empty states clearly say no transcript is available.
- No automatic transcription or AI controls exist.

**Stop for product-owner review.**

## 39. Phase 8 — Smart Timeline

### Scope
- Thumbnail extraction and caching.
- Hover preview.
- Chapter/bookmark/note/question/review markers.
- A-B region display.
- Marker filters.
- Fine seek/timeline zoom.
- Optional waveform after performance validation.

### Gate 8 acceptance
- Thumbnails correspond to the correct time.
- Thumbnail generation does not block playback/UI.
- Cache can be cleared safely.
- Long-video performance is measured.
- Marker interactions are accurate and accessible.
- Timeline remains clean when advanced layers are hidden.

**Stop for product-owner review.**

## 40. Phase 9 — Media Library and organization

### Scope
- Watched folders and scanning.
- Grid/List views.
- Search, filter, sorting.
- Recently Played, Continue Watching, Favorites.
- Collections and playlists.
- Queue management.
- Metadata and thumbnails.
- File availability/offline state.
- Duplicate detection/reporting.
- Large-library optimization.

### Gate 9 acceptance
- Direct open continues to work without library import.
- Folder scan can be cancelled and resumed safely.
- Large-library tests show responsive scrolling/search.
- Unavailable files are handled cleanly.
- Removing library entries does not delete source files.
- Media moves and relinking preserve notes/bookmarks/progress.

**Stop for product-owner review.**

## 41. Phase 10 — Streaming, networking, and advanced window modes

### Scope
- Direct HTTP/HTTPS URLs.
- HLS and DASH where supported.
- RTSP where feasible.
- NAS/network folders.
- Network recovery and buffering states.
- Stream subtitle behavior.
- Picture-in-Picture.
- Mini player.
- Always-on-top and borderless modes where appropriate.
- External-display/fullscreen validation.

### Gate 10 acceptance
- Every advertised protocol has a repeatable test.
- Unsupported or DRM-protected sources are explained honestly.
- No authentication/DRM circumvention.
- Network interruption/retry states are tested.
- PiP and window modes behave correctly with the selected engine.

**Stop for product-owner review.**

## 42. Phase 11 — Advanced customization and quality-of-life completion

### Scope
- Light/Dark/System/OLED appearance.
- Accent customization.
- Playback and Study profiles.
- Customizable in-app shortcuts.
- Optional global shortcut support.
- Trackpad/mouse gestures.
- Media keys.
- Shortcut help panel.
- Sleep timer.
- Manual intro/outro markers.
- Backup/restore polish.
- Optional portable data-location behavior if compatible.
- All remaining non-AI features in the traceability matrix.

### Gate 11 acceptance
- Preferences persist and migrate.
- Profiles do not corrupt per-video study data.
- Reset-to-default is reliable.
- Global shortcuts are opt-in.
- All remaining non-AI requirements are implemented or explicitly blocked with an approved reason.

**Stop for product-owner review.**

## 43. Phase 12 — Release hardening and delivery

### Scope
- Performance and reliability hardening.
- Accessibility audit.
- Security and privacy audit.
- Dependency/license inventory.
- Code signing and hardened runtime.
- Notarization and stapling where required.
- DMG/ZIP packaging.
- Clean installation/uninstallation testing.
- Sparkle update path if selected.
- First-run experience.
- User documentation.
- Release notes and known limitations.

### Gate 12 acceptance
- Clean install works on a fresh compatible Mac user account/device.
- App opens and plays representative media after installation.
- Native dependencies are correctly bundled.
- Signing and notarization checks pass where configured.
- Update flow is verified if enabled.
- Data backup/restore is tested.
- No unresolved release-blocking bugs.
- Complete QA and known-limitations report delivered.

**Stop and obtain final product-owner acceptance before calling the product release-ready.**

---

# PART VII — QUALITY, TESTING, AND REVIEW SYSTEM

## 44. Required media test corpus

Create a legal, redistributable internal test corpus or use media files supplied by the product owner. Keep a manifest with source, license, codec, profile, resolution, frame rate, audio tracks, subtitle tracks, and expected result.

Include, where legally and technically possible:

- MP4/H.264/AAC.
- MOV/H.264 or HEVC.
- MKV with multiple audio tracks.
- MKV with multiple subtitle tracks.
- HEVC 8-bit and 10-bit examples.
- AV1 example.
- VP9/WebM example.
- MPEG-2/TS example.
- Long duration lecture recording.
- Variable-frame-rate clip.
- High frame rate clip.
- High-resolution clip (4K where test hardware allows).
- External SRT.
- External VTT.
- ASS/SSA.
- Arabic-only subtitles.
- Arabic-English mixed subtitles.
- Subtitles with numbers/punctuation/medical abbreviations.
- Corrupt/truncated sample.
- Unsupported-codec sample.
- HLS/DASH/RTSP streams as applicable.

Do not fabricate test assets or use copyrighted material without rights.

## 45. Test layers

### Unit tests

- Domain models and validation.
- Playback state transitions.
- Timeline calculations.
- Time formatting.
- A-B loop boundaries.
- Resume logic.
- Subtitle preference resolution.
- Playlist operations.
- Database repositories and migrations.
- Media identity and relinking.

### Integration tests

- Playback adapter commands/events.
- Engine initialization and shutdown.
- Track discovery and selection.
- Subtitle loading and synchronization.
- Metadata extraction.
- Thumbnail generation/cache.
- Database persistence.
- Backup/restore.

### UI tests

- Open file.
- Drag/drop file.
- Play/pause/seek.
- Change speed.
- Change track.
- Open Subtitle Studio.
- Change subtitle appearance.
- Add note/bookmark.
- Search transcript.
- Navigate chapters/markers.
- Change layout/profile.
- Fullscreen/PiP where testable.

### Manual tests

Some playback, GPU, audio-route, accessibility, and visual behavior must be checked manually on actual Mac hardware. Document the machine, macOS build, app build, media file, and steps.

## 46. Performance and reliability test plan

Measure, do not guess:

- Cold launch time.
- Time from selecting file to first frame.
- CPU and memory during 1080p and 4K playback where available.
- Hardware decode status.
- Battery/thermal behavior on a laptop.
- Seek latency.
- Long playback stability.
- Memory after repeated open/close cycles.
- Large library scan performance.
- Thumbnail generation load.
- Long transcript responsiveness.
- Database size and query performance.

Do not set unrealistic universal thresholds before collecting baseline measurements. Establish measurable targets in Phase 0/1, then use them as regression thresholds.

## 47. Accessibility requirements

- VoiceOver labels for all actionable controls.
- Logical keyboard focus order.
- Keyboard access to all essential player functions.
- Tooltips that do not replace accessible labels.
- Sufficient contrast over changing video backgrounds.
- Respect Increase Contrast and Reduce Transparency.
- Respect Reduce Motion.
- Do not rely on color alone for marker categories or statuses.
- Ensure controls have appropriately sized hit areas.
- Verify Light and Dark appearances.

## 48. Privacy and security

Local-first behavior is mandatory:

- No account required.
- No mandatory cloud.
- No required internet for local playback.
- No ads.
- No hidden telemetry.
- No analytics or crash-reporting upload without explicit approval and disclosure.
- Safe URL handling.
- Safe media parsing boundaries.
- No DRM/authentication bypass.
- Strict file access permissions.
- Protect user notes and study data.
- Validate imported playlist, subtitle, and metadata inputs.
- Document network requests made by update checks or optional stream access.

## 49. Release engineering

- Use stable version numbering.
- Build a reproducible release configuration.
- Sign with the appropriate Developer ID identity when available.
- Enable hardened runtime as required by the chosen dependencies.
- Configure entitlements minimally.
- Notarize and staple the distributed app when applicable.
- Test the DMG/ZIP on a clean Mac environment.
- Verify every native dylib/framework is bundled and signed correctly.
- Include third-party notices and license texts.
- If Sparkle is used, configure signed updates and verify the update package/appcast workflow.
- Never distribute a release that only works on the developer's machine due to undeclared Homebrew or local library dependencies.

---

# PART VIII — GOVERNANCE, DOCUMENTATION, AND ANTIGRAVITY WORKFLOW

## 50. Always-on project rules

Create a root `AGENTS.md` (or the currently supported Antigravity project instruction file) containing these permanent constraints:

1. macOS only in the current scope.
2. Native SwiftUI/AppKit application; no Electron/web wrapper.
3. No AI features in the current scope.
4. Preserve every non-AI feature in `MAC_VIDEO_PLAYER_MASTER_PLAN.md` and `docs/FEATURE_TRACEABILITY.md`.
5. One phase at a time.
6. Never start a later phase without explicit user approval of the preceding gate.
7. No fake buttons, mock functionality, or unsupported compatibility claims.
8. No change to playback engine or major architecture without a written decision record and approval.
9. Do not weaken tests to make a phase pass.
10. Test on real files and actual Mac hardware where needed.
11. Use the project Agent Skills for relevant tasks.
12. Keep user data safe; migrations and backups are mandatory for persistent-data changes.
13. Update documentation and feature traceability after each phase.
14. Report actual test execution; never invent test output.
15. Do not silently omit requirements.

## 51. Required project documentation

Maintain these files as the source of truth:

- `MAC_VIDEO_PLAYER_MASTER_PLAN.md` — this complete product/engineering contract.
- `AGENTS.md` — always-on project rules.
- `docs/PRODUCT_SPEC.md` — user scenarios and acceptance criteria.
- `docs/ARCHITECTURE.md` — current architecture and diagrams.
- `docs/PLAYBACK_ENGINE_EVALUATION.md` — engine comparison and final decision.
- `docs/DATA_MODEL.md` — schema, migrations, and relationships.
- `docs/DESIGN_SYSTEM.md` — visual tokens and Liquid Glass rules.
- `docs/FEATURE_TRACEABILITY.md` — every feature, phase, status, tests, and limitations.
- `docs/ROADMAP_AND_PHASE_GATES.md` — approved plan and gate statuses.
- `docs/TEST_STRATEGY.md` — testing layers, corpus, device matrix.
- `docs/RISK_REGISTER.md` — risks and mitigations.
- `docs/THIRD_PARTY_DEPENDENCIES.md` — dependencies, versions, licenses, reasons.
- `docs/KNOWN_LIMITATIONS.md` — actual engine/OS/hardware limitations.
- `docs/PHASE_REPORTS/PHASE-XX.md` — one report for each completed phase.
- `THIRD_PARTY_NOTICES.md` — license attributions and notices.

Do not let these documents drift from the code. Update them as part of each phase, not at the very end.

## 52. Feature traceability matrix

Every feature in Parts IV and V must have a row with:

- Stable requirement ID.
- Feature name.
- User value.
- Assigned phase.
- Dependencies.
- Implementation status: Not Started / In Progress / Implemented / Tested / Accepted / Deferred / Blocked.
- Acceptance criteria.
- Automated tests.
- Manual tests.
- Known limitations.
- Product-owner approval reference/date.

No feature may disappear from the tracker because it is difficult. If a capability is impossible or legally/technically constrained, mark it Blocked or Deferred, explain why, and propose an alternative for approval.

## 53. Phase completion report template

At the end of each phase, create a report with:

```text
Phase:
Scope completed:
Scope not completed:
Files/modules changed:
Architecture decisions:
Tests executed (exact commands):
Automated test results:
Manual tests performed:
Media files/device/macOS versions tested:
Performance observations:
Accessibility review:
Security/privacy review:
Known defects:
Known limitations:
Regressions checked:
Documentation updated:
Feature traceability status:
Gate status: PASS / FAIL / BLOCKED
Recommended next phase:
Product-owner approval required: YES
```

A PASS means the phase acceptance criteria were verified. It does not mean the next phase is authorized.

## 54. Code review protocol

Before a phase gate:

- Review architecture boundaries.
- Review concurrency and native-resource lifecycle.
- Review errors and edge cases.
- Review data migrations and data-loss risks.
- Review accessibility and keyboard behavior.
- Review visual consistency and Liquid Glass restraint.
- Review performance and memory behavior.
- Review dependency changes and license notices.
- Inspect diffs for unrelated refactoring or accidental scope expansion.
- Run regression tests from all previous phases.

Use an independent reviewer/subagent for a focused audit when Antigravity supports it. Keep subagent tasks independent and read-only where possible; the primary agent owns integration and final decisions. Do not parallelize conflicting edits to the same files.

## 55. Git and change management

- Initialize or inspect Git before implementation.
- Do not overwrite existing user work.
- Keep changes small and reviewable.
- Use phase-scoped commits or clearly separated changesets.
- Never commit secrets, signing certificates, private media, or user data.
- Keep dependency lockfiles under version control.
- Record major technical decisions in `docs/decisions/` as short ADRs.
- Tag accepted phase milestones where practical.
- Before migrations or risky refactors, create a recovery point and test backups.

---

# PART IX — THE ANTIGRAVITY MASTER EXECUTION PROMPT

The following section is the operational instruction to the Antigravity agent. Treat it as the active task prompt, not merely background reading.

## 56. Antigravity role and mission

You are the principal engineer and product-building agent for this project. You own the technical investigation, native Mac implementation, testing, documentation, and phase reporting.

Your mission is to deliver the product specified in this document with exceptional quality. Do not optimize for the largest amount of code or the fastest superficial demo. Optimize for a dependable, premium native macOS application.

You must combine the judgment of:
- A senior macOS/SwiftUI engineer.
- A media playback and native integration specialist.
- A product designer focused on Apple-quality interaction.
- A database and data-integrity engineer.
- A QA/performance engineer.
- A release engineer.

## 57. How to begin

Start by reading this entire file.

Then:

1. Inspect the repository and current machine/toolchain.
2. Identify existing project files and preserve them.
3. Determine Xcode, Swift, SDK, signing, and deployment-target state.
4. Read relevant project skills; create the seven required skills if they do not exist.
5. Establish the root `AGENTS.md` rules.
6. Create the product/architecture/QA/traceability documents listed above.
7. Perform Phase 0 only.
8. Investigate and build the engine proof of concept.
9. Produce the Phase 0 report and recommendation.
10. Stop and ask for explicit approval before Phase 1.

Do not begin full UI or feature implementation before the engine and architecture gate is approved.

## 58. Product design execution instructions

When implementing UI:

- Use native SwiftUI/AppKit controls and Apple materials as the default.
- Follow Apple's Human Interface Guidelines and current Liquid Glass guidance.
- Use the `macos-liquid-glass-design` skill.
- Use SF Symbols, not arbitrary icon packs.
- Design a coherent visual system before building dozens of screens.
- Produce purposeful layouts, not dashboard templates.
- Prioritize main media content.
- Keep controls discoverable but unobtrusive.
- Avoid visual overuse of glass.
- Use real app states and data, not decorative placeholder content.
- Implement accessibility and keyboard behavior alongside the visible control.
- Review Light and Dark appearances.
- Use animations only when they communicate state or improve interaction.
- Avoid unnecessary bouncy animations and motion that distract from the video.

Never claim the UI is complete based on SwiftUI previews alone. Run the app and test actual interactions.

## 59. Engineering execution instructions

- Use Swift 6-compatible code and strict concurrency checking where feasible.
- Establish clear module and feature boundaries.
- Avoid massive files and monolithic view models.
- Keep player engine logic out of SwiftUI view bodies.
- Keep heavy work off the main actor.
- Use explicit dependency injection at meaningful boundaries.
- Define typed errors and user-facing recovery paths.
- Clean up native resources and observers deterministically.
- Add tests before or alongside nontrivial logic.
- Keep media-engine commands and events typed at the app boundary.
- Make unsupported capabilities explicit.
- Keep database schema changes migration-based.
- Preserve user study data.
- Review native package and binary signing at every release-relevant phase.

## 60. Scope discipline

Do not:
- Add AI features now.
- Add Windows, Android, or iOS targets now.
- Convert the app into Electron or a web app.
- Skip the engine feasibility phase.
- Replace a chosen engine without a new decision record and approval.
- Implement all phases in one run.
- Start the next phase automatically after a successful test run.
- Build fake/stub controls and label them complete.
- Make unverified codec or protocol promises.
- Ignore licenses or transitive dependencies.
- Delete user data, media, or existing repository content.
- Hide failures or weaken tests to obtain a green result.

## 61. Reporting style

Communicate in clear, concise progress reports. Be explicit about:
- What is verified.
- What is only proposed.
- What is not implemented.
- What is blocked.
- What was tested and on which machine/OS/files.
- What decisions require product-owner approval.

Never say “done” when only a mockup or compile check exists.

At the end of a phase, present the phase report and ask for the specific approval needed to continue. Do not ask broad, repetitive questions when the specification already answers them.

## 62. First response required from Antigravity

After reading the master plan and inspecting the environment, respond with:

1. A concise inventory of the current workspace/toolchain.
2. Any existing project content that must be preserved.
3. The Phase 0 investigation plan.
4. The engine candidates and the exact proof-of-concept test matrix.
5. Major risks and licensing questions.
6. The documents and skills you will create.
7. Any truly blocking missing prerequisite.

Then execute Phase 0. Do not start Phase 1 without the product owner's approval.

---

# PART X — VERIFIED TECHNICAL REFERENCES

Use primary documentation and the current project repositories. Re-check versions and documentation at implementation time; this list is a research starting point, not a substitute for current validation.

1. **Apple — Liquid Glass overview:** https://developer.apple.com/documentation/technologyoverviews/liquid-glass
2. **Apple — Adopting Liquid Glass:** https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass
3. **Apple Human Interface Guidelines — Materials:** https://developer.apple.com/design/human-interface-guidelines/materials
4. **Apple SwiftUI — `glassEffect`:** https://developer.apple.com/documentation/swiftui/view/glasseffect(_:in:)
5. **Apple SwiftUI — `GlassEffectContainer`:** https://developer.apple.com/documentation/swiftui/glasseffectcontainer
6. **Apple AVPlayer:** https://developer.apple.com/documentation/avfoundation/avplayer
7. **Apple AVFoundation:** https://developer.apple.com/documentation/avfoundation
8. **mpv stable manual:** https://mpv.io/manual/stable/
9. **mpv examples / libmpv integration:** https://github.com/mpv-player/mpv-examples
10. **MPVKit repository and its maintenance/Metal caveats:** https://github.com/mpvkit/MPVKit
11. **VideoLAN VLCKit:** https://code.videolan.org/videolan/VLCKit
12. **GRDB.swift:** https://github.com/groue/GRDB.swift
13. **Sparkle documentation:** https://sparkle-project.org/documentation/
14. **KeyboardShortcuts:** https://github.com/sindresorhus/KeyboardShortcuts
15. **Point-Free SnapshotTesting:** https://github.com/pointfreeco/swift-snapshot-testing
16. **SwiftLint:** https://github.com/realm/SwiftLint
17. **SwiftFormat:** https://github.com/nicklockwood/SwiftFormat
18. **Google Antigravity Agent Skills:** https://antigravity.google/docs/skills/

## Final product acceptance statement

The product is acceptable only when all non-AI features in the traceability matrix are implemented or explicitly approved as deferred/blocked, every phase gate has a real test report, playback is reliable on the declared Mac target, subtitle correctness is verified with real bilingual examples, study data is persistent and recoverable, the native interface feels premium and coherent, and the shipped application installs and runs independently of the developer's machine.

**The goal is not a flashy prototype. The goal is a Mac application people can trust for years.**
