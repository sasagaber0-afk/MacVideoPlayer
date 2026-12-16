# MacVideoPlayer — System Architecture

**Target Platform:** Native macOS (`macOS 26.0+`, `arm64` Apple Silicon only; Swift 6 strict concurrency; SwiftUI + AppKit)  
**Skill Bindings:** `.agents/skills/swiftui-macos-engineering/SKILL.md`, `.agents/skills/media-engine-integration/SKILL.md`

---

## 1. Architectural Principles

1. **Engine isolation:** SwiftUI views, Study Mode view models, and Library services **never** import `Libmpv`, `VLCKit`, or raw C/Obj-C player symbols. Every playback interaction passes through the domain **Playback Abstraction Layer**.
2. **Deterministic lifecycle outside SwiftUI view bodies:** A dedicated `PlaybackCoordinator` / `PlaybackSession` owns engine instantiation, media loading, event observation, and deterministic shutdown. Toggling sidebars, inspectors, theater mode, or window resizing never recreates the native engine.
3. **Strict concurrency boundaries:**
   - UI state & published view snapshots run on `@MainActor`.
   - Native engine handle (`mpv_handle` / render context) is encapsulated inside a dedicated `actor` / serialized engine worker queue so C calls and event pumping never race or block the main thread.
   - Only immutable `Sendable` value structs/enums cross between engine, persistence, and UI layers.
4. **Honest capability gating:** Every session reports runtime `PlaybackCapabilities` (both static engine capabilities and live per-media/hardware capabilities such as active VideoToolbox vs software decode, HDR output status, dual subtitles, frame-stepping, and audio/video filter availability).
5. **Local-first & zero AI:** Zero AI services, zero model runners, zero background cloud dependencies.

---

## 2. Layered Component Diagram

```mermaid
flowchart TD
    UI["SwiftUI + AppKit Presentation Layer\n(PlayerView, StudyWorkspace, Subtitle/Audio/Video Studios, Library)"]
    AppCoord["App & Window Management\n(WindowCoordinator, MenuCommands, Shortcuts)"]
    Domain["Domain Layer (Sendable Models & Use Cases)\n(PlaybackState, MediaDescriptor, StudyNote, Flashcard, SubtitleStyle)"]
    PAL["Playback Abstraction Layer\n(PlaybackEngine, PlaybackSession, PlaybackEvent, PlaybackCapabilities)"]
    Adapter["Engine Adapter Layer (Actor / Serialized Worker)\n(LibmpvPlaybackSession, LibmpvOpenGLLayerView / VideoRenderHost)"]
    Native["Native Rendering & Media Core\n(Dynamic LGPL libmpv + MPV_RENDER_API_TYPE_OPENGL + VideoToolbox GL + CoreAudio)"]
    Services["MediaServices (Off-Main-Thread)\n(SecurityScopedFileAccess, AVFoundation Auxiliary Inspector, Thumbnailer, SubtitleMatcher)"]
    Persistence["Persistence Layer\n(GRDB.swift SQLite, Migrations, FTS5, Backup/Restore)"]

    UI --> AppCoord
    UI --> Domain
    AppCoord --> PAL
    Domain --> PAL
    PAL --> Adapter
    Adapter --> Native
    UI --> Services
    Domain --> Persistence
    Services --> Persistence
```

