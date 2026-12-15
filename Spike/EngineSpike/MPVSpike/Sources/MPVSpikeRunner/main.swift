import AppKit
import CoreGraphics
import Darwin
import Foundation
import Libmpv
import Metal
import QuartzCore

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

final class MPVTestPlayer {
    private var mpv: OpaquePointer?
    private let metalLayer: CAMetalLayer

    init(metalLayer: CAMetalLayer) {
        self.metalLayer = metalLayer
    }

    func initialize(vo: String = "gpu-next", gpuContext: String = "moltenvk", hwdec: String = "videotoolbox") throws {
        guard let handle = mpv_create() else {
            throw NSError(domain: "MPVSpike", code: -1, userInfo: [NSLocalizedDescriptionKey: "mpv_create failed"])
        }
        self.mpv = handle

        mpv_set_option_string(handle, "vo", vo)
        if !gpuContext.isEmpty {
            mpv_set_option_string(handle, "gpu-api", "vulkan")
            mpv_set_option_string(handle, "gpu-context", gpuContext)
        }
        mpv_set_option_string(handle, "hwdec", hwdec)
        mpv_set_option_string(handle, "ao", "coreaudio")
        mpv_set_option_string(handle, "keep-open", "yes")
        mpv_set_option_string(handle, "pause", "no")
        mpv_set_option_string(handle, "audio-pitch-correction", "yes")
        mpv_set_option_string(handle, "sub-auto", "no")
        mpv_set_option_string(handle, "sub-font", "Geeza Pro")
        mpv_set_option_string(handle, "sub-font-size", "48")
        mpv_set_option_string(handle, "screenshot-format", "png")
        mpv_set_option_string(handle, "msg-level", "all=v")
        mpv_request_log_messages(handle, "warn")

        var wid = Int64(Int(bitPattern: Unmanaged.passUnretained(metalLayer).toOpaque()))
        let widStatus = mpv_set_option(handle, "wid", MPV_FORMAT_INT64, &wid)
        if widStatus < 0 {
            throw NSError(domain: "MPVSpike", code: Int(widStatus), userInfo: [NSLocalizedDescriptionKey: "Failed to set wid: \(String(cString: mpv_error_string(widStatus)))"])
        }

        let initStatus = mpv_initialize(handle)
        if initStatus < 0 {
            mpv_destroy(handle)
            self.mpv = nil
            throw NSError(domain: "MPVSpike", code: Int(initStatus), userInfo: [NSLocalizedDescriptionKey: "mpv_initialize failed: \(String(cString: mpv_error_string(initStatus)))"])
        }
    }

    func shutdown() {
        if let handle = mpv {
            mpv_terminate_destroy(handle)
            mpv = nil
        }
    }

    deinit {
        shutdown()
    }

    @discardableResult
    func command(_ args: [String]) -> Int32 {
        guard let handle = mpv else { return -1 }
        var cArgs: [UnsafePointer<CChar>?] = args.map { UnsafePointer(strdup($0)) }
        cArgs.append(nil)
        defer {
            for ptr in cArgs where ptr != nil {
                free(UnsafeMutablePointer(mutating: ptr))
            }
        }
        return cArgs.withUnsafeMutableBufferPointer { buf in
            mpv_command(handle, buf.baseAddress)
        }
    }

    func setString(_ name: String, _ value: String) -> Int32 {
        guard let handle = mpv else { return -1 }
        return mpv_set_property_string(handle, name, value)
    }

    func setDouble(_ name: String, _ value: Double) -> Int32 {
        guard let handle = mpv else { return -1 }
        var v = value
        return mpv_set_property(handle, name, MPV_FORMAT_DOUBLE, &v)
    }

    func setInt(_ name: String, _ value: Int64) -> Int32 {
        guard let handle = mpv else { return -1 }
        var v = value
        return mpv_set_property(handle, name, MPV_FORMAT_INT64, &v)
    }

    func getString(_ name: String) -> String? {
        guard let handle = mpv else { return nil }
        guard let ptr = mpv_get_property_string(handle, name) else { return nil }
        defer { mpv_free(ptr) }
        return String(cString: ptr)
    }

    func getDouble(_ name: String) -> Double? {
        guard let handle = mpv else { return nil }
        var val: Double = 0
        guard mpv_get_property(handle, name, MPV_FORMAT_DOUBLE, &val) >= 0 else { return nil }
        return val
    }

    func getInt(_ name: String) -> Int64? {
        guard let handle = mpv else { return nil }
        var val: Int64 = 0
        guard mpv_get_property(handle, name, MPV_FORMAT_INT64, &val) >= 0 else { return nil }
        return val
    }

