import AppKit
import Combine
import Domain
import Foundation
import GRDB
import MediaServices
import Persistence
import Playback
@testable import PlayerUI
import XCTest

final class RC8PerformanceAndIconTests: XCTestCase {

    @MainActor
    func testStartupSnapshotMatchesIndividualQueries() throws {
        let db = try AppDatabase.makeInMemory()
        var prefs = PlayerPreferences()
        prefs.preferredPlaybackSpeed = 1.5
        prefs.defaultVolume = 0.65
        try db.savePreferences(prefs)
        try db.saveZoomPersistencePolicy(.perVideo)
        try db.upsertRecentSession(RecentMediaSessionRecord(
            urlString: "file:///tmp/rc8_sample.mp4",
            title: "RC8 Sample",
            lastPositionSeconds: 42.0,
            durationSeconds: 300.0
        ))

        let snapshot = try db.loadStartupSnapshot(recentLimit: 12)
        XCTAssertEqual(snapshot.preferences.preferredPlaybackSpeed, 1.5, accuracy: 0.001)
        XCTAssertEqual(snapshot.preferences.defaultVolume, 0.65, accuracy: 0.001)
        XCTAssertEqual(snapshot.zoomPersistencePolicy, .perVideo)
        XCTAssertEqual(snapshot.recentSessions.count, 1)
        XCTAssertEqual(snapshot.recentSessions.first?.title, "RC8 Sample")
        XCTAssertFalse(snapshot.videoPresets.isEmpty)
        XCTAssertFalse(snapshot.audioPresets.isEmpty)
        XCTAssertFalse(snapshot.playbackProfiles.isEmpty)
    }

    @MainActor
    func testStudyClockAndHoverPreviewDoNotInvalidatePlayerViewModel() throws {
        let db = try AppDatabase.makeInMemory()
        let engine = RC8TestPlaybackEngine()
        let vm = PlayerViewModel(engine: engine, database: db)

        var vmChanges = 0
        var studyClockChanges = 0
        var hoverChanges = 0
        var cancellables = Set<AnyCancellable>()

        vm.objectWillChange.sink { vmChanges += 1 }.store(in: &cancellables)
        vm.studyClock.objectWillChange.sink { studyClockChanges += 1 }.store(in: &cancellables)
        vm.hoverPreview.objectWillChange.sink { hoverChanges += 1 }.store(in: &cancellables)

        for sec in 1...10 {
            vm.studyClock.elapsedSeconds = TimeInterval(sec)
        }
        vm.hoverPreview.isLoading = true
        vm.hoverPreview.thumbnailTime = 15.0
        vm.hoverPreview.thumbnail = NSImage(size: NSSize(width: 16, height: 9))
        vm.hoverPreview.isLoading = false

        XCTAssertEqual(vmChanges, 0, "StudyClockModel and HoverPreviewModel must never trigger PlayerViewModel.objectWillChange")
        XCTAssertEqual(studyClockChanges, 10)
        XCTAssertEqual(hoverChanges, 4)
    }

    @MainActor
    func testMemoryPressureEvictsPosterAndHoverCaches() throws {
        let db = try AppDatabase.makeInMemory()
        let engine = RC8TestPlaybackEngine()
        let vm = PlayerViewModel(engine: engine, database: db)

        let id = UUID()
        vm.libraryPosterCache[id] = NSImage(size: NSSize(width: 32, height: 18))
        vm.hoverPreview.thumbnail = NSImage(size: NSSize(width: 32, height: 18))
        vm.hoverPreview.thumbnailTime = 12.0
        vm.hoverPreview.isLoading = true

        vm.handleMemoryPressure()

        XCTAssertTrue(vm.libraryPosterCache.isEmpty)
        XCTAssertNil(vm.hoverPreview.thumbnail)
        XCTAssertNil(vm.hoverPreview.thumbnailTime)
        XCTAssertFalse(vm.hoverPreview.isLoading)
    }