### Phase 6 Persistence & Study Mode Architecture Notes
- **Stable UUID Media Identity (`MediaIdentityModels`, `MediaFingerprintService`):** Async off-main-actor head/mid/tail 64 KB + byte-length SHA-256 sampling plus `(volumeUUID, fileResourceIDHash)` tracks media across renames/moves without full-file multi-GB hashing (`ADR-004`). Duplicate-copy and replaced-path collisions trigger explicit user resolution instead of silent cross-media merging.
- **Session Isolation (`activeLoadGeneration` + `WatchedSegmentTracker`):** Rapid media switching cancels stale async fingerprint/load continuations via generation counters, flushes pending resume/watched intervals/notes before replacement, and keeps active playback immune to transient persistence failures (surfacing `persistenceWarningBanner`).
- **Modular UI (`PlayerViewModel+Study.swift`, `StudyWorkspaceView.swift`, `StudyNotesAndBookmarksViews.swift`, `StudyChaptersAndCardsViews.swift`, `BlindReviewView.swift`, `MediaRelinkSheetView.swift`):** Trailing `.regularMaterial` Study Workspace (`320–560 pt` resizable) and strict non-leaking `BlindReviewSheetView` preserve `VideoRenderHost` across Watch <-> Study transitions without touching `libmpv` from SwiftUI.

---

## 3. Playback Abstraction Layer Contract

All playback adapters implement a single domain contract under `Playback/Abstractions/`:

```swift
public protocol PlaybackEngine: Sendable {
    var engineIdentifier: String { get }
    var staticCapabilities: EngineCapabilities { get }
    func makeSession(renderHost: any VideoRenderHost) async throws -> any PlaybackSession
}

public protocol PlaybackSession: AnyObject, Sendable {
    var stateStream: AsyncStream<PlaybackState> { get }
    var eventStream: AsyncStream<PlaybackEvent> { get }
    var capabilitiesStream: AsyncStream<PlaybackCapabilities> { get }

    func load(media: MediaDescriptor) async throws
    func unload() async
    func shutdown() async

    // Transport
    func play() async throws
    func pause() async throws
    func togglePlayPause() async throws
    func seek(to seconds: TimeInterval, mode: SeekMode) async throws
    func stepFrame(direction: FrameStepDirection) async throws
    func setSpeed(_ rate: Double, preservePitch: Bool) async throws
    func setVolume(_ normalized: Double) async throws
    func setMuted(_ muted: Bool) async throws

    // Tracks & Subtitles
    func selectAudioTrack(_ id: TrackID?) async throws
    func selectSubtitleTrack(_ id: TrackID?, slot: SubtitleSlot) async throws
    func loadExternalSubtitle(url: URL, selectImmediately: Bool) async throws
    func removeExternalSubtitle(_ id: TrackID) async throws
    func setSubtitleDelay(_ seconds: TimeInterval) async throws
    func applySubtitleStyle(_ style: SubtitleStyle) async throws
    func setSecondarySubtitlePosition(_ topPercent: Int) async throws

    // Audio & Video DSP (Implemented in Phase 5)
    func applyVideoTransform(_ transform: VideoTransformState, canvasAspectRatio: Double?) async throws
    func applyVideoAdjustments(_ adjustments: VideoAdjustmentState) async throws
    func applyAudioProcessing(_ processing: AudioProcessingState) async throws
    func availableAudioOutputDevices() async -> [AudioOutputDevice]
    func activeAudioOutputDeviceID() async -> String
    func setAudioOutputDevice(_ deviceID: String) async throws

    // Utilities & Diagnostics
    func captureScreenshot(includeSubtitles: Bool, destination: URL) async throws
    func currentDiagnostics() async -> PlaybackDiagnostic
}
```

### Core Value Types (`Sendable`)

