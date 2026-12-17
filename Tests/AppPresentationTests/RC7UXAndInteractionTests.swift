import AVFoundation
import AppKit
import Domain
import Foundation
import MediaServices
import Persistence
import Playback
@testable import PlayerUI
import XCTest

private final class RC7MockPlaybackSession: PlaybackSession, @unchecked Sendable {
    let stateStream: AsyncStream<PlaybackState>
    let eventStream: AsyncStream<PlaybackEvent>
    let capabilitiesStream: AsyncStream<PlaybackCapabilities>

    private let stateCont: AsyncStream<PlaybackState>.Continuation
    private let eventCont: AsyncStream<PlaybackEvent>.Continuation
    private let capsCont: AsyncStream<PlaybackCapabilities>.Continuation
    private let lock = NSLock()

    var current = PlaybackState()
    var appliedTransforms: [(transform: VideoTransformState, forceApply: Bool)] = []
    var interactiveTransforms: [VideoTransformState] = []
    var cancelledInteractiveCount = 0
    var activeMediaGeneration: UInt64 = 0

    init() {
        var sC: AsyncStream<PlaybackState>.Continuation!
        var eC: AsyncStream<PlaybackEvent>.Continuation!
        var cC: AsyncStream<PlaybackCapabilities>.Continuation!
        stateStream = AsyncStream { sC = $0 }
        eventStream = AsyncStream { eC = $0 }
        capabilitiesStream = AsyncStream { cC = $0 }
        stateCont = sC
        eventCont = eC
        capsCont = cC
    }

    @MainActor
    func makeRenderHost() -> any VideoRenderHost {
        final class DummyHost: VideoRenderHost {
            let hostView = NSView(frame: NSRect(x: 0, y: 0, width: 1280, height: 720))
        }
        return DummyHost()
    }

    func setActiveMediaGeneration(_ generation: UInt64) {
        lock.withLock { activeMediaGeneration = generation }
    }

    func load(media: MediaDescriptor) async throws {
        lock.withLock {
            current.media = media
            current.status = .paused
            current.duration = media.duration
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
        let playing = lock.withLock { current.status == .playing }
        if playing { try await pause() } else { try await play() }
    }

    func seek(to seconds: TimeInterval, mode: SeekMode) async throws {
        lock.withLock { current.currentTime = seconds }
        stateCont.yield(lock.withLock { current })
    }

    func stepFrameForward() async throws {}
    func stepFrameBackward() async throws {}
    func setPlaybackRate(_ rate: Double) async throws {
        lock.withLock { current.playbackRate = rate }
        stateCont.yield(lock.withLock { current })
    }
    func setPitchPreservation(_ enabled: Bool) async throws {
        lock.withLock { current.isPitchPreserved = enabled }
    }
    func setVolume(_ normalized: Double) async throws {
        lock.withLock { current.volume = normalized }
        stateCont.yield(lock.withLock { current })
    }
    func setMuted(_ muted: Bool) async throws {
        lock.withLock { current.isMuted = muted }
        stateCont.yield(lock.withLock { current })
    }
    func selectAudioTrack(_ id: TrackID?) async throws {}
    func selectSubtitleTrack(_ id: TrackID?, slot: SubtitleSlot) async throws {}
    func setSubtitlesVisible(_ visible: Bool) async throws {
        lock.withLock { current.isSubtitlesVisible = visible }
        stateCont.yield(lock.withLock { current })
    }
    func loadExternalSubtitle(url: URL, selectImmediately: Bool) async throws -> TrackID { TrackID(1) }
    func removeExternalSubtitle(_ id: TrackID) async throws {}
    func setAudioDelay(_ seconds: TimeInterval) async throws {}
    func setSubtitleDelay(_ seconds: TimeInterval) async throws {}
    func applySubtitleStyle(_ style: SubtitleStyle) async throws {}
    func setSecondarySubtitlePosition(_ percent: Int) async throws {}

    func applyVideoTransform(_ transform: VideoTransformState, canvasAspectRatio: Double?) async throws {
        try await applyVideoTransform(transform, canvasAspectRatio: canvasAspectRatio, generation: activeMediaGeneration, forceApply: false)
    }

    func applyVideoTransform(_ transform: VideoTransformState, canvasAspectRatio: Double?, generation: UInt64, forceApply: Bool) async throws {
        lock.withLock {
            appliedTransforms.append((transform, forceApply))
        }
    }

    func submitInteractiveVideoTransform(_ transform: VideoTransformState, canvasAspectRatio: Double?, generation: UInt64) {
        lock.withLock {
            interactiveTransforms.append(transform)
        }
    }

    func cancelPendingInteractiveTransform() {
        lock.withLock {
            cancelledInteractiveCount += 1
        }
    }

    func applyVideoAdjustments(_ adjustments: VideoAdjustmentState) async throws {}
    func applyAudioProcessing(_ processing: AudioProcessingState) async throws {}
    func availableAudioOutputDevices() async -> [AudioOutputDevice] { [] }
    func activeAudioOutputDeviceID() async -> String { "auto" }
    func setAudioOutputDevice(_ deviceID: String) async throws {}
    func restoreDefaultTrackSelection() async throws {}
    func waitUntilMediaReady(timeout: TimeInterval) async -> Bool { true }
    func currentSubtitleText() async -> String? { nil }
    func setABLoop(a: TimeInterval?, b: TimeInterval?) async throws {}
    func captureRawPNG(includeSubtitles: Bool, destination: URL) async throws {}
    func currentState() async -> PlaybackState { lock.withLock { current } }
    func currentDiagnostics() async -> PlaybackDiagnostic { PlaybackDiagnostic() }
}

private final class RC7MockEngine: PlaybackEngine, @unchecked Sendable {
    let engineIdentifier = "rc7-mock"
    let session = RC7MockPlaybackSession()
    func makeSession() async throws -> any PlaybackSession { session }
}

final class RC7UXAndInteractionTests: XCTestCase {
    nonisolated(unsafe) private var tempDirs: [URL] = []

