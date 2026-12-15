import AppKit
import Domain
import Foundation
import Persistence
import Playback
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let viewModel: PlayerViewModel
    private var launchArgsHandled = false

    override init() {
        let db = try? AppDatabase.openOnDisk(at: AppDatabase.defaultDatabaseURL)
        self.viewModel = PlayerViewModel(engine: LibmpvPlaybackEngine(), database: db)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        handleCLIArgumentsIfNeeded()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let first = urls.first else { return }
        Task { @MainActor in
            await viewModel.openFile(url: first)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationWillTerminate(_ notification: Notification) {
        let sem = DispatchSemaphore(value: 0)
        Task { @MainActor in
            await viewModel.shutdown()
            sem.signal()
        }
        _ = sem.wait(timeout: .now() + 2.0)
    }

    func presentOpenFilePanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.movie, .video, .audiovisualContent, .mpeg4Movie, .quickTimeMovie]
        if panel.runModal() == .OK, let url = panel.url {
            Task { @MainActor in
                await viewModel.openFile(url: url)
            }
        }
    }

    func presentOpenSubtitlePanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        var types: [UTType] = []
        for ext in ["srt", "vtt", "ass", "ssa"] {
            if let ut = UTType(filenameExtension: ext) { types.append(ut) }
        }
        if !types.isEmpty { panel.allowedContentTypes = types }
        if panel.runModal() == .OK, let url = panel.url {
            Task { @MainActor in
                await viewModel.loadExternalSubtitle(url: url, selectImmediately: true)
            }
        }
    }

    private func handleCLIArgumentsIfNeeded() {
        guard !launchArgsHandled else { return }
        launchArgsHandled = true

        let args = CommandLine.arguments
        var openPath: String?
        var subPath: String?
        var seekSec: Double?
        var screenshotOut: String?
        var exitAfterSec: Double?

        var idx = 1
        while idx < args.count {
            switch args[idx] {
            case "--open":
                if idx + 1 < args.count { openPath = args[idx + 1]; idx += 2 } else { idx += 1 }
            case "--sub":
                if idx + 1 < args.count { subPath = args[idx + 1]; idx += 2 } else { idx += 1 }
            case "--seek":
                if idx + 1 < args.count { seekSec = Double(args[idx + 1]); idx += 2 } else { idx += 1 }
            case "--smoke-screenshot":
                if idx + 1 < args.count { screenshotOut = args[idx + 1]; idx += 2 } else { idx += 1 }
            case "--smoke-exit-after":
                if idx + 1 < args.count { exitAfterSec = Double(args[idx + 1]); idx += 2 } else { idx += 1 }
            default:
                idx += 1
            }
        }

        guard let openPath else { return }
        Task { @MainActor in
            let host = await viewModel.ensureSessionStarted()
            // Wait briefly for SwiftUI WindowGroup to mount the host NSView in a window before loading.
            if let hostView = host?.hostView {
                let winDeadline = Date().addingTimeInterval(2.5)
                while (hostView.window == nil || hostView.bounds.width <= 1) && Date() < winDeadline {
                    try? await Task.sleep(for: .milliseconds(25))
                }
            }
            await viewModel.openFile(url: URL(fileURLWithPath: openPath))
            let loadDeadline = Date().addingTimeInterval(4.0)
            while (viewModel.state.status == .loading || viewModel.state.status == .idle) && Date() < loadDeadline {
                try? await Task.sleep(for: .milliseconds(25))
            }
            if let subPath {
                await viewModel.loadExternalSubtitle(url: URL(fileURLWithPath: subPath), selectImmediately: true)
            }
            if let seekSec {
                await viewModel.seek(to: seekSec, mode: .exact)
                try? await Task.sleep(for: .milliseconds(350))
            }
            if let screenshotOut {
                await viewModel.captureRawScreenshot(to: URL(fileURLWithPath: screenshotOut))
            }
            if let exitAfterSec {
                try? await Task.sleep(for: .seconds(exitAfterSec))
                await viewModel.refreshDiagnostics()
                let diag = viewModel.diagnostics
                let errNote = viewModel.lastErrorBanner ?? "none"
                print("AppSmokeResult: time=\(String(format: "%.2f", viewModel.state.currentTime)) hwdec=\(diag.hwdecCurrent) tls=\(diag.tlsVerifyEnabled) codec=\(diag.videoCodec) err=\(errNote)")
                await viewModel.shutdown()
                NSApp.terminate(nil)
            }
        }
    }
}

@main
struct MacVideoPlayerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup(appDelegate.viewModel.state.media?.title ?? "MacVideoPlayer") {
            PlayerWindowView(
                viewModel: appDelegate.viewModel,
                onOpenFilePanel: { appDelegate.presentOpenFilePanel() },
                onOpenSubtitlePanel: { appDelegate.presentOpenSubtitlePanel() }
            )
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open Media…") {
                    appDelegate.presentOpenFilePanel()
                }
                .keyboardShortcut("o", modifiers: .command)

                Button("Load External Subtitle…") {
                    appDelegate.presentOpenSubtitlePanel()
                }
                .keyboardShortcut("o", modifiers: [.command, .shift])
                .disabled(appDelegate.viewModel.state.media == nil)
            }

            CommandMenu("Playback") {
                Button(appDelegate.viewModel.state.status == .playing ? "Pause" : "Play") {
                    Task { await appDelegate.viewModel.togglePlayPause() }
                }
                .keyboardShortcut(.space, modifiers: [])

                Button("Stop") {
                    Task { await appDelegate.viewModel.stopPlayback() }
                }
                .keyboardShortcut(".", modifiers: .command)

                Divider()

                Button("Seek Forward 10s") {
                    Task { await appDelegate.viewModel.seekBy(delta: 10) }
                }
                .keyboardShortcut(.rightArrow, modifiers: [])

                Button("Seek Backward 10s") {
                    Task { await appDelegate.viewModel.seekBy(delta: -10) }
                }
                .keyboardShortcut(.leftArrow, modifiers: [])
            }
        }
    }
}
