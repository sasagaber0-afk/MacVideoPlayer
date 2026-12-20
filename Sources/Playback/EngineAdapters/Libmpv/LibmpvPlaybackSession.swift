import AppKit
import CLibmpv
import CoreAudio
import CoreGraphics
import Domain
import Foundation
import OSLog

private func libmpvWakeupCallback(_ ctx: UnsafeMutableRawPointer?) {
    guard let ctx else { return }
    let session = Unmanaged<LibmpvPlaybackSession>.fromOpaque(ctx).takeUnretainedValue()
    session.signalWakeup()
}

public final class LibmpvPlaybackEngine: PlaybackEngine {
    public let engineIdentifier = "libmpv-dynamic-lgpl"

    public init() {}

    public func makeSession() async throws -> any PlaybackSession {
        try await LibmpvPlaybackSession()
    }

    public func makeSession(initialConfig: InitialPlaybackConfig) async throws -> any PlaybackSession {
        try await LibmpvPlaybackSession(initialConfig: initialConfig)
    }
}

public final class LibmpvPlaybackSession: PlaybackSession, @unchecked Sendable {
    public let stateStream: AsyncStream<PlaybackState>
    public let eventStream: AsyncStream<PlaybackEvent>
    public let capabilitiesStream: AsyncStream<PlaybackCapabilities>

    private let stateContinuation: AsyncStream<PlaybackState>.Continuation
    private let eventContinuation: AsyncStream<PlaybackEvent>.Continuation
    private let capabilitiesContinuation: AsyncStream<PlaybackCapabilities>.Continuation

    private let workerQueue = DispatchQueue(label: "com.macvideoplayer.libmpv.worker", qos: .userInitiated)
    private let wakeupSource: DispatchSourceUserDataAdd

    private let handleLock = NSLock()
    private nonisolated(unsafe) var safeHandle: OpaquePointer?
    private nonisolated(unsafe) weak var attachedLayer: LibmpvCAOpenGLLayer?
    private var mpv: OpaquePointer?
    private var renderView: LibmpvOpenGLLayerView?
    private var currentState = PlaybackState()
    private var currentCapabilities = PlaybackCapabilities()
    private var pendingMedia: MediaDescriptor?
    private var recentLogs: [String] = []
    private var isShutDown = false
    private var hasLoadedCurrentMedia = false
    private var bidiNormalizationEnabled = true
    private var hasPlaybackStarted = false
    private var hasSettledAfterSeek = true
    private var lastTimePublishUptime: UInt64 = 0
    private var lastAppliedVideoTransform: VideoTransformState?
    private var lastAppliedCanvasAspectRatio: Double?
    private var lastAppliedVideoAdjustments: VideoAdjustmentState?
    private let interactiveTransformLock = NSLock()
    private var pendingInteractiveTransform: (transform: VideoTransformState, aspect: Double?, generation: UInt64)?
    private var interactiveTransformDrainScheduled = false
    private let playbackActivityLock = NSLock()
    private nonisolated(unsafe) var playbackActivityToken: NSObjectProtocol?
    private let generationLock = NSLock()
    private var _activeMediaGeneration: UInt64 = 0
    private var mediaLoadStartUptimeNs: UInt64?
    private var firstDecodedUptimeNs: UInt64?
    private var lastTrackSignature: String?
    private var defaultAudioDeviceListenerBlock: AudioObjectPropertyListenerBlock?
    private var audioDevicesListListenerBlock: AudioObjectPropertyListenerBlock?
    private var pendingAudioHotplugWorkItem: DispatchWorkItem?
    private static let engineSignposter = OSSignposter(subsystem: "com.macvideoplayer.app", category: "PlaybackEngine")

    public var activeMediaGeneration: UInt64 {
        generationLock.withLock { _activeMediaGeneration }
    }

    public func setActiveMediaGeneration(_ generation: UInt64) {
        generationLock.withLock {
            _activeMediaGeneration = generation
        }
    }

    private func isGenerationCurrent(_ generation: UInt64) -> Bool {
        generationLock.withLock {
            generation == 0 || _activeMediaGeneration == 0 || generation == _activeMediaGeneration
        }
    }

    public var isPlaybackActivityAssertionActive: Bool {
        playbackActivityLock.withLock { playbackActivityToken != nil }
    }

    public convenience init() async throws {
        try await self.init(initialConfig: InitialPlaybackConfig())
    }