    @MainActor
    func testParallelLoadPreservesGate6AReplacedAtPathIsolation() async throws {
        let db = try AppDatabase.makeInMemory()
        let engine = RC8TestPlaybackEngine()
        let vm = PlayerViewModel(engine: engine, database: db)

        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("rc8_gate6a_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let mediaURL = tmpDir.appendingPathComponent("lecture.mp4")
        try Data(repeating: 0x11, count: 64 * 1024).write(to: mediaURL)

        await vm.openFile(url: mediaURL)
        let firstID = try XCTUnwrap(vm.activeMediaItemID)
        _ = vm.addQuickBookmark(title: "Original Bookmark")
        XCTAssertEqual(vm.studyBookmarks.count, 1)

        // Replace file at the exact same path with completely different content.
        try Data(repeating: 0x7A, count: 96 * 1024).write(to: mediaURL, options: .atomic)
        await vm.openFile(url: mediaURL)

        XCTAssertNotNil(vm.pendingIdentityResolution)
        XCTAssertNil(vm.activeMediaItemID, "Replaced-at-path media must not silently inherit prior study ID")
        XCTAssertTrue(vm.studyBookmarks.isEmpty, "Prior bookmarks must not leak onto replaced media")
        XCTAssertNotEqual(firstID, UUID())
    }

    func testSQLiteHotQueriesUseIndexes() throws {
        let db = try AppDatabase.makeInMemory()
        let plans: [String] = try db.dbWriter.read { conn in
            let queries = [
                "EXPLAIN QUERY PLAN SELECT * FROM media_locations WHERE urlString = 'file:///a.mp4'",
                "EXPLAIN QUERY PLAN SELECT * FROM media_items WHERE contentFingerprint = 'fp'",
                "EXPLAIN QUERY PLAN SELECT * FROM media_items WHERE isLibraryMember = 1 ORDER BY title",
                "EXPLAIN QUERY PLAN SELECT * FROM study_notes WHERE mediaItemID = 'id' ORDER BY timestampSec",
                "EXPLAIN QUERY PLAN SELECT * FROM transcript_segments WHERE mediaItemID = 'id' ORDER BY startSec"
            ]
            return try queries.map { q in
                let rows = try Row.fetchAll(conn, sql: q)
                return rows.compactMap { $0["detail"] as String? }.joined(separator: " | ")
            }
        }
        for plan in plans {
            XCTAssertTrue(plan.contains("USING INDEX"), "Expected indexed lookup, got: \(plan)")
        }
    }

    func testAppIconBundleJSONAndAssetsAreValid() throws {
        let testFile = URL(fileURLWithPath: #filePath)
        let repoRoot = testFile
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let iconDir = repoRoot.appendingPathComponent("Resources/AppIcon.icon", isDirectory: true)
        let jsonURL = iconDir.appendingPathComponent("icon.json")
        let data = try Data(contentsOf: jsonURL)
        let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        XCTAssertNotNil(obj?["groups"])
        for asset in ["plane_back.svg", "sapphire_core.svg", "plane_front.svg"] {
            let svgURL = iconDir.appendingPathComponent("Assets/\(asset)")
            XCTAssertTrue(FileManager.default.fileExists(atPath: svgURL.path), "Missing SVG layer: \(asset)")
        }
    }
}

private final class RC8TestPlaybackEngine: PlaybackEngine {
    let engineIdentifier = "rc8-test-mock"
    func makeSession() async throws -> any PlaybackSession {
        RC8TestPlaybackSession()
    }
}

private final class RC8TestPlaybackSession: PlaybackSession, @unchecked Sendable {
    let stateStream: AsyncStream<PlaybackState>
    let eventStream: AsyncStream<PlaybackEvent>
    let capabilitiesStream: AsyncStream<PlaybackCapabilities>
    private let sCont: AsyncStream<PlaybackState>.Continuation
    private let eCont: AsyncStream<PlaybackEvent>.Continuation
    private let cCont: AsyncStream<PlaybackCapabilities>.Continuation
    private var state = PlaybackState()
    var activeMediaGeneration: UInt64 = 0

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

    @MainActor func makeRenderHost() -> any VideoRenderHost { RC8DummyRenderHost() }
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
    func seek(to seconds: TimeInterval, mode: SeekMode) async throws {}
    func stepFrameForward() async throws {}
    func stepFrameBackward() async throws {}
    func setPlaybackRate(_ rate: Double) async throws { state.playbackRate = rate }
    func setPitchPreservation(_ enabled: Bool) async throws { state.isPitchPreserved = enabled }
    func setVolume(_ normalized: Double) async throws { state.volume = normalized }
    func setMuted(_ muted: Bool) async throws { state.isMuted = muted }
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
    func seek(to seconds: TimeInterval, mode: SeekMode, generation: UInt64) async throws {}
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
private final class RC8DummyRenderHost: NSView, VideoRenderHost {
    var hostView: NSView { self }
}
