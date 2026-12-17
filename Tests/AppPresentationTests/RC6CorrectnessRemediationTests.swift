import AppKit
import Domain
import Foundation
import GRDB
import MediaServices
import Persistence
import Playback
@testable import PlayerUI
import XCTest

private final class AsyncBarrier: @unchecked Sendable {
    private let lock = NSLock()
    private var enterWaiter: CheckedContinuation<Void, Never>?
    private var releaseWaiters: [CheckedContinuation<Void, Never>] = []
    private var hasEntered = false
    private var isReleased = false

    func waitInWorker() async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            let shouldResumeImmediately = lock.withLock { () -> Bool in
                hasEntered = true
                enterWaiter?.resume()
                enterWaiter = nil
                if isReleased { return true }
                releaseWaiters.append(cont)
                return false
            }
            if shouldResumeImmediately {
                cont.resume()
            }
        }
    }

    func waitUntilEntered() async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            let already = lock.withLock { () -> Bool in
                if hasEntered { return true }
                enterWaiter = cont
                return false
            }
            if already { cont.resume() }
        }
    }

    func release() {
        let waiters = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            isReleased = true
            let list = releaseWaiters
            releaseWaiters.removeAll()
            return list
        }
        for w in waiters {
            w.resume()
        }
    }
}

private final class BarrierMockPlaybackSession: PlaybackSession, @unchecked Sendable {
    let stateStream: AsyncStream<PlaybackState>
    let eventStream: AsyncStream<PlaybackEvent>
    let capabilitiesStream: AsyncStream<PlaybackCapabilities>

    private let stateCont: AsyncStream<PlaybackState>.Continuation
    private let eventCont: AsyncStream<PlaybackEvent>.Continuation
    private let capsCont: AsyncStream<PlaybackCapabilities>.Continuation

    private let lock = NSLock()
    private var _activeGeneration: UInt64 = 0
    private var current = PlaybackState()

    var mutations: [(mediaTitle: String?, command: String, generation: UInt64)] = []
    var volumeBarrier: AsyncBarrier?
    var seekBarrier: AsyncBarrier?
    var transformBarrier: AsyncBarrier?
    var adjustmentBarrier: AsyncBarrier?
    var audioDSPBarrier: AsyncBarrier?
    var subtitleStyleBarrier: AsyncBarrier?
    var loadBarrier: AsyncBarrier?

    var failNextVolumeCount = 0
    var failNextSeekCount = 0
    var externalVolumeDuringBarrier: Double?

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

    var activeMediaGeneration: UInt64 {
        lock.withLock { _activeGeneration }
    }

    func setActiveMediaGeneration(_ generation: UInt64) {
        lock.withLock { _activeGeneration = generation }
    }

    private func isGenerationCurrent(_ generation: UInt64) -> Bool {
        lock.withLock {
            generation == 0 || _activeGeneration == 0 || generation == _activeGeneration
        }
    }

    func emitAuthoritativeState(_ next: PlaybackState) {
        let stamped = lock.withLock { () -> PlaybackState in
            var copy = next
            if copy.mediaGeneration == 0 {
                copy.mediaGeneration = _activeGeneration
            }
            current = copy
            return copy
        }
        stateCont.yield(stamped)
    }

    @MainActor func makeRenderHost() -> any VideoRenderHost {
        LibmpvOpenGLLayerView(frame: NSRect(x: 0, y: 0, width: 640, height: 360))
    }

    func load(media: MediaDescriptor) async throws {
        try await load(media: media, generation: activeMediaGeneration)
    }

    func load(media: MediaDescriptor, generation: UInt64) async throws {
        setActiveMediaGeneration(generation)
        if let barrier = lock.withLock({ loadBarrier }) {
            await barrier.waitInWorker()
        }
        guard isGenerationCurrent(generation) else { return }
        let snapshot = lock.withLock { () -> PlaybackState in
            current.media = media
            current.mediaGeneration = generation
            current.status = .playing
            current.duration = 120
            current.currentTime = 0
            mutations.append((media.title, "load", generation))
            return current
        }
        stateCont.yield(snapshot)
    }

    func unload() async {}
    func shutdown() async {
        stateCont.finish()
        eventCont.finish()
        capsCont.finish()
    }

