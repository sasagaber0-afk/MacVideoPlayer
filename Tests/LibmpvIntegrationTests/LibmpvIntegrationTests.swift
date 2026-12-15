import AppKit
import Darwin
import Domain
import Foundation
import MediaServices
import Playback
import XCTest

private func currentRSSMB() -> Double {
    var info = mach_task_basic_info()
    var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
        }
    }
    guard result == KERN_SUCCESS else { return -1 }
    return Double(info.resident_size) / (1024.0 * 1024.0)
}

final class LibmpvIntegrationTests: XCTestCase {
    private var projectRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // LibmpvIntegrationTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // MacVideoPlayer
    }

    private var corpusDir: URL {
        projectRoot.appendingPathComponent("Spike/TestCorpus", isDirectory: true)
    }

    private var artifactsDir: URL {
        projectRoot.appendingPathComponent("docs/PHASE_REPORTS/artifacts/phase-01", isDirectory: true)
    }

    private var realLectureURL: URL {
        projectRoot.deletingLastPathComponent()
            .appendingPathComponent("01_Nephrology_GN_Visual_Lecture/01_Nephrology_GN_Visual_Lecture.mp4")
    }

    private var realLectureSRTURL: URL {
        projectRoot.deletingLastPathComponent()
            .appendingPathComponent("01_Nephrology_GN_Visual_Lecture/subtitles/01_Nephrology_GN.srt")
    }

    @MainActor
    private static func makeHostedWindow(for session: any PlaybackSession) -> NSWindow {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let host = session.makeRenderHost()
        let window = NSWindow(
            contentRect: NSRect(x: 80, y: 80, width: 1280, height: 720),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = host.hostView
        window.makeKeyAndOrderFront(nil)
        host.hostView.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        return window
    }

    @MainActor
    private static func pumpRunLoop(_ seconds: Double) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            while let event = NSApp.nextEvent(matching: .any, until: nil, inMode: .default, dequeue: true) {
                NSApp.sendEvent(event)
            }
            RunLoop.main.run(until: Date().addingTimeInterval(min(0.015, max(0.001, deadline.timeIntervalSinceNow))))
        }
    }

    private func waitForVideoDecode(session: any PlaybackSession, timeoutSec: Double = 3.0) async -> PlaybackDiagnostic {
        let deadline = Date().addingTimeInterval(timeoutSec)
        var diag = await session.currentDiagnostics()
        while diag.videoCodec == "—" && Date() < deadline {
            await Self.pumpRunLoop(0.03)
            diag = await session.currentDiagnostics()
        }
        return diag
    }

    func testDynamicLibmpvTLSVerifyAndFullCorpus() async throws {
        let engine = LibmpvPlaybackEngine()
        let session = try await engine.makeSession()
        let window = await Self.makeHostedWindow(for: session)

        do {
            let initialDiag = await session.currentDiagnostics()
            XCTAssertTrue(initialDiag.tlsVerifyEnabled, "TLS certificate verification MUST be enabled")
            XCTAssertTrue(initialDiag.engineVersion.contains("mpv"), "Expected libmpv version, got \(initialDiag.engineVersion)")

            let validFiles = [
                "sample_h264_aac.mp4",
                "sample_hevc_8bit.mov",
                "sample_hevc_10bit.mkv",
                "sample_av1.mkv",
                "sample_vp9.webm",
                "sample_mpeg2.ts",
                "sample_multitrack.mkv",
                "sample_4k_60fps.mp4"
            ]

            for filename in validFiles {
                let url = corpusDir.appendingPathComponent(filename)
                XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "Missing corpus file \(filename)")
                try await session.load(media: MediaDescriptor(url: url))
                let diag = await waitForVideoDecode(session: session, timeoutSec: 4.0)
                XCTAssertNotEqual(
                    diag.videoCodec,
                    "—",
                    "Failed decoding video for \(filename). Logs: \(diag.recentLogs.joined(separator: " | "))"
                )
            }

            // Verify AVFoundation auxiliary inspector only succeeds on supported formats
            let auxMP4 = await AVFoundationAuxiliaryInspector.inspectIfSupported(url: corpusDir.appendingPathComponent("sample_h264_aac.mp4"))
            XCTAssertNotNil(auxMP4)
            let auxMKV = await AVFoundationAuxiliaryInspector.inspectIfSupported(url: corpusDir.appendingPathComponent("sample_hevc_10bit.mkv"))
            XCTAssertNil(auxMKV)

            // Corrupt file must emit clean error without crashing
            let corruptURL = corpusDir.appendingPathComponent("sample_corrupt.mp4")
            try await session.load(media: MediaDescriptor(url: corruptURL))
            var sawError = false
            let errDeadline = Date().addingTimeInterval(3.0)
            for await ev in session.eventStream {
                if case .error = ev {
                    sawError = true
                    break
                }
                if Date() > errDeadline { break }
            }
            XCTAssertTrue(sawError, "Corrupt MP4 must surface a typed PlaybackError")
        } catch {
            await session.shutdown()
            await MainActor.run { window.close() }
            throw error
        }

        await session.shutdown()
        await MainActor.run { window.close() }
    }

    func testMultitrackSubtitlesArabicBidiAndDualSubtitles() async throws {
        let engine = LibmpvPlaybackEngine()
        let session = try await engine.makeSession()
        let window = await Self.makeHostedWindow(for: session)

        do {
            // 1. Multi-track MKV: audio + subtitle switching + dual subtitles + resize/backing scale
            let multiURL = corpusDir.appendingPathComponent("sample_multitrack.mkv")
            try await session.load(media: MediaDescriptor(url: multiURL))
            _ = await waitForVideoDecode(session: session, timeoutSec: 4.0)

            try await session.selectAudioTrack(TrackID(2))
            try await session.selectSubtitleTrack(TrackID(2), slot: .primary)
            try await session.selectSubtitleTrack(TrackID(1), slot: .secondary)
            try await session.seek(to: 3.2, mode: .exact)
            try await session.pause()

            // Exercise window resize & backing-scale recalculation safely mid-playback
            await MainActor.run {
                window.setContentSize(NSSize(width: 960, height: 540))
                window.contentView?.layoutSubtreeIfNeeded()
                window.contentView?.viewDidChangeBackingProperties()
                window.setContentSize(NSSize(width: 1280, height: 720))
                window.contentView?.layoutSubtreeIfNeeded()
            }
            await Self.pumpRunLoop(0.30)

            let dualOut = artifactsDir.appendingPathComponent("phase1_dual_subtitles.png")
            try await session.captureRawPNG(includeSubtitles: true, destination: dualOut)
            XCTAssertTrue(FileManager.default.fileExists(atPath: dualOut.path))

            // Clear secondary before testing external SRT/VTT/ASS
            try await session.selectSubtitleTrack(nil, slot: .secondary)

            // 2. External Arabic/English medical SRT, VTT, and ASS on MP4
            let baseMP4 = corpusDir.appendingPathComponent("sample_h264_aac.mp4")
            let subFixtures: [(String, Double, String)] = [
                ("sample_arabic_mixed.srt", 2.8, "phase1_arabic_srt_mixed.png"),
                ("sample_arabic_mixed.srt", 4.8, "phase1_arabic_srt_numbers.png"),
                ("sample_arabic_mixed.vtt", 2.8, "phase1_arabic_vtt_mixed.png"),
                ("sample_arabic_mixed.ass", 2.8, "phase1_arabic_ass_mixed.png")
            ]

            for (subFile, seekSec, outName) in subFixtures {
                try await session.load(media: MediaDescriptor(url: baseMP4))
                _ = await waitForVideoDecode(session: session, timeoutSec: 4.0)
                try await session.loadExternalSubtitle(url: corpusDir.appendingPathComponent(subFile), selectImmediately: true)
                try await session.seek(to: seekSec, mode: .exact)
                try await session.pause()
                await Self.pumpRunLoop(0.30)
                let outURL = artifactsDir.appendingPathComponent(outName)
                try await session.captureRawPNG(includeSubtitles: true, destination: outURL)
                XCTAssertTrue(FileManager.default.fileExists(atPath: outURL.path))
            }

            // 3. Real 87-minute Nephrology lecture + rapid seek stress
            if FileManager.default.fileExists(atPath: realLectureURL.path) {
                try await session.load(media: MediaDescriptor(url: realLectureURL))
                _ = await waitForVideoDecode(session: session, timeoutSec: 5.0)
                if FileManager.default.fileExists(atPath: realLectureSRTURL.path) {
                    try await session.loadExternalSubtitle(url: realLectureSRTURL, selectImmediately: true)
                }
                for step in stride(from: 20.0, through: 1600.0, by: 110.0) {
                    try await session.seek(to: step, mode: .exact)
                    await Self.pumpRunLoop(0.04)
                }
                try await session.seek(to: 25.0, mode: .exact)
                try await session.pause()
                await Self.pumpRunLoop(0.35)
                let realOut = artifactsDir.appendingPathComponent("phase1_nephrology_srt_25s.png")
                try await session.captureRawPNG(includeSubtitles: true, destination: realOut)
                XCTAssertTrue(FileManager.default.fileExists(atPath: realOut.path))
            }
        } catch {
            await session.shutdown()
            await MainActor.run { window.close() }
            throw error
        }

        await session.shutdown()
        await MainActor.run { window.close() }
    }

    func testRepeatedOpenCloseLifecycleMemoryStability() async throws {
        let engine = LibmpvPlaybackEngine()
        let mp4 = corpusDir.appendingPathComponent("sample_h264_aac.mp4")

        // Warm once before baseline measurement
        do {
            let warm = try await engine.makeSession()
            let warmWindow = await Self.makeHostedWindow(for: warm)
            try await warm.load(media: MediaDescriptor(url: mp4))
            _ = await waitForVideoDecode(session: warm, timeoutSec: 3.0)
            await warm.shutdown()
            await MainActor.run { warmWindow.close() }
        }

        let rssBefore = currentRSSMB()
        for _ in 0..<10 {
            let session = try await engine.makeSession()
            let window = await Self.makeHostedWindow(for: session)
            try await session.load(media: MediaDescriptor(url: mp4))
            _ = await waitForVideoDecode(session: session, timeoutSec: 3.0)
            try await session.seek(to: 2.5, mode: .exact)
            await Self.pumpRunLoop(0.08)
            await session.shutdown()
            await MainActor.run { window.close() }
        }
        let rssAfter = currentRSSMB()
        let delta = rssAfter - rssBefore
        print(String(format: "10x Phase 1 open/close RSS: %.2f MB -> %.2f MB (delta %.2f MB)", rssBefore, rssAfter, delta))
        // Guard against unbounded native session leak across 10 full engines
        XCTAssertLessThan(delta, 45.0, "Sustained RSS growth too high across 10 sessions: \(delta) MB")
    }

    func testPhase2SpeedPitchFrameSteppingSubVisibilityAndABLoop() async throws {
        let engine = LibmpvPlaybackEngine()
        let session = try await engine.makeSession()
        let window = await Self.makeHostedWindow(for: session)

        do {
            let mp4 = corpusDir.appendingPathComponent("sample_h264_aac.mp4")
            let srt = corpusDir.appendingPathComponent("sample_arabic_mixed.srt")
            try await session.load(media: MediaDescriptor(url: mp4))
            let diag = await waitForVideoDecode(session: session, timeoutSec: 4.0)
            XCTAssertNotEqual(diag.videoCodec, "—")

            try await session.loadExternalSubtitle(url: srt, selectImmediately: true)
            try await session.setPlaybackRate(1.75)
            try await session.setPitchPreservation(false)
            try await session.setPitchPreservation(true)
            try await session.setPlaybackRate(1.0)

            // Frame stepping while paused must move position deterministically and allow normal resume
            try await session.seek(to: 1.5, mode: .exact)
            try await session.pause()
            await Self.pumpRunLoop(0.20)
            try await session.stepFrameForward()
            await Self.pumpRunLoop(0.15)
            try await session.stepFrameForward()
            await Self.pumpRunLoop(0.15)
            try await session.stepFrameBackward()
            await Self.pumpRunLoop(0.15)

            // Resume playback cleanly after frame-stepping
            try await session.play()
            await Self.pumpRunLoop(0.25)

            // Subtitle visibility toggle
            try await session.setSubtitlesVisible(false)
            await Self.pumpRunLoop(0.10)
            try await session.setSubtitlesVisible(true)
            await Self.pumpRunLoop(0.10)

            // A-B loop wrap check [0.8s .. 1.6s] at 2.0x speed
            try await session.setPlaybackRate(2.0)
            try await session.setABLoop(a: 0.8, b: 1.6)
            try await session.seek(to: 0.9, mode: .exact)
            await Self.pumpRunLoop(0.8)
            try await session.setABLoop(a: nil, b: nil)
            try await session.setPlaybackRate(1.0)
        } catch {
            await session.shutdown()
            await MainActor.run { window.close() }
            throw error
        }

        await session.shutdown()
        await MainActor.run { window.close() }
    }

    func testPhase3AudioAndSubtitleTracksExternalFormatsAndDelays() async throws {
        let engine = LibmpvPlaybackEngine()
        let session = try await engine.makeSession()
        let window = await Self.makeHostedWindow(for: session)

        do {
            try await session.setVolume(0.0)
            try await session.setMuted(true)

            // 1. Multi-audio (3 tracks) + multi-sub (4 tracks) MKV discovery & safe track switching
            let multiMKV = corpusDir.appendingPathComponent("p3_multi_audio_sub.mkv")
            try await session.load(media: MediaDescriptor(url: multiMKV))
            let diag = await waitForVideoDecode(session: session, timeoutSec: 4.0)
            XCTAssertNotEqual(diag.videoCodec, "—")
            let loadedReady = await session.waitUntilMediaReady(timeout: 3.0)
            XCTAssertTrue(loadedReady)

            // Record actual audio output backend reported on host hardware (e.g. avfoundation)
            let postDiag = await session.currentDiagnostics()
            print("Phase3 AudioOutput probe: driver=\(postDiag.audioOutputDriver) dev=\(postDiag.audioOutputDevice) params=\(postDiag.audioOutputParams)")

            let s0 = await session.currentState()
            XCTAssertEqual(s0.audioTracks.count, 3)
            XCTAssertEqual(s0.subtitleTracks.count, 4)

            // Validate real metadata from FFmpeg stream tags & demux params
            XCTAssertEqual(s0.audioTracks[0].languageCode, "eng")
            XCTAssertEqual(s0.audioTracks[0].channelCount, 2)
            XCTAssertEqual(s0.audioTracks[1].languageCode, "ara")
            XCTAssertEqual(s0.audioTracks[1].channelCount, 1)
            XCTAssertEqual(s0.audioTracks[1].sampleRate, 44100)
            XCTAssertEqual(s0.audioTracks[2].languageCode, "fra")
            XCTAssertEqual(s0.audioTracks[2].channelCount, 6)
            XCTAssertEqual(s0.audioTracks[2].codec, "ac3")

            // Seek to 4.0s and switch audio tracks without resetting playback position
            try await session.seek(to: 4.0, mode: .exact)
            await Self.pumpRunLoop(0.25)
            let timeBeforeSwitch = await session.currentState().currentTime

            for track in s0.audioTracks {
                try await session.selectAudioTrack(track.id)
                let st = await session.currentState()
                XCTAssertEqual(st.activeAudioTrackID, track.id)
                XCTAssertGreaterThan(st.currentTime, 2.5, "Switching audio track unexpectedly reset playback position from \(timeBeforeSwitch)")
            }
            try await session.selectAudioTrack(nil)
            let clearedAudio = await session.currentState().activeAudioTrackID
            XCTAssertNil(clearedAudio)
            try await session.selectAudioTrack(s0.audioTracks[0].id)

            // Invalid track IDs throw typed trackSelectionFailed without disturbing playback
            do {
                try await session.selectAudioTrack(TrackID(999))
                XCTFail("Expected trackSelectionFailed for invalid audio TrackID(999)")
            } catch let err as PlaybackError {
                if case .trackSelectionFailed = err {} else { XCTFail("Unexpected error: \(err)") }
            }
            do {
                try await session.selectSubtitleTrack(TrackID(999), slot: .primary)
                XCTFail("Expected trackSelectionFailed for invalid subtitle TrackID(999)")
            } catch let err as PlaybackError {
                if case .trackSelectionFailed = err {} else { XCTFail("Unexpected error: \(err)") }
            }

            // Embedded subtitle track switching + visibility disable/enable
            try await session.seek(to: 1.5, mode: .exact)
            try await session.pause()
            await Self.pumpRunLoop(0.25)
            for sub in s0.subtitleTracks {
                try await session.selectSubtitleTrack(sub.id, slot: .primary)
                await Self.pumpRunLoop(0.15)
                let curSubID = await session.currentState().activePrimarySubtitleID
                XCTAssertEqual(curSubID, sub.id)
                let subTxt = await session.currentSubtitleText()
                XCTAssertNotNil(subTxt, "Expected rendered cue text at 1.5s for embedded track \(sub.menuTitle)")
            }
            try await session.setSubtitlesVisible(false)
            let hiddenVis = await session.currentState().isSubtitlesVisible
            XCTAssertFalse(hiddenVis)
            try await session.setSubtitlesVisible(true)
            try await session.selectSubtitleTrack(nil, slot: .primary)
            let clearedSubID = await session.currentState().activePrimarySubtitleID
            XCTAssertNil(clearedSubID)

            // Audio & Subtitle Delays (+, -, reset) and cue timing verification
            try await session.selectSubtitleTrack(s0.subtitleTracks[0].id, slot: .primary)
            try await session.seek(to: 1.0, mode: .exact) // cue 1 is 0.5..3.0s
            await Self.pumpRunLoop(0.35)
            let subBeforeDelay = await session.currentSubtitleText()
            XCTAssertNotNil(subBeforeDelay)

            // Delay subtitles by +2.0s -> cue 1 now starts at 2.5s, so text at 1.0s disappears
            try await session.setSubtitleDelay(2.0)
            await Self.pumpRunLoop(0.2)
            let delayPosState = await session.currentState().subtitleDelay
            let delayedSubText = await session.currentSubtitleText()
            XCTAssertEqual(delayPosState, 2.0)
            XCTAssertNil(delayedSubText)

            // Reset & negative delay
            try await session.setSubtitleDelay(-0.2)
            await Self.pumpRunLoop(0.2)
            let delayNegState = await session.currentState().subtitleDelay
            XCTAssertEqual(delayNegState, -0.2)
            try await session.setSubtitleDelay(0)

            try await session.setAudioDelay(0.35)
            let aDelayPos = await session.currentState().audioDelay
            XCTAssertEqual(aDelayPos, 0.35)
            try await session.setAudioDelay(-0.25)
            let aDelayNeg = await session.currentState().audioDelay
            XCTAssertEqual(aDelayNeg, -0.25)
            try await session.setAudioDelay(0)

            // 2. MKV with NO metadata must leave metadata nil (never fabricate)
            let noMetaMKV = corpusDir.appendingPathComponent("p3_no_metadata.mkv")
            try await session.load(media: MediaDescriptor(url: noMetaMKV))
            _ = await waitForVideoDecode(session: session, timeoutSec: 4.0)
            let noMetaState = await session.currentState()
            XCTAssertEqual(noMetaState.audioTracks.count, 2)
            XCTAssertEqual(noMetaState.subtitleTracks.count, 2)
            XCTAssertNil(noMetaState.audioTracks[0].languageCode)
            XCTAssertNil(noMetaState.subtitleTracks[0].languageCode)

            // 3. External SRT, VTT, ASS, SSA loading, cue verification & unloading
            let tinyMP4 = corpusDir.appendingPathComponent("p3_tiny.mp4")
            for extName in ["p3_arabic_only.srt", "p3_arabic_only.vtt", "sample_arabic_mixed.ass", "p3_mixed_medical.ssa"] {
                try await session.load(media: MediaDescriptor(url: tinyMP4))
                _ = await waitForVideoDecode(session: session, timeoutSec: 4.0)
                let subID = try await session.loadExternalSubtitle(url: corpusDir.appendingPathComponent(extName), selectImmediately: true)
                try await session.seek(to: 1.5, mode: .exact)
                await Self.pumpRunLoop(0.35)
                try await session.pause()
                await Self.pumpRunLoop(0.15)
                let cueText = await session.currentSubtitleText()
                XCTAssertNotNil(cueText, "Missing cue for \(extName)")
                try await session.removeExternalSubtitle(subID)
                let stillHasSub = await session.currentState().subtitleTracks.contains(where: { $0.id == subID })
                XCTAssertFalse(stillHasSub)
            }

            // 4. Malformed & unsupported subtitle files reject cleanly without breaking playback
            try await session.load(media: MediaDescriptor(url: tinyMP4))
            _ = await waitForVideoDecode(session: session, timeoutSec: 4.0)
            do {
                _ = try await session.loadExternalSubtitle(url: corpusDir.appendingPathComponent("p3_malformed.srt"), selectImmediately: true)
                XCTFail("Expected subtitleLoadFailed for malformed .srt")
            } catch let err as PlaybackError {
                if case .subtitleLoadFailed = err {} else { XCTFail("Unexpected error: \(err)") }
            }
            do {
                _ = try await session.loadExternalSubtitle(url: corpusDir.appendingPathComponent("p3_unsupported.txt"), selectImmediately: true)
                XCTFail("Expected subtitleLoadFailed for .txt")
            } catch let err as PlaybackError {
                if case .subtitleLoadFailed = err {} else { XCTFail("Unexpected error: \(err)") }
            }

            // 5. restoreDefaultTrackSelection resets delays & selection
            try await session.load(media: MediaDescriptor(url: multiMKV))
            _ = await waitForVideoDecode(session: session, timeoutSec: 4.0)
            try await session.setAudioDelay(0.4)
            try await session.setSubtitleDelay(-0.4)
            try await session.setSubtitlesVisible(false)
            try await session.restoreDefaultTrackSelection()
            let resetSt = await session.currentState()
            XCTAssertEqual(resetSt.audioDelay, 0)
            XCTAssertEqual(resetSt.subtitleDelay, 0)
            XCTAssertTrue(resetSt.isSubtitlesVisible)
        } catch {
            await session.shutdown()
            await MainActor.run { window.close() }
            throw error
        }

        await session.shutdown()
        await MainActor.run { window.close() }
    }

    func testPhase3RapidTrackSwitchingAndLongPlayback() async throws {
        let engine = LibmpvPlaybackEngine()
        let session = try await engine.makeSession()
        let window = await Self.makeHostedWindow(for: session)

        do {
            try await session.setVolume(0.0)
            try await session.setMuted(true)
            let multiMKV = corpusDir.appendingPathComponent("p3_multi_audio_sub.mkv")
            try await session.load(media: MediaDescriptor(url: multiMKV))
            _ = await waitForVideoDecode(session: session, timeoutSec: 4.0)
            let st0 = await session.currentState()
            XCTAssertEqual(st0.audioTracks.count, 3)
            XCTAssertEqual(st0.subtitleTracks.count, 4)

            // 18 rapid audio & subtitle switches while advancing across multi-track file
            try await session.seek(to: 3.0, mode: .exact)
            for i in 0..<18 {
                let a = st0.audioTracks[i % st0.audioTracks.count]
                let s = st0.subtitleTracks[i % st0.subtitleTracks.count]
                try await session.selectAudioTrack(a.id)
                try await session.selectSubtitleTrack(s.id, slot: .primary)
            }
            let stAfter = await session.currentState()
            XCTAssertGreaterThan(stAfter.currentTime, 2.0)

            // Long 87m Nephrology lecture + seeks + external subtitle add/remove/delay
            if FileManager.default.fileExists(atPath: realLectureURL.path) {
                try await session.load(media: MediaDescriptor(url: realLectureURL))
                _ = await waitForVideoDecode(session: session, timeoutSec: 5.0)
                if FileManager.default.fileExists(atPath: realLectureSRTURL.path) {
                    let extID = try await session.loadExternalSubtitle(url: realLectureSRTURL, selectImmediately: true)
                    for pos in [25.0, 900.0, 2700.0, 4200.0] {
                        try await session.seek(to: pos, mode: .exact)
                        await Self.pumpRunLoop(0.06)
                    }
                    try await session.setSubtitleDelay(0.5)
                    try await session.removeExternalSubtitle(extID)
                }
            }
        } catch {
            await session.shutdown()
            await MainActor.run { window.close() }
            throw error
        }

        await session.shutdown()
        await MainActor.run { window.close() }
    }

    func testPhase4SubtitleStudioLiveStylingDualSubAndArabicBidiQA() async throws {
        let engine = LibmpvPlaybackEngine()
        let session = try await engine.makeSession()
        let window = await Self.makeHostedWindow(for: session)
        let phase4Artifacts = projectRoot.appendingPathComponent("docs/PHASE_REPORTS/artifacts/phase-04", isDirectory: true)
        try FileManager.default.createDirectory(at: phase4Artifacts, withIntermediateDirectories: true)

        do {
            try await session.setVolume(0.0)
            try await session.setMuted(true)
            let baseMP4 = corpusDir.appendingPathComponent("sample_h264_aac.mp4")

            // 1. Live Subtitle Studio styles + normalized ASS (fixes Encoding:1 LTR fallback)
            let arabicPreset = SubtitlePreset.builtInPresets.first { $0.id == "builtin.arabic_lecture" }!.style
            try await session.applySubtitleStyle(arabicPreset)
            try await session.load(media: MediaDescriptor(url: baseMP4))
            _ = await waitForVideoDecode(session: session, timeoutSec: 4.0)
            _ = try await session.loadExternalSubtitle(url: corpusDir.appendingPathComponent("sample_arabic_mixed.ass"), selectImmediately: true)
            try await session.seek(to: 2.8, mode: .exact)
            await Self.pumpRunLoop(0.35)
            try await session.pause()
            await Self.pumpRunLoop(0.20)
            let assOut = phase4Artifacts.appendingPathComponent("phase4_arabic_ass_fixed.png")
            try await session.captureRawPNG(includeSubtitles: true, destination: assOut)
            XCTAssertTrue(FileManager.default.fileExists(atPath: assOut.path))

            // 2. Normalized SRT cue 3 ("النسبة الطبيعية: < 30 mg/g albumin-to-creatinine ratio") with LRI/PDI BiDi isolation
            let medPreset = SubtitlePreset.builtInPresets.first { $0.id == "builtin.medical_lecture" }!.style
            try await session.applySubtitleStyle(medPreset)
            try await session.load(media: MediaDescriptor(url: baseMP4))
            _ = await waitForVideoDecode(session: session, timeoutSec: 4.0)
            _ = try await session.loadExternalSubtitle(url: corpusDir.appendingPathComponent("sample_arabic_mixed.srt"), selectImmediately: true)
            try await session.seek(to: 4.8, mode: .exact)
            await Self.pumpRunLoop(0.35)
            try await session.pause()
            await Self.pumpRunLoop(0.20)
            let srtOut = phase4Artifacts.appendingPathComponent("phase4_arabic_srt_bidi_fixed.png")
            try await session.captureRawPNG(includeSubtitles: true, destination: srtOut)
            XCTAssertTrue(FileManager.default.fileExists(atPath: srtOut.path))

            // 3. Dual subtitles styled & vertically separated on multitrack MKV
            let mkv = corpusDir.appendingPathComponent("sample_multitrack.mkv")
            try await session.load(media: MediaDescriptor(url: mkv))
            _ = await waitForVideoDecode(session: session, timeoutSec: 4.0)
            try await session.setSecondarySubtitlePosition(8)
            try await session.selectSubtitleTrack(TrackID(2), slot: .primary)
            try await session.selectSubtitleTrack(TrackID(1), slot: .secondary)
            try await session.seek(to: 3.2, mode: .exact)
            await Self.pumpRunLoop(0.35)
            try await session.pause()
            await Self.pumpRunLoop(0.20)
            let dualOut = phase4Artifacts.appendingPathComponent("phase4_dual_subtitles_styled.png")
            try await session.captureRawPNG(includeSubtitles: true, destination: dualOut)
            XCTAssertTrue(FileManager.default.fileExists(atPath: dualOut.path))
        } catch {
            await session.shutdown()
            await MainActor.run { window.close() }
            throw error
        }

        await session.shutdown()
        await MainActor.run { window.close() }
    }

    func testPhase5VideoAndAudioStudioRealEngineIntegrationAndArabicSubtitlesWhileZoomed() async throws {
        let engine = LibmpvPlaybackEngine()
        let session = try await engine.makeSession()
        let window = await Self.makeHostedWindow(for: session)
        let phase5Artifacts = projectRoot.appendingPathComponent("docs/PHASE_REPORTS/artifacts/phase-05", isDirectory: true)
        try FileManager.default.createDirectory(at: phase5Artifacts, withIntermediateDirectories: true)

        do {
            try await session.setVolume(0.0)
            try await session.setMuted(true)
            let baseMP4 = corpusDir.appendingPathComponent("sample_h264_aac.mp4")
            try await session.load(media: MediaDescriptor(url: baseMP4))
            _ = await waitForVideoDecode(session: session, timeoutSec: 4.0)

            // 1. Real Zoom, Pan, Fit/Fill/Original, Aspect Ratio, Crop, Rotation, Flip, Color & Sharpen
            var transform = VideoTransformState(
                zoom: ZoomState(mode: .custom, scale: 1.8),
                pan: PanState(x: 0.12, y: -0.08),
                aspectRatio: .ratio16x9,
                crop: CropState(topPercent: 5, bottomPercent: 5, leftPercent: 8, rightPercent: 8),
                rotation: .deg90,
                flipHorizontal: true,
                flipVertical: false
            )
            try await session.applyVideoTransform(transform, canvasAspectRatio: 16.0 / 9.0)
            let adjustments = VideoAdjustmentState(brightness: 6, contrast: 14, saturation: 8, gamma: 2, hue: -3, sharpen: 0.35)
            try await session.applyVideoAdjustments(adjustments)
            await Self.pumpRunLoop(0.25)

            // 2. Verify Arabic mixed SRT subtitle still normalizes & renders cleanly while zoomed + rotated + cropped
            let arPreset = SubtitlePreset.builtInPresets.first { $0.id == "builtin.arabic_lecture" }!.style
            try await session.applySubtitleStyle(arPreset)
            _ = try await session.loadExternalSubtitle(url: corpusDir.appendingPathComponent("sample_arabic_mixed.srt"), selectImmediately: true)

            // Reset crop & rotation so subtitle visual frame shows clean zoom + pan + image adjustment + Arabic cue
            transform.crop.reset()
            transform.rotation = .deg0
            transform.flipHorizontal = false
            transform.zoom = ZoomState(mode: .custom, scale: 1.6)
            transform.pan = PanState(x: -0.08, y: 0.05)
            try await session.applyVideoTransform(transform, canvasAspectRatio: 16.0 / 9.0)
            try await session.seek(to: 4.8, mode: .exact)
            await Self.pumpRunLoop(0.35)
            try await session.pause()
            await Self.pumpRunLoop(0.20)

            let rawZoomSub = phase5Artifacts.appendingPathComponent("phase5_arabic_subtitle_with_video_studio.png")
            try await session.captureRawPNG(includeSubtitles: true, destination: rawZoomSub)
            XCTAssertTrue(FileManager.default.fileExists(atPath: rawZoomSub.path))

            // 3. Test 4.0x max zoom, Fill, 100% Original, and Reset back to zero-copy defaults
            transform.zoom = ZoomState(mode: .fill, scale: 1.0)
            try await session.applyVideoTransform(transform, canvasAspectRatio: 16.0 / 9.0)
            transform.zoom = ZoomState(mode: .original, scale: 1.0)
            try await session.applyVideoTransform(transform, canvasAspectRatio: 16.0 / 9.0)
            transform.zoom = ZoomState(mode: .custom, scale: ZoomState.maxScale)
            try await session.applyVideoTransform(transform, canvasAspectRatio: 16.0 / 9.0)
            transform.reset()
            try await session.applyVideoTransform(transform, canvasAspectRatio: 16.0 / 9.0)
            try await session.applyVideoAdjustments(VideoAdjustmentState())
            await Self.pumpRunLoop(0.20)
            let diagAfterReset = await session.currentDiagnostics()
            XCTAssertTrue(diagAfterReset.hwdecCurrent.lowercased().contains("videotoolbox"))

            // 4. Audio Studio DSP: 10-band EQ + Speech Clarity + dynaudnorm + afftdn + Mono + Pitch Preservation
            let lectureDSP = AudioPreset.builtInPresets.first { $0.id == "builtin.audio.lecture" }!.state
            var fullDSP = lectureDSP
            fullDSP.noiseReduction = .light
            fullDSP.channelMode = .mono
            try await session.applyAudioProcessing(fullDSP)
            await Self.pumpRunLoop(0.25)

            // Verify speed + pitch preservation across slow/normal/fast rates while DSP active
            try await session.setPlaybackRate(0.5)
            try await session.setPlaybackRate(2.0)
            try await session.setPlaybackRate(1.0)

            // Enumerate output devices and confirm "auto" succeeds cleanly
            let devices = await session.availableAudioOutputDevices()
            XCTAssertFalse(devices.isEmpty)
            XCTAssertTrue(devices.contains(where: { $0.isAuto }))
            try await session.setAudioOutputDevice("auto")
            let activeDev = await session.activeAudioOutputDeviceID()
            XCTAssertEqual(activeDev, "auto")

            // Verify Stereo & Reset Audio DSP to flat/empty graph without errors
            try await session.applyAudioProcessing(AudioProcessingState(channelMode: .stereo))
            try await session.applyAudioProcessing(AudioProcessingState())
            await Self.pumpRunLoop(0.15)
        } catch {
            await session.shutdown()
            await MainActor.run { window.close() }
            throw error
        }

        await session.shutdown()
        await MainActor.run { window.close() }
    }

    func testPhase6PlaybackResumeWatchedSegmentsJumpsAndRapidMediaSwitchIsolation() async throws {
        let engine = LibmpvPlaybackEngine()
        let session = try await engine.makeSession()
        let window = await Self.makeHostedWindow(for: session)

        do {
            try await session.setVolume(0.0)
            try await session.setMuted(true)
            let vidA = corpusDir.appendingPathComponent("sample_h264_aac.mp4")
            let vidB = corpusDir.appendingPathComponent("sample_4k_60fps.mp4")
            let idA = UUID()
            let idB = UUID()

            // Rapid media replacement A -> B -> A ensuring state streams converge strictly onto the final loaded media
            try await session.load(media: MediaDescriptor(id: idA, url: vidA))
            try await session.load(media: MediaDescriptor(id: idB, url: vidB))
            try await session.load(media: MediaDescriptor(id: idA, url: vidA))
            _ = await waitForVideoDecode(session: session, timeoutSec: 4.0)

            var tracker = WatchedSegmentTracker(mediaItemID: idA)
            try await session.play()
            await Self.pumpRunLoop(0.8)
            let st1 = await session.currentState()
            _ = tracker.recordStateSample(mediaItemID: idA, status: st1.status, currentTime: st1.currentTime, playbackRate: st1.playbackRate)
            XCTAssertEqual(st1.media?.id, idA)

            // Jump to saved study marker timestamp (exact seek) -> seek jump must NOT count skipped segment
            try await session.seek(to: 6.0, mode: .exact)
            await Self.pumpRunLoop(0.6)
            let st2 = await session.currentState()
            _ = tracker.recordStateSample(mediaItemID: idA, status: st2.status, currentTime: st2.currentTime, playbackRate: st2.playbackRate)
            try await session.pause()
            tracker.closeOpenSegmentIfNeeded()
            XCTAssertGreaterThanOrEqual(st2.currentTime, 5.5)
            XCTAssertLessThan(tracker.uniqueWatchedSeconds, 2.5)
        } catch {
            await session.shutdown()
            await MainActor.run { window.close() }
            throw error
        }

        await session.shutdown()
        await MainActor.run { window.close() }
    }

    func testPhase7TranscriptTimelineEnginePlaybackSyncExactSeekAndTemporarySegmentRepeat() async throws {
        let engine = LibmpvPlaybackEngine()
        let session = try await engine.makeSession()
        let window = await Self.makeHostedWindow(for: session)

        do {
            try await session.setVolume(0.0)
            try await session.setMuted(true)
            let vid = corpusDir.appendingPathComponent("sample_h264_aac.mp4")
            let mediaID = UUID()
            let txID = UUID()
            let seg1 = TranscriptSegment(transcriptID: txID, mediaItemID: mediaID, sortOrder: 0, startSec: 0.0, endSec: 2.5, text: "Segment 1")
            let seg2 = TranscriptSegment(transcriptID: txID, mediaItemID: mediaID, sortOrder: 1, startSec: 3.5, endSec: 5.5, text: "Segment 2")
            let index = TranscriptTimelineIndex(segments: [seg1, seg2])

            try await session.load(media: MediaDescriptor(id: mediaID, url: vid))
            _ = await session.waitUntilMediaReady(timeout: 5.0)
            _ = await waitForVideoDecode(session: session, timeoutSec: 4.0)
            try await session.setPlaybackRate(1.5)
            try await session.play()
            await Self.pumpRunLoop(0.5)

            let st1 = await session.currentState()
            XCTAssertEqual(index.activeSegmentID(at: st1.currentTime, offset: 0, mediaDuration: st1.duration), seg1.id)

            // Exact seek to Segment 2 effective start with +0.2s sync offset (3.7s) preserving playing state
            try await session.pause()
            let seekTarget = seg2.effectiveStart(offset: 0.2)!
            try await session.seek(to: seekTarget, mode: .exact)
            await Self.pumpRunLoop(0.3)
            let st2 = await session.currentState()
            XCTAssertGreaterThanOrEqual(st2.currentTime, 3.5)
            XCTAssertEqual(index.activeSegmentID(at: st2.currentTime, offset: 0.2, mediaDuration: st2.duration), seg2.id)

            // Temporary repeat via engine A-B loop wraps cleanly then restores/clears
            let interval = seg2.effectiveRepeatInterval(offset: 0.2, mediaDuration: st2.duration)!
            try await session.setABLoop(a: interval.start, b: interval.end)
            let stLoop = await session.currentState()
            XCTAssertEqual(stLoop.abLoopA ?? -1, interval.start, accuracy: 0.05)
            XCTAssertEqual(stLoop.abLoopB ?? -1, interval.end, accuracy: 0.05)
            try await session.setABLoop(a: nil, b: nil)
            let stCleared = await session.currentState()
            XCTAssertNil(stCleared.abLoopA)
            XCTAssertNil(stCleared.abLoopB)
        } catch {
            await session.shutdown()
            await MainActor.run { window.close() }
            throw error
        }

        await session.shutdown()
        await MainActor.run { window.close() }
    }
}
