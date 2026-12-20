import AppKit
import Domain
import Foundation
import MediaServices
import Persistence
import Playback
@testable import PlayerUI
import XCTest

final class RC9InteractionAndLayoutTests: XCTestCase {

    // MARK: - BUG-UI-01, BUG-UI-04, BUG-UI-05: Floating Toolbox Coordinate, Adaptive Width & Clamping

    func testFloatingToolboxAdaptiveWidthNeverExceedsCanvas() {
        let widths: [CGFloat] = [200, 260, 320, 360, 480, 760, 1280, 1920]
        for canvasWidth in widths {
            let resolved = FloatingToolboxLayout.resolvedWidth(
                requested: FloatingToolboxLayout.maxWidth,
                canvasWidth: canvasWidth
            )
            XCTAssertGreaterThan(resolved, 0, "Width must remain positive at canvasWidth=\(canvasWidth)")
            XCTAssertLessThanOrEqual(
                resolved,
                canvasWidth,
                "Toolbox width \(resolved) exceeded canvas width \(canvasWidth)"
            )
        }
    }

    func testFloatingToolboxLiveAndCommitClampingMatchExactlyWithMeasuredHeight() {
        let canvas = CGSize(width: 900, height: 540)
        let measuredSizes = [
            CGSize(width: 640, height: 84),
            CGSize(width: 480, height: 112),
            CGSize(width: 340, height: 128)
        ]

        for boxSize in measuredSizes {
            // Simulate dragging near every corner and edge
            let rawTargets = [
                CGPoint(x: -100, y: -50),
                CGPoint(x: 1200, y: -50),
                CGPoint(x: -100, y: 900),
                CGPoint(x: 1200, y: 900),
                CGPoint(x: 450, y: 270)
            ]
            for raw in rawTargets {
                let liveClamped = FloatingToolboxLayout.clampedPoint(raw, toolboxSize: boxSize, in: canvas)
                var committed = FloatingToolboxLayout.default
                committed.isDocked = false
                committed.width = Double(boxSize.width)
                committed.normalizedCenterX = FloatingToolboxLayout.clampNormalized(Double(liveClamped.x / canvas.width))
                committed.normalizedCenterY = FloatingToolboxLayout.clampNormalized(Double(liveClamped.y / canvas.height))

                let recomputed = FloatingToolboxLayout.clampedCenter(for: committed, toolboxSize: boxSize, in: canvas)
                // Only normalized [0.05, 0.95] clamping can differ if near extreme edge; inside [0.05, 0.95] they must match identically.
                if liveClamped.x >= canvas.width * 0.05 && liveClamped.x <= canvas.width * 0.95 {
                    XCTAssertEqual(liveClamped.x, recomputed.x, accuracy: 0.5)
                }
                if liveClamped.y >= canvas.height * 0.05 && liveClamped.y <= canvas.height * 0.95 {
                    XCTAssertEqual(liveClamped.y, recomputed.y, accuracy: 0.5)
                }

                // Toolbox bounds must never exceed canvas
                XCTAssertGreaterThanOrEqual(recomputed.x - boxSize.width * 0.5, 0)
                XCTAssertLessThanOrEqual(recomputed.x + boxSize.width * 0.5, canvas.width)
                XCTAssertGreaterThanOrEqual(recomputed.y - boxSize.height * 0.5, 0)
                XCTAssertLessThanOrEqual(recomputed.y + boxSize.height * 0.5, canvas.height)
            }
        }
    }

    // MARK: - BUG-UI-02, BUG-UI-06, BUG-UI-07, BUG-UI-08, BUG-UI-10, BUG-UI-14: Visibility Policy

    private func makeState(status: PlaybackStatus, media: MediaDescriptor, duration: TimeInterval) -> PlaybackState {
        var s = PlaybackState()
        s.status = status
        s.media = media
        s.duration = duration
        return s
    }