    override func tearDown() {
        for dir in tempDirs {
            try? FileManager.default.removeItem(at: dir)
        }
        tempDirs.removeAll()
        super.tearDown()
    }

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("rc7-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        tempDirs.append(dir)
        return dir
    }

    func testAuthoritativeShortcutRegistryHasZeroDefaultConflictsAndFullCategoryCoverage() {
        let defaults = ShortcutConflictDetector.conflicts(in: [:])
        XCTAssertTrue(defaults.isEmpty, "Default shortcut registry must have zero conflicts, found: \(defaults)")
        XCTAssertGreaterThanOrEqual(ShortcutAction.allCases.count, 50)
        for cat in ShortcutCategory.allCases {
            XCTAssertTrue(ShortcutAction.allCases.contains(where: { $0.category == cat }), "Missing actions for \(cat)")
        }
        XCTAssertEqual(ShortcutAction.toggleTheaterMode.defaultBinding, CustomShortcutBinding(key: "t", modifiers: ["option", "command"]))
        XCTAssertNotEqual(ShortcutAction.importTranscript.defaultBinding.normalizedSignature, ShortcutAction.toggleTheaterMode.defaultBinding.normalizedSignature)
    }

    @MainActor
    func testShortcutCustomizationConflictDetectionClearAndExecution() async throws {
        let db = try AppDatabase.makeInMemory()
        let engine = RC7MockEngine()
        let vm = PlayerViewModel(engine: engine, database: db)
        _ = await vm.ensureSessionStarted()

        // Custom shortcut conflict detection & resolution
        let altT = CustomShortcutBinding(key: "t", modifiers: ["option", "command"])
        vm.updateCustomShortcut(action: .toggleShortcutsGuide, binding: altT)
        XCTAssertFalse(vm.shortcutConflicts.isEmpty)
        vm.clearCustomShortcut(action: .toggleShortcutsGuide)
        XCTAssertTrue(vm.effectiveBinding(for: .toggleShortcutsGuide).isUnassigned)
        XCTAssertTrue(vm.shortcutConflicts.isEmpty)
        vm.removeCustomShortcut(action: .toggleShortcutsGuide)
        XCTAssertEqual(vm.effectiveBinding(for: .toggleShortcutsGuide), ShortcutAction.toggleShortcutsGuide.defaultBinding)

        // Text editing & shortcut recording isolation
        vm.isTextEditingFocused = true
        let blockedWhileEditing = await vm.handleCustomShortcut(key: "t", modifiers: ["option", "command"])
        XCTAssertFalse(blockedWhileEditing)
        vm.isTextEditingFocused = false

        vm.isRecordingShortcut = true
        let blockedWhileRecording = await vm.handleCustomShortcut(key: "t", modifiers: ["option", "command"])
        XCTAssertFalse(blockedWhileRecording)
        vm.isRecordingShortcut = false

        // Execute Theater Mode toggle via Option+Command+T in both directions
        XCTAssertEqual(vm.layoutMode, .standard)
        let entered = await vm.handleCustomShortcut(key: "t", modifiers: ["option", "command"])
        XCTAssertTrue(entered)
        XCTAssertEqual(vm.layoutMode, .theater)
        let exited = await vm.handleCustomShortcut(key: "t", modifiers: ["option", "command"])
        XCTAssertTrue(exited)
        XCTAssertEqual(vm.layoutMode, .standard)

        // Execute Shortcuts Guide toggle via Command+/
        XCTAssertFalse(vm.isShortcutsPresented)
        _ = await vm.handleCustomShortcut(key: "/", modifiers: ["command"])
        XCTAssertTrue(vm.isShortcutsPresented)
        _ = await vm.handleCustomShortcut(key: "/", modifiers: ["command"])
        XCTAssertFalse(vm.isShortcutsPresented)

        await vm.shutdown()
    }

