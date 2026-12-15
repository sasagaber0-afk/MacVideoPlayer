import AppKit
import Domain
import Foundation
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

        // 2. Seeking, Volume, Mute
        await viewModel.seek(to: 2.5, mode: .exact)
        await Self.pump(0.2)
        XCTAssertGreaterThanOrEqual(viewModel.state.currentTime, 2.0)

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

        // 5. A-B Loop cycle
        await viewModel.setABLoopA(at: 1.0)
        XCTAssertEqual(viewModel.state.abLoopA, 1.0)
        await viewModel.setABLoopB(at: 2.2)
        XCTAssertEqual(viewModel.state.abLoopB, 2.2)
        await viewModel.clearABLoop()
        XCTAssertNil(viewModel.state.abLoopA)
        XCTAssertNil(viewModel.state.abLoopB)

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

        // Exercise SettingsView, ShortcutsReferenceSheet, DiagnosticsSheetView, QueueDrawerView hosting
        let settingsHosting = NSHostingView(rootView: SettingsView(viewModel: viewModel))
        settingsHosting.frame = NSRect(x: 0, y: 0, width: 500, height: 380)
        settingsHosting.layoutSubtreeIfNeeded()

        let shortcutsHosting = NSHostingView(rootView: ShortcutsReferenceSheet())
        shortcutsHosting.frame = NSRect(x: 0, y: 0, width: 500, height: 480)
        shortcutsHosting.layoutSubtreeIfNeeded()

        let diagHosting = NSHostingView(rootView: DiagnosticsSheetView(viewModel: viewModel))
        diagHosting.frame = NSRect(x: 0, y: 0, width: 520, height: 400)
        diagHosting.layoutSubtreeIfNeeded()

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
    }
}
