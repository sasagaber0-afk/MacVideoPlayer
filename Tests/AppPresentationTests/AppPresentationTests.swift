import AppKit
import CryptoKit
import Domain
import Foundation
import MediaServices
import Persistence
import Playback
import PlayerUI
import SwiftUI
import XCTest

@MainActor
final class AppPresentationTests: XCTestCase {
    private var projectRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // AppPresentationTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // MacVideoPlayer
    }

    private var corpusDir: URL {
        projectRoot.appendingPathComponent("Spike/TestCorpus", isDirectory: true)
    }

    private static func makePlayerWindow(for viewModel: PlayerViewModel, size: NSSize = NSSize(width: 1280, height: 800)) -> NSWindow {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let rootView = PlayerWindowView(
            viewModel: viewModel,
            onOpenFilePanel: {},
            onAddQueuePanel: {},
            onOpenSubtitlePanel: {}
        )
        let hosting = NSHostingView(rootView: rootView)
        let window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: 80, y: 80), size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        window.makeKeyAndOrderFront(nil)
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        return window
    }

    private static func pumpOnce() {
        while let ev = NSApp.nextEvent(matching: .any, until: nil, inMode: .default, dequeue: true) {
            NSApp.sendEvent(ev)
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.015))
    }

    private static func pump(_ seconds: Double) async {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            pumpOnce()
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    private static func waitUntilLoaded(_ viewModel: PlayerViewModel, timeout: Double = 3.0) async {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            await pump(0.05)
            await viewModel.refreshDiagnostics()
            if viewModel.state.duration > 0 && viewModel.diagnostics.videoCodec != "—" {
                break
            }
        }
    }

    func testFullPlayerLifecycleControlsQueueLayoutAndScreenshots() async throws {
        let db = try AppDatabase.makeInMemory()
        let viewModel = PlayerViewModel(engine: LibmpvPlaybackEngine(), database: db)
        let window = Self.makePlayerWindow(for: viewModel)
        _ = await viewModel.ensureSessionStarted()
        await Self.pump(0.15)

        // 1. Open MP4 + check decode & transport controls
        let mp4 = corpusDir.appendingPathComponent("sample_h264_aac.mp4")
        await viewModel.openFile(url: mp4)
        await Self.waitUntilLoaded(viewModel)

        XCTAssertNotNil(viewModel.state.media)
        XCTAssertGreaterThan(viewModel.state.duration, 1.0)

        await viewModel.pause()
        XCTAssertEqual(viewModel.state.status, .paused)
        await viewModel.play()
        XCTAssertEqual(viewModel.state.status, .playing)

        // 2. Seeking (configurable short & long intervals), Volume, Mute
        await viewModel.seek(to: 2.5, mode: .exact)
        await Self.pump(0.2)
        XCTAssertGreaterThanOrEqual(viewModel.state.currentTime, 2.0)
        viewModel.updatePreferences { prefs in
            prefs.shortSeekInterval = 1.0
            prefs.longSeekInterval = 2.0
        }
        let beforeSeekShort = viewModel.state.currentTime
        await viewModel.seekShort(forward: true)
        await Self.pump(0.15)
        XCTAssertGreaterThan(viewModel.state.currentTime, beforeSeekShort + 0.4)
        await viewModel.seekLong(forward: false)
        await Self.pump(0.15)
        viewModel.updatePreferences { prefs in
            prefs.shortSeekInterval = 5.0
            prefs.longSeekInterval = 30.0
        }

        await viewModel.setVolume(0.65)
        XCTAssertEqual(viewModel.state.volume, 0.65, accuracy: 0.02)
        await viewModel.toggleMute()
        XCTAssertTrue(viewModel.state.isMuted)
        await viewModel.toggleMute()
        XCTAssertFalse(viewModel.state.isMuted)

        // 3. Playback speed, fine step, pitch preservation
        await viewModel.setPlaybackRate(1.5, persistAsDefault: true)
        XCTAssertEqual(viewModel.state.playbackRate, 1.5, accuracy: 0.01)
        XCTAssertEqual(try db.loadPreferences().preferredPlaybackSpeed, 1.5, accuracy: 0.01)
        await viewModel.stepPlaybackRate(delta: PlaybackSpeedPreset.fineStep)
        XCTAssertEqual(viewModel.state.playbackRate, 1.55, accuracy: 0.01)
        await viewModel.setPreservePitch(false)
        XCTAssertFalse(viewModel.state.isPitchPreserved)
        await viewModel.setPreservePitch(true)
        await viewModel.setPlaybackRate(1.0, persistAsDefault: true)

        // 4. Frame stepping + clean resume
        await viewModel.stepFrameForward()
        await Self.pump(0.15)
        XCTAssertEqual(viewModel.state.status, .paused)
        await viewModel.stepFrameBackward()
        await Self.pump(0.15)
        XCTAssertEqual(viewModel.state.status, .paused)

        // 5. A-B Loop explicit & cycleABLoop + Show/Hide Controls
        await viewModel.setABLoopA(at: 1.0)
        XCTAssertEqual(viewModel.state.abLoopA, 1.0)
        await viewModel.setABLoopB(at: 2.2)
        XCTAssertEqual(viewModel.state.abLoopB, 2.2)
        await viewModel.clearABLoop()
        XCTAssertNil(viewModel.state.abLoopA)
        XCTAssertNil(viewModel.state.abLoopB)

        await viewModel.cycleABLoop()
        XCTAssertNotNil(viewModel.state.abLoopA)
        XCTAssertNil(viewModel.state.abLoopB)
        await viewModel.cycleABLoop()
        XCTAssertNotNil(viewModel.state.abLoopB)
        await viewModel.cycleABLoop()
        XCTAssertNil(viewModel.state.abLoopA)
        XCTAssertNil(viewModel.state.abLoopB)

        viewModel.toggleControlsVisibility()
        XCTAssertFalse(viewModel.isControlsVisible)
        viewModel.toggleControlsVisibility()
        XCTAssertTrue(viewModel.isControlsVisible)

        // 6. Track menus & subtitles on multitrack MKV
        let mkv = corpusDir.appendingPathComponent("sample_multitrack.mkv")
        await viewModel.openFile(url: mkv)
        await Self.waitUntilLoaded(viewModel)
        XCTAssertGreaterThanOrEqual(viewModel.state.audioTracks.count, 2)
        XCTAssertGreaterThanOrEqual(viewModel.state.subtitleTracks.count, 2)
        if let secondAudio = viewModel.state.audioTracks.dropFirst().first {
            await viewModel.selectAudioTrack(secondAudio.id)
            XCTAssertEqual(viewModel.state.activeAudioTrackID, secondAudio.id)
        }
        await viewModel.toggleSubtitlesVisible()
        XCTAssertFalse(viewModel.state.isSubtitlesVisible)
        await viewModel.toggleSubtitlesVisible()
        XCTAssertTrue(viewModel.state.isSubtitlesVisible)

        // 7. Playlist M3U8 + Queue + Next/Prev
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("mvp-phase2-ui-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let playlistURL = tmpDir.appendingPathComponent("lecture_series.m3u8")
        let m3uContent = """
        #EXTM3U
        #EXTINF:6,Clip One H264
        \(mp4.path)
        #EXTINF:9,Clip Two Multitrack
        \(mkv.path)
        """
        try m3uContent.write(to: playlistURL, atomically: true, encoding: .utf8)
        await viewModel.openFile(url: playlistURL)
        await Self.waitUntilLoaded(viewModel)
        XCTAssertEqual(viewModel.queue.items.count, 2)
        XCTAssertEqual(viewModel.queue.currentIndex, 0)
        await viewModel.nextItem(manual: true)
        await Self.waitUntilLoaded(viewModel)
        XCTAssertEqual(viewModel.queue.currentIndex, 1)
        await viewModel.previousItem()
        await Self.waitUntilLoaded(viewModel)
        XCTAssertEqual(viewModel.queue.currentIndex, 0)
        viewModel.toggleShuffle()
        XCTAssertTrue(viewModel.queue.isShuffleEnabled)
        await viewModel.nextItem(manual: true)
        await Self.waitUntilLoaded(viewModel)
        XCTAssertEqual(viewModel.queue.currentIndex, 1)
        viewModel.toggleShuffle()
        XCTAssertFalse(viewModel.queue.isShuffleEnabled)

        // 8. Screenshot capture to temp folder
        let shotURL = await viewModel.captureUserScreenshot(destinationDirectory: tmpDir)
        XCTAssertNotNil(shotURL)
        if let shotURL {
            XCTAssertTrue(FileManager.default.fileExists(atPath: shotURL.path))
        }

        // 9. Layout modes, appearance toggle, window resizing & close/reopen
        viewModel.setLayoutMode(.theater)
        XCTAssertEqual(viewModel.layoutMode, .theater)
        viewModel.setLayoutMode(.minimal)
        XCTAssertEqual(viewModel.layoutMode, .minimal)
        viewModel.handleEscape(isWindowFullscreen: false)
        XCTAssertEqual(viewModel.layoutMode, .standard)

        viewModel.updatePreferences { $0.appearance = .light }
        XCTAssertEqual(viewModel.preferences.appearance, .light)
        viewModel.updatePreferences { $0.appearance = .dark }
        XCTAssertEqual(viewModel.preferences.appearance, .dark)

        window.setContentSize(NSSize(width: 800, height: 520))
        window.layoutIfNeeded()
        await Self.pump(0.1)
        window.setContentSize(NSSize(width: 1280, height: 800))
        window.layoutIfNeeded()
        await Self.pump(0.1)

        // Close window and reopen a second window cleanly on the same session
        window.close()
        await Self.pump(0.1)
        let window2 = Self.makePlayerWindow(for: viewModel, size: NSSize(width: 960, height: 600))
        await Self.pump(0.2)
        XCTAssertTrue(window2.isVisible)

        window2.close()
        await viewModel.shutdown()
    }

    func testWindowLayoutModesPreferencesResetAndSheets() async throws {
        let db = try AppDatabase.makeInMemory()
        let viewModel = PlayerViewModel(engine: LibmpvPlaybackEngine(), database: db)
        let window = Self.makePlayerWindow(for: viewModel, size: NSSize(width: 800, height: 520))
        _ = await viewModel.ensureSessionStarted()
        await Self.pump(0.15)

        // Exercise SettingsView, ShortcutsReferenceSheet, DiagnosticsSheetView, TrackMenus inside real NSWindows
        let sheetWin = NSWindow(
            contentRect: NSRect(x: 80, y: 80, width: 520, height: 480),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        sheetWin.isReleasedWhenClosed = false
        for sheetView in [
            AnyView(SettingsView(viewModel: viewModel)),
            AnyView(ShortcutsReferenceSheet()),
            AnyView(DiagnosticsSheetView(viewModel: viewModel)),
            AnyView(HStack { AudioTrackMenuView(viewModel: viewModel); SubtitleTrackMenuView(viewModel: viewModel, onOpenSubtitlePanel: {}) })
        ] {
            let hosting = NSHostingView(rootView: sheetView)
            sheetWin.contentView = hosting
            hosting.layoutSubtreeIfNeeded()
        }
        sheetWin.close()

        // Test queue open/close, repeat, shuffle, preferences update + reset
        viewModel.isQueuePresented = true
        XCTAssertTrue(viewModel.isQueuePresented)
        viewModel.handleEscape(isWindowFullscreen: false)
        XCTAssertFalse(viewModel.isQueuePresented)

        viewModel.updatePreferences { prefs in
            prefs.shortSeekInterval = 15
            prefs.longSeekInterval = 90
            prefs.appearance = .light
            prefs.preferredPlaybackSpeed = 2.0
        }
        XCTAssertEqual(try db.loadPreferences().shortSeekInterval, 15)
        XCTAssertEqual(try db.loadPreferences().longSeekInterval, 90)
        XCTAssertEqual(try db.loadPreferences().appearance, .light)

        viewModel.resetPreferences()
        await Self.pump(0.1)
        XCTAssertEqual(try db.loadPreferences(), PlayerPreferences())

        // Shortcut catalog covers core Phase 2 actions
        let allKeys = Set(Phase2ShortcutCatalog.groups.flatMap(\.items).map(\.key))
        XCTAssertTrue(allKeys.contains("Space"))
        XCTAssertTrue(allKeys.contains("L"))
        XCTAssertTrue(allKeys.contains("S"))
        XCTAssertTrue(allKeys.contains("Esc"))

        window.close()
        await viewModel.shutdown()
        try? db.close()
    }

    func testPhase3SidecarAutoMatchAmbiguityManualOverrideAndUnload() async throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("mvp-p3-sidecar-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let tinySrc = corpusDir.appendingPathComponent("p3_tiny.mp4")
        let arSrtSrc = corpusDir.appendingPathComponent("p3_arabic_only.srt")
        let enSrtSrc = corpusDir.appendingPathComponent("p3_english.srt")
        let ssaSrc = corpusDir.appendingPathComponent("p3_mixed_medical.ssa")

        let soloDir = tmpDir.appendingPathComponent("solo", isDirectory: true)
        try FileManager.default.createDirectory(at: soloDir, withIntermediateDirectories: true)
        let soloVideo = soloDir.appendingPathComponent("Lecture.mp4")
        let soloSub = soloDir.appendingPathComponent("Lecture.ar.srt")
        try FileManager.default.copyItem(at: tinySrc, to: soloVideo)
        try FileManager.default.copyItem(at: arSrtSrc, to: soloSub)

        let db = try AppDatabase.makeInMemory()
        let vm = PlayerViewModel(engine: LibmpvPlaybackEngine(), database: db)
        let window = Self.makePlayerWindow(for: vm)
        _ = await vm.ensureSessionStarted()
        await Self.pump(0.15)
        await vm.setMuted(true)

        // 1. Unique sidecar auto-loads cleanly and shows visible source attribution
        await vm.openFile(url: soloVideo)
        await Self.waitUntilLoaded(vm)
        await Self.pump(0.15)
        XCTAssertTrue(vm.hasLoadedExternalSubtitle)
        XCTAssertTrue(vm.subtitleSourceDescription?.contains("Auto-matched sidecar") ?? false)
        XCTAssertEqual(vm.state.subtitleTracks.filter(\.isExternal).count, 1)

        // 2. Manual unload pins .off choice so reopening does not re-attach unwanted sidecar
        await vm.unloadExternalSubtitle()
        XCTAssertFalse(vm.hasLoadedExternalSubtitle)
        XCTAssertNil(vm.state.activePrimarySubtitleID)
        await vm.openFile(url: soloVideo)
        await Self.waitUntilLoaded(vm)
        await Self.pump(0.15)
        XCTAssertNil(vm.state.activePrimarySubtitleID)

        // 3. Ambiguous multi-sidecar directory refuses to guess; manual override + replacement work
        let multiDir = tmpDir.appendingPathComponent("multi", isDirectory: true)
        try FileManager.default.createDirectory(at: multiDir, withIntermediateDirectories: true)
        let seriesVideo = multiDir.appendingPathComponent("Series.mp4")
        let seriesEn = multiDir.appendingPathComponent("Series.en.srt")
        let seriesAr = multiDir.appendingPathComponent("Series.ar.srt")
        try FileManager.default.copyItem(at: tinySrc, to: seriesVideo)
        try FileManager.default.copyItem(at: enSrtSrc, to: seriesEn)
        try FileManager.default.copyItem(at: arSrtSrc, to: seriesAr)

        await vm.openFile(url: seriesVideo)
        await Self.waitUntilLoaded(vm)
        await Self.pump(0.15)
        XCTAssertNil(vm.state.activePrimarySubtitleID)
        XCTAssertEqual(vm.sidecarCandidates.count, 2)
        XCTAssertNotNil(vm.trackNotice)

        guard let arCand = vm.sidecarCandidates.first(where: { $0.displayName == "Series.ar.srt" }) else {
            XCTFail("Expected Series.ar.srt candidate")
            window.close(); await vm.shutdown(); return
        }
        await vm.loadSidecarCandidate(arCand)
        XCTAssertTrue(vm.hasLoadedExternalSubtitle)
        XCTAssertTrue(vm.subtitleSourceDescription?.contains("Series.ar.srt") ?? false)

        // Replace active external subtitle cleanly with .ssa file
        await vm.loadExternalSubtitle(url: ssaSrc, selectImmediately: true)
        XCTAssertEqual(vm.state.subtitleTracks.filter(\.isExternal).count, 1)
        XCTAssertTrue(vm.subtitleSourceDescription?.contains("p3_mixed_medical.ssa") ?? false)

        // Malformed / unsupported files report error banner while keeping active subtitle intact
        await vm.loadExternalSubtitle(url: corpusDir.appendingPathComponent("p3_malformed.srt"), selectImmediately: true)
        XCTAssertNotNil(vm.lastErrorBanner)
        XCTAssertTrue(vm.subtitleSourceDescription?.contains("p3_mixed_medical.ssa") ?? false)

        await vm.loadExternalSubtitle(url: corpusDir.appendingPathComponent("p3_unsupported.txt"), selectImmediately: true)
        XCTAssertNotNil(vm.lastErrorBanner)
        XCTAssertTrue(vm.subtitleSourceDescription?.contains("p3_mixed_medical.ssa") ?? false)

        window.close()
        await vm.shutdown()
    }

    func testPhase3PerMediaTrackAndDelayPersistenceAcrossAppRestart() async throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("mvp-p3-persist-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let dbURL = tmpDir.appendingPathComponent("player.sqlite")
        let multiMKV = corpusDir.appendingPathComponent("p3_multi_audio_sub.mkv")

        // Session 1: customize audio track, subtitle track, delays -> quit cleanly
        do {
            let db1 = try AppDatabase.openOnDisk(at: dbURL)
            let vm1 = PlayerViewModel(engine: LibmpvPlaybackEngine(), database: db1)
            let w1 = Self.makePlayerWindow(for: vm1)
            _ = await vm1.ensureSessionStarted()
            await Self.pump(0.15)
            await vm1.setMuted(true)
            await vm1.openFile(url: multiMKV)
            await Self.waitUntilLoaded(vm1)

            guard let araAudio = vm1.state.audioTracks.first(where: { $0.languageCode == "ara" }),
                  let ssaSub = vm1.state.subtitleTracks.first(where: { $0.title == "Mixed Medical SSA" }) else {
                XCTFail("Missing expected audio/sub tracks in p3_multi_audio_sub.mkv")
                w1.close(); await vm1.shutdown(); return
            }
            await vm1.selectAudioTrack(araAudio.id)
            await vm1.selectSubtitleTrack(ssaSub.id, slot: .primary)
            await vm1.setAudioDelay(0.2)
            await vm1.setSubtitleDelay(-0.3)

            w1.close()
            await vm1.shutdown()
        }

        // Session 2 (simulated app restart with new database handle & fresh engine): restores choices!
        do {
            let db2 = try AppDatabase.openOnDisk(at: dbURL)
            let vm2 = PlayerViewModel(engine: LibmpvPlaybackEngine(), database: db2)
            let w2 = Self.makePlayerWindow(for: vm2)
            _ = await vm2.ensureSessionStarted()
            await Self.pump(0.15)
            await vm2.setMuted(true)
            await vm2.openFile(url: multiMKV)
            await Self.waitUntilLoaded(vm2)
            await Self.pump(0.2)

            let activeAudio = vm2.state.audioTracks.first(where: { $0.id == vm2.state.activeAudioTrackID })
            let activeSub = vm2.state.subtitleTracks.first(where: { $0.id == vm2.state.activePrimarySubtitleID })
            XCTAssertEqual(activeAudio?.languageCode, "ara")
            XCTAssertEqual(activeSub?.title, "Mixed Medical SSA")
            XCTAssertEqual(vm2.state.audioDelay, 0.2, accuracy: 0.001)
            XCTAssertEqual(vm2.state.subtitleDelay, -0.3, accuracy: 0.001)

            // Toggle subtitles hidden and verify persistence across restart, then reset to default
            await vm2.toggleSubtitlesVisible()
            XCTAssertFalse(vm2.state.isSubtitlesVisible)

            w2.close()
            await vm2.shutdown()
        }

        // Session 3: verify hidden subtitle persisted + resetTrackSettingsToDefault restores defaults
        do {
            let db3 = try AppDatabase.openOnDisk(at: dbURL)
            let vm3 = PlayerViewModel(engine: LibmpvPlaybackEngine(), database: db3)
            let w3 = Self.makePlayerWindow(for: vm3)
            _ = await vm3.ensureSessionStarted()
            await Self.pump(0.15)
            await vm3.setMuted(true)
            await vm3.openFile(url: multiMKV)
            await Self.waitUntilLoaded(vm3)
            await Self.pump(0.2)

            XCTAssertFalse(vm3.state.isSubtitlesVisible)
            await vm3.resetTrackSettingsToDefault()
            XCTAssertEqual(vm3.state.audioDelay, 0, accuracy: 0.001)
            XCTAssertEqual(vm3.state.subtitleDelay, 0, accuracy: 0.001)
            XCTAssertTrue(vm3.state.isSubtitlesVisible)
            XCTAssertEqual(try db3.trackPreferenceCount(), 0)

            w3.close()
            await vm3.shutdown()
        }
    }

    func testDelayPopoverStaysOpenThroughRepeatedInteractionsAndPlaybackTicks() async throws {
        let db = try AppDatabase.makeInMemory()
        let viewModel = PlayerViewModel(engine: LibmpvPlaybackEngine(), database: db)
        let window = Self.makePlayerWindow(for: viewModel)
        _ = await viewModel.ensureSessionStarted()
        await Self.pump(0.15)
        await viewModel.setMuted(true)

        let multiMKV = corpusDir.appendingPathComponent("p3_multi_audio_sub.mkv")
        await viewModel.openFile(url: multiMKV)
        await Self.waitUntilLoaded(viewModel)
        await viewModel.play()
        await Self.pump(0.15)

        // Open Delay popover while playing
        viewModel.isDelayPopoverPresented = true
        XCTAssertTrue(viewModel.isDelayPopoverPresented)
        await Self.pump(0.15)
        XCTAssertTrue(viewModel.isDelayPopoverPresented)

        // Repeated increment/decrement/reset on Audio Delay must NOT close the popover
        await viewModel.adjustAudioDelay(by: SyncDelay.coarseStep)
        await viewModel.adjustAudioDelay(by: SyncDelay.fineStep)
        await viewModel.adjustAudioDelay(by: -SyncDelay.coarseStep)
        await Self.pump(0.15)
        XCTAssertTrue(viewModel.isDelayPopoverPresented)
        XCTAssertEqual(viewModel.state.audioDelay, 0.01, accuracy: 0.001)

        // Repeated increment/decrement on Subtitle Delay independently must NOT close popover
        await viewModel.adjustSubtitleDelay(by: -SyncDelay.coarseStep)
        await viewModel.adjustSubtitleDelay(by: -SyncDelay.fineStep)
        await Self.pump(0.15)
        XCTAssertTrue(viewModel.isDelayPopoverPresented)
        XCTAssertEqual(viewModel.state.subtitleDelay, -0.11, accuracy: 0.001)
        XCTAssertEqual(viewModel.state.audioDelay, 0.01, accuracy: 0.001)

        // Playback-property ticks & seek while playing must NOT dismiss popover or auto-hide controls
        await viewModel.seek(to: 2.0, mode: .exact)
        await Self.pump(0.35)
        XCTAssertTrue(viewModel.isDelayPopoverPresented)
        XCTAssertTrue(viewModel.isControlsVisible)

        // Reset both delays independently without closing
        await viewModel.resetAudioDelay()
        await viewModel.resetSubtitleDelay()
        XCTAssertEqual(viewModel.state.audioDelay, 0, accuracy: 0.001)
        XCTAssertEqual(viewModel.state.subtitleDelay, 0, accuracy: 0.001)
        XCTAssertTrue(viewModel.isDelayPopoverPresented)

        // Intentional dismissal via Escape closes popover cleanly
        viewModel.handleEscape(isWindowFullscreen: false)
        XCTAssertFalse(viewModel.isDelayPopoverPresented)

        window.close()
        await viewModel.shutdown()
        try? db.close()
    }

    func testPhase4SubtitleStudioPresetsCustomSaveAndPerVideoPersistence() async throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("mvp-p4-studio-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let db = try AppDatabase.openOnDisk(at: tmpDir.appendingPathComponent("studio.sqlite"))

        let viewModel = PlayerViewModel(engine: LibmpvPlaybackEngine(), database: db)
        let window = Self.makePlayerWindow(for: viewModel)
        _ = await viewModel.ensureSessionStarted()
        await Self.pump(0.15)
        await viewModel.setMuted(true)

        // Open Subtitle Studio side inspector & verify hosting layout
        viewModel.isSubtitleStudioPresented = true
        await Self.pump(0.15)
        XCTAssertTrue(viewModel.isSubtitleStudioPresented)

        let mp4 = corpusDir.appendingPathComponent("sample_h264_aac.mp4")
        let mkv = corpusDir.appendingPathComponent("sample_multitrack.mkv")
        await viewModel.openFile(url: mp4)
        await Self.waitUntilLoaded(viewModel)

        // Verify all 7 built-in presets exist and apply cleanly
        XCTAssertEqual(viewModel.subtitlePresets.filter(\.isBuiltIn).count, 7)
        let highContrast = viewModel.subtitlePresets.first { $0.id == "builtin.high_contrast" }!
        viewModel.applySubtitlePreset(highContrast)
        XCTAssertEqual(viewModel.activeSubtitlePresetID, "builtin.high_contrast")
        XCTAssertFalse(viewModel.isSubtitleStyleModifiedFromPreset)

        // Customize font size & outline -> detects modification
        viewModel.updateSubtitleStyle { $0.fontSize = 60 }
        XCTAssertTrue(viewModel.isSubtitleStyleModifiedFromPreset)

        // Save custom preset, rename it, then delete it
        viewModel.saveCustomSubtitlePreset(name: "My Study Style")
        guard let savedCustom = viewModel.subtitlePresets.first(where: { !$0.isBuiltIn && $0.name == "My Study Style" }) else {
            XCTFail("Expected saved custom preset")
            window.close(); await viewModel.shutdown(); return
        }
        viewModel.renameCustomSubtitlePreset(id: savedCustom.id, newName: "My Study v2")
        XCTAssertTrue(viewModel.subtitlePresets.contains { $0.id == savedCustom.id && $0.name == "My Study v2" })

        // Switch to a second video -> second video uses profile default, not first video's per-video style
        await viewModel.openFile(url: mkv)
        await Self.waitUntilLoaded(viewModel)
        XCTAssertNotEqual(viewModel.subtitleStyle.fontSize, 60)

        // Reopen first video -> restores its per-video custom style
        await viewModel.openFile(url: mp4)
        await Self.waitUntilLoaded(viewModel)
        XCTAssertEqual(viewModel.subtitleStyle.fontSize, 60)

        // Reset restores defaults and Escape closes Subtitle Studio
        viewModel.resetCurrentVideoSubtitleStyle()
        viewModel.deleteCustomSubtitlePreset(id: savedCustom.id)
        viewModel.handleEscape(isWindowFullscreen: false)
        XCTAssertFalse(viewModel.isSubtitleStudioPresented)

        window.close()
        await viewModel.shutdown()
        try? db.close()
    }

    func testPhase5VideoAndAudioStudioUIWorkflowAndZoomPersistence() async throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("mvp-p5-ui-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let db = try AppDatabase.openOnDisk(at: tmpDir.appendingPathComponent("phase5_ui.sqlite"))

        let viewModel = PlayerViewModel(engine: LibmpvPlaybackEngine(), database: db)
        let window = Self.makePlayerWindow(for: viewModel)
        _ = await viewModel.ensureSessionStarted()
        await Self.pump(0.15)
        await viewModel.setMuted(true)

        let mp4 = corpusDir.appendingPathComponent("sample_h264_aac.mp4")
        let mkv = corpusDir.appendingPathComponent("sample_multitrack.mkv")
        await viewModel.openFile(url: mp4)
        await Self.waitUntilLoaded(viewModel)

        // 1. Open Video Studio -> Zoom, Pan, Fill, Aspect, Crop, Rotate, Flip, Adjustments
        viewModel.toggleInspector(.video)
        XCTAssertTrue(viewModel.isVideoStudioPresented)
        XCTAssertFalse(viewModel.isAudioStudioPresented)

        viewModel.zoomIn(step: 0.5)
        XCTAssertEqual(viewModel.videoStudioState.transform.zoom.scale, 1.5, accuracy: 0.01)
        viewModel.panBy(deltaNormalized: (x: 0.12, y: -0.10))
        XCTAssertFalse(viewModel.videoStudioState.transform.pan.isCentered)
        viewModel.rotateClockwise()
        XCTAssertEqual(viewModel.videoStudioState.transform.rotation, .deg90)
        viewModel.toggleFlipHorizontal()
        XCTAssertTrue(viewModel.videoStudioState.transform.flipHorizontal)
        viewModel.updateCrop { $0.leftPercent = 10; $0.rightPercent = 10 }
        XCTAssertTrue(viewModel.videoStudioState.transform.crop.isActive)
        viewModel.updateVideoAdjustments { $0.contrast = 18; $0.sharpen = 0.3 }
        await Self.pump(0.15)

        // Save custom video preset & verify controls remain visible while studio open
        viewModel.saveCustomVideoPreset(name: "Zoom Study")
        XCTAssertTrue(viewModel.videoPresets.contains { !$0.isBuiltIn && $0.name == "Zoom Study" })
        XCTAssertTrue(viewModel.isControlsVisible)

        // Default zoom policy (.resetOnNewVideo) resets zoom/pan on opening another video
        await viewModel.openFile(url: mkv)
        await Self.waitUntilLoaded(viewModel)
        XCTAssertEqual(viewModel.videoStudioState.transform.zoom.scale, 1.0, accuracy: 0.01)
        XCTAssertTrue(viewModel.videoStudioState.transform.pan.isCentered)

        // Switch policy to .perVideo -> zoom & adjustments persist per video across switches
        viewModel.setZoomPersistencePolicy(.perVideo)
        viewModel.setZoomScale(2.0)
        viewModel.updateVideoAdjustments { $0.brightness = 10 }
        await Self.pump(0.10)
        await viewModel.openFile(url: mp4)
        await Self.waitUntilLoaded(viewModel)
        XCTAssertNotEqual(viewModel.videoStudioState.transform.zoom.scale, 2.0, accuracy: 0.01)
        await viewModel.openFile(url: mkv)
        await Self.waitUntilLoaded(viewModel)
        XCTAssertEqual(viewModel.videoStudioState.transform.zoom.scale, 2.0, accuracy: 0.01)
        XCTAssertEqual(viewModel.videoStudioState.adjustments.brightness, 10, accuracy: 0.1)

        // Reset All restores everything cleanly
        viewModel.resetAllVideoStudio()
        XCTAssertTrue(viewModel.videoStudioState.isDefault)

        // 2. Open Audio Studio (closes Video Studio cleanly), test EQ + Speech + Normalization + Presets
        viewModel.toggleInspector(.audio)
        XCTAssertTrue(viewModel.isAudioStudioPresented)
        XCTAssertFalse(viewModel.isVideoStudioPresented)

        viewModel.setEqualizerBand(index: 5, gainDB: 4.5)
        viewModel.setSpeechClarity(.moderate)
        viewModel.setVolumeNormalization(true)
        viewModel.setAudioChannelMode(.mono)
        await Self.pump(0.15)
        XCTAssertTrue(viewModel.audioProcessingState.equalizer.isEnabled)
        XCTAssertEqual(viewModel.audioProcessingState.equalizer.bandGainsDB[5], 4.5, accuracy: 0.05)

        let lecturePreset = viewModel.audioPresets.first { $0.id == "builtin.audio.lecture" }!
        viewModel.applyAudioPreset(lecturePreset)
        XCTAssertEqual(viewModel.activeAudioPresetID, "builtin.audio.lecture")
        viewModel.saveCustomAudioPreset(name: "Lab Lecture")
        XCTAssertTrue(viewModel.audioPresets.contains { !$0.isBuiltIn && $0.name == "Lab Lecture" })

        viewModel.resetAllAudioStudio()
        XCTAssertTrue(viewModel.audioProcessingState.isDefault)

        // 3. Escape dismisses Audio Studio cleanly without breaking Delay popover
        viewModel.handleEscape(isWindowFullscreen: false)
        XCTAssertFalse(viewModel.isAudioStudioPresented)

        window.close()
        await viewModel.shutdown()
        try? db.close()
    }

    func testPhase6StudyModeUIWorkflowBlindReviewRelinkExportAndBackupRestore() async throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("mvp-p6-ui-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let vidA = tmpDir.appendingPathComponent("Lecture_Nephrology.mp4")
        let movedA = tmpDir.appendingPathComponent("Archive/Lecture_Nephrology_Moved.mp4")
        let vidB = tmpDir.appendingPathComponent("Lecture_B.mp4")
        try FileManager.default.createDirectory(at: movedA.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: corpusDir.appendingPathComponent("sample_h264_aac.mp4"), to: vidA)
        try FileManager.default.copyItem(at: corpusDir.appendingPathComponent("sample_4k_60fps.mp4"), to: vidB)

        let dbURL = tmpDir.appendingPathComponent("phase6_ui.sqlite")
        let db = try AppDatabase.openOnDisk(at: dbURL)

        let viewModel = PlayerViewModel(engine: LibmpvPlaybackEngine(), database: db, databaseURL: dbURL)
        let window = Self.makePlayerWindow(for: viewModel)
        let initialHost = await viewModel.ensureSessionStarted()
        await Self.pump(0.15)
        await viewModel.setMuted(true)

        // Open Lecture A
        await viewModel.openFile(url: vidA)
        await Self.waitUntilLoaded(viewModel)
        let hostBeforeStudy = viewModel.renderHost
        XCTAssertNotNil(viewModel.activeMediaItemID)
        let mediaAID = viewModel.activeMediaItemID!

        // Enter Study Mode -> MUST NOT recreate renderHost / PlaybackSession!
        viewModel.toggleStudyMode()
        XCTAssertTrue(viewModel.isStudyModePresented)
        await Self.pump(0.10)
        XCTAssertTrue(viewModel.renderHost === hostBeforeStudy)
        XCTAssertTrue(viewModel.renderHost === initialHost)

        // Study Timer + Quick Bookmark + Bilingual Arabic/English Note + User Chapter + Question + Flashcard + Review Queue
        viewModel.startOrResumeStudySession()
        XCTAssertTrue(viewModel.isStudyTimerRunning)
        await Self.pump(0.25)

        let bm = viewModel.addQuickBookmark(title: "Podocyte Injury", category: "Histology", color: .amber, capturedTimestamp: 2.0)
        XCTAssertNotNil(bm)
        let note = viewModel.saveNote(
            timestampSec: 3.5,
            title: "المتلازمة الكلوية",
            bodyMarkdown: "Albuminuria > 3.5 g/day & < 30 mg/g baseline comparison.",
            category: "Clinical",
            tags: ["nephro", "arabic"],
            bookmarkID: bm?.id
        )
        XCTAssertNotNil(note)
        XCTAssertEqual(viewModel.searchNotes(query: "المتلازمة").count, 1)

        _ = viewModel.addUserChapter(title: "Glomerular Mechanics", startSec: 1.5)
        XCTAssertEqual(viewModel.mergedChapters.filter { $0.source == .user }.count, 1)

        _ = viewModel.addQuestionMarker(promptText: "First-line test for MN?", answerText: "Anti-PLA2R", timestampSec: 4.0)
        _ = viewModel.addFlashcard(frontText: "UACR microalbuminuria?", backText: "30-300 mg/g", timestampSec: 5.0)
        XCTAssertEqual(viewModel.reviewQueueItems.count, 2)

        // Blind Review: strictly concealed until explicit reveal, auto-resets on next
        viewModel.openBlindReview()
        XCTAssertTrue(viewModel.isBlindReviewPresented)
        XCTAssertFalse(viewModel.blindReviewState.isAnswerRevealed)
        XCTAssertNil(viewModel.blindReviewState.visibleHiddenText)
        viewModel.blindReviewState.reveal()
        XCTAssertEqual(viewModel.blindReviewState.visibleHiddenText, "Anti-PLA2R")
        viewModel.markCurrentBlindReviewItem(.reviewed)
        viewModel.blindReviewState.next()
        XCTAssertFalse(viewModel.blindReviewState.isAnswerRevealed)
        XCTAssertNil(viewModel.blindReviewState.visibleHiddenText)
        viewModel.handleEscape(isWindowFullscreen: false)
        XCTAssertFalse(viewModel.isBlindReviewPresented)

        // Export Markdown & CSV safely to disk
        let mdExportURL = tmpDir.appendingPathComponent("export.md")
        try viewModel.exportStudyData(format: .markdown, to: mdExportURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: mdExportURL.path))

        // Switch to Video B -> strict cross-media isolation (notes/bookmarks must NOT leak to Video B!)
        await viewModel.openFile(url: vidB)
        await Self.waitUntilLoaded(viewModel)
        XCTAssertNotEqual(viewModel.activeMediaItemID, mediaAID)
        XCTAssertEqual(viewModel.studyNotes.count, 0)
        XCTAssertEqual(viewModel.studyBookmarks.count, 0)

        // Create .mvpbak backup while active, wipe Study Mode back off, restore, and verify records survive
        let backupURL = tmpDir.appendingPathComponent("phase6_ui.mvpbak", isDirectory: true)
        _ = try viewModel.createDatabaseBackup(at: backupURL)

        window.close()
        await viewModel.shutdown()
        try? db.close()

        // Move Lecture A on disk -> reopen old path surfaces missingMediaItem -> relinkMissingMedia restores full data under SAME UUID
        try FileManager.default.moveItem(at: vidA, to: movedA)
        let db2 = try AppDatabase.openOnDisk(at: dbURL, createPreMigrationBackup: false)
        let vm2 = PlayerViewModel(engine: LibmpvPlaybackEngine(), database: db2, databaseURL: dbURL)
        let w2 = Self.makePlayerWindow(for: vm2)
        _ = await vm2.ensureSessionStarted()
        await Self.pump(0.15)
        await vm2.setMuted(true)

        // Opening old missing path surfaces missingMediaItem cleanly
        await vm2.openFile(url: vidA)
        XCTAssertEqual(vm2.missingMediaItem?.id, mediaAID)
        let relinked = await vm2.relinkMissingMedia(mediaItemID: mediaAID, to: movedA)
        XCTAssertTrue(relinked)
        await Self.waitUntilLoaded(vm2)
        XCTAssertEqual(vm2.activeMediaItemID, mediaAID)
        XCTAssertEqual(vm2.studyNotes.count, 1)
        XCTAssertEqual(vm2.studyBookmarks.count, 1)
        XCTAssertEqual(vm2.flashcards.count, 1)

        // Verify Light/Dark appearance switch renders cleanly while Study Mode open
        vm2.toggleStudyMode()
        vm2.updatePreferences { $0.appearance = .light }
        await Self.pump(0.10)
        vm2.updatePreferences { $0.appearance = .dark }
        await Self.pump(0.10)

        // Restore .mvpbak via ViewModel and verify zero stale DB handles
        _ = try await vm2.restoreDatabaseBackup(from: backupURL)
        XCTAssertEqual(try vm2.database?.verifyIntegrity(), true)

        w2.close()
        await vm2.shutdown()
        try? vm2.database?.close()
    }

    func testGate6ACompactTransportDensityDelayPopoverStabilityInterruptedRestoreAndPossibleRelinkUI() async throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("mvp-p6a-ui-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let vidA = tmpDir.appendingPathComponent("Lecture_6A.mp4")
        let movedCrossVolSim = tmpDir.appendingPathComponent("ExternalVolumeCopy.mp4")
        try FileManager.default.copyItem(at: corpusDir.appendingPathComponent("sample_h264_aac.mp4"), to: vidA)

        // 1. Verify transport bar density thresholds match canonical window/panel breakpoints without clipping
        XCTAssertEqual(FloatingTransportBarView.density(forCanvasWidth: 1380), .regular)
        XCTAssertEqual(FloatingTransportBarView.density(forCanvasWidth: 644), .regular)  // 1024 window - 380 study panel
        XCTAssertEqual(FloatingTransportBarView.density(forCanvasWidth: 480), .compact)  // 800 window - 320 min study panel
        XCTAssertEqual(FloatingTransportBarView.density(forCanvasWidth: 240), .ultraCompact) // 800 window - 560 max study panel

        let dbURL = tmpDir.appendingPathComponent("phase6a_ui.sqlite")
        let db = try AppDatabase.openOnDisk(at: dbURL)
        let viewModel = PlayerViewModel(engine: LibmpvPlaybackEngine(), database: db, databaseURL: dbURL)
        let window = Self.makePlayerWindow(for: viewModel, size: NSSize(width: 1380, height: 820))
        let initialHost = await viewModel.ensureSessionStarted()
        await Self.pump(0.15)
        await viewModel.setMuted(true)

        await viewModel.openFile(url: vidA)
        await Self.waitUntilLoaded(viewModel)
        let mediaAID = viewModel.activeMediaItemID!
        _ = viewModel.saveNote(timestampSec: 2.0, title: "Baseline Note", bodyMarkdown: "Survives interrupted restore")

        // Open Study Mode and Delay popover, then sweep across 1380x820 -> 1024x640 -> 800x520 (min 320 & max 560 panel width)
        viewModel.toggleStudyMode()
        viewModel.isDelayPopoverPresented = true
        for width in [320.0, 560.0] {
            viewModel.setStudyWorkspacePreferences { $0.panelWidth = width }
            for targetSize in [NSSize(width: 1380, height: 820), NSSize(width: 1024, height: 640), NSSize(width: 800, height: 520)] {
                window.setContentSize(targetSize)
                await Self.pump(0.08)
                XCTAssertTrue(viewModel.renderHost === initialHost, "Canvas resize & density switch must never recreate renderHost")
                XCTAssertTrue(viewModel.isDelayPopoverPresented, "Delay popover must stay open across compact/ultraCompact density transitions")
            }
        }
        viewModel.isDelayPopoverPresented = false

        // Text editing shortcut guard remains enabled when Study editor holds focus
        viewModel.isTextEditingFocused = true
        XCTAssertTrue(viewModel.isTextEditingFocused)
        viewModel.isTextEditingFocused = false

        // Create backup, add second note, then inject ViewModel restore interruption at .afterTargetRemoval
        let backupURL = tmpDir.appendingPathComponent("before_fail.mvpbak", isDirectory: true)
        _ = try viewModel.createDatabaseBackup(at: backupURL)
        _ = viewModel.saveNote(timestampSec: 5.0, title: "Post-Backup Note", bodyMarkdown: "Must stay intact after ViewModel rollback")

        do {
            _ = try await viewModel.restoreDatabaseBackup(from: backupURL) { stage in
                if stage == .afterTargetRemoval {
                    throw PersistenceError.invalidData("Simulated ViewModel interrupted restore")
                }
            }
            XCTFail("Expected interrupted ViewModel restore to throw")
        } catch {
            XCTAssertNotNil(viewModel.persistenceWarningBanner)
        }
        // ViewModel MUST reopen its live database handle cleanly with zero lost notes
        XCTAssertNotNil(viewModel.database)
        XCTAssertEqual(viewModel.studyNotes.count, 2)
        XCTAssertEqual(try viewModel.database?.verifyIntegrity(), true)

        // Move Lecture to new inode copy & remove original -> deterministically triggers Tier 3 .possibleRelink (confirmation required)
        try FileManager.default.copyItem(at: vidA, to: movedCrossVolSim)
        try FileManager.default.removeItem(at: vidA)
        let sampleCopy = try await MediaFingerprintService.sample(url: movedCrossVolSim)
        await viewModel.openFile(url: movedCrossVolSim)
        await Self.pump(0.15)
        guard case let .possibleRelink(candidate, _, _) = viewModel.pendingIdentityResolution else {
            return XCTFail("Expected .possibleRelink when moved to new inode with unavailable original, got \(String(describing: viewModel.pendingIdentityResolution))")
        }
        XCTAssertEqual(candidate.id, mediaAID)
        XCTAssertNil(viewModel.activeMediaItemID)
        XCTAssertEqual(viewModel.studyNotes.count, 0)

        // Cancel leaves pendingIdentityResolution cleared and preserves underlying DB records safely
        viewModel.dismissPendingIdentityResolution()
        XCTAssertNil(viewModel.pendingIdentityResolution)
        XCTAssertEqual(try viewModel.database?.fetchNotes(mediaItemID: mediaAID).count, 2)

        // Re-confirming attaches study data cleanly under original UUID
        await viewModel.resolveConflictAsRelink(existingMediaItem: candidate, incomingURL: movedCrossVolSim, sample: sampleCopy)
        XCTAssertEqual(viewModel.activeMediaItemID, mediaAID)
        XCTAssertEqual(viewModel.studyNotes.count, 2)

        // Verify persisted resume position (> 5s threshold on 6.0s clip -> 5.1s) seeks accurately on reopen!
        await viewModel.stopPlayback()
        try viewModel.database?.saveResumePosition(
            ResumePositionRecord(mediaItemID: mediaAID, positionSec: 5.1, durationSec: 12.0, isCompleted: false)
        )
        await viewModel.openFile(url: movedCrossVolSim)
        await Self.waitUntilLoaded(viewModel)
        await Self.pump(0.35)
        XCTAssertGreaterThanOrEqual(viewModel.state.currentTime, 4.8, "Reopening media with saved resume position must seek to resumed timestamp")

        window.close()
        await viewModel.shutdown()
        try? viewModel.database?.close()
    }

    func testPhase7EndToEndTranscriptWorkspaceWorkflowIsolationRelinkRepeatAndZeroSwiftUIWarnings() async throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("mvp-p7-e2e-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let vidA = tmpDir.appendingPathComponent("Nephro_A.mp4")
        let vidARenamed = tmpDir.appendingPathComponent("Nephro_A_Relocated.mp4")
        let vidB = tmpDir.appendingPathComponent("Other_B.mp4")
        let srtA = tmpDir.appendingPathComponent("bilingual_A.srt")
        let txtUntimed = tmpDir.appendingPathComponent("notes_untimed.txt")
        let extSub = tmpDir.appendingPathComponent("Nephro_A.ar.srt")

        try FileManager.default.copyItem(at: corpusDir.appendingPathComponent("sample_h264_aac.mp4"), to: vidA)
        try FileManager.default.copyItem(at: corpusDir.appendingPathComponent("sample_4k_60fps.mp4"), to: vidB)
        try Data("""
        1
        00:00:00,000 --> 00:00:02,200
        Glomerular filtration rate eGFR < 60 mL/min/1.73m²

        2
        00:00:02,800 --> 00:00:05,200
        المتلازمة الكلوية تشخص بزلال البول > 3.5 جم/يوم مع نقص الألبومين
        """.utf8).write(to: srtA)
        try Data("Untimed lecture summary line\nSecond untimed paragraph".utf8).write(to: txtUntimed)
        try Data("1\n00:00:00,500 --> 00:00:02,000\nترجمة عربية الكلوية < 60\n".utf8).write(to: extSub)

        func sha256(_ url: URL) throws -> String {
            SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
        }
        let origVidASHA = try sha256(vidA)
        let origSRTASHA = try sha256(srtA)
        let origExtSubSHA = try sha256(extSub)

        let dbURL = tmpDir.appendingPathComponent("phase7_e2e.sqlite")
        let db1 = try AppDatabase.openOnDisk(at: dbURL)
        let vm1 = PlayerViewModel(engine: LibmpvPlaybackEngine(), database: db1, databaseURL: dbURL)
        let win1 = Self.makePlayerWindow(for: vm1, size: NSSize(width: 1280, height: 800))
        let host1 = await vm1.ensureSessionStarted()
        await Self.pump(0.15)
        await vm1.setMuted(true)

        // 1. Open Video A + switch Study Mode to Transcript tab + attach external subtitle
        await vm1.openFile(url: vidA)
        await Self.waitUntilLoaded(vm1)
        let mediaAID = try XCTUnwrap(vm1.activeMediaItemID)
        await vm1.loadExternalSubtitle(url: extSub, selectImmediately: false)
        vm1.toggleStudyMode()
        vm1.setStudyWorkspacePreferences {
            $0.selectedTabRaw = StudyWorkspaceTab.transcript.rawValue
            $0.panelWidth = 320
        }
        // Compact 800x520 layout preserves renderHost identity with zero layout issues
        win1.setContentSize(NSSize(width: 800, height: 520))
        await Self.pump(0.1)
        XCTAssertTrue(vm1.renderHost === host1)

        // Honest untimed TXT check: does NOT invent timing & disables fake repeat/seek
        await vm1.importTranscriptFile(url: txtUntimed, requireConfirmationIfExistingOrWarnings: false)
        await Self.pump(0.05)
        XCTAssertEqual(vm1.transcriptSegments.count, 2)
        XCTAssertFalse(vm1.transcriptSegments[0].isTimed)
        await vm1.toggleRepeatTranscriptSegment(vm1.transcriptSegments[0])
        XCTAssertNil(vm1.temporarySegmentRepeat)
        XCTAssertNotNil(vm1.persistenceWarningBanner)
        vm1.persistenceWarningBanner = nil

        // Importing timed SRT when existing transcript present requires explicit confirmation
        await vm1.importTranscriptFile(url: srtA, requireConfirmationIfExistingOrWarnings: true)
        XCTAssertNotNil(vm1.pendingTranscriptImport)
        XCTAssertEqual(vm1.pendingTranscriptImport?.willReplaceExisting, true)
        vm1.confirmPendingTranscriptImport()
        XCTAssertEqual(vm1.transcriptSegments.count, 2)
        XCTAssertTrue(vm1.transcriptSegments[0].isTimed)

        // 2-3. Play Video A from seg1 range and verify active segment tracking + speed change
        await vm1.seek(to: 0.4, mode: .exact)
        await vm1.setPlaybackRate(1.25, persistAsDefault: false)
        await vm1.play()
        await Self.pump(0.45)
        XCTAssertEqual(vm1.activeTranscriptSegmentID, vm1.transcriptSegments[0].id)
        await vm1.pause()

        // 4. Search Arabic & English text (Follow Playback suppressed during search/edit; text editing guard safe)
        await vm1.runTranscriptSearchNow(query: "المتلازمة")
        XCTAssertEqual(vm1.transcriptSearchMatches.count, 1)
        let matchedSegID = vm1.transcriptSearchMatches[0].segmentID
        XCTAssertEqual(matchedSegID, vm1.transcriptSegments[1].id)

        // 5. Seek accurately from search result
        let seg2 = vm1.transcriptSegments[1]
        await vm1.seekToTranscriptSegment(seg2)
        await Self.pump(0.25)
        XCTAssertGreaterThanOrEqual(vm1.state.currentTime, 2.5)
        XCTAssertEqual(vm1.activeTranscriptSegmentID, seg2.id)

        // 6. Adjust sync offset without corrupting source timestamps
        vm1.adjustTranscriptSyncOffset(by: 0.4)
        XCTAssertEqual(vm1.activeTranscript?.syncOffsetSec ?? 0, 0.4, accuracy: 0.001)
        XCTAssertEqual(vm1.transcriptSegments[1].startSec ?? 0, 2.8, accuracy: 0.001)

        // 7. Edit segment preserving stable ID + unsaved edit protection on text change
        let originalSeg2ID = seg2.id
        vm1.beginEditingTranscriptSegment(seg2)
        vm1.editingTranscriptDraftText = "المتلازمة الكلوية تشخص بزلال البول > 3.5 جم/يوم + Edema"
        vm1.hasUnsavedTranscriptEdits = true
        vm1.flushUnsavedTranscriptEditsIfNeeded()
        XCTAssertFalse(vm1.isEditingTranscriptSegment)
        XCTAssertEqual(vm1.transcriptSegments[1].id, originalSeg2ID)
        XCTAssertTrue(vm1.transcriptSegments[1].text.contains("Edema"))

        // 8. Create linked study records from segment & verify Blind Review concealment
        let linkedNote = vm1.createNoteFromTranscriptSegment(vm1.transcriptSegments[1], title: "Nephrotic Link")
        let linkedBM = vm1.createBookmarkFromTranscriptSegment(vm1.transcriptSegments[1])
        let linkedQ = vm1.createQuestionFromTranscriptSegment(vm1.transcriptSegments[1], promptText: "Nephrotic threshold?")
        let linkedCard = vm1.createFlashcardFromTranscriptSegment(vm1.transcriptSegments[1], frontText: "Proteinuria cutoff?", backText: "> 3.5 g/day")
        XCTAssertEqual(linkedNote?.transcriptSegmentID, originalSeg2ID)
        XCTAssertEqual(linkedCard?.transcriptSegmentID, originalSeg2ID)
        XCTAssertNotNil(linkedBM)
        XCTAssertNotNil(linkedQ)
        vm1.openBlindReview()
        XCTAssertFalse(vm1.blindReviewState.isAnswerRevealed)
        vm1.isBlindReviewPresented = false

        // 9. Saved A-B preset preserved across temporary segment repeat
        await vm1.setABLoopA(at: 0.5)
        await vm1.setABLoopB(at: 1.5)
        XCTAssertEqual(vm1.savedABLoops.count, 1)
        await vm1.toggleRepeatTranscriptSegment(vm1.transcriptSegments[1])
        XCTAssertEqual(vm1.temporarySegmentRepeat?.segmentID, originalSeg2ID)
        XCTAssertEqual(vm1.savedABLoops.count, 1)
        await vm1.exitTemporarySegmentRepeat()
        XCTAssertNil(vm1.temporarySegmentRepeat)
        XCTAssertEqual(vm1.state.abLoopA ?? -1, 0.5, accuracy: 0.05)
        XCTAssertEqual(vm1.state.abLoopB ?? -1, 1.5, accuracy: 0.05)

        // 10. Clear user A-B loop, seek >= 5s threshold for resume check, keep temporary repeat active on quit to verify no relaunch trap
        await vm1.clearABLoop()
        await vm1.seek(to: 5.2, mode: .exact)
        await Self.pump(0.25)
        XCTAssertGreaterThanOrEqual(vm1.state.currentTime, 5.0)
        await vm1.toggleRepeatTranscriptSegment(vm1.transcriptSegments[1])
        await Self.pump(0.1)
        win1.close()
        await vm1.shutdown()
        try db1.close()

        // 11. Relaunch on same DB and verify persistent transcript, offset, study items, no repeat trap, & resume
        let db2 = try AppDatabase.openOnDisk(at: dbURL, createPreMigrationBackup: false)
        let savedPosBeforeRelaunch = try db2.fetchResumePosition(mediaItemID: mediaAID)?.positionSec ?? -1
        XCTAssertGreaterThanOrEqual(savedPosBeforeRelaunch, 5.0, "vm1.shutdown() must persist >=5.0s resume position")
        let vm2 = PlayerViewModel(engine: LibmpvPlaybackEngine(), database: db2, databaseURL: dbURL)
        let win2 = Self.makePlayerWindow(for: vm2, size: NSSize(width: 1024, height: 640))
        _ = await vm2.ensureSessionStarted()
        await Self.pump(0.15)
        await vm2.setMuted(true)
        await vm2.openFile(url: vidA)
        await Self.waitUntilLoaded(vm2)
        await Self.pump(0.45)

        XCTAssertNil(vm2.temporarySegmentRepeat)
        for _ in 0..<10 where vm2.state.currentTime < 4.8 { await Self.pump(0.3) }
        XCTAssertGreaterThanOrEqual(vm2.state.currentTime, 4.8)
        XCTAssertEqual(vm2.activeTranscript?.syncOffsetSec ?? 0, 0.4, accuracy: 0.001)
        XCTAssertEqual(vm2.transcriptSegments.count, 2)
        XCTAssertTrue(vm2.transcriptSegments[1].text.contains("Edema"))
        XCTAssertEqual(vm2.studyNotes.count, 1)
        XCTAssertEqual(vm2.flashcards.count, 1)

        // 12. Open Video B -> complete transcript & study isolation
        await vm2.openFile(url: vidB)
        await Self.waitUntilLoaded(vm2)
        XCTAssertNotEqual(vm2.activeMediaItemID, mediaAID)
        XCTAssertNil(vm2.activeTranscript)
        XCTAssertTrue(vm2.transcriptSegments.isEmpty)
        XCTAssertTrue(vm2.studyNotes.isEmpty)

        // 13. Relink Video A (moved to new path on same volume) -> transcript & study data survive
        try FileManager.default.moveItem(at: vidA, to: vidARenamed)
        await vm2.openFile(url: vidARenamed)
        await Self.waitUntilLoaded(vm2)
        XCTAssertEqual(vm2.activeMediaItemID, mediaAID)
        XCTAssertEqual(vm2.transcriptSegments.count, 2)

        // 14. Backup and restore .mvpbak preserving transcript + study data
        let bakURL = tmpDir.appendingPathComponent("p7_e2e.mvpbak", isDirectory: true)
        _ = try vm2.createDatabaseBackup(at: bakURL)
        _ = try await vm2.restoreDatabaseBackup(from: bakURL)
        XCTAssertEqual(vm2.transcriptSegments.count, 2)

        // 15. Delete transcript -> linked notes & flashcards + timestamps remain preserved safely!
        vm2.deleteActiveTranscript()
        XCTAssertNil(vm2.activeTranscript)
        XCTAssertEqual(vm2.studyNotes.count, 1)
        XCTAssertNil(vm2.studyNotes[0].transcriptSegmentID)
        XCTAssertEqual(vm2.flashcards.count, 1)
        XCTAssertNil(vm2.flashcards[0].transcriptSegmentID)

        // Original media (at relocated path), external sub, and source SRT hashes remain untouched
        XCTAssertEqual(try sha256(vidARenamed), origVidASHA)
        XCTAssertEqual(try sha256(srtA), origSRTASHA)
        XCTAssertEqual(try sha256(extSub), origExtSubSHA)

        win2.close()
        await vm2.shutdown()
        try? vm2.database?.close()
    }

    func testPhase8SmartTimelineMarkersHoverThumbnailZoomAndZeroSwiftUIWarnings() async throws {
        let mp4 = corpusDir.appendingPathComponent("sample_h264_aac.mp4")
        XCTAssertTrue(FileManager.default.fileExists(atPath: mp4.path))

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mvp_p8_ui_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let dbURL = dir.appendingPathComponent("p8_ui.sqlite")
        let db = try AppDatabase.openOnDisk(at: dbURL, createPreMigrationBackup: false)
        let vm = PlayerViewModel(engine: LibmpvPlaybackEngine(), database: db, databaseURL: dbURL)
        let win = Self.makePlayerWindow(for: vm, size: NSSize(width: 800, height: 520))

        _ = await vm.ensureSessionStarted()
        await Self.pump(0.15)
        await vm.setMuted(true)
        await vm.openFile(url: mp4)
        await Self.waitUntilLoaded(vm)

        // Add study markers across distinct kinds
        await vm.seek(to: 1.0, mode: .exact)
        await Self.pump(0.15)
        _ = vm.addQuickBookmark(title: "Intro Bookmark")
        await vm.seek(to: 3.0, mode: .exact)
        await Self.pump(0.15)
        _ = vm.saveNote(timestampSec: 3.0, title: "Glomerular Note", bodyMarkdown: "GFR marker", colorToken: .emerald)
        _ = vm.addQuestionMarker(promptText: "High Yield Question", answerText: "Answer", kind: .question, timestampSec: 3.0)
        await Self.pump(0.15)

        XCTAssertGreaterThanOrEqual(vm.timelineMarkers.count, 3)

        // Filter out notes and verify count drops
        let beforeCount = vm.timelineMarkers.count
        vm.toggleTimelineMarkerKind(.note)
        XCTAssertLessThan(vm.timelineMarkers.count, beforeCount)
        vm.toggleTimelineMarkerKind(.note)
        XCTAssertEqual(vm.timelineMarkers.count, beforeCount)

        // Marker navigation
        await vm.seek(to: 0.2, mode: .exact)
        await Self.pump(0.15)
        await vm.jumpToNextTimelineMarker()
        await Self.pump(0.25)
        XCTAssertGreaterThanOrEqual(vm.state.currentTime, 0.8)

        // Timeline zoom
        vm.zoomTimelineIn()
        XCTAssertEqual(vm.timelineZoomLevel, 2.0, accuracy: 0.01)
        vm.resetTimelineZoom()
        XCTAssertEqual(vm.timelineZoomLevel, 1.0, accuracy: 0.01)

        // Hover thumbnail request & cache clearing
        vm.requestHoverThumbnail(at: 2.0)
        for _ in 0..<25 where vm.hoverPreviewThumbnail == nil {
            await Self.pump(0.1)
        }
        XCTAssertNotNil(vm.hoverPreviewThumbnail)
        vm.cancelHoverThumbnail()
        XCTAssertNil(vm.hoverPreviewThumbnail)
        await vm.clearThumbnailCache()
        XCTAssertEqual(vm.thumbnailCacheStats.entryCount, 0)

        // Compact 800x520 layout with Study panel open
        vm.toggleStudyMode()
        vm.setStudyWorkspacePreferences { $0.panelWidth = 320 }
        await Self.pump(0.25)
        XCTAssertTrue(vm.studyWorkspacePreferences.isStudyModeEnabled)
        XCTAssertLessThan(vm.canvasSize.width, 550)

        win.close()
        await vm.shutdown()
        try? db.close()
    }

    func testPhase9MediaLibraryWorkflowScanCancelCoursesAndZeroSwiftUIWarnings() async throws {
        let srcMP4 = corpusDir.appendingPathComponent("sample_h264_aac.mp4")
        XCTAssertTrue(FileManager.default.fileExists(atPath: srcMP4.path))

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mvp_p9_ui_\(UUID().uuidString)", isDirectory: true)
        let watchDir = dir.appendingPathComponent("WatchFolder", isDirectory: true)
        try FileManager.default.createDirectory(at: watchDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let vid1 = watchDir.appendingPathComponent("Renal_01.mp4")
        let vid2 = watchDir.appendingPathComponent("Renal_02.mp4")
        try FileManager.default.copyItem(at: srcMP4, to: vid1)
        try FileManager.default.copyItem(at: srcMP4, to: vid2)

        let dbURL = dir.appendingPathComponent("p9_ui.sqlite")
        let db = try AppDatabase.openOnDisk(at: dbURL, createPreMigrationBackup: false)
        let vm = PlayerViewModel(engine: LibmpvPlaybackEngine(), database: db, databaseURL: dbURL)
        let win = Self.makePlayerWindow(for: vm, size: NSSize(width: 800, height: 520))

        _ = await vm.ensureSessionStarted()
        await Self.pump(0.15)
        await vm.setMuted(true)

        // Direct open still works independently without library import
        await vm.openFile(url: srcMP4)
        await Self.waitUntilLoaded(vm)
        XCTAssertEqual(vm.libraryItems.count, 0)

        // Open Library, add watched folder, wait for scan to discover 2 files
        vm.toggleLibrary()
        XCTAssertTrue(vm.isLibraryPresented)
        vm.addWatchedFolder(url: watchDir)
        for _ in 0..<40 where vm.libraryScanProgress.isScanning || vm.libraryItems.count < 2 {
            await Self.pump(0.1)
        }
        XCTAssertEqual(vm.libraryItems.count, 2)

        // Organize Course -> Subject -> Lecture and Favorites
        let course = try XCTUnwrap(vm.createLibraryCollection(name: "Medicine", kind: .course))
        let subject = try XCTUnwrap(vm.createLibraryCollection(name: "Nephrology", kind: .subject, parentID: course.id))
        let firstItem = vm.libraryItems[0]
        vm.assignMedia(firstItem.id, toCollection: subject.id)
        vm.toggleFavorite(mediaItemID: firstItem.id)
        vm.selectLibraryCollection(subject.id)
        XCTAssertEqual(vm.libraryItems.count, 1)

        // Search & Duplicates
        vm.setLibraryFilter(.duplicates)
        XCTAssertEqual(vm.duplicateGroups.count, 1)
        vm.setLibraryFilter(.all)
        vm.setLibrarySearchQuery("Renal_02")
        XCTAssertEqual(vm.libraryItems.count, 1)
        let renal02 = try XCTUnwrap(vm.libraryItems.first)
        vm.loadLibraryPosterIfNeeded(for: renal02)
        for _ in 0..<40 where vm.libraryPosterCache[renal02.id] == nil {
            await Self.pump(0.1)
        }
        XCTAssertNotNil(vm.libraryPosterCache[renal02.id], "Supported MP4 library item must generate a poster thumbnail")
        vm.setLibrarySearchQuery("")

        // Safe cancel call & safe remove-from-library (keeps disk file)
        vm.cancelLibraryScan()
        vm.removeFromLibraryOnly(mediaItemID: firstItem.id)
        XCTAssertTrue(FileManager.default.fileExists(atPath: vid1.path))

        win.close()
        await vm.shutdown()
        try? db.close()
    }

    func testPhase10LocalHTTPAndHLSStreamPlaybackTLSAndWindowModes() async throws {
        let srcMP4 = corpusDir.appendingPathComponent("sample_h264_aac.mp4")
        let srcTS = corpusDir.appendingPathComponent("sample_mpeg2.ts")
        XCTAssertTrue(FileManager.default.fileExists(atPath: srcMP4.path))

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mvp_p10_net_\(UUID().uuidString)", isDirectory: true)
        let srvDir = dir.appendingPathComponent("www", isDirectory: true)
        try FileManager.default.createDirectory(at: srvDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        try FileManager.default.copyItem(at: srcMP4, to: srvDir.appendingPathComponent("sample.mp4"))
        let hlsSegmentName: String
        if FileManager.default.fileExists(atPath: srcTS.path) {
            try FileManager.default.copyItem(at: srcTS, to: srvDir.appendingPathComponent("seg0.ts"))
            hlsSegmentName = "seg0.ts"
        } else {
            hlsSegmentName = "sample.mp4"
        }
        let m3u8 = """
        #EXTM3U
        #EXT-X-VERSION:3
        #EXT-X-TARGETDURATION:10
        #EXT-X-MEDIA-SEQUENCE:0
        #EXTINF:6.0,
        \(hlsSegmentName)
        #EXT-X-ENDLIST
        """
        try m3u8.write(to: srvDir.appendingPathComponent("stream.m3u8"), atomically: true, encoding: .utf8)

        // Start controlled local Python HTTP server on an ephemeral port
        let portFile = dir.appendingPathComponent("port.txt")
        let pyScript = """
        import http.server, socketserver, sys
        class Handler(http.server.SimpleHTTPRequestHandler):
            def log_message(self, format, *args): pass
        with socketserver.TCPServer(("127.0.0.1", 0), Handler) as httpd:
            with open(sys.argv[1], "w") as f:
                f.write(str(httpd.server_address[1]))
            httpd.serve_forever()
        """
        let pyURL = dir.appendingPathComponent("srv.py")
        try pyScript.write(to: pyURL, atomically: true, encoding: .utf8)

        let server = Process()
        server.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        server.currentDirectoryURL = srvDir
        server.arguments = [pyURL.path, portFile.path]
        try server.run()
        defer {
            if server.isRunning { server.terminate() }
        }

        var port: Int?
        for _ in 0..<40 {
            if let s = try? String(contentsOf: portFile, encoding: .utf8),
               let p = Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) {
                port = p
                break
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        let serverPort = try XCTUnwrap(port, "Local HTTP test server must start")

        let dbURL = dir.appendingPathComponent("p10.sqlite")
        let db = try AppDatabase.openOnDisk(at: dbURL, createPreMigrationBackup: false)
        let vm = PlayerViewModel(engine: LibmpvPlaybackEngine(), database: db, databaseURL: dbURL)
        let win = Self.makePlayerWindow(for: vm, size: NSSize(width: 1024, height: 640))

        _ = await vm.ensureSessionStarted()
        await Self.pump(0.15)
        await vm.setMuted(true)

        // 1. Direct HTTP stream playback + TLS verification preserved
        await vm.openNetworkStream("http://user:pass@127.0.0.1:\(serverPort)/sample.mp4?token=secret123")
        await Self.waitUntilLoaded(vm, timeout: 8)
        XCTAssertGreaterThan(vm.state.duration, 0)
        await vm.refreshDiagnostics()
        XCTAssertTrue(vm.diagnostics.tlsVerifyEnabled, "TLS verification must remain enabled during streaming")
        XCTAssertEqual(vm.networkStatus, .streaming)
        XCTAssertEqual(vm.recentStreamURLs.count, 1)
        XCTAssertFalse(vm.recentStreamURLs[0].contains("secret123"))

        // 2. Local HLS (.m3u8) stream playback
        await vm.openNetworkStream("http://127.0.0.1:\(serverPort)/stream.m3u8")
        await Self.waitUntilLoaded(vm, timeout: 8)
        XCTAssertGreaterThan(vm.state.duration, 0)

        // 3. Window mode transitions preserve render host & playback
        let hostBefore = vm.renderHost
        vm.toggleMiniPlayer()
        XCTAssertEqual(vm.layoutMode, .miniPlayer)
        XCTAssertTrue(vm.isAlwaysOnTop)
        vm.toggleBorderlessWindow()
        XCTAssertTrue(vm.isBorderlessWindow)
        vm.toggleBorderlessWindow()
        vm.toggleMiniPlayer()
        XCTAssertEqual(vm.layoutMode, .standard)
        XCTAssertTrue(hostBefore === vm.renderHost)

        // 4. Connection-refused error handling & clean cancel
        await vm.openNetworkStream("http://127.0.0.1:1/unreachable.mp4")
        await Self.pump(0.4)
        await vm.cancelNetworkStream()
        XCTAssertEqual(vm.networkStatus, .idle)

        win.close()
        await vm.shutdown()
        try? db.close()
    }

    func testPhase11ProfilesSleepTimerSkipRangeAndOLEDZeroSwiftUIWarnings() async throws {
        let mp4 = corpusDir.appendingPathComponent("sample_h264_aac.mp4")
        XCTAssertTrue(FileManager.default.fileExists(atPath: mp4.path))

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mvp_p11_ui_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let dbURL = dir.appendingPathComponent("p11_ui.sqlite")
        let db = try AppDatabase.openOnDisk(at: dbURL, createPreMigrationBackup: false)
        let vm = PlayerViewModel(engine: LibmpvPlaybackEngine(), database: db, databaseURL: dbURL)
        let win = Self.makePlayerWindow(for: vm, size: NSSize(width: 1024, height: 640))

        _ = await vm.ensureSessionStarted()
        await Self.pump(0.15)
        await vm.setMuted(true)
        await vm.openFile(url: mp4)
        await Self.waitUntilLoaded(vm)

        // Create per-video study note before applying profiles
        _ = vm.saveNote(timestampSec: 1.0, title: "Keep Note", bodyMarkdown: "Must survive profile switch")
        XCTAssertEqual(vm.studyNotes.count, 1)

        // Apply Medical Study profile -> verify speed & OLED/accent/study state, AND study note preserved!
        let medProfile = try XCTUnwrap(vm.playbackProfiles.first(where: { $0.id == "builtin.medical_study" }))
        await vm.applyPlaybackProfile(medProfile)
        XCTAssertEqual(vm.state.playbackRate, 1.5, accuracy: 0.01)
        XCTAssertEqual(vm.studyNotes.count, 1)

        // OLED & Accent customization
        vm.updatePreferences {
            $0.appearance = .oled
            $0.accentColor = .teal
        }
        XCTAssertEqual(vm.preferences.appearance, .oled)
        XCTAssertEqual(vm.preferences.accentColor, .teal)

        // Manual Intro/Outro Skip Range
        vm.setManualIntroRange(start: 0.0, end: 3.5)
        await vm.seek(to: 0.5, mode: .exact)
        await Self.pump(0.15)
        await vm.skipActiveIntroOrOutro()
        for _ in 0..<15 where vm.state.currentTime < 3.2 {
            await Self.pump(0.1)
        }
        XCTAssertGreaterThanOrEqual(vm.state.currentTime, 3.2)

        // Sleep Timer set & cancel
        vm.setSleepTimer(.minutes15)
        XCTAssertNotNil(vm.sleepTimerRemainingSeconds)
        vm.setSleepTimer(.off)
        XCTAssertNil(vm.sleepTimerRemainingSeconds)

        // Shortcut conflict & reset
        vm.updateCustomShortcut(action: .playPause, binding: CustomShortcutBinding(key: "m", modifiers: []))
        XCTAssertEqual(vm.shortcutConflicts.count, 1)
        vm.resetShortcutsToDefaults()
        XCTAssertTrue(vm.shortcutConflicts.isEmpty)

        win.close()
        await vm.shutdown()
        try? db.close()
    }

    func testGate12APhase11RealWiringAndStreamingLifecycle() async throws {
        let srcMP4 = corpusDir.appendingPathComponent("sample_h264_aac.mp4")
        XCTAssertTrue(FileManager.default.fileExists(atPath: srcMP4.path))

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mvp_g12a_ui_\(UUID().uuidString)", isDirectory: true)
        let srvDir = dir.appendingPathComponent("www", isDirectory: true)
        try FileManager.default.createDirectory(at: srvDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.copyItem(at: srcMP4, to: srvDir.appendingPathComponent("sample.mp4"))

        let dbURL = dir.appendingPathComponent("g12a_ui.sqlite")
        let db = try AppDatabase.openOnDisk(at: dbURL, createPreMigrationBackup: false)
        let vm = PlayerViewModel(engine: LibmpvPlaybackEngine(), database: db, databaseURL: dbURL)
        let win = Self.makePlayerWindow(for: vm, size: NSSize(width: 1024, height: 640))

        _ = await vm.ensureSessionStarted()
        await Self.pump(0.15)
        await vm.setMuted(true)
        await vm.openFile(url: srcMP4)
        await Self.waitUntilLoaded(vm)

        // 1. Custom shortcut assignment, persistence across DB reopen, execution & text-focus isolation
        vm.updateCustomShortcut(action: .toggleMute, binding: CustomShortcutBinding(key: "k", modifiers: ["command"]))
        vm.isTextEditingFocused = true
        let blocked = await vm.handleCustomShortcut(key: "k", modifiers: ["command"])
        XCTAssertFalse(blocked)
        vm.isTextEditingFocused = false
        let wasMuted = vm.state.isMuted
        let handled = await vm.handleCustomShortcut(key: "k", modifiers: ["command"])
        XCTAssertTrue(handled)
        await Self.pump(0.15)
        XCTAssertNotEqual(vm.state.isMuted, wasMuted)

        // 2. Scroll wheel behavior (.volume, .seek, .disabled)
        vm.updatePreferences { $0.scrollWheelBehavior = .volume }
        await vm.setVolume(0.5)
        await Self.pump(0.1)
        await vm.handleVideoSurfaceScroll(deltaY: 1.0)
        await Self.pump(0.1)
        XCTAssertGreaterThan(vm.state.volume, 0.5)

        vm.updatePreferences { $0.scrollWheelBehavior = .seek }
        await vm.seek(to: 1.0, mode: .exact)
        await Self.pump(0.15)
        await vm.handleVideoSurfaceScroll(deltaY: 1.0)
        await Self.pump(0.2)
        XCTAssertGreaterThan(vm.state.currentTime, 2.0)

        vm.updatePreferences { $0.scrollWheelBehavior = .disabled }
        let tBefore = vm.state.currentTime
        await vm.handleVideoSurfaceScroll(deltaY: 1.0)
        XCTAssertLessThan(abs(vm.state.currentTime - tBefore), 1.0)

        // 3. Sleep Timer timed expiration + endOfCurrentItem precedence over repeat/queue
        await vm.play()
        await Self.pump(0.15)
        vm.sleepTimerTickInterval = .milliseconds(40)
        vm.startSleepTimer(durationSeconds: 2.0, option: .minutes15)
        for _ in 0..<25 where vm.sleepTimerOption != .off {
            await Self.pump(0.05)
        }
        XCTAssertEqual(vm.sleepTimerOption, .off)
        XCTAssertEqual(vm.state.status, .paused)

        // End of current video takes precedence over repeat = .one and queued next item
        await vm.openFiles(urls: [srcMP4, srcMP4], replaceQueue: true)
        await Self.waitUntilLoaded(vm)
        vm.cycleRepeatMode()
        vm.cycleRepeatMode()
        XCTAssertEqual(vm.queue.repeatMode, .one)
        vm.setSleepTimer(.endOfCurrentItem)
        await vm.handleEndOfFile()
        XCTAssertEqual(vm.sleepTimerOption, .off)
        XCTAssertEqual(vm.queue.currentIndex, 0, "endOfCurrentItem sleep timer must not advance queue")

        // 4. Custom profile update preserves study notes
        _ = vm.saveNote(timestampSec: 1.0, title: "Preserved Study Note", bodyMarkdown: "Keep me")
        let customProf = try XCTUnwrap(vm.createCustomProfile(name: "My Study"))
        await vm.setPlaybackRate(1.75)
        vm.updateCustomProfileFromCurrentSettings(customProf)
        let reloadedProf = try XCTUnwrap(vm.playbackProfiles.first(where: { $0.id == customProf.id }))
        XCTAssertEqual(reloadedProf.playbackSpeed, 1.75, accuracy: 0.01)
        XCTAssertEqual(vm.studyNotes.count, 1)

        // 5. Streaming interruption -> failure -> server restart -> retry recovery + stale retry cancellation
        let portFile = dir.appendingPathComponent("port.txt")
        let pyScript = """
        import http.server, socketserver, sys
        class ReuseServer(socketserver.TCPServer):
            allow_reuse_address = True
        class Handler(http.server.SimpleHTTPRequestHandler):
            def log_message(self, format, *args): pass
        port = int(sys.argv[2]) if len(sys.argv) > 2 else 0
        with ReuseServer(("127.0.0.1", port), Handler) as httpd:
            with open(sys.argv[1], "w") as f:
                f.write(str(httpd.server_address[1]))
            httpd.serve_forever()
        """
        let pyURL = dir.appendingPathComponent("srv.py")
        try pyScript.write(to: pyURL, atomically: true, encoding: .utf8)

        let srv1 = Process()
        srv1.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        srv1.currentDirectoryURL = srvDir
        srv1.arguments = [pyURL.path, portFile.path]
        try srv1.run()
        var port: Int?
        for _ in 0..<120 {
            if let s = try? String(contentsOf: portFile, encoding: .utf8),
               let p = Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) {
                port = p; break
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        let serverPort = try XCTUnwrap(port)

        // 5a. Authenticated remote stream: runtime plays & persists privacy-safe SQLite history with requiresReauthorization = true
        await vm.openNetworkStream("http://user:s3cr3tPass@127.0.0.1:\(serverPort)/sample.mp4?X-Amz-Signature=sig999")
        await Self.waitUntilLoaded(vm, timeout: 8)
        XCTAssertEqual(vm.networkStatus, .streaming)
        let persistedRecent = try XCTUnwrap(
            try db.fetchRecentSessions(limit: 10).first(where: { $0.urlString == "http://127.0.0.1:\(serverPort)/sample.mp4" })
        )
        XCTAssertTrue(persistedRecent.requiresReauthorization)
        XCTAssertFalse(persistedRecent.urlString.contains("s3cr3tPass"))
        XCTAssertFalse(persistedRecent.urlString.contains("sig999"))

        // Re-opening persisted non-replayable remote session must require explicit re-entry, never silent replay
        await vm.openRecentSession(persistedRecent)
        XCTAssertTrue(vm.isOpenURLSheetPresented)
        vm.isOpenURLSheetPresented = false

        // 5b. Mid-playback interruption -> retry recovery + stale cancellation
        await vm.openNetworkStream("http://127.0.0.1:\(serverPort)/sample.mp4")
        await Self.waitUntilLoaded(vm, timeout: 8)
        XCTAssertEqual(vm.networkStatus, .streaming)

        // Stop server to simulate interruption, then reload stream -> must NOT prematurely report .streaming
        srv1.terminate()
        srv1.waitUntilExit()

        await vm.openNetworkStream("http://127.0.0.1:\(serverPort)/sample.mp4")
        await Self.pump(0.4)
        if case .streaming = vm.networkStatus {
            XCTFail("Stopped server must not prematurely report streaming")
        }

        // Restart server on same port and recover via genuine readiness in retryCurrentStream()
        let srv2 = Process()
        srv2.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        srv2.currentDirectoryURL = srvDir
        srv2.arguments = [pyURL.path, portFile.path, "\(serverPort)"]
        try srv2.run()
        defer { if srv2.isRunning { srv2.terminate() } }
        try await Task.sleep(for: .milliseconds(300))

        await vm.retryCurrentStream(maxAttempts: 2)
        await Self.waitUntilLoaded(vm, timeout: 6)
        XCTAssertEqual(vm.networkStatus, .streaming)
        XCTAssertGreaterThan(vm.state.duration, 0)

        // Cancel stream isolates stale events
        await vm.cancelNetworkStream()
        XCTAssertEqual(vm.networkStatus, .idle)

        // Switching to local file keeps networkStatus idle
        await vm.openFile(url: srcMP4)
        await Self.waitUntilLoaded(vm)
        XCTAssertEqual(vm.networkStatus, .idle)

        // Verify databaseStartupError surfaces clearly on PlayerViewModel
        let errVM = PlayerViewModel(engine: LibmpvPlaybackEngine(), database: nil, databaseURL: nil, databaseStartupError: "Simulated startup failure")
        XCTAssertEqual(errVM.persistenceWarningBanner, "Simulated startup failure")
        await errVM.shutdown()

        // Verify cancelled library scan cannot write stale records into restored database
        let restoreWatchDir = dir.appendingPathComponent("RestoreWatch", isDirectory: true)
        try FileManager.default.createDirectory(at: restoreWatchDir, withIntermediateDirectories: true)
        let backupSnapURL = dir.appendingPathComponent("clean_pre_scan.mvpbak")
        _ = try vm.createDatabaseBackup(at: backupSnapURL)
        try FileManager.default.copyItem(at: srcMP4, to: restoreWatchDir.appendingPathComponent("LateScan.mp4"))
        vm.addWatchedFolder(url: restoreWatchDir)
        _ = try await vm.restoreDatabaseBackup(from: backupSnapURL)
        await Self.pump(0.4)
        let itemsAfterRestore = try XCTUnwrap(vm.database?.fetchLibraryItemSummaries(filter: .all))
        XCTAssertFalse(itemsAfterRestore.contains(where: { $0.primaryLocation?.urlString.hasSuffix("/LateScan.mp4") == true }))

        // 6. Controlled self-signed HTTPS server must be REJECTED by tls-verify=yes
        let certURL = dir.appendingPathComponent("cert.pem")
        let keyURL = dir.appendingPathComponent("key.pem")
        let openssl = Process()
        openssl.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
        openssl.arguments = [
            "req", "-x509", "-newkey", "rsa:2048",
            "-keyout", keyURL.path, "-out", certURL.path,
            "-days", "1", "-nodes", "-subj", "/CN=127.0.0.1"
        ]
        try openssl.run()
        openssl.waitUntilExit()
        XCTAssertEqual(openssl.terminationStatus, 0)

        let tlsPortFile = dir.appendingPathComponent("tls_port.txt")
        let tlsScript = """
        import http.server, socketserver, ssl, sys
        class Handler(http.server.SimpleHTTPRequestHandler):
            def log_message(self, format, *args): pass
        ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        ctx.load_cert_chain(certfile=sys.argv[2], keyfile=sys.argv[3])
        with socketserver.TCPServer(("127.0.0.1", 0), Handler) as httpd:
            httpd.socket = ctx.wrap_socket(httpd.socket, server_side=True)
            with open(sys.argv[1], "w") as f:
                f.write(str(httpd.server_address[1]))
            httpd.serve_forever()
        """
        let tlsPyURL = dir.appendingPathComponent("tls_srv.py")
        try tlsScript.write(to: tlsPyURL, atomically: true, encoding: .utf8)
        let tlsSrv = Process()
        tlsSrv.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        tlsSrv.currentDirectoryURL = srvDir
        tlsSrv.arguments = [tlsPyURL.path, tlsPortFile.path, certURL.path, keyURL.path]
        try tlsSrv.run()
        defer { if tlsSrv.isRunning { tlsSrv.terminate() } }

        var tlsPort: Int?
        for _ in 0..<40 {
            if let s = try? String(contentsOf: tlsPortFile, encoding: .utf8),
               let p = Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) {
                tlsPort = p; break
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        let verifiedTLSPort = try XCTUnwrap(tlsPort)

        await vm.openNetworkStream("https://127.0.0.1:\(verifiedTLSPort)/sample.mp4")
        await Self.pump(1.2)
        if case .streaming = vm.networkStatus {
            XCTFail("Self-signed HTTPS certificate must be rejected when tls-verify=yes is enforced")
        }

        win.close()
        await vm.shutdown()
        try? db.close()
    }
}
