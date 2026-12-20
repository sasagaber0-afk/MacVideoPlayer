import AppKit
import Combine
import DesignSystem
import Domain
import Foundation
import MediaServices
import Persistence
import Playback

@MainActor
public final class PlaybackClockModel: ObservableObject {
    @Published public var currentTime: TimeInterval = 0
    @Published public var bufferedTime: TimeInterval = 0
    @Published public var duration: TimeInterval = 0

    public init() {}
}

@MainActor
public final class VideoTransformDisplayModel: ObservableObject {
    @Published public var zoom: ZoomState = ZoomState()
    @Published public var pan: PanState = PanState()

    public var isZoomedOrPanned: Bool {
        abs(zoom.scale - 1.0) >= 0.01 || zoom.mode != .fit || !pan.isCentered
    }

    public init() {}

    public func sync(from transform: VideoTransformState) {
        if zoom != transform.zoom {
            zoom = transform.zoom
        }
        if pan != transform.pan {
            pan = transform.pan
        }
    }
}

@MainActor
public final class StudyClockModel: ObservableObject {
    @Published public var elapsedSeconds: TimeInterval = 0

    public init() {}
}

@MainActor
public final class HoverPreviewModel: ObservableObject {
    @Published public var thumbnail: NSImage?
    @Published public var thumbnailTime: TimeInterval?
    @Published public var isLoading: Bool = false

    public init() {}
}

public enum ControlsVisibilityState: String, Sendable, Equatable {
    case visible
    case autoHidden
    case explicitlyHidden
}

@MainActor
public final class PlayerViewModel: ObservableObject {
    public let playbackClock = PlaybackClockModel()
    public let videoTransformDisplay = VideoTransformDisplayModel()
    public let studyClock = StudyClockModel()
    public let hoverPreview = HoverPreviewModel()
    private var _state = PlaybackState()
    public var state: PlaybackState { _state }

    func setState(_ next: PlaybackState) {
        let old = _state
        if playbackClock.currentTime != next.currentTime {
            playbackClock.currentTime = next.currentTime
        }
        if playbackClock.bufferedTime != next.bufferedTime {
            playbackClock.bufferedTime = next.bufferedTime
        }
        if playbackClock.duration != next.duration {
            playbackClock.duration = next.duration
        }

        var oldStructural = old
        oldStructural.currentTime = 0
        oldStructural.bufferedTime = 0
        var nextStructural = next
        nextStructural.currentTime = 0
        nextStructural.bufferedTime = 0

        if oldStructural != nextStructural {
            objectWillChange.send()
        }
        _state = next
    }
    @Published public private(set) var capabilities = PlaybackCapabilities()
    @Published public private(set) var diagnostics = PlaybackDiagnostic()
    @Published public private(set) var auxiliaryInfo: AuxiliaryMediaInspection?
    @Published public private(set) var renderHost: (any VideoRenderHost)?
    @Published public private(set) var queue = PlaybackQueueState()
    @Published public var preferences: PlayerPreferences
    @Published public var layoutMode: WindowLayoutMode = .standard
    @Published public private(set) var controlsVisibilityState: ControlsVisibilityState = .visible
    @Published public var isControlsVisible: Bool = true
    @Published public var isScrubbing: Bool = false
    @Published public var isPointerHoveringControls: Bool = false
    @Published public var isDraggingToolbox: Bool = false
    @Published public var isResizingToolbox: Bool = false
    @Published public var isQueuePresented: Bool = false
    @Published public var isDelayPopoverPresented: Bool = false
    @Published public var isSubtitleStudioPresented: Bool = false
    @Published public var isVideoStudioPresented: Bool = false
    @Published public var isAudioStudioPresented: Bool = false
    @Published public var isStudyModePresented: Bool = false
    @Published public var isBlindReviewPresented: Bool = false
    @Published public var selectedVideoStudioTabRaw: String = "Zoom & Pan"
    @Published public var selectedAudioStudioTabRaw: String = "Equalizer"
    @Published public var isShortcutsPresented: Bool = false
    @Published public var isRecordingShortcut: Bool = false
    @Published public var isTextEditingFocused: Bool = false
    @Published public var subtitleStyle: SubtitleStyle = SubtitleStyle()
    @Published public var subtitlePresets: [SubtitlePreset] = SubtitlePreset.builtInPresets
    @Published public var activeSubtitlePresetID: String?
    @Published public var secondarySubtitlePosition: Int = 8
    // Phase 5 Video & Audio Studio state
    @Published public var videoStudioState: VideoStudioState = VideoStudioState()
    var interactiveVideoTransformDraft: VideoTransformState?
    var interactiveMagnifyBaseScale: Double?
    var videoTransformInteractionGeneration: UInt64 = 0
    public var floatingToolboxWindowRect: CGRect = .zero
    public var videoCanvasWindowRect: CGRect = .zero
    var preTheaterInspector: InspectorKind?
    var preMiniPlayerInspector: InspectorKind?
    var lastActiveInspector: InspectorKind = .study
    @Published public var videoPresets: [VideoPreset] = VideoPreset.builtInPresets
    @Published public var activeVideoPresetID: String? = "builtin.video.standard"
    @Published public var zoomPersistencePolicy: ZoomPersistencePolicy = .resetOnNewVideo
    public internal(set) var canvasSize: CGSize = CGSize(width: 1280, height: 720)
    @Published public var audioProcessingState: AudioProcessingState = AudioProcessingState()
    @Published public var audioPresets: [AudioPreset] = AudioPreset.builtInPresets
    @Published public var activeAudioPresetID: String? = "builtin.audio.standard"
    @Published public var audioOutputDevices: [AudioOutputDevice] = []
    @Published public var activeAudioOutputDeviceID: String = "auto"
    @Published public var isDiagnosticsPresented: Bool = false
    @Published public internal(set) var recentSessions: [RecentMediaSessionRecord] = []
    @Published public private(set) var hudMessage: TransientHUDMessage?
    @Published public private(set) var lastSavedScreenshotURL: URL?
    @Published public var lastErrorBanner: String?
    @Published public var persistenceWarningBanner: String?
    // Phase 6 Persistence & Study Mode state (logic in PlayerViewModel+Study.swift)
    @Published public var activeNotebookURL: URL?
    @Published public var isNotebookFullWindow: Bool = false
    @Published public var isNotebookTextInputFocused: Bool = false
    @Published public var isNotebookLoaded: Bool = false
    @Published public var notebookHighlightColor: String = "yellow"
    @Published public var isNotebookAutoHighlightEnabled: Bool = false
    @Published public var notebookHighlightsClearToken: Int = 0
    @Published public internal(set) var activeMediaItemID: UUID?
    @Published public internal(set) var activeMediaItem: MediaItemRecord?
    @Published public internal(set) var pendingIdentityResolution: MediaResolutionOutcome?
    @Published public internal(set) var missingMediaItem: MediaItemRecord?
    @Published public internal(set) var relinkMismatches: [String] = []
    @Published public var studyWorkspacePreferences: StudyWorkspacePreferences = StudyWorkspacePreferences()
    @Published public internal(set) var studyBookmarks: [MediaBookmark] = [] {
        didSet { invalidateTimelineMarkersCache() }
    }
    @Published public internal(set) var studyNotes: [StudyNote] = [] {
        didSet { invalidateTimelineMarkersCache() }
    }
    @Published public internal(set) var userChapters: [MediaChapter] = [] {
        didSet { invalidateTimelineMarkersCache() }
    }
    @Published public internal(set) var questionMarkers: [QuestionMarker] = [] {
        didSet { invalidateTimelineMarkersCache() }
    }
    @Published public internal(set) var flashcards: [Flashcard] = []
    @Published public internal(set) var reviewQueueItems: [ReviewQueueItem] = []
    @Published public internal(set) var watchedIntervals: [WatchedInterval] = []
    @Published public internal(set) var studySessions: [StudySessionRecord] = []
    @Published public internal(set) var savedABLoops: [ABLoopPresetRecord] = []
    @Published public internal(set) var stagedABLoop: ABLoopPresetRecord?
    @Published public internal(set) var activeStudySession: StudySessionRecord?
    public internal(set) var activeStudyElapsedSeconds: TimeInterval {
        get { studyClock.elapsedSeconds }
        set {
            if studyClock.elapsedSeconds != newValue {
                studyClock.elapsedSeconds = newValue
            }
        }
    }
    @Published public var isStudyTimerRunning: Bool = false
    @Published public var blindReviewState: BlindReviewControllerState = BlindReviewControllerState()
    @Published public var hasUnsavedNoteDraft: Bool = false
    @Published public var pendingNoteDraftTitle: String = ""
    @Published public var pendingNoteDraftBody: String = ""
    @Published public var pendingNoteDraftTimestamp: TimeInterval = 0
    // Phase 7 Transcript Workspace state (logic in PlayerViewModel+Transcript.swift)
    @Published public internal(set) var activeTranscript: TranscriptDocument?
    @Published public internal(set) var transcriptSegments: [TranscriptSegment] = []
    @Published public internal(set) var activeTranscriptSegmentID: UUID?
    @Published public var selectedTranscriptSegmentID: UUID?
    @Published public var transcriptSearchQuery: String = ""
    @Published public internal(set) var transcriptSearchMatches: [TranscriptSearchMatch] = []
    @Published public internal(set) var currentTranscriptMatchIndex: Int = 0
    @Published public var isFollowPlaybackEnabled: Bool = true
    @Published public var isEditingTranscriptSegment: Bool = false
    @Published public var editingTranscriptSegmentID: UUID?
    @Published public var editingTranscriptDraftText: String = ""
    @Published public var editingTranscriptDraftStartText: String = ""
    @Published public var editingTranscriptDraftEndText: String = ""
    @Published public var hasUnsavedTranscriptEdits: Bool = false
    @Published public var pendingTranscriptImport: PendingTranscriptImport?
    @Published public internal(set) var isImportingTranscript: Bool = false
    @Published public internal(set) var temporarySegmentRepeat: TemporarySegmentRepeatState?
    var transcriptIndex = TranscriptTimelineIndex(segments: [])
    var transcriptSearchTask: Task<Void, Never>?
    var transcriptImportTask: Task<Void, Never>?
    var transcriptGeneration: UInt64 = 0
    // Phase 8 Smart Timeline state (logic in PlayerViewModel+Timeline.swift)
    @Published public var timelineFilter: TimelineMarkerFilterState = TimelineMarkerFilterState() {
        didSet {
            if oldValue != timelineFilter {
                invalidateTimelineMarkersCache()
            }
        }
    }
    @Published public var timelineZoomLevel: Double = 1.0
    @Published public var timelineZoomCenterSec: TimeInterval = 0
    public internal(set) var hoverPreviewThumbnail: NSImage? {
        get { hoverPreview.thumbnail }
        set {
            if hoverPreview.thumbnail !== newValue {
                hoverPreview.thumbnail = newValue
            }
        }
    }
    public internal(set) var hoverPreviewThumbnailTime: TimeInterval? {
        get { hoverPreview.thumbnailTime }
        set {
            if hoverPreview.thumbnailTime != newValue {
                hoverPreview.thumbnailTime = newValue
            }
        }
    }
    public internal(set) var isHoverThumbnailLoading: Bool {
        get { hoverPreview.isLoading }
        set {
            if hoverPreview.isLoading != newValue {
                hoverPreview.isLoading = newValue
            }
        }
    }
    public internal(set) var hoverPreviewTime: TimeInterval?
    @Published public internal(set) var hoverPreviewUnsupportedReason: String?
    @Published public internal(set) var thumbnailCacheStats: ThumbnailCacheStats = .empty
    public let timelineThumbnailService: TimelineThumbnailService
    var hoverThumbnailTask: Task<Void, Never>?
    var hoverThumbnailGeneration: UInt64 = 0
    var lastHoverThumbnailBucketKey: String?
    var pendingHoverThumbnailRequest: (timestampSec: TimeInterval, bucketKey: String, generation: UInt64)?
    var inFlightHoverTimestamp: TimeInterval?
    var hoverImageCache: [String: (image: NSImage, timestampSec: TimeInterval)] = [:]
    var prewarmedThumbnails: [(timestampSec: TimeInterval, image: NSImage)] = []
    var prewarmedStepSec: TimeInterval = 0
    var thumbnailPrewarmTask: Task<Void, Never>?
    var prewarmedMediaGeneration: UInt64?
    var cachedTimelineMarkers: [StudyTimelineMarker]?

