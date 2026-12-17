import AppKit
import Domain
import Foundation

@MainActor
public protocol VideoRenderHost: AnyObject {
    var hostView: NSView { get }
}

public struct InitialPlaybackConfig: Sendable, Equatable {
    public var playbackRate: Double
    public var isPitchPreserved: Bool
    public var volume: Double?

    public init(playbackRate: Double = 1.0, isPitchPreserved: Bool = true, volume: Double? = nil) {
        self.playbackRate = playbackRate
        self.isPitchPreserved = isPitchPreserved
        self.volume = volume
    }
}

public protocol PlaybackEngine: Sendable {
    var engineIdentifier: String { get }
    func makeSession() async throws -> any PlaybackSession
    func makeSession(initialConfig: InitialPlaybackConfig) async throws -> any PlaybackSession
}

public extension PlaybackEngine {
    func makeSession(initialConfig: InitialPlaybackConfig) async throws -> any PlaybackSession {
        let session = try await makeSession()
        if initialConfig.playbackRate != 1.0 {
            try? await session.setPlaybackRate(initialConfig.playbackRate)
        }
        if !initialConfig.isPitchPreserved {
            try? await session.setPitchPreservation(initialConfig.isPitchPreserved)
        }
        if let vol = initialConfig.volume {
            try? await session.setVolume(vol)
        }
        return session
    }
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

    // RC6: Session-level media generation enforcement & render/seek telemetry
    var activeMediaGeneration: UInt64 { get }
    func setActiveMediaGeneration(_ generation: UInt64)
    func waitUntilSeekSettled(timeout: TimeInterval) async -> Bool
    func renderTelemetrySnapshot() async -> RenderTelemetrySnapshot

    func load(media: MediaDescriptor, generation: UInt64) async throws
    func play(generation: UInt64) async throws
    func pause(generation: UInt64) async throws
    func stop(generation: UInt64) async throws
    func seek(to seconds: TimeInterval, mode: SeekMode, generation: UInt64) async throws
    func stepFrameForward(generation: UInt64) async throws
    func stepFrameBackward(generation: UInt64) async throws
    func setPlaybackRate(_ rate: Double, generation: UInt64) async throws
    func setPitchPreservation(_ enabled: Bool, generation: UInt64) async throws
    func setVolume(_ normalized: Double, generation: UInt64) async throws
    func setMuted(_ muted: Bool, generation: UInt64) async throws
    func selectAudioTrack(_ id: TrackID?, generation: UInt64) async throws
    func selectSubtitleTrack(_ id: TrackID?, slot: SubtitleSlot, generation: UInt64) async throws
    func setSubtitlesVisible(_ visible: Bool, generation: UInt64) async throws
    @discardableResult
    func loadExternalSubtitle(url: URL, selectImmediately: Bool, generation: UInt64) async throws -> TrackID
    func removeExternalSubtitle(_ id: TrackID, generation: UInt64) async throws
    func setAudioDelay(_ seconds: TimeInterval, generation: UInt64) async throws
    func setSubtitleDelay(_ seconds: TimeInterval, generation: UInt64) async throws
    func applySubtitleStyle(_ style: SubtitleStyle, generation: UInt64) async throws
    func setSecondarySubtitlePosition(_ percent: Int, generation: UInt64) async throws
    func applyVideoTransform(_ transform: VideoTransformState, canvasAspectRatio: Double?, generation: UInt64) async throws
    func applyVideoTransform(_ transform: VideoTransformState, canvasAspectRatio: Double?, generation: UInt64, forceApply: Bool) async throws
    func submitInteractiveVideoTransform(_ transform: VideoTransformState, canvasAspectRatio: Double?, generation: UInt64)
    func cancelPendingInteractiveTransform()
    func applyVideoAdjustments(_ adjustments: VideoAdjustmentState, generation: UInt64) async throws
    func applyAudioProcessing(_ processing: AudioProcessingState, generation: UInt64) async throws
    func setAudioOutputDevice(_ deviceID: String, generation: UInt64) async throws
    func restoreDefaultTrackSelection(generation: UInt64) async throws
    func setABLoop(a: TimeInterval?, b: TimeInterval?, generation: UInt64) async throws
}