- **`PlaybackState`:** `status` (`.idle`, `.loading`, `.buffering`, `.playing`, `.paused`, `.ended`, `.failed(PlaybackError)`), `currentTime`, `duration`, `bufferedAhead`, `playbackRate`, `volume`, `isMuted`, `audioTracks`, `subtitleTracks`, `chapters`, `activeAudioTrackID`, `activePrimarySubtitleID`, `activeSecondarySubtitleID`.
- **`PlaybackEvent`:** `.mediaLoaded(MediaDescriptor)`, `.seekCompleted(actualSeconds:)`, `.trackListChanged`, `.chapterChanged`, `.endOfFile(reason:)`, `.warning(String)`, `.error(PlaybackError)`.
- **`MediaDescriptor`:** `id` (`UUID`), `source` (`.fileURL(URL)` / `.streamURL(URL)`), `title`, `containerFormat`, `videoCodec`, `audioCodec`, `resolution`, `fps`, `isHDRSource`, `duration`.
- **`MediaTrack` / `SubtitleTrack`:** `id` (`TrackID`), `engineTrackNumber`, `kind` (`.video`, `.audio`, `.subtitle`), `languageCode`, `title`, `codec`, `isExternal`, `isDefault`, `isForced`, `externalURL`.
- **`PlaybackCapabilities`:** `supportsHardwareDecode`, `activeDecoderMode` (`.hardware(backend: String)` | `.software(codec: String)`), `supportsExactSeek`, `supportsFrameStepForward`, `supportsFrameStepBackward`, `supportsDualSubtitles`, `supportsIndependentSecondarySubtitleStyle`, `supportsVideoFilters` (brightness/contrast/saturation/gamma/hue/sharpness/crop/rotate/flip/zoom), `supportsAudioEQ`, `supportsLoudnessNormalization`, `supportsPitchPreservation`, `isHDRRenderingActive`, `supportsNativePiP`.
- **`PlaybackDiagnostic`:** `engineVersion`, `ffmpegVersion`, `libassVersion`, `renderBackend`, `hwdecCurrent`, `videoPixelFormat`, `droppedFrameCount`, `avSyncOffsetMs`, `estimatedVRAMMB`, `recentLogTail`.
- **`PlaybackError`:** Typed cases (`fileNotFound`, `permissionDenied`, `unsupportedFormat(details:)`, `corruptMedia(details:)`, `subtitleLoadFailed(url:reason:)`, `networkUnavailable(details:)`, `drmOrAuthRequired`, `engineInitializationFailed(reason:)`).

---

## 4. Render Surface Lifecycle & Threading

1. **Long-lived render view (`VideoRenderHost` / `LibmpvOpenGLLayerView`):** `LibmpvVideoSurfaceRepresentable` (`NSViewRepresentable`) hosts a persistent `LibmpvOpenGLLayerView` (`CAOpenGLLayer`) owned by `LibmpvPlaybackSession` — never recreated when SwiftUI toggles panels or resizes windows.
2. **Why `MPV_RENDER_API_TYPE_OPENGL` + `CAOpenGLLayer` Over `cocoa-cb` and `MoltenVK` PR #7857 (Gate 1 & Gate 1A Verified):**
   - Upstream `mpv v0.41.0` / `v0.42.0` provides `MPV_RENDER_API_TYPE_OPENGL` (`libmpv/render_gl.h`) with `videotoolbox-gl` zero-copy `CVPixelBuffer` hardware decode without unmerged `MoltenVK` context patches.
   - Gate 1A inspection and isolated spike testing proved `macos-cocoa-cb` is also OpenGL (`GLLayer : CAOpenGLLayer` + `MPV_RENDER_API_TYPE_OPENGL`), checks `NSApp is mpv.Application` (`AppHub.swift`), ignores `--wid`, and fails inside host SwiftUI/AppKit `NSView` embedding (`[vo/libmpv] No render context set.`). Even unreleased `master`'s `--cocoa-cb-renderer=gpu-next` still targets `MPV_RENDER_API_TYPE_OPENGL` rather than Metal.
   - All OpenGL/CGL details stay strictly isolated inside `LibmpvOpenGLLayerView` behind `VideoRenderHost`, enabling future migration to an official non-OpenGL `mpv` Metal/`libplacebo` render API without touching Domain or UI modules.
3. **Thread isolation:**
   - Dedicated `libmpv` worker serializes property/command mutations and drains `mpv_wait_event` via `mpv_set_wakeup_callback`, emitting throttled `PlaybackState` snapshots to `@MainActor`.
   - `mpv_render_context_set_update_callback` triggers asynchronous `setNeedsDisplay()` on the `CAOpenGLLayer` without blocking the engine worker.
   - Deterministic teardown order: detach render update callback → `mpv_render_context_free` → `mpv_terminate_destroy` → release layer host.