    @MainActor
    func testExplicitHideControlsAcrossAllPlaybackStatesAndHoverIsolation() async throws {
        let db = try AppDatabase.makeInMemory()
        let session = RC9MockPlaybackSession()
        let engine = RC9MockPlaybackEngine(session: session)
        let vm = PlayerViewModel(engine: engine, database: db)
        _ = await vm.ensureSessionStarted()

        let media = MediaDescriptor(id: UUID(), url: URL(fileURLWithPath: "/tmp/rc9_vis.mp4"), title: "RC9")
        vm.floatingToolboxWindowRect = CGRect(x: 100, y: 20, width: 600, height: 90)

        // Playing state: explicit hide hides chrome & clears floatingToolboxWindowRect
        session.emitState(makeState(status: .playing, media: media, duration: 120))
        await Task.yield()
        XCTAssertEqual(vm.controlsVisibilityState, .visible)
        XCTAssertTrue(vm.shouldShowPlaybackChrome)

        vm.toggleControlsVisibility()
        XCTAssertEqual(vm.controlsVisibilityState, .explicitlyHidden)
        XCTAssertFalse(vm.isControlsVisible)
        XCTAssertFalse(vm.shouldShowPlaybackChrome)
        XCTAssertEqual(vm.floatingToolboxWindowRect, .zero, "BUG-UI-10: Hidden toolbox must clear exclusion rect")

        // Hover movement & stale control hover must NOT undo explicit Hide Controls
        vm.notifyUserHoverActivity()
        vm.setPointerHoveringControls(true)
        XCTAssertEqual(vm.controlsVisibilityState, .explicitlyHidden)
        XCTAssertFalse(vm.shouldShowPlaybackChrome)

        // BUG-UI-07: Pausing / ending / buffering / loading / failed / idle must NOT force chrome visible while explicitly hidden
        for status: PlaybackStatus in [.paused, .buffering, .loading, .ended, .idle, .failed(.commandFailed("x"))] {
            session.emitState(makeState(status: status, media: media, duration: 120))
            for _ in 0..<50 where vm.state.status != status {
                try? await Task.sleep(for: .milliseconds(5))
            }
            XCTAssertFalse(vm.shouldShowPlaybackChrome, "Explicitly hidden chrome leaked in status \(status)")
        }
        vm.setPointerHoveringControls(false)

        // Pressing H again restores controls reliably
        vm.toggleControlsVisibility()
        XCTAssertEqual(vm.controlsVisibilityState, .visible)
        XCTAssertTrue(vm.shouldShowPlaybackChrome)

        // Auto-hidden state still shows controls when paused/ended, hides when playing
        vm.setControlsVisibilityState(.autoHidden)
        session.emitState(makeState(status: .playing, media: media, duration: 120))
        for _ in 0..<50 where vm.state.status != .playing {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(vm.shouldShowPlaybackChrome)

        session.emitState(makeState(status: .paused, media: media, duration: 120))
        for _ in 0..<50 where vm.state.status != .paused {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(vm.shouldShowPlaybackChrome)

        await vm.shutdown()
    }

    @MainActor
    func testAutoHidePredicateIncludesOverlaysAndToolboxManipulation() throws {
        let db = try AppDatabase.makeInMemory()
        let vm = PlayerViewModel(engine: RC9MockPlaybackEngine(session: RC9MockPlaybackSession()), database: db)
        let session = RC9MockPlaybackSession()
        // Populate playing media via state
        let media = MediaDescriptor(id: UUID(), url: URL(fileURLWithPath: "/tmp/rc9_pred.mp4"), title: "RC9")
        vm.setState(makeState(status: .playing, media: media, duration: 60))
        XCTAssertTrue(vm.canAutoHideControls)

        // BUG-UI-14: Shortcuts Guide & Diagnostics must prevent auto-hide
        vm.isShortcutsPresented = true
        XCTAssertFalse(vm.canAutoHideControls)
        vm.isShortcutsPresented = false
        XCTAssertTrue(vm.canAutoHideControls)

        vm.isDiagnosticsPresented = true
        XCTAssertFalse(vm.canAutoHideControls)
        vm.isDiagnosticsPresented = false
        XCTAssertTrue(vm.canAutoHideControls)

        // BUG-UI-08: Dragging or resizing toolbox must pin controls and prevent auto-hide
        vm.setToolboxManipulating(dragging: true)
        XCTAssertFalse(vm.canAutoHideControls)
        vm.setToolboxManipulating(dragging: false, resizing: true)
        XCTAssertFalse(vm.canAutoHideControls)
        vm.setToolboxManipulating(resizing: false)
        XCTAssertTrue(vm.canAutoHideControls)
        _ = session
    }

    // MARK: - BUG-UI-03 & BUG-UI-12: Responsive Tab Bar & Shortcuts Guide

    @MainActor
    func testNativePanelTabBarDensityAdaptsToMeasuredWidth() {
        XCTAssertEqual(NativePanelTabBar<Int>.density(availableWidth: 280, itemCount: 6), .iconOnly)
        XCTAssertEqual(NativePanelTabBar<Int>.density(availableWidth: 340, itemCount: 6), .compact)
        XCTAssertEqual(NativePanelTabBar<Int>.density(availableWidth: 500, itemCount: 6), .full)
        XCTAssertEqual(NativePanelTabBar<Int>.density(availableWidth: 320, itemCount: 4), .full)
    }

    @MainActor
    func testShortcutsOverlaySizeAdaptsToSmallCanvas() {
        let small = ShortcutsGuideOverlayView.resolvedOverlaySize(for: CGSize(width: 380, height: 340))
        XCTAssertLessThanOrEqual(small.width, 380 - 32)
        XCTAssertLessThanOrEqual(small.height, 340 - 32)

        let large = ShortcutsGuideOverlayView.resolvedOverlaySize(for: CGSize(width: 1440, height: 900))
        XCTAssertEqual(large.width, 480)
        XCTAssertEqual(large.height, 460)
    }

    // MARK: - BUG-UI-15: Mini Player Inspector Preservation & Restoration

    @MainActor
    func testMiniPlayerPreservesAndRestoresEveryInspectorKind() throws {
        let db = try AppDatabase.makeInMemory()
        let vm = PlayerViewModel(engine: RC9MockPlaybackEngine(session: RC9MockPlaybackSession()), database: db)

        let inspectors: [PlayerViewModel.InspectorKind] = [.study, .video, .audio, .subtitle, .queue]
        for kind in inspectors {
            vm.toggleInspector(kind)
            XCTAssertEqual(vm.activeInspectorKind, kind)

            vm.toggleMiniPlayer()
            XCTAssertEqual(vm.layoutMode, .miniPlayer)
            XCTAssertNil(vm.activeInspectorKind, "Mini player must hide active inspector \(kind)")

            vm.toggleMiniPlayer()
            XCTAssertEqual(vm.layoutMode, .standard)
            XCTAssertEqual(vm.activeInspectorKind, kind, "Exiting mini player must restore \(kind)")

            // Close before next iteration
            vm.toggleInspector(kind)
            XCTAssertNil(vm.activeInspectorKind)
        }
    }

    // MARK: - BUG-UI-16: Study Workspace Preference Persistence Ordering & Error Recovery

    @MainActor
    func testStudyWorkspacePersistenceCoordinatorOrdersWritesAndHandlesFailure() async throws {
        let db = try AppDatabase.makeInMemory()
        let vm = PlayerViewModel(engine: RC9MockPlaybackEngine(session: RC9MockPlaybackSession()), database: db)
        let dbGen = vm.progressPersistenceCoordinator.gate.currentDatabaseGeneration()

        // 1. Failure injection must keep dirty flag true and surface persistence warning
        struct SimulatedFailure: Error {}
        await vm.studyWorkspacePersistenceCoordinator.setTestWriteHook {
            throw SimulatedFailure()
        }
        let genFail = await vm.studyWorkspacePersistenceCoordinator.nextGeneration()
        var failPrefs = StudyWorkspacePreferences()
        failPrefs.panelWidth = 420
        do {
            _ = try await vm.studyWorkspacePersistenceCoordinator.save(failPrefs, generation: genFail, dbGeneration: dbGen, database: db)
            XCTFail("Expected simulated failure")
        } catch {
            // Expected
        }

        // 2. Clear hook; supersede gen1 with gen2 so gen1 cannot overwrite gen2
        await vm.studyWorkspacePersistenceCoordinator.setTestWriteHook(nil)
        let gen1 = await vm.studyWorkspacePersistenceCoordinator.nextGeneration()
        let gen2 = await vm.studyWorkspacePersistenceCoordinator.nextGeneration()

        var prefs1 = StudyWorkspacePreferences()
        prefs1.panelWidth = 350
        var prefs2 = StudyWorkspacePreferences()
        prefs2.panelWidth = 510
        prefs2.selectedTabRaw = StudyWorkspaceTab.transcript.rawValue

        let wrote1 = try await vm.studyWorkspacePersistenceCoordinator.save(prefs1, generation: gen1, dbGeneration: dbGen, database: db)
        XCTAssertFalse(wrote1, "Superseded generation 1 must be skipped")
        let wrote2 = try await vm.studyWorkspacePersistenceCoordinator.save(prefs2, generation: gen2, dbGeneration: dbGen, database: db)
        XCTAssertTrue(wrote2, "Latest generation 2 must commit")

        let loaded = try db.loadStudyWorkspacePreferences()
        XCTAssertEqual(loaded.panelWidth, 510, accuracy: 0.5)
        XCTAssertEqual(loaded.selectedTabRaw, StudyWorkspaceTab.transcript.rawValue)

        // 3. Shutdown synchronous flush persists latest debounced panel width
        vm.studyWorkspacePreferences.panelWidth = 468
        vm.scheduleSaveStudyWorkspacePreferences()
        XCTAssertTrue(vm.isStudyWorkspacePrefsDirty)
        await vm.shutdown()
        XCTAssertFalse(vm.isStudyWorkspacePrefsDirty)
        let reloaded = try db.loadStudyWorkspacePreferences()
        XCTAssertEqual(reloaded.panelWidth, 468, accuracy: 0.5)
    }

    @MainActor
    func testM4AAudioExtensionDiscoveryAndAudioOnlyPreviewHandling() async throws {
        XCTAssertTrue(MediaLibraryScanner.supportedAudioExtensions.contains("m4a"))
        XCTAssertTrue(MediaLibraryScanner.supportedMediaExtensions.contains("m4a"))

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rc9_m4a_scan_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let m4aURL = tempDir.appendingPathComponent("lecture_recording.m4a")
        try Data([0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70]).write(to: m4aURL)

        let scanner = MediaLibraryScanner()
        let collected = RC9CollectorBox<ScannedMediaCandidate>()
        let result = try await scanner.scanFolder(url: tempDir, isRecursive: false) { batch, _ in
            await collected.append(contentsOf: batch)
        }
        let discovered = await collected.items
        XCTAssertEqual(result.scannedFiles, 1)
        XCTAssertEqual(discovered.map { $0.url.lastPathComponent }, ["lecture_recording.m4a"])

        let db = try AppDatabase.makeInMemory()
        let session = RC9MockPlaybackSession()
        let vm = PlayerViewModel(engine: RC9MockPlaybackEngine(session: session), database: db)
        let m4aDescriptor = MediaDescriptor(url: m4aURL, title: "Lecture Recording", duration: 120.0)
        vm.setState(PlaybackState(status: .playing, currentTime: 10.0, duration: 120.0, media: m4aDescriptor))

        XCTAssertTrue(vm.isAudioOnlyMedia)
        vm.requestHoverThumbnail(at: 30.0)
        XCTAssertFalse(vm.isHoverThumbnailLoading, "Audio-only media must never show a hover thumbnail loading spinner")
        XCTAssertNil(vm.hoverPreviewThumbnail)
        await vm.shutdown()
    }

    @MainActor
    func testStoryboardPrewarmProvidesInstantZeroLatencyHoverPreview() async throws {
        let fixtureURL = URL(fileURLWithPath: "/Users/tst/Desktop/Data/5th year/مذاكرة ع الرايق /MacVideoPlayer/Spike/TestCorpus/sample_h264_aac.mp4")
        guard FileManager.default.fileExists(atPath: fixtureURL.path) else {
            throw XCTSkip("Test corpus sample_h264_aac.mp4 unavailable")
        }

        let cacheDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rc9_prewarm_cache_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: cacheDir) }

        let service = TimelineThumbnailService(cacheDirectory: cacheDir)
        let emittedCollector = RC9CollectorBox<(TimeInterval, Data)>()
        await service.prewarmStoryboard(
            for: fixtureURL,
            duration: 5.0,
            mediaIdentityKey: "prewarm-test",
            contentFingerprint: "fp-prewarm",
            fileSizeBytes: 12345,
            frameCount: 12
        ) { ts, data in
            await emittedCollector.append((ts, data))
        }
        let emittedFrames = await emittedCollector.items
        XCTAssertGreaterThanOrEqual(emittedFrames.count, 4, "Storyboard prewarm should extract multiple frames across the video")

        let db = try AppDatabase.makeInMemory()
        let session = RC9MockPlaybackSession()
        let vm = PlayerViewModel(engine: RC9MockPlaybackEngine(session: session), database: db)
        let descriptor = MediaDescriptor(url: fixtureURL, title: "Sample", duration: 5.0)
        vm.setState(PlaybackState(status: .paused, currentTime: 0, duration: 5.0, media: descriptor))
        vm.startTimelineThumbnailPrewarmIfNeeded()

        let deadline = Date().addingTimeInterval(3.0)
        while vm.prewarmedThumbnails.count < 4 && Date() < deadline {
            try? await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertGreaterThanOrEqual(vm.prewarmedThumbnails.count, 4)

        // Hovering must now resolve synchronously in 0ms with no loading spinner.
        vm.requestHoverThumbnail(at: 2.5)
        XCTAssertNotNil(vm.hoverPreviewThumbnail)
        XCTAssertFalse(vm.isHoverThumbnailLoading)
        await vm.shutdown()
    }

    @MainActor
    func testEscapeDismissesModalOverlaysBeforeFullscreenAndBlocksAutoHide() async throws {
        let db = try AppDatabase.makeInMemory()
        let session = RC9MockPlaybackSession()
        let vm = PlayerViewModel(engine: RC9MockPlaybackEngine(session: session), database: db)
        let media = MediaDescriptor(url: URL(fileURLWithPath: "/tmp/rc9_modal.mp4"), title: "Modal Test", duration: 60)
        vm.setState(PlaybackState(status: .playing, currentTime: 5, duration: 60, media: media))

        vm.isLibraryPresented = true
        XCTAssertFalse(vm.canAutoHideControls, "Library modal must block auto-hide")
        vm.handleEscape(isWindowFullscreen: true)
        XCTAssertFalse(vm.isLibraryPresented, "Escape must dismiss Library overlay")

        vm.isOpenURLSheetPresented = true
        XCTAssertFalse(vm.canAutoHideControls, "Open URL modal must block auto-hide")
        vm.handleEscape(isWindowFullscreen: true)
        XCTAssertFalse(vm.isOpenURLSheetPresented)

        vm.isDiagnosticsPresented = true
        vm.handleEscape(isWindowFullscreen: true)
        XCTAssertFalse(vm.isDiagnosticsPresented)

        vm.isBlindReviewPresented = true
        vm.handleEscape(isWindowFullscreen: true)
        XCTAssertFalse(vm.isBlindReviewPresented)

        await vm.shutdown()
    }

    func testAudioOutputDeviceListPrefersAVFoundationOverCoreAudioForSameUID() {
        let json = """
        [
          {"name":"auto","description":"Autoselect device"},
          {"name":"coreaudio/BuiltInSpeakerDevice","description":"MacBook Air Speakers"},
          {"name":"avfoundation/BuiltInSpeakerDevice","description":"MacBook Air Speakers"},
          {"name":"coreaudio/AA-BB-CC-DD-EE-FF:output","description":"AirPods Pro"},
          {"name":"avfoundation/AA-BB-CC-DD-EE-FF:output","description":"AirPods Pro"}
        ]
        """
        let devices = AudioOutputDevice.parseMpvDeviceListJSON(json)
        XCTAssertEqual(devices.count, 3, "Should deduplicate matching UIDs to auto + speakers + AirPods")
        XCTAssertTrue(devices.contains(where: { $0.id == "auto" && $0.isAuto }))
        XCTAssertTrue(devices.contains(where: { $0.id == "avfoundation/BuiltInSpeakerDevice" && $0.backend == "avfoundation" }))
        XCTAssertTrue(devices.contains(where: { $0.id == "avfoundation/AA-BB-CC-DD-EE-FF:output" && $0.displayName == "AirPods Pro" }))
        XCTAssertFalse(devices.contains(where: { $0.id.hasPrefix("coreaudio/") }))
    }

    @MainActor
    func testStudyNotebookAutoDiscoveryAndModeSwitchingAndSeek() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("mvp_nb_test_\(UUID().uuidString)", isDirectory: true)
        let sourceDir = root.appendingPathComponent("02_Rheumatoloy_RA_2_production/source", isDirectory: true)
        let engineDir = root.appendingPathComponent("02_Rheumatology_RA2_SLE_Visual_Engine", isDirectory: true)
        try fm.createDirectory(at: sourceDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: engineDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let mediaURL = sourceDir.appendingPathComponent("02_Rheumatoloy_RA_2_.hd.m4a")
        let nbURL = engineDir.appendingPathComponent("02_Rheumatology_RA2_SLE_Interactive_Notebook.html")
        try Data("stub".utf8).write(to: mediaURL)
        try Data("<html><body>Notebook</body></html>".utf8).write(to: nbURL)

        let discovered = PlayerViewModel.discoverMatchingNotebookURL(for: mediaURL)
        XCTAssertEqual(discovered?.standardizedFileURL, nbURL.standardizedFileURL)

        let db = try AppDatabase.makeInMemory()
        let session = RC9MockPlaybackSession()
        let vm = PlayerViewModel(engine: RC9MockPlaybackEngine(session: session), database: db)
        let descriptor = MediaDescriptor(url: mediaURL, title: "RA2", duration: 6600)
        vm.setState(PlaybackState(status: .paused, currentTime: 0, duration: 6600, media: descriptor))

        vm.resolveNotebookForMedia(url: mediaURL, mediaKey: nil)
        XCTAssertEqual(vm.activeNotebookURL?.standardizedFileURL, nbURL.standardizedFileURL)

        vm.toggleNotebookFullWindow()
        XCTAssertTrue(vm.isNotebookFullWindow)
        vm.showNotebookInSidebar()
        XCTAssertFalse(vm.isNotebookFullWindow)
        XCTAssertTrue(vm.isStudyModePresented)
        XCTAssertEqual(vm.studyWorkspacePreferences.selectedTabRaw, StudyWorkspaceTab.notebook.rawValue)

        _ = await vm.ensureSessionStarted()
        await vm.seekFromNotebook(seconds: 529)
        let deadline = Date().addingTimeInterval(1.0)
        while session.lastSeekTarget == nil && Date() < deadline {
            try? await Task.sleep(for: .milliseconds(15))
        }
        XCTAssertEqual(session.lastSeekTarget ?? -1, 529, accuracy: 0.001)
        await vm.shutdown()
    }

    @MainActor
    func testTheaterModePreservesUserAppearanceAndHidesStateCleanly() async throws {
        let db = try AppDatabase.makeInMemory()
        let session = RC9MockPlaybackSession()
        let vm = PlayerViewModel(engine: RC9MockPlaybackEngine(session: session), database: db)
        vm.updatePreferences { $0.appearance = .light }

        vm.toggleTheaterMode()
        XCTAssertEqual(vm.layoutMode, .theater)
        XCTAssertEqual(vm.preferences.appearance, .light, "Theater mode must not permanently mutate user appearance preference")

        vm.toggleTheaterMode()
        XCTAssertEqual(vm.layoutMode, .standard)
        XCTAssertEqual(vm.preferences.appearance, .light, "Exiting Theater mode must preserve user's Light appearance")

        vm.updatePreferences { $0.appearance = .system }
        vm.toggleTheaterMode()
        XCTAssertEqual(vm.layoutMode, .theater)
        vm.toggleTheaterMode()
        XCTAssertEqual(vm.layoutMode, .standard)
        XCTAssertEqual(vm.preferences.appearance, .system)

        vm.setControlsVisibilityState(.explicitlyHidden)
        XCTAssertEqual(vm.controlsVisibilityState, .explicitlyHidden)
        await vm.shutdown()
    }

    @MainActor
    func testExplicitHideControlsRemainsHiddenDuringOtherPlaybackShortcutsUntilToggledWithH() async throws {
        let db = try AppDatabase.makeInMemory()
        let session = RC9MockPlaybackSession()
        let vm = PlayerViewModel(engine: RC9MockPlaybackEngine(session: session), database: db)
        let media = MediaDescriptor(url: URL(fileURLWithPath: "/tmp/rc9_hide_lock.mp4"), title: "Hide Lock", duration: 120)
        _ = await vm.ensureSessionStarted()
        vm.setState(PlaybackState(status: .playing, currentTime: 10, duration: 120, media: media))

        vm.toggleControlsVisibility()
        XCTAssertEqual(vm.controlsVisibilityState, .explicitlyHidden)

        // Pressing other shortcuts / commands must execute while keeping Hide active.
        vm.notifyUserActivity(showControls: true)
        XCTAssertEqual(vm.controlsVisibilityState, .explicitlyHidden)
        await vm.togglePlayPause()
        XCTAssertEqual(vm.controlsVisibilityState, .explicitlyHidden)
        await vm.seekShort(forward: true)
        XCTAssertEqual(vm.controlsVisibilityState, .explicitlyHidden)
        await vm.setVolume(0.5)
        XCTAssertEqual(vm.controlsVisibilityState, .explicitlyHidden)

        // Only toggling H again restores controls.
        vm.toggleControlsVisibility()
        XCTAssertEqual(vm.controlsVisibilityState, .visible)
        await vm.shutdown()
    }

    @MainActor
    func testCanonicalKeyCodeMapsArabicKeyboardLayoutToSameShortcuts() async throws {
        // Physical ANSI keyCodes produce canonical English keys even when charactersIgnoringModifiers is Arabic.
        XCTAssertEqual(CustomShortcutBinding.canonicalKey(forKeyCode: 4, fallbackCharacters: "ا"), "h")
        XCTAssertEqual(CustomShortcutBinding.canonicalKey(forKeyCode: 2, fallbackCharacters: "ي"), "d")
        XCTAssertEqual(CustomShortcutBinding.canonicalKey(forKeyCode: 45, fallbackCharacters: "ى"), "n")
        XCTAssertEqual(CustomShortcutBinding.canonicalKey(forKeyCode: 46, fallbackCharacters: "ة"), "m")
        XCTAssertEqual(CustomShortcutBinding.canonicalKey(forKeyCode: 14, fallbackCharacters: "ث"), "e")
        XCTAssertEqual(CustomShortcutBinding.canonicalKey(forKeyCode: 49, fallbackCharacters: " "), "Space")

        let db = try AppDatabase.makeInMemory()
        let session = RC9MockPlaybackSession()
        let vm = PlayerViewModel(engine: RC9MockPlaybackEngine(session: session), database: db)
        XCTAssertEqual(vm.resolveShortcutAction(key: "h", modifiers: []), .toggleControlsVisibility)
        XCTAssertEqual(vm.resolveShortcutAction(key: "d", modifiers: []), .toggleSyncDelay)
        XCTAssertEqual(vm.resolveShortcutAction(key: "n", modifiers: []), .toggleNotebookFullWindow)
        await vm.shutdown()
    }

    @MainActor
    func testNotebookHighlightPersistenceRoundTripAndClear() async throws {
        let db = try AppDatabase.makeInMemory()
        let session = RC9MockPlaybackSession()
        let vm = PlayerViewModel(engine: RC9MockPlaybackEngine(session: session), database: db)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("mvp_hl_test_\(UUID().uuidString).html")
        defer { vm.clearNotebookHighlights(for: url) }

        XCTAssertEqual(vm.loadNotebookHighlightsJSON(for: url), "[]")
        let sampleJSON = "[{\"id\":\"hl_1\",\"start\":10,\"end\":28,\"color\":\"yellow\"}]"
        vm.saveNotebookHighlightsJSON(sampleJSON, for: url)
        XCTAssertEqual(vm.loadNotebookHighlightsJSON(for: url), sampleJSON)

        let beforeToken = vm.notebookHighlightsClearToken
        vm.clearNotebookHighlights(for: url)
        XCTAssertEqual(vm.loadNotebookHighlightsJSON(for: url), "[]")
        XCTAssertEqual(vm.notebookHighlightsClearToken, beforeToken + 1)
        await vm.shutdown()
    }
}

// MARK: - Isolated RC9 Test Doubles

private final class RC9MockPlaybackEngine: PlaybackEngine, @unchecked Sendable {
    let engineIdentifier = "rc9-mock"
    let session: RC9MockPlaybackSession
    init(session: RC9MockPlaybackSession) { self.session = session }
    func makeSession() async throws -> any PlaybackSession { session }
}

private final class RC9MockPlaybackSession: PlaybackSession, @unchecked Sendable {
    let stateStream: AsyncStream<PlaybackState>
    let eventStream: AsyncStream<PlaybackEvent>
    let capabilitiesStream: AsyncStream<PlaybackCapabilities>
    private let sCont: AsyncStream<PlaybackState>.Continuation
    private let eCont: AsyncStream<PlaybackEvent>.Continuation
    private let cCont: AsyncStream<PlaybackCapabilities>.Continuation
    private var state = PlaybackState()
    var activeMediaGeneration: UInt64 = 0
    var lastSeekTarget: TimeInterval?