    public var isAudioOnlyMedia: Bool {
        guard let media = state.media else { return false }
        return MediaLibraryScanner.supportedAudioExtensions.contains(media.url.pathExtension.lowercased())
    }
    // Phase 9 Media Library state (logic in PlayerViewModel+Library.swift)
    @Published public var isLibraryPresented: Bool = false
    @Published public internal(set) var libraryItems: [LibraryItemSummary] = []
    @Published public internal(set) var watchedFolders: [WatchedFolderRecord] = []
    @Published public internal(set) var libraryCollections: [LibraryCollectionRecord] = []
    @Published public internal(set) var duplicateGroups: [DuplicateMediaGroup] = []
    @Published public var libraryFilter: LibrarySmartFilter = .all
    @Published public var librarySelectedCollectionID: UUID?
    @Published public var librarySearchQuery: String = ""
    @Published public var librarySort: LibrarySortOption = .titleAscending
    @Published public var libraryViewMode: LibraryViewMode = .grid
    @Published public internal(set) var libraryScanProgress: LibraryScanProgress = .idle
    @Published public internal(set) var libraryPosterCache: [UUID: NSImage] = [:]
    var libraryPosterOrder: [UUID] = []
    public let libraryScanner = MediaLibraryScanner()
    var libraryScanTask: Task<Void, Never>?
    var librarySearchTask: Task<Void, Never>?
    var libraryScanGeneration: UInt64 = 0
    var libraryPosterTasks: [UUID: Task<Void, Never>] = [:]
    var libraryPosterQueue: [(id: UUID, url: URL, duration: TimeInterval, fingerprint: String, fileSize: Int64)] = []
    var activeLibraryPosterCount = 0
    // Phase 10 Streaming, Networking & Advanced Window Modes state (logic in PlayerViewModel+NetworkAndWindow.swift)
    @Published public var isOpenURLSheetPresented: Bool = false
    @Published public internal(set) var networkStatus: NetworkPlaybackStatus = .idle
    @Published public internal(set) var recentStreamURLs: [String] = []
    @Published public var isAlwaysOnTop: Bool = false
    @Published public var isBorderlessWindow: Bool = false
    var preMiniPlayerAlwaysOnTop: Bool?
    var lastRequestedStreamURL: URL?
    var networkRetryTask: Task<Void, Never>?
    // Phase 11 Customization & QoL state (logic in PlayerViewModel+Customization.swift)
    @Published public internal(set) var playbackProfiles: [PlaybackProfileRecord] = PlaybackProfileRecord.builtInProfiles
    @Published public var sleepTimerOption: SleepTimerOption = .off
    @Published public internal(set) var sleepTimerRemainingSeconds: TimeInterval?
    @Published public internal(set) var activeSkipRange: MediaSkipRangeRecord?
    @Published public internal(set) var shortcutConflicts: [ShortcutConflict] = []
    var sleepTimerTask: Task<Void, Never>?
    public var sleepTimerTickInterval: Duration = .seconds(1)
    var lastAutoSkippedSignature: String?
    // Phase 3 track state (logic lives in PlayerViewModel+Tracks.swift)
    @Published public internal(set) var sidecarCandidates: [SidecarSubtitleCandidate] = []
    @Published public internal(set) var externalSubtitleSources: [TrackID: SubtitleSourceKind] = [:]
    @Published public internal(set) var trackNotice: String?
    var trackDraft: MediaTrackPreference?
    var activeExternalSubtitleID: TrackID?
    var sidecarPreferredLanguages: [String] = []

    private let engine: any PlaybackEngine
    public internal(set) var database: AppDatabase?
    public let databaseURL: URL?
    var session: (any PlaybackSession)?
    private var activeSecurityAccess: SecurityScopedAccessSession?
    private var cachedSecurityBookmarkData: Data?
    var activeSubtitleAccessSessions: [SecurityScopedAccessSession] = []
    private var observationTasks: [Task<Void, Never>] = []
    private var sessionStartupTask: Task<Void, Never>?
    private var hideControlsTask: Task<Void, Never>?
    private var hudTask: Task<Void, Never>?
    var positionPersistTask: Task<Void, Never>?
    private var inspectorPrefsSaveTask: Task<Void, Never>?
    var studyPrefsSaveTask: Task<Void, Never>?
    private var lastHoverActivityResetUptime: UInt64 = 0
    var lastPositionPersistUptime: UInt64 = 0
    private var pendingAutoAdvanceForMediaID: UUID?
    var activeLoadGeneration: UInt64 = 0
    var currentMediaPlayStartAt: Date?
    var watchedTracker = WatchedSegmentTracker()
    var studyTimer = StudySessionTimer()
    var studyTimerTickTask: Task<Void, Never>?
    var sleepObserverTokens: [NSObjectProtocol] = []
    private var memoryPressureSource: DispatchSourceMemoryPressure?
    var isShutDown = false
    var studyTimerPausedByVideoPause = false
    private var lastAuthoritativeEngineStatus: PlaybackStatus = .idle

    // BUG-10 & BUG-25: Serialized off-MainActor sequence-gated progress persistence
    public let progressPersistenceCoordinator = ProgressPersistenceCoordinator()
    public lazy var studyWorkspacePersistenceCoordinator = StudyWorkspacePersistenceCoordinator(
        gate: progressPersistenceCoordinator.gate
    )
    var studyPrefsSaveGeneration: UInt64 = 0
    var lastAppliedProgressUISequence: UInt64 = 0
    private var activeSessionLoadTask: Task<Void, Never>?

    // BUG-09 & BUG-27: Dirty-state flags for reliable shutdown & retry persistence
    var isVideoStudioDirty = false
    var isAudioStudioDirty = false
    var isSubtitleStyleDirty = false
    var isVolumePrefsDirty = false
    var isStudyWorkspacePrefsDirty = false
    var isTrackPrefsDirty = false
    var isGeneralPreferencesDirty = false
    var studyPrefsDirtyVersion: UInt64 = 0

    // BUG-11, BUG-16 & BUG-24: Generation-tagged coalescing pumps with pump-ID ownership
    var pendingVideoTransform: (transform: VideoTransformState, aspect: Double?, generation: UInt64)?
    var isVideoTransformPumpRunning = false
    var videoTransformPumpTask: Task<Void, Never>?
    var activeVideoTransformPumpID: UUID?

    var pendingVideoAdjustments: (adjustments: VideoAdjustmentState, generation: UInt64)?
    var isVideoAdjustmentsPumpRunning = false
    var videoAdjustmentsPumpTask: Task<Void, Never>?
    var activeVideoAdjustmentsPumpID: UUID?
    var videoStudioPersistTask: Task<Void, Never>?

    var pendingAudioProcessing: (state: AudioProcessingState, generation: UInt64)?
    var isAudioProcessingPumpRunning = false
    var audioProcessingPumpTask: Task<Void, Never>?
    var activeAudioProcessingPumpID: UUID?
    var audioStudioPersistTask: Task<Void, Never>?

    var pendingSubtitleStyle: (style: SubtitleStyle, generation: UInt64)?
    var isSubtitleStylePumpRunning = false
    var subtitleStylePumpTask: Task<Void, Never>?
    var activeSubtitleStylePumpID: UUID?

    var pendingSecondarySubtitlePosition: (percent: Int, generation: UInt64)?
    var isSecondarySubtitlePositionPumpRunning = false
    var secondarySubtitlePositionPumpTask: Task<Void, Never>?
    var activeSecondarySubtitlePositionPumpID: UUID?
    var subtitleStylePersistTask: Task<Void, Never>?

    var pendingVolumeTarget: (volume: Double, intentGen: UInt64, loadGen: UInt64)?
    var isVolumePumpRunning = false
    var volumePumpTask: Task<Void, Never>?
    var activeVolumePumpID: UUID?
    var volumePrefsPersistTask: Task<Void, Never>?

    // BUG-12 & BUG-23: Bounded seek pump with per-target intent generation & exact-seek precedence
    var seekGeneration: UInt64 = 0
    var pendingPreviewSeek: (seconds: TimeInterval, seekGen: UInt64, loadGen: UInt64)?
    var isPreviewSeekPumpRunning = false
    var isSeekPumpRunning = false
    var seekPumpTask: Task<Void, Never>?
    var activeSeekPumpID: UUID?
    var previewThrottleTask: Task<Void, Never>?
    var lastPreviewSeekUptime: UInt64 = 0
    var pendingExactSeekTarget: (seconds: TimeInterval, mode: SeekMode, seekGen: UInt64, intentGen: UInt64, loadGen: UInt64)?

    // BUG-13 & BUG-24: Per-field optimistic intent tracking & serialized transport intent pump
    enum TransportIntentKind: Sendable {
        case play
        case pause
        case stop
        case restart
    }
    struct PendingPlaybackIntents {
        var status: (value: PlaybackStatus, generation: UInt64)?
        var currentTime: (value: TimeInterval, generation: UInt64)?
        var playbackRate: (value: Double, generation: UInt64)?
        var isPitchPreserved: (value: Bool, generation: UInt64)?
        var volume: (value: Double, generation: UInt64)?
        var isMuted: (value: Bool, generation: UInt64)?
    }
    var pendingIntents = PendingPlaybackIntents()
    var playbackIntentGeneration: UInt64 = 0
    var pendingTransportIntent: (kind: TransportIntentKind, generation: UInt64, loadGen: UInt64, seekGen: UInt64)?
    var isTransportPumpRunning = false
    var transportPumpTask: Task<Void, Never>?
    var activeTransportPumpID: UUID?

    public static let playlistExtensions: Set<String> = ["m3u", "m3u8"]
    public static let subtitleExtensions: Set<String> = ["srt", "vtt", "ass", "ssa"]

    public init(
        engine: any PlaybackEngine,
        database: AppDatabase? = nil,
        databaseURL: URL? = nil,
        databaseStartupError: String? = nil
    ) {
        self.engine = engine
        self.database = database
        self.databaseURL = databaseURL
        self.timelineThumbnailService = TimelineThumbnailService()
        if let snapshot = try? database?.loadStartupSnapshot(recentLimit: 12) {
            self.preferences = snapshot.preferences
            self.recentSessions = snapshot.recentSessions
            self.studyWorkspacePreferences = snapshot.studyWorkspacePreferences
            if !snapshot.videoPresets.isEmpty {
                self.videoPresets = snapshot.videoPresets
            }
            self.zoomPersistencePolicy = snapshot.zoomPersistencePolicy
            if !snapshot.audioPresets.isEmpty {
                self.audioPresets = snapshot.audioPresets
            }
            if !snapshot.playbackProfiles.isEmpty {
                self.playbackProfiles = snapshot.playbackProfiles
            }
        } else {
            self.preferences = PlayerPreferences()
        }
        self.timelineFilter.showHoverThumbnails = self.preferences.showHoverThumbnails
        self.shortcutConflicts = ShortcutConflictDetector.conflicts(in: self.preferences.customShortcuts)
        if let databaseStartupError {
            self.persistenceWarningBanner = databaseStartupError
            self.lastErrorBanner = databaseStartupError
        } else if let recovery = database?.interruptedRestoreRecovery {
            self.persistenceWarningBanner = recovery.userMessage
        }
        if let db = database {
            Task.detached(priority: .utility) {
                try? db.finalizeOrphanedActiveStudySessions()
            }
        }
        installMemoryPressureMonitor()
    }