    @MainActor
    func testTheaterModePreservesInspectorAndSidebarNeverTrapped() async throws {
        let db = try AppDatabase.makeInMemory()
        let vm = PlayerViewModel(engine: RC7MockEngine(), database: db)

        vm.toggleInspector(.study)
        XCTAssertTrue(vm.isStudyModePresented)

        vm.toggleTheaterMode()
        XCTAssertEqual(vm.layoutMode, .theater)
        XCTAssertFalse(vm.isStudyModePresented)

        // Exiting Theater restores prior Study Workspace
        vm.toggleTheaterMode()
        XCTAssertEqual(vm.layoutMode, .standard)
        XCTAssertTrue(vm.isStudyModePresented)

        // Minimal mode hides panels, toggleSidebarInspector recovers cleanly
        vm.setLayoutMode(.minimal)
        XCTAssertFalse(vm.isStudyModePresented)
        vm.toggleSidebarInspector()
        XCTAssertEqual(vm.layoutMode, .standard)
        XCTAssertTrue(vm.isStudyModePresented)

        // Restore Standard Layout clears borderless/alwaysOnTop/theater
        vm.setLayoutMode(.theater)
        vm.isBorderlessWindow = true
        vm.restoreStandardLayout()
        XCTAssertEqual(vm.layoutMode, .standard)
        XCTAssertFalse(vm.isBorderlessWindow)
        XCTAssertTrue(vm.isControlsVisible)

        await vm.shutdown()
    }

    @MainActor
    func testStudyWorkspace120AlternatingTabSwitchesNeverDropsClicks() async throws {
        let db = try AppDatabase.makeInMemory()
        let vm = PlayerViewModel(engine: RC7MockEngine(), database: db)
        let tabs = StudyWorkspaceTab.allCases

        for i in 0..<120 {
            let target: StudyWorkspaceTab = (i % 2 == 0) ? .flashcards : .review
            let chosen = (i < 24) ? tabs[i % tabs.count] : target
            vm.setStudyWorkspacePreferences { $0.selectedTabRaw = chosen.rawValue }
            XCTAssertEqual(vm.studyWorkspacePreferences.selectedTabRaw, chosen.rawValue)
        }
        await vm.shutdown()
    }

    @MainActor
    func testFloatingToolboxClampingDockLockResetAndPersistence() async throws {
        let dir = try makeTempDir()
        let dbURL = dir.appendingPathComponent("toolbox.sqlite")
        let db1 = try AppDatabase.openOnDisk(at: dbURL)
        let vm1 = PlayerViewModel(engine: RC7MockEngine(), database: db1)

        // Extreme out-of-bounds values must clamp safely inside narrow and standard canvases
        let wildLayout = FloatingToolboxLayout(normalizedCenterX: 5.0, normalizedCenterY: -3.0, width: 520, isDocked: false, isLocked: false)
        let narrowCenter = FloatingToolboxLayout.clampedCenter(for: wildLayout, toolboxSize: CGSize(width: 520, height: 94), in: CGSize(width: 760, height: 480))
        XCTAssertGreaterThanOrEqual(narrowCenter.x, 260)
        XCTAssertLessThanOrEqual(narrowCenter.x, 760 - 260)
        XCTAssertGreaterThanOrEqual(narrowCenter.y, 47)
        XCTAssertLessThanOrEqual(narrowCenter.y, 480 - 47)

        vm1.setFloatingToolboxLayout(FloatingToolboxLayout(normalizedCenterX: 0.25, normalizedCenterY: 0.20, width: 480, isDocked: false, isLocked: true))
        await vm1.shutdown()

        // Reopen from disk and verify persistence
        let db2 = try AppDatabase.openOnDisk(at: dbURL)
        let vm2 = PlayerViewModel(engine: RC7MockEngine(), database: db2)
        XCTAssertFalse(vm2.preferences.floatingToolboxLayout.isDocked)
        XCTAssertTrue(vm2.preferences.floatingToolboxLayout.isLocked)
        XCTAssertEqual(vm2.preferences.floatingToolboxLayout.width, 480, accuracy: 0.1)
        XCTAssertEqual(vm2.preferences.floatingToolboxLayout.normalizedCenterX, 0.25, accuracy: 0.01)

        vm2.resetFloatingToolboxLayout()
        XCTAssertTrue(vm2.preferences.floatingToolboxLayout.isDocked)
        XCTAssertFalse(vm2.preferences.floatingToolboxLayout.isLocked)
        XCTAssertEqual(vm2.preferences.floatingToolboxLayout.width, FloatingToolboxLayout.defaultWidth, accuracy: 0.1)
        await vm2.shutdown()
    }