4. **Retina, resize & display transition safety:** Guard `contentsScale` against `window.backingScaleFactor` in `viewDidChangeBackingProperties` and `NSWindow.didChangeScreenNotification`, clamp zero-size viewport bounds, and synchronize FBO viewport dimensions inside `draw(inCGLContext:pixelFormat:forLayerTime:displayTime:)`.

---

## 5. Planned Repository Module Structure (Phases 1–12)

```text
MacVideoPlayer/
├── App/                 # Application entry, commands, WindowCoordinator, lifecycle
├── DesignSystem/        # Tokens, Liquid Glass modifiers, components, SF Symbols, accessibility
├── Domain/              # Pure Sendable models, protocols, errors, use cases
├── Playback/            # PlaybackEngine contract, Libmpv adapter, render surface, diagnostics
├── MediaServices/       # Security-scoped bookmarks, AVAsset metadata, thumbnailer, sidecars
├── Persistence/         # GRDB database manager, migrations, FTS5 repos, .mvpbak backup/restore
├── Platform/            # Mac menus, media keys, file associations, PiP/MiniPlayer bridges
├── Features/            # Player, Library, Playlist, SubtitleStudio, AudioStudio, VideoStudio,
│                        # StudyWorkspace, Transcript, SmartTimeline, Settings, BackupRestore
├── Resources/           # Assets, SF Symbols helpers, localized strings, THIRD_PARTY_NOTICES
├── Tests/               # Unit, integration (corpus), and XCUITest suites
└── docs/                # Product spec, ADRs, traceability, test strategy, phase reports
```

---

## Phase 7 Additions — Transcript Workspace (Zero AI)

- **Domain (`TranscriptModels.swift`, `TranscriptParser.swift`):** Pure `Sendable` `TranscriptDocument`, `TranscriptSegment`, `TranscriptImportDiagnostic`, `TranscriptTimelineIndex` (`O(log N)` binary search with prefix-max-end pruning), and offline parser for TXT (untimed), SRT, WebVTT, and ASS/SSA.
- **Persistence (`TranscriptRepository.swift`, `AppDatabase.swift` `v7`):** Transactional transcript import/replacement (preserving `study_notes` and `flashcards` by nulling `transcriptSegmentID`), FTS5 `unicode61` search with punctuation `LIKE` fallback, and durable restore-state journal recovery (`DatabaseBackupService`).
- **PlayerUI (`TranscriptWorkspaceView.swift`, `PlayerViewModel+Transcript.swift`):** Integrated `Script` tab inside `StudyWorkspaceView` with debounced search, Follow Playback, sync offset (`±3600s`), manual segment authoring/editing, study item creation, and temporary A-B segment repeat.

---

## Phase 8 Additions — Smart Timeline

- **Domain (`TimelineModels.swift`):** `TimelineMarkerFilterState`, `TimelineZoomWindow` (`1×–8×`), `TimelineMarkerCluster`, `ThumbnailCachePolicy`, `ThumbnailCacheEntryRecord`, `ThumbnailCacheStats`, `TimelineThumbnailResult`.
- **MediaServices (`TimelineThumbnailService.swift`):** Off-main-actor `AVAssetImageGenerator` extraction (`Task.detached`), two-tier memory+disk JPEG LRU cache (`128 MB` disk cap, `120` in-memory entries), cancellation, honest `.unsupportedFormat` fallback for non-AVFoundation containers, and reusable `extractPosterThumbnail(...)`.
- **PlayerUI (`TimelineScrubberView.swift`, `PlayerViewModel+Timeline.swift`, `FloatingTransportBarView.swift`):** Clustered study/chapter marker ticks, `160×90` Liquid Glass hover preview, `1×–8×` zoom mapping, Smart Timeline menu (regular & compact overflow), and Settings cache controls.

