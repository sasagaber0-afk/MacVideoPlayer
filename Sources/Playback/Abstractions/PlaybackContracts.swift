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
    func loadExternalSubtitle(url: URL, selectImmediately: Bool) async throws
    func removeExternalSubtitle(_ id: TrackID) async throws
    func setABLoop(a: TimeInterval?, b: TimeInterval?) async throws

    func captureRawPNG(includeSubtitles: Bool, destination: URL) async throws
    func currentState() async -> PlaybackState
    func currentDiagnostics() async -> PlaybackDiagnostic
}
