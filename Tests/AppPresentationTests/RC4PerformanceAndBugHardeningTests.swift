import AppKit
import Combine
import Domain
import Foundation
import MediaServices
import Persistence
import Playback
import PlayerUI
import XCTest

private final class MockCoalescingSession: PlaybackSession, @unchecked Sendable {
    let stateStream: AsyncStream<PlaybackState>
    let eventStream: AsyncStream<PlaybackEvent>
    let capabilitiesStream: AsyncStream<PlaybackCapabilities>

    private let stateCont: AsyncStream<PlaybackState>.Continuation
    private let eventCont: AsyncStream<PlaybackEvent>.Continuation
    private let capsCont: AsyncStream<PlaybackCapabilities>.Continuation

    private let lock = NSLock()
    private var current = PlaybackState()
    var transformCallCount = 0
    var lastTransform: VideoTransformState?
    var adjustmentCallCount = 0
    var lastAdjustments: VideoAdjustmentState?
    var audioProcessingCallCount = 0
    var lastAudioProcessing: AudioProcessingState?
    var subtitleStyleCallCount = 0
    var lastSubtitleStyle: SubtitleStyle?
    var volumeCallCount = 0
    var lastVolume: Double?
    var seekCalls: [(seconds: Double, mode: SeekMode)] = []
    var simulatedDelayMs: UInt64 = 8

    init() {
        var sC: AsyncStream<PlaybackState>.Continuation!
        stateStream = AsyncStream(bufferingPolicy: .bufferingNewest(1)) { sC = $0 }
        stateCont = sC

        var eC: AsyncStream<PlaybackEvent>.Continuation!
        eventStream = AsyncStream(bufferingPolicy: .unbounded) { eC = $0 }
        eventCont = eC

        var cC: AsyncStream<PlaybackCapabilities>.Continuation!
        capabilitiesStream = AsyncStream(bufferingPolicy: .bufferingNewest(1)) { cC = $0 }
        capsCont = cC
    }

    func emitState(_ next: PlaybackState) {
        lock.withLock { current = next }
        stateCont.yield(next)
    }

    @MainActor func makeRenderHost() -> any VideoRenderHost {
        LibmpvOpenGLLayerView(frame: NSRect(x: 0, y: 0, width: 640, height: 360))
    }

    func load(media: MediaDescriptor) async throws {
        lock.withLock {
            current.media = media
            current.status = .playing
            current.duration = 120
        }
        stateCont.yield(lock.withLock { current })
    }