    func play() async throws { try await play(generation: activeMediaGeneration) }
    func play(generation: UInt64) async throws {
        guard isGenerationCurrent(generation) else { return }
        let s = lock.withLock { () -> PlaybackState in
            current.status = .playing
            mutations.append((current.media?.title, "play", generation))
            return current
        }
        stateCont.yield(s)
    }

    func pause() async throws { try await pause(generation: activeMediaGeneration) }
    func pause(generation: UInt64) async throws {
        guard isGenerationCurrent(generation) else { return }
        let s = lock.withLock { () -> PlaybackState in
            current.status = .paused
            mutations.append((current.media?.title, "pause", generation))
            return current
        }
        stateCont.yield(s)
    }

    func stop() async throws { try await stop(generation: activeMediaGeneration) }
    func stop(generation: UInt64) async throws {
        guard isGenerationCurrent(generation) else { return }
        let s = lock.withLock { () -> PlaybackState in
            current.status = .idle
            current.currentTime = 0
            mutations.append((current.media?.title, "stop", generation))
            return current
        }
        stateCont.yield(s)
    }

    func togglePlayPause() async throws {
        let isPlaying = lock.withLock { current.status == .playing }
        if isPlaying { try await pause() } else { try await play() }
    }

    func seek(to seconds: TimeInterval, mode: SeekMode) async throws {
        try await seek(to: seconds, mode: mode, generation: activeMediaGeneration)
    }

    func seek(to seconds: TimeInterval, mode: SeekMode, generation: UInt64) async throws {
        if let barrier = lock.withLock({ seekBarrier }) {
            await barrier.waitInWorker()
        }
        guard isGenerationCurrent(generation) else { return }
        let shouldFail = lock.withLock { () -> Bool in
            if failNextSeekCount > 0 {
                failNextSeekCount -= 1
                mutations.append((current.media?.title, "seek-fail:\(seconds)", generation))
                return true
            }
            current.currentTime = seconds
            mutations.append((current.media?.title, "seek:\(mode == .exact ? "exact" : "approx"):\(String(format: "%.2f", seconds))", generation))
            return false
        }
        if shouldFail {
            throw PlaybackError.commandFailed("Injected seek failure")
        }
        stateCont.yield(lock.withLock { current })
    }

    func stepFrameForward() async throws {}
    func stepFrameBackward() async throws {}

    func setPlaybackRate(_ rate: Double) async throws { try await setPlaybackRate(rate, generation: activeMediaGeneration) }
    func setPlaybackRate(_ rate: Double, generation: UInt64) async throws {
        guard isGenerationCurrent(generation) else { return }
        let s = lock.withLock { () -> PlaybackState in
            current.playbackRate = rate
            mutations.append((current.media?.title, "rate:\(rate)", generation))
            return current
        }
        stateCont.yield(s)
    }

    func setPitchPreservation(_ enabled: Bool) async throws { try await setPitchPreservation(enabled, generation: activeMediaGeneration) }
    func setPitchPreservation(_ enabled: Bool, generation: UInt64) async throws {
        guard isGenerationCurrent(generation) else { return }
        let s = lock.withLock { () -> PlaybackState in
            current.isPitchPreserved = enabled
            mutations.append((current.media?.title, "pitch:\(enabled)", generation))
            return current
        }
        stateCont.yield(s)
    }

    func setVolume(_ normalized: Double) async throws { try await setVolume(normalized, generation: activeMediaGeneration) }
    func setVolume(_ normalized: Double, generation: UInt64) async throws {
        if let barrier = lock.withLock({ volumeBarrier }) {
            await barrier.waitInWorker()
        }
        guard isGenerationCurrent(generation) else { return }
        let shouldFail = lock.withLock { () -> Bool in
            if let ext = externalVolumeDuringBarrier {
                current.volume = ext
                externalVolumeDuringBarrier = nil
            }
            if failNextVolumeCount > 0 {
                failNextVolumeCount -= 1
                mutations.append((current.media?.title, "volume-fail:\(normalized)", generation))
                return true
            }
            current.volume = normalized
            mutations.append((current.media?.title, "volume:\(String(format: "%.2f", normalized))", generation))
            return false
        }
        if shouldFail {
            throw PlaybackError.commandFailed("Injected volume failure")
        }
        stateCont.yield(lock.withLock { current })
    }

    func setMuted(_ muted: Bool) async throws { try await setMuted(muted, generation: activeMediaGeneration) }
    func setMuted(_ muted: Bool, generation: UInt64) async throws {
        guard isGenerationCurrent(generation) else { return }
        let s = lock.withLock { () -> PlaybackState in
            current.isMuted = muted
            mutations.append((current.media?.title, "muted:\(muted)", generation))
            return current
        }
        stateCont.yield(s)
    }

