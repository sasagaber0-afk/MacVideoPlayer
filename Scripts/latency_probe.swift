import AppKit
import Domain
import Foundation
import OSLog
import Persistence
import Playback
import PlayerUI
import QuartzCore
import SwiftUI

private final class FrameWaiter: @unchecked Sendable {
    private let lock = NSLock()
    private var thresholdNs: UInt64 = 0
    private var waiter: CheckedContinuation<UInt64, Never>?

    func arm(afterNs: UInt64) async -> UInt64 {
        await withCheckedContinuation { cont in
            lock.withLock {
                thresholdNs = afterNs
                waiter = cont
            }
        }
    }

    func notifyFrame(atNs: UInt64) {
        let cont: CheckedContinuation<UInt64, Never>? = lock.withLock {
            guard let w = waiter, atNs >= thresholdNs else { return nil }
            waiter = nil
            return w
        }
        cont?.resume(returning: atNs)
    }
}

@main
struct LatencyProbe {
    static let signposter = OSSignposter(subsystem: "com.macvideoplayer.app", category: "LatencyProbe")

    static func percentile(_ sorted: [Double], _ p: Double) -> Double {
        guard !sorted.isEmpty else { return 0 }
        let idx = min(sorted.count - 1, max(0, Int((Double(sorted.count - 1) * p).rounded())))
        return sorted[idx]
    }

    static func report(_ name: String, _ samplesMs: [Double]) {
        let s = samplesMs.sorted()
        let p50 = percentile(s, 0.50)
        let p95 = percentile(s, 0.95)
        let mx = s.last ?? 0
        print(String(format: "%@: n=%d p50=%.3fms p95=%.3fms max=%.3fms", name, s.count, p50, p95, mx))
    }