    func unload() async {}
    func shutdown() async {
        stateCont.finish()
        eventCont.finish()
        capsCont.finish()
    }
    func play() async throws {
        lock.withLock { current.status = .playing }
        stateCont.yield(lock.withLock { current })
    }
    func pause() async throws {
        lock.withLock { current.status = .paused }
        stateCont.yield(lock.withLock { current })
    }
    func stop() async throws {
        lock.withLock { current.status = .idle }
        stateCont.yield(lock.withLock { current })
    }
    func togglePlayPause() async throws {
        let next = lock.withLock { () -> PlaybackState in
            current.status = (current.status == .playing) ? .paused : .playing
            return current
        }
        stateCont.yield(next)
    }
    func seek(to seconds: TimeInterval, mode: SeekMode) async throws {
        lock.withLock {
            seekCalls.append((seconds, mode))
            current.currentTime = seconds
        }
        if simulatedDelayMs > 0 { try? await Task.sleep(for: .milliseconds(simulatedDelayMs)) }
    }
    func stepFrameForward() async throws {}
    func stepFrameBackward() async throws {}
    func setPlaybackRate(_ rate: Double) async throws {
        lock.withLock { current.playbackRate = rate }
    }
    func setPitchPreservation(_ enabled: Bool) async throws {
        lock.withLock { current.isPitchPreserved = enabled }
    }
    func setVolume(_ normalized: Double) async throws {
        if simulatedDelayMs > 0 { try? await Task.sleep(for: .milliseconds(simulatedDelayMs)) }
        lock.withLock {
            volumeCallCount += 1
            lastVolume = normalized
            current.volume = normalized
        }
    }
    func setMuted(_ muted: Bool) async throws {
        lock.withLock { current.isMuted = muted }
    }
    func selectAudioTrack(_ id: TrackID?) async throws {}
    func selectSubtitleTrack(_ id: TrackID?, slot: SubtitleSlot) async throws {}
    func setAudioDelay(_ seconds: TimeInterval) async throws {}
    func setSubtitleDelay(_ seconds: TimeInterval) async throws {}
    func applySubtitleStyle(_ style: SubtitleStyle) async throws {
        if simulatedDelayMs > 0 { try? await Task.sleep(for: .milliseconds(simulatedDelayMs)) }
        lock.withLock {
            subtitleStyleCallCount += 1
            lastSubtitleStyle = style
        }
    }
    func setSecondarySubtitlePosition(_ percent: Int) async throws {}
    func applyVideoTransform(_ transform: VideoTransformState, canvasAspectRatio: Double?) async throws {
        if simulatedDelayMs > 0 { try? await Task.sleep(for: .milliseconds(simulatedDelayMs)) }
        lock.withLock {
            transformCallCount += 1
            lastTransform = transform
        }
    }
    func applyVideoAdjustments(_ adjustments: VideoAdjustmentState) async throws {
        if simulatedDelayMs > 0 { try? await Task.sleep(for: .milliseconds(simulatedDelayMs)) }
        lock.withLock {
            adjustmentCallCount += 1
            lastAdjustments = adjustments
        }
    }
    func applyAudioProcessing(_ processing: AudioProcessingState) async throws {
        if simulatedDelayMs > 0 { try? await Task.sleep(for: .milliseconds(simulatedDelayMs)) }
        lock.withLock {
            audioProcessingCallCount += 1
            lastAudioProcessing = processing
        }
    }
    func availableAudioOutputDevices() async -> [AudioOutputDevice] { [] }
    func activeAudioOutputDeviceID() async -> String { "auto" }
    func setAudioOutputDevice(_ deviceID: String) async throws {}
    func restoreDefaultTrackSelection() async throws {}
    func waitUntilMediaReady(timeout: TimeInterval) async -> Bool { true }
    func currentSubtitleText() async -> String? { nil }
    func setSubtitlesVisible(_ visible: Bool) async throws {}
    func setABLoop(a: TimeInterval?, b: TimeInterval?) async throws {}
    func loadExternalSubtitle(url: URL, selectImmediately: Bool) async throws -> TrackID { TrackID(1) }
    func removeExternalSubtitle(_ id: TrackID) async throws {}
    func captureRawPNG(includeSubtitles: Bool, destination: URL) async throws {}
    func currentState() async -> PlaybackState { lock.withLock { current } }
    func currentDiagnostics() async -> PlaybackDiagnostic { PlaybackDiagnostic() }
}

private final class MockCoalescingEngine: PlaybackEngine, @unchecked Sendable {
    let engineIdentifier = "mock-coalescing"
    let session = MockCoalescingSession()
    func makeSession() async throws -> any PlaybackSession { session }
}

@MainActor
final class RC4PerformanceAndBugHardeningTests: XCTestCase {
    private var projectRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private var corpusDir: URL {
        projectRoot.appendingPathComponent("Spike/TestCorpus", isDirectory: true)
    }

    func testPlaybackClockIsolationDoesNotInvalidatePlayerViewModel() async throws {
        let engine = MockCoalescingEngine()
        let db = try AppDatabase.makeInMemory()
        let viewModel = PlayerViewModel(engine: engine, database: db)
        _ = await viewModel.ensureSessionStarted()

        let base = PlaybackState(
            status: .playing,
            currentTime: 0,
            duration: 120,
            bufferedTime: 0,
            media: MediaDescriptor(url: URL(fileURLWithPath: "/tmp/mock.mp4"), title: "Mock", duration: 120)
        )
        engine.session.emitState(base)
        try? await Task.sleep(for: .milliseconds(50))

        var vmNotifications = 0
        var clockNotifications = 0
        var cancellables: Set<AnyCancellable> = []

        viewModel.objectWillChange.sink { _ in
            vmNotifications += 1
        }.store(in: &cancellables)

        viewModel.playbackClock.objectWillChange.sink { _ in
            clockNotifications += 1
        }.store(in: &cancellables)

        for i in 1...40 {
            var tick = base
            tick.currentTime = Double(i) * 0.25
            tick.bufferedTime = Double(i) * 0.25 + 5.0
            engine.session.emitState(tick)
            try? await Task.sleep(for: .milliseconds(5))
        }
        try? await Task.sleep(for: .milliseconds(40))

        XCTAssertEqual(vmNotifications, 0, "Pure time-pos/bufferedTime ticks must NOT trigger PlayerViewModel.objectWillChange")
        XCTAssertGreaterThanOrEqual(clockNotifications, 20, "PlaybackClockModel should publish time updates to timeline observers")
        XCTAssertEqual(viewModel.state.currentTime, 10.0, accuracy: 0.001)
        XCTAssertEqual(viewModel.playbackClock.currentTime, 10.0, accuracy: 0.001)

        await viewModel.shutdown()
    }