    @MainActor
    func testInteractiveZoomPanCoalescingAndUnconditionalResetPreservingOtherSettings() async throws {
        let db = try AppDatabase.makeInMemory()
        let engine = RC7MockEngine()
        let vm = PlayerViewModel(engine: engine, database: db)
        _ = await vm.ensureSessionStarted()

        // Apply non-zoom video settings that must survive resetZoomAndPan()
        vm.setRotation(.deg90)
        vm.updateCrop { $0.topPercent = 10 }
        vm.updateVideoAdjustments { $0.brightness = 15 }

        // Simulate 200 continuous zoom/pan gesture updates
        for i in 1...100 {
            vm.setInteractiveZoomScale(1.0 + Double(i) * 0.015, anchorNormalized: (0.6, 0.4))
            vm.panByInteractive(deltaNormalized: (0.002, -0.001))
        }
        XCTAssertGreaterThan(vm.videoTransformDisplay.zoom.scale, 2.0)
        XCTAssertTrue(vm.videoTransformDisplay.isZoomedOrPanned)

        vm.endInteractiveVideoTransformGesture()
        XCTAssertGreaterThan(vm.videoStudioState.transform.zoom.scale, 2.0)

        // Reset Zoom & Pan must cancel pending interactive commands and force-apply .fit 1.0x centered
        vm.resetZoomAndPan()
        try? await Task.sleep(for: .milliseconds(50))

        XCTAssertEqual(vm.videoStudioState.transform.zoom.mode, .fit)
        XCTAssertEqual(vm.videoStudioState.transform.zoom.scale, 1.0, accuracy: 0.001)
        XCTAssertTrue(vm.videoStudioState.transform.pan.isCentered)
        XCTAssertFalse(vm.videoTransformDisplay.isZoomedOrPanned)
        // Preserves crop, rotation, brightness
        XCTAssertEqual(vm.videoStudioState.transform.rotation, .deg90)
        XCTAssertEqual(vm.videoStudioState.transform.crop.topPercent, 10)
        XCTAssertEqual(vm.videoStudioState.adjustments.brightness, 15)
        XCTAssertGreaterThan(engine.session.cancelledInteractiveCount, 0)
        XCTAssertTrue(engine.session.appliedTransforms.contains(where: { $0.forceApply && $0.transform.zoom.mode == .fit && $0.transform.pan.isCentered }))

        await vm.shutdown()
    }

    func testLegacyPreferencesDecodeCleanlyWithTrackpadDefaults() throws {
        let legacyJSON = """
        {"preferredPlaybackSpeed":1.25,"preservePitch":true,"shortSeekInterval":5,"longSeekInterval":30,"defaultVolume":0.8,"rememberVolume":true,"showRemainingTime":true,"autoHideControlsDelay":3,"appearance":"dark","doubleClickTogglesFullscreen":true,"resumePlaybackBehavior":true,"showHoverThumbnails":true}
        """
        let decoded = try JSONDecoder().decode(PlayerPreferences.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.preferredPlaybackSpeed, 1.25)
        XCTAssertEqual(decoded.trackpadGestureMode, .directManipulation)
        XCTAssertEqual(decoded.floatingToolboxLayout, .default)
        XCTAssertTrue(decoded.showShortcutHintsInTooltips)
    }

