# MacVideoPlayer — System Architecture

**Target Platform:** Native macOS (`macOS 26+` baseline; Swift 6 strict concurrency; SwiftUI + AppKit)  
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
    Adapter["Engine Adapter Layer (Actor / Serialized Worker)\n(LibmpvPlaybackAdapter, RenderLayerHost NSView)"]
    Native["Native Rendering & Media Core\n(libmpv + libplacebo/MoltenVK CAMetalLayer or OpenGL + CoreAudio + VideoToolbox)"]
    Services["MediaServices (Off-Main-Thread)\n(FileAccess/Bookmarks, Metadata/AVAsset, Thumbnailer, SubtitleMatcher)"]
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
    func applySubtitleStyle(_ style: SubtitleStyleConfiguration) async throws

    // Audio & Video DSP
    func setAudioDelay(_ seconds: TimeInterval) async throws
    func applyAudioSettings(_ settings: AudioStudioConfiguration) async throws
    func applyVideoSettings(_ settings: VideoStudioConfiguration) async throws
    func resetVideoAndAudioFilters() async throws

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

1. **Long-lived render view:** `PlayerSurfaceView` (`NSViewRepresentable`) receives a stable reference to `RenderSurfaceController` held by `PlaybackSession` — never recreated when SwiftUI toggles Study panels or inspector tabs.
2. **Thread isolation:**
   - Dedicated libmpv event worker (`DispatchQueue` / Swift concurrency executor running `mpv_wait_event` loop with `mpv_set_wakeup_callback`) reads properties and emits `PlaybackState` snapshots throttled cleanly (~15 Hz UI time ticks during playback, immediate on pause/seek/track change) to `@MainActor`.
   - On window/session teardown: cancel pending observation tasks → stop wakeup callback → `mpv_terminate_destroy` → release `CAMetalLayer` host.
3. **Zero-size & display transition safety:** Guard `drawableSize` (`max(1, width * scale)`), update `contentsScale` on `windowDidChangeBackingProperties`, and pause swapchain resize during live miniaturization edge cases.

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