    public init(initialConfig: InitialPlaybackConfig) async throws {
        var sCont: AsyncStream<PlaybackState>.Continuation!
        self.stateStream = AsyncStream(bufferingPolicy: .bufferingNewest(1)) { sCont = $0 }
        self.stateContinuation = sCont

        var eCont: AsyncStream<PlaybackEvent>.Continuation!
        self.eventStream = AsyncStream(bufferingPolicy: .unbounded) { eCont = $0 }
        self.eventContinuation = eCont

        var cCont: AsyncStream<PlaybackCapabilities>.Continuation!
        self.capabilitiesStream = AsyncStream(bufferingPolicy: .bufferingNewest(1)) { cCont = $0 }
        self.capabilitiesContinuation = cCont

        self.wakeupSource = DispatchSource.makeUserDataAddSource(queue: workerQueue)
        self.currentState.playbackRate = PlaybackSpeedPreset.clamp(initialConfig.playbackRate)
        self.currentState.isPitchPreserved = initialConfig.isPitchPreserved
        if let vol = initialConfig.volume {
            self.currentState.volume = max(0.0, min(1.0, vol))
        }

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            workerQueue.async {
                do {
                    try self.initializeEngineOnWorker(initialConfig: initialConfig)
                    cont.resume()
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    deinit {
        wakeupSource.setEventHandler {}
        wakeupSource.cancel()
        let layerToDetach = handleLock.withLock { () -> LibmpvCAOpenGLLayer? in
            safeHandle = nil
            let layer = attachedLayer
            attachedLayer = nil
            return layer
        }
        layerToDetach?.detach()
        endPlaybackActivityAssertion()
        if !isShutDown, let handle = mpv {
            mpv_set_wakeup_callback(handle, nil, nil)
            mpv_terminate_destroy(handle)
            mpv = nil
        }
    }

    fileprivate func signalWakeup() {
        wakeupSource.add(data: 1)
    }

    @MainActor
    public func makeRenderHost() -> any VideoRenderHost {
        if let existing = renderView {
            return existing
        }
        let view = LibmpvOpenGLLayerView(frame: NSRect(x: 0, y: 0, width: 1280, height: 720))
        self.renderView = view
        let handleToAttach = handleLock.withLock { () -> OpaquePointer? in
            attachedLayer = view.glLayer
            return safeHandle
        }
        if let handleToAttach {
            view.attach(mpvHandle: handleToAttach)
        }
        return view
    }

    public func load(media: MediaDescriptor) async throws {
        try await load(media: media, generation: activeMediaGeneration)
    }

    public func load(media: MediaDescriptor, generation: UInt64) async throws {
        setActiveMediaGeneration(generation)
        cancelPendingInteractiveTransform()
        let loadSignpost = Self.engineSignposter.beginInterval("MediaOpen")
        defer { Self.engineSignposter.endInterval("MediaOpen", loadSignpost) }

        let startNs = DispatchTime.now().uptimeNanoseconds
        // Validate file and publish .loading/.media before waiting so SwiftUI uncovers VideoSurfaceContainerView immediately.
        try await onWorkerForGeneration(generation) {
            guard FileManager.default.fileExists(atPath: media.url.path) || media.url.scheme != "file" else {
                throw PlaybackError.fileNotFound(media.url.path)
            }
            self.mediaLoadStartUptimeNs = startNs
            self.firstDecodedUptimeNs = nil
            self.pendingMedia = media
            self.hasLoadedCurrentMedia = false
            self.hasPlaybackStarted = false
            self.hasSettledAfterSeek = true
            self.lastAppliedVideoTransform = nil
            self.lastAppliedCanvasAspectRatio = nil
            self.lastAppliedVideoAdjustments = nil
            self.lastTrackSignature = nil
            self.currentState.status = .loading
            self.currentState.media = media
            self.currentState.mediaGeneration = generation
            self.currentState.currentTime = 0
            self.currentState.bufferedTime = 0
            self.currentState.duration = media.duration
            self.currentState.abLoopA = nil
            self.currentState.abLoopB = nil
            self.currentState.audioTracks = []
            self.currentState.subtitleTracks = []
            self.currentState.chapters = []
            try? self.setString("ab-loop-a", "no")
            try? self.setString("ab-loop-b", "no")
            // Delays are global mpv options; reset so one file's sync never leaks into the next.
            try? self.setDouble("audio-delay", 0)
            try? self.setDouble("sub-delay", 0)
            self.currentState.audioDelay = 0
            self.currentState.subtitleDelay = 0
            self.publishState(force: true)
        }
        guard isGenerationCurrent(generation) else { return }

        // Ensure CAOpenGLLayer has mounted in an NSWindow and created mpv_render_context before vo=libmpv opens the decoder chain.
        let (layer, hostView) = await MainActor.run { (self.attachedLayer, self.renderView) }
        layer?.resetMediaRenderTelemetry()
        if let layer, let hostView, !layer.isRenderContextReady {
            await MainActor.run {
                if hostView.window != nil && hostView.bounds.width > 1 && hostView.bounds.height > 1 {
                    hostView.nudgeRenderDisplay()
                }
            }
            if !layer.isRenderContextReady && isGenerationCurrent(generation) {
                _ = await layer.waitForRenderContextReady(timeout: 3.0)
            }
        }
        guard isGenerationCurrent(generation) else { return }

        try await onWorkerForGeneration(generation) {
            let loadTarget = media.url.isFileURL ? media.url.path : media.url.absoluteString
            let rc = self.executeCommand(["loadfile", loadTarget, "replace"])
            if rc < 0 {
                let err = PlaybackError.commandFailed(self.errorMessage(rc))
                self.currentState.status = .failed(err)
                self.publishState(force: true)
                throw err
            }
        }
    }

    public func unload() async {
        await onWorkerVoid {
            guard let handle = self.mpv, !self.isShutDown else { return }
            _ = self.executeCommand(["stop"])
            self.hasLoadedCurrentMedia = false
            self.hasPlaybackStarted = false
            self.hasSettledAfterSeek = true
            self.lastAppliedVideoTransform = nil
            self.lastAppliedCanvasAspectRatio = nil
            self.lastAppliedVideoAdjustments = nil
            self.lastTrackSignature = nil
            self.pendingMedia = nil
            self.currentState = PlaybackState(
                playbackRate: self.currentState.playbackRate,
                isPitchPreserved: self.currentState.isPitchPreserved,
                isSubtitlesVisible: self.currentState.isSubtitlesVisible,
                volume: self.currentState.volume,
                isMuted: self.currentState.isMuted
            )
            self.publishState(force: true)
            _ = handle
        }
    }

    public func shutdown() async {
        cancelPendingInteractiveTransform()
        let host = await MainActor.run { self.renderView }
        let layerToDetach = handleLock.withLock { () -> LibmpvCAOpenGLLayer? in
            safeHandle = nil
            let layer = attachedLayer
            attachedLayer = nil
            return layer
        }
        if let host {
            await MainActor.run {
                host.detach()
            }
        } else {
            layerToDetach?.detach()
        }
        await onWorkerVoid {
            guard !self.isShutDown else { return }
            self.isShutDown = true
            self.unregisterAudioHotplugListeners()
            self.endPlaybackActivityAssertion()
            self.wakeupSource.setEventHandler {}
            self.wakeupSource.cancel()
            if let handle = self.mpv {
                mpv_set_wakeup_callback(handle, nil, nil)
                mpv_terminate_destroy(handle)
                self.mpv = nil
            }
            self.stateContinuation.finish()
            self.eventContinuation.finish()
            self.capabilitiesContinuation.finish()
        }
    }

    public func play() async throws {
        try await play(generation: activeMediaGeneration)
    }

    public func play(generation: UInt64) async throws {
        try await onWorkerForGeneration(generation) {
            try self.setFlag("pause", false)
            self.currentState.status = .playing
            self.publishState(force: true)
        }
    }

    public func pause() async throws {
        try await pause(generation: activeMediaGeneration)
    }

    public func pause(generation: UInt64) async throws {
        try await onWorkerForGeneration(generation) {
            try self.setFlag("pause", true)
            self.currentState.status = .paused
            self.publishState(force: true)
        }
    }

    public func stop() async throws {
        try await stop(generation: activeMediaGeneration)
    }

    public func stop(generation: UInt64) async throws {
        try await onWorkerForGeneration(generation) {
            let rc = self.executeCommand(["stop"])
            guard rc >= 0 else { throw PlaybackError.commandFailed(self.errorMessage(rc)) }
            self.currentState.status = .idle
            self.currentState.currentTime = 0
            self.publishState(force: true)
        }
    }

    public func togglePlayPause() async throws {
        let gen = activeMediaGeneration
        try await onWorkerForGeneration(gen) {
            guard let handle = self.mpv else { throw PlaybackError.engineInitializationFailed("Engine unavailable") }
            var paused: Int32 = 1
            mpv_get_property(handle, "pause", MPV_FORMAT_FLAG, &paused)
            let nextPaused = paused == 0
            try self.setFlag("pause", nextPaused)
            self.currentState.status = nextPaused ? .paused : .playing
            self.publishState(force: true)
        }
    }

    public func seek(to seconds: TimeInterval, mode: SeekMode) async throws {
        try await seek(to: seconds, mode: mode, generation: activeMediaGeneration)
    }

    public func seek(to seconds: TimeInterval, mode: SeekMode, generation: UInt64) async throws {
        let signpost = Self.engineSignposter.beginInterval("SeekCommand")
        defer { Self.engineSignposter.endInterval("SeekCommand", signpost) }
        try await onWorkerForGeneration(generation) {
            let clamped = max(0, seconds)
            let seekFlag = mode == .exact ? "absolute+exact" : "absolute+keyframes"
            self.hasSettledAfterSeek = false
            let rc = self.executeCommand(["seek", String(format: "%.3f", clamped), seekFlag])
            guard rc >= 0 else {
                self.hasSettledAfterSeek = true
                throw PlaybackError.commandFailed(self.errorMessage(rc))
            }
            self.currentState.currentTime = clamped
            self.publishState(force: true)
        }
    }

    public func stepFrameForward() async throws {
        try await stepFrameForward(generation: activeMediaGeneration)
    }

    public func stepFrameForward(generation: UInt64) async throws {
        try await onWorkerForGeneration(generation) {
            let rc = self.executeCommand(["frame-step"])
            guard rc >= 0 else {
                throw PlaybackError.commandFailed(self.errorMessage(rc))
            }
            self.currentState.status = .paused
            self.currentState.currentTime = self.getDouble("time-pos") ?? self.currentState.currentTime
            self.publishState(force: true)
        }
    }

    public func stepFrameBackward() async throws {
        try await stepFrameBackward(generation: activeMediaGeneration)
    }

    public func stepFrameBackward(generation: UInt64) async throws {
        try await onWorkerForGeneration(generation) {
            let rc = self.executeCommand(["frame-back-step"])
            guard rc >= 0 else {
                throw PlaybackError.commandFailed(self.errorMessage(rc))
            }
            self.currentState.status = .paused
            self.currentState.currentTime = self.getDouble("time-pos") ?? self.currentState.currentTime
            self.publishState(force: true)
        }
    }

    public func setPlaybackRate(_ rate: Double) async throws {
        try await setPlaybackRate(rate, generation: activeMediaGeneration)
    }

    public func setPlaybackRate(_ rate: Double, generation: UInt64) async throws {
        try await onWorkerForGeneration(generation) {
            let clamped = PlaybackSpeedPreset.clamp(rate)
            try self.setDouble("speed", clamped)
            self.currentState.playbackRate = clamped
            self.publishState(force: true)
        }
    }

    public func setPitchPreservation(_ enabled: Bool) async throws {
        try await setPitchPreservation(enabled, generation: activeMediaGeneration)
    }

    public func setPitchPreservation(_ enabled: Bool, generation: UInt64) async throws {
        try await onWorkerForGeneration(generation) {
            try self.setFlag("audio-pitch-correction", enabled)
            self.currentState.isPitchPreserved = enabled
            self.publishState(force: true)
        }
    }

    public func setVolume(_ normalized: Double) async throws {
        try await setVolume(normalized, generation: activeMediaGeneration)
    }

    public func setVolume(_ normalized: Double, generation: UInt64) async throws {
        try await onWorkerForGeneration(generation) {
            let clamped = max(0.0, min(1.0, normalized))
            try self.setDouble("volume", clamped * 100.0)
            self.currentState.volume = clamped
            self.publishState(force: true)
        }
    }

    public func setMuted(_ muted: Bool) async throws {
        try await setMuted(muted, generation: activeMediaGeneration)
    }

    public func setMuted(_ muted: Bool, generation: UInt64) async throws {
        try await onWorkerForGeneration(generation) {
            try self.setFlag("mute", muted)
            self.currentState.isMuted = muted
            self.publishState(force: true)
        }
    }

    public func selectAudioTrack(_ id: TrackID?) async throws {
        try await selectAudioTrack(id, generation: activeMediaGeneration)
    }

    public func selectAudioTrack(_ id: TrackID?, generation: UInt64) async throws {
        try await onWorkerForGeneration(generation) {
            if let id {
                guard self.currentState.audioTracks.contains(where: { $0.id == id }) else {
                    throw PlaybackError.trackSelectionFailed("audio track \(id.rawValue) is not available in this file")
                }
                let rc = self.setPropertyStringRC("aid", String(id.rawValue))
                guard rc >= 0 else { throw PlaybackError.trackSelectionFailed(self.errorMessage(rc)) }
            } else {
                try self.setString("aid", "no")
            }
            self.refreshTracksAndMetadata()
            self.publishState(force: true)
        }
    }

    public func selectSubtitleTrack(_ id: TrackID?, slot: SubtitleSlot) async throws {
        try await selectSubtitleTrack(id, slot: slot, generation: activeMediaGeneration)
    }

    public func selectSubtitleTrack(_ id: TrackID?, slot: SubtitleSlot, generation: UInt64) async throws {
        try await onWorkerForGeneration(generation) {
            let prop = slot == .primary ? "sid" : "secondary-sid"
            if let id {
                guard self.currentState.subtitleTracks.contains(where: { $0.id == id }) else {
                    throw PlaybackError.trackSelectionFailed("subtitle track \(id.rawValue) is not available in this file")
                }
                let rc = self.setPropertyStringRC(prop, String(id.rawValue))
                guard rc >= 0 else { throw PlaybackError.trackSelectionFailed(self.errorMessage(rc)) }
            } else {
                try self.setString(prop, "no")
            }
            self.refreshTracksAndMetadata()
            self.publishState(force: true)
        }
    }

    public func setAudioDelay(_ seconds: TimeInterval) async throws {
        try await setAudioDelay(seconds, generation: activeMediaGeneration)
    }

    public func setAudioDelay(_ seconds: TimeInterval, generation: UInt64) async throws {
        try await onWorkerForGeneration(generation) {
            let value = SyncDelay.normalize(seconds)
            try self.setDouble("audio-delay", value)
            self.currentState.audioDelay = value
            self.publishState(force: true)
        }
    }

    public func setSubtitleDelay(_ seconds: TimeInterval) async throws {
        try await setSubtitleDelay(seconds, generation: activeMediaGeneration)
    }

    public func setSubtitleDelay(_ seconds: TimeInterval, generation: UInt64) async throws {
        try await onWorkerForGeneration(generation) {
            let value = SyncDelay.normalize(seconds)
            try self.setDouble("sub-delay", value)
            self.currentState.subtitleDelay = value
            self.publishState(force: true)
        }
    }

    public func applySubtitleStyle(_ style: SubtitleStyle) async throws {
        try await applySubtitleStyle(style, generation: activeMediaGeneration)
    }

    public func applySubtitleStyle(_ style: SubtitleStyle, generation: UInt64) async throws {
        try await onWorkerForGeneration(generation) {
            self.bidiNormalizationEnabled = style.bidiNormalizationEnabled
            try self.setString("sub-font", style.fontFamily)
            try self.setDouble("sub-font-size", style.fontSize)
            try self.setFlag("sub-bold", style.isBold)
            try self.setFlag("sub-italic", style.isItalic)
            try self.setString("sub-color", Self.mpvColor(hex: style.textColorHex, opacity: 1.0))
            // Keep libmpv sub-spacing at 0 because mpv's sub-spacing adjusts character tracking (\fsp),
            // which breaks Arabic cursive glyph joining in HarfBuzz/libass.
            try self.setDouble("sub-spacing", 0)
            // Enforce max line width via horizontal margin scaling
            let widthMargin = Double(max(0, 100 - style.maxLineWidthPercent)) * 3.0
            try self.setInt64("sub-margin-x", Int64(max(style.marginX, widthMargin)))
            try self.setInt64("sub-margin-y", Int64(style.marginY))
            try self.setString("sub-align-x", style.horizontalAlignment.rawValue)
            try self.setString("sub-align-y", style.verticalAlignment.rawValue)

            try self.setString("sub-border-color", Self.mpvColor(hex: style.outlineColorHex, opacity: 1.0))
            try self.setDouble("sub-border-size", style.outlineThickness)

            if style.shadowEnabled {
                try self.setString("sub-shadow-color", Self.mpvColor(hex: style.shadowColorHex, opacity: style.shadowOpacity))
                try self.setDouble("sub-shadow-offset", style.shadowOffset)
            } else {
                try self.setString("sub-shadow-color", "#00000000")
                try self.setDouble("sub-shadow-offset", 0)
            }

            if style.backgroundEnabled {
                try self.setString("sub-back-color", Self.mpvColor(hex: style.backgroundColorHex, opacity: style.backgroundOpacity))
            } else {
                try self.setString("sub-back-color", "#00000000")
            }

            try self.setString("sub-ass-override", "force")
        }
    }

    public func setSecondarySubtitlePosition(_ percent: Int) async throws {
        try await setSecondarySubtitlePosition(percent, generation: activeMediaGeneration)
    }

    public func setSecondarySubtitlePosition(_ percent: Int, generation: UInt64) async throws {
        try await onWorkerForGeneration(generation) {
            let clamped = max(0, min(100, percent))
            try self.setInt64("secondary-sub-pos", Int64(clamped))
        }
    }

    // MARK: - Phase 5 Video Studio & Audio Studio

    public func applyVideoTransform(_ transform: VideoTransformState, canvasAspectRatio: Double?) async throws {
        try await applyVideoTransform(transform, canvasAspectRatio: canvasAspectRatio, generation: activeMediaGeneration, forceApply: false)
    }

    public func applyVideoTransform(_ transform: VideoTransformState, canvasAspectRatio: Double?, generation: UInt64) async throws {
        try await applyVideoTransform(transform, canvasAspectRatio: canvasAspectRatio, generation: generation, forceApply: false)
    }

    public func applyVideoTransform(_ transform: VideoTransformState, canvasAspectRatio: Double?, generation: UInt64, forceApply: Bool) async throws {
        if forceApply {
            cancelPendingInteractiveTransform()
        }
        try await onWorkerForGeneration(generation) {
            try self.applyVideoTransformOnWorker(transform, canvasAspectRatio: canvasAspectRatio, forceApply: forceApply)
        }
    }

    public func cancelPendingInteractiveTransform() {
        interactiveTransformLock.withLock {
            pendingInteractiveTransform = nil
        }
    }

    public func submitInteractiveVideoTransform(_ transform: VideoTransformState, canvasAspectRatio: Double?, generation: UInt64) {
        let shouldSchedule = interactiveTransformLock.withLock { () -> Bool in
            pendingInteractiveTransform = (transform, canvasAspectRatio, generation)
            guard !interactiveTransformDrainScheduled else { return false }
            interactiveTransformDrainScheduled = true
            return true
        }
        guard shouldSchedule else { return }
        workerQueue.async { [weak self] in
            self?.drainInteractiveVideoTransformOnWorker()
        }
    }

    private func drainInteractiveVideoTransformOnWorker() {
        while true {
            let next: (transform: VideoTransformState, aspect: Double?, generation: UInt64)? = interactiveTransformLock.withLock {
                if let pending = pendingInteractiveTransform {
                    pendingInteractiveTransform = nil
                    return pending
                }
                interactiveTransformDrainScheduled = false
                return nil
            }
            guard let next else { return }
            guard !isShutDown, isGenerationCurrent(next.generation) else { continue }
            try? applyVideoTransformOnWorker(next.transform, canvasAspectRatio: next.aspect, forceApply: false)
        }
    }

    private func applyVideoTransformOnWorker(_ transform: VideoTransformState, canvasAspectRatio: Double?, forceApply: Bool) throws {
        let prev = forceApply ? nil : self.lastAppliedVideoTransform
        let prevAspect = forceApply ? nil : self.lastAppliedCanvasAspectRatio

        // 1. Flip (libavfilter hflip/vflip only when enabled; empty string restores zero-copy VideoToolbox)
        let targetVF = transform.mpvFlipVideoFilter
        if prev?.mpvFlipVideoFilter != targetVF {
            if (self.getString("vf") ?? "") != targetVF {
                try self.setString("vf", targetVF)
            }
        }
        // 2. Rotation (0 / 90 / 180 / 270)
        if prev?.rotation != transform.rotation {
            try self.setInt64("video-rotate", Int64(transform.rotation.rawValue))
        }
        // 3. Display crop
        let cropStr = transform.crop.mpvVideoCropString
        if prev?.crop.mpvVideoCropString != cropStr {
            if (self.getString("video-crop") ?? "") != cropStr {
                try self.setString("video-crop", cropStr)
            }
        }
        // 4. Aspect ratio override
        let aspectStr = transform.aspectRatio.mpvAspectOverrideString
        if prev?.aspectRatio.mpvAspectOverrideString != aspectStr {
            try self.setString("video-aspect-override", aspectStr)
        }

        // 5. Fit / Fill / Fit Width / Fit Height / 100% Original / Zoom
        let zoomChanged = prev?.zoom != transform.zoom || prevAspect != canvasAspectRatio
        if zoomChanged {
            switch transform.zoom.mode {
            case .fit:
                if prev?.zoom.mode != .fit {
                    try self.setString("video-unscaled", "no")
                    try self.setDouble("panscan", 0.0)
                }
                try self.setDouble("video-zoom", transform.zoom.mpvVideoZoom)
            case .fill:
                if prev?.zoom.mode != .fill {
                    try self.setString("video-unscaled", "no")
                    try self.setDouble("panscan", 1.0)
                }
                try self.setDouble("video-zoom", transform.zoom.mpvVideoZoom)
            case .original:
                if prev?.zoom.mode != .original {
                    try self.setString("video-unscaled", "yes")
                    try self.setDouble("panscan", 0.0)
                }
                try self.setDouble("video-zoom", transform.zoom.mpvVideoZoom)
            case .fitToWidth, .fitToHeight:
                if prev?.zoom.mode != transform.zoom.mode {
                    try self.setString("video-unscaled", "no")
                    try self.setDouble("panscan", 0.0)
                }
                let srcAspect = self.getDouble("video-params/aspect") ?? (16.0 / 9.0)
                let canvasAspect = canvasAspectRatio ?? srcAspect
                let axisMult = ZoomPanGeometry.effectiveZoomForFitMode(
                    transform.zoom.mode,
                    sourceAspect: srcAspect,
                    canvasAspect: canvasAspect
                ) ?? 1.0
                let effectiveScale = axisMult * transform.zoom.clampedScale
                try self.setDouble("video-zoom", log2(max(0.25, effectiveScale)))
            case .custom:
                if prev?.zoom.mode != .custom {
                    try self.setString("video-unscaled", "no")
                    try self.setDouble("panscan", 0.0)
                }
                try self.setDouble("video-zoom", transform.zoom.mpvVideoZoom)
            }
        }

        // 6. Clamped pan
        let clampedPan = ZoomPanGeometry.clampedPan(
            transform.pan,
            forScale: transform.zoom.clampedScale,
            mode: transform.zoom.mode
        )
        let prevClampedPan = prev.map {
            ZoomPanGeometry.clampedPan($0.pan, forScale: $0.zoom.clampedScale, mode: $0.zoom.mode)
        }
        if prevClampedPan?.x != clampedPan.x {
            try self.setDouble("video-pan-x", clampedPan.x)
        }
        if prevClampedPan?.y != clampedPan.y {
            try self.setDouble("video-pan-y", clampedPan.y)
        }

        self.lastAppliedVideoTransform = transform
        self.lastAppliedCanvasAspectRatio = canvasAspectRatio
        let layer = self.handleLock.withLock { self.attachedLayer }
        layer?.scheduleDisplay()
    }

    public func applyVideoAdjustments(_ adjustments: VideoAdjustmentState) async throws {
        try await applyVideoAdjustments(adjustments, generation: activeMediaGeneration)
    }

    public func applyVideoAdjustments(_ adjustments: VideoAdjustmentState, generation: UInt64) async throws {
        try await onWorkerForGeneration(generation) {
            let clean = adjustments.clamped()
            let prev = self.lastAppliedVideoAdjustments
            if prev?.brightness != clean.brightness { try self.setDouble("brightness", clean.brightness) }
            if prev?.contrast != clean.contrast { try self.setDouble("contrast", clean.contrast) }
            if prev?.saturation != clean.saturation { try self.setDouble("saturation", clean.saturation) }
            if prev?.gamma != clean.gamma { try self.setDouble("gamma", clean.gamma) }
            if prev?.hue != clean.hue { try self.setDouble("hue", clean.hue) }
            if prev?.sharpen != clean.sharpen { try self.setDouble("sharpen", clean.sharpen) }
            self.lastAppliedVideoAdjustments = clean
        }
    }

    public func applyAudioProcessing(_ processing: AudioProcessingState) async throws {
        try await applyAudioProcessing(processing, generation: activeMediaGeneration)
    }

    public func applyAudioProcessing(_ processing: AudioProcessingState, generation: UInt64) async throws {
        try await onWorkerForGeneration(generation) {
            try self.setString("audio-channels", processing.channelMode.mpvValue)
            try self.setFlag("audio-pitch-correction", processing.isPitchPreserved)
            self.currentState.isPitchPreserved = processing.isPitchPreserved

            let graph = AudioFilterGraphBuilder.buildLavfiGraph(for: processing)
            let rc = self.setPropertyStringRC("af", graph)
            if rc < 0 {
                throw PlaybackError.commandFailed("Audio filter graph rejected: \(self.errorMessage(rc))")
            }
            self.publishState(force: true)
        }
    }

    public func availableAudioOutputDevices() async -> [AudioOutputDevice] {
        await onWorkerValue {
            let json = self.getString("audio-device-list") ?? "[]"
            return AudioOutputDevice.parseMpvDeviceListJSON(json)
        }
    }

    public func activeAudioOutputDeviceID() async -> String {
        await onWorkerValue {
            self.getString("audio-device") ?? "auto"
        }
    }

    public func setAudioOutputDevice(_ deviceID: String) async throws {
        try await setAudioOutputDevice(deviceID, generation: activeMediaGeneration)
    }

    public func setAudioOutputDevice(_ deviceID: String, generation: UInt64) async throws {
        try await onWorkerForGeneration(generation) {
            let target = deviceID.trimmingCharacters(in: .whitespacesAndNewlines)
            var resolved = target.isEmpty ? "auto" : target
            let devices = AudioOutputDevice.parseMpvDeviceListJSON(self.getString("audio-device-list") ?? "[]")
            if resolved.hasPrefix("coreaudio/") {
                let suffix = String(resolved.dropFirst("coreaudio/".count))
                let avfCandidate = "avfoundation/\(suffix)"
                if devices.contains(where: { $0.id == avfCandidate }) {
                    resolved = avfCandidate
                }
            }
            guard resolved == "auto" || devices.contains(where: { $0.id == resolved }) else {
                _ = self.setPropertyStringRC("audio-device", "auto")
                if self.hasLoadedCurrentMedia {
                    _ = self.executeCommand(["ao-reload"])
                }
                throw PlaybackError.commandFailed("Audio output device '\(resolved)' is unavailable; fell back to System Default.")
            }
            let rc = self.setPropertyStringRC("audio-device", resolved)
            if rc < 0 {
                _ = self.setPropertyStringRC("audio-device", "auto")
                if self.hasLoadedCurrentMedia {
                    _ = self.executeCommand(["ao-reload"])
                }
                throw PlaybackError.commandFailed("Could not switch audio output to '\(resolved)' (\(self.errorMessage(rc))); fell back to System Default.")
            }
            if resolved == "auto" && self.hasLoadedCurrentMedia {
                _ = self.executeCommand(["ao-reload"])
            }
        }
    }

    private static func mpvColor(hex: String, opacity: Double) -> String {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var r = "FF", g = "FF", b = "FF"
        var baseAlpha = 1.0
        if cleaned.count >= 6 {
            let idx0 = cleaned.startIndex
            let idx2 = cleaned.index(idx0, offsetBy: 2)
            let idx4 = cleaned.index(idx0, offsetBy: 4)
            let idx6 = cleaned.index(idx0, offsetBy: 6)
            r = String(cleaned[idx0..<idx2])
            g = String(cleaned[idx2..<idx4])
            b = String(cleaned[idx4..<idx6])
            if cleaned.count == 8, let aByte = Int(cleaned[idx6...], radix: 16) {
                baseAlpha = Double(aByte) / 255.0
            }
        }
        let finalAlpha = max(0, min(255, Int((baseAlpha * opacity * 255.0).rounded())))
        return String(format: "#%02X%@%@%@", finalAlpha, r.uppercased(), g.uppercased(), b.uppercased())
    }

    public func restoreDefaultTrackSelection() async throws {
        try await restoreDefaultTrackSelection(generation: activeMediaGeneration)
    }

    public func restoreDefaultTrackSelection(generation: UInt64) async throws {
        try await onWorkerForGeneration(generation) {
            try self.setString("aid", "auto")
            try self.setString("sid", "auto")
            try self.setString("secondary-sid", "no")
            try self.setFlag("sub-visibility", true)
            try self.setDouble("audio-delay", 0)
            try self.setDouble("sub-delay", 0)
            self.currentState.audioDelay = 0
            self.currentState.subtitleDelay = 0
            self.currentState.isSubtitlesVisible = true
            self.refreshTracksAndMetadata()
            self.publishState(force: true)
        }
    }

    public func waitUntilMediaReady(timeout: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let ready = await onWorkerValue { self.hasLoadedCurrentMedia }
            if ready { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return await onWorkerValue { self.hasLoadedCurrentMedia }
    }

    public func waitUntilSeekSettled(timeout: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let settled = await onWorkerValue {
                let isSeeking = self.getFlag("seeking") ?? false
                return self.hasLoadedCurrentMedia && self.hasSettledAfterSeek && !isSeeking
            }
            if settled { return true }
            try? await Task.sleep(for: .milliseconds(8))
        }
        return await onWorkerValue {
            let isSeeking = self.getFlag("seeking") ?? false
            return self.hasLoadedCurrentMedia && self.hasSettledAfterSeek && !isSeeking
        }
    }

    public func renderTelemetrySnapshot() async -> RenderTelemetrySnapshot {
        let (firstDecoded, loadStart) = await onWorkerValue {
            (self.firstDecodedUptimeNs, self.mediaLoadStartUptimeNs)
        }
        let layerTel: (renderedFrames: Int64, firstRenderedUptimeNs: UInt64?, p50Ms: Double, p95Ms: Double, maxMs: Double) = await MainActor.run {
            self.renderView?.glLayer.currentRenderTelemetry() ?? (0, nil, 0, 0, 0)
        }
        return RenderTelemetrySnapshot(
            renderedFrameCount: layerTel.renderedFrames,
            firstDecodedUptimeNs: firstDecoded,
            firstRenderedUptimeNs: layerTel.firstRenderedUptimeNs,
            mediaLoadStartUptimeNs: loadStart,
            framePacingP50Ms: layerTel.p50Ms,
            framePacingP95Ms: layerTel.p95Ms,
            framePacingMaxMs: layerTel.maxMs
        )
    }

    public func currentSubtitleText() async -> String? {
        await onWorkerValue {
            guard let t = self.getString("sub-text"), !t.isEmpty else { return nil }
            return t
        }
    }

    public func setSubtitlesVisible(_ visible: Bool) async throws {
        try await setSubtitlesVisible(visible, generation: activeMediaGeneration)
    }

    public func setSubtitlesVisible(_ visible: Bool, generation: UInt64) async throws {
        try await onWorkerForGeneration(generation) {
            try self.setFlag("sub-visibility", visible)
            self.currentState.isSubtitlesVisible = visible
            self.publishState(force: true)
        }
    }

    public func setABLoop(a: TimeInterval?, b: TimeInterval?) async throws {
        try await setABLoop(a: a, b: b, generation: activeMediaGeneration)
    }

    public func setABLoop(a: TimeInterval?, b: TimeInterval?, generation: UInt64) async throws {
        try await onWorkerForGeneration(generation) {
            let normA = a.map { max(0, $0) }
            let normB: TimeInterval?
            if let aVal = normA, let bVal = b {
                normB = max(aVal, bVal)
            } else {
                normB = b.map { max(0, $0) }
            }

            if let aVal = normA {
                try self.setDouble("ab-loop-a", aVal)
            } else {
                try self.setString("ab-loop-a", "no")
            }

            if let bVal = normB {
                try self.setDouble("ab-loop-b", bVal)
            } else {
                try self.setString("ab-loop-b", "no")
            }

            self.currentState.abLoopA = normA
            self.currentState.abLoopB = normB
            self.publishState(force: true)
        }
    }

    @discardableResult
    public func loadExternalSubtitle(url: URL, selectImmediately: Bool) async throws -> TrackID {
        try await loadExternalSubtitle(url: url, selectImmediately: selectImmediately, generation: activeMediaGeneration)
    }

    @discardableResult
    public func loadExternalSubtitle(url: URL, selectImmediately: Bool, generation: UInt64) async throws -> TrackID {
        try await onWorkerValueThrowingForGeneration(generation) {
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw PlaybackError.subtitleLoadFailed("File not found: \(url.path)")
            }
            guard SidecarSubtitleMatcher.subtitleExtensions.contains(url.pathExtension.lowercased()) else {
                throw PlaybackError.subtitleLoadFailed("Unsupported subtitle format “.\(url.pathExtension)”. Use SRT, VTT, ASS or SSA.")
            }
            let beforeIDs = Set(self.currentState.subtitleTracks.map(\.engineTrackID))
            let previouslyActive = self.currentState.activePrimarySubtitleID
            let effectiveURL = SubtitleBidiNormalizer.normalizedSubtitleURLIfNeeded(for: url, enabled: self.bidiNormalizationEnabled)
            // "cached" re-selects an identical file instead of creating a duplicate track.
            let mode = selectImmediately ? "cached" : "auto"
            let rc = self.executeCommand(["sub-add", effectiveURL.path, mode])
            guard rc >= 0 else {
                throw PlaybackError.subtitleLoadFailed(self.errorMessage(rc))
            }
            self.refreshTracksAndMetadata()
            let added = self.currentState.subtitleTracks.first {
                $0.isExternal && !beforeIDs.contains($0.engineTrackID)
            } ?? self.currentState.subtitleTracks.first {
                $0.isExternal && (
                    $0.externalURL?.standardizedFileURL.path == url.standardizedFileURL.path ||
                    $0.externalURL?.standardizedFileURL.path == effectiveURL.standardizedFileURL.path
                )
            }
            guard let added else {
                throw PlaybackError.subtitleLoadFailed("“\(url.lastPathComponent)” contains no readable subtitle cues.")
            }
            if !selectImmediately, let previouslyActive {
                // Defensive: "auto" must never change the active subtitle.
                _ = self.setPropertyStringRC("sid", String(previouslyActive.rawValue))
                self.refreshTracksAndMetadata()
            }
            self.publishState(force: true)
            self.eventContinuation.yield(.tracksChanged)
            return added.id
        }
    }

    public func removeExternalSubtitle(_ id: TrackID) async throws {
        try await removeExternalSubtitle(id, generation: activeMediaGeneration)
    }

    public func removeExternalSubtitle(_ id: TrackID, generation: UInt64) async throws {
        try await onWorkerForGeneration(generation) {
            let rc = self.executeCommand(["sub-remove", String(id.rawValue)])
            guard rc >= 0 else {
                throw PlaybackError.subtitleLoadFailed(self.errorMessage(rc))
            }
            self.refreshTracksAndMetadata()
            self.publishState(force: true)
            self.eventContinuation.yield(.tracksChanged)
        }
    }

    public func captureRawPNG(includeSubtitles: Bool, destination: URL) async throws {
        // Wait briefly for any in-flight file load or seek to settle so FBO capture reflects the target timestamp.
        let settleDeadline = Date().addingTimeInterval(2.5)
        while Date() < settleDeadline {
            let settled = await onWorkerValue {
                let isSeeking = self.getFlag("seeking") ?? false
                return self.hasLoadedCurrentMedia && self.hasPlaybackStarted && !isSeeking && self.hasSettledAfterSeek
            }
            if settled { break }
            await MainActor.run {
                self.renderView?.nudgeRenderDisplay()
                RunLoop.main.run(until: Date().addingTimeInterval(0.015))
            }
            try await Task.sleep(for: .milliseconds(15))
        }

        let (layer, pixelSize) = await MainActor.run { () -> (LibmpvCAOpenGLLayer?, (Int32, Int32)) in
            guard let view = self.renderView else { return (nil, (1280, 720)) }
            let scale = view.window?.backingScaleFactor ?? view.glLayer.contentsScale
            let w = max(1280, Int32(view.bounds.width * scale))
            let h = max(720, Int32(view.bounds.height * scale))
            return (view.glLayer, (w, h))
        }
        guard let layer else {
            throw PlaybackError.commandFailed("No OpenGL render surface attached for PNG capture")
        }

        let previousSubVisibility: Bool? = await onWorkerValue {
            guard !includeSubtitles else { return nil }
            let prev = self.getFlag("sub-visibility") ?? true
            try? self.setFlag("sub-visibility", false)
            return prev
        }
        defer {
            if let prev = previousSubVisibility {
                workerQueue.async { [weak self] in
                    try? self?.setFlag("sub-visibility", prev)
                }
            }
        }

        try await MainActor.run {
            try layer.captureRenderedPNG(to: destination, width: pixelSize.0, height: pixelSize.1)
        }
    }

    public func currentStateSnapshot() async -> PlaybackState {
        await onWorkerValue { self.currentState }
    }

    public func currentState() async -> PlaybackState {
        await onWorkerValue {
            var copy = self.currentState
            copy.mediaGeneration = self.activeMediaGeneration
            return copy
        }
    }

    public func currentDiagnostics() async -> PlaybackDiagnostic {
        await onWorkerValue {
            PlaybackDiagnostic(
                engineVersion: self.getString("mpv-version") ?? "unknown",
                ffmpegVersion: self.getString("ffmpeg-version") ?? "unknown",
                libassVersion: self.getString("libass-version") ?? "unknown",
                renderBackend: self.currentCapabilities.renderBackendName,
                hwdecCurrent: self.getString("hwdec-current") ?? "none",
                tlsVerifyEnabled: self.getFlag("tls-verify") ?? false,
                videoCodec: (self.hasLoadedCurrentMedia && self.hasPlaybackStarted ? self.getString("video-codec") : nil) ?? "—",
                audioCodec: (self.hasLoadedCurrentMedia && self.hasPlaybackStarted ? self.getString("audio-codec-name") : nil) ?? "—",
                pixelFormat: self.getString("video-params/pixelformat") ?? "—",
                droppedFrameCount: self.getInt64("frame-drop-count") ?? 0,
                recentLogs: self.recentLogs,
                audioOutputDriver: self.getString("current-ao") ?? "—",
                audioOutputDevice: self.getString("audio-device") ?? "—",
                audioOutputParams: self.getString("audio-out-params/samplerate").map { rate in
                    "\(rate) Hz · \(self.getString("audio-out-params/hr-channels") ?? self.getString("audio-out-params/channels") ?? "?") · \(self.getString("audio-out-params/format") ?? "?")"
                } ?? "—"
            )
        }
    }

    // MARK: - Worker internals

    private func initializeEngineOnWorker(initialConfig: InitialPlaybackConfig = InitialPlaybackConfig()) throws {
        guard let handle = mpv_create() else {
            throw PlaybackError.engineInitializationFailed("mpv_create returned nil")
        }
        self.mpv = handle

        mpv_set_option_string(handle, "vo", "libmpv")
        mpv_set_option_string(handle, "hwdec", "videotoolbox")
        mpv_set_option_string(handle, "video-timing-offset", "0")
        mpv_set_option_string(handle, "vd-lavc-threads", "0")
        mpv_set_option_string(handle, "demuxer-max-bytes", "67108864")
        mpv_set_option_string(handle, "demuxer-max-back-bytes", "33554432")
        // Prefer mpv's avfoundation AO so AirPods/Bluetooth and speakers work directly on macOS 26/27
        // without hitting CoreAudio AudioUnit channel-layout tag 6619138 (-50).
        mpv_set_option_string(handle, "ao", "avfoundation,coreaudio")
        mpv_set_option_string(handle, "keep-open", "yes")
        mpv_set_option_string(handle, "audio-pitch-correction", initialConfig.isPitchPreserved ? "yes" : "no")
        if initialConfig.playbackRate != 1.0 {
            var rate = PlaybackSpeedPreset.clamp(initialConfig.playbackRate)
            mpv_set_option(handle, "speed", MPV_FORMAT_DOUBLE, &rate)
        }
        if let vol = initialConfig.volume {
            var mpvVol = max(0.0, min(1.0, vol)) * 100.0
            mpv_set_option(handle, "volume", MPV_FORMAT_DOUBLE, &mpvVol)
        }
        mpv_set_option_string(handle, "sub-auto", "no")
        mpv_set_option_string(handle, "sub-font", "Geeza Pro")
        mpv_set_option_string(handle, "sub-font-size", "48")
        mpv_set_option_string(handle, "tls-verify", "yes")
        mpv_request_log_messages(handle, "warn")

        let initRC = mpv_initialize(handle)
        guard initRC >= 0 else {
            let msg = errorMessage(initRC)
            mpv_destroy(handle)
            self.mpv = nil
            throw PlaybackError.engineInitializationFailed(msg)
        }
        handleLock.withLock {
            self.safeHandle = handle
        }

        mpv_observe_property(handle, 0, "time-pos", MPV_FORMAT_DOUBLE)
        mpv_observe_property(handle, 0, "duration", MPV_FORMAT_DOUBLE)
        mpv_observe_property(handle, 0, "demuxer-cache-time", MPV_FORMAT_DOUBLE)
        mpv_observe_property(handle, 0, "pause", MPV_FORMAT_FLAG)
        mpv_observe_property(handle, 0, "speed", MPV_FORMAT_DOUBLE)
        mpv_observe_property(handle, 0, "sub-visibility", MPV_FORMAT_FLAG)
        mpv_observe_property(handle, 0, "hwdec-current", MPV_FORMAT_STRING)
        mpv_observe_property(handle, 0, "track-list/count", MPV_FORMAT_INT64)
        mpv_observe_property(handle, 0, "audio-delay", MPV_FORMAT_DOUBLE)
        mpv_observe_property(handle, 0, "sub-delay", MPV_FORMAT_DOUBLE)
        mpv_observe_property(handle, 0, "volume", MPV_FORMAT_DOUBLE)
        mpv_observe_property(handle, 0, "mute", MPV_FORMAT_FLAG)

        wakeupSource.setEventHandler { [weak self] in
            self?.drainEventsOnWorker()
        }
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        mpv_set_wakeup_callback(handle, libmpvWakeupCallback, selfPtr)
        wakeupSource.resume()

        let tlsOn = getFlag("tls-verify") ?? false
        currentCapabilities.isTLSVerificationEnabled = tlsOn
        capabilitiesContinuation.yield(currentCapabilities)
        stateContinuation.yield(currentState)
        registerAudioHotplugListeners()
    }

    private func registerAudioHotplugListeners() {
        let systemObject = AudioObjectID(kAudioObjectSystemObject)
        var defaultOutputAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var devicesAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let defaultBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.scheduleAudioHotplugReload()
        }
        let devicesBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.scheduleAudioHotplugReload()
        }

        if AudioObjectAddPropertyListenerBlock(systemObject, &defaultOutputAddress, workerQueue, defaultBlock) == noErr {
            defaultAudioDeviceListenerBlock = defaultBlock
        }
        if AudioObjectAddPropertyListenerBlock(systemObject, &devicesAddress, workerQueue, devicesBlock) == noErr {
            audioDevicesListListenerBlock = devicesBlock
        }
    }

