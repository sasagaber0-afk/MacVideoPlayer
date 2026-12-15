import AppKit
import Domain
import Foundation
import Persistence
import Playback
import PlayerUI
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let viewModel: PlayerViewModel
    private var launchArgsHandled = false
    private var fallbackWindow: NSWindow?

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
        guard !urls.isEmpty else { return }
        Task { @MainActor in
            await viewModel.openFiles(urls: urls, replaceQueue: true)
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

    func presentOpenFilePanel(replaceQueue: Bool = true) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        var types: [UTType] = [.movie, .video, .audiovisualContent, .mpeg4Movie, .quickTimeMovie]
        for ext in ["m3u", "m3u8", "mkv", "webm", "ts", "avi", "flv"] {
            if let ut = UTType(filenameExtension: ext) { types.append(ut) }
        }
        panel.allowedContentTypes = types
        if panel.runModal() == .OK, !panel.urls.isEmpty {
            Task { @MainActor in
                await viewModel.openFiles(urls: panel.urls, replaceQueue: replaceQueue)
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
            if let ut = UTType(filenameExtension: ext) ?? UTType(filenameExtension: ext, conformingTo: .data) {
                types.append(ut)
            }
        }
        if !types.isEmpty { panel.allowedContentTypes = types }
        if panel.runModal() == .OK, let url = panel.url {
            Task { @MainActor in
                await viewModel.loadExternalSubtitle(url: url, selectImmediately: true)
            }
        }
    }

    @MainActor
    private func ensureMainWindow(size: NSSize?) async -> NSWindow {
        let waitDeadline = Date().addingTimeInterval(0.4)
        while NSApp.windows.first(where: { $0.contentView != nil && $0.frame.width >= 300 }) == nil && Date() < waitDeadline {
            try? await Task.sleep(for: .milliseconds(25))
        }
        if let existing = NSApp.windows.first(where: { $0.contentView != nil && $0.frame.width >= 300 }) {
            if let size {
                existing.setContentSize(size)
                existing.layoutIfNeeded()
            }
            existing.makeKeyAndOrderFront(nil)
            existing.orderFrontRegardless()
            return existing
        }
        let targetSize = size ?? NSSize(width: 1280, height: 800)
        let win = NSWindow(
            contentRect: NSRect(x: 160, y: 120, width: targetSize.width, height: targetSize.height),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = "MacVideoPlayer"
        win.minSize = NSSize(width: 760, height: 480)
        win.toolbarStyle = .unified
        win.isReleasedWhenClosed = false
        win.contentViewController = NSHostingController(
            rootView: PlayerWindowView(
                viewModel: viewModel,
                onOpenFilePanel: { [weak self] in self?.presentOpenFilePanel(replaceQueue: true) },
                onAddQueuePanel: { [weak self] in self?.presentOpenFilePanel(replaceQueue: false) },
                onOpenSubtitlePanel: { [weak self] in self?.presentOpenSubtitlePanel() }
            )
        )
        self.fallbackWindow = win
        win.makeKeyAndOrderFront(nil)
        win.orderFrontRegardless()
        return win
    }

    private func handleCLIArgumentsIfNeeded() {
        guard !launchArgsHandled else { return }
        launchArgsHandled = true

        let args = CommandLine.arguments
        var openPath: String?
        var subPath: String?
        var seekSec: Double?
        var screenshotOut: String?
        var uiScreenshotOut: String?
        var appearanceArg: String?
        var sizeArg: String?
        var layoutArg: String?
        var openQueue = false
        var openDelay = false
        var openSubtitleStudio = false
        var subPresetID: String?
        var showControls = false
        var speedArg: Double?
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
            case "--smoke-ui-screenshot":
                if idx + 1 < args.count { uiScreenshotOut = args[idx + 1]; idx += 2 } else { idx += 1 }
            case "--appearance":
                if idx + 1 < args.count { appearanceArg = args[idx + 1]; idx += 2 } else { idx += 1 }
            case "--window-size":
                if idx + 1 < args.count { sizeArg = args[idx + 1]; idx += 2 } else { idx += 1 }
            case "--layout":
                if idx + 1 < args.count { layoutArg = args[idx + 1]; idx += 2 } else { idx += 1 }
            case "--speed":
                if idx + 1 < args.count { speedArg = Double(args[idx + 1]); idx += 2 } else { idx += 1 }
            case "--open-queue":
                openQueue = true; idx += 1
            case "--open-delay":
                openDelay = true; idx += 1
            case "--open-subtitle-studio":
                openSubtitleStudio = true; idx += 1
            case "--sub-preset":
                if idx + 1 < args.count { subPresetID = args[idx + 1]; idx += 2 } else { idx += 1 }
            case "--show-controls":
                showControls = true; idx += 1
            case "--smoke-exit-after":
                if idx + 1 < args.count { exitAfterSec = Double(args[idx + 1]); idx += 2 } else { idx += 1 }
            default:
                idx += 1
            }
        }

        let hasSmokeAction = openPath != nil || uiScreenshotOut != nil || exitAfterSec != nil
        guard hasSmokeAction else { return }

        var requestedSize: NSSize?
        if let sizeArg {
            let parts = sizeArg.lowercased().split(separator: "x")
            if parts.count == 2, let w = Double(parts[0]), let h = Double(parts[1]) {
                requestedSize = NSSize(width: w, height: h)
            }
        }

        Task { @MainActor in
            let mainWindow = await ensureMainWindow(size: requestedSize)
            let host = await viewModel.ensureSessionStarted()
            if let hostView = host?.hostView, openPath != nil {
                let winDeadline = Date().addingTimeInterval(2.5)
                while (hostView.window == nil || hostView.bounds.width <= 1) && Date() < winDeadline {
                    try? await Task.sleep(for: .milliseconds(25))
                }
            }

            if let appearanceArg {
                switch appearanceArg.lowercased() {
                case "dark": viewModel.updatePreferences { $0.appearance = .dark }
                case "light": viewModel.updatePreferences { $0.appearance = .light }
                default: viewModel.updatePreferences { $0.appearance = .system }
                }
            }
            if let layoutArg, let mode = WindowLayoutMode(rawValue: layoutArg.lowercased()) {
                viewModel.setLayoutMode(mode)
            }
            if let requestedSize {
                mainWindow.setContentSize(requestedSize)
                mainWindow.layoutIfNeeded()
            }
            if openQueue {
                viewModel.isQueuePresented = true
            }
            if openDelay {
                viewModel.isDelayPopoverPresented = true
            }
            if openSubtitleStudio {
                viewModel.isSubtitleStudioPresented = true
            }

            if let openPath {
                await viewModel.openFile(url: URL(fileURLWithPath: openPath))
                let loadDeadline = Date().addingTimeInterval(4.0)
                while (viewModel.state.status == .loading || viewModel.state.status == .idle) && Date() < loadDeadline {
                    try? await Task.sleep(for: .milliseconds(25))
                }
            }
            if let speedArg {
                await viewModel.setPlaybackRate(speedArg, persistAsDefault: false)
            }
            if let subPath {
                await viewModel.loadExternalSubtitle(url: URL(fileURLWithPath: subPath), selectImmediately: true)
            }
            if let subPresetID,
               let preset = viewModel.subtitlePresets.first(where: { $0.id == subPresetID }) {
                viewModel.applySubtitlePreset(preset)
                try? await Task.sleep(for: .milliseconds(250))
            }
            if let seekSec {
                await viewModel.seek(to: seekSec, mode: .exact)
                try? await Task.sleep(for: .milliseconds(450))
            }
            if showControls {
                viewModel.notifyUserActivity(showControls: true)
                viewModel.setPointerHoveringControls(true)
            }
            if let screenshotOut {
                await viewModel.captureRawScreenshot(to: URL(fileURLWithPath: screenshotOut))
            }
            if let uiScreenshotOut {
                mainWindow.makeKeyAndOrderFront(nil)
                mainWindow.orderFrontRegardless()
                try? await Task.sleep(for: .milliseconds(250))
                do {
                    try WindowSnapshotCapture.capture(window: mainWindow, to: URL(fileURLWithPath: uiScreenshotOut))
                } catch {
                    fputs("UI snapshot error: \(error)\n", stderr)
                }
            }
            if let exitAfterSec {
                try? await Task.sleep(for: .seconds(exitAfterSec))
                await viewModel.refreshDiagnostics()
                let diag = viewModel.diagnostics
                let errNote = viewModel.lastErrorBanner ?? "none"
                print("AppSmokeResult: time=\(String(format: "%.2f", viewModel.state.currentTime)) rate=\(String(format: "%.2f", viewModel.state.playbackRate)) hwdec=\(diag.hwdecCurrent) tls=\(diag.tlsVerifyEnabled) codec=\(diag.videoCodec) err=\(errNote)")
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
        WindowGroup("MacVideoPlayer") {
            PlayerWindowView(
                viewModel: appDelegate.viewModel,
                onOpenFilePanel: { appDelegate.presentOpenFilePanel(replaceQueue: true) },
                onAddQueuePanel: { appDelegate.presentOpenFilePanel(replaceQueue: false) },
                onOpenSubtitlePanel: { appDelegate.presentOpenSubtitlePanel() }
            )
            .navigationTitle(appDelegate.viewModel.state.media?.title ?? "MacVideoPlayer")
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open Media or Playlist…") {
                    appDelegate.presentOpenFilePanel(replaceQueue: true)
                }
                .keyboardShortcut("o", modifiers: .command)

                Button("Add to Queue…") {
                    appDelegate.presentOpenFilePanel(replaceQueue: false)
                }

                Button("Load External Subtitle…") {
                    appDelegate.presentOpenSubtitlePanel()
                }
                .keyboardShortcut("o", modifiers: [.command, .option])
                .disabled(appDelegate.viewModel.state.media == nil)

                Divider()

                Button("Capture Video Screenshot") {
                    Task { _ = await appDelegate.viewModel.captureUserScreenshot() }
                }
                .keyboardShortcut("s", modifiers: [.command, .shift])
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

                Button("Seek Forward \(Int(appDelegate.viewModel.preferences.shortSeekInterval))s") {
                    Task { await appDelegate.viewModel.seekShort(forward: true) }
                }
                .keyboardShortcut(.rightArrow, modifiers: [])

                Button("Seek Backward \(Int(appDelegate.viewModel.preferences.shortSeekInterval))s") {
                    Task { await appDelegate.viewModel.seekShort(forward: false) }
                }
                .keyboardShortcut(.leftArrow, modifiers: [])

                Button("Seek Forward \(Int(appDelegate.viewModel.preferences.longSeekInterval))s") {
                    Task { await appDelegate.viewModel.seekLong(forward: true) }
                }
                .keyboardShortcut(.rightArrow, modifiers: .shift)

                Button("Seek Backward \(Int(appDelegate.viewModel.preferences.longSeekInterval))s") {
                    Task { await appDelegate.viewModel.seekLong(forward: false) }
                }
                .keyboardShortcut(.leftArrow, modifiers: .shift)

                Divider()

                Button("Step Forward One Frame") {
                    Task { await appDelegate.viewModel.stepFrameForward() }
                }
                .keyboardShortcut(".", modifiers: [])

                Button("Step Backward One Frame") {
                    Task { await appDelegate.viewModel.stepFrameBackward() }
                }
                .keyboardShortcut(",", modifiers: [])

                Divider()

                Menu("Speed") {
                    ForEach(PlaybackSpeedPreset.presets, id: \.self) { rate in
                        Button(PlaybackSpeedPreset.format(rate)) {
                            Task { await appDelegate.viewModel.setPlaybackRate(rate) }
                        }
                    }
                }

                Button("Increase Speed +0.05×") {
                    Task { await appDelegate.viewModel.stepPlaybackRate(delta: PlaybackSpeedPreset.fineStep) }
                }
                .keyboardShortcut("]", modifiers: [])

                Button("Decrease Speed -0.05×") {
                    Task { await appDelegate.viewModel.stepPlaybackRate(delta: -PlaybackSpeedPreset.fineStep) }
                }
                .keyboardShortcut("[", modifiers: [])

                Button("Reset Speed 1.0×") {
                    Task { await appDelegate.viewModel.setPlaybackRate(1.0) }
                }
                .keyboardShortcut("\\", modifiers: [])

                Divider()

                Button("Cycle A–B Loop") {
                    Task { await appDelegate.viewModel.cycleABLoop() }
                }
                .keyboardShortcut("l", modifiers: [])

                Button("Clear A–B Loop") {
                    Task { await appDelegate.viewModel.clearABLoop() }
                }
                .disabled(appDelegate.viewModel.state.abLoopA == nil && appDelegate.viewModel.state.abLoopB == nil)

                Divider()

                Button("Previous Queue Item") {
                    Task { await appDelegate.viewModel.previousItem() }
                }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                .disabled(!appDelegate.viewModel.queue.hasPrevious)

                Button("Next Queue Item") {
                    Task { await appDelegate.viewModel.nextItem(manual: true) }
                }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                .disabled(!appDelegate.viewModel.queue.hasNext)
            }

            CommandMenu("Audio & Subtitles") {
                Button("Volume Up") {
                    Task { await appDelegate.viewModel.adjustVolume(delta: 0.05) }
                }
                .keyboardShortcut(.upArrow, modifiers: [])

                Button("Volume Down") {
                    Task { await appDelegate.viewModel.adjustVolume(delta: -0.05) }
                }
                .keyboardShortcut(.downArrow, modifiers: [])

                Button("Mute / Unmute") {
                    Task { await appDelegate.viewModel.toggleMute() }
                }
                .keyboardShortcut("m", modifiers: [])

                Divider()

                Menu("Audio Track") {
                    Button {
                        Task { await appDelegate.viewModel.selectAudioTrack(nil) }
                    } label: {
                        if appDelegate.viewModel.state.activeAudioTrackID == nil {
                            Label("Audio Off", systemImage: "checkmark")
                        } else {
                            Text("Audio Off")
                        }
                    }
                    ForEach(appDelegate.viewModel.state.audioTracks) { track in
                        Button {
                            Task { await appDelegate.viewModel.selectAudioTrack(track.id) }
                        } label: {
                            if track.id == appDelegate.viewModel.state.activeAudioTrackID {
                                Label(track.menuLine, systemImage: "checkmark")
                            } else {
                                Text(track.menuLine)
                            }
                        }
                    }
                }
                .disabled(appDelegate.viewModel.state.audioTracks.isEmpty)

                Menu("Audio Delay: \(SyncDelay.format(appDelegate.viewModel.state.audioDelay))") {
                    Button("Play Audio Earlier −100 ms") { Task { await appDelegate.viewModel.adjustAudioDelay(by: -SyncDelay.coarseStep) } }
                    Button("Play Audio Earlier −10 ms") { Task { await appDelegate.viewModel.adjustAudioDelay(by: -SyncDelay.fineStep) } }
                    Divider()
                    Button("Play Audio Later +10 ms") { Task { await appDelegate.viewModel.adjustAudioDelay(by: SyncDelay.fineStep) } }
                    Button("Play Audio Later +100 ms") { Task { await appDelegate.viewModel.adjustAudioDelay(by: SyncDelay.coarseStep) } }
                    Divider()
                    Button("Reset Audio Delay to 0 ms") { Task { await appDelegate.viewModel.resetAudioDelay() } }
                        .disabled(appDelegate.viewModel.state.audioDelay == 0)
                }
                .disabled(appDelegate.viewModel.state.media == nil)

                Divider()

                Button(appDelegate.viewModel.state.isSubtitlesVisible ? "Hide Subtitles" : "Show Subtitles") {
                    Task { await appDelegate.viewModel.toggleSubtitlesVisible() }
                }
                .keyboardShortcut("s", modifiers: [])

                Menu("Subtitle Track") {
                    Button {
                        Task { await appDelegate.viewModel.selectSubtitleTrack(nil, slot: .primary) }
                    } label: {
                        if appDelegate.viewModel.state.activePrimarySubtitleID == nil {
                            Label("Off", systemImage: "checkmark")
                        } else {
                            Text("Off")
                        }
                    }
                    ForEach(appDelegate.viewModel.state.subtitleTracks) { track in
                        Button {
                            Task { await appDelegate.viewModel.selectSubtitleTrack(track.id, slot: .primary) }
                        } label: {
                            if track.id == appDelegate.viewModel.state.activePrimarySubtitleID {
                                Label(track.menuLine, systemImage: "checkmark")
                            } else {
                                Text(track.menuLine)
                            }
                        }
                    }
                    if !appDelegate.viewModel.sidecarCandidates.isEmpty {
                        Divider()
                        Section("Files Next to This Video") {
                            ForEach(appDelegate.viewModel.sidecarCandidates) { candidate in
                                Button("Load \(candidate.displayName)") {
                                    Task { await appDelegate.viewModel.loadSidecarCandidate(candidate) }
                                }
                            }
                        }
                    }
                }
                .disabled(appDelegate.viewModel.state.media == nil)

                if !appDelegate.viewModel.sidecarCandidates.isEmpty {
                    Menu("Sidecar Subtitles (\(appDelegate.viewModel.sidecarCandidates.count))") {
                        ForEach(appDelegate.viewModel.sidecarCandidates) { candidate in
                            Button("Load \(candidate.displayName)") {
                                Task { await appDelegate.viewModel.loadSidecarCandidate(candidate) }
                            }
                        }
                    }
                }

                Button("Unload External Subtitle") {
                    Task { await appDelegate.viewModel.unloadExternalSubtitle() }
                }
                .disabled(!appDelegate.viewModel.hasLoadedExternalSubtitle)

                Menu("Subtitle Delay: \(SyncDelay.format(appDelegate.viewModel.state.subtitleDelay))") {
                    Button("Show Subtitles Earlier −100 ms") { Task { await appDelegate.viewModel.adjustSubtitleDelay(by: -SyncDelay.coarseStep) } }
                    Button("Show Subtitles Earlier −10 ms") { Task { await appDelegate.viewModel.adjustSubtitleDelay(by: -SyncDelay.fineStep) } }
                    Divider()
                    Button("Show Subtitles Later +10 ms") { Task { await appDelegate.viewModel.adjustSubtitleDelay(by: SyncDelay.fineStep) } }
                    Button("Show Subtitles Later +100 ms") { Task { await appDelegate.viewModel.adjustSubtitleDelay(by: SyncDelay.coarseStep) } }
                    Divider()
                    Button("Reset Subtitle Delay to 0 ms") { Task { await appDelegate.viewModel.resetSubtitleDelay() } }
                        .disabled(appDelegate.viewModel.state.subtitleDelay == 0)
                }
                .disabled(appDelegate.viewModel.state.media == nil)

                Divider()

                Button("Reset Audio & Subtitle Settings for This Video") {
                    Task { await appDelegate.viewModel.resetTrackSettingsToDefault() }
                }
                .disabled(appDelegate.viewModel.state.media == nil)
            }

            CommandMenu("View") {
                Button("Toggle Fullscreen") {
                    NSApp.keyWindow?.toggleFullScreen(nil)
                }
                .keyboardShortcut("f", modifiers: [])

                Button("Toggle Theater Mode") {
                    appDelegate.viewModel.toggleTheaterMode()
                }
                .keyboardShortcut("t", modifiers: [.command, .option])

                Button("Toggle Minimal Mode") {
                    appDelegate.viewModel.toggleMinimalMode()
                }
                .keyboardShortcut("m", modifiers: [.command, .option])

                Button("Show / Hide Controls") {
                    appDelegate.viewModel.toggleControlsVisibility()
                }
                .keyboardShortcut("h", modifiers: [])

                Button("Toggle Up Next Queue") {
                    appDelegate.viewModel.isQueuePresented.toggle()
                }
                .keyboardShortcut("q", modifiers: [.command, .option])

                Button("Toggle Subtitle Studio") {
                    appDelegate.viewModel.isSubtitleStudioPresented.toggle()
                }
                .keyboardShortcut("s", modifiers: [.command, .option])

                Divider()

                Button("Playback Diagnostics…") {
                    Task {
                        await appDelegate.viewModel.refreshDiagnostics()
                        appDelegate.viewModel.isDiagnosticsPresented = true
                    }
                }
            }

            CommandGroup(after: .help) {
                Button("Keyboard Shortcuts Reference…") {
                    appDelegate.viewModel.isShortcutsPresented = true
                }
                .keyboardShortcut("/", modifiers: .command)
            }
        }

        Settings {
            SettingsView(viewModel: appDelegate.viewModel)
        }
    }
}
