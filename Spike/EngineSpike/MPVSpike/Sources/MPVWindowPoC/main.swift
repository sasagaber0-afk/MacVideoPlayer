import AppKit
import Combine
import Foundation
import Libmpv
import Metal
import QuartzCore
import SwiftUI

@MainActor
final class SpikePlayerViewModel: ObservableObject {
    @Published var isPlaying = false
    @Published var currentTime: Double = 0
    @Published var duration: Double = 0
    @Published var videoCodec: String = "—"
    @Published var hwdecBackend: String = "—"
    @Published var subtitlesEnabled = true
    @Published var statusText: String = "Ready"
    @Published var windowID: CGWindowID = 0

    private var mpv: OpaquePointer?
    private weak var metalLayer: CAMetalLayer?
    private var pollTimer: Timer?
    private var isShutDown = false

    func attachAndStart(layer: CAMetalLayer, initialFile: String?, initialSub: String?, seekSec: Double?) {
        guard mpv == nil else { return }
        self.metalLayer = layer

        guard let handle = mpv_create() else {
            statusText = "mpv_create failed"
            return
        }
        mpv = handle

        mpv_set_option_string(handle, "vo", "gpu-next")
        mpv_set_option_string(handle, "gpu-api", "vulkan")
        mpv_set_option_string(handle, "gpu-context", "moltenvk")
        mpv_set_option_string(handle, "hwdec", "videotoolbox")
        mpv_set_option_string(handle, "ao", "coreaudio")
        mpv_set_option_string(handle, "keep-open", "yes")
        mpv_set_option_string(handle, "sub-font", "Geeza Pro")
        mpv_set_option_string(handle, "sub-font-size", "48")
        mpv_set_option_string(handle, "sub-margin-y", "90")
        mpv_set_option_string(handle, "msg-level", "all=warn")

        var wid = Int64(Int(bitPattern: Unmanaged.passUnretained(layer).toOpaque()))
        mpv_set_option(handle, "wid", MPV_FORMAT_INT64, &wid)

        let rc = mpv_initialize(handle)
        if rc < 0 {
            statusText = "mpv_initialize failed: \(String(cString: mpv_error_string(rc)))"
            mpv_destroy(handle)
            mpv = nil
            return
        }

        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.pumpEventsAndSync()
            }
        }

        if let initialFile {
            load(path: initialFile, subtitlePath: initialSub, seekTo: seekSec)
        }
    }

    func load(path: String, subtitlePath: String? = nil, seekTo: Double? = nil) {
        guard let handle = mpv else { return }
        sendCommand(["loadfile", path, "replace"])
        if let subtitlePath {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.sendCommand(["sub-add", subtitlePath, "select"])
            }
        }
        if let seekTo {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                self?.sendCommand(["seek", String(format: "%.2f", seekTo), "absolute+exact"])
            }
        }
        statusText = URL(fileURLWithPath: path).lastPathComponent
        isPlaying = true
        _ = handle
    }

    func togglePlayPause() {
        guard let handle = mpv else { return }
        var paused: Int32 = 0
        if mpv_get_property(handle, "pause", MPV_FORMAT_FLAG, &paused) >= 0 {
            var next: Int32 = paused == 0 ? 1 : 0
            mpv_set_property(handle, "pause", MPV_FORMAT_FLAG, &next)
            isPlaying = (next == 0)
        }
    }

    func seek(by delta: Double) {
        sendCommand(["seek", String(format: "%.2f", delta), "relative"])
    }

    func seek(to seconds: Double) {
        sendCommand(["seek", String(format: "%.2f", seconds), "absolute"])
    }

    func toggleSubtitles() {
        guard let handle = mpv else { return }
        subtitlesEnabled.toggle()
        mpv_set_property_string(handle, "sub-visibility", subtitlesEnabled ? "yes" : "no")
    }

    func updateDrawableSize(_ size: CGSize, scale: CGFloat) {
        guard let metalLayer else { return }
        let pxW = max(1, floor(size.width * scale))
        let pxH = max(1, floor(size.height * scale))
        if metalLayer.contentsScale != scale {
            metalLayer.contentsScale = scale
        }
        if metalLayer.drawableSize.width != pxW || metalLayer.drawableSize.height != pxH {
            metalLayer.drawableSize = CGSize(width: pxW, height: pxH)
        }
    }

    func shutdown() {
        guard !isShutDown else { return }
        isShutDown = true
        pollTimer?.invalidate()
        pollTimer = nil
        if let handle = mpv {
            mpv_terminate_destroy(handle)
            mpv = nil
        }
    }

    private func sendCommand(_ args: [String]) {
        guard let handle = mpv else { return }
        var cArgs: [UnsafePointer<CChar>?] = args.map { UnsafePointer(strdup($0)) }
        cArgs.append(nil)
        defer {
            for ptr in cArgs where ptr != nil {
                free(UnsafeMutablePointer(mutating: ptr))
            }
        }
        _ = cArgs.withUnsafeMutableBufferPointer { buf in
            mpv_command(handle, buf.baseAddress)
        }
    }

    private func pumpEventsAndSync() {
        guard let handle = mpv else { return }
        while let ev = mpv_wait_event(handle, 0) {
            if ev.pointee.event_id == MPV_EVENT_NONE { break }
        }
        var t: Double = 0
        if mpv_get_property(handle, "time-pos", MPV_FORMAT_DOUBLE, &t) >= 0 { currentTime = t }
        var d: Double = 0
        if mpv_get_property(handle, "duration", MPV_FORMAT_DOUBLE, &d) >= 0 { duration = d }
        var paused: Int32 = 0
        if mpv_get_property(handle, "pause", MPV_FORMAT_FLAG, &paused) >= 0 { isPlaying = (paused == 0) }
        if let vc = mpv_get_property_string(handle, "video-codec") {
            videoCodec = String(cString: vc)
            mpv_free(vc)
        }
        if let hw = mpv_get_property_string(handle, "hwdec-current") {
            hwdecBackend = String(cString: hw)
            mpv_free(hw)
        }
    }
}