    func testZoomPanAndSliderCoalescingSettlesToExactFinalStateWithoutBacklog() async throws {
        let engine = MockCoalescingEngine()
        let db = try AppDatabase.makeInMemory()
        let viewModel = PlayerViewModel(engine: engine, database: db)
        _ = await viewModel.ensureSessionStarted()

        for i in 1...100 {
            let scale = 1.0 + Double(i) * 0.02
            viewModel.setZoomScale(scale)
            viewModel.setPan(PanState(x: Double(i) * 0.002, y: -Double(i) * 0.001))
            viewModel.updateVideoAdjustments { $0.brightness = Double(i % 20) }
            viewModel.setEqualizerBand(index: 0, gainDB: Double(i % 12))
            viewModel.updateSubtitleStyle { $0.fontSize = 30.0 + Double(i % 25) }
        }
        for i in 1...50 {
            Task { await viewModel.setVolume(Double(i) / 50.0) }
        }

        try? await Task.sleep(for: .milliseconds(350))

        XCTAssertLessThan(engine.session.transformCallCount, 40, "Zoom/pan updates must coalesce instead of queueing 200 worker calls")
        XCTAssertEqual(engine.session.lastTransform?.zoom.scale ?? 0, viewModel.videoStudioState.transform.zoom.scale, accuracy: 0.0001)
        XCTAssertEqual(engine.session.lastTransform?.pan.x ?? 0, viewModel.videoStudioState.transform.pan.x, accuracy: 0.0001)
        XCTAssertEqual(engine.session.lastAdjustments?.brightness ?? -99, viewModel.videoStudioState.adjustments.brightness, accuracy: 0.0001)
        XCTAssertEqual(engine.session.lastAudioProcessing?.equalizer.bandGainsDB[0] ?? -99, viewModel.audioProcessingState.equalizer.bandGainsDB[0], accuracy: 0.0001)
        XCTAssertEqual(engine.session.lastSubtitleStyle?.fontSize ?? -99, viewModel.subtitleStyle.fontSize, accuracy: 0.0001)
        XCTAssertEqual(engine.session.lastVolume ?? -1, 1.0, accuracy: 0.01)

        await viewModel.shutdown()
    }

    func testScopedPlaybackActivityAssertionLifecycleAndStress() async throws {
        let db = try AppDatabase.makeInMemory()
        let viewModel = PlayerViewModel(engine: LibmpvPlaybackEngine(), database: db)
        _ = await viewModel.ensureSessionStarted()

        let mp4 = corpusDir.appendingPathComponent("sample_h264_aac.mp4")
        let mp4B = corpusDir.appendingPathComponent("sample_4k_60fps.mp4")
        await viewModel.openFile(url: mp4)
        try? await Task.sleep(for: .milliseconds(300))

        // Rapid 100 play/pause stress
        for _ in 0..<50 {
            await viewModel.togglePlayPause()
        }
        await viewModel.pause()
        XCTAssertEqual(viewModel.state.status, .paused)

        // Rapid scrub preview + exact final seek
        for i in 0..<25 {
            viewModel.scrubPreviewSeek(to: Double(i) * 0.2)
        }
        await viewModel.seek(to: 2.5, mode: .exact)
        XCTAssertEqual(viewModel.state.currentTime, 2.5, accuracy: 0.5)

        // Rapid Study Mode toggling + media switching
        for _ in 0..<6 {
            viewModel.toggleStudyMode()
        }
        await viewModel.openFile(url: mp4B)
        try? await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(viewModel.state.media?.url.lastPathComponent, "sample_4k_60fps.mp4")

        await viewModel.shutdown()
    }

    func testLibmpvPlaybackActivityAssertionLifecycle() async throws {
        let session = try await LibmpvPlaybackSession()
        XCTAssertFalse(session.isPlaybackActivityAssertionActive)

        let mp4 = corpusDir.appendingPathComponent("sample_h264_aac.mp4")
        try await session.load(media: MediaDescriptor(url: mp4, title: "Sample", duration: 6))
        _ = await session.waitUntilMediaReady(timeout: 3)
        try await session.play()
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(session.isPlaybackActivityAssertionActive)

        try await session.pause()
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertFalse(session.isPlaybackActivityAssertionActive)

        try await session.play()
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(session.isPlaybackActivityAssertionActive)

        try await session.stop()
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertFalse(session.isPlaybackActivityAssertionActive)

        await session.shutdown()
        XCTAssertFalse(session.isPlaybackActivityAssertionActive)
    }
}