    @MainActor
    func testHoverPreviewRejectsStaleThumbnailsOnJumpAndExtractsDistinctSlideTimestamps() async throws {
        let dir = try makeTempDir()
        let videoURL = dir.appendingPathComponent("slides_test.mp4")
        try Self.createColoredSlidesMP4(at: videoURL)

        let cacheDir = dir.appendingPathComponent("thumbcache", isDirectory: true)
        let service = TimelineThumbnailService(cacheDirectory: cacheDir)

        let r1 = await service.thumbnail(for: videoURL, at: 1.0, duration: 12.0, mediaIdentityKey: "m1", contentFingerprint: "fp1", fileSizeBytes: 1000)
        let r2 = await service.thumbnail(for: videoURL, at: 7.0, duration: 12.0, mediaIdentityKey: "m1", contentFingerprint: "fp1", fileSizeBytes: 1000)

        guard case let .image(data1, ts1, _, _) = r1,
              case let .image(data2, ts2, _, _) = r2 else {
            XCTFail("Expected extracted slide thumbnails")
            return
        }
        XCTAssertLessThan(abs(ts1 - 1.0), 1.5)
        XCTAssertLessThan(abs(ts2 - 7.0), 1.5)
        XCTAssertNotEqual(data1, data2, "Distinct slides at 1s and 7s must produce distinct thumbnail bytes")

        // Verify drift policy rejects stale hover frame when pointer jumps > maxAcceptableDrift
        let db = try AppDatabase.makeInMemory()
        let engine = RC7MockEngine()
        let vm = PlayerViewModel(engine: engine, database: db)
        let descriptor = MediaDescriptor(url: videoURL, title: "Slides", duration: 12.0)
        try await engine.session.load(media: descriptor)
        vm.setState(PlaybackState(status: .paused, currentTime: 0, duration: 12.0, media: descriptor))

        vm.requestHoverThumbnail(at: 1.0)
        let wait1 = Date().addingTimeInterval(2.5)
        while vm.hoverPreviewThumbnail == nil && Date() < wait1 {
            try? await Task.sleep(for: .milliseconds(30))
        }
        XCTAssertNotNil(vm.hoverPreviewThumbnail)

        // Jump far away (> maxAcceptableDrift): stale 1s thumbnail must be cleared immediately!
        vm.requestHoverThumbnail(at: 9.0)
        XCTAssertNil(vm.hoverPreviewThumbnailTime, "Stale thumbnail time must clear immediately on large jump")

        let wait2 = Date().addingTimeInterval(2.5)
        while vm.hoverPreviewThumbnailTime == nil && Date() < wait2 {
            try? await Task.sleep(for: .milliseconds(30))
        }
        if let updatedTime = vm.hoverPreviewThumbnailTime {
            XCTAssertGreaterThan(updatedTime, 5.0)
        }
        await vm.shutdown()
    }

    private static func createColoredSlidesMP4(at url: URL) throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 320,
            AVVideoHeightKey: 180
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: 320,
                kCVPixelBufferHeightKey as String: 180
            ]
        )
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        let fps: Int32 = 4
        let totalFrames = 48 // 12 seconds: 0-6s Red, 6-12s Blue
        for frame in 0..<totalFrames {
            while !input.isReadyForMoreMediaData {
                Thread.sleep(forTimeInterval: 0.005)
            }
            var pb: CVPixelBuffer?
            CVPixelBufferCreate(kCFAllocatorDefault, 320, 180, kCVPixelFormatType_32BGRA, nil, &pb)
            guard let pixelBuffer = pb else { continue }
            CVPixelBufferLockBaseAddress(pixelBuffer, [])
            if let base = CVPixelBufferGetBaseAddress(pixelBuffer) {
                let ptr = base.assumingMemoryBound(to: UInt8.self)
                let count = CVPixelBufferGetBytesPerRow(pixelBuffer) * 180
                let isFirstHalf = frame < 24
                let b: UInt8 = isFirstHalf ? 20 : 230
                let g: UInt8 = 30
                let r: UInt8 = isFirstHalf ? 230 : 20
                var i = 0
                while i + 3 < count {
                    ptr[i] = b
                    ptr[i + 1] = g
                    ptr[i + 2] = r
                    ptr[i + 3] = 255
                    i += 4
                }
            }
            CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
            let pts = CMTime(value: CMTimeValue(frame), timescale: fps)
            adaptor.append(pixelBuffer, withPresentationTime: pts)
        }
        input.markAsFinished()
        let sem = DispatchSemaphore(value: 0)
        writer.finishWriting { sem.signal() }
        sem.wait()
    }
}