    private func unregisterAudioHotplugListeners() {
        pendingAudioHotplugWorkItem?.cancel()
        pendingAudioHotplugWorkItem = nil

        let systemObject = AudioObjectID(kAudioObjectSystemObject)
        if let block = defaultAudioDeviceListenerBlock {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(systemObject, &address, workerQueue, block)
            defaultAudioDeviceListenerBlock = nil
        }
        if let block = audioDevicesListListenerBlock {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDevices,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(systemObject, &address, workerQueue, block)
            audioDevicesListListenerBlock = nil
        }
    }

    private func scheduleAudioHotplugReload() {
        guard !isShutDown, mpv != nil else { return }
        pendingAudioHotplugWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isShutDown, self.mpv != nil else { return }
            self.pendingAudioHotplugWorkItem = nil
            let currentDev = self.getString("audio-device") ?? "auto"
            let devices = AudioOutputDevice.parseMpvDeviceListJSON(self.getString("audio-device-list") ?? "[]")
            if currentDev == "auto" || currentDev.isEmpty {
                if self.hasLoadedCurrentMedia {
                    _ = self.executeCommand(["ao-reload"])
                }
            } else if !devices.contains(where: { $0.id == currentDev }) {
                _ = self.setPropertyStringRC("audio-device", "auto")
                if self.hasLoadedCurrentMedia {
                    _ = self.executeCommand(["ao-reload"])
                }
            }
            self.eventContinuation.yield(.audioOutputDevicesChanged)
        }
        pendingAudioHotplugWorkItem = work
        workerQueue.asyncAfter(deadline: .now() + .milliseconds(180), execute: work)
    }

    private func drainEventsOnWorker() {
        guard let handle = mpv, !isShutDown else { return }
        while let ev = mpv_wait_event(handle, 0) {
            let id = ev.pointee.event_id
            if id == MPV_EVENT_NONE { break }

            switch id {
            case MPV_EVENT_LOG_MESSAGE:
                if let logPtr = ev.pointee.data?.assumingMemoryBound(to: mpv_event_log_message.self) {
                    let prefix = logPtr.pointee.prefix.map { String(cString: $0) } ?? ""
                    let text = logPtr.pointee.text.map { String(cString: $0) } ?? ""
                    let line = "[\(prefix)] \(text.trimmingCharacters(in: .whitespacesAndNewlines))"
                    recentLogs.append(line)
                    if recentLogs.count > 40 { recentLogs.removeFirst() }
                }

            case MPV_EVENT_START_FILE:
                hasLoadedCurrentMedia = false
                hasPlaybackStarted = false
                hasSettledAfterSeek = true

            case MPV_EVENT_FILE_LOADED:
                hasLoadedCurrentMedia = true
                refreshTracksAndMetadata()
                currentState.status = (getFlag("pause") ?? false) ? .paused : .playing
                publishState(force: true)
                if let media = currentState.media {
                    eventContinuation.yield(.mediaLoaded(media))
                }

            case MPV_EVENT_VIDEO_RECONFIG:
                refreshDecoderCapability()
                refreshTracksAndMetadata()
                publishState(force: true)

            case MPV_EVENT_PLAYBACK_RESTART:
                hasPlaybackStarted = true
                if firstDecodedUptimeNs == nil {
                    firstDecodedUptimeNs = DispatchTime.now().uptimeNanoseconds
                }
                if !(getFlag("seeking") ?? false) {
                    hasSettledAfterSeek = true
                }
                refreshDecoderCapability()
                refreshTracksAndMetadata()
                currentState.currentTime = getDouble("time-pos") ?? currentState.currentTime
                currentState.status = (getFlag("pause") ?? false) ? .paused : .playing
                publishState(force: true)

            case MPV_EVENT_SEEK:
                break

            case MPV_EVENT_END_FILE:
                if let endPtr = ev.pointee.data?.assumingMemoryBound(to: mpv_event_end_file.self) {
                    let reason = endPtr.pointee.reason
                    let errCode = endPtr.pointee.error
                    if reason == MPV_END_FILE_REASON_ERROR {
                        let msg = errorMessage(errCode)
                        let err: PlaybackError = (errCode == MPV_ERROR_LOADING_FAILED.rawValue || msg.localizedCaseInsensitiveContains("unrecognized"))
                            ? .corruptMedia(msg)
                            : .unsupportedFormat(msg)
                        currentState.status = .failed(err)
                        publishState(force: true)
                        eventContinuation.yield(.error(err))
                    } else if reason == MPV_END_FILE_REASON_EOF {
                        currentState.status = .ended
                        publishState(force: true)
                        eventContinuation.yield(.endOfFile(reason: "eof"))
                    }
                }

            case MPV_EVENT_PROPERTY_CHANGE:
                if let prop = ev.pointee.data?.assumingMemoryBound(to: mpv_event_property.self) {
                    let name = prop.pointee.name.map { String(cString: $0) } ?? ""
                    handlePropertyChange(name: name, prop: prop.pointee)
                }

            default:
                break
            }
        }
    }

    private func handlePropertyChange(name: String, prop: mpv_event_property) {
        switch name {
        case "time-pos":
            if prop.format == MPV_FORMAT_DOUBLE, let ptr = prop.data?.assumingMemoryBound(to: Double.self) {
                currentState.currentTime = ptr.pointee
                publishState(force: false)
            }
        case "duration":
            if prop.format == MPV_FORMAT_DOUBLE, let ptr = prop.data?.assumingMemoryBound(to: Double.self) {
                currentState.duration = ptr.pointee
                currentState.media?.duration = ptr.pointee
                publishState(force: true)
            }
        case "demuxer-cache-time":
            if prop.format == MPV_FORMAT_DOUBLE, let ptr = prop.data?.assumingMemoryBound(to: Double.self) {
                currentState.bufferedTime = ptr.pointee
                publishState(force: false)
            }
        case "speed":
            if prop.format == MPV_FORMAT_DOUBLE, let ptr = prop.data?.assumingMemoryBound(to: Double.self) {
                currentState.playbackRate = PlaybackSpeedPreset.clamp(ptr.pointee)
                publishState(force: true)
            }
        case "audio-delay":
            if prop.format == MPV_FORMAT_DOUBLE, let ptr = prop.data?.assumingMemoryBound(to: Double.self) {
                currentState.audioDelay = SyncDelay.normalize(ptr.pointee)
                publishState(force: true)
            }
        case "sub-delay":
            if prop.format == MPV_FORMAT_DOUBLE, let ptr = prop.data?.assumingMemoryBound(to: Double.self) {
                currentState.subtitleDelay = SyncDelay.normalize(ptr.pointee)
                publishState(force: true)
            }
        case "volume":
            if prop.format == MPV_FORMAT_DOUBLE, let ptr = prop.data?.assumingMemoryBound(to: Double.self) {
                currentState.volume = max(0.0, min(1.0, ptr.pointee / 100.0))
                publishState(force: true)
            }
        case "mute":
            if prop.format == MPV_FORMAT_FLAG, let ptr = prop.data?.assumingMemoryBound(to: Int32.self) {
                currentState.isMuted = (ptr.pointee != 0)
                publishState(force: true)
            }
        case "sub-visibility":
            if prop.format == MPV_FORMAT_FLAG, let ptr = prop.data?.assumingMemoryBound(to: Int32.self) {
                currentState.isSubtitlesVisible = (ptr.pointee != 0)
                publishState(force: true)
            }
        case "pause":
            if prop.format == MPV_FORMAT_FLAG, let ptr = prop.data?.assumingMemoryBound(to: Int32.self) {
                if case .failed = currentState.status { break }
                if currentState.status == .loading || currentState.status == .idle || currentState.media == nil { break }
                currentState.status = ptr.pointee != 0 ? .paused : .playing
                publishState(force: true)
            }
        case "hwdec-current":
            refreshDecoderCapability()
        case "track-list/count":
            refreshTracksAndMetadata()
            publishState(force: true)
            eventContinuation.yield(.tracksChanged)
        default:
            break
        }
    }

    private func refreshDecoderCapability() {
        let hw = getString("hwdec-current") ?? ""
        let vCodec = getString("video-codec") ?? "software"
        if !hw.isEmpty && hw != "no" {
            currentCapabilities.activeDecoderMode = .hardware(backend: hw)
        } else {
            currentCapabilities.activeDecoderMode = .software(codec: vCodec)
        }
        currentCapabilities.isTLSVerificationEnabled = getFlag("tls-verify") ?? true
        capabilitiesContinuation.yield(currentCapabilities)
    }

    private func refreshTracksAndMetadata(force: Bool = false) {
        let count = Int(getInt64("track-list/count") ?? 0)
        let currentAID = getInt64("aid").map(Int.init)
        let currentSID = getInt64("sid").map(Int.init)
        let currentSecSID = getInt64("secondary-sid").map(Int.init)
        let chapCount = Int(getInt64("chapter-list/count") ?? 0)
        let w = getInt64("width") ?? 0
        let h = getInt64("height") ?? 0
        let vCodec = getString("video-codec") ?? ""
        let aCodec = getString("audio-codec-name") ?? ""
        let dur = getDouble("duration") ?? 0
        let sig = "\(count)|\(currentAID ?? -1)|\(currentSID ?? -1)|\(currentSecSID ?? -1)|\(chapCount)|\(w)x\(h)|\(vCodec)|\(aCodec)|\(Int(dur * 10))"
        if !force && lastTrackSignature == sig {
            refreshDecoderCapability()
            return
        }
        lastTrackSignature = sig

        var audio: [MediaTrack] = []
        var subs: [MediaTrack] = []
        var activeAudio: TrackID?
        var activePriSub: TrackID?
        var activeSecSub: TrackID?

        for i in 0..<count {
            let typeStr = getString("track-list/\(i)/type") ?? ""
            let trackID = Int(getInt64("track-list/\(i)/id") ?? Int64(i + 1))
            let lang = getString("track-list/\(i)/lang")
            let title = getString("track-list/\(i)/title")
            let codec = getString("track-list/\(i)/codec")
            let isExt = getFlag("track-list/\(i)/external") ?? false
            let isDef = getFlag("track-list/\(i)/default") ?? false
            let isForced = getFlag("track-list/\(i)/forced") ?? false
            let extFilename = getString("track-list/\(i)/external-filename")
            let chCount = getInt64("track-list/\(i)/demux-channel-count").map(Int.init)
            let chLayout = getString("track-list/\(i)/demux-channels")
            let sRate = getInt64("track-list/\(i)/demux-samplerate").map(Int.init)

            if typeStr == "audio" {
                let t = MediaTrack(
                    engineTrackID: trackID,
                    kind: .audio,
                    languageCode: lang,
                    title: title,
                    codec: codec,
                    isExternal: isExt,
                    isDefault: isDef,
                    isForced: isForced,
                    channelCount: chCount,
                    channelLayout: chLayout,
                    sampleRate: sRate
                )
                audio.append(t)
                if currentAID == trackID { activeAudio = t.id }
            } else if typeStr == "sub" {
                let t = MediaTrack(
                    engineTrackID: trackID,
                    kind: .subtitle,
                    languageCode: lang,
                    title: title,
                    codec: codec,
                    isExternal: isExt,
                    isDefault: isDef,
                    isForced: isForced,
                    externalURL: extFilename.map { URL(fileURLWithPath: $0) }
                )
                subs.append(t)
                if currentSID == trackID { activePriSub = t.id }
                if currentSecSID == trackID { activeSecSub = t.id }
            }
        }

        var chapters: [ChapterInfo] = []
        for i in 0..<chapCount {
            let cTitle = getString("chapter-list/\(i)/title") ?? "Chapter \(i + 1)"
            let cTime = getDouble("chapter-list/\(i)/time") ?? 0
            chapters.append(ChapterInfo(id: i, title: cTitle, startTime: cTime))
        }

        currentState.audioTracks = audio
        currentState.subtitleTracks = subs
        currentState.chapters = chapters
        currentState.activeAudioTrackID = activeAudio
        currentState.activePrimarySubtitleID = activePriSub
        currentState.activeSecondarySubtitleID = activeSecSub

        if var media = currentState.media {
            media.duration = dur > 0 ? dur : media.duration
            media.videoCodec = vCodec.isEmpty ? nil : vCodec
            media.audioCodec = aCodec.isEmpty ? nil : aCodec
            if w > 0, h > 0 {
                media.resolution = MediaResolution(width: Int(w), height: Int(h))
            }
            media.fps = getDouble("container-fps")
            currentState.media = media
            currentState.duration = media.duration
        }
        refreshDecoderCapability()
    }

    private func updatePlaybackActivityAssertion(for status: PlaybackStatus) {
        if status == .playing && currentState.media != nil && !isShutDown {
            playbackActivityLock.withLock {
                if playbackActivityToken == nil {
                    playbackActivityToken = ProcessInfo.processInfo.beginActivity(
                        options: [.userInitiated, .idleDisplaySleepDisabled],
                        reason: "MacVideoPlayer active video playback"
                    )
                }
            }
        } else {
            endPlaybackActivityAssertion()
        }
    }

    private func endPlaybackActivityAssertion() {
        let token = playbackActivityLock.withLock { () -> NSObjectProtocol? in
            let existing = playbackActivityToken
            playbackActivityToken = nil
            return existing
        }
        if let token {
            ProcessInfo.processInfo.endActivity(token)
        }
    }

    private func publishState(force: Bool) {
        currentState.mediaGeneration = activeMediaGeneration
        updatePlaybackActivityAssertion(for: currentState.status)
        let now = DispatchTime.now().uptimeNanoseconds
        if !force, now - lastTimePublishUptime < 65_000_000 { // ~15 Hz throttle
            return
        }
        lastTimePublishUptime = now
        stateContinuation.yield(currentState)
    }

    private func executeCommand(_ args: [String]) -> Int32 {
        guard let handle = mpv, !isShutDown else { return MPV_ERROR_UNINITIALIZED.rawValue }
        var cArgs: [UnsafePointer<CChar>?] = args.map { UnsafePointer(strdup($0)) }
        cArgs.append(nil)
        defer {
            for ptr in cArgs where ptr != nil { free(UnsafeMutablePointer(mutating: ptr)) }
        }
        return cArgs.withUnsafeMutableBufferPointer { buf in
            mpv_command(handle, buf.baseAddress)
        }
    }

    private func setFlag(_ name: String, _ value: Bool) throws {
        guard let handle = mpv, !isShutDown else { throw PlaybackError.engineInitializationFailed("Shut down") }
        var flag: Int32 = value ? 1 : 0
        let rc = mpv_set_property(handle, name, MPV_FORMAT_FLAG, &flag)
        guard rc >= 0 else { throw PlaybackError.commandFailed(errorMessage(rc)) }
    }

    private func setDouble(_ name: String, _ value: Double) throws {
        guard let handle = mpv, !isShutDown else { throw PlaybackError.engineInitializationFailed("Shut down") }
        var v = value
        let rc = mpv_set_property(handle, name, MPV_FORMAT_DOUBLE, &v)
        guard rc >= 0 else { throw PlaybackError.commandFailed(errorMessage(rc)) }
    }

    private func setInt64(_ name: String, _ value: Int64) throws {
        guard let handle = mpv, !isShutDown else { throw PlaybackError.engineInitializationFailed("Shut down") }
        var v = value
        let rc = mpv_set_property(handle, name, MPV_FORMAT_INT64, &v)
        guard rc >= 0 else { throw PlaybackError.commandFailed(errorMessage(rc)) }
    }

    private func setString(_ name: String, _ value: String) throws {
        guard let handle = mpv, !isShutDown else { throw PlaybackError.engineInitializationFailed("Shut down") }
        let rc = mpv_set_property_string(handle, name, value)
        guard rc >= 0 else { throw PlaybackError.commandFailed(errorMessage(rc)) }
    }

    private func getString(_ name: String) -> String? {
        guard let handle = mpv, !isShutDown, let ptr = mpv_get_property_string(handle, name) else { return nil }
        defer { mpv_free(ptr) }
        return String(cString: ptr)
    }

    private func getDouble(_ name: String) -> Double? {
        guard let handle = mpv, !isShutDown else { return nil }
        var v: Double = 0
        return mpv_get_property(handle, name, MPV_FORMAT_DOUBLE, &v) >= 0 ? v : nil
    }

    private func getInt64(_ name: String) -> Int64? {
        guard let handle = mpv, !isShutDown else { return nil }
        var v: Int64 = 0
        return mpv_get_property(handle, name, MPV_FORMAT_INT64, &v) >= 0 ? v : nil
    }

    private func getFlag(_ name: String) -> Bool? {
        guard let handle = mpv, !isShutDown else { return nil }
        var v: Int32 = 0
        return mpv_get_property(handle, name, MPV_FORMAT_FLAG, &v) >= 0 ? (v != 0) : nil
    }

    private func errorMessage(_ code: Int32) -> String {
        String(cString: mpv_error_string(code))
    }

    private func onWorker(_ block: @escaping @Sendable () throws -> Void) async throws {
        try await withCheckedThrowingContinuation { cont in
            workerQueue.async {
                do {
                    try block()
                    cont.resume()
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    private func onWorkerForGeneration(_ generation: UInt64, _ block: @escaping @Sendable () throws -> Void) async throws {
        try await withCheckedThrowingContinuation { cont in
            workerQueue.async {
                guard self.isGenerationCurrent(generation), !self.isShutDown else {
                    cont.resume()
                    return
                }
                do {
                    try block()
                    cont.resume()
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    private func onWorkerValueThrowing<T: Sendable>(_ block: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { cont in
            workerQueue.async {
                do {
                    cont.resume(returning: try block())
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    private func onWorkerValueThrowingForGeneration<T: Sendable>(_ generation: UInt64, _ block: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { cont in
            workerQueue.async {
                guard self.isGenerationCurrent(generation), !self.isShutDown else {
                    cont.resume(throwing: PlaybackError.commandFailed("Superseded by newer media load"))
                    return
                }
                do {
                    cont.resume(returning: try block())
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    private func setPropertyStringRC(_ name: String, _ value: String) -> Int32 {
        guard let handle = mpv else { return Int32(MPV_ERROR_UNINITIALIZED.rawValue) }
        return mpv_set_property_string(handle, name, value)
    }

    private func onWorkerVoid(_ block: @escaping @Sendable () -> Void) async {
        await withCheckedContinuation { cont in
            workerQueue.async {
                block()
                cont.resume()
            }
        }
    }

    private func onWorkerValue<T: Sendable>(_ block: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { cont in
            workerQueue.async {
                cont.resume(returning: block())
            }
        }
    }
}