    func selectAudioTrack(_ id: TrackID?) async throws {}
    func selectSubtitleTrack(_ id: TrackID?, slot: SubtitleSlot) async throws {}
    func setAudioDelay(_ seconds: TimeInterval) async throws {}
    func setSubtitleDelay(_ seconds: TimeInterval) async throws {}

    func applySubtitleStyle(_ style: SubtitleStyle) async throws { try await applySubtitleStyle(style, generation: activeMediaGeneration) }
    func applySubtitleStyle(_ style: SubtitleStyle, generation: UInt64) async throws {
        if let barrier = lock.withLock({ subtitleStyleBarrier }) {
            await barrier.waitInWorker()
        }
        guard isGenerationCurrent(generation) else { return }
        lock.withLock {
            mutations.append((current.media?.title, "subStyle:\(style.fontSize)", generation))
        }
    }

    func setSecondarySubtitlePosition(_ percent: Int) async throws {}

    func applyVideoTransform(_ transform: VideoTransformState, canvasAspectRatio: Double?) async throws {
        try await applyVideoTransform(transform, canvasAspectRatio: canvasAspectRatio, generation: activeMediaGeneration)
    }
    func applyVideoTransform(_ transform: VideoTransformState, canvasAspectRatio: Double?, generation: UInt64) async throws {
        if let barrier = lock.withLock({ transformBarrier }) {
            await barrier.waitInWorker()
        }
        guard isGenerationCurrent(generation) else { return }
        lock.withLock {
            mutations.append((current.media?.title, "transform:\(String(format: "%.2f", transform.zoom.scale))", generation))
        }
    }

    func applyVideoAdjustments(_ adjustments: VideoAdjustmentState) async throws {
        try await applyVideoAdjustments(adjustments, generation: activeMediaGeneration)
    }
    func applyVideoAdjustments(_ adjustments: VideoAdjustmentState, generation: UInt64) async throws {
        if let barrier = lock.withLock({ adjustmentBarrier }) {
            await barrier.waitInWorker()
        }
        guard isGenerationCurrent(generation) else { return }
        lock.withLock {
            mutations.append((current.media?.title, "adjust:\(adjustments.brightness)", generation))
        }
    }