public extension PlaybackSession {
    var activeMediaGeneration: UInt64 { 0 }
    func setActiveMediaGeneration(_ generation: UInt64) {}
    func waitUntilSeekSettled(timeout: TimeInterval) async -> Bool { true }
    func renderTelemetrySnapshot() async -> RenderTelemetrySnapshot { RenderTelemetrySnapshot() }

    func load(media: MediaDescriptor, generation: UInt64) async throws { try await load(media: media) }
    func play(generation: UInt64) async throws { try await play() }
    func pause(generation: UInt64) async throws { try await pause() }
    func stop(generation: UInt64) async throws { try await stop() }
    func seek(to seconds: TimeInterval, mode: SeekMode, generation: UInt64) async throws { try await seek(to: seconds, mode: mode) }
    func stepFrameForward(generation: UInt64) async throws { try await stepFrameForward() }
    func stepFrameBackward(generation: UInt64) async throws { try await stepFrameBackward() }
    func setPlaybackRate(_ rate: Double, generation: UInt64) async throws { try await setPlaybackRate(rate) }
    func setPitchPreservation(_ enabled: Bool, generation: UInt64) async throws { try await setPitchPreservation(enabled) }
    func setVolume(_ normalized: Double, generation: UInt64) async throws { try await setVolume(normalized) }
    func setMuted(_ muted: Bool, generation: UInt64) async throws { try await setMuted(muted) }
    func selectAudioTrack(_ id: TrackID?, generation: UInt64) async throws { try await selectAudioTrack(id) }
    func selectSubtitleTrack(_ id: TrackID?, slot: SubtitleSlot, generation: UInt64) async throws { try await selectSubtitleTrack(id, slot: slot) }
    func setSubtitlesVisible(_ visible: Bool, generation: UInt64) async throws { try await setSubtitlesVisible(visible) }
    @discardableResult
    func loadExternalSubtitle(url: URL, selectImmediately: Bool, generation: UInt64) async throws -> TrackID {
        try await loadExternalSubtitle(url: url, selectImmediately: selectImmediately)
    }
    func removeExternalSubtitle(_ id: TrackID, generation: UInt64) async throws { try await removeExternalSubtitle(id) }
    func setAudioDelay(_ seconds: TimeInterval, generation: UInt64) async throws { try await setAudioDelay(seconds) }
    func setSubtitleDelay(_ seconds: TimeInterval, generation: UInt64) async throws { try await setSubtitleDelay(seconds) }
    func applySubtitleStyle(_ style: SubtitleStyle, generation: UInt64) async throws { try await applySubtitleStyle(style) }
    func setSecondarySubtitlePosition(_ percent: Int, generation: UInt64) async throws { try await setSecondarySubtitlePosition(percent) }
    func applyVideoTransform(_ transform: VideoTransformState, canvasAspectRatio: Double?, generation: UInt64) async throws {
        try await applyVideoTransform(transform, canvasAspectRatio: canvasAspectRatio)
    }
    func applyVideoTransform(_ transform: VideoTransformState, canvasAspectRatio: Double?, generation: UInt64, forceApply: Bool) async throws {
        try await applyVideoTransform(transform, canvasAspectRatio: canvasAspectRatio, generation: generation)
    }
    func submitInteractiveVideoTransform(_ transform: VideoTransformState, canvasAspectRatio: Double?, generation: UInt64) {
        let copy = transform
        Task { [weak self] in
            try? await self?.applyVideoTransform(copy, canvasAspectRatio: canvasAspectRatio, generation: generation)
        }
    }
    func cancelPendingInteractiveTransform() {}
    func applyVideoAdjustments(_ adjustments: VideoAdjustmentState, generation: UInt64) async throws {
        try await applyVideoAdjustments(adjustments)
    }
    func applyAudioProcessing(_ processing: AudioProcessingState, generation: UInt64) async throws {
        try await applyAudioProcessing(processing)
    }
    func setAudioOutputDevice(_ deviceID: String, generation: UInt64) async throws {
        try await setAudioOutputDevice(deviceID)
    }
    func restoreDefaultTrackSelection(generation: UInt64) async throws {
        try await restoreDefaultTrackSelection()
    }
    func setABLoop(a: TimeInterval?, b: TimeInterval?, generation: UInt64) async throws {
        try await setABLoop(a: a, b: b)
    }
}