    init() {
        var s: AsyncStream<PlaybackState>.Continuation!
        stateStream = AsyncStream { s = $0 }
        sCont = s
        var e: AsyncStream<PlaybackEvent>.Continuation!
        eventStream = AsyncStream { e = $0 }
        eCont = e
        var c: AsyncStream<PlaybackCapabilities>.Continuation!
        capabilitiesStream = AsyncStream { c = $0 }
        cCont = c
    }

    func emitState(_ newState: PlaybackState) {
        state = newState
        sCont.yield(newState)
    }

    @MainActor func makeRenderHost() -> any VideoRenderHost { RC9DummyRenderHost() }
    func setActiveMediaGeneration(_ generation: UInt64) { activeMediaGeneration = generation }
    func load(media: MediaDescriptor) async throws { try await load(media: media, generation: activeMediaGeneration) }
    func load(media: MediaDescriptor, generation: UInt64) async throws {
        state.media = media
        state.mediaGeneration = generation
        state.status = .playing
        sCont.yield(state)
    }
    func unload() async {}
    func shutdown() async { sCont.finish(); eCont.finish(); cCont.finish() }
    func play() async throws {}
    func pause() async throws {}
    func stop() async throws {}
    func togglePlayPause() async throws {}
    func seek(to seconds: TimeInterval, mode: SeekMode) async throws {
        lastSeekTarget = seconds
    }
    func stepFrameForward() async throws {}
    func stepFrameBackward() async throws {}
    func setPlaybackRate(_ rate: Double) async throws {}
    func setPitchPreservation(_ enabled: Bool) async throws {}
    func setVolume(_ normalized: Double) async throws {}
    func setMuted(_ muted: Bool) async throws {}
    func selectAudioTrack(_ id: TrackID?) async throws {}
    func selectSubtitleTrack(_ id: TrackID?, slot: SubtitleSlot) async throws {}
    func setSubtitlesVisible(_ visible: Bool) async throws {}
    func loadExternalSubtitle(url: URL, selectImmediately: Bool) async throws -> TrackID { TrackID(1) }
    func removeExternalSubtitle(_ id: TrackID) async throws {}
    func setAudioDelay(_ seconds: TimeInterval) async throws {}
    func setSubtitleDelay(_ seconds: TimeInterval) async throws {}
    func applySubtitleStyle(_ style: SubtitleStyle) async throws {}
    func setSecondarySubtitlePosition(_ percent: Int) async throws {}
    func applyVideoTransform(_ transform: VideoTransformState, canvasAspectRatio: Double?) async throws {}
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
    func currentState() async -> PlaybackState { state }
    func currentDiagnostics() async -> PlaybackDiagnostic { PlaybackDiagnostic() }
    func waitUntilSeekSettled(timeout: TimeInterval) async -> Bool { true }
    func renderTelemetrySnapshot() async -> RenderTelemetrySnapshot {
        RenderTelemetrySnapshot(
            renderedFrameCount: 0,
            firstDecodedUptimeNs: nil,
            firstRenderedUptimeNs: nil,
            mediaLoadStartUptimeNs: nil,
            framePacingP50Ms: 0,
            framePacingP95Ms: 0,
            framePacingMaxMs: 0
        )
    }
    func play(generation: UInt64) async throws {}
    func pause(generation: UInt64) async throws {}
    func stop(generation: UInt64) async throws {}
    func seek(to seconds: TimeInterval, mode: SeekMode, generation: UInt64) async throws {
        lastSeekTarget = seconds
    }
    func stepFrameForward(generation: UInt64) async throws {}
    func stepFrameBackward(generation: UInt64) async throws {}
    func setPlaybackRate(_ rate: Double, generation: UInt64) async throws {}
    func setPitchPreservation(_ enabled: Bool, generation: UInt64) async throws {}
    func setVolume(_ normalized: Double, generation: UInt64) async throws {}
    func setMuted(_ muted: Bool, generation: UInt64) async throws {}
    func selectAudioTrack(_ id: TrackID?, generation: UInt64) async throws {}
    func selectSubtitleTrack(_ id: TrackID?, slot: SubtitleSlot, generation: UInt64) async throws {}
    func setSubtitlesVisible(_ visible: Bool, generation: UInt64) async throws {}
    func loadExternalSubtitle(url: URL, selectImmediately: Bool, generation: UInt64) async throws -> TrackID { TrackID(1) }
    func removeExternalSubtitle(_ id: TrackID, generation: UInt64) async throws {}
    func setAudioDelay(_ seconds: TimeInterval, generation: UInt64) async throws {}
    func setSubtitleDelay(_ seconds: TimeInterval, generation: UInt64) async throws {}
    func applySubtitleStyle(_ style: SubtitleStyle, generation: UInt64) async throws {}
    func setSecondarySubtitlePosition(_ percent: Int, generation: UInt64) async throws {}
    func applyVideoTransform(_ transform: VideoTransformState, canvasAspectRatio: Double?, generation: UInt64) async throws {}
    func applyVideoAdjustments(_ adjustments: VideoAdjustmentState, generation: UInt64) async throws {}
    func applyAudioProcessing(_ processing: AudioProcessingState, generation: UInt64) async throws {}
    func setAudioOutputDevice(_ deviceID: String, generation: UInt64) async throws {}
    func restoreDefaultTrackSelection(generation: UInt64) async throws {}
    func setABLoop(a: TimeInterval?, b: TimeInterval?, generation: UInt64) async throws {}
    func applyVideoTransform(_ transform: VideoTransformState, canvasAspectRatio: Double?, generation: UInt64, forceApply: Bool) async throws {}
    func submitInteractiveVideoTransform(_ transform: VideoTransformState, canvasAspectRatio: Double?, generation: UInt64) {}
    func cancelPendingInteractiveTransform() {}
}

@MainActor
private final class RC9DummyRenderHost: NSView, VideoRenderHost {
    var hostView: NSView { self }
}

private actor RC9CollectorBox<Element: Sendable> {
    private(set) var items: [Element] = []
    func append(_ element: Element) { items.append(element) }
    func append(contentsOf newElements: [Element]) { items.append(contentsOf: newElements) }
}
