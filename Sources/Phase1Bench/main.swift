import AppKit
import Darwin
import Domain
import Foundation
import Playback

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

private func processCPUTimeSeconds() -> Double {
    var usage = rusage()
    guard getrusage(RUSAGE_SELF, &usage) == 0 else { return 0 }
    let user = Double(usage.ru_utime.tv_sec) + Double(usage.ru_utime.tv_usec) / 1_000_000.0
    let sys = Double(usage.ru_stime.tv_sec) + Double(usage.ru_stime.tv_usec) / 1_000_000.0
    return user + sys
}

@MainActor
private func waitForDecodedVideo(session: any PlaybackSession, timeoutSec: Double = 4.0) async {
    let deadline = Date().addingTimeInterval(timeoutSec)
    var diag = await session.currentDiagnostics()
    while diag.videoCodec == "—" && Date() < deadline {
        try? await Task.sleep(for: .milliseconds(15))
        diag = await session.currentDiagnostics()
    }
}

@MainActor
@main
struct Phase1Bench {
    static func main() {
        setbuf(stdout, nil)
        guard CommandLine.arguments.count >= 3 else {
            fputs("Usage: Phase1Bench <corpus_dir> <real_lecture_mp4>\n", stderr)
            exit(1)
        }
        let corpusDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let realLecture = URL(fileURLWithPath: CommandLine.arguments[2])

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do {
                try await runBenchmark(corpusDir: corpusDir, realLecture: realLecture)
                fflush(stdout)
                exit(0)
            } catch {
                fputs("Phase1Bench failed: \(error)\n", stderr)
                exit(1)
            }
        }
        app.run()
    }

    static func runBenchmark(corpusDir: URL, realLecture: URL) async throws {
        let tStart = DispatchTime.now().uptimeNanoseconds

        let engine = LibmpvPlaybackEngine()
        let session = try await engine.makeSession()
        let host = session.makeRenderHost()
        let window = NSWindow(
            contentRect: NSRect(x: 100, y: 100, width: 1280, height: 720),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = host.hostView
        window.makeKeyAndOrderFront(nil)
        host.hostView.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        try? await Task.sleep(for: .milliseconds(40))
        let tReady = DispatchTime.now().uptimeNanoseconds
        let startupMs = Double(tReady - tStart) / 1_000_000.0

        print("=== Phase 1 Release Benchmark (Apple M1 / 8 GB / Dynamic LGPL libmpv) ===")
        print(String(format: "Cold engine+window startup: %.2f ms | Initial RSS: %.2f MB", startupMs, currentRSSMB()))

        let mediaTargets: [(String, URL, Double)] = [
            ("1080p H.264 (sample_h264_aac.mp4)", corpusDir.appendingPathComponent("sample_h264_aac.mp4"), 2.0),
            ("4K60 H.264 (sample_4k_60fps.mp4)", corpusDir.appendingPathComponent("sample_4k_60fps.mp4"), 2.0),
            ("87m Lecture 1080p (01_Nephrology_GN)", realLecture, 2.0)
        ]

        for (label, url, playSec) in mediaTargets where FileManager.default.fileExists(atPath: url.path) {
            let openT0 = DispatchTime.now().uptimeNanoseconds
            try await session.load(media: MediaDescriptor(url: url))
            await waitForDecodedVideo(session: session, timeoutSec: 4.0)
            let openT1 = DispatchTime.now().uptimeNanoseconds
            let openMs = Double(openT1 - openT0) / 1_000_000.0

            let cpu0 = processCPUTimeSeconds()
            let wall0 = DispatchTime.now().uptimeNanoseconds
            try? await Task.sleep(for: .seconds(playSec))
            let cpu1 = processCPUTimeSeconds()
            let wall1 = DispatchTime.now().uptimeNanoseconds
            let wallSec = Double(wall1 - wall0) / 1_000_000_000.0
            let cpuPct = ((cpu1 - cpu0) / wallSec) * 100.0
            let diag = await session.currentDiagnostics()

            print(String(format: "[%@] open=%.1fms cpu=%.1f%% rss=%.2fMB hwdec=%@ tls=%@ dropped=%lld",
                         label, openMs, cpuPct, currentRSSMB(), diag.hwdecCurrent,
                         diag.tlsVerifyEnabled ? "yes" : "no", diag.droppedFrameCount))
        }

        await session.shutdown()
        window.close()

        let mp4 = corpusDir.appendingPathComponent("sample_h264_aac.mp4")
        let rssBefore = currentRSSMB()
        var peakRSS = rssBefore
        for _ in 0..<10 {
            let s = try await engine.makeSession()
            let h = s.makeRenderHost()
            let w = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 960, height: 540), styleMask: [.titled], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.contentView = h.hostView
            w.makeKeyAndOrderFront(nil)
            h.hostView.layoutSubtreeIfNeeded()
            w.displayIfNeeded()
            try? await Task.sleep(for: .milliseconds(30))
            try await s.load(media: MediaDescriptor(url: mp4))
            await waitForDecodedVideo(session: s, timeoutSec: 3.0)
            try await s.seek(to: 2.5, mode: .exact)
            try? await Task.sleep(for: .milliseconds(80))
            peakRSS = max(peakRSS, currentRSSMB())
            await s.shutdown()
            w.close()
        }
        let rssAfter = currentRSSMB()
        print(String(format: "10x open/close RSS: before=%.2fMB peak=%.2fMB after=%.2fMB delta=%.2fMB",
                     rssBefore, peakRSS, rssAfter, rssAfter - rssBefore))
    }
}
