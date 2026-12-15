import AppKit
import Darwin
import Domain
import Foundation
import Persistence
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
        let args = CommandLine.arguments
        if let crashIdx = args.firstIndex(of: "--test-restore-crash"), crashIdx + 1 < args.count {
            let bundlePath = args[crashIdx + 1]
            guard let stageIdx = args.firstIndex(of: "--crash-stage"), stageIdx + 1 < args.count,
                  let dbIdx = args.firstIndex(of: "--db-path"), dbIdx + 1 < args.count,
                  let stage = DatabaseBackupService.RestoreStage(rawValue: args[stageIdx + 1]) else {
                fputs("Invalid --test-restore-crash args\n", stderr)
                exit(2)
            }
            let dbURL = URL(fileURLWithPath: args[dbIdx + 1])
            let bundleURL = URL(fileURLWithPath: bundlePath)
            do {
                _ = try DatabaseBackupService.restoreBackup(from: bundleURL, to: dbURL) { currentStage in
                    if currentStage == stage {
                        // Terminate immediately via SIGKILL without running in-process catch rollback.
                        kill(getpid(), SIGKILL)
                    }
                }
                exit(0)
            } catch {
                fputs("Restore error before SIGKILL: \(error)\n", stderr)
                exit(3)
            }
        }
        guard args.count >= 3 else {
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

        print("=== Release Benchmark (Apple M1 / 8 GB / Dynamic LGPL libmpv / Phase 2) ===")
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

        // Phase 2 Benchmarks: Timeline rapid seeking & Dynamic Window Resize during real lecture playback
        if FileManager.default.fileExists(atPath: realLecture.path) {
            try await session.load(media: MediaDescriptor(url: realLecture))
            await waitForDecodedVideo(session: session, timeoutSec: 4.0)

            let seekStart = DispatchTime.now().uptimeNanoseconds
            let seekTargets = stride(from: 60.0, through: 2100.0, by: 150.0) // 14 seeks
            var seekCount = 0
            for t in seekTargets {
                try await session.seek(to: t, mode: .exact)
                seekCount += 1
                try? await Task.sleep(for: .milliseconds(25))
            }
            let seekWallMs = Double(DispatchTime.now().uptimeNanoseconds - seekStart) / 1_000_000.0
            let avgSeekMs = seekWallMs / Double(max(1, seekCount))

            let resizeStart = DispatchTime.now().uptimeNanoseconds
            let resizeCPU0 = processCPUTimeSeconds()
            let sizes: [NSSize] = [
                NSSize(width: 800, height: 520),
                NSSize(width: 1280, height: 800),
                NSSize(width: 1600, height: 960),
                NSSize(width: 960, height: 600),
                NSSize(width: 1280, height: 720)
            ]
            for sz in sizes {
                window.setContentSize(sz)
                host.hostView.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
                try? await Task.sleep(for: .milliseconds(40))
            }
            let resizeWallSec = Double(DispatchTime.now().uptimeNanoseconds - resizeStart) / 1_000_000_000.0
            let resizeCPUPct = ((processCPUTimeSeconds() - resizeCPU0) / resizeWallSec) * 100.0
            let resizeDiag = await session.currentDiagnostics()

            print(String(format: "[Timeline Seek 14x on 87m Lecture] total=%.1fms avg=%.1fms/seek rss=%.2fMB",
                         seekWallMs, avgSeekMs, currentRSSMB()))
            print(String(format: "[Window Resize 5x (800..1600)] wall=%.1fms cpu=%.1f%% rss=%.2fMB dropped=%lld",
                         resizeWallSec * 1000.0, resizeCPUPct, currentRSSMB(), resizeDiag.droppedFrameCount))
        }

        // Phase 5 Controlled Benchmarks: Zoom + Pan + Color + Audio DSP + Dual Subtitles
        print("--- Phase 5 Video & Audio Studio Release Benchmarks ---")
        let h264 = corpusDir.appendingPathComponent("sample_h264_aac.mp4")
        let mkv = corpusDir.appendingPathComponent("sample_multitrack.mkv")
        let fourK = corpusDir.appendingPathComponent("sample_4k_60fps.mp4")

        if FileManager.default.fileExists(atPath: h264.path) {
            try await session.load(media: MediaDescriptor(url: h264))
            await waitForDecodedVideo(session: session, timeoutSec: 4.0)
            let filterT0 = DispatchTime.now().uptimeNanoseconds
            try await session.applyVideoTransform(
                VideoTransformState(zoom: ZoomState(mode: .custom, scale: 2.0), pan: PanState(x: 0.1, y: -0.05)),
                canvasAspectRatio: 16.0 / 9.0
            )
            try await session.applyVideoAdjustments(VideoAdjustmentState(brightness: 4, contrast: 12, saturation: 6, gamma: 2, sharpen: 0.35))
            let filterMs = Double(DispatchTime.now().uptimeNanoseconds - filterT0) / 1_000_000.0

            let c0 = processCPUTimeSeconds()
            let w0 = DispatchTime.now().uptimeNanoseconds
            try? await Task.sleep(for: .seconds(2.0))
            let c1 = processCPUTimeSeconds()
            let wSec = Double(DispatchTime.now().uptimeNanoseconds - w0) / 1_000_000_000.0
            let d = await session.currentDiagnostics()
            print(String(format: "[1080p Zoom 2.0x + Color + Sharpen] filterApply=%.2fms cpu=%.1f%% rss=%.2fMB hwdec=%@ dropped=%lld",
                         filterMs, ((c1 - c0) / wSec) * 100.0, currentRSSMB(), d.hwdecCurrent, d.droppedFrameCount))

            // Audio DSP (10-band EQ + Speech Clarity + dynaudnorm + afftdn)
            var fullAudio = AudioPreset.builtInPresets.first { $0.id == "builtin.audio.lecture" }!.state
            fullAudio.noiseReduction = .moderate
            let afT0 = DispatchTime.now().uptimeNanoseconds
            try await session.applyAudioProcessing(fullAudio)
            let afMs = Double(DispatchTime.now().uptimeNanoseconds - afT0) / 1_000_000.0
            let ac0 = processCPUTimeSeconds()
            let aw0 = DispatchTime.now().uptimeNanoseconds
            try? await Task.sleep(for: .seconds(2.0))
            let ac1 = processCPUTimeSeconds()
            let awSec = Double(DispatchTime.now().uptimeNanoseconds - aw0) / 1_000_000_000.0
            let ad = await session.currentDiagnostics()
            print(String(format: "[1080p Zoom 2.0x + Color + Full Audio DSP] afApply=%.2fms cpu=%.1f%% rss=%.2fMB dropped=%lld",
                         afMs, ((ac1 - ac0) / awSec) * 100.0, currentRSSMB(), ad.droppedFrameCount))

            try await session.applyVideoTransform(VideoTransformState(), canvasAspectRatio: 16.0 / 9.0)
            try await session.applyVideoAdjustments(VideoAdjustmentState())
            try await session.applyAudioProcessing(AudioProcessingState())
        }

        if FileManager.default.fileExists(atPath: fourK.path) {
            try await session.load(media: MediaDescriptor(url: fourK))
            await waitForDecodedVideo(session: session, timeoutSec: 4.0)
            try await session.applyVideoTransform(
                VideoTransformState(zoom: ZoomState(mode: .custom, scale: 1.5), pan: PanState(x: -0.05, y: 0.05)),
                canvasAspectRatio: 16.0 / 9.0
            )
            let c0 = processCPUTimeSeconds()
            let w0 = DispatchTime.now().uptimeNanoseconds
            try? await Task.sleep(for: .seconds(2.0))
            let c1 = processCPUTimeSeconds()
            let wSec = Double(DispatchTime.now().uptimeNanoseconds - w0) / 1_000_000_000.0
            let d = await session.currentDiagnostics()
            print(String(format: "[4K60 Zoom 1.5x + Pan] cpu=%.1f%% rss=%.2fMB hwdec=%@ dropped=%lld",
                         ((c1 - c0) / wSec) * 100.0, currentRSSMB(), d.hwdecCurrent, d.droppedFrameCount))
            try await session.applyVideoTransform(VideoTransformState(), canvasAspectRatio: 16.0 / 9.0)
        }

        if FileManager.default.fileExists(atPath: mkv.path) {
            try await session.load(media: MediaDescriptor(url: mkv))
            await waitForDecodedVideo(session: session, timeoutSec: 4.0)
            try await session.selectSubtitleTrack(TrackID(2), slot: .primary)
            try await session.selectSubtitleTrack(TrackID(1), slot: .secondary)
            try await session.applyVideoTransform(
                VideoTransformState(zoom: ZoomState(mode: .custom, scale: 1.6), crop: CropState(leftPercent: 5, rightPercent: 5)),
                canvasAspectRatio: 16.0 / 9.0
            )
            try await session.applyVideoAdjustments(VideoPreset.builtInPresets.first { $0.id == "builtin.video.lecture" }!.state.adjustments)
            let c0 = processCPUTimeSeconds()
            let w0 = DispatchTime.now().uptimeNanoseconds
            try? await Task.sleep(for: .seconds(2.0))
            let c1 = processCPUTimeSeconds()
            let wSec = Double(DispatchTime.now().uptimeNanoseconds - w0) / 1_000_000_000.0
            let d = await session.currentDiagnostics()
            print(String(format: "[Dual Subtitles + Video Studio Active] cpu=%.1f%% rss=%.2fMB dropped=%lld",
                         ((c1 - c0) / wSec) * 100.0, currentRSSMB(), d.droppedFrameCount))
            try await session.applyVideoTransform(VideoTransformState(), canvasAspectRatio: 16.0 / 9.0)
            try await session.applyVideoAdjustments(VideoAdjustmentState())
        }

        // Phase 6 Persistence & Study Mode Release Benchmarks (Synthetic Stress + Active-Playback Backup)
        print("--- Phase 6 Persistence & Study Mode Release Benchmarks ---")
        let benchTempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mvp-p6-bench-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: benchTempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: benchTempDir) }

        let benchDBURL = benchTempDir.appendingPathComponent("phase6_bench.sqlite")
        let benchDB = try AppDatabase.openOnDisk(at: benchDBURL, createPreMigrationBackup: false)
        let studyMedia = try benchDB.createMediaItem(
            url: realLecture,
            title: "87m Lecture Study Bench",
            sample: MediaFingerprintSample(contentFingerprint: "bench-fp-87m", fileSizeBytes: 1_048_576)
        )

        // Seed 2,000 synthetic study notes (bilingual Arabic + English) and measure insert + FTS5 search + fetch
        let seedT0 = DispatchTime.now().uptimeNanoseconds
        for i in 0..<2000 {
            let note = StudyNote(
                mediaItemID: studyMedia.id,
                timestampSec: Double(i) * 2.5,
                title: "Synthetic Note #\(i) — المتلازمة الكلوية",
                bodyMarkdown: "Clinical note \(i): CKD Stage 3b eGFR < 45 mL/min/1.73m² تشخيص وعلاج",
                category: i % 2 == 0 ? "Clinical" : "High-Yield",
                tags: ["bench", i % 5 == 0 ? "rtl" : "review"]
            )
            try benchDB.saveNote(note)
        }
        let seedMs = Double(DispatchTime.now().uptimeNanoseconds - seedT0) / 1_000_000.0

        let searchT0 = DispatchTime.now().uptimeNanoseconds
        let arabicHits = try benchDB.fetchNotes(mediaItemID: studyMedia.id, query: "المتلازمة")
        let englishHits = try benchDB.fetchNotes(mediaItemID: studyMedia.id, query: "Stage 3b")
        let allFetch = try benchDB.fetchNotes(mediaItemID: studyMedia.id)
        let queryMs = Double(DispatchTime.now().uptimeNanoseconds - searchT0) / 1_000_000.0

        // Watched interval tracking overhead (10,000 samples + batched replace)
        let watchT0 = DispatchTime.now().uptimeNanoseconds
        var wTracker = WatchedSegmentTracker(mediaItemID: studyMedia.id)
        for step in 0..<10_000 {
            let t = Double(step) * 0.25 + (step % 500 == 0 ? 40.0 : 0.0)
            _ = wTracker.recordStateSample(mediaItemID: studyMedia.id, status: .playing, currentTime: t, playbackRate: 1.5)
        }
        wTracker.closeOpenSegmentIfNeeded()
        try benchDB.replaceWatchedIntervals(wTracker.currentIntervalsIncludingOpen, for: studyMedia.id)
        let watchMs = Double(DispatchTime.now().uptimeNanoseconds - watchT0) / 1_000_000.0

        // Active playback alongside populated DB + .mvpbak WAL-safe snapshot
        if FileManager.default.fileExists(atPath: h264.path) {
            try await session.load(media: MediaDescriptor(url: h264))
            await waitForDecodedVideo(session: session, timeoutSec: 4.0)
            let b0 = DispatchTime.now().uptimeNanoseconds
            let bakURL = benchTempDir.appendingPathComponent("active_bench.mvpbak", isDirectory: true)
            _ = try DatabaseBackupService.createBackup(from: benchDB, destinationBundleURL: bakURL, appVersion: "0.6.1")
            let bakMs = Double(DispatchTime.now().uptimeNanoseconds - b0) / 1_000_000.0

            let c0 = processCPUTimeSeconds()
            let w0 = DispatchTime.now().uptimeNanoseconds
            try? await Task.sleep(for: .seconds(2.0))
            let c1 = processCPUTimeSeconds()
            let wSec = Double(DispatchTime.now().uptimeNanoseconds - w0) / 1_000_000_000.0
            let d = await session.currentDiagnostics()
            let dbSizeBytes = (try? FileManager.default.attributesOfItem(atPath: benchDBURL.path)[.size] as? NSNumber)?.int64Value ?? 0
            print(String(format: "[Synthetic 2000 Notes FTS5+DB] seed2k=%.1fms (%.2fms/note) search+fetch=%.2fms hits=%d/%d/%d dbKB=%.1f",
                         seedMs, seedMs / 2000.0, queryMs, arabicHits.count, englishHits.count, allFetch.count, Double(dbSizeBytes) / 1024.0))
            print(String(format: "[Watched 10k ticks + .mvpbak Active Backup] watch10k=%.2fms backup=%.2fms cpu1080p=%.1f%% rss=%.2fMB dropped=%lld",
                         watchMs, bakMs, ((c1 - c0) / wSec) * 100.0, currentRSSMB(), d.droppedFrameCount))
        }
        try? benchDB.close()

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