    @MainActor
    static func awaitCACommit() async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            CATransaction.begin()
            CATransaction.setCompletionBlock {
                cont.resume()
            }
            CATransaction.commit()
            CATransaction.flush()
        }
    }

    @MainActor
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        Task { @MainActor in
            do {
                try await runProbe()
                exit(0)
            } catch {
                fputs("LatencyProbe failed: \(error)\n", stderr)
                exit(1)
            }
        }
        app.run()
    }

    @MainActor
    static func runProbe() async throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("mvp-latency-rc6-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let dbURL = dir.appendingPathComponent("lat.sqlite")
        let db = try AppDatabase.openOnDisk(at: dbURL, createPreMigrationBackup: false, runRestoreRecovery: false)
        let engine = LibmpvPlaybackEngine()
        let vm = PlayerViewModel(engine: engine, database: db, databaseURL: dbURL)

        let window = NSWindow(
            contentRect: NSRect(x: 120, y: 120, width: 1280, height: 720),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        let rootView = PlayerWindowView(
            viewModel: vm,
            onOpenFilePanel: {},
            onAddQueuePanel: {},
            onOpenSubtitlePanel: {},
            onImportTranscriptPanel: {}
        )
        let hosting = NSHostingView(rootView: rootView)
        window.contentView = hosting
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        NSRunningApplication.current.activate(options: [.activateAllWindows])

        let host = await vm.ensureSessionStarted()
        let glLayer = (host?.hostView as? LibmpvOpenGLLayerView)?.glLayer
        let frameWaiter = FrameWaiter()
        glLayer?.onFrameRendered = { tsNs in
            frameWaiter.notifyFrame(atNs: tsNs)
        }

        let mediaPath = "/Users/tst/Desktop/Data/5th year/مذاكرة ع الرايق /MacVideoPlayer/Spike/TestCorpus/sample_h264_aac.mp4"
        let mediaURL = URL(fileURLWithPath: mediaPath)

        // 5 & 6. First decoded frame & First rendered/presented frame (3 opens)
        var firstDecMs: [Double] = []
        var firstRenMs: [Double] = []
        var openToPresentMs: [Double] = []
        for _ in 0..<3 {
            let tOpen = DispatchTime.now().uptimeNanoseconds
            await vm.openFile(url: mediaURL)
            let deadline = Date().addingTimeInterval(4.0)
            while Date() < deadline {
                let tel = await vm.currentRenderTelemetrySnapshot()
                if tel.firstDecodedUptimeNs != nil && tel.firstRenderedUptimeNs != nil {
                    if let s = tel.mediaLoadStartUptimeNs, let d = tel.firstDecodedUptimeNs, d >= s {
                        firstDecMs.append(Double(d - s) / 1_000_000.0)
                    }
                    if let s = tel.mediaLoadStartUptimeNs, let r = tel.firstRenderedUptimeNs, r >= s {
                        firstRenMs.append(Double(r - s) / 1_000_000.0)
                    }
                    break
                }
                try? await Task.sleep(for: .milliseconds(10))
            }
            await awaitCACommit()
            openToPresentMs.append(Double(DispatchTime.now().uptimeNanoseconds &- tOpen) / 1_000_000.0)
            await vm.stopPlayback()
            try? await Task.sleep(for: .milliseconds(80))
        }

        await vm.openFile(url: mediaURL)
        try? await Task.sleep(for: .milliseconds(400))

        // 9. Start 10ms RunLoop.main stall watchdog
        var maxStallMs: Double = 0
        var stallCountOver16ms = 0
        var lastBeatNs = DispatchTime.now().uptimeNanoseconds
        let stallTimer = Timer.scheduledTimer(withTimeInterval: 0.01, repeats: true) { _ in
            let nowNs = DispatchTime.now().uptimeNanoseconds
            let gapMs = Double(nowNs &- lastBeatNs) / 1_000_000.0
            let stall = max(0, gapMs - 10.0)
            if stall > maxStallMs { maxStallMs = stall }
            if stall > 16.0 { stallCountOver16ms += 1 }
            lastBeatNs = nowNs
        }
        RunLoop.main.add(stallTimer, forMode: .common)

        // 1. Input -> UI state mutation
        var uiStateMs: [Double] = []
        for i in 0..<50 {
            let t0 = DispatchTime.now().uptimeNanoseconds
            vm.setZoomScale(1.0 + Double(i % 10) * 0.05)
            uiStateMs.append(Double(DispatchTime.now().uptimeNanoseconds &- t0) / 1_000_000.0)
        }

        // 2. Input -> visible UI presentation (AppKit/SwiftUI layout + CATransaction commit)
        var uiPresentMs: [Double] = []
        for i in 0..<30 {
            let sp = signposter.beginInterval("UIPresentation")
            let t0 = DispatchTime.now().uptimeNanoseconds
            vm.setZoomScale(1.0 + Double(i % 10) * 0.06)
            hosting.layoutSubtreeIfNeeded()
            await awaitCACommit()
            uiPresentMs.append(Double(DispatchTime.now().uptimeNanoseconds &- t0) / 1_000_000.0)
            signposter.endInterval("UIPresentation", sp)
        }

        // 3. Input -> engine command completion (Play/Pause & Transform)
        var playPauseCmdMs: [Double] = []
        for i in 0..<20 {
            let t0 = DispatchTime.now().uptimeNanoseconds
            if i % 2 == 0 { await vm.pause() } else { await vm.play() }
            playPauseCmdMs.append(Double(DispatchTime.now().uptimeNanoseconds &- t0) / 1_000_000.0)
        }
        await vm.play()
        try? await Task.sleep(for: .milliseconds(150))

        // 4. Input -> rendered video result (actual GL frame rendered callback after transform)
        var inputToGLRenderMs: [Double] = []
        for i in 0..<20 {
            let t0 = DispatchTime.now().uptimeNanoseconds
            vm.setZoomScale(1.1 + Double(i % 8) * 0.08)
            let renderedNs = await frameWaiter.arm(afterNs: t0)
            inputToGLRenderMs.append(Double(renderedNs &- t0) / 1_000_000.0)
            try? await Task.sleep(for: .milliseconds(20))
        }

        // 7. Seek settling (exact seek -> next settled GL frame render)
        var seekSettleMs: [Double] = []
        for i in 0..<10 {
            let t0 = DispatchTime.now().uptimeNanoseconds
            await vm.seek(to: Double(i % 4) + 0.5, mode: .exact)
            let renderedNs = await frameWaiter.arm(afterNs: t0)
            seekSettleMs.append(Double(renderedNs &- t0) / 1_000_000.0)
        }

        // 8. Zoom/pan frame pacing during active playback (60 continuous updates)
        glLayer?.resetMediaRenderTelemetry()
        for i in 0..<60 {
            vm.setZoomScale(1.1 + Double(i % 15) * 0.04)
            vm.setPan(PanState(x: Double(i % 5) * 0.02, y: -0.02))
            try? await Task.sleep(for: .milliseconds(16))
        }
        let pacingTel = await vm.currentRenderTelemetrySnapshot()

        // 9b. Main-thread stall test under deliberately blocked SQLite periodic write + forced save (via pause())
        let stallBeforeBlockedDB = maxStallMs
        vm.progressPersistenceCoordinator.setBeforePeriodicWriteHook { _ in
            try? await Task.sleep(for: .milliseconds(250))
        }
        let (pSeq, pGen) = vm.progressPersistenceCoordinator.gate.allocateSequence(forced: false)
        let dummyPeriodic = ProgressWritePayload(
            sequence: pSeq,
            dbGeneration: pGen,
            forced: false,
            recentRecord: RecentMediaSessionRecord(urlString: mediaURL.standardizedFileURL.absoluteString, title: "probe", lastPositionSeconds: 1.0, durationSeconds: 6.0),
            activeMediaItemID: vm.activeMediaItemID,
            resumeRecord: nil,
            watchedIntervals: nil,
            historyEntry: nil
        )
        _ = vm.progressPersistenceCoordinator.enqueue(dummyPeriodic, database: db)
        try? await Task.sleep(for: .milliseconds(10))
        let tForce0 = DispatchTime.now().uptimeNanoseconds
        let (fSeq, fGen) = vm.progressPersistenceCoordinator.gate.allocateSequence(forced: true)
        let dummyForced = ProgressWritePayload(
            sequence: fSeq,
            dbGeneration: fGen,
            forced: true,
            recentRecord: RecentMediaSessionRecord(urlString: mediaURL.standardizedFileURL.absoluteString, title: "probe", lastPositionSeconds: 2.0, durationSeconds: 6.0),
            activeMediaItemID: vm.activeMediaItemID,
            resumeRecord: nil,
            watchedIntervals: nil,
            historyEntry: nil
        )
        _ = vm.progressPersistenceCoordinator.enqueue(dummyForced, database: db)
        let forcedMainActorMs = Double(DispatchTime.now().uptimeNanoseconds &- tForce0) / 1_000_000.0
        vm.progressPersistenceCoordinator.setBeforePeriodicWriteHook(nil)
        await vm.progressPersistenceCoordinator.drain()
        stallTimer.invalidate()

        print("=== RC6 Real Interaction & First-Frame Latency Probe ===")
        report("1_Input_to_UI_state_mutation", uiStateMs)
        report("2_Input_to_visible_UI_presentation_CATransaction", uiPresentMs)
        report("3_Input_to_engine_command_completion_PlayPause", playPauseCmdMs)
        report("4_Input_to_rendered_GL_video_frame", inputToGLRenderMs)
        report("5_Media_open_to_first_decoded_frame", firstDecMs)
        report("6_Media_open_to_first_GL_rendered_frame", firstRenMs)
        report("6b_Media_open_to_window_presented_CATransaction", openToPresentMs)
        report("7_Seek_exact_to_settled_GL_frame", seekSettleMs)
        print(String(format: "8_ZoomPan_active_frame_pacing: rendered=%lld p50=%.2fms p95=%.2fms max=%.2fms",
                     pacingTel.renderedFrameCount, pacingTel.framePacingP50Ms, pacingTel.framePacingP95Ms, pacingTel.framePacingMaxMs))
        print(String(format: "9_MainThread_stalls: maxWatchdogStallMs=%.2fms (>16ms_count=%d) forcedSaveUnderBlockedDB_MainActorMs=%.3fms (beforeDB=%.2fms)",
                     maxStallMs, stallCountOver16ms, forcedMainActorMs, stallBeforeBlockedDB))

        await vm.shutdown()
        window.close()
        try db.close()
    }
}