final class MetalVideoNSView: NSView {
    let metalLayer = CAMetalLayer()
    var onSizeChange: ((CGSize, CGFloat) -> Void)?
    var onAttachLayer: ((CAMetalLayer) -> Void)?
    var onWindowReady: ((CGWindowID) -> Void)?
    private var didAttach = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        metalLayer.device = MTLCreateSystemDefaultDevice()
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.framebufferOnly = true
        metalLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        layer = metalLayer
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        let scale = window.backingScaleFactor
        metalLayer.contentsScale = scale
        metalLayer.drawableSize = CGSize(width: max(1, bounds.width * scale), height: max(1, bounds.height * scale))
        onWindowReady?(CGWindowID(window.windowNumber))
        if !didAttach {
            didAttach = true
            onAttachLayer?(metalLayer)
        }
    }

    override func layout() {
        super.layout()
        let scale = window?.backingScaleFactor ?? 2.0
        onSizeChange?(bounds.size, scale)
    }
}

struct VideoSurfaceRepresentable: NSViewRepresentable {
    @ObservedObject var vm: SpikePlayerViewModel
    let initialFile: String?
    let initialSub: String?
    let seekSec: Double?

    func makeNSView(context: Context) -> MetalVideoNSView {
        let view = MetalVideoNSView()
        view.onSizeChange = { [weak vm] size, scale in
            Task { @MainActor in vm?.updateDrawableSize(size, scale: scale) }
        }
        view.onWindowReady = { [weak vm] wid in
            Task { @MainActor in vm?.windowID = wid }
        }
        view.onAttachLayer = { [weak vm] layer in
            Task { @MainActor in
                vm?.attachAndStart(layer: layer, initialFile: initialFile, initialSub: initialSub, seekSec: seekSec)
            }
        }
        return view
    }

    func updateNSView(_ nsView: MetalVideoNSView, context: Context) {}
}

