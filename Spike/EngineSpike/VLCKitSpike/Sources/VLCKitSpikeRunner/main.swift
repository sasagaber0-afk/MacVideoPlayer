import AppKit
import Darwin
import Foundation
import VLCKit

func currentRSSMB() -> Double {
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

final class VLCDelegateObserver: NSObject, VLCMediaPlayerDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var _lastState: VLCMediaPlayerState = .nothingSpecial
    private var _snapshotCompleted = false
    private var _stepResult: VLCMediaPlayerFrameStepResult?

    var lastState: VLCMediaPlayerState {
        lock.withLock { _lastState }
    }
    var snapshotCompleted: Bool {
        get { lock.withLock { _snapshotCompleted } }
        set { lock.withLock { _snapshotCompleted = newValue } }
    }
    var stepResult: VLCMediaPlayerFrameStepResult? {
        get { lock.withLock { _stepResult } }
        set { lock.withLock { _stepResult = newValue } }
    }

    func mediaPlayerStateChanged(_ newState: VLCMediaPlayerState) {
        lock.withLock { _lastState = newState }
    }

    func mediaPlayerSnapshot(_ aNotification: Notification) {
        lock.withLock { _snapshotCompleted = true }
    }

    func mediaPlayer(_ player: VLCMediaPlayer, nextFrameSteppedWith result: VLCMediaPlayerFrameStepResult) {
        lock.withLock { _stepResult = result }
    }
}

@MainActor
func pumpRunLoop(_ seconds: Double) {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
    }
}

@MainActor
func waitForPlayingOrError(_ player: VLCMediaPlayer, timeoutSec: Double = 6.0) -> (ok: Bool, state: VLCMediaPlayerState) {
    let deadline = Date().addingTimeInterval(timeoutSec)
    while Date() < deadline {
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
        let st = player.state
        if st == .playing && (player.media?.length.intValue ?? 0) > 0 {
            return (true, st)
        }
        if st == .error || st == .stopped {
            if st == .error { return (false, st) }
        }
    }
    return (player.state == .playing || player.state == .paused, player.state)
}