---

## Phase 9 Additions — Media Library & Organization

- **Domain (`LibraryModels.swift`):** `WatchedFolderRecord`, `LibraryCollectionKind`/`Record`/`ItemRecord`, `LibrarySmartFilter`, `LibrarySortOption`, `LibraryViewMode`, `LibraryScanProgress`, `LibraryItemSummary`, `DuplicateMediaGroup`.
- **MediaServices (`MediaLibraryScanner.swift`):** Off-main-actor recursive/incremental cancellable folder scanner.
- **Persistence (`LibraryRepository.swift`, `AppDatabase.swift` `v9`):** Indexed single-query summaries, safe scan ingestion preserving Gate 6A identity isolation, duplicate grouping, offline marking, and non-destructive `removeMediaFromLibrary`.
- **PlayerUI (`MediaLibraryView.swift`, `PlayerViewModel+Library.swift`):** Native split/compact UI with Grid/List modes, Courses → Subjects → Lectures sidebar, poster thumbnails via `TimelineThumbnailService`, and Duplicate Inspector.

---

## Phase 10 Additions — Streaming, Networking & Advanced Window Modes

- **Domain (`NetworkStreamModels.swift`, `PlayerDomainModels.swift`):** `NetworkURLValidator` (HTTP/HTTPS/HLS/DASH/RTSP/NAS + credential/token sanitization), `NetworkPlaybackStatus`, `WindowLayoutMode.miniPlayer`, and `M3UPlaylistParser(includeRemoteURLs:)`.
- **Playback (`LibmpvPlaybackSession.swift`):** Passes `media.url.absoluteString` for remote streams while keeping `tls-verify=yes` enabled.
- **PlayerUI & App (`OpenNetworkStreamSheetView.swift`, `PlayerViewModel+NetworkAndWindow.swift`, `MacVideoPlayerApp.swift`):** Combine-bound `NSWindow` transitions for Floating Mini Player (`⌃⌘M`), Always-on-Top (`⌃⌘T`), and Borderless (`⌃⌘B`) without recreating `VideoRenderHost`.

---

## Phase 11 Additions — Customization, Profiles & QoL

- **Domain (`CustomizationModels.swift`, `PlayerDomainModels.swift`):** `AppAppearancePreference.oled`, `AppAccentColorPreference`, `MaterialFallbackPreference`, `ScrollWheelBehavior`, `PlaybackProfileRecord`, `ShortcutConflictDetector`, `SleepTimerOption`, `MediaSkipRangeRecord`.
- **Persistence (`CustomizationRepository.swift`, `AppDatabase.swift` `v10`):** Protected built-in profile seeding & CRUD + per-media manual skip ranges.
- **PlayerUI & App (`PlayerViewModel+Customization.swift`, `SettingsView.swift`, `PlayerWindowView.swift`, `MacVideoPlayerApp.swift`):** Profile application preserving per-video study data, `MPRemoteCommandCenter` media keys, Sleep Timer countdown, and floating Skip Intro/Outro chip.

---

## Gate 12A Hardening Additions

- **Unified Identity (`LibraryRepository.swift`):** `ingestScannedFiles` routes through `resolveIncomingMedia` (`MediaIdentityMatcher.resolve`) and `createMediaItem`/`relinkMediaItem`; `markMissingLocationsOffline` supports non-recursive scope.
- **Privacy & Restore (`NetworkStreamModels.swift`, `DatabaseBackupService.swift`, `AppDatabase.swift` `v11`):** Remote URLs are sanitized before persistence; rollback failures raise `.restoreAndRollbackFailed` without creating empty DBs.
- **DesignSystem & Input (`GlassSurfaceModifiers.swift`, `MacVideoPlayerApp.swift`):** `EnvironmentValues.mvpMaterialFallback` + local `.keyDown`/`.scrollWheel` monitors.