    func loadFile(_ path: String, timeoutSec: Double = 8.0) -> (loaded: Bool, loadMs: Double, endReason: String?) {
        let t0 = DispatchTime.now().uptimeNanoseconds
        let cmdStatus = command(["loadfile", path, "replace"])
        if cmdStatus < 0 {
            return (false, 0, "loadfile error: \(String(cString: mpv_error_string(cmdStatus)))")
        }

        let deadline = Date().addingTimeInterval(timeoutSec)
        var loaded = false
        var endError: String?

        while Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
            guard let handle = mpv else { break }
            while let ev = mpv_wait_event(handle, 0.005) {
                let id = ev.pointee.event_id
                if id == MPV_EVENT_NONE { break }
                if id == MPV_EVENT_FILE_LOADED {
                    loaded = true
                } else if id == MPV_EVENT_PLAYBACK_RESTART {
                    if loaded {
                        let t1 = DispatchTime.now().uptimeNanoseconds
                        return (true, Double(t1 - t0) / 1_000_000.0, nil)
                    }
                } else if id == MPV_EVENT_END_FILE {
                    if let endPtr = ev.pointee.data?.assumingMemoryBound(to: mpv_event_end_file.self) {
                        let reason = endPtr.pointee.reason
                        let errCode = endPtr.pointee.error
                        if reason == MPV_END_FILE_REASON_ERROR {
                            endError = "MPV_END_FILE_REASON_ERROR (\(errCode)): \(String(cString: mpv_error_string(errCode)))"
                            let t1 = DispatchTime.now().uptimeNanoseconds
                            return (false, Double(t1 - t0) / 1_000_000.0, endError)
                        }
                    }
                }
            }
        }
        let t1 = DispatchTime.now().uptimeNanoseconds
        return (loaded, Double(t1 - t0) / 1_000_000.0, endError ?? (loaded ? nil : "Timed out waiting for playback restart"))
    }

    func pumpEvents(durationSec: Double, logWarnings: Bool = false) {
        let end = Date().addingTimeInterval(durationSec)
        while Date() < end {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.005))
            if let handle = mpv {
                while let ev = mpv_wait_event(handle, 0) {
                    let id = ev.pointee.event_id
                    if id == MPV_EVENT_NONE { break }
                    if logWarnings, id == MPV_EVENT_LOG_MESSAGE,
                       let msg = ev.pointee.data?.assumingMemoryBound(to: mpv_event_log_message.self) {
                        let prefix = msg.pointee.prefix.map { String(cString: $0) } ?? ""
                        let text = msg.pointee.text.map { String(cString: $0) } ?? ""
                        print("  [mpv-log:\(prefix)] \(text.trimmingCharacters(in: .newlines))")
                    }
                }
            }
        }
    }

    func seekAndMeasure(to seconds: Double, timeoutSec: Double = 5.0) -> (actual: Double, latencyMs: Double) {
        let t0 = DispatchTime.now().uptimeNanoseconds
        _ = command(["seek", String(format: "%.3f", seconds), "absolute+exact"])
        let deadline = Date().addingTimeInterval(timeoutSec)
        while Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.002))
            guard let handle = mpv else { break }
            while let ev = mpv_wait_event(handle, 0.002) {
                let id = ev.pointee.event_id
                if id == MPV_EVENT_NONE { break }
                if id == MPV_EVENT_PLAYBACK_RESTART {
                    let t1 = DispatchTime.now().uptimeNanoseconds
                    return (getDouble("time-pos") ?? -1, Double(t1 - t0) / 1_000_000.0)
                }
            }
        }
        let t1 = DispatchTime.now().uptimeNanoseconds
        return (getDouble("time-pos") ?? -1, Double(t1 - t0) / 1_000_000.0)
    }

    func saveRawScreenshot(to url: URL) -> (ok: Bool, details: String) {
        guard let handle = mpv else { return (false, "nil handle") }
        var args: [UnsafePointer<CChar>?] = [
            UnsafePointer(strdup("screenshot-raw")),
            UnsafePointer(strdup("subtitles")),
            nil
        ]
        defer {
            for ptr in args where ptr != nil {
                free(UnsafeMutablePointer(mutating: ptr))
            }
        }
        var result = mpv_node()
        let rc = args.withUnsafeMutableBufferPointer { buf in
            mpv_command_ret(handle, buf.baseAddress, &result)
        }
        guard rc >= 0 else {
            return (false, "mpv_command_ret rc=\(rc) (\(String(cString: mpv_error_string(rc))))")
        }
        defer { mpv_free_node_contents(&result) }
        guard result.format == MPV_FORMAT_NODE_MAP, let list = result.u.list else {
            return (false, "unexpected result node format=\(result.format.rawValue)")
        }

        var w = 0, h = 0, stride = 0
        var fmt = ""
        var bytePtr: UnsafeRawPointer?
        var byteSize = 0

        let count = Int(list.pointee.num)
        for i in 0..<count {
            guard let keyPtr = list.pointee.keys?[i] else { continue }
            let key = String(cString: keyPtr)
            let val = list.pointee.values[i]
            switch key {
            case "w":
                if val.format == MPV_FORMAT_INT64 { w = Int(val.u.int64) }
            case "h":
                if val.format == MPV_FORMAT_INT64 { h = Int(val.u.int64) }
            case "stride":
                if val.format == MPV_FORMAT_INT64 { stride = Int(val.u.int64) }
            case "format":
                if val.format == MPV_FORMAT_STRING, let s = val.u.string { fmt = String(cString: s) }
            case "data":
                if val.format == MPV_FORMAT_BYTE_ARRAY, let ba = val.u.ba {
                    bytePtr = UnsafeRawPointer(ba.pointee.data)
                    byteSize = ba.pointee.size
                }
            default:
                break
            }
        }

        guard w > 0, h > 0, stride > 0, let bytePtr, byteSize >= stride * h else {
            return (false, "invalid raw frame metadata w=\(w) h=\(h) stride=\(stride) fmt=\(fmt) bytes=\(byteSize)")
        }

        let rawData = Data(bytes: bytePtr, count: byteSize)
        guard let provider = CGDataProvider(data: rawData as CFData) else {
            return (false, "CGDataProvider failed")
        }

        let bitmapInfo: CGBitmapInfo
        if fmt == "bgra" {
            bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        } else {
            bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        }

        guard let cgImage = CGImage(
            width: w,
            height: h,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: stride,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        ) else {
            return (false, "CGImage creation failed for fmt=\(fmt)")
        }

        let rep = NSBitmapImageRep(cgImage: cgImage)
        guard let pngData = rep.representation(using: .png, properties: [:]) else {
            return (false, "PNG representation failed")
        }
        do {
            try pngData.write(to: url)
            return (true, "\(w)x\(h) fmt=\(fmt) (\(pngData.count) bytes)")
        } catch {
            return (false, "write failed: \(error)")
        }
    }

    func trackCounts() -> (video: Int, audio: Int, sub: Int, detail: String) {
        let count = Int(getInt("track-list/count") ?? 0)
        var v = 0, a = 0, s = 0
        var details: [String] = []
        for i in 0..<count {
            let type = getString("track-list/\(i)/type") ?? "?"
            let codec = getString("track-list/\(i)/codec") ?? "?"
            let lang = getString("track-list/\(i)/lang") ?? "-"
            let title = getString("track-list/\(i)/title") ?? ""
            if type == "video" { v += 1 }
            else if type == "audio" { a += 1 }
            else if type == "sub" { s += 1 }
            details.append("\(type):\(codec)(\(lang)\(title.isEmpty ? "" : ":\(title)"))")
        }
        return (v, a, s, details.joined(separator: ", "))
    }
}

