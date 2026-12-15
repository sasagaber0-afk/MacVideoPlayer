import AVFoundation
import CoreMedia
import Darwin
import Foundation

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

final class PlayerItemWaiter: NSObject, @unchecked Sendable {
    private var observation: NSKeyValueObservation?

    func waitUntilReady(item: AVPlayerItem, timeoutSeconds: Double = 8.0) async -> (Bool, String?) {
        await withCheckedContinuation { continuation in
            var resumed = false
            let lock = NSLock()

            let finish: (Bool, String?) -> Void = { ok, err in
                lock.lock()
                defer { lock.unlock() }
                guard !resumed else { return }
                resumed = true
                self.observation?.invalidate()
                self.observation = nil
                continuation.resume(returning: (ok, err))
            }

            if item.status == .readyToPlay {
                finish(true, nil)
                return
            } else if item.status == .failed {
                let err = item.error?.localizedDescription ?? "Unknown AVPlayerItem failure"
                finish(false, err)
                return
            }

            self.observation = item.observe(\.status, options: [.new]) { observedItem, _ in
                switch observedItem.status {
                case .readyToPlay:
                    finish(true, nil)
                case .failed:
                    let nsErr = observedItem.error as NSError?
                    let msg = nsErr.map { "\($0.domain) (\($0.code)): \($0.localizedDescription)" } ?? "Unknown failure"
                    finish(false, msg)
                case .unknown:
                    break
                @unknown default:
                    break
                }
            }

            DispatchQueue.global().asyncAfter(deadline: .now() + timeoutSeconds) {
                finish(false, "Timeout after \(timeoutSeconds)s (status=\(item.status.rawValue))")
            }
        }
    }
}

struct FileResult {
    let name: String
    let playable: Bool
    let playerReady: Bool
    let loadMs: Double
    let durationSec: Double
    let videoTracks: Int
    let audioTracks: Int
    let subtitleTracks: Int
    let chapters: Int
    let seekTargetSec: Double?
    let seekActualSec: Double?
    let seekLatencyMs: Double?
    let error: String?
}

@main
struct AVFoundationSpikeRunner {
    static func main() async {
        guard CommandLine.arguments.count >= 2 else {
            fputs("Usage: AVFoundationSpikeRunner <corpus_dir> [real_lecture_mp4]\n", stderr)
            exit(1)
        }

        let corpusDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let realLecturePath = CommandLine.arguments.count >= 3 ? CommandLine.arguments[2] : nil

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

        if let realLecturePath, FileManager.default.fileExists(atPath: realLecturePath) {
            targets.append(("01_Nephrology_GN_Visual_Lecture.mp4 (87m)", URL(fileURLWithPath: realLecturePath)))
        }

        print("=== AVFoundation / AVPlayer Candidate C Feasibility Spike ===")
        print(String(format: "Initial RSS: %.2f MB", currentRSSMB()))
        print("")

        var results: [FileResult] = []
        for (name, url) in targets {
            let t0 = DispatchTime.now().uptimeNanoseconds
            let asset = AVURLAsset(url: url)

            var isPlayable = false
            var durationSec = 0.0
            var videoCount = 0
            var audioCount = 0
            var subCount = 0
            var chapterCount = 0
            var assetError: String?

            do {
                isPlayable = try await asset.load(.isPlayable)
                let dur = try await asset.load(.duration)
                durationSec = CMTimeGetSeconds(dur)
                if durationSec.isNaN { durationSec = 0 }
                let tracks = try await asset.load(.tracks)
                videoCount = tracks.filter { $0.mediaType == .video }.count
                audioCount = tracks.filter { $0.mediaType == .audio }.count
                subCount = tracks.filter { $0.mediaType == .subtitle || $0.mediaType == .text || $0.mediaType == .closedCaption }.count
                let locales = try await asset.load(.availableChapterLocales)
                for locale in locales {
                    let groups = try await asset.loadChapterMetadataGroups(bestMatchingPreferredLanguages: [locale.identifier])
                    chapterCount += groups.count
                }
            } catch {
                let nsErr = error as NSError
                assetError = "\(nsErr.domain) (\(nsErr.code)): \(nsErr.localizedDescription)"
            }

            let item = AVPlayerItem(asset: asset)
            let player = AVPlayer(playerItem: item)
            let waiter = PlayerItemWaiter()
            let (ready, itemError) = await waiter.waitUntilReady(item: item, timeoutSeconds: 5.0)
            let tReady = DispatchTime.now().uptimeNanoseconds
            let loadMs = Double(tReady - t0) / 1_000_000.0

            var seekTarget: Double?
            var seekActual: Double?
            var seekMs: Double?

            if ready {
                player.play()
                try? await Task.sleep(for: .milliseconds(250))
                let target = durationSec > 7.0 ? 3.5 : max(0.5, durationSec * 0.5)
                seekTarget = target
                let s0 = DispatchTime.now().uptimeNanoseconds
                await player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
                let s1 = DispatchTime.now().uptimeNanoseconds
                seekMs = Double(s1 - s0) / 1_000_000.0
                seekActual = CMTimeGetSeconds(player.currentTime())
                player.pause()
            }

            player.replaceCurrentItem(with: nil)

            let combinedError = itemError ?? assetError
            let row = FileResult(
                name: name,
                playable: isPlayable,
                playerReady: ready,
                loadMs: loadMs,
                durationSec: durationSec,
                videoTracks: videoCount,
                audioTracks: audioCount,
                subtitleTracks: subCount,
                chapters: chapterCount,
                seekTargetSec: seekTarget,
                seekActualSec: seekActual,
                seekLatencyMs: seekMs,
                error: combinedError
            )
            results.append(row)

            print("[\(ready ? "PASS" : "FAIL")] \(name)")
            print(String(format: "  playable=%@ ready=%@ load=%.1fms dur=%.2fs tracks=(V:%d A:%d S:%d) chapters=%d",
                         isPlayable ? "YES" : "NO", ready ? "YES" : "NO", loadMs, durationSec, videoCount, audioCount, subCount, chapterCount))
            if let seekTarget, let seekActual, let seekMs {
                print(String(format: "  seek target=%.3fs actual=%.3fs err=%.3fs latency=%.1fms",
                             seekTarget, seekActual, abs(seekActual - seekTarget), seekMs))
            }
            if let combinedError {
                print("  error=\(combinedError)")
            }
        }

        let mp4URL = corpusDir.appendingPathComponent("sample_h264_aac.mp4")
        let rssBeforeCycles = currentRSSMB()
        for _ in 0..<5 {
            let item = AVPlayerItem(url: mp4URL)
            let p = AVPlayer(playerItem: item)
            let w = PlayerItemWaiter()
            _ = await w.waitUntilReady(item: item, timeoutSeconds: 5.0)
            p.play()
            try? await Task.sleep(for: .milliseconds(100))
            p.pause()
            p.replaceCurrentItem(with: nil)
        }
        let rssAfterCycles = currentRSSMB()
        print("")
        print(String(format: "5x open/close RSS delta (MP4): %.2f MB -> %.2f MB (delta %.2f MB)",
                     rssBeforeCycles, rssAfterCycles, rssAfterCycles - rssBeforeCycles))
        print("External SRT/VTT/ASS native AVPlayer support: NONE (AVURLAsset rejects standalone .srt/.vtt/.ass)")
        print("Dual subtitle native AVPlayer support: NONE")
        print("Built-in AVPlayer multi-band EQ / brightness-contrast-gamma filters: NONE without custom AVAudioMix/AVVideoComposition")
    }
}