struct SpikePlayerContentView: View {
    @ObservedObject var vm: SpikePlayerViewModel
    let initialFile: String?
    let initialSub: String?
    let seekSec: Double?

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.ignoresSafeArea()
            VideoSurfaceRepresentable(vm: vm, initialFile: initialFile, initialSub: initialSub, seekSec: seekSec)
                .ignoresSafeArea()

            floatingControlBar
                .padding(.horizontal, 20)
                .padding(.bottom, 18)
        }
        .frame(minWidth: 760, minHeight: 480)
    }

    @ViewBuilder
    private var floatingControlBar: some View {
        let bar = HStack(spacing: 12) {
            Button(action: { vm.seek(by: -10) }) {
                Image(systemName: "gobackward.10")
            }
            .buttonStyle(.plain)

            Button(action: { vm.togglePlayPause() }) {
                Image(systemName: vm.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title3)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)

            Button(action: { vm.seek(by: 10) }) {
                Image(systemName: "goforward.10")
            }
            .buttonStyle(.plain)

            Slider(
                value: Binding(
                    get: { vm.currentTime },
                    set: { vm.seek(to: $0) }
                ),
                in: 0...max(1, vm.duration)
            )
            .frame(minWidth: 220)

            Text("\(formatTime(vm.currentTime)) / \(formatTime(vm.duration))")
                .font(.caption.monospacedDigit())

            Button(action: { vm.toggleSubtitles() }) {
                Image(systemName: vm.subtitlesEnabled ? "captions.bubble.fill" : "captions.bubble")
            }
            .buttonStyle(.plain)

            Text(vm.hwdecBackend.isEmpty ? "SW" : vm.hwdecBackend)
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.primary.opacity(0.12), in: Capsule())
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)

        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: 10) {
                bar
                    .glassEffect(.regular, in: Capsule())
            }
        } else {
            bar
                .background(.ultraThinMaterial, in: Capsule())
        }
    }

    private func formatTime(_ sec: Double) -> String {
        guard sec.isFinite, sec >= 0 else { return "00:00" }
        let total = Int(sec)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }
}

@MainActor
final class PoCAppDelegate: NSObject, NSApplicationDelegate {
    let vm = SpikePlayerViewModel()
    var window: NSWindow?
    var smokeDurationSec: Double?
    var initialFile: String?
    var initialSub: String?
    var seekSec: Double?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let content = SpikePlayerContentView(vm: vm, initialFile: initialFile, initialSub: initialSub, seekSec: seekSec)
        let hosting = NSHostingView(rootView: content)
        let win = NSWindow(
            contentRect: NSRect(x: 120, y: 120, width: 1120, height: 660),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "MacVideoPlayer — Phase 0 Liquid Glass + libmpv PoC"
        win.contentView = hosting
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = win

        if let smokeDurationSec {
            DispatchQueue.main.asyncAfter(deadline: .now() + smokeDurationSec) { [weak self] in
                guard let self else { return }
                print(String(format: "MPVWindowPoC Smoke Complete: time=%.2fs dur=%.2fs hwdec=%@ codec=%@",
                             self.vm.currentTime, self.vm.duration, self.vm.hwdecBackend, self.vm.videoCodec))
                self.vm.shutdown()
                NSApp.terminate(nil)
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        vm.shutdown()
    }
}

@main
struct MPVWindowPoCApp {
    static func main() {
        let args = CommandLine.arguments
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let delegate = PoCAppDelegate()

        var idx = 1
        while idx < args.count {
            switch args[idx] {
            case "--file":
                if idx + 1 < args.count { delegate.initialFile = args[idx + 1]; idx += 2 } else { idx += 1 }
            case "--sub":
                if idx + 1 < args.count { delegate.initialSub = args[idx + 1]; idx += 2 } else { idx += 1 }
            case "--seek":
                if idx + 1 < args.count { delegate.seekSec = Double(args[idx + 1]); idx += 2 } else { idx += 1 }
            case "--smoke-seconds":
                if idx + 1 < args.count { delegate.smokeDurationSec = Double(args[idx + 1]); idx += 2 } else { idx += 1 }
            default:
                idx += 1
            }
        }

        app.delegate = delegate
        app.run()
    }
}
