import AppKit
import Combine
import Domain
import Foundation
import GRDB
import MediaServices
import Persistence
import Playback
@testable import PlayerUI
import SwiftUI
import XCTest

private final class DelayedMockPlaybackSession: PlaybackSession, @unchecked Sendable {
    let stateStream: AsyncStream<PlaybackState>
    let eventStream: AsyncStream<PlaybackEvent>
    let capabilitiesStream: AsyncStream<PlaybackCapabilities>

    private let stateCont: AsyncStream<PlaybackState>.Continuation
    private let eventCont: AsyncStream<PlaybackEvent>.Continuation
    private let capsCont: AsyncStream<PlaybackCapabilities>.Continuation

    private let lock = NSLock()
    private var current = PlaybackState()

    var simulatedDelayMs: UInt64 = 5
    var playPauseDelayMs: UInt64 = 0
    var seekDelayMs: UInt64 = 0
    var approximateSeekDelayMs: UInt64 = 0
    var failPlayCount = 0
    var failPauseCount = 0
    var failPlaybackRateCount = 0
    var failMutedCount = 0
    var failPitchCount = 0
    var failSeekCount = 0

    var commandLog: [String] = []
    var seekCalls: [(seconds: Double, mode: SeekMode)] = []
    var transformCalls: [(mediaTitle: String?, transform: VideoTransformState)] = []
    var adjustmentCalls: [(mediaTitle: String?, adjustments: VideoAdjustmentState)] = []
    var audioProcessingCalls: [(mediaTitle: String?, processing: AudioProcessingState)] = []
    var subtitleStyleCalls: [(mediaTitle: String?, style: SubtitleStyle)] = []
    var volumeCalls: [Double] = []

    var onApproximateSeekStarted: (@Sendable () -> Void)?
    var approximateSeekBarrier: CheckedContinuation<Void, Never>?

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

    func emitAuthoritativeState(_ next: PlaybackState) {
        lock.withLock { current = next }
        stateCont.yield(next)
    }

    func emitEvent(_ event: PlaybackEvent) {
        eventCont.yield(event)
    }

    @MainActor func makeRenderHost() -> any VideoRenderHost {
        LibmpvOpenGLLayerView(frame: NSRect(x: 0, y: 0, width: 640, height: 360))
    }