@MainActor
func runVLCSpike() {
    guard CommandLine.arguments.count >= 4 else {
        fputs("Usage: VLCKitSpikeRunner <corpus_dir> <artifacts_dir> <real_lecture_mp4> [real_lecture_srt]\n", stderr)
        exit(1)
    }

    let corpusDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    let artifactsDir = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
    let realLecturePath = CommandLine.arguments[3]
    let realLectureSRT = CommandLine.arguments.count >= 5 ? CommandLine.arguments[4] : nil

    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let window = NSWindow(
        contentRect: NSRect(x: 100, y: 100, width: 1280, height: 720),
        styleMask: [.titled, .closable, .resizable],
        backing: .buffered,
        defer: false
    )
    let videoView = VLCVideoView(frame: NSRect(x: 0, y: 0, width: 1280, height: 720))
    window.contentView = videoView
    window.orderBack(nil)

    print("=== Candidate B: VLCKit 4.0 Feasibility Spike ===")
    print(String(format: "Initial RSS: %.2f MB", currentRSSMB()))
    let lib = VLCLibrary.shared()
    print("VLCLibrary version: \(lib.version)")

    let player = VLCMediaPlayer(videoView: videoView)
    let observer = VLCDelegateObserver()
    player.delegate = observer

    var targets: [(String, URL)] = [
        "sample_h264_aac.mp4",
        "sample_hevc_8bit.mov",
        "sample_hevc_10bit.mkv",
        "sample_av1.mkv",
        "sample_vp9.webm",
        "sample_mpeg2.ts",
        "sample_multitrack.mkv",
        "sample_4k_60fps.mp4",
        "sample_corrupt.mp4"
    ].map { ($0, corpusDir.appendingPathComponent($0)) }

    if FileManager.default.fileExists(atPath: realLecturePath) {
        targets.append(("01_Nephrology_GN_Visual_Lecture.mp4 (87m)", URL(fileURLWithPath: realLecturePath)))
    }

    print("")
    for (name, url) in targets {
        let t0 = DispatchTime.now().uptimeNanoseconds
        guard let media = VLCMedia(url: url) else {
            print("[FAIL] \(name) VLCMedia(url:) returned nil")
            continue
        }
        player.media = media
        player.play()
        let (ok, finalState) = waitForPlayingOrError(player, timeoutSec: 6.0)
        let t1 = DispatchTime.now().uptimeNanoseconds
        let loadMs = Double(t1 - t0) / 1_000_000.0

        if !ok {
            print("[FAIL] \(name) load=\(String(format: "%.1f", loadMs))ms state=\(finalState.rawValue)")
            player.stop()
            continue
        }

        pumpRunLoop(0.35)
        let durMs = Double(media.length.intValue)
        let durSec = durMs / 1000.0
        let vTracks = player.videoTracks
        let aTracks = player.audioTracks
        let tTracks = player.textTracks
        let chapters = player.numberOfChapters(forTitle: player.currentTitleIndex)

        let vCodec = vTracks.first?.codecName() ?? "-"
        let aCodec = aTracks.first?.codecName() ?? "-"

        // Seek test
        let targetSec = durSec > 7.0 ? 3.5 : max(0.5, durSec * 0.5)
        let targetMs = Int32(targetSec * 1000.0)
        let s0 = DispatchTime.now().uptimeNanoseconds
        player.time = VLCTime(int: targetMs)
        pumpRunLoop(0.25)
        let s1 = DispatchTime.now().uptimeNanoseconds
        let actualSec = Double(player.time.intValue) / 1000.0
        let seekLatencyMs = Double(s1 - s0) / 1_000_000.0

        print("[PASS] \(name)")
        print(String(format: "  load=%.1fms dur=%.2fs vcodec=%@ acodec=%@ chapters=%d",
                     loadMs, durSec, vCodec, aCodec, chapters))
        print("  tracks=(V:\(vTracks.count) A:\(aTracks.count) S:\(tTracks.count))")
        print(String(format: "  seek target=%.3fs actual=%.3fs err=%.3fs latency=%.1fms",
                     targetSec, actualSec, abs(actualSec - targetSec), seekLatencyMs))

        if name == "sample_multitrack.mkv" {
            if aTracks.count >= 2 { aTracks[1].isSelectedExclusively = true }
            if tTracks.count >= 2 {
                player.selectTextTracks([tTracks[1], tTracks[0]])
            }
            pumpRunLoop(0.2)
            let selectedSubs = player.textTracks.filter { $0.isSelected }.map { $0.trackName }
            print("  multitrack switch -> audioSel=\(player.audioTracks.filter { $0.isSelected }.map { $0.trackName }) textSel=\(selectedSubs)")

            observer.stepResult = nil
            player.gotoNextFrame()
            pumpRunLoop(0.2)
            print("  gotoNextFrame -> result=\(observer.stepResult?.rawValue ?? -1)")

            player.rate = 1.5
            player.adjustFilter.isEnabled = true
            player.adjustFilter.brightness.value = NSNumber(value: 1.15)
            player.adjustFilter.contrast.value = NSNumber(value: 1.2)
            let eq = VLCAudioEqualizer(preset: VLCAudioEqualizer.presets.first!)
            player.equalizer = eq
            pumpRunLoop(0.15)
            print("  rate=\(player.rate) adjustEnabled=\(player.adjustFilter.isEnabled) eqPresets=\(VLCAudioEqualizer.presets.count)")

            player.rate = 1.0
            player.adjustFilter.isEnabled = false
            player.equalizer = nil
        }

        player.stop()
    }

    // Subtitle snapshot test (SRT + ASS + Real lecture)
    print("")
    print("=== VLCKit 4.0 Subtitle Snapshot Verification ===")
    let baseMP4 = corpusDir.appendingPathComponent("sample_h264_aac.mp4")
    let vlcSubCases: [(String, URL, URL, Int32, String)] = [
        ("Mixed SRT t=2.8s", baseMP4, corpusDir.appendingPathComponent("sample_arabic_mixed.srt"), 2800, "vlc_sub_srt_mixed.png"),
        ("Bilingual ASS t=2.8s", baseMP4, corpusDir.appendingPathComponent("sample_arabic_mixed.ass"), 2800, "vlc_sub_ass_dualpos.png"),
    ]
    for (label, vURL, sURL, seekMs, outName) in vlcSubCases {
        guard let m = VLCMedia(url: vURL) else { continue }
        player.media = m
        player.play()
        _ = waitForPlayingOrError(player, timeoutSec: 5.0)
        let slaveRc = player.addPlaybackSlave(sURL, type: .subtitle, enforce: true)
        player.time = VLCTime(int: seekMs)
        pumpRunLoop(0.45)
        observer.snapshotCompleted = false
        let outPath = artifactsDir.appendingPathComponent(outName).path
        player.saveVideoSnapshot(at: outPath, withWidth: 0, andHeight: 0)
        pumpRunLoop(0.45)
        let exists = FileManager.default.fileExists(atPath: outPath)
        print("  [\(exists ? "OK" : "NO_FILE")] \(label): addSlave=\(slaveRc) notif=\(observer.snapshotCompleted) -> \(outName)")
        player.stop()
    }

    if let realLectureSRT, FileManager.default.fileExists(atPath: realLecturePath), FileManager.default.fileExists(atPath: realLectureSRT),
       let m = VLCMedia(url: URL(fileURLWithPath: realLecturePath)) {
        player.media = m
        player.play()
        _ = waitForPlayingOrError(player, timeoutSec: 5.0)
        let slaveRc = player.addPlaybackSlave(URL(fileURLWithPath: realLectureSRT), type: .subtitle, enforce: true)
        player.time = VLCTime(int: 25000)
        pumpRunLoop(0.45)
        let outPath = artifactsDir.appendingPathComponent("vlc_sub_real_nephrology_25s.png").path
        player.saveVideoSnapshot(at: outPath, withWidth: 0, andHeight: 0)
        pumpRunLoop(0.45)
        let exists = FileManager.default.fileExists(atPath: outPath)
        print("  [\(exists ? "OK" : "NO_FILE")] Real Lecture SRT t=25s: addSlave=\(slaveRc) -> vlc_sub_real_nephrology_25s.png")
        player.stop()
    }

    // 5x create/play/stop/destroy RSS delta
    let rssBefore = currentRSSMB()
    for _ in 0..<5 {
        let p = VLCMediaPlayer(videoView: videoView)
        p.media = VLCMedia(url: baseMP4)
        p.play()
        _ = waitForPlayingOrError(p, timeoutSec: 4.0)
        pumpRunLoop(0.15)
        p.stop()
    }
    let rssAfter = currentRSSMB()
    print("")
    print(String(format: "5x VLCMediaPlayer create/play/stop RSS: %.2f MB -> %.2f MB (delta %.2f MB)",
                 rssBefore, rssAfter, rssAfter - rssBefore))
}

@main
struct Entry {
    @MainActor
    static func main() {
        runVLCSpike()
    }
}