    private func installMemoryPressureMonitor() {
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            Task { @MainActor [weak self] in
                self?.handleMemoryPressure()
            }
        }
        source.resume()
        memoryPressureSource = source
    }

    public func handleMemoryPressure() {
        hoverPreview.thumbnail = nil
        hoverPreview.thumbnailTime = nil
        hoverPreview.isLoading = false
        libraryPosterCache.removeAll(keepingCapacity: false)
        libraryPosterOrder.removeAll(keepingCapacity: false)
        let service = timelineThumbnailService
        Task.detached(priority: .utility) {
            _ = await service.clearAllCache()
        }
    }

    public func ensureSessionStarted() async -> (any VideoRenderHost)? {
        guard !isShutDown else { return nil }
        if let renderHost {
            return renderHost
        }
        if let existingTask = sessionStartupTask {
            await existingTask.value
            return renderHost
        }
        let task = Task<Void, Never> { @MainActor [weak self] in
            guard let self, !self.isShutDown else { return }
            if self.renderHost != nil { return }
            if let session = self.session {
                self.renderHost = session.makeRenderHost()
                return
            }
            do {
                let initialConfig = InitialPlaybackConfig(
                    playbackRate: self.preferences.preferredPlaybackSpeed,
                    isPitchPreserved: self.preferences.preservePitch,
                    volume: self.preferences.rememberVolume ? self.preferences.defaultVolume : nil
                )
                let newSession = try await self.engine.makeSession(initialConfig: initialConfig)
                guard !self.isShutDown else {
                    await newSession.shutdown()
                    return
                }
                self.session = newSession
                self.startObserving(session: newSession)
                self.renderHost = newSession.makeRenderHost()
            } catch {
                self.lastErrorBanner = error.localizedDescription
            }
        }
        sessionStartupTask = task
        await task.value
        sessionStartupTask = nil
        return renderHost
    }

    // MARK: - Opening, Queues & Playlists

    public func openRecentSession(_ record: RecentMediaSessionRecord) async {
        guard let url = URL(string: record.urlString) else {
            lastErrorBanner = "Invalid recent media URL."
            return
        }
        if record.requiresReauthorization || NetworkURLValidator.isNonReplayablePersistedURL(url) {
            networkStatus = .failed("Credentials were removed for privacy — re-enter an authorized stream URL to play.")
            lastErrorBanner = "Credentials were removed from this recent stream URL for privacy. Re-enter an authorized stream URL to play."
            isOpenURLSheetPresented = true
            notifyUserActivity(showControls: true)
            return
        }
        if url.isFileURL {
            await openFile(url: url)
        } else {
            await openNetworkStream(url.absoluteString)
        }
    }

    public func openFile(url: URL) async {
        await openFiles(urls: [url], replaceQueue: true)
    }

    public func openFiles(urls: [URL], replaceQueue: Bool = true) async {
        var expanded: [QueueItem] = []
        for url in urls {
            let ext = url.pathExtension.lowercased()
            if Self.playlistExtensions.contains(ext) {
                let parsed = parsePlaylist(at: url)
                expanded.append(contentsOf: parsed)
            } else {
                expanded.append(QueueItem(url: url, title: url.lastPathComponent))
            }
        }
        guard !expanded.isEmpty else {
            lastErrorBanner = PlaybackError.fileNotFound("No playable local items found.").localizedDescription
            return
        }

        if replaceQueue {
            queue.setQueue(expanded, startAt: 0)
            if let first = queue.currentItem {
                await loadQueueItem(first, allowResume: true)
            }
        } else {
            let wasEmpty = queue.currentItem == nil
            queue.enqueue(expanded)
            if wasEmpty, let first = queue.currentItem {
                await loadQueueItem(first, allowResume: true)
            } else {
                showHUD(symbol: "text.badge.plus", text: "Added \(expanded.count) to Queue")
            }
        }
    }

    public func enqueueFiles(urls: [URL]) async {
        await openFiles(urls: urls, replaceQueue: false)
    }

    public func playQueueItem(at index: Int) async {
        guard let item = queue.select(at: index) else { return }
        await loadQueueItem(item, allowResume: true)
    }

    public func removeQueueItem(at index: Int) async {
        let removingCurrent = queue.currentIndex == index
        queue.remove(at: index)
        if removingCurrent {
            if let next = queue.currentItem {
                await loadQueueItem(next, allowResume: false)
            } else {
                await stopPlayback()
            }
        }
    }

    public func moveQueueItems(fromOffsets source: IndexSet, toOffset destination: Int) {
        queue.move(fromOffsets: source, toOffset: destination)
    }

    public func clearQueue() {
        queue.clear()
    }

    public func nextItem(manual: Bool = true) async {
        guard let next = queue.advanceNext(manual: manual) else { return }
        await loadQueueItem(next, allowResume: !manual ? false : false)
    }

    public func previousItem() async {
        guard let prev = queue.advancePrevious() else { return }
        await loadQueueItem(prev, allowResume: false)
    }

    public func cycleRepeatMode() {
        queue.repeatMode = queue.repeatMode.next()
        showHUD(symbol: queue.repeatMode.systemImage, text: queue.repeatMode.displayTitle)
    }

    public func toggleShuffle() {
        queue.isShuffleEnabled.toggle()
        showHUD(symbol: "shuffle", text: queue.isShuffleEnabled ? "Shuffle On" : "Shuffle Off")
    }

    public func retryCurrentMedia() async {
        guard let url = state.media?.url else { return }
        await loadURLIntoSession(url, title: state.media?.title ?? url.lastPathComponent, allowResume: true)
    }

    private func parsePlaylist(at url: URL) -> [QueueItem] {
        let access = SecurityScopedAccessSession(url: url)
        defer { access.release() }
        guard let content = try? String(contentsOf: url, encoding: .utf8) else {
            lastErrorBanner = "Could not read playlist file: \(url.lastPathComponent)"
            return []
        }
        return M3UPlaylistParser.parse(contents: content, baseDirectory: url.deletingLastPathComponent(), includeRemoteURLs: true)
    }

    private func loadQueueItem(_ item: QueueItem, allowResume: Bool) async {
        await loadURLIntoSession(item.url, title: item.title, allowResume: allowResume)
    }

    private func detachAllPumpsForMediaTransition() {
        seekGeneration &+= 1
        pendingPreviewSeek = nil
        previewThrottleTask?.cancel()
        previewThrottleTask = nil
        isPreviewSeekPumpRunning = false
        pendingExactSeekTarget = nil
        activeSeekPumpID = nil
        isSeekPumpRunning = false
        seekPumpTask?.cancel()
        seekPumpTask = nil

        pendingVideoTransform = nil
        activeVideoTransformPumpID = nil
        isVideoTransformPumpRunning = false
        videoTransformPumpTask?.cancel()
        videoTransformPumpTask = nil

        pendingVideoAdjustments = nil
        activeVideoAdjustmentsPumpID = nil
        isVideoAdjustmentsPumpRunning = false
        videoAdjustmentsPumpTask?.cancel()
        videoAdjustmentsPumpTask = nil

        pendingAudioProcessing = nil
        activeAudioProcessingPumpID = nil
        isAudioProcessingPumpRunning = false
        audioProcessingPumpTask?.cancel()
        audioProcessingPumpTask = nil

        pendingSubtitleStyle = nil
        activeSubtitleStylePumpID = nil
        isSubtitleStylePumpRunning = false
        subtitleStylePumpTask?.cancel()
        subtitleStylePumpTask = nil

        pendingSecondarySubtitlePosition = nil
        activeSecondarySubtitlePositionPumpID = nil
        isSecondarySubtitlePositionPumpRunning = false
        secondarySubtitlePositionPumpTask?.cancel()
        secondarySubtitlePositionPumpTask = nil

        pendingVolumeTarget = nil
        activeVolumePumpID = nil
        isVolumePumpRunning = false
        volumePumpTask?.cancel()
        volumePumpTask = nil

        pendingTransportIntent = nil
        activeTransportPumpID = nil
        isTransportPumpRunning = false
        transportPumpTask?.cancel()
        transportPumpTask = nil
    }

    private func loadURLIntoSession(_ url: URL, title: String, allowResume: Bool) async {
        // Hold off periodic position persistence until the stored resume position has been read and applied.
        lastPositionPersistUptime = DispatchTime.now().uptimeNanoseconds
        lastErrorBanner = nil
        pendingIdentityResolution = nil
        missingMediaItem = nil
        pendingAutoAdvanceForMediaID = nil
        activeLoadGeneration &+= 1
        let loadGeneration = activeLoadGeneration
        session?.setActiveMediaGeneration(loadGeneration)
        detachAllPumpsForMediaTransition()
        pendingIntents = PendingPlaybackIntents()
        lastAuthoritativeEngineStatus = .idle
        studyTimerPausedByVideoPause = false
        if url.isFileURL || url != lastRequestedStreamURL {
            networkRetryTask?.cancel()
            networkRetryTask = nil
        }

        flushStudyStateBeforeMediaSwitch()

        if !url.isFileURL && NetworkURLValidator.isNonReplayablePersistedURL(url) {
            networkStatus = .failed("Credentials were removed for privacy — re-enter an authorized stream URL to play.")
            lastErrorBanner = "Credentials were removed from this recent stream URL for privacy. Re-enter an authorized stream URL to play."
            isOpenURLSheetPresented = true
            notifyUserActivity(showControls: true)
            return
        }

        // If a known local path no longer exists on disk, preserve study records and present Missing Media + Relink.
        if url.isFileURL && !FileManager.default.fileExists(atPath: url.path) {
            if let (_, locs) = try? database?.fetchAllMediaItemsAndLocations(),
               let missingLoc = locs.first(where: { $0.urlString == url.standardizedFileURL.absoluteString }),
               let missingItem = try? database?.fetchMediaItem(id: missingLoc.mediaItemID) {
                try? database?.markMediaLocationState(mediaItemID: missingItem.id, availability: .missing)
                missingMediaItem = missingItem
                activeMediaItemID = nil
                activeMediaItem = nil
                clearStudyCollections()
                lastErrorBanner = "Media file missing: \(url.lastPathComponent). Use Locate & Relink File to preserve all study data."
                notifyUserActivity(showControls: true)
                return
            }
            lastErrorBanner = PlaybackError.fileNotFound(url.lastPathComponent).localizedDescription
            notifyUserActivity(showControls: true)
            return
        }

        _ = await ensureSessionStarted()
        guard loadGeneration == activeLoadGeneration, let session else { return }
        session.setActiveMediaGeneration(loadGeneration)

        let previousLoad = activeSessionLoadTask
        let loadTask = Task<Void, Never> { @MainActor [weak self] in
            if let previousLoad {
                await previousLoad.value
            }
            guard let self, loadGeneration == self.activeLoadGeneration, !self.isShutDown else { return }
            await self.performSerializedLoad(url: url, title: title, allowResume: allowResume, loadGeneration: loadGeneration, session: session)
        }
        activeSessionLoadTask = loadTask
        await loadTask.value
    }

    private func performSerializedLoad(
        url: URL,
        title: String,
        allowResume: Bool,
        loadGeneration: UInt64,
        session: any PlaybackSession
    ) async {
        guard loadGeneration == activeLoadGeneration, !isShutDown else { return }
        session.setActiveMediaGeneration(loadGeneration)

        activeSecurityAccess?.release()
        let access: SecurityScopedAccessSession? = url.isFileURL ? SecurityScopedAccessSession(url: url) : nil
        activeSecurityAccess = access
        if !url.isFileURL {
            lastRequestedStreamURL = url
            networkStatus = .connecting(attempt: 1)
        } else {
            lastRequestedStreamURL = nil
            networkStatus = .idle
        }

        // Run fingerprinting, identity resolution, security bookmarking, and study bundle loading
        // off-MainActor in parallel with session.load so libmpv starts decoding immediately.
        let db = self.database
        let identityTask = Task.detached(priority: .userInitiated) { () -> (
            bookmark: Data?,
            resolvedMediaID: UUID?,
            resolvedItem: MediaItemRecord?,
            pendingOutcome: MediaResolutionOutcome?,
            studyBundle: AppDatabase.StudyMediaBundle?,
            errorMessage: String?
        ) in
            let bookmark = access?.makeBookmarkData()
            guard url.isFileURL,
                  let sample = try? await MediaFingerprintService.sample(url: url),
                  let db else {
                return (bookmark, nil, nil, nil, nil, nil)
            }
            do {
                let outcome = try db.resolveIncomingMedia(url: url, sample: sample)
                switch outcome {
                case let .exactMatch(mediaID, needsLocationUpdate):
                    if needsLocationUpdate {
                        _ = try? db.relinkMediaItem(
                            mediaItemID: mediaID,
                            to: url,
                            title: nil,
                            sample: sample,
                            securityBookmarkData: bookmark
                        )
                    } else {
                        try? db.markMediaLocationState(mediaItemID: mediaID, availability: .available)
                    }
                    let item = try? db.fetchMediaItem(id: mediaID)
                    let bundle = try? db.loadStudyMediaBundle(mediaItemID: mediaID)
                    return (bookmark, mediaID, item, nil, bundle, nil)
                case .possibleRelink, .replacedAtPath, .ambiguousMatch:
                    return (bookmark, nil, nil, outcome, nil, nil)
                case let .newMedia(_, freshSample):
                    let created = try db.createMediaItem(
                        url: url,
                        title: title,
                        sample: freshSample,
                        securityBookmarkData: bookmark
                    )
                    let bundle = try? db.loadStudyMediaBundle(mediaItemID: created.id)
                    return (bookmark, created.id, created, nil, bundle, nil)
                }
            } catch {
                return (bookmark, nil, nil, nil, nil, "Media identity lookup failed: \(error.localizedDescription)")
            }
        }

        let descriptor = MediaDescriptor(id: UUID(), url: url, title: title)
        do {
            defer { identityTask.cancel() }
            try await session.load(media: descriptor, generation: loadGeneration)
            let identity = await identityTask.value
            guard loadGeneration == activeLoadGeneration, !isShutDown else { return }

            let bookmark = identity.bookmark
            cachedSecurityBookmarkData = bookmark
            if let errMsg = identity.errorMessage {
                persistenceWarningBanner = errMsg
            }
            pendingIdentityResolution = identity.pendingOutcome
            let resolvedMediaID = identity.resolvedMediaID
            activeMediaItemID = resolvedMediaID
            activeMediaItem = identity.resolvedItem
            if let resolvedMediaID, let bundle = identity.studyBundle {
                applyStudyMediaBundle(bundle, mediaID: resolvedMediaID)
            } else if let resolvedMediaID {
                loadStudyCollections(for: resolvedMediaID)
            } else {
                clearStudyCollections()
            }
            resolveNotebookForMedia(url: url, mediaKey: currentMediaKey)

            if abs(state.playbackRate - preferences.preferredPlaybackSpeed) > 0.001 {
                try? await session.setPlaybackRate(preferences.preferredPlaybackSpeed, generation: loadGeneration)
            }
            if state.isPitchPreserved != preferences.preservePitch {
                try? await session.setPitchPreservation(preferences.preservePitch, generation: loadGeneration)
            }
            if preferences.rememberVolume && abs(state.volume - preferences.defaultVolume) > 0.001 {
                try? await session.setVolume(preferences.defaultVolume, generation: loadGeneration)
            }

            var initialResumePos: TimeInterval = 0
            var initialResumeDur: TimeInterval = 0
            if allowResume && preferences.resumePlaybackBehavior && pendingIdentityResolution == nil {
                var resumePos: TimeInterval?
                var resumeDur: TimeInterval = 0
                if let resolvedMediaID,
                   let storedResume = try? database?.fetchResumePosition(mediaItemID: resolvedMediaID) {
                    resumePos = storedResume.positionSec
                    resumeDur = storedResume.durationSec
                } else if let previous = try? database?.fetchRecentSession(urlString: NetworkURLValidator.persistentSafeURLString(for: url)) {
                    resumePos = previous.lastPositionSeconds
                    resumeDur = previous.durationSeconds
                }
                if let pos = resumePos,
                   ResumePositionPolicy.shouldResume(position: pos, duration: resumeDur) {
                    initialResumePos = pos
                    initialResumeDur = resumeDur
                    // Wait until libmpv finishes FILE_LOADED before seeking so resume seeks are never discarded.
                    _ = await session.waitUntilMediaReady(timeout: 8)
                    if loadGeneration == activeLoadGeneration, !isShutDown {
                        try? await session.seek(to: pos, mode: .exact, generation: loadGeneration)
                        showHUD(symbol: "arrow.counterclockwise", text: "Resumed at \(TimecodeFormatter.format(pos))")
                    }
                }
            }

            lastPositionPersistUptime = DispatchTime.now().uptimeNanoseconds
            guard loadGeneration == activeLoadGeneration, !isShutDown else { return }
            if pendingIdentityResolution == nil {
                await applyTrackState(for: url, generation: loadGeneration)
                guard loadGeneration == activeLoadGeneration, !isShutDown else { return }
                await loadVideoStudioState(for: url, generation: loadGeneration)
                guard loadGeneration == activeLoadGeneration, !isShutDown else { return }
                await loadAudioStudioState(for: url, generation: loadGeneration)
                guard loadGeneration == activeLoadGeneration, !isShutDown else { return }
            } else {
                // While awaiting explicit user resolution (.possibleRelink / .replacedAtPath / .ambiguousMatch),
                // do not attach any prior path-keyed track, video studio, or audio studio preferences.
                await syncStateFromSession()
                guard loadGeneration == activeLoadGeneration, !isShutDown else { return }
                let safePendingKey = NetworkURLValidator.persistentSafeURLString(for: url)
                trackDraft = MediaTrackPreference(mediaKey: "pending:\(safePendingKey)", fileSize: Self.fileSize(of: url))
                await loadVideoStudioState(for: nil, generation: loadGeneration)
                guard loadGeneration == activeLoadGeneration, !isShutDown else { return }
                await loadAudioStudioState(for: nil, generation: loadGeneration)
                guard loadGeneration == activeLoadGeneration, !isShutDown else { return }
            }

            auxiliaryInfo = nil
            let auxTaskURL = url
            Task { @MainActor [weak self] in
                let aux = await AVFoundationAuxiliaryInspector.inspectIfSupported(url: auxTaskURL)
                guard let self, loadGeneration == self.activeLoadGeneration, !self.isShutDown else { return }
                self.auxiliaryInfo = aux
            }

            currentMediaPlayStartAt = Date()
            let persisted = NetworkURLValidator.persistentRepresentation(for: url)
            let record = RecentMediaSessionRecord(
                urlString: persisted.urlString,
                title: url.isFileURL ? descriptor.title : persisted.displayTitle,
                lastPositionSeconds: initialResumePos,
                durationSeconds: state.duration > 0 ? state.duration : initialResumeDur,
                lastOpenedAt: Date(),
                securityBookmarkData: bookmark,
                requiresReauthorization: persisted.requiresReauthorization
            )
            enqueueRecentSessionOpenWrite(record)
            notifyUserActivity(showControls: true)
        } catch {
            guard loadGeneration == activeLoadGeneration else { return }
            if !url.isFileURL {
                networkStatus = .failed(error.localizedDescription)
            }
            lastErrorBanner = error.localizedDescription
            notifyUserActivity(showControls: true)
        }
    }

    private func enqueueRecentSessionOpenWrite(_ record: RecentMediaSessionRecord) {
        let db = self.database
        let coordinator = progressPersistenceCoordinator
        let (seq, dbGen) = coordinator.gate.allocateSequence(forced: false)
        let payload = ProgressWritePayload(
            sequence: seq,
            dbGeneration: dbGen,
            forced: false,
            recentRecord: record,
            activeMediaItemID: nil,
            resumeRecord: nil,
            watchedIntervals: nil,
            historyEntry: nil
        )
        let task = coordinator.enqueue(payload, database: db)
        Task { @MainActor [weak self] in
            do {
                let result = try await task.value
                if case let .committed(updatedRecent) = result {
                    guard let self,
                          coordinator.gate.currentDatabaseGeneration() == dbGen,
                          seq >= self.lastAppliedProgressUISequence else { return }
                    self.lastAppliedProgressUISequence = seq
                    self.recentSessions = updatedRecent
                }
            } catch {
                guard let self,
                      coordinator.gate.currentDatabaseGeneration() == dbGen,
                      seq >= self.lastAppliedProgressUISequence else { return }
                self.persistenceWarningBanner = "Could not update recent history: \(error.localizedDescription)"
            }
        }
    }

    // MARK: - Transport, Speed, Stepping, Audio/Subtitles

    func syncStateFromSession() async {
        guard let session else { return }
        let expectedLoadGen = activeLoadGeneration
        let authoritative = await session.currentState()
        guard expectedLoadGen == activeLoadGeneration, !isShutDown else { return }
        applyAuthoritativeEngineState(authoritative)
    }

    func applyAuthoritativeEngineState(_ incoming: PlaybackState) {
        if incoming.mediaGeneration != 0 && incoming.mediaGeneration != activeLoadGeneration {
            return
        }
        let prevAuthStatus = lastAuthoritativeEngineStatus
        lastAuthoritativeEngineStatus = incoming.status
        var merged = incoming
        if let statusIntent = pendingIntents.status {
            merged.status = statusIntent.value
        }
        if let timeIntent = pendingIntents.currentTime {
            merged.currentTime = timeIntent.value
        }
        if let rateIntent = pendingIntents.playbackRate {
            merged.playbackRate = rateIntent.value
        }
        if let pitchIntent = pendingIntents.isPitchPreserved {
            merged.isPitchPreserved = pitchIntent.value
        }
        if let volIntent = pendingIntents.volume {
            merged.volume = volIntent.value
        }
        if let mutedIntent = pendingIntents.isMuted {
            merged.isMuted = mutedIntent.value
        }
        setState(merged)
        handleAuthoritativeStatusTransition(from: prevAuthStatus, to: incoming.status)
    }

    func handleAuthoritativeStatusTransition(from prevAuthStatus: PlaybackStatus, to newStatus: PlaybackStatus) {
        if case let .failed(err) = newStatus {
            lastErrorBanner = err.localizedDescription
            if controlsVisibilityState == .autoHidden {
                setControlsVisibilityState(.visible)
            }
            if isStudyTimerRunning && !studyWorkspacePreferences.timerContinuesDuringVideoPause {
                pauseStudyTimerForVideoPauseIfNeeded()
            }
            return
        }

        guard prevAuthStatus != newStatus else { return }

        switch newStatus {
        case .paused, .ended:
            hideControlsTask?.cancel()
            if controlsVisibilityState == .autoHidden {
                setControlsVisibilityState(.visible)
            }
            persistCurrentPositionIfNeeded(force: true)
            if isStudyTimerRunning && !studyWorkspacePreferences.timerContinuesDuringVideoPause {
                pauseStudyTimerForVideoPauseIfNeeded()
            }
        case .idle:
            if prevAuthStatus == .playing || prevAuthStatus == .paused || prevAuthStatus == .buffering {
                hideControlsTask?.cancel()
                if controlsVisibilityState == .autoHidden {
                    setControlsVisibilityState(.visible)
                }
                if isStudyTimerRunning && !studyWorkspacePreferences.timerContinuesDuringVideoPause {
                    pauseStudyTimerForVideoPauseIfNeeded()
                }
            }
        case .buffering:
            if prevAuthStatus == .playing,
               isStudyTimerRunning,
               !studyWorkspacePreferences.timerContinuesDuringVideoPause {
                pauseStudyTimerForVideoPauseIfNeeded()
            }
        case .playing:
            scheduleControlsAutoHide()
            if activeStudySession != nil &&
                !isStudyTimerRunning &&
                studyTimerPausedByVideoPause &&
                !studyWorkspacePreferences.timerContinuesDuringVideoPause {
                resumeStudyTimerFromVideoResumeIfNeeded()
            }
        case .loading, .failed:
            break
        }
    }

    public func togglePlayPause() async {
        guard session != nil, state.media != nil else { return }
        if state.status == .ended {
            await restartCurrentMedia()
            return
        }
        let targetStatus: PlaybackStatus = (state.status == .playing) ? .paused : .playing
        await enqueueTransportIntent(targetStatus == .playing ? .play : .pause, optimisticStatus: targetStatus)
    }

    public func play() async {
        guard session != nil, state.media != nil else { return }
        await enqueueTransportIntent(.play, optimisticStatus: .playing)
    }

    public func pause() async {
        guard session != nil, state.media != nil else { return }
        await enqueueTransportIntent(.pause, optimisticStatus: .paused)
    }

    public func restartCurrentMedia() async {
        guard session != nil, state.media != nil else { return }
        seekGeneration &+= 1
        let mySeekGen = seekGeneration
        pendingPreviewSeek = nil
        previewThrottleTask?.cancel()
        previewThrottleTask = nil
        isPreviewSeekPumpRunning = false
        pendingExactSeekTarget = nil

        playbackIntentGeneration &+= 1
        let gen = playbackIntentGeneration
        let loadGen = activeLoadGeneration
        pendingIntents.currentTime = (0, gen)
        pendingIntents.status = (.playing, gen)
        var optimistic = state
        optimistic.currentTime = 0
        optimistic.status = .playing
        setState(optimistic)
        notifyUserActivity(showControls: true)

        pendingTransportIntent = (.restart, gen, loadGen, mySeekGen)
        await runTransportPumpIfNeeded()
    }

    public func stopPlayback() async {
        persistCurrentPositionIfNeeded(force: true)
        seekGeneration &+= 1
        let mySeekGen = seekGeneration
        pendingPreviewSeek = nil
        previewThrottleTask?.cancel()
        previewThrottleTask = nil
        isPreviewSeekPumpRunning = false
        pendingExactSeekTarget = nil

        guard session != nil else {
            var optimistic = state
            optimistic.status = .idle
            optimistic.currentTime = 0
            setState(optimistic)
            if controlsVisibilityState == .autoHidden {
                setControlsVisibilityState(.visible)
            }
            return
        }
        playbackIntentGeneration &+= 1
        let gen = playbackIntentGeneration
        let loadGen = activeLoadGeneration
        pendingIntents.status = (.idle, gen)
        pendingIntents.currentTime = (0, gen)
        var optimistic = state
        optimistic.status = .idle
        optimistic.currentTime = 0
        setState(optimistic)
        if controlsVisibilityState == .autoHidden {
            setControlsVisibilityState(.visible)
        }

        pendingTransportIntent = (.stop, gen, loadGen, mySeekGen)
        await runTransportPumpIfNeeded()
    }

    private func enqueueTransportIntent(_ kind: TransportIntentKind, optimisticStatus: PlaybackStatus) async {
        playbackIntentGeneration &+= 1
        let gen = playbackIntentGeneration
        let loadGen = activeLoadGeneration
        let seekGen = seekGeneration
        pendingIntents.status = (optimisticStatus, gen)
        var optimistic = state
        optimistic.status = optimisticStatus
        setState(optimistic)
        notifyUserActivity(showControls: true)

        pendingTransportIntent = (kind, gen, loadGen, seekGen)
        await runTransportPumpIfNeeded()
    }

    private func runTransportPumpIfNeeded() async {
        if isTransportPumpRunning {
            await transportPumpTask?.value
            return
        }
        isTransportPumpRunning = true
        let myPumpID = UUID()
        activeTransportPumpID = myPumpID
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.activeTransportPumpID == myPumpID {
                    self.isTransportPumpRunning = false
                    self.transportPumpTask = nil
                    self.activeTransportPumpID = nil
                }
            }
            while let intent = self.pendingTransportIntent {
                self.pendingTransportIntent = nil
                guard self.activeTransportPumpID == myPumpID,
                      intent.loadGen == self.activeLoadGeneration,
                      !self.isShutDown,
                      let session = self.session else {
                    if self.pendingIntents.status?.generation == intent.generation {
                        self.pendingIntents.status = nil
                    }
                    if intent.kind == .restart || intent.kind == .stop,
                       self.pendingIntents.currentTime?.generation == intent.generation {
                        self.pendingIntents.currentTime = nil
                    }
                    continue
                }
                if (intent.kind == .stop || intent.kind == .restart), let seekTask = self.seekPumpTask {
                    await seekTask.value
                    guard self.activeTransportPumpID == myPumpID,
                          intent.loadGen == self.activeLoadGeneration,
                          !self.isShutDown else {
                        if self.pendingIntents.status?.generation == intent.generation {
                            self.pendingIntents.status = nil
                        }
                        if self.pendingIntents.currentTime?.generation == intent.generation {
                            self.pendingIntents.currentTime = nil
                        }
                        continue
                    }
                }
                do {
                    switch intent.kind {
                    case .play:
                        try await session.play(generation: intent.loadGen)
                    case .pause:
                        try await session.pause(generation: intent.loadGen)
                    case .stop:
                        if intent.seekGen == self.seekGeneration {
                            try await session.stop(generation: intent.loadGen)
                        }
                    case .restart:
                        if intent.seekGen == self.seekGeneration {
                            try await session.seek(to: 0, mode: .exact, generation: intent.loadGen)
                            guard intent.loadGen == self.activeLoadGeneration,
                                  intent.seekGen == self.seekGeneration,
                                  !self.isShutDown else { break }
                            try await session.play(generation: intent.loadGen)
                        }
                    }
                } catch {
                    if intent.loadGen == self.activeLoadGeneration {
                        self.lastErrorBanner = error.localizedDescription
                    }
                }
                if self.pendingIntents.status?.generation == intent.generation {
                    self.pendingIntents.status = nil
                }
                if (intent.kind == .restart || intent.kind == .stop),
                   self.pendingIntents.currentTime?.generation == intent.generation {
                    self.pendingIntents.currentTime = nil
                }
                if self.pendingTransportIntent == nil && intent.loadGen == self.activeLoadGeneration && !self.isShutDown {
                    await self.syncStateFromSession()
                }
            }
        }
        transportPumpTask = task
        await task.value
    }

    public func seek(to seconds: TimeInterval, mode: SeekMode = .exact) async {
        seekGeneration &+= 1
        let mySeekGen = seekGeneration
        let myLoadGen = activeLoadGeneration

        pendingPreviewSeek = nil
        previewThrottleTask?.cancel()
        previewThrottleTask = nil
        isPreviewSeekPumpRunning = false

        let clamped: TimeInterval
        if state.duration > 0 {
            clamped = max(0, min(state.duration, seconds))
        } else {
            clamped = max(0, seconds)
        }
        playbackIntentGeneration &+= 1
        let intentGen = playbackIntentGeneration
        pendingIntents.currentTime = (clamped, intentGen)
        var optimistic = state
        optimistic.currentTime = clamped
        setState(optimistic)
        notifyUserActivity(showControls: true)

        guard session != nil else {
            if pendingIntents.currentTime?.generation == intentGen {
                pendingIntents.currentTime = nil
            }
            return
        }

        pendingExactSeekTarget = (clamped, mode, mySeekGen, intentGen, myLoadGen)
        await runSeekPumpIfNeeded()
    }

    /// Coalesced keyframe preview seek used during active scrubber dragging.
    public func scrubPreviewSeek(to seconds: TimeInterval) {
        guard !isShutDown, session != nil else { return }
        let clamped = state.duration > 0 ? max(0, min(state.duration, seconds)) : max(0, seconds)
        pendingPreviewSeek = (clamped, seekGeneration, activeLoadGeneration)
        isPreviewSeekPumpRunning = true
        if !isSeekPumpRunning {
            Task { @MainActor [weak self] in
                await self?.runSeekPumpIfNeeded()
            }
        }
    }

    private func runSeekPumpIfNeeded() async {
        if isSeekPumpRunning {
            await seekPumpTask?.value
            return
        }
        isSeekPumpRunning = true
        let myPumpID = UUID()
        activeSeekPumpID = myPumpID
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.activeSeekPumpID == myPumpID {
                    self.isSeekPumpRunning = false
                    self.seekPumpTask = nil
                    self.activeSeekPumpID = nil
                    self.isPreviewSeekPumpRunning = false
                    self.previewThrottleTask = nil
                }
            }
            while self.pendingExactSeekTarget != nil || self.pendingPreviewSeek != nil {
                guard self.activeSeekPumpID == myPumpID, !self.isShutDown else { break }

                if let target = self.pendingExactSeekTarget {
                    self.pendingExactSeekTarget = nil
                    self.pendingPreviewSeek = nil
                    self.isPreviewSeekPumpRunning = false

                    guard target.loadGen == self.activeLoadGeneration,
                          target.seekGen == self.seekGeneration,
                          let session = self.session else {
                        if self.pendingIntents.currentTime?.generation == target.intentGen {
                            self.pendingIntents.currentTime = nil
                        }
                        continue
                    }
                    do {
                        try await session.seek(to: target.seconds, mode: target.mode, generation: target.loadGen)
                    } catch {
                        if target.loadGen == self.activeLoadGeneration {
                            self.lastErrorBanner = error.localizedDescription
                        }
                    }
                    if self.pendingIntents.currentTime?.generation == target.intentGen {
                        self.pendingIntents.currentTime = nil
                    }
                    if self.pendingExactSeekTarget == nil,
                       target.loadGen == self.activeLoadGeneration,
                       target.seekGen == self.seekGeneration,
                       !self.isShutDown {
                        await self.syncStateFromSession()
                    }
                } else if let preview = self.pendingPreviewSeek {
                    self.pendingPreviewSeek = nil
                    guard preview.loadGen == self.activeLoadGeneration,
                          preview.seekGen == self.seekGeneration,
                          let session = self.session else {
                        continue
                    }
                    let now = DispatchTime.now().uptimeNanoseconds
                    let elapsed = now &- self.lastPreviewSeekUptime
                    if elapsed < 75_000_000 {
                        let waitNs = 75_000_000 - elapsed
                        let throttle = Task<Void, Never> {
                            try? await Task.sleep(nanoseconds: waitNs)
                        }
                        self.previewThrottleTask = throttle
                        await throttle.value
                        self.previewThrottleTask = nil
                        guard self.activeSeekPumpID == myPumpID,
                              !self.isShutDown,
                              self.pendingExactSeekTarget == nil,
                              preview.loadGen == self.activeLoadGeneration,
                              preview.seekGen == self.seekGeneration else {
                            continue
                        }
                    }
                    let latestPreview = self.pendingPreviewSeek ?? preview
                    self.pendingPreviewSeek = nil
                    guard latestPreview.loadGen == self.activeLoadGeneration,
                          latestPreview.seekGen == self.seekGeneration,
                          !self.isShutDown else {
                        continue
                    }
                    self.lastPreviewSeekUptime = DispatchTime.now().uptimeNanoseconds
                    try? await session.seek(to: latestPreview.seconds, mode: .approximate, generation: latestPreview.loadGen)
                    if self.pendingPreviewSeek == nil {
                        self.isPreviewSeekPumpRunning = false
                    }
                }
            }
        }
        seekPumpTask = task
        await task.value
    }

    public func seekBy(delta: TimeInterval, showOverlay: Bool = true) async {
        let target = state.currentTime + delta
        await seek(to: target, mode: .exact)
        if showOverlay {
            let sign = delta >= 0 ? "+" : ""
            showHUD(symbol: delta >= 0 ? "goforward" : "gobackward", text: "\(sign)\(Int(delta))s")
        }
    }

    public func seekShort(forward: Bool) async {
        let delta = forward ? preferences.shortSeekInterval : -preferences.shortSeekInterval
        await seekBy(delta: delta, showOverlay: true)
    }

    public func seekLong(forward: Bool) async {
        let delta = forward ? preferences.longSeekInterval : -preferences.longSeekInterval
        await seekBy(delta: delta, showOverlay: true)
    }

    public func stepFrameForward() async {
        let loadGen = activeLoadGeneration
        do {
            try await session?.stepFrameForward(generation: loadGen)
            guard loadGen == activeLoadGeneration, !isShutDown else { return }
            await syncStateFromSession()
            showHUD(symbol: "forward.frame.fill", text: "Frame Forward")
            notifyUserActivity(showControls: true)
        } catch {
            if loadGen == activeLoadGeneration {
                lastErrorBanner = error.localizedDescription
            }
        }
    }

    public func stepFrameBackward() async {
        let loadGen = activeLoadGeneration
        do {
            try await session?.stepFrameBackward(generation: loadGen)
            guard loadGen == activeLoadGeneration, !isShutDown else { return }
            await syncStateFromSession()
            showHUD(symbol: "backward.frame.fill", text: "Frame Backward")
            notifyUserActivity(showControls: true)
        } catch {
            if loadGen == activeLoadGeneration {
                lastErrorBanner = error.localizedDescription
            }
        }
    }

    public func setPlaybackRate(_ rate: Double, persistAsDefault: Bool = true) async {
        let clamped = PlaybackSpeedPreset.clamp(rate)
        playbackIntentGeneration &+= 1
        let gen = playbackIntentGeneration
        let loadGen = activeLoadGeneration
        pendingIntents.playbackRate = (clamped, gen)
        var optimistic = state
        optimistic.playbackRate = clamped
        setState(optimistic)
        showHUD(symbol: "gauge.with.dots.needle.67percent", text: PlaybackSpeedPreset.format(clamped))
        notifyUserActivity(showControls: true)
        if persistAsDefault {
            preferences.preferredPlaybackSpeed = clamped
            persistPreferences()
        }
        do {
            try await session?.setPlaybackRate(clamped, generation: loadGen)
        } catch {
            if loadGen == activeLoadGeneration {
                lastErrorBanner = error.localizedDescription
            }
        }
        if pendingIntents.playbackRate?.generation == gen {
            pendingIntents.playbackRate = nil
        }
        if loadGen == activeLoadGeneration, !isShutDown {
            await syncStateFromSession()
        }
    }

    public func stepPlaybackRate(delta: Double) async {
        let next = PlaybackSpeedPreset.step(from: state.playbackRate, delta: delta)
        await setPlaybackRate(next, persistAsDefault: true)
    }

    public func setPreservePitch(_ enabled: Bool) async {
        playbackIntentGeneration &+= 1
        let gen = playbackIntentGeneration
        let loadGen = activeLoadGeneration
        pendingIntents.isPitchPreserved = (enabled, gen)
        var optimistic = state
        optimistic.isPitchPreserved = enabled
        setState(optimistic)
        preferences.preservePitch = enabled
        audioProcessingState.isPitchPreserved = enabled
        persistPreferences()
        persistCurrentAudioStudioState()
        showHUD(symbol: "tuningfork", text: enabled ? "Pitch Correction On" : "Pitch Correction Off")
        do {
            try await session?.setPitchPreservation(enabled, generation: loadGen)
        } catch {
            if loadGen == activeLoadGeneration {
                lastErrorBanner = error.localizedDescription
            }
        }
        if pendingIntents.isPitchPreserved?.generation == gen {
            pendingIntents.isPitchPreserved = nil
        }
        if loadGen == activeLoadGeneration, !isShutDown {
            await syncStateFromSession()
        }
    }

    public func setVolume(_ value: Double) async {
        let clamped = max(0, min(1, value))
        playbackIntentGeneration &+= 1
        let intentGen = playbackIntentGeneration
        let loadGen = activeLoadGeneration
        pendingIntents.volume = (clamped, intentGen)
        var optimistic = state
        optimistic.volume = clamped
        setState(optimistic)
        showHUD(symbol: clamped <= 0.001 ? "speaker.slash.fill" : "speaker.wave.2.fill", text: "Volume \(Int((clamped * 100).rounded()))%")
        notifyUserActivity(showControls: true)

        if preferences.rememberVolume {
            preferences.defaultVolume = clamped
            isVolumePrefsDirty = true
            volumePrefsPersistTask?.cancel()
            volumePrefsPersistTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled, let self else { return }
                self.volumePrefsPersistTask = nil
                if self.persistPreferences() {
                    self.isVolumePrefsDirty = false
                }
            }
        }

        guard session != nil else {
            if pendingIntents.volume?.generation == intentGen {
                pendingIntents.volume = nil
            }
            return
        }

        pendingVolumeTarget = (clamped, intentGen, loadGen)
        guard !isVolumePumpRunning else {
            await volumePumpTask?.value
            return
        }
        isVolumePumpRunning = true
        let myPumpID = UUID()
        activeVolumePumpID = myPumpID
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.activeVolumePumpID == myPumpID {
                    self.isVolumePumpRunning = false
                    self.volumePumpTask = nil
                    self.activeVolumePumpID = nil
                }
            }
            while let next = self.pendingVolumeTarget {
                self.pendingVolumeTarget = nil
                guard self.activeVolumePumpID == myPumpID,
                      next.loadGen == self.activeLoadGeneration,
                      !self.isShutDown,
                      let session = self.session else {
                    if self.pendingIntents.volume?.generation == next.intentGen {
                        self.pendingIntents.volume = nil
                    }
                    continue
                }
                do {
                    try await session.setVolume(next.volume, generation: next.loadGen)
                } catch {
                    if next.loadGen == self.activeLoadGeneration {
                        self.lastErrorBanner = error.localizedDescription
                    }
                }
                if self.pendingIntents.volume?.generation == next.intentGen {
                    self.pendingIntents.volume = nil
                }
                if self.pendingVolumeTarget == nil,
                   next.loadGen == self.activeLoadGeneration,
                   !self.isShutDown {
                    await self.syncStateFromSession()
                }
            }
        }
        volumePumpTask = task
        await task.value
    }

    public func adjustVolume(delta: Double) async {
        await setVolume(state.volume + delta)
    }

    public func setMuted(_ muted: Bool) async {
        playbackIntentGeneration &+= 1
        let gen = playbackIntentGeneration
        let loadGen = activeLoadGeneration
        pendingIntents.isMuted = (muted, gen)
        var optimistic = state
        optimistic.isMuted = muted
        setState(optimistic)
        showHUD(symbol: muted ? "speaker.slash.fill" : "speaker.wave.2.fill", text: muted ? "Muted" : "Unmuted")
        notifyUserActivity(showControls: true)
        do {
            try await session?.setMuted(muted, generation: loadGen)
        } catch {
            if loadGen == activeLoadGeneration {
                lastErrorBanner = error.localizedDescription
            }
        }
        if pendingIntents.isMuted?.generation == gen {
            pendingIntents.isMuted = nil
        }
        if loadGen == activeLoadGeneration, !isShutDown {
            await syncStateFromSession()
        }
    }

    public func toggleMute() async {
        await setMuted(!state.isMuted)
    }

    // MARK: - A-B Loop

    public func setABLoopA(at seconds: TimeInterval? = nil) async {
        let pointA = max(0, seconds ?? state.currentTime)
        let currentB = state.abLoopB.map { max(pointA, $0) }
        let loadGen = activeLoadGeneration
        do {
            try await session?.setABLoop(a: pointA, b: currentB, generation: loadGen)
            guard loadGen == activeLoadGeneration, !isShutDown else { return }
            await syncStateFromSession()
            showHUD(symbol: "repeat.circle", text: "Loop A: \(TimecodeFormatter.format(pointA))")
        } catch {
            if loadGen == activeLoadGeneration {
                lastErrorBanner = error.localizedDescription
            }
        }
    }

    public func setABLoopB(at seconds: TimeInterval? = nil) async {
        let pointB = max(0, seconds ?? state.currentTime)
        let pointA = state.abLoopA ?? 0
        let loadGen = activeLoadGeneration
        do {
            let finalA = min(pointA, pointB)
            let finalB = max(pointA, pointB)
            try await session?.setABLoop(a: finalA, b: finalB, generation: loadGen)
            guard loadGen == activeLoadGeneration, !isShutDown else { return }
            await syncStateFromSession()
            if finalB > finalA {
                saveActiveABLoopPreset(startSec: finalA, endSec: finalB)
            }
            showHUD(symbol: "repeat.circle.fill", text: "Loop \(TimecodeFormatter.format(finalA)) – \(TimecodeFormatter.format(finalB))")
        } catch {
            if loadGen == activeLoadGeneration {
                lastErrorBanner = error.localizedDescription
            }
        }
    }

    public func clearABLoop() async {
        let loadGen = activeLoadGeneration
        do {
            try await session?.setABLoop(a: nil, b: nil, generation: loadGen)
            guard loadGen == activeLoadGeneration, !isShutDown else { return }
            await syncStateFromSession()
            showHUD(symbol: "repeat.circle", text: "A–B Loop Cleared")
        } catch {
            if loadGen == activeLoadGeneration {
                lastErrorBanner = error.localizedDescription
            }
        }
    }

    public func cycleABLoop() async {
        if state.abLoopA == nil {
            await setABLoopA()
        } else if state.abLoopB == nil {
            await setABLoopB()
        } else {
            await clearABLoop()
        }
    }

    // MARK: - Window Modes, Auto-Hide Controls & Screenshots

    public func setLayoutMode(_ mode: WindowLayoutMode) {
        let previous = layoutMode
        isDraggingToolbox = false
        isResizingToolbox = false
        isPointerHoveringControls = false
        if previous != .theater && mode == .theater {
            preTheaterInspector = activeInspectorKind
            if preTheaterInspector != nil {
                toggleInspector(nil)
            }
        }
        layoutMode = mode
        if mode == .minimal || mode == .miniPlayer {
            isQueuePresented = false
            isSubtitleStudioPresented = false
            isVideoStudioPresented = false
            isAudioStudioPresented = false
            isStudyModePresented = false
        } else if (previous == .theater || previous == .miniPlayer) && mode == .standard {
            if let restore = preTheaterInspector {
                preTheaterInspector = nil
                toggleInspector(restore)
            }
        }
        showHUD(symbol: mode.systemImage, text: "\(mode.displayTitle) Layout")
        if mode == .minimal {
            notifyUserActivity(showControls: false)
        } else if controlsVisibilityState != .explicitlyHidden {
            notifyUserActivity(showControls: true)
        }
    }

    public func toggleTheaterMode() {
        setLayoutMode(layoutMode == .theater ? .standard : .theater)
    }

    public func toggleMinimalMode() {
        setLayoutMode(layoutMode == .minimal ? .standard : .minimal)
    }

    public func restoreStandardLayout() {
        isBorderlessWindow = false
        isAlwaysOnTop = false
        isDraggingToolbox = false
        isResizingToolbox = false
        let restore = preTheaterInspector ?? preMiniPlayerInspector
        preTheaterInspector = nil
        preMiniPlayerInspector = nil
        layoutMode = .standard
        if let restore {
            toggleInspector(restore)
        }
        setControlsVisibilityState(.visible)
        notifyUserActivity(showControls: true)
        showHUD(symbol: "rectangle", text: "Standard Layout Restored")
    }

    public var activeInspectorKind: InspectorKind? {
        if isStudyModePresented { return .study }
        if isVideoStudioPresented { return .video }
        if isAudioStudioPresented { return .audio }
        if isSubtitleStudioPresented { return .subtitle }
        if isQueuePresented { return .queue }
        return nil
    }

    public func toggleSidebarInspector() {
        if let current = activeInspectorKind {
            lastActiveInspector = current
            toggleInspector(nil)
        } else {
            if layoutMode == .minimal || layoutMode == .miniPlayer {
                setLayoutMode(.standard)
            }
            toggleInspector(lastActiveInspector)
        }
    }

    public func handleEscape(isWindowFullscreen: Bool) {
        if isLibraryPresented {
            isLibraryPresented = false
            scheduleControlsAutoHide()
            return
        }
        if isOpenURLSheetPresented {
            isOpenURLSheetPresented = false
            scheduleControlsAutoHide()
            return
        }
        if isBlindReviewPresented {
            isBlindReviewPresented = false
            scheduleControlsAutoHide()
            return
        }
        if isShortcutsPresented {
            isShortcutsPresented = false
            return
        }
        if isDiagnosticsPresented {
            isDiagnosticsPresented = false
            return
        }
        if isDelayPopoverPresented {
            isDelayPopoverPresented = false
            scheduleControlsAutoHide()
            return
        }
        if isWindowFullscreen {
            NSApp.keyWindow?.toggleFullScreen(nil)
            return
        }
        if isSubtitleStudioPresented {
            isSubtitleStudioPresented = false
            scheduleControlsAutoHide()
            return
        }
        if isVideoStudioPresented {
            isVideoStudioPresented = false
            scheduleControlsAutoHide()
            return
        }
        if isAudioStudioPresented {
            isAudioStudioPresented = false
            scheduleControlsAutoHide()
            return
        }
        if isStudyModePresented {
            toggleStudyMode()
            return
        }
        if isQueuePresented {
            isQueuePresented = false
            return
        }
        if layoutMode != .standard {
            setLayoutMode(.standard)
            return
        }
        toggleControlsVisibility()
    }

    public func setControlsVisibilityState(_ newState: ControlsVisibilityState) {
        controlsVisibilityState = newState
        let mirrorVisible = (newState == .visible)
        if isControlsVisible != mirrorVisible {
            isControlsVisible = mirrorVisible
        }
        if newState != .visible {
            floatingToolboxWindowRect = .zero
            isPointerHoveringControls = false
            isDraggingToolbox = false
            isResizingToolbox = false
        }
    }

    public var shouldShowPlaybackChrome: Bool {
        switch controlsVisibilityState {
        case .explicitlyHidden:
            return false
        case .visible:
            return true
        case .autoHidden:
            return state.status != .playing
        }
    }

    public var canAutoHideControls: Bool {
        state.media != nil &&
        state.status == .playing &&
        controlsVisibilityState == .visible &&
        !isScrubbing &&
        !isPointerHoveringControls &&
        !isDraggingToolbox &&
        !isResizingToolbox &&
        !isQueuePresented &&
        !isDelayPopoverPresented &&
        !isSubtitleStudioPresented &&
        !isVideoStudioPresented &&
        !isAudioStudioPresented &&
        !isStudyModePresented &&
        !isLibraryPresented &&
        !isOpenURLSheetPresented &&
        !isBlindReviewPresented &&
        !isShortcutsPresented &&
        !isDiagnosticsPresented
    }

    public func toggleControlsVisibility() {
        if controlsVisibilityState == .explicitlyHidden {
            setControlsVisibilityState(.visible)
            scheduleControlsAutoHide()
        } else {
            hideControlsTask?.cancel()
            hideControlsTask = nil
            setControlsVisibilityState(.explicitlyHidden)
        }
    }

    public func notifyUserActivity(showControls: Bool = true) {
        // Explicit Hide Controls (H) must stay hidden until H is pressed again.
        guard controlsVisibilityState != .explicitlyHidden else { return }
        if showControls {
            if controlsVisibilityState != .visible {
                setControlsVisibilityState(.visible)
            }
        }
        scheduleControlsAutoHide()
    }

    public func notifyUserHoverActivity() {
        // Explicit Hide Controls (H) must not be undone by minor pointer movement or stale hover callbacks.
        guard controlsVisibilityState != .explicitlyHidden else { return }
        let now = DispatchTime.now().uptimeNanoseconds
        if controlsVisibilityState != .visible {
            lastHoverActivityResetUptime = now
            setControlsVisibilityState(.visible)
            scheduleControlsAutoHide()
            return
        }
        if now - lastHoverActivityResetUptime >= 250_000_000 {
            lastHoverActivityResetUptime = now
            scheduleControlsAutoHide()
        }
    }

    public func setPointerHoveringControls(_ hovering: Bool) {
        guard controlsVisibilityState != .explicitlyHidden else {
            isPointerHoveringControls = false
            return
        }
        isPointerHoveringControls = hovering
        if hovering {
            setControlsVisibilityState(.visible)
            hideControlsTask?.cancel()
            hideControlsTask = nil
        } else {
            scheduleControlsAutoHide()
        }
    }

    public func setToolboxManipulating(dragging: Bool? = nil, resizing: Bool? = nil) {
        if let dragging { isDraggingToolbox = dragging }
        if let resizing { isResizingToolbox = resizing }
        if isDraggingToolbox || isResizingToolbox {
            if controlsVisibilityState != .explicitlyHidden {
                setControlsVisibilityState(.visible)
            }
            hideControlsTask?.cancel()
            hideControlsTask = nil
        } else {
            scheduleControlsAutoHide()
        }
    }

    public func setScrubbing(_ scrubbing: Bool) {
        isScrubbing = scrubbing
        if scrubbing {
            if controlsVisibilityState != .explicitlyHidden {
                setControlsVisibilityState(.visible)
            }
            hideControlsTask?.cancel()
            hideControlsTask = nil
        } else {
            scheduleControlsAutoHide()
        }
    }

    private func scheduleControlsAutoHide() {
        hideControlsTask?.cancel()
        hideControlsTask = nil
        guard canAutoHideControls else {
            return
        }
        let delay = preferences.autoHideControlsDelay
        hideControlsTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            if self.canAutoHideControls {
                self.setControlsVisibilityState(.autoHidden)
            }
        }
    }

    public func toggleInspector(_ target: InspectorKind?) {
        let nextSubtitle = (target == .subtitle) ? !isSubtitleStudioPresented : false
        let nextVideo = (target == .video) ? !isVideoStudioPresented : false
        let nextAudio = (target == .audio) ? !isAudioStudioPresented : false
        let nextQueue = (target == .queue) ? !isQueuePresented : false
        let nextStudy = (target == .study) ? !isStudyModePresented : false

        if isStudyModePresented && !nextStudy {
            saveUnsavedNoteDraftIfNeeded()
        }

        if nextSubtitle { lastActiveInspector = .subtitle }
        else if nextVideo { lastActiveInspector = .video }
        else if nextAudio { lastActiveInspector = .audio }
        else if nextQueue { lastActiveInspector = .queue }
        else if nextStudy { lastActiveInspector = .study }

        if (nextSubtitle || nextVideo || nextAudio || nextQueue || nextStudy),
           (layoutMode == .minimal || layoutMode == .miniPlayer) {
            layoutMode = .standard
        }

        isSubtitleStudioPresented = nextSubtitle
        isVideoStudioPresented = nextVideo
        isAudioStudioPresented = nextAudio
        isQueuePresented = nextQueue
        isStudyModePresented = nextStudy
        studyWorkspacePreferences.isStudyModeEnabled = nextStudy

        if nextAudio {
            Task { await refreshAudioOutputDevices() }
        }
        if !nextSubtitle && !nextVideo && !nextAudio && !nextQueue && !nextStudy {
            scheduleControlsAutoHide()
        } else {
            hideControlsTask?.cancel()
            setControlsVisibilityState(.visible)
        }

        scheduleSaveStudyWorkspacePreferences()
    }

    func scheduleSaveStudyWorkspacePreferences() {
        isStudyWorkspacePrefsDirty = true
        studyPrefsDirtyVersion &+= 1
        studyPrefsSaveGeneration &+= 1
        let version = studyPrefsDirtyVersion
        let saveGen = studyPrefsSaveGeneration
        let dbGeneration = progressPersistenceCoordinator.gate.currentDatabaseGeneration()
        studyPrefsSaveTask?.cancel()
        let prefsSnapshot = studyWorkspacePreferences
        let db = database
        let coordinator = studyWorkspacePersistenceCoordinator
        studyPrefsSaveTask = Task(priority: .utility) { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            let coordGen = await coordinator.nextGeneration()
            let committed: Bool
            let saveError: Error?
            do {
                committed = try await coordinator.save(
                    prefsSnapshot,
                    generation: coordGen,
                    dbGeneration: dbGeneration,
                    database: db
                )
                saveError = nil
            } catch {
                committed = false
                saveError = error
            }
            await MainActor.run { [weak self] in
                guard let self, self.database === db else { return }
                if self.studyPrefsSaveGeneration == saveGen {
                    self.studyPrefsSaveTask = nil
                }
                if let saveError {
                    self.isStudyWorkspacePrefsDirty = true
                    self.persistenceWarningBanner = "Study workspace save failed: \(saveError.localizedDescription)"
                } else if committed && self.studyPrefsDirtyVersion == version {
                    self.isStudyWorkspacePrefsDirty = false
                }
            }
        }
    }

    @discardableResult
    func persistStudyWorkspacePreferencesSynchronously() -> Bool {
        studyPrefsDirtyVersion &+= 1
        studyPrefsSaveGeneration &+= 1
        studyPrefsSaveTask?.cancel()
        studyPrefsSaveTask = nil
        do {
            guard let database else { throw PersistenceError.recordNotFound("Database unavailable") }
            try database.saveStudyWorkspacePreferences(studyWorkspacePreferences)
            isStudyWorkspacePrefsDirty = false
            return true
        } catch {
            isStudyWorkspacePrefsDirty = true
            persistenceWarningBanner = "Study workspace save failed: \(error.localizedDescription)"
            return false
        }
    }

    public enum InspectorKind: Sendable {
        case subtitle
        case video
        case audio
        case queue
        case study
    }

    @discardableResult
    public func captureUserScreenshot(destinationDirectory: URL? = nil) async -> URL? {
        guard let session else { return nil }
        let baseDir = destinationDirectory ?? Self.defaultScreenshotsDirectory
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        let stamp = formatter.string(from: Date())
        let filename = "MacVideoPlayer-\(stamp).png"
        let outURL = baseDir.appendingPathComponent(filename)

        do {
            try await session.captureRawPNG(includeSubtitles: state.isSubtitlesVisible, destination: outURL)
            lastSavedScreenshotURL = outURL
            showHUD(symbol: "camera.fill", text: "Saved Screenshot")
            return outURL
        } catch {
            lastErrorBanner = error.localizedDescription
            return nil
        }
    }

    public func captureRawScreenshot(to url: URL) async {
        do {
            try await session?.captureRawPNG(includeSubtitles: state.isSubtitlesVisible, destination: url)
        } catch {
            lastErrorBanner = error.localizedDescription
        }
    }

    public static var defaultScreenshotsDirectory: URL {
        let pictures = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return pictures.appendingPathComponent("MacVideoPlayer Screenshots", isDirectory: true)
    }

    // MARK: - Preferences & Diagnostics

    public var hasPendingPersistenceChanges: Bool {
        isVideoStudioDirty ||
        isAudioStudioDirty ||
        isSubtitleStyleDirty ||
        isVolumePrefsDirty ||
        isStudyWorkspacePrefsDirty ||
        isTrackPrefsDirty ||
        isGeneralPreferencesDirty
    }

    @discardableResult
    public func retryPendingPersistence() -> Bool {
        var allSucceeded = true
        if !flushPendingStudioAndTrackPersistence() {
            allSucceeded = false
        }
        if isGeneralPreferencesDirty {
            if !persistPreferences() {
                allSucceeded = false
            }
        }
        if allSucceeded {
            persistenceWarningBanner = nil
        }
        return allSucceeded
    }

    public func updatePreferences(_ mutate: (inout PlayerPreferences) -> Void) {
        mutate(&preferences)
        preferences.preferredPlaybackSpeed = PlaybackSpeedPreset.clamp(preferences.preferredPlaybackSpeed)
        persistPreferences()
    }

    public func resetPreferences() {
        preferences = PlayerPreferences()
        persistPreferences()
        let loadGen = activeLoadGeneration
        Task {
            try? await session?.setPlaybackRate(preferences.preferredPlaybackSpeed, generation: loadGen)
            try? await session?.setPitchPreservation(preferences.preservePitch, generation: loadGen)
            try? await session?.setVolume(preferences.defaultVolume, generation: loadGen)
        }
        showHUD(symbol: "arrow.counterclockwise", text: "Preferences Reset")
    }

    @discardableResult
    func persistPreferences() -> Bool {
        do {
            guard let database else { throw PersistenceError.recordNotFound("Database unavailable") }
            try database.savePreferences(preferences)
            isGeneralPreferencesDirty = false
            isVolumePrefsDirty = false
            return true
        } catch {
            isGeneralPreferencesDirty = true
            persistenceWarningBanner = "Preferences save failed: \(error.localizedDescription)"
            return false
        }
    }

    public func refreshDiagnostics() async {
        guard let session else { return }
        diagnostics = await session.currentDiagnostics()
    }

    public func currentRenderTelemetrySnapshot() async -> RenderTelemetrySnapshot {
        guard let session else { return RenderTelemetrySnapshot() }
        return await session.renderTelemetrySnapshot()
    }

    public func shutdown() async {
        guard !isShutDown else { return }
        // BUG-09 & BUG-27: Flush all dirty studio/track/volume/workspace preferences BEFORE marking shut down or cancelling tasks.
        if preferences.rememberVolume {
            preferences.defaultVolume = state.volume
            isVolumePrefsDirty = true
        }
        _ = flushPendingStudioAndTrackPersistence()
        _ = persistStudyWorkspacePreferencesSynchronously()
        if isGeneralPreferencesDirty {
            _ = persistPreferences()
        }

        isShutDown = true
        isNotebookTextInputFocused = false
        memoryPressureSource?.cancel()
        memoryPressureSource = nil
        sessionStartupTask?.cancel()
        sessionStartupTask = nil
        activeSessionLoadTask?.cancel()
        activeSessionLoadTask = nil

        hideControlsTask?.cancel()
        hideControlsTask = nil
        hudTask?.cancel()
        hudTask = nil
        studyTimerTickTask?.cancel()
        studyTimerTickTask = nil
        transcriptSearchTask?.cancel()
        transcriptSearchTask = nil
        transcriptImportTask?.cancel()
        transcriptImportTask = nil
        hoverThumbnailTask?.cancel()
        hoverThumbnailTask = nil
        thumbnailPrewarmTask?.cancel()
        thumbnailPrewarmTask = nil
        hoverImageCache.removeAll()
        prewarmedThumbnails.removeAll()
        prewarmedStepSec = 0
        prewarmedMediaGeneration = nil
        libraryScanTask?.cancel()
        libraryScanTask = nil
        librarySearchTask?.cancel()
        librarySearchTask = nil
        libraryPosterTasks.values.forEach { $0.cancel() }
        libraryPosterTasks.removeAll()
        libraryPosterQueue.removeAll()
        networkRetryTask?.cancel()
        networkRetryTask = nil
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
        positionPersistTask?.cancel()
        positionPersistTask = nil
        inspectorPrefsSaveTask?.cancel()
        inspectorPrefsSaveTask = nil
        studyPrefsSaveTask?.cancel()
        studyPrefsSaveTask = nil
        videoStudioPersistTask?.cancel()
        videoStudioPersistTask = nil
        audioStudioPersistTask?.cancel()
        audioStudioPersistTask = nil
        subtitleStylePersistTask?.cancel()
        subtitleStylePersistTask = nil
        volumePrefsPersistTask?.cancel()
        volumePrefsPersistTask = nil
        detachAllPumpsForMediaTransition()
        timelineThumbnailService.cancelActiveGenerationNonisolated()
        await timelineThumbnailService.cancelPendingExtractions()
        removeSleepObservers()

        if temporarySegmentRepeat != nil {
            temporarySegmentRepeat = nil
            try? await session?.setABLoop(a: nil, b: nil)
        }
        await persistCurrentPositionAndFlush(force: true)
        flushStudyStateBeforeMediaSwitch()
        await progressPersistenceCoordinator.drain()

        observationTasks.forEach { $0.cancel() }
        observationTasks.removeAll()
        if let session {
            await session.shutdown()
            self.session = nil
        }
        self.renderHost = nil
        activeSecurityAccess?.release()
        activeSecurityAccess = nil
        activeSubtitleAccessSessions.forEach { $0.release() }
        activeSubtitleAccessSessions.removeAll()
    }

    // MARK: - Private Observation & Helpers

    func showHUD(symbol: String, text: String) {
        hudTask?.cancel()
        let msg = TransientHUDMessage(symbol: symbol, text: text)
        hudMessage = msg
        hudTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled, let self else { return }
            if self.hudMessage?.id == msg.id {
                self.hudMessage = nil
            }
        }
    }

    func persistCurrentPositionAndFlush(force: Bool) async {
        persistCurrentPositionIfNeeded(force: force)
        if force {
            await progressPersistenceCoordinator.drain()
        }
    }

    func persistCurrentPositionIfNeeded(force: Bool) {
        guard let media = state.media,
              state.status == .playing || state.status == .paused || state.status == .ended || state.status == .buffering else {
            return
        }
        let now = DispatchTime.now().uptimeNanoseconds
        if !force && now - lastPositionPersistUptime < 5_000_000_000 { // max once every 5s during playback
            return
        }
        lastPositionPersistUptime = now
        let pos = state.status == .ended ? 0 : StudyTimestampValidator.sanitize(state.currentTime)
        let dur = StudyTimestampValidator.sanitize(state.duration)
        let persisted = NetworkURLValidator.persistentRepresentation(for: media.url)
        let record = RecentMediaSessionRecord(
            urlString: persisted.urlString,
            title: media.url.isFileURL ? media.title : persisted.displayTitle,
            lastPositionSeconds: pos,
            durationSeconds: dur,
            lastOpenedAt: Date(),
            securityBookmarkData: cachedSecurityBookmarkData,
            requiresReauthorization: persisted.requiresReauthorization
        )
        let activeID = activeMediaItemID
        let intervalsSnapshot = activeID != nil ? watchedTracker.currentIntervalsIncludingOpen : []
        if activeID != nil {
            watchedIntervals = intervalsSnapshot
        }
        let completed = state.status == .ended || ResumePositionRecord.evaluateCompletion(position: pos, duration: dur)
        let resumeRecord: ResumePositionRecord? = activeID.map {
            ResumePositionRecord(
                mediaItemID: $0,
                positionSec: pos,
                durationSec: dur,
                isCompleted: completed,
                updatedAt: Date()
            )
        }
        let historyEntry: PlaybackHistoryEntry? = (force && activeID != nil && currentMediaPlayStartAt != nil)
            ? PlaybackHistoryEntry(
                mediaItemID: activeID!,
                startedAt: currentMediaPlayStartAt!,
                endedAt: Date(),
                watchedSeconds: watchedTracker.uniqueWatchedSeconds,
                completed: completed
            )
            : nil

        if force {
            currentMediaPlayStartAt = nil
        }

        let db = self.database
        let coordinator = progressPersistenceCoordinator
        let (seq, dbGen) = coordinator.gate.allocateSequence(forced: force)
        let payload = ProgressWritePayload(
            sequence: seq,
            dbGeneration: dbGen,
            forced: force,
            recentRecord: record,
            activeMediaItemID: activeID,
            resumeRecord: resumeRecord,
            watchedIntervals: intervalsSnapshot,
            historyEntry: historyEntry
        )

        positionPersistTask?.cancel()
        let writeTask = coordinator.enqueue(payload, database: db)
        positionPersistTask = Task { @MainActor [weak self] in
            do {
                let result = try await writeTask.value
                if case let .committed(updatedRecent) = result {
                    guard let self,
                          coordinator.gate.currentDatabaseGeneration() == dbGen,
                          seq >= self.lastAppliedProgressUISequence else { return }
                    self.lastAppliedProgressUISequence = seq
                    self.recentSessions = updatedRecent
                    self.persistenceWarningBanner = nil
                }
            } catch {
                guard let self,
                      coordinator.gate.currentDatabaseGeneration() == dbGen,
                      seq >= self.lastAppliedProgressUISequence else { return }
                self.persistenceWarningBanner = "Progress save failed: \(error.localizedDescription)"
            }
        }
    }

    /// Test & lifecycle helper to await any in-flight coalesced studio pumps.
    func drainStudioPumpsForTesting() async {
        await videoTransformPumpTask?.value
        await videoAdjustmentsPumpTask?.value
        await audioProcessingPumpTask?.value
        await subtitleStylePumpTask?.value
        await secondarySubtitlePositionPumpTask?.value
        await volumePumpTask?.value
        await transportPumpTask?.value
        await seekPumpTask?.value
    }

    private func startObserving(session: any PlaybackSession) {
        observationTasks.forEach { $0.cancel() }
        observationTasks = [
            Task { [weak self] in
                for await newState in session.stateStream {
                    guard !Task.isCancelled, let self else { break }
                    if newState.mediaGeneration != 0 && newState.mediaGeneration != self.activeLoadGeneration {
                        continue
                    }
                    self.applyAuthoritativeEngineState(newState)
                    self.recordWatchedPlaybackTick(newState: newState)
                    self.updateActiveTranscriptSegment(forMediaTime: newState.currentTime)
                    if let streamURL = newState.media?.url,
                       !streamURL.isFileURL,
                       streamURL == self.lastRequestedStreamURL {
                        switch newState.status {
                        case .loading:
                            if !self.networkStatus.isBusy {
                                self.networkStatus = .connecting(attempt: 1)
                            }
                        case .buffering:
                            self.networkStatus = .buffering
                        case .playing, .paused:
                            if newState.duration > 0 || newState.currentTime > 0 {
                                self.networkStatus = .streaming
                            }
                        case let .failed(err):
                            self.networkStatus = .failed(err.localizedDescription)
                        default:
                            break
                        }
                    }
                    if self.preferences.autoSkipManualIntroOutro,
                       newState.status == .playing,
                       let skip = self.activeSkipRange?.activeSkipTarget(at: newState.currentTime) {
                        let sig = "\(skip.label):\(Int(skip.targetSec.rounded()))"
                        if self.lastAutoSkippedSignature != sig {
                            self.lastAutoSkippedSignature = sig
                            Task { @MainActor [weak self] in
                                await self?.skipActiveIntroOrOutro()
                            }
                        }
                    }
                    if let currentIdx = self.queue.currentIndex,
                       self.queue.items.indices.contains(currentIdx),
                       newState.duration > 0,
                       self.queue.items[currentIdx].duration <= 0 {
                        var copy = self.queue.items
                        copy[currentIdx].duration = newState.duration
                        self.queue = PlaybackQueueState(
                            items: copy,
                            currentIndex: currentIdx,
                            repeatMode: self.queue.repeatMode,
                            isShuffleEnabled: self.queue.isShuffleEnabled
                        )
                    }
                    if newState.duration > 0 {
                        self.startTimelineThumbnailPrewarmIfNeeded()
                    }
                    if newState.status == .playing {
                        self.persistCurrentPositionIfNeeded(force: false)
                    }
                }
            },
            Task { [weak self] in
                for await newCaps in session.capabilitiesStream {
                    guard !Task.isCancelled else { break }
                    self?.capabilities = newCaps
                }
            },
            Task { [weak self] in
                for await event in session.eventStream {
                    guard !Task.isCancelled, let self else { break }
                    switch event {
                    case let .error(err):
                        self.lastErrorBanner = err.localizedDescription
                        if self.controlsVisibilityState == .autoHidden {
                            self.setControlsVisibilityState(.visible)
                        }
                    case .tracksChanged:
                        break
                    case .audioOutputDevicesChanged:
                        await self.refreshAudioOutputDevices()
                    case .endOfFile:
                        await self.handleEndOfFile()
                    default:
                        break
                    }
                }
            }
        ]
    }

    public func handleEndOfFile() async {
        let currentID = state.media?.id
        guard pendingAutoAdvanceForMediaID != currentID else { return }
        pendingAutoAdvanceForMediaID = currentID

        if sleepTimerOption == .endOfCurrentItem {
            await pause()
            sleepTimerOption = .off
            sleepTimerRemainingSeconds = nil
            showHUD(symbol: "moon.zzz.fill", text: "Sleep Timer: Paused at end of video")
            if controlsVisibilityState == .autoHidden {
                setControlsVisibilityState(.visible)
            }
            return
        }

        if queue.repeatMode == .one {
            await restartCurrentMedia()
            return
        }
        if queue.hasNext, let next = queue.advanceNext(manual: false) {
            await loadQueueItem(next, allowResume: false)
            return
        }
        if controlsVisibilityState == .autoHidden {
            setControlsVisibilityState(.visible)
        }
    }
}
