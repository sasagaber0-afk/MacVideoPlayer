import AppKit
import Domain
import Foundation

@MainActor
public protocol VideoRenderHost: AnyObject {
    var hostView: NSView { get }
}

public protocol PlaybackEngine: Sendable {
    var engineIdentifier: String { get }
    func makeSession() async throws -> any PlaybackSession
}

public protocol PlaybackSession: AnyObject, Sendable {
    var stateStream: AsyncStream<PlaybackState> { get }
    var eventStream: AsyncStream<PlaybackEvent> { get }
    var capabilitiesStream: AsyncStream<PlaybackCapabilities> { get }

    @MainActor func makeRenderHost() -> any VideoRenderHost
    func load(media: MediaDescriptor) async throws
    func unload() async
    func shutdown() async

    func play() async throws
    func pause() async throws
    func stop() async throws
    func togglePlayPause() async throws
    func seek(to seconds: TimeInterval, mode: SeekMode) async throws
    func stepFrameForward() async throws
    func stepFrameBackward() async throws
    func setPlaybackRate(_ rate: Double) async throws
    func setPitchPreservation(_ enabled: Bool) async throws
    func setVolume(_ normalized: Double) async throws
    func setMuted(_ muted: Bool) async throws

    func selectAudioTrack(_ id: TrackID?) async throws
    func selectSubtitleTrack(_ id: TrackID?, slot: SubtitleSlot) async throws
    func setSubtitlesVisible(_ visible: Bool) async throws
    /// Loads an external subtitle file and returns the engine track it created.
    @discardableResult
    func loadExternalSubtitle(url: URL, selectImmediately: Bool) async throws -> TrackID
    func removeExternalSubtitle(_ id: TrackID) async throws
    /// Audio/subtitle sync offsets in seconds. Positive audio delay plays audio later; positive subtitle
    /// delay shows subtitles later. Values are clamped to ±60 s.
    func setAudioDelay(_ seconds: TimeInterval) async throws
    func setSubtitleDelay(_ seconds: TimeInterval) async throws
    func applySubtitleStyle(_ style: SubtitleStyle) async throws
    func setSecondarySubtitlePosition(_ percent: Int) async throws

    // Phase 5 — Video Studio & Audio Studio
    func applyVideoTransform(_ transform: VideoTransformState, canvasAspectRatio: Double?) async throws
    func applyVideoAdjustments(_ adjustments: VideoAdjustmentState) async throws
    func applyAudioProcessing(_ processing: AudioProcessingState) async throws
    func availableAudioOutputDevices() async -> [AudioOutputDevice]
    func activeAudioOutputDeviceID() async -> String
    func setAudioOutputDevice(_ deviceID: String) async throws

    /// Returns to the engine's default audio/subtitle track selection (and visible subtitles).
    func restoreDefaultTrackSelection() async throws
    /// Suspends until the current file's tracks are available (or the timeout elapses).
    func waitUntilMediaReady(timeout: TimeInterval) async -> Bool
    /// Text of the subtitle cue currently displayed by the engine (diagnostics/tests).
    func currentSubtitleText() async -> String?
    func setABLoop(a: TimeInterval?, b: TimeInterval?) async throws

    func captureRawPNG(includeSubtitles: Bool, destination: URL) async throws
    func currentState() async -> PlaybackState
    func currentDiagnostics() async -> PlaybackDiagnostic
}