@MainActor
func runAll() {
    guard CommandLine.arguments.count >= 4 else {
        fputs("Usage: MPVSpikeRunner <corpus_dir> <artifacts_dir> <real_lecture_mp4> [real_lecture_srt]\n", stderr)
        exit(1)
    }

    let corpusDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    let artifactsDir = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
    let realLecturePath = CommandLine.arguments[3]
    let realLectureSRT = CommandLine.arguments.count >= 5 ? CommandLine.arguments[4] : nil

    // Initialize AppKit headless window hosting a CAMetalLayer so MoltenVK swapchain presents real frames
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let window = NSWindow(
        contentRect: NSRect(x: 100, y: 100, width: 1280, height: 720),
        styleMask: [.titled, .closable, .resizable],
        backing: .buffered,
        defer: false
    )
    let hostView = NSView(frame: NSRect(x: 0, y: 0, width: 1280, height: 720))
    hostView.wantsLayer = true
    let metalLayer = CAMetalLayer()
    metalLayer.frame = hostView.bounds
    metalLayer.drawableSize = CGSize(width: 1280, height: 720)
    metalLayer.contentsScale = 1.0
    metalLayer.device = MTLCreateSystemDefaultDevice()
    hostView.layer = metalLayer
    window.contentView = hostView
    window.orderBack(nil)

    print("=== Candidate A: libmpv (MPVKit 1.1.1 / mpv v0.42.0) Feasibility Spike ===")
    print(String(format: "Initial RSS: %.2f MB", currentRSSMB()))

    let player = MPVTestPlayer(metalLayer: metalLayer)
    do {
        try player.initialize(vo: "gpu-next", gpuContext: "moltenvk", hwdec: "videotoolbox")
        print("mpv_initialize(vo=gpu-next, gpu-context=moltenvk, hwdec=videotoolbox): OK")
        print("mpv-version: \(player.getString("mpv-version") ?? "unknown")")
        print("ffmpeg-version: \(player.getString("ffmpeg-version") ?? "unknown")")
        print("libass-version: \(player.getString("libass-version") ?? "unknown")")
    } catch {
        print("FATAL: \(error)")
        exit(2)
    }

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
        let (ok, loadMs, endErr) = player.loadFile(url.path, timeoutSec: 8.0)
        if !ok {
            print("[FAIL] \(name) load=\(String(format: "%.1f", loadMs))ms err=\(endErr ?? "unknown")")
            continue
        }
        player.pumpEvents(durationSec: 0.35)
        let dur = player.getDouble("duration") ?? 0
        let vCodec = player.getString("video-codec") ?? "-"
        let aCodec = player.getString("audio-codec-name") ?? "-"
        let hwdecCur = player.getString("hwdec-current") ?? "none/sw"
        let chapters = player.getInt("chapter-list/count") ?? 0
        let tracks = player.trackCounts()

        // Accurate seek test
        let targetSeek = dur > 7.0 ? 3.5 : max(0.5, dur * 0.5)
        let (actualPos, seekMs) = player.seekAndMeasure(to: targetSeek)

        print("[PASS] \(name)")
        print(String(format: "  load=%.1fms dur=%.2fs vcodec=%@ acodec=%@ hwdec=%@ chapters=%lld",
                     loadMs, dur, vCodec, aCodec, hwdecCur, chapters))
        print("  tracks=(V:\(tracks.video) A:\(tracks.audio) S:\(tracks.sub)) [\(tracks.detail)]")
        print(String(format: "  seek target=%.3fs actual=%.3fs err=%.3fs latency=%.1fms",
                     targetSeek, actualPos, abs(actualPos - targetSeek), seekMs))

        // Special tests on multitrack MKV: track switching, dual subtitles, frame-step, speed, filters
        if name == "sample_multitrack.mkv" {
            _ = player.setInt("aid", 2)
            _ = player.setInt("sid", 2)
            _ = player.setInt("secondary-sid", 1)
            player.pumpEvents(durationSec: 0.2)
            let aid = player.getInt("aid") ?? -1
            let sid = player.getInt("sid") ?? -1
            let secSid = player.getInt("secondary-sid") ?? -1
            print("  multitrack switch -> aid=\(aid), sid=\(sid), secondary-sid=\(secSid)")

            _ = player.setString("pause", "yes")
            let tBeforeStep = player.getDouble("time-pos") ?? 0
            _ = player.command(["frame-step"])
            player.pumpEvents(durationSec: 0.15)
            let tAfterStep = player.getDouble("time-pos") ?? 0
            print(String(format: "  frame-step -> %.4fs -> %.4fs (delta=%.4fs)", tBeforeStep, tAfterStep, tAfterStep - tBeforeStep))

            _ = player.setDouble("speed", 1.5)
            let speedSet = player.getDouble("speed") ?? 0
            _ = player.setDouble("brightness", 12)
            _ = player.setDouble("contrast", 15)
            let br = player.getDouble("brightness") ?? 0
            let ct = player.getDouble("contrast") ?? 0
            let afRes = player.setString("af", "lavfi=[equalizer=f=1000:t=q:w=1:g=4]")
            let afCur = player.getString("af") ?? ""
            print("  speed=\(speedSet) (pitch-correction=\(player.getString("audio-pitch-correction") ?? "?")) brightness=\(br) contrast=\(ct) af_rc=\(afRes) af=\(afCur)")

            // Reset filters/props
            _ = player.setDouble("speed", 1.0)
            _ = player.setDouble("brightness", 0)
            _ = player.setDouble("contrast", 0)
            _ = player.setString("af", "")
            _ = player.setInt("secondary-sid", 0)
            _ = player.setString("pause", "no")
        }
    }

    // Subtitle rendering verification -> capture real PNG screenshots with subtitles!
    print("")
    print("=== Subtitle Rendering & Arabic/Bidi Frame Capture ===")
    let baseVideo = corpusDir.appendingPathComponent("sample_h264_aac.mp4").path
    let subTests: [(label: String, video: String, sub: String, seekSec: Double, outName: String)] = [
        ("Mixed SRT t=2.8s", baseVideo, corpusDir.appendingPathComponent("sample_arabic_mixed.srt").path, 2.8, "mpv_sub_srt_mixed.png"),
        ("Mixed SRT numbers/units t=4.8s", baseVideo, corpusDir.appendingPathComponent("sample_arabic_mixed.srt").path, 4.8, "mpv_sub_srt_numbers.png"),
        ("Mixed VTT t=2.8s", baseVideo, corpusDir.appendingPathComponent("sample_arabic_mixed.vtt").path, 2.8, "mpv_sub_vtt_mixed.png"),
        ("Bilingual ASS t=2.8s", baseVideo, corpusDir.appendingPathComponent("sample_arabic_mixed.ass").path, 2.8, "mpv_sub_ass_dualpos.png"),
    ]

    for test in subTests {
        _ = player.loadFile(test.video, timeoutSec: 8.0)
        _ = player.command(["sub-remove"])
        let addRc = player.command(["sub-add", test.sub, "select"])
        _ = player.setString("pause", "no")
        _ = player.seekAndMeasure(to: test.seekSec)
        player.pumpEvents(durationSec: 0.25)
        _ = player.setString("pause", "yes")
        let outURL = artifactsDir.appendingPathComponent(test.outName)
        let shot = player.saveRawScreenshot(to: outURL)
        print("  [\(shot.ok ? "OK" : "FAIL")] \(test.label): sub-add=\(addRc) \(shot.details) -> \(test.outName)")
    }

    if let realLectureSRT, FileManager.default.fileExists(atPath: realLecturePath), FileManager.default.fileExists(atPath: realLectureSRT) {
        _ = player.loadFile(realLecturePath, timeoutSec: 8.0)
        _ = player.command(["sub-remove"])
        let addRc = player.command(["sub-add", realLectureSRT, "select"])
        _ = player.setString("pause", "no")
        _ = player.seekAndMeasure(to: 25.0)
        player.pumpEvents(durationSec: 0.3)
        _ = player.setString("pause", "yes")
        let outURL = artifactsDir.appendingPathComponent("mpv_sub_real_nephrology_25s.png")
        let shot = player.saveRawScreenshot(to: outURL)
        print("  [\(shot.ok ? "OK" : "FAIL")] Real Nephrology Lecture SRT t=25s: sub-add=\(addRc) \(shot.details) -> mpv_sub_real_nephrology_25s.png")
    }

    // Dual subtitle visual check on sample_multitrack.mkv
    _ = player.loadFile(corpusDir.appendingPathComponent("sample_multitrack.mkv").path, timeoutSec: 8.0)
    _ = player.setInt("sid", 2)
    _ = player.setInt("secondary-sid", 1)
    _ = player.setString("pause", "no")
    _ = player.seekAndMeasure(to: 3.2)
    player.pumpEvents(durationSec: 0.25)
    _ = player.setString("pause", "yes")
    let dualURL = artifactsDir.appendingPathComponent("mpv_sub_dual_tracks.png")
    let dualShot = player.saveRawScreenshot(to: dualURL)
    print("  [\(dualShot.ok ? "OK" : "FAIL")] Dual subtitles (sid=2 primary ara, secondary-sid=1 eng): \(dualShot.details) -> mpv_sub_dual_tracks.png")

    player.shutdown()

    // 5x full engine create/open/seek/destroy cycle RSS check
    let rssBefore = currentRSSMB()
    for _ in 0..<5 {
        let p = MPVTestPlayer(metalLayer: metalLayer)
        try? p.initialize(vo: "gpu-next", gpuContext: "moltenvk", hwdec: "videotoolbox")
        _ = p.loadFile(baseVideo, timeoutSec: 5.0)
        p.pumpEvents(durationSec: 0.15)
        _ = p.command(["seek", "2.0", "absolute+exact"])
        p.pumpEvents(durationSec: 0.1)
        p.shutdown()
    }
    let rssAfter = currentRSSMB()
    print("")
    print(String(format: "5x full mpv create/open/seek/destroy RSS: %.2f MB -> %.2f MB (delta %.2f MB)",
                 rssBefore, rssAfter, rssAfter - rssBefore))
}

@main
struct Entry {
    static func main() {
        runAll()
    }
}