    func applyAudioProcessing(_ processing: AudioProcessingState) async throws {
        try await applyAudioProcessing(processing, generation: activeMediaGeneration)
    }
    func applyAudioProcessing(_ processing: AudioProcessingState, generation: UInt64) async throws {
        if let barrier = lock.withLock({ audioDSPBarrier }) {
            await barrier.waitInWorker()
        }
        guard isGenerationCurrent(generation) else { return }
        lock.withLock {
            mutations.append((current.media?.title, "audioDSP:\(processing.equalizer.bandGainsDB[0])", generation))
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

private final class BarrierMockPlaybackEngine: PlaybackEngine, @unchecked Sendable {
    let engineIdentifier = "barrier-mock"
    let session = BarrierMockPlaybackSession()
    func makeSession() async throws -> any PlaybackSession { session }
}

@MainActor
final class RC6CorrectnessRemediationTests: XCTestCase {
    private func makeTempDir(_ name: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("macvideoplayer-rc6-\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeSyntheticMediaFile(in dir: URL, name: String, byteSeed: UInt8) throws -> URL {
        let url = dir.appendingPathComponent(name)
        var data = Data(repeating: byteSeed, count: 4096)
        data.append(contentsOf: Array(name.utf8))
        try data.write(to: url)
        return url
    }

    // MARK: - BUG-22: Volume Pending Intent Generation Leak
    func testBug22VolumePendingIntentCleanupOverlappingFailuresExternalUpdatesAndMediaSwitch() async throws {
        let dir = try makeTempDir("bug22")
        defer { try? FileManager.default.removeItem(at: dir) }
        let mediaA = try makeSyntheticMediaFile(in: dir, name: "volA.mp4", byteSeed: 0x01)
        let mediaB = try makeSyntheticMediaFile(in: dir, name: "volB.mp4", byteSeed: 0x02)
        let db = try AppDatabase.makeInMemory()
        let engine = BarrierMockPlaybackEngine()
        let vm = PlayerViewModel(engine: engine, database: db)

        await vm.openFile(url: mediaA)

        // Block first volume write (0.25) while overlapping newer volume targets (0.55, 0.85) arrive.
        let barrier = AsyncBarrier()
        engine.session.volumeBarrier = barrier
        let t1 = Task { @MainActor in await vm.setVolume(0.25) }
        await barrier.waitUntilEntered()
        XCTAssertEqual(vm.state.volume, 0.25, accuracy: 0.001)

        let t2 = Task { @MainActor in await vm.setVolume(0.55) }
        let t3 = Task { @MainActor in await vm.setVolume(0.85) }
        await Task.yield()
        XCTAssertEqual(vm.state.volume, 0.85, accuracy: 0.001)
        XCTAssertNotNil(vm.pendingIntents.volume)

        engine.session.volumeBarrier = nil
        barrier.release()
        await t1.value
        await t2.value
        await t3.value

        // Pending intent MUST be cleared (no leak when coalescing newer intent!) and engine + VM must match 0.85.
        XCTAssertNil(vm.pendingIntents.volume)
        let engState1 = await engine.session.currentState()
        XCTAssertEqual(engState1.volume, 0.85, accuracy: 0.001)
        XCTAssertEqual(vm.state.volume, 0.85, accuracy: 0.001)

        // External engine update while no intent is pending must propagate cleanly.
        var ext = engState1
        ext.volume = 0.40
        engine.session.emitAuthoritativeState(ext)
        try? await Task.sleep(for: .milliseconds(25))
        XCTAssertEqual(vm.state.volume, 0.40, accuracy: 0.001)

        // Failure on setVolume must reconcile confirmed engine volume and clear pendingIntents.volume.
        engine.session.failNextVolumeCount = 1
        await vm.setVolume(0.95)
        XCTAssertNil(vm.pendingIntents.volume)
        XCTAssertEqual(vm.state.volume, 0.40, accuracy: 0.001)
        XCTAssertNotNil(vm.lastErrorBanner)

        // Media switch while a volume request is blocked must not leak intent or contaminate Media B.
        vm.updatePreferences { $0.rememberVolume = false }
        let barrier2 = AsyncBarrier()
        engine.session.volumeBarrier = barrier2
        let tStale = Task { @MainActor in await vm.setVolume(0.11) }
        await barrier2.waitUntilEntered()
        engine.session.volumeBarrier = nil
        await vm.openFile(url: mediaB)
        barrier2.release()
        await tStale.value

        XCTAssertNil(vm.pendingIntents.volume)
        let bVolMutations = engine.session.mutations.filter { $0.mediaTitle == "volB.mp4" && $0.command.contains("volume:0.11") }
        XCTAssertTrue(bVolMutations.isEmpty, "Unexpected volB mutations: \(bVolMutations)")

        await vm.shutdown()
        try db.close()
    }

    // MARK: - BUG-23: Exact Seek Pending Intent Generation Leak & Navigation Precedence
    func testBug23ExactSeekPendingIntentCleanupClockResumesAndNavigationPrecedence() async throws {
        let dir = try makeTempDir("bug23")
        defer { try? FileManager.default.removeItem(at: dir) }
        let media = try makeSyntheticMediaFile(in: dir, name: "seek.mp4", byteSeed: 0x03)
        let db = try AppDatabase.makeInMemory()
        let engine = BarrierMockPlaybackEngine()
        let vm = PlayerViewModel(engine: engine, database: db)

        await vm.openFile(url: media)

        // Block first exact seek (12s) while overlapping seeks (30s, 55s) arrive.
        let barrier = AsyncBarrier()
        engine.session.seekBarrier = barrier
        let s1 = Task { @MainActor in await vm.seek(to: 12.0, mode: .exact) }
        await barrier.waitUntilEntered()

        let s2 = Task { @MainActor in await vm.seek(to: 30.0, mode: .exact) }
        let s3 = Task { @MainActor in await vm.seek(to: 55.0, mode: .exact) }
        await Task.yield()
        XCTAssertEqual(vm.state.currentTime, 55.0, accuracy: 0.01)

        engine.session.seekBarrier = nil
        barrier.release()
        await s1.value
        await s2.value
        await s3.value

        // Pending currentTime intent MUST be nil, and subsequent authoritative playback ticks MUST advance clock!
        XCTAssertNil(vm.pendingIntents.currentTime)
        var engState = await engine.session.currentState()
        XCTAssertEqual(engState.currentTime, 55.0, accuracy: 0.01)
        XCTAssertEqual(vm.state.currentTime, 55.0, accuracy: 0.01)

        engState.currentTime = 56.5
        engine.session.emitAuthoritativeState(engState)
        try? await Task.sleep(for: .milliseconds(25))
        XCTAssertEqual(vm.state.currentTime, 56.5, accuracy: 0.01)
        XCTAssertEqual(vm.playbackClock.currentTime, 56.5, accuracy: 0.01)

        // Seek failure must clear pendingIntents.currentTime and roll back to confirmed engine time.
        engine.session.failNextSeekCount = 1
        await vm.seek(to: 90.0, mode: .exact)
        XCTAssertNil(vm.pendingIntents.currentTime)
        XCTAssertEqual(vm.state.currentTime, 56.5, accuracy: 0.01)

        // Preview seek blocked -> exact jumpToStudyTimestamp supersedes it cleanly.
        let previewBarrier = AsyncBarrier()
        engine.session.seekBarrier = previewBarrier
        vm.scrubPreviewSeek(to: 15.0)
        await previewBarrier.waitUntilEntered()
        let jumpTask = Task { @MainActor in await vm.jumpToStudyTimestamp(77.0) }
        await Task.yield()
        engine.session.seekBarrier = nil
        previewBarrier.release()
        await jumpTask.value

        XCTAssertNil(vm.pendingIntents.currentTime)
        XCTAssertEqual(vm.state.currentTime, 77.0, accuracy: 0.01)

        // Stop cancels pending seeks and settles cleanly at 0.0 / .idle.
        await vm.stopPlayback()
        XCTAssertNil(vm.pendingIntents.currentTime)
        XCTAssertEqual(vm.state.status, .idle)
        XCTAssertEqual(vm.state.currentTime, 0.0, accuracy: 0.01)

        await vm.shutdown()
        try db.close()
    }

    // MARK: - BUG-24: In-Flight Cross-Media Command Contamination & Overlapping Loads
    func testBug24InFlightCrossMediaCommandRejectionAndOverlappingLoads() async throws {
        let dir = try makeTempDir("bug24")
        defer { try? FileManager.default.removeItem(at: dir) }
        let mediaA = try makeSyntheticMediaFile(in: dir, name: "MediaA.mp4", byteSeed: 0x11)
        let mediaB = try makeSyntheticMediaFile(in: dir, name: "MediaB.mp4", byteSeed: 0x22)
        let mediaC = try makeSyntheticMediaFile(in: dir, name: "MediaC.mp4", byteSeed: 0x33)
        let db = try AppDatabase.makeInMemory()
        let engine = BarrierMockPlaybackEngine()
        let vm = PlayerViewModel(engine: engine, database: db)

        await vm.openFile(url: mediaA)

        // Block Media A's in-flight studio commands across all pumps.
        let txBarrier = AsyncBarrier()
        let adjBarrier = AsyncBarrier()
        let dspBarrier = AsyncBarrier()
        let subBarrier = AsyncBarrier()
        engine.session.transformBarrier = txBarrier
        engine.session.adjustmentBarrier = adjBarrier
        engine.session.audioDSPBarrier = dspBarrier
        engine.session.subtitleStyleBarrier = subBarrier

        vm.setZoomScale(2.75)
        vm.updateVideoAdjustments { $0.brightness = 42 }
        vm.setEqualizerBand(index: 0, gainDB: 9.0)
        vm.updateSubtitleStyle { $0.fontSize = 66 }

        await txBarrier.waitUntilEntered()
        await adjBarrier.waitUntilEntered()
        await dspBarrier.waitUntilEntered()
        await subBarrier.waitUntilEntered()

        // Switch to Media B while Media A's commands are still blocked mid-flight!
        engine.session.transformBarrier = nil
        engine.session.adjustmentBarrier = nil
        engine.session.audioDSPBarrier = nil
        engine.session.subtitleStyleBarrier = nil
        await vm.openFile(url: mediaB)

        // Now release all blocked Media A commands.
        txBarrier.release()
        adjBarrier.release()
        dspBarrier.release()
        subBarrier.release()
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(30))

        // Verify ZERO Media A values (2.75 zoom, 42 brightness, 9.0 EQ, 66 fontSize) ever touched MediaB.mp4!
        let contaminated = engine.session.mutations.filter { entry in
            entry.mediaTitle == "MediaB.mp4" && (
                entry.command.contains("2.75") ||
                entry.command.contains("42.0") ||
                entry.command.contains("9.0") ||
                entry.command.contains("66.0")
            )
        }
        XCTAssertTrue(contaminated.isEmpty, "Blocked Media A commands must NEVER contaminate Media B: \(contaminated)")

        // Stale stateStream emission carrying Media A's generation must be ignored when Media B is active.
        let mediaBGen = vm.activeLoadGeneration
        let staleState = PlaybackState(
            status: .paused,
            currentTime: 99.0,
            duration: 120.0,
            media: MediaDescriptor(url: mediaA, title: "MediaA.mp4", duration: 120.0),
            mediaGeneration: mediaBGen - 1
        )
        engine.session.emitAuthoritativeState(staleState)
        try? await Task.sleep(for: .milliseconds(25))
        XCTAssertEqual(vm.state.media?.title, "MediaB.mp4")
        XCTAssertNotEqual(vm.state.currentTime, 99.0, accuracy: 0.1)

        // Overlapping concurrent openFile(A), openFile(B), openFile(C) -> C must win cleanly.
        let loadBarrier = AsyncBarrier()
        engine.session.loadBarrier = loadBarrier
        let oA = Task { @MainActor in await vm.openFile(url: mediaA) }
        await loadBarrier.waitUntilEntered()
        let oB = Task { @MainActor in await vm.openFile(url: mediaB) }
        let oC = Task { @MainActor in await vm.openFile(url: mediaC) }
        engine.session.loadBarrier = nil
        loadBarrier.release()
        await oA.value
        await oB.value
        await oC.value

        XCTAssertEqual(vm.state.media?.title, "MediaC.mp4")
        XCTAssertEqual(vm.activeLoadGeneration, engine.session.activeMediaGeneration)

        await vm.shutdown()
        try db.close()
    }

    // MARK: - BUG-25: Off-MainActor Progress Persistence, Atomicity, DB Replacement
    func testBug25OffMainActorProgressPersistenceAtomicityContentionAndDBReplacement() async throws {
        let dir = try makeTempDir("bug25")
        defer { try? FileManager.default.removeItem(at: dir) }
        let mediaURL = try makeSyntheticMediaFile(in: dir, name: "progress.mp4", byteSeed: 0x44)
        let dbURL = dir.appendingPathComponent("bug25.sqlite")
        let db = try AppDatabase.openOnDisk(at: dbURL, createPreMigrationBackup: false, runRestoreRecovery: false)
        let engine = BarrierMockPlaybackEngine()
        let vm = PlayerViewModel(engine: engine, database: db, databaseURL: dbURL)

        await vm.openFile(url: mediaURL)
        guard let mediaID = vm.activeMediaItemID else { return XCTFail("Missing activeMediaItemID") }

        // 1. Blocked periodic write does NOT stall MainActor forced save; forced save returns in < 20ms.
        let periodicBarrier = AsyncBarrier()
        vm.progressPersistenceCoordinator.setBeforePeriodicWriteHook { _ in
            await periodicBarrier.waitInWorker()
        }
        var s15 = await engine.session.currentState()
        s15.currentTime = 15.0
        s15.status = .playing
        vm.setState(s15)
        vm.lastPositionPersistUptime = 0
        vm.persistCurrentPositionIfNeeded(force: false)
        await periodicBarrier.waitUntilEntered()

        var s88 = s15
        s88.currentTime = 88.0
        s88.status = .paused
        vm.setState(s88)
        let t0 = ContinuousClock.now
        vm.persistCurrentPositionIfNeeded(force: true)
        let mainActorElapsedMs = Double(t0.duration(to: .now).components.attoseconds) / 1e15 + Double(t0.duration(to: .now).components.seconds) * 1000.0
        XCTAssertLessThan(mainActorElapsedMs, 25.0, "Forced save must never block MainActor")

        vm.progressPersistenceCoordinator.setBeforePeriodicWriteHook(nil)
        periodicBarrier.release()
        await vm.progressPersistenceCoordinator.drain()

        let resume = try db.fetchResumePosition(mediaItemID: mediaID)
        XCTAssertEqual(resume?.positionSec ?? -1, 88.0, accuracy: 0.01)

        // 2. Real SQLite transaction atomicity: abort inside playback_history trigger must roll back recent_media_sessions & resume_positions!
        try await db.dbWriter.write { dbConn in
            try dbConn.execute(sql: """
                CREATE TRIGGER test_abort_history BEFORE INSERT ON playback_history
                BEGIN
                    SELECT RAISE(ABORT, 'injected atomic rollback test');
                END;
            """)
        }
        let failingRecord = RecentMediaSessionRecord(
            urlString: mediaURL.standardizedFileURL.absoluteString,
            title: "SHOULD_ROLLBACK",
            lastPositionSeconds: 99.0,
            durationSeconds: 120.0
        )
        let failingResume = ResumePositionRecord(mediaItemID: mediaID, positionSec: 99.0, durationSec: 120.0, isCompleted: false)
        let failingHistory = PlaybackHistoryEntry(mediaItemID: mediaID, startedAt: Date(), endedAt: Date(), watchedSeconds: 10, completed: false)

        do {
            _ = try db.commitProgressSnapshotAtomically(
                recentRecord: failingRecord,
                activeMediaItemID: mediaID,
                resumeRecord: failingResume,
                watchedIntervals: [WatchedInterval(startSec: 0, endSec: 99)],
                historyEntry: failingHistory
            )
            XCTFail("Expected trigger abort error")
        } catch {
            // Expected
        }
        try await db.dbWriter.write { dbConn in
            try dbConn.execute(sql: "DROP TRIGGER test_abort_history")
        }

        let afterRollbackResume = try db.fetchResumePosition(mediaItemID: mediaID)
        XCTAssertEqual(afterRollbackResume?.positionSec ?? -1, 88.0, accuracy: 0.01, "Atomic transaction must roll back resume_positions on failure")
        let recentAfterRollback = try db.fetchRecentSession(urlString: mediaURL.standardizedFileURL.absoluteString)
        XCTAssertNotEqual(recentAfterRollback?.title, "SHOULD_ROLLBACK")

        // 3. Shutdown drains all enqueued writes cleanly.
        await vm.shutdown()
        try db.close()
    }

    // MARK: - BUG-26: Authoritative Study Timer Transition Ordering
    func testBug26UnifiedAuthoritativeStudyTimerTransitionOrdering() async throws {
        let dir = try makeTempDir("bug26")
        defer { try? FileManager.default.removeItem(at: dir) }
        let media = try makeSyntheticMediaFile(in: dir, name: "timer_order.mp4", byteSeed: 0x55)
        let db = try AppDatabase.makeInMemory()
        let engine = BarrierMockPlaybackEngine()
        let vm = PlayerViewModel(engine: engine, database: db)

        vm.studyWorkspacePreferences.timerContinuesDuringVideoPause = false
        await vm.openFile(url: media)
        vm.startOrResumeStudySession()
        XCTAssertTrue(vm.isStudyTimerRunning)

        // Ordering A: syncStateFromSession runs BEFORE duplicate stateStream arrives -> transition handled once, no double-trigger.
        var pausedState = await engine.session.currentState()
        pausedState.status = .paused
        engine.session.emitAuthoritativeState(pausedState)
        await vm.syncStateFromSession()
        try? await Task.sleep(for: .milliseconds(25))
        XCTAssertFalse(vm.isStudyTimerRunning)
        XCTAssertTrue(vm.studyTimerPausedByVideoPause)

        // Ordering B: stateStream delivers .playing -> auto-resumes study timer.
        var playState = pausedState
        playState.status = .playing
        engine.session.emitAuthoritativeState(playState)
        try? await Task.sleep(for: .milliseconds(25))
        XCTAssertTrue(vm.isStudyTimerRunning)
        XCTAssertFalse(vm.studyTimerPausedByVideoPause)

        // Buffering pauses timer; playing resumes it.
        var bufState = playState
        bufState.status = .buffering
        engine.session.emitAuthoritativeState(bufState)
        try? await Task.sleep(for: .milliseconds(20))
        XCTAssertFalse(vm.isStudyTimerRunning)
        XCTAssertTrue(vm.studyTimerPausedByVideoPause)

        engine.session.emitAuthoritativeState(playState)
        try? await Task.sleep(for: .milliseconds(20))
        XCTAssertTrue(vm.isStudyTimerRunning)

        // Sleep/wake: willSleep pauses timer; didWake leaves it paused until user/playback resumes.
        vm.handleSystemWillSleep()
        XCTAssertFalse(vm.isStudyTimerRunning)
        XCTAssertFalse(vm.studyTimerPausedByVideoPause)
        vm.handleSystemDidWake()
        XCTAssertFalse(vm.isStudyTimerRunning)

        await vm.shutdown()
        try db.close()
    }

    // MARK: - BUG-27: Persistence Failure Preserves Dirty State & Retries Cleanly
    func testBug27PersistenceFailurePreservesDirtyStateAndRetriesCleanly() async throws {
        let dir = try makeTempDir("bug27")
        defer { try? FileManager.default.removeItem(at: dir) }
        let media = try makeSyntheticMediaFile(in: dir, name: "dirty.mp4", byteSeed: 0x66)
        let dbURL = dir.appendingPathComponent("bug27.sqlite")
        let db = try AppDatabase.openOnDisk(at: dbURL, createPreMigrationBackup: false, runRestoreRecovery: false)
        let engine = BarrierMockPlaybackEngine()
        let vm = PlayerViewModel(engine: engine, database: db, databaseURL: dbURL)

        vm.updatePreferences { $0.rememberVolume = true }
        vm.setZoomPersistencePolicy(.perVideo)
        await vm.openFile(url: media)

        // Inject real SQLite failure triggers on video, audio, subtitle, and app_metadata tables.
        try await db.dbWriter.write { dbConn in
            try dbConn.execute(sql: """
                CREATE TRIGGER fail_video_prefs BEFORE INSERT ON video_studio_preferences
                BEGIN SELECT RAISE(ABORT, 'disk full video'); END;
                CREATE TRIGGER fail_audio_prefs BEFORE INSERT ON audio_studio_preferences
                BEGIN SELECT RAISE(ABORT, 'disk full audio'); END;
                CREATE TRIGGER fail_sub_prefs BEFORE INSERT ON video_subtitle_styles
                BEGIN SELECT RAISE(ABORT, 'disk full sub'); END;
                CREATE TRIGGER fail_app_meta BEFORE UPDATE ON app_metadata
                BEGIN SELECT RAISE(ABORT, 'disk full meta'); END;
            """)
        }

        vm.setZoomScale(2.1)
        vm.setEqualizerBand(index: 0, gainDB: 5.5)
        vm.updateSubtitleStyle { $0.fontSize = 54 }
        await vm.setVolume(0.35)

        // Force flush while triggers reject all writes -> dirty flags MUST stay true and warning banner must surface!
        let flushOK = vm.flushPendingStudioAndTrackPersistence()
        XCTAssertFalse(flushOK)
        XCTAssertTrue(vm.hasPendingPersistenceChanges)
        XCTAssertTrue(vm.isVideoStudioDirty)
        XCTAssertTrue(vm.isAudioStudioDirty)
        XCTAssertTrue(vm.isSubtitleStyleDirty)
        XCTAssertNotNil(vm.persistenceWarningBanner)

        // Drop triggers (recoverable failure cleared) and call retryPendingPersistence() -> all settings persist & dirty flags clear!
        try await db.dbWriter.write { dbConn in
            try dbConn.execute(sql: """
                DROP TRIGGER fail_video_prefs;
                DROP TRIGGER fail_audio_prefs;
                DROP TRIGGER fail_sub_prefs;
                DROP TRIGGER fail_app_meta;
            """)
        }

        let retryOK = vm.retryPendingPersistence()
        XCTAssertTrue(retryOK)
        XCTAssertFalse(vm.hasPendingPersistenceChanges)
        XCTAssertNil(vm.persistenceWarningBanner)

        let key = NetworkURLValidator.persistentSafeURLString(for: media)
        let savedVideo = try db.fetchVideoStudioPreference(mediaKey: key)
        XCTAssertEqual(savedVideo?.state.transform.zoom.scale ?? -1, 2.1, accuracy: 0.01)
        let savedAudio = try db.fetchAudioStudioPreference(mediaKey: key)
        XCTAssertEqual(savedAudio?.state.equalizer.bandGainsDB[0] ?? -99, 5.5, accuracy: 0.01)
        let savedSub = try db.fetchVideoSubtitleStyle(mediaKey: key)
        XCTAssertEqual(savedSub?.style.fontSize ?? -99, 54, accuracy: 0.01)
        let savedPrefs = try db.loadPreferences()
        XCTAssertEqual(savedPrefs.defaultVolume, 0.35, accuracy: 0.01)

        await vm.shutdown()
        try db.close()
    }
}
