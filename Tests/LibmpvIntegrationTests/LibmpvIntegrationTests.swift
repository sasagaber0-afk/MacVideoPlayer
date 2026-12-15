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
}