    func load(media: MediaDescriptor) async throws {
        lock.withLock {
            current.media = media
            current.status = .playing
            current.duration = 120
            current.currentTime = 0
            commandLog.append("load:\(media.title)")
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
        let delay = lock.withLock { playPauseDelayMs }
        if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
        let shouldFail = lock.withLock { () -> Bool in
            commandLog.append("play")
            if failPlayCount > 0 {
                failPlayCount -= 1
                return true
            }
            current.status = .playing
            return false
        }
        if shouldFail {
            throw PlaybackError.commandFailed("Injected play failure")
        }
        stateCont.yield(lock.withLock { current })
    }

    func pause() async throws {
        let delay = lock.withLock { playPauseDelayMs }
        if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
        let shouldFail = lock.withLock { () -> Bool in
            commandLog.append("pause")
            if failPauseCount > 0 {
                failPauseCount -= 1
                return true
            }
            current.status = .paused
            return false
        }
        if shouldFail {
            throw PlaybackError.commandFailed("Injected pause failure")
        }
        stateCont.yield(lock.withLock { current })
    }

    func stop() async throws {
        lock.withLock {
            commandLog.append("stop")
            current.status = .idle
            current.currentTime = 0
        }
        stateCont.yield(lock.withLock { current })
    }

    func togglePlayPause() async throws {
        let isPlaying = lock.withLock { current.status == .playing }
        if isPlaying {
            try await pause()
        } else {
            try await play()
        }
    }

    func seek(to seconds: TimeInterval, mode: SeekMode) async throws {
        if mode == .approximate {
            let hook = lock.withLock { onApproximateSeekStarted }
            hook?()
            let approxDelay = lock.withLock { approximateSeekDelayMs }
            if approxDelay > 0 {
                try? await Task.sleep(for: .milliseconds(approxDelay))
            }
        } else {
            let delay = lock.withLock { seekDelayMs }
            if delay > 0 {
                try? await Task.sleep(for: .milliseconds(delay))
            }
        }
        let shouldFail = lock.withLock { () -> Bool in
            commandLog.append("seek:\(mode == .exact ? "exact" : "approx"):\(String(format: "%.2f", seconds))")
            if failSeekCount > 0 {
                failSeekCount -= 1
                return true
            }
            seekCalls.append((seconds, mode))
            current.currentTime = seconds
            return false
        }
        if shouldFail {
            throw PlaybackError.commandFailed("Injected seek failure")
        }
        stateCont.yield(lock.withLock { current })
    }

    func stepFrameForward() async throws {}
    func stepFrameBackward() async throws {}

    func setPlaybackRate(_ rate: Double) async throws {
        let delay = lock.withLock { simulatedDelayMs }
        if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
        let shouldFail = lock.withLock { () -> Bool in
            if failPlaybackRateCount > 0 {
                failPlaybackRateCount -= 1
                return true
            }
            current.playbackRate = rate
            return false
        }
        if shouldFail {
            throw PlaybackError.commandFailed("Injected playbackRate failure")
        }
        stateCont.yield(lock.withLock { current })
    }

    func setPitchPreservation(_ enabled: Bool) async throws {
        let shouldFail = lock.withLock { () -> Bool in
            if failPitchCount > 0 {
                failPitchCount -= 1
                return true
            }
            current.isPitchPreserved = enabled
            return false
        }
        if shouldFail {
            throw PlaybackError.commandFailed("Injected pitch failure")
        }
        stateCont.yield(lock.withLock { current })
    }

    func setVolume(_ normalized: Double) async throws {
        let delay = lock.withLock { simulatedDelayMs }
        if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
        lock.withLock {
            volumeCalls.append(normalized)
            current.volume = normalized
        }
    }

    func setMuted(_ muted: Bool) async throws {
        let delay = lock.withLock { simulatedDelayMs }
        if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
        let shouldFail = lock.withLock { () -> Bool in
            if failMutedCount > 0 {
                failMutedCount -= 1
                return true
            }
            current.isMuted = muted
            return false
        }
        if shouldFail {
            throw PlaybackError.commandFailed("Injected mute failure")
        }
        stateCont.yield(lock.withLock { current })
    }

    func selectAudioTrack(_ id: TrackID?) async throws {}
    func selectSubtitleTrack(_ id: TrackID?, slot: SubtitleSlot) async throws {}
    func setAudioDelay(_ seconds: TimeInterval) async throws {}
    func setSubtitleDelay(_ seconds: TimeInterval) async throws {}

    func applySubtitleStyle(_ style: SubtitleStyle) async throws {
        let delay = lock.withLock { simulatedDelayMs }
        if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
        lock.withLock {
            subtitleStyleCalls.append((current.media?.title, style))
        }
    }

    func setSecondarySubtitlePosition(_ percent: Int) async throws {}

    func applyVideoTransform(_ transform: VideoTransformState, canvasAspectRatio: Double?) async throws {
        let delay = lock.withLock { simulatedDelayMs }
        if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
        lock.withLock {
            transformCalls.append((current.media?.title, transform))
        }
    }

    func applyVideoAdjustments(_ adjustments: VideoAdjustmentState) async throws {
        let delay = lock.withLock { simulatedDelayMs }
        if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
        lock.withLock {
            adjustmentCalls.append((current.media?.title, adjustments))
        }
    }

    func applyAudioProcessing(_ processing: AudioProcessingState) async throws {
        let delay = lock.withLock { simulatedDelayMs }
        if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
        lock.withLock {
            audioProcessingCalls.append((current.media?.title, processing))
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

private final class DelayedMockPlaybackEngine: PlaybackEngine, @unchecked Sendable {
    let engineIdentifier = "delayed-mock"
    let session = DelayedMockPlaybackSession()
    func makeSession() async throws -> any PlaybackSession { session }
}

@MainActor
final class RC5AuditRemediationTests: XCTestCase {
    private func makeTempDir(_ name: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("macvideoplayer-rc5-\(name)-\(UUID().uuidString)", isDirectory: true)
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

    // MARK: - BUG-09: Shutdown Persistence Data Loss
    func testBug09ShutdownPersistenceAcrossAllDelaysAndPolicies() async throws {
        let dir = try makeTempDir("bug09")
        defer { try? FileManager.default.removeItem(at: dir) }
        let mediaURL = try makeSyntheticMediaFile(in: dir, name: "lecture_bug09.mp4", byteSeed: 0x11)
        let dbURL = dir.appendingPathComponent("bug09.sqlite")

        let delays: [UInt64] = [0, 10, 50, 100, 249]
        let policies: [ZoomPersistencePolicy] = [.resetOnNewVideo, .perVideo, .profile]

        for (pIdx, policy) in policies.enumerated() {
            for (dIdx, delayMs) in delays.enumerated() {
                let targetZoom = 1.25 + Double(pIdx) * 0.25 + Double(dIdx) * 0.05
                let targetPan = PanState(x: 0.12 + Double(dIdx) * 0.01, y: -0.08)
                let targetEQ = 3.5 + Double(dIdx) * 0.5
                let targetFontSize = 34.0 + Double(dIdx)
                let targetVol = 0.42 + Double(dIdx) * 0.04

                let db = try AppDatabase.openOnDisk(at: dbURL, createPreMigrationBackup: false, runRestoreRecovery: false)
                let engine = DelayedMockPlaybackEngine()
                let vm = PlayerViewModel(engine: engine, database: db, databaseURL: dbURL)
                vm.updatePreferences { $0.rememberVolume = true }
                vm.setZoomPersistencePolicy(policy)
                await vm.openFile(url: mediaURL)

                vm.setZoomScale(targetZoom)
                vm.setPan(targetPan)
                vm.setEqualizerBand(index: 0, gainDB: targetEQ)
                vm.updateSubtitleStyle { $0.fontSize = targetFontSize }
                await vm.setVolume(targetVol)

                if delayMs > 0 {
                    try await Task.sleep(for: .milliseconds(delayMs))
                }
                await vm.shutdown()
                try db.close()

                // Reopen database and verify exact persisted values.
                let reopenedDB = try AppDatabase.openOnDisk(at: dbURL, createPreMigrationBackup: false, runRestoreRecovery: false)
                let prefs = try reopenedDB.loadPreferences()
                XCTAssertEqual(prefs.defaultVolume, targetVol, accuracy: 0.001, "Volume lost at delay \(delayMs)ms, policy \(policy)")

                let key = NetworkURLValidator.persistentSafeURLString(for: mediaURL)
                let audioPref = try reopenedDB.fetchAudioStudioPreference(mediaKey: key)
                XCTAssertEqual(audioPref?.state.equalizer.bandGainsDB[0] ?? -99, targetEQ, accuracy: 0.001)

                let subPref = try reopenedDB.fetchVideoSubtitleStyle(mediaKey: key)
                XCTAssertEqual(subPref?.style.fontSize ?? -99, targetFontSize, accuracy: 0.001)

                switch policy {
                case .resetOnNewVideo:
                    let vPref = try reopenedDB.fetchVideoStudioPreference(mediaKey: key)
                    XCTAssertEqual(vPref?.state.transform.zoom.scale ?? -1, 1.0, accuracy: 0.001)
                case .perVideo:
                    let vPref = try reopenedDB.fetchVideoStudioPreference(mediaKey: key)
                    XCTAssertEqual(vPref?.state.transform.zoom.scale ?? -1, targetZoom, accuracy: 0.001)
                    XCTAssertEqual(vPref?.state.transform.pan.x ?? -1, targetPan.x, accuracy: 0.001)
                case .profile:
                    let profilePref = try reopenedDB.loadProfileVideoStudioState()
                    XCTAssertEqual(profilePref.state.transform.zoom.scale, targetZoom, accuracy: 0.001)
                    XCTAssertEqual(profilePref.state.transform.pan.x, targetPan.x, accuracy: 0.001)
                }
                try reopenedDB.close()
            }
        }
    }

    // MARK: - BUG-10: Stale Background Progress Writes
    func testBug10StalePeriodicProgressWriteCannotOverwriteForcedSaveOrReplacedDB() async throws {
        let dir = try makeTempDir("bug10")
        defer { try? FileManager.default.removeItem(at: dir) }
        let mediaURL = try makeSyntheticMediaFile(in: dir, name: "lecture_bug10.mp4", byteSeed: 0x22)
        let dbURL = dir.appendingPathComponent("bug10.sqlite")
        let db = try AppDatabase.openOnDisk(at: dbURL, createPreMigrationBackup: false, runRestoreRecovery: false)
        let engine = DelayedMockPlaybackEngine()
        let vm = PlayerViewModel(engine: engine, database: db, databaseURL: dbURL)

        await vm.openFile(url: mediaURL)
        guard let mediaID = vm.activeMediaItemID else {
            return XCTFail("Expected activeMediaItemID")
        }

        // Gate periodic write at 15.0s using deterministic continuation barrier.
        final class ContinuationGate: @unchecked Sendable {
            private let lock = NSLock()
            var started: CheckedContinuation<Void, Never>?
            var release: CheckedContinuation<Void, Never>?

            func blockPeriodicWrite() async {
                await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                    lock.withLock {
                        release = cont
                        started?.resume()
                        started = nil
                    }
                }
            }

            @MainActor
            func triggerAndWaitForBlock(_ trigger: () -> Void) async {
                await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                    let alreadyStarted = lock.withLock { () -> Bool in
                        if release != nil { return true }
                        started = cont
                        return false
                    }
                    trigger()
                    if alreadyStarted { cont.resume() }
                }
            }

            func releasePeriodicWrite() {
                lock.withLock {
                    release?.resume()
                    release = nil
                }
            }
        }
        let gate = ContinuationGate()

        vm.progressPersistenceCoordinator.setBeforePeriodicWriteHook { _ in
            await gate.blockPeriodicWrite()
        }

        // Trigger periodic write at t = 15s
        var s15 = await engine.session.currentState()
        s15.currentTime = 15.0
        s15.status = .playing
        vm.setState(s15)
        vm.lastPositionPersistUptime = 0 // allow periodic write immediately

        await gate.triggerAndWaitForBlock {
            vm.persistCurrentPositionIfNeeded(force: false)
        }

        // While periodic write (t=15s) is blocked, perform a forced pause save at t = 72s!
        var s72 = s15
        s72.currentTime = 72.0
        s72.status = .paused
        vm.setState(s72)
        vm.persistCurrentPositionIfNeeded(force: true)
        await vm.positionPersistTask?.value

        // Verify forced save wrote 72.0s.
        let beforeRelease = try db.fetchResumePosition(mediaItemID: mediaID)
        XCTAssertEqual(beforeRelease?.positionSec ?? -1, 72.0, accuracy: 0.01)

        // Release the blocked periodic write (t=15s) and drain coordinator.
        gate.releasePeriodicWrite()
        vm.progressPersistenceCoordinator.setBeforePeriodicWriteHook(nil)
        await vm.progressPersistenceCoordinator.drain()

        // Stale t=15s periodic write MUST NOT overwrite forced t=72s save!
        let afterRelease = try db.fetchResumePosition(mediaItemID: mediaID)
        XCTAssertEqual(afterRelease?.positionSec ?? -1, 72.0, accuracy: 0.01)

        // Also verify DB generation invalidation: advance DB generation and ensure an older-generation payload is discarded.
        let (staleSeq, staleGen) = vm.progressPersistenceCoordinator.gate.allocateSequence(forced: false)
        vm.progressPersistenceCoordinator.gate.advanceDatabaseGeneration()
        let stalePayload = ProgressWritePayload(
            sequence: staleSeq,
            dbGeneration: staleGen,
            forced: false,
            recentRecord: RecentMediaSessionRecord(urlString: mediaURL.absoluteString, title: "Stale", lastPositionSeconds: 3.0, durationSeconds: 120.0),
            activeMediaItemID: mediaID,
            resumeRecord: ResumePositionRecord(mediaItemID: mediaID, positionSec: 3.0, durationSec: 120.0, isCompleted: false),
            watchedIntervals: [],
            historyEntry: nil
        )
        let commitOutcome = try await vm.progressPersistenceCoordinator.commit(stalePayload, database: db)
        XCTAssertEqual(commitOutcome, .discardedStale)
        let finalResume = try db.fetchResumePosition(mediaItemID: mediaID)
        XCTAssertEqual(finalResume?.positionSec ?? -1, 72.0, accuracy: 0.01)

        await vm.shutdown()
        try db.close()
    }

    // MARK: - BUG-11 & BUG-16: Cross-Media Studio Command Contamination & Bounded Resize
    func testBug11And16CrossMediaStudioIsolationAndBoundedResize() async throws {
        let dir = try makeTempDir("bug11")
        defer { try? FileManager.default.removeItem(at: dir) }
        let mediaA = try makeSyntheticMediaFile(in: dir, name: "A.mp4", byteSeed: 0x31)
        let mediaB = try makeSyntheticMediaFile(in: dir, name: "B.mp4", byteSeed: 0x32)
        let mediaC = try makeSyntheticMediaFile(in: dir, name: "C.mp4", byteSeed: 0x33)

        let dbURL = dir.appendingPathComponent("bug11.sqlite")
        let db = try AppDatabase.openOnDisk(at: dbURL, createPreMigrationBackup: false, runRestoreRecovery: false)
        let engine = DelayedMockPlaybackEngine()
        engine.session.simulatedDelayMs = 15
        let vm = PlayerViewModel(engine: engine, database: db, databaseURL: dbURL)

        // Load A and issue transforms + EQ + resize, then immediately switch A -> B -> C
        await vm.openFile(url: mediaA)
        vm.setZoomMode(.fitToWidth)
        for i in 0..<25 {
            vm.updateCanvasSize(CGSize(width: 900 + i * 10, height: 600 + i * 5))
            vm.setZoomScale(1.2 + Double(i) * 0.05)
            vm.setEqualizerBand(index: 1, gainDB: 4.0)
        }

        await vm.openFile(url: mediaB)
        vm.setZoomScale(2.5)
        vm.setEqualizerBand(index: 2, gainDB: -5.0)
        vm.applyVideoPreset(VideoPreset.builtInPresets[1])

        await vm.openFile(url: mediaC)
        vm.resetAllVideoStudio()
        vm.setZoomMode(.fitToHeight)
        vm.updateCanvasSize(CGSize(width: 1440, height: 900))
        vm.setEqualizerBand(index: 3, gainDB: 2.5)

        await vm.drainStudioPumpsForTesting()

        // Verify engine's final transform & audio processing belong to C and match C's final state!
        let lastTransform = engine.session.transformCalls.last
        XCTAssertEqual(lastTransform?.mediaTitle, "C.mp4")
        XCTAssertEqual(lastTransform?.transform.zoom.mode, .fitToHeight)
        XCTAssertEqual(lastTransform?.transform.zoom.scale ?? -1, 1.0, accuracy: 0.001)

        let lastAudio = engine.session.audioProcessingCalls.last
        XCTAssertEqual(lastAudio?.mediaTitle, "C.mp4")
        XCTAssertEqual(lastAudio?.processing.equalizer.bandGainsDB[3] ?? -99, 2.5, accuracy: 0.001)
        XCTAssertEqual(lastAudio?.processing.equalizer.bandGainsDB[1] ?? -99, 0.0, accuracy: 0.001)
        XCTAssertEqual(lastAudio?.processing.equalizer.bandGainsDB[2] ?? -99, 0.0, accuracy: 0.001)

        // Bounded resize check: 25 rapid canvas resizes should coalesce well below 25 calls.
        let cTransforms = engine.session.transformCalls.filter { $0.mediaTitle == "C.mp4" }
        XCTAssertLessThan(cTransforms.count, 10)

        await vm.shutdown()
        try db.close()
    }

    // MARK: - BUG-12: Timeline Scrubbing Concurrency
    func testBug12ScrubbingConcurrencyAndExactSeekPrecedence() async throws {
        let dir = try makeTempDir("bug12")
        defer { try? FileManager.default.removeItem(at: dir) }
        let mediaURL = try makeSyntheticMediaFile(in: dir, name: "scrub.mp4", byteSeed: 0x41)
        let dbURL = dir.appendingPathComponent("bug12.sqlite")
        let db = try AppDatabase.openOnDisk(at: dbURL, createPreMigrationBackup: false, runRestoreRecovery: false)
        let engine = DelayedMockPlaybackEngine()
        engine.session.approximateSeekDelayMs = 40
        engine.session.seekDelayMs = 10
        let vm = PlayerViewModel(engine: engine, database: db, databaseURL: dbURL)

        await vm.openFile(url: mediaURL)

        // Rapid scrub preview seeks followed immediately by an exact final seek (42.5s).
        vm.scrubPreviewSeek(to: 10.0)
        vm.scrubPreviewSeek(to: 25.0)
        vm.scrubPreviewSeek(to: 88.0)
        try? await Task.sleep(for: .milliseconds(5))
        await vm.seek(to: 42.5, mode: .exact)
        await vm.drainStudioPumpsForTesting()

        let finalState = await engine.session.currentState()
        XCTAssertEqual(finalState.currentTime, 42.5, accuracy: 0.01)
        XCTAssertEqual(vm.state.currentTime, 42.5, accuracy: 0.01)
        XCTAssertEqual(engine.session.seekCalls.last?.seconds ?? -1, 42.5, accuracy: 0.01)
        XCTAssertEqual(engine.session.seekCalls.last?.mode, .exact)
        XCTAssertFalse(vm.isPreviewSeekPumpRunning)

        await vm.shutdown()
        try db.close()
    }

    // MARK: - BUG-13: Optimistic UI State Synchronization & 100 Overlapping Commands
    func testBug13OptimisticSync100OverlappingCommandsAndPerFieldErrorRollback() async throws {
        let dir = try makeTempDir("bug13")
        defer { try? FileManager.default.removeItem(at: dir) }
        let mediaURL = try makeSyntheticMediaFile(in: dir, name: "sync.mp4", byteSeed: 0x51)
        let dbURL = dir.appendingPathComponent("bug13.sqlite")
        let db = try AppDatabase.openOnDisk(at: dbURL, createPreMigrationBackup: false, runRestoreRecovery: false)
        let engine = DelayedMockPlaybackEngine()
        engine.session.playPauseDelayMs = 8
        let vm = PlayerViewModel(engine: engine, database: db, databaseURL: dbURL)

        // Missing session / no media guard: must NOT falsely enter .playing.
        await vm.play()
        XCTAssertEqual(vm.state.status, .idle)

        await vm.openFile(url: mediaURL)

        // 100 genuinely overlapping play/pause commands ending deterministically in .paused (index 99).
        var tasks: [Task<Void, Never>] = []
        for idx in 0..<100 {
            tasks.append(Task { @MainActor in
                if idx % 2 == 0 {
                    await vm.play()
                } else {
                    await vm.pause()
                }
            })
        }
        for t in tasks {
            await t.value
        }
        await vm.drainStudioPumpsForTesting()

        let engineFinal = await engine.session.currentState()
        XCTAssertEqual(engineFinal.status, .paused)
        XCTAssertEqual(vm.state.status, .paused)
        XCTAssertNil(vm.pendingIntents.status)

        // Per-field error rollback: change rate to 1.75x (succeeds), then inject mute failure.
        // Mute failure must roll back ONLY isMuted while preserving playbackRate == 1.75!
        await vm.setPlaybackRate(1.75, persistAsDefault: false)
        engine.session.failMutedCount = 1
        await vm.setMuted(true)

        XCTAssertEqual(vm.state.playbackRate, 1.75, accuracy: 0.001)
        XCTAssertFalse(vm.state.isMuted)
        XCTAssertNotNil(vm.lastErrorBanner)

        await vm.shutdown()
        try db.close()
    }

    // MARK: - BUG-14: Study Timer Authoritative Transitions & Manual Pause
    func testBug14StudyTimerAuthoritativeTransitionsAndManualPause() async throws {
        let dir = try makeTempDir("bug14")
        defer { try? FileManager.default.removeItem(at: dir) }
        let mediaURL = try makeSyntheticMediaFile(in: dir, name: "study_timer.mp4", byteSeed: 0x61)
        let dbURL = dir.appendingPathComponent("bug14.sqlite")
        let db = try AppDatabase.openOnDisk(at: dbURL, createPreMigrationBackup: false, runRestoreRecovery: false)
        let engine = DelayedMockPlaybackEngine()
        let vm = PlayerViewModel(engine: engine, database: db, databaseURL: dbURL)

        vm.studyWorkspacePreferences.timerContinuesDuringVideoPause = false
        await vm.openFile(url: mediaURL)
        vm.startOrResumeStudySession()
        XCTAssertTrue(vm.isStudyTimerRunning)

        // Authoritative video pause -> study timer auto-pauses
        var s = await engine.session.currentState()
        s.status = .paused
        engine.session.emitAuthoritativeState(s)
        try? await Task.sleep(for: .milliseconds(30))
        XCTAssertFalse(vm.isStudyTimerRunning)
        XCTAssertTrue(vm.studyTimerPausedByVideoPause)

        // Authoritative video resume -> study timer auto-resumes
        s.status = .playing
        engine.session.emitAuthoritativeState(s)
        try? await Task.sleep(for: .milliseconds(30))
        XCTAssertTrue(vm.isStudyTimerRunning)
        XCTAssertFalse(vm.studyTimerPausedByVideoPause)

        // Manual study timer pause -> video pause/resume must NOT auto-resume manually paused timer!
        vm.pauseStudySession()
        XCTAssertFalse(vm.isStudyTimerRunning)
        XCTAssertFalse(vm.studyTimerPausedByVideoPause)

        s.status = .paused
        engine.session.emitAuthoritativeState(s)
        try? await Task.sleep(for: .milliseconds(20))
        s.status = .playing
        engine.session.emitAuthoritativeState(s)
        try? await Task.sleep(for: .milliseconds(30))
        XCTAssertFalse(vm.isStudyTimerRunning, "Manually paused study timer must stay paused on video resume")

        // When timerContinuesDuringVideoPause == true, video pause leaves study timer running
        vm.studyWorkspacePreferences.timerContinuesDuringVideoPause = true
        vm.startOrResumeStudySession()
        s.status = .paused
        engine.session.emitAuthoritativeState(s)
        try? await Task.sleep(for: .milliseconds(30))
        XCTAssertTrue(vm.isStudyTimerRunning)

        await vm.shutdown()
        try db.close()
    }

    // MARK: - BUG-15: PlaybackClock Live Updates Without Parent Invalidation
    func testBug15PlaybackClockLiveUpdatesWithoutParentInvalidation() async throws {
        let dir = try makeTempDir("bug15")
        defer { try? FileManager.default.removeItem(at: dir) }
        let dbURL = dir.appendingPathComponent("bug15.sqlite")
        let db = try AppDatabase.openOnDisk(at: dbURL, createPreMigrationBackup: false, runRestoreRecovery: false)
        let engine = DelayedMockPlaybackEngine()
        let vm = PlayerViewModel(engine: engine, database: db, databaseURL: dbURL)

        var parentInvalidations = 0
        var clockInvalidations = 0
        let cancellable1 = vm.objectWillChange.sink { _ in parentInvalidations += 1 }
        let cancellable2 = vm.playbackClock.objectWillChange.sink { _ in clockInvalidations += 1 }

        var base = PlaybackState(status: .playing, duration: 120, media: MediaDescriptor(url: dir.appendingPathComponent("x.mp4"), title: "x"))
        vm.setState(base)
        parentInvalidations = 0
        clockInvalidations = 0

        for tick in 1...60 {
            base.currentTime = Double(tick) * 0.25
            base.bufferedTime = base.currentTime + 2.0
            vm.setState(base)
        }

        XCTAssertEqual(parentInvalidations, 0)
        XCTAssertEqual(clockInvalidations, 120) // 60 currentTime + 60 bufferedTime updates
        XCTAssertEqual(vm.playbackClock.currentTime, 15.0, accuracy: 0.001)

        // Verify live UI clock label reflects PlaybackClockModel updates including seeks without invalidating PlayerViewModel.
        let host = NSHostingView(rootView: LiveClockLabel(clock: vm.playbackClock, prefix: ""))
        host.frame = NSRect(x: 0, y: 0, width: 120, height: 24)
        host.layoutSubtreeIfNeeded()
        base.currentTime = 75.0
        vm.setState(base)
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(vm.playbackClock.currentTime, 75.0, accuracy: 0.001)
        XCTAssertEqual(parentInvalidations, 0)

        withExtendedLifetime((cancellable1, cancellable2)) {}
        await vm.shutdown()
        try db.close()
    }

    // MARK: - Phase F High-Volume Stress & Database Integrity
    func testRC5HighVolumeStressAndDatabaseIntegrity() async throws {
        let dir = try makeTempDir("stress")
        defer { try? FileManager.default.removeItem(at: dir) }
        var files: [URL] = []
        for idx in 0..<10 {
            files.append(try makeSyntheticMediaFile(in: dir, name: "stress_\(idx).mp4", byteSeed: UInt8(0x70 + idx)))
        }
        let dbURL = dir.appendingPathComponent("stress.sqlite")
        let db = try AppDatabase.openOnDisk(at: dbURL, createPreMigrationBackup: false, runRestoreRecovery: false)
        let engine = DelayedMockPlaybackEngine()
        engine.session.simulatedDelayMs = 1
        let vm = PlayerViewModel(engine: engine, database: db, databaseURL: dbURL)

        await vm.openFile(url: files[0])

        // 1,000 continuous zoom/pan updates
        for i in 0..<1000 {
            let scale = 1.0 + Double(i % 200) * 0.01
            vm.setZoomScale(scale)
            vm.setPan(PanState(x: Double(i % 10) * 0.01, y: -0.02))
        }

        // 1,000 mixed studio slider updates
        for i in 0..<1000 {
            let b = Double((i % 21) - 10) * 0.05
            vm.updateVideoAdjustments { $0.brightness = b }
            vm.setEqualizerBand(index: i % 10, gainDB: Double((i % 12) - 6))
            vm.updateSubtitleStyle { $0.fontSize = 24 + Double(i % 20) }
        }

        // 50 rapid media switches
        for i in 0..<50 {
            await vm.openFile(url: files[i % files.count])
        }
        await vm.drainStudioPumpsForTesting()
        await vm.shutdown()

        // Verify SQLite integrity & foreign keys
        let integrity = try await db.dbWriter.read { dbConn in
            let check = try String.fetchOne(dbConn, sql: "PRAGMA integrity_check")
            let fkViolations = try Row.fetchAll(dbConn, sql: "PRAGMA foreign_key_check")
            return (check, fkViolations.count)
        }
        XCTAssertEqual(integrity.0, "ok")
        XCTAssertEqual(integrity.1, 0)
        try db.close()
    }
}
