import AppKit
import Combine
import Darwin
import Domain
import Foundation
import MediaPlayer
import Persistence
import Playback
import PlayerUI
import SwiftUI
import UniformTypeIdentifiers
import WebKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let viewModel: PlayerViewModel
    private var launchArgsHandled = false
    private var fallbackWindow: NSWindow?
    private var attachedWindowID: ObjectIdentifier?
    private var windowObserverTokens: [NSObjectProtocol] = []
    private var windowModeCancellables: [AnyCancellable] = []
    private var preMiniPlayerFrame: NSRect?
    private var eventMonitors: [Any] = []
    private var isCursorHiddenByApp = false
    private var cursorFocusObservers: [NSObjectProtocol] = []
    private var mediaKeyHandlersConfigured = false
    private var nowPlayingCancellables: [AnyCancellable] = []
    private var lastNowPlayingSync: (mediaID: UUID?, status: PlaybackStatus, rate: Double, duration: Double, elapsedBucket: Int)?

    override init() {
        let envDBPath = ProcessInfo.processInfo.environment["MACVIDEOPLAYER_DB_PATH"]
        let args = CommandLine.arguments
        let cliDBPath: String? = {
            guard let idx = args.firstIndex(of: "--db-path"), idx + 1 < args.count else { return nil }
            return args[idx + 1]
        }()
        let dbURL = (cliDBPath ?? envDBPath).map { URL(fileURLWithPath: $0) } ?? AppDatabase.defaultDatabaseURL
        var db: AppDatabase?
        var dbStartupError: String?
        do {
            db = try AppDatabase.openOnDisk(at: dbURL)
        } catch {
            dbStartupError = "Database startup failed: \(error.localizedDescription)"
        }
        self.viewModel = PlayerViewModel(
            engine: LibmpvPlaybackEngine(),
            database: db,
            databaseURL: dbURL,
            databaseStartupError: dbStartupError
        )
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        configureMediaKeyHandlers()
        installWindowAttachmentObservers()
        clearConflictingSystemToolbarShortcut()
        for win in NSApp.windows {
            attachToMainWindowIfNeeded(win)
        }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            for win in NSApp.windows {
                self.attachToMainWindowIfNeeded(win)
            }
        }
        Task { @MainActor [weak self] in
            _ = await self?.viewModel.ensureSessionStarted()
            self?.clearConflictingSystemToolbarShortcut()
        }
        handleCLIArgumentsIfNeeded()
    }

    private func installWindowAttachmentObservers() {
        for token in windowObserverTokens {
            NotificationCenter.default.removeObserver(token)
        }
        windowObserverTokens.removeAll()
        let center = NotificationCenter.default
        let t1 = center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { [weak self] note in
            guard let win = note.object as? NSWindow else { return }
            Task { @MainActor [weak self] in
                self?.attachToMainWindowIfNeeded(win)
            }
        }
        let t2 = center.addObserver(forName: NSWindow.didBecomeMainNotification, object: nil, queue: .main) { [weak self] note in
            guard let win = note.object as? NSWindow else { return }
            Task { @MainActor [weak self] in
                self?.attachToMainWindowIfNeeded(win)
            }
        }
        windowObserverTokens = [t1, t2]
    }

    private func clearConflictingSystemToolbarShortcut() {
        guard let mainMenu = NSApp.mainMenu else { return }
        func stripToolbarKey(in menu: NSMenu) {
            for item in menu.items {
                if item.action == #selector(NSWindow.toggleToolbarShown(_:)) {
                    item.keyEquivalent = ""
                    item.keyEquivalentModifierMask = []
                }
                if let sub = item.submenu {
                    stripToolbarKey(in: sub)
                }
            }
        }
        stripToolbarKey(in: mainMenu)
    }

    @MainActor
    private func attachToMainWindowIfNeeded(_ win: NSWindow) {
        guard !(win is NSPanel),
              win.contentView != nil,
              win.frame.width >= 300,
              !win.title.localizedCaseInsensitiveContains("Settings"),
              attachedWindowID != ObjectIdentifier(win) else {
            return
        }
        attachedWindowID = ObjectIdentifier(win)
        win.minSize = NSSize(width: 760, height: 480)
        bindWindowModes(to: win)
        installLocalInputMonitors(on: win)
        clearConflictingSystemToolbarShortcut()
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
        for token in windowObserverTokens {
            NotificationCenter.default.removeObserver(token)
        }
        windowObserverTokens.removeAll()
        for token in cursorFocusObservers {
            NotificationCenter.default.removeObserver(token)
        }
        cursorFocusObservers.removeAll()
        if isCursorHiddenByApp {
            NSCursor.unhide()
            isCursorHiddenByApp = false
        }
        for mon in eventMonitors { NSEvent.removeMonitor(mon) }
        eventMonitors.removeAll()
        nowPlayingCancellables.removeAll()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped

        var shutdownComplete = false
        Task { @MainActor in
            await viewModel.shutdown()
            shutdownComplete = true
        }
        let deadline = Date().addingTimeInterval(2.0)
        while !shutdownComplete && Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.002))
        }
    }

    func presentOpenFilePanel(replaceQueue: Bool = true) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        var types: [UTType] = [.movie, .video, .audiovisualContent, .mpeg4Movie, .quickTimeMovie, .audio, .mpeg4Audio, .mp3, .wav]
        for ext in ["m3u", "m3u8", "mkv", "webm", "ts", "avi", "flv", "m4a", "mp3", "aac", "wav", "flac", "ogg", "opus", "caf", "aiff"] {
            if let ut = UTType(filenameExtension: ext) ?? UTType(filenameExtension: ext, conformingTo: .data) {
                types.append(ut)
            }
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

    func presentOpenNotebookPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.html]
        if panel.runModal() == .OK, let url = panel.url {
            viewModel.openNotebook(url: url)
        }
    }

    func presentImportTranscriptPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        var types: [UTType] = [.plainText]
        for ext in ["txt", "srt", "vtt", "ass", "ssa"] {
            if let ut = UTType(filenameExtension: ext) ?? UTType(filenameExtension: ext, conformingTo: .data) {
                types.append(ut)
            }
        }
        panel.allowedContentTypes = types
        panel.message = "Select a local TXT, SRT, WebVTT, ASS, or SSA transcript file"
        if panel.runModal() == .OK, let url = panel.url {
            Task { @MainActor in
                await viewModel.importTranscriptFile(url: url)
            }
        }
    }

    @MainActor
    private func ensureMainWindow(size: NSSize?) async -> NSWindow {
        let waitDeadline = Date().addingTimeInterval(0.4)
        while NSApp.windows.first(where: { $0.contentView != nil && $0.frame.width >= 300 }) == nil && Date() < waitDeadline {
            try? await Task.sleep(for: .milliseconds(25))
        }
        if let existing = NSApp.windows.first(where: { $0.contentView != nil && $0.frame.width >= 300 && !($0 is NSPanel) }) {
            attachToMainWindowIfNeeded(existing)
            if let size {
                existing.setContentSize(size)
                existing.layoutIfNeeded()
            }
            existing.makeKeyAndOrderFront(nil)
            existing.orderFrontRegardless()
            NSRunningApplication.current.activate(options: [.activateAllWindows])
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
                onOpenSubtitlePanel: { [weak self] in self?.presentOpenSubtitlePanel() },
                onImportTranscriptPanel: { [weak self] in self?.presentImportTranscriptPanel() },
                onOpenNotebookPanel: { [weak self] in self?.presentOpenNotebookPanel() }
            )
        )
        self.fallbackWindow = win
        attachToMainWindowIfNeeded(win)
        win.makeKeyAndOrderFront(nil)
        win.orderFrontRegardless()
        NSRunningApplication.current.activate(options: [.activateAllWindows])
        return win
    }

    private func bindWindowModes(to win: NSWindow) {
        windowModeCancellables.removeAll()
        Publishers.CombineLatest4(
            viewModel.$isAlwaysOnTop,
            viewModel.$isBorderlessWindow,
            viewModel.$layoutMode,
            viewModel.$controlsVisibilityState
        )
        .receive(on: RunLoop.main)
        .sink { [weak self, weak win] onTop, borderless, layoutMode, controlsState in
            guard let self, let win else { return }
            let isMini = (layoutMode == .miniPlayer)
            win.level = (onTop || isMini) ? .floating : .normal
            let wantBorderless = borderless || isMini
            let targetMask: NSWindow.StyleMask = wantBorderless
                ? [.borderless, .resizable]
                : [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            if win.styleMask != targetMask && !win.styleMask.contains(.fullScreen) {
                win.styleMask = targetMask
                if !wantBorderless {
                    win.title = "MacVideoPlayer"
                }
            }
            win.isMovableByWindowBackground = wantBorderless

            let hideToolbarChrome = (layoutMode == .theater || layoutMode == .minimal || controlsState == .explicitlyHidden) && !isMini
            win.title = hideToolbarChrome ? "" : "MacVideoPlayer"
            win.titleVisibility = hideToolbarChrome ? .hidden : .visible
            win.titlebarAppearsTransparent = hideToolbarChrome
            win.toolbar?.isVisible = !hideToolbarChrome

            let hideTrafficLights = (controlsState == .explicitlyHidden || layoutMode == .minimal) && !isMini && !wantBorderless
            win.standardWindowButton(.closeButton)?.isHidden = hideTrafficLights
            win.standardWindowButton(.miniaturizeButton)?.isHidden = hideTrafficLights
            win.standardWindowButton(.zoomButton)?.isHidden = hideTrafficLights

            if isMini {
                if self.preMiniPlayerFrame == nil {
                    self.preMiniPlayerFrame = win.frame
                    win.minSize = NSSize(width: 360, height: 202)
                    win.setContentSize(NSSize(width: 420, height: 236))
                }
            } else if let saved = self.preMiniPlayerFrame {
                self.preMiniPlayerFrame = nil
                win.minSize = NSSize(width: 760, height: 480)
                win.setFrame(saved, display: true, animate: false)
            }

            self.syncCursorVisibility(for: win)
        }
        .store(in: &windowModeCancellables)

        Publishers.CombineLatest(
            viewModel.$layoutMode.removeDuplicates(),
            viewModel.$preferences.map(\.appearance).removeDuplicates()
        )
        .receive(on: RunLoop.main)
        .sink { [weak win] _, appearance in
            guard let win else { return }
            if appearance == .dark || appearance == .oled {
                win.appearance = NSAppearance(named: .darkAqua)
            } else if appearance == .light {
                win.appearance = NSAppearance(named: .aqua)
            } else {
                win.appearance = nil
            }
        }
        .store(in: &windowModeCancellables)

        for token in cursorFocusObservers {
            NotificationCenter.default.removeObserver(token)
        }
        cursorFocusObservers.removeAll()

        let nc = NotificationCenter.default
        let appNotifications: [Notification.Name] = [
            NSApplication.didResignActiveNotification,
            NSApplication.didBecomeActiveNotification
        ]
        for name in appNotifications {
            let token = nc.addObserver(forName: name, object: NSApp, queue: .main) { [weak self, weak win] _ in
                Task { @MainActor [weak self, weak win] in
                    self?.syncCursorVisibility(for: win)
                }
            }
            cursorFocusObservers.append(token)
        }

        let winNotifications: [Notification.Name] = [
            NSWindow.didResignKeyNotification,
            NSWindow.didBecomeKeyNotification,
            NSWindow.willBeginSheetNotification,
            NSWindow.didEndSheetNotification,
            NSWindow.willCloseNotification
        ]
        for name in winNotifications {
            let token = nc.addObserver(forName: name, object: win, queue: .main) { [weak self, weak win] note in
                let isClosing = (note.name == NSWindow.willCloseNotification)
                Task { @MainActor [weak self, weak win] in
                    if isClosing {
                        self?.syncCursorVisibility(for: nil)
                    } else {
                        self?.syncCursorVisibility(for: win)
                    }
                }
            }
            cursorFocusObservers.append(token)
        }
    }

    private func syncCursorVisibility(for win: NSWindow?) {
        let shouldHide = viewModel.controlsVisibilityState == .explicitlyHidden
            && NSApp.isActive
            && (win?.isVisible == true)
            && (win?.isKeyWindow == true)
            && (win?.attachedSheet == nil)
        if shouldHide && !isCursorHiddenByApp {
            NSCursor.hide()
            isCursorHiddenByApp = true
        } else if !shouldHide && isCursorHiddenByApp {
            NSCursor.unhide()
            isCursorHiddenByApp = false
        }
    }

    private func configureMediaKeyHandlers() {
        guard !mediaKeyHandlersConfigured else { return }
        mediaKeyHandlersConfigured = true
        nowPlayingCancellables.removeAll()
        let center = MPRemoteCommandCenter.shared()

        center.togglePlayPauseCommand.isEnabled = true
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            guard let self, self.viewModel.preferences.mediaKeysEnabled else { return .commandFailed }
            Task { @MainActor in await self.viewModel.togglePlayPause() }
            return .success
        }
        center.playCommand.isEnabled = true
        center.playCommand.addTarget { [weak self] _ in
            guard let self, self.viewModel.preferences.mediaKeysEnabled else { return .commandFailed }
            Task { @MainActor in await self.viewModel.play() }
            return .success
        }
        center.pauseCommand.isEnabled = true
        center.pauseCommand.addTarget { [weak self] _ in
            guard let self, self.viewModel.preferences.mediaKeysEnabled else { return .commandFailed }
            Task { @MainActor in await self.viewModel.pause() }
            return .success
        }
        center.nextTrackCommand.isEnabled = true
        center.nextTrackCommand.addTarget { [weak self] _ in
            guard let self, self.viewModel.preferences.mediaKeysEnabled else { return .commandFailed }
            Task { @MainActor in await self.viewModel.nextItem() }
            return .success
        }
        center.previousTrackCommand.isEnabled = true
        center.previousTrackCommand.addTarget { [weak self] _ in
            guard let self, self.viewModel.preferences.mediaKeysEnabled else { return .commandFailed }
            Task { @MainActor in await self.viewModel.previousItem() }
            return .success
        }
        center.changePlaybackPositionCommand.isEnabled = true
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let self,
                  self.viewModel.preferences.mediaKeysEnabled,
                  let posEvent = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            Task { @MainActor in await self.viewModel.seek(to: posEvent.positionTime, mode: .exact) }
            return .success
        }

        Publishers.Merge3(
            viewModel.objectWillChange.map { () },
            viewModel.playbackClock.$currentTime.map { _ in () },
            viewModel.$preferences.map(\.mediaKeysEnabled).removeDuplicates().map { _ in () }
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] in
            guard let self else { return }
            self.syncNowPlayingInfo(
                state: self.viewModel.state,
                mediaKeysEnabled: self.viewModel.preferences.mediaKeysEnabled
            )
        }
        .store(in: &nowPlayingCancellables)

        syncNowPlayingInfo(
            state: viewModel.state,
            mediaKeysEnabled: viewModel.preferences.mediaKeysEnabled
        )
    }

    private func syncNowPlayingInfo(state: PlaybackState, mediaKeysEnabled: Bool) {
        let npCenter = MPNowPlayingInfoCenter.default()
        guard mediaKeysEnabled, let media = state.media else {
            if lastNowPlayingSync != nil {
                lastNowPlayingSync = nil
                npCenter.nowPlayingInfo = nil
                npCenter.playbackState = .stopped
            }
            return
        }

        let elapsed = max(0, viewModel.playbackClock.currentTime)
        let duration = max(0, state.duration)
        let elapsedBucket = Int(elapsed / 2.0)
        if let prev = lastNowPlayingSync,
           prev.mediaID == media.id,
           prev.status == state.status,
           abs(prev.rate - state.playbackRate) < 0.001,
           abs(prev.duration - duration) < 0.5,
           prev.elapsedBucket == elapsedBucket {
            return
        }
        lastNowPlayingSync = (media.id, state.status, state.playbackRate, duration, elapsedBucket)

        var info: [String: Any] = [
            MPMediaItemPropertyTitle: media.title,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: state.status == .playing ? state.playbackRate : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0
        ]
        if viewModel.isAudioOnlyMedia {
            info[MPNowPlayingInfoPropertyMediaType] = MPNowPlayingInfoMediaType.audio.rawValue
        } else {
            info[MPNowPlayingInfoPropertyMediaType] = MPNowPlayingInfoMediaType.video.rawValue
        }
        npCenter.nowPlayingInfo = info

        switch state.status {
        case .playing:
            npCenter.playbackState = .playing
        case .paused, .buffering, .loading:
            npCenter.playbackState = .paused
        default:
            npCenter.playbackState = .stopped
        }
    }

    private func installLocalInputMonitors(on win: NSWindow) {
        for mon in eventMonitors { NSEvent.removeMonitor(mon) }
        eventMonitors.removeAll()
        nowPlayingCancellables.removeAll()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped

        if let keyMon = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self, weak win] event in
            guard let self, let win,
                  event.window === win,
                  !self.viewModel.isRecordingShortcut,
                  !self.viewModel.isTextEditingFocused,
                  !self.viewModel.isNotebookTextInputFocused,
                  !(win.firstResponder is NSTextView) else {
                return event
            }
            // Let SwiftUI / AppKit handle Escape directly for popover/sheet/fullscreen dismissal
            if event.keyCode == 53 {
                return event
            }
            var mods: [String] = []
            if event.modifierFlags.contains(.command) { mods.append("command") }
            if event.modifierFlags.contains(.option) { mods.append("option") }
            if event.modifierFlags.contains(.control) { mods.append("control") }
            if event.modifierFlags.contains(.shift) { mods.append("shift") }
            let key: String
            switch event.keyCode {
            case 49: key = "Space"
            case 123: key = "Left"
            case 124: key = "Right"
            case 125: key = "Down"
            case 126: key = "Up"
            default: key = event.charactersIgnoringModifiers ?? ""
            }
            guard !key.isEmpty else { return event }
            if let matchedAction = self.viewModel.resolveShortcutAction(key: key, modifiers: mods) {
                if event.isARepeat && Self.isToggleShortcutAction(matchedAction) {
                    return nil
                }
                Task { @MainActor [weak self, weak win] in
                    guard let self else { return }
                    _ = await self.viewModel.executeShortcutAction(
                        matchedAction,
                        toggleFullscreen: { win?.toggleFullScreen(nil) },
                        onImportTranscript: { self.presentImportTranscriptPanel() },
                        onLoadExternalSubtitle: { self.presentOpenSubtitlePanel() }
                    )
                }
                return nil
            }
            return event
        }) {
            eventMonitors.append(keyMon)
        }

        if let scrollMon = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel, handler: { [weak self, weak win] event in
            guard let self, let win,
                  event.window === win,
                  win.attachedSheet == nil,
                  !self.viewModel.isNotebookFullWindow,
                  !self.viewModel.isRecordingShortcut,
                  !self.viewModel.isTextEditingFocused,
                  !(win.firstResponder is NSTextView) else {
                return event
            }
            let loc = event.locationInWindow
            let canvasWidth = self.viewModel.canvasSize.width > 1 ? self.viewModel.canvasSize.width : win.contentLayoutRect.width
            let canvasHeight = self.viewModel.canvasSize.height > 1 ? self.viewModel.canvasSize.height : win.contentLayoutRect.height
            let canvasRect = self.viewModel.videoCanvasWindowRect
            if !canvasRect.isEmpty {
                guard canvasRect.contains(loc) else { return event }
            } else {
                let fallbackRect = CGRect(
                    x: 0,
                    y: win.contentLayoutRect.minY,
                    width: canvasWidth,
                    height: win.contentLayoutRect.height
                )
                guard fallbackRect.contains(loc) else { return event }
            }
            guard self.viewModel.floatingToolboxWindowRect.isEmpty || !self.viewModel.floatingToolboxWindowRect.contains(loc) else {
                return event
            }
            if let contentView = win.contentView,
               let hit = contentView.hitTest(contentView.convert(loc, from: nil)),
               Self.isScrollableControlOrEditor(hit) {
                return event
            }

            if event.hasPreciseScrollingDeltas {
                let transform = self.viewModel.currentInteractiveTransform
                let canPan = transform.zoom.scale > 1.001 || transform.zoom.mode == .fill || transform.zoom.mode == .original || transform.zoom.mode == .fitToWidth || transform.zoom.mode == .fitToHeight
                let w = max(200.0, Double(canvasWidth))
                let h = max(200.0, Double(canvasHeight))
                let anchor = (
                    x: max(0.0, min(1.0, Double(loc.x) / w)),
                    y: max(0.0, min(1.0, 1.0 - (Double(loc.y) / h)))
                )

                switch self.viewModel.preferences.trackpadGestureMode {
                case .directManipulation:
                    if canPan && (abs(event.scrollingDeltaX) > 0.05 || abs(event.scrollingDeltaY) > 0.05) {
                        let dx = Double(event.scrollingDeltaX) / w
                        let dy = Double(event.scrollingDeltaY) / h
                        self.viewModel.panByInteractive(deltaNormalized: (dx, dy))
                    }
                case .scrollToZoom:
                    if event.modifierFlags.contains(.option) {
                        if canPan && (abs(event.scrollingDeltaX) > 0.05 || abs(event.scrollingDeltaY) > 0.05) {
                            let dx = Double(event.scrollingDeltaX) / w
                            let dy = Double(event.scrollingDeltaY) / h
                            self.viewModel.panByInteractive(deltaNormalized: (dx, dy))
                        }
                    } else {
                        if abs(event.scrollingDeltaY) > 0.05 {
                            self.viewModel.zoomByInteractiveDelta(deltaY: Double(event.scrollingDeltaY), anchorNormalized: anchor)
                        }
                        if canPan && abs(event.scrollingDeltaX) > 0.05 {
                            let dx = Double(event.scrollingDeltaX) / w
                            self.viewModel.panByInteractive(deltaNormalized: (dx, 0))
                        }
                    }
                }
                if event.phase == .ended || event.phase == .cancelled || event.momentumPhase == .ended {
                    self.viewModel.endInteractiveVideoTransformGesture()
                }
                return nil
            } else {
                guard self.viewModel.preferences.scrollWheelBehavior != .disabled else { return event }
                let delta = event.scrollingDeltaY
                if abs(delta) > 0.1 {
                    Task { @MainActor in await self.viewModel.handleVideoSurfaceScroll(deltaY: delta) }
                }
            }
            return event
        }) {
            eventMonitors.append(scrollMon)
        }

        if let magMon = NSEvent.addLocalMonitorForEvents(matching: .magnify, handler: { [weak self, weak win] event in
            guard let self, let win,
                  event.window === win,
                  win.attachedSheet == nil,
                  !self.viewModel.isNotebookFullWindow,
                  self.viewModel.state.media != nil else {
                return event
            }
            let loc = event.locationInWindow
            let canvasWidth = self.viewModel.canvasSize.width > 1 ? self.viewModel.canvasSize.width : win.contentLayoutRect.width
            let canvasHeight = self.viewModel.canvasSize.height > 1 ? self.viewModel.canvasSize.height : win.contentLayoutRect.height
            let canvasRect = self.viewModel.videoCanvasWindowRect
            if !canvasRect.isEmpty {
                guard canvasRect.contains(loc) else { return event }
            } else {
                let fallbackRect = CGRect(
                    x: 0,
                    y: win.contentLayoutRect.minY,
                    width: canvasWidth,
                    height: win.contentLayoutRect.height
                )
                guard fallbackRect.contains(loc) else { return event }
            }
            guard self.viewModel.floatingToolboxWindowRect.isEmpty || !self.viewModel.floatingToolboxWindowRect.contains(loc) else {
                return event
            }
            if let contentView = win.contentView,
               let hit = contentView.hitTest(contentView.convert(loc, from: nil)),
               Self.isScrollableControlOrEditor(hit) {
                return event
            }
            let anchor = (
                x: max(0.0, min(1.0, Double(loc.x) / max(1.0, Double(canvasWidth)))),
                y: max(0.0, min(1.0, 1.0 - (Double(loc.y) / max(1.0, Double(canvasHeight)))))
            )
            if event.phase == .began {
                self.viewModel.zoomByInteractiveMagnification(Double(event.magnification), isBegan: true, anchorNormalized: anchor)
            } else if event.phase == .changed {
                self.viewModel.zoomByInteractiveMagnification(Double(event.magnification), isBegan: false, anchorNormalized: anchor)
            } else if event.phase == .ended || event.phase == .cancelled {
                self.viewModel.endInteractiveVideoTransformGesture()
            }
            return nil
        }) {
            eventMonitors.append(magMon)
        }
    }

    private static func isToggleShortcutAction(_ action: ShortcutAction) -> Bool {
        switch action {
        case .playPause, .toggleMute, .toggleControlsVisibility, .toggleTheaterMode,
             .toggleMinimalMode, .toggleMiniPlayer, .toggleStudyMode, .toggleShortcutsGuide,
             .toggleSubtitles, .toggleStudyTimer, .toggleLibrary,
             .toggleSidebarInspector, .toggleFullscreen, .toggleFillWindow,
             .toggleVideoStudio, .toggleAudioStudio, .toggleSubtitleStudio, .toggleQueue:
            return true
        default:
            return false
        }
    }

    private static func isScrollableControlOrEditor(_ view: NSView) -> Bool {
        var current: NSView? = view
        while let v = current {
            if v is NSScrollView || v is NSTextView || v is NSSlider || v is WKWebView {
                return true
            }
            current = v.superview
        }
        return false
    }

    private func handleCLIArgumentsIfNeeded() {
        guard !launchArgsHandled else { return }
        launchArgsHandled = true

        let args = CommandLine.arguments
        var openPath: String?
        var openURLArg: String?
        var subPath: String?
        var transcriptPath: String?
        var transcriptQueryArg: String?
        var timelineZoomArg: Double?
        var seekSec: Double?
        var screenshotOut: String?
        var uiScreenshotOut: String?
        var appearanceArg: String?
        var sizeArg: String?
        var layoutArg: String?
        var openQueue = false
        var openDelay = false
        var openSubtitleStudio = false
        var openVideoStudio = false
        var openAudioStudio = false
        var openStudy = false
        var openNotebookPath: String?
        var openNotebookFullWindow = false
        var openLibrary = false
        var libraryViewArg: String?
        var miniPlayerArg = false
        var alwaysOnTopArg = false
        var borderlessArg = false
        var oledArg = false
        var openBlindReview = false
        var seedStudyDemo = false
        var studyTabArg: String?
        var studyWidthArg: Double?
        var subPresetID: String?
        var videoPresetID: String?
        var audioPresetID: String?
        var videoTabArg: String?
        var audioTabArg: String?
        var cropArg: String?
        var zoomScaleArg: Double?
        var panArg: String?
        var rotateArg: Int?
        var brightnessArg: Double?
        var contrastArg: Double?
        var showControls = false
        var hideControlsArg = false
        var openShortcuts = false
        var toolboxFloatArg: String?
        var hoverPreviewSecArg: Double?
        var speedArg: Double?
        var exitAfterSec: Double?
        var benchOcclude = false
        var benchMinimize = false
        var benchPauseAfterSec: Double?
        var sustainedLogPath: String?
        var sustainedIntervalSec: Double = 30.0
        var sustainedInteractions = false

        var idx = 1
        while idx < args.count {
            switch args[idx] {
            case "--open":
                if idx + 1 < args.count { openPath = args[idx + 1]; idx += 2 } else { idx += 1 }
            case "--open-url":
                if idx + 1 < args.count { openURLArg = args[idx + 1]; idx += 2 } else { idx += 1 }
            case "--sub":
                if idx + 1 < args.count { subPath = args[idx + 1]; idx += 2 } else { idx += 1 }
            case "--transcript":
                if idx + 1 < args.count { transcriptPath = args[idx + 1]; idx += 2 } else { idx += 1 }
            case "--transcript-query":
                if idx + 1 < args.count { transcriptQueryArg = args[idx + 1]; idx += 2 } else { idx += 1 }
            case "--timeline-zoom":
                if idx + 1 < args.count { timelineZoomArg = Double(args[idx + 1]); idx += 2 } else { idx += 1 }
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
            case "--open-notebook":
                if idx + 1 < args.count { openNotebookPath = args[idx + 1]; idx += 2 } else { idx += 1 }
            case "--notebook-full-window":
                openNotebookFullWindow = true; idx += 1
            case "--open-delay":
                openDelay = true; idx += 1
            case "--open-subtitle-studio":
                openSubtitleStudio = true; idx += 1
            case "--open-video-studio":
                openVideoStudio = true; idx += 1
            case "--open-audio-studio":
                openAudioStudio = true; idx += 1
            case "--open-study":
                openStudy = true; idx += 1
            case "--open-library":
                openLibrary = true; idx += 1
            case "--library-view":
                if idx + 1 < args.count { libraryViewArg = args[idx + 1]; idx += 2 } else { idx += 1 }
            case "--mini-player":
                miniPlayerArg = true; idx += 1
            case "--always-on-top":
                alwaysOnTopArg = true; idx += 1
            case "--borderless":
                borderlessArg = true; idx += 1
            case "--oled":
                oledArg = true; idx += 1
            case "--study-tab":
                if idx + 1 < args.count { studyTabArg = args[idx + 1]; idx += 2 } else { idx += 1 }
            case "--study-width":
                if idx + 1 < args.count { studyWidthArg = Double(args[idx + 1]); idx += 2 } else { idx += 1 }
            case "--open-blind-review":
                openBlindReview = true; idx += 1
            case "--seed-study-demo":
                seedStudyDemo = true; idx += 1
            case "--sub-preset":
                if idx + 1 < args.count { subPresetID = args[idx + 1]; idx += 2 } else { idx += 1 }
            case "--video-preset":
                if idx + 1 < args.count { videoPresetID = args[idx + 1]; idx += 2 } else { idx += 1 }
            case "--audio-preset":
                if idx + 1 < args.count { audioPresetID = args[idx + 1]; idx += 2 } else { idx += 1 }
            case "--video-tab":
                if idx + 1 < args.count { videoTabArg = args[idx + 1]; idx += 2 } else { idx += 1 }
            case "--audio-tab":
                if idx + 1 < args.count { audioTabArg = args[idx + 1]; idx += 2 } else { idx += 1 }
            case "--crop":
                if idx + 1 < args.count { cropArg = args[idx + 1]; idx += 2 } else { idx += 1 }
            case "--zoom":
                if idx + 1 < args.count { zoomScaleArg = Double(args[idx + 1]); idx += 2 } else { idx += 1 }
            case "--pan":
                if idx + 1 < args.count { panArg = args[idx + 1]; idx += 2 } else { idx += 1 }
            case "--rotate":
                if idx + 1 < args.count { rotateArg = Int(args[idx + 1]); idx += 2 } else { idx += 1 }
            case "--brightness":
                if idx + 1 < args.count { brightnessArg = Double(args[idx + 1]); idx += 2 } else { idx += 1 }
            case "--contrast":
                if idx + 1 < args.count { contrastArg = Double(args[idx + 1]); idx += 2 } else { idx += 1 }
            case "--show-controls":
                showControls = true; idx += 1
            case "--hide-controls":
                hideControlsArg = true; idx += 1
            case "--open-shortcuts":
                openShortcuts = true; idx += 1
            case "--toolbox-float":
                if idx + 1 < args.count { toolboxFloatArg = args[idx + 1]; idx += 2 } else { idx += 1 }
            case "--hover-preview-sec":
                if idx + 1 < args.count { hoverPreviewSecArg = Double(args[idx + 1]); idx += 2 } else { idx += 1 }
            case "--smoke-exit-after":
                if idx + 1 < args.count { exitAfterSec = Double(args[idx + 1]); idx += 2 } else { idx += 1 }
            case "--bench-occlude":
                benchOcclude = true; idx += 1
            case "--bench-minimize":
                benchMinimize = true; idx += 1
            case "--bench-pause-after":
                if idx + 1 < args.count { benchPauseAfterSec = Double(args[idx + 1]); idx += 2 } else { idx += 1 }
            case "--sustained-log":
                if idx + 1 < args.count { sustainedLogPath = args[idx + 1]; idx += 2 } else { idx += 1 }
            case "--sustained-interval":
                if idx + 1 < args.count { sustainedIntervalSec = max(5.0, Double(args[idx + 1]) ?? 30.0); idx += 2 } else { idx += 1 }
            case "--sustained-interactions":
                sustainedInteractions = true; idx += 1
            default:
                idx += 1
            }
        }

        let hasSmokeAction = openPath != nil || openURLArg != nil || openNotebookPath != nil || openNotebookFullWindow || uiScreenshotOut != nil || exitAfterSec != nil || openLibrary || miniPlayerArg || alwaysOnTopArg || borderlessArg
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
                case "oled": viewModel.updatePreferences { $0.appearance = .oled }
                case "light": viewModel.updatePreferences { $0.appearance = .light }
                default: viewModel.updatePreferences { $0.appearance = .system }
                }
            }
            if oledArg {
                viewModel.updatePreferences { $0.appearance = .oled }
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
            if openVideoStudio {
                viewModel.isVideoStudioPresented = true
                if let videoTabArg { viewModel.selectedVideoStudioTabRaw = videoTabArg }
            }
            if openAudioStudio {
                viewModel.isAudioStudioPresented = true
                if let audioTabArg { viewModel.selectedAudioStudioTabRaw = audioTabArg }
                await viewModel.refreshAudioOutputDevices()
            }
            if openStudy {
                viewModel.isStudyModePresented = true
                if studyTabArg != nil || studyWidthArg != nil {
                    viewModel.setStudyWorkspacePreferences { prefs in
                        if let studyTabArg { prefs.selectedTabRaw = studyTabArg }
                        if let studyWidthArg { prefs.panelWidth = studyWidthArg }
                    }
                }
            }

            let openT0 = DispatchTime.now().uptimeNanoseconds
            if let openPath {
                await viewModel.openFile(url: URL(fileURLWithPath: openPath))
                let loadDeadline = Date().addingTimeInterval(4.0)
                while (viewModel.state.status == .loading || viewModel.state.status == .idle) && Date() < loadDeadline {
                    try? await Task.sleep(for: .milliseconds(25))
                }
            }
            if let openURLArg {
                await viewModel.openNetworkStream(openURLArg)
                let loadDeadline = Date().addingTimeInterval(4.0)
                while (viewModel.state.status == .loading || viewModel.state.status == .idle) && Date() < loadDeadline {
                    try? await Task.sleep(for: .milliseconds(25))
                }
            }
            if alwaysOnTopArg {
                viewModel.isAlwaysOnTop = true
            }
            if borderlessArg {
                viewModel.isBorderlessWindow = true
            }
            if miniPlayerArg {
                viewModel.toggleMiniPlayer()
            }
            let openMs = Double(DispatchTime.now().uptimeNanoseconds - openT0) / 1_000_000.0
            if seedStudyDemo && viewModel.activeMediaItemID != nil {
                if viewModel.studyBookmarks.isEmpty {
                    _ = viewModel.addQuickBookmark(title: "Glomerular Filtration Barrier", details: "Podocyte foot processes & GBM (< 30 mg/g albuminuria)", category: "High-Yield", color: .amber, capturedTimestamp: 24.0)
                }
                if viewModel.studyNotes.isEmpty {
                    _ = viewModel.saveNote(
                        timestampSec: 47.0,
                        title: "Nephrotic vs Nephritic Syndrome — التفرقة السريرية",
                        bodyMarkdown: "تشخيص المتلازمة الكلوية يعتمد على Proteinuria > 3.5 g/day مع Hypoalbuminemia و Edema.\nCompare CKD (Stage 3b) eGFR < 45 mL/min/1.73m².",
                        category: "Clinical",
                        tags: ["nephrology", "rtl", "high-yield"],
                        colorToken: .emerald
                    )
                }
                if viewModel.userChapters.isEmpty {
                    _ = viewModel.addUserChapter(title: "Clinical Presentation & Lab Thresholds", startSec: 18.0)
                }
                if viewModel.questionMarkers.isEmpty {
                    _ = viewModel.addQuestionMarker(
                        promptText: "What defines microalbuminuria vs macroalbuminuria (UACR mg/g)?",
                        answerText: "30–300 mg/g = moderately increased (A2); > 300 mg/g = severely increased (A3).",
                        explanationText: "Checked via spot urine albumin-to-creatinine ratio.",
                        kind: .question,
                        timestampSec: 45.0
                    )
                }
                if viewModel.flashcards.isEmpty {
                    _ = viewModel.addFlashcard(
                        frontText: "Classic triad of Nephritic Syndrome?",
                        backText: "Hematuria (dysmorphic RBCs / RBC casts), Oliguria/Azotemia, Hypertension.",
                        tags: ["renal", "active-recall"],
                        timestampSec: 62.0
                    )
                }
                viewModel.startOrResumeStudySession()
            }
            if openBlindReview {
                viewModel.openBlindReview()
            }
            if let speedArg {
                await viewModel.setPlaybackRate(speedArg, persistAsDefault: false)
            }
            if let subPath {
                await viewModel.loadExternalSubtitle(url: URL(fileURLWithPath: subPath), selectImmediately: true)
            }
            if let transcriptPath {
                await viewModel.importTranscriptFile(url: URL(fileURLWithPath: transcriptPath), requireConfirmationIfExistingOrWarnings: false)
                if let transcriptQueryArg {
                    await viewModel.runTranscriptSearchNow(query: transcriptQueryArg)
                }
            }
            if let timelineZoomArg {
                viewModel.setTimelineZoom(timelineZoomArg, centerSec: seekSec ?? viewModel.state.currentTime)
            }
            if let openNotebookPath {
                viewModel.openNotebook(url: URL(fileURLWithPath: openNotebookPath), openFullWindow: openNotebookFullWindow)
            } else if openNotebookFullWindow {
                viewModel.isNotebookFullWindow = true
            }
            if openLibrary {
                if let libraryViewArg, let mode = LibraryViewMode(rawValue: libraryViewArg.lowercased()) {
                    viewModel.libraryViewMode = mode
                }
                viewModel.isLibraryPresented = true
                viewModel.refreshLibrary()
                let visibleItems = Array(viewModel.libraryItems.prefix(12))
                for summary in visibleItems {
                    viewModel.loadLibraryPosterIfNeeded(for: summary)
                }
                let expectedMP4Count = visibleItems.filter {
                    $0.availabilityState == .available && ($0.primaryLocation?.urlString.lowercased().hasSuffix(".mp4") == true)
                }.count
                if expectedMP4Count > 0 {
                    let thumbDeadline = Date().addingTimeInterval(3.5)
                    while Date() < thumbDeadline {
                        let readyCount = visibleItems.filter { viewModel.libraryPosterCache[$0.id] != nil }.count
                        if readyCount >= expectedMP4Count {
                            break
                        }
                        try? await Task.sleep(for: .milliseconds(100))
                    }
                }
            }
            if let subPresetID,
               let preset = viewModel.subtitlePresets.first(where: { $0.id == subPresetID }) {
                viewModel.applySubtitlePreset(preset)
                try? await Task.sleep(for: .milliseconds(250))
            }
            if let videoPresetID,
               let preset = viewModel.videoPresets.first(where: { $0.id == videoPresetID }) {
                viewModel.applyVideoPreset(preset)
            }
            if let audioPresetID,
               let preset = viewModel.audioPresets.first(where: { $0.id == audioPresetID }) {
                viewModel.applyAudioPreset(preset)
            }
            if let cropArg {
                let parts = cropArg.split(separator: ",").compactMap { Double($0) }
                if parts.count == 4 {
                    viewModel.updateCrop {
                        $0.topPercent = parts[0]
                        $0.bottomPercent = parts[1]
                        $0.leftPercent = parts[2]
                        $0.rightPercent = parts[3]
                    }
                }
            }
            if let zoomScaleArg {
                viewModel.setZoomScale(zoomScaleArg)
            }
            if let panArg {
                let parts = panArg.split(separator: ",").compactMap { Double($0) }
                if parts.count == 2 {
                    viewModel.setPan(PanState(x: parts[0], y: parts[1]))
                }
            }
            if let rotateArg, let rot = VideoRotation(rawValue: rotateArg) {
                viewModel.setRotation(rot)
            }
            if brightnessArg != nil || contrastArg != nil {
                viewModel.updateVideoAdjustments { adj in
                    if let b = brightnessArg { adj.brightness = b }
                    if let c = contrastArg { adj.contrast = c }
                }
            }
            if let seekSec {
                await viewModel.seek(to: seekSec, mode: .exact)
                try? await Task.sleep(for: .milliseconds(450))
            }
            if showControls {
                viewModel.notifyUserActivity(showControls: true)
                viewModel.setPointerHoveringControls(true)
            } else if hideControlsArg {
                if viewModel.controlsVisibilityState != .explicitlyHidden {
                    viewModel.toggleControlsVisibility()
                }
            }
            if openShortcuts {
                viewModel.isShortcutsPresented = true
            }
            if let toolboxFloatArg {
                let parts = toolboxFloatArg.split(separator: ",").compactMap { Double($0) }
                if parts.count == 3 {
                    viewModel.setFloatingToolboxLayout(
                        FloatingToolboxLayout(
                            normalizedCenterX: parts[0],
                            normalizedCenterY: parts[1],
                            width: parts[2],
                            isDocked: false,
                            isLocked: false
                        )
                    )
                }
            }
            if let hoverPreviewSecArg {
                viewModel.requestHoverThumbnail(at: hoverPreviewSecArg)
                let deadline = Date().addingTimeInterval(2.5)
                while viewModel.hoverPreviewThumbnail == nil && Date() < deadline {
                    try? await Task.sleep(for: .milliseconds(40))
                }
            }
            if let screenshotOut {
                await viewModel.captureRawScreenshot(to: URL(fileURLWithPath: screenshotOut))
            }
            if let uiScreenshotOut {
                mainWindow.makeKeyAndOrderFront(nil)
                mainWindow.orderFrontRegardless()
                if viewModel.isNotebookFullWindow && viewModel.activeNotebookURL != nil {
                    let nbDeadline = Date().addingTimeInterval(3.0)
                    while !viewModel.isNotebookLoaded && Date() < nbDeadline {
                        try? await Task.sleep(for: .milliseconds(50))
                    }
                    try? await Task.sleep(for: .milliseconds(250))
                } else {
                    try? await Task.sleep(for: .milliseconds(250))
                }
                do {
                    try WindowSnapshotCapture.capture(window: mainWindow, to: URL(fileURLWithPath: uiScreenshotOut))
                } catch {
                    fputs("UI snapshot error: \(error)\n", stderr)
                }
            }
            if let exitAfterSec {
                if benchOcclude {
                    mainWindow.orderBack(nil)
                    NSApp.hide(nil)
                } else if benchMinimize {
                    mainWindow.miniaturize(nil)
                } else {
                    mainWindow.makeKeyAndOrderFront(nil)
                    mainWindow.orderFrontRegardless()
                    NSRunningApplication.current.activate(options: [.activateAllWindows])
                }

                // Track main-thread responsiveness using a lightweight 50ms RunLoop heartbeat timer.
                final class MainStallTracker: @unchecked Sendable {
                    var maxMainStallMs: Double = 0
                    var lastBeatNs = DispatchTime.now().uptimeNanoseconds
                }
                let stallTracker = MainStallTracker()
                let stallTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in
                    let nowNs = DispatchTime.now().uptimeNanoseconds
                    let gapMs = Double(nowNs &- stallTracker.lastBeatNs) / 1_000_000.0
                    let stallMs = max(0, gapMs - 50.0)
                    if stallMs > stallTracker.maxMainStallMs {
                        stallTracker.maxMainStallMs = stallMs
                    }
                    stallTracker.lastBeatNs = nowNs
                }
                RunLoop.main.add(stallTimer, forMode: .common)

                var ru0 = rusage()
                _ = getrusage(RUSAGE_SELF, &ru0)
                let t0 = DispatchTime.now().uptimeNanoseconds

                if let sustainedLogPath {
                    let logURL = URL(fileURLWithPath: sustainedLogPath)
                    try? FileManager.default.createDirectory(at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                    let header = "t_sec,pos_sec,wall_elapsed_sec,cpu_pct,rss_mb,phys_mb,dropped_total,dropped_delta,rendered_total,rendered_delta,pacing_p95_ms,visible,active,thermal,max_main_stall_ms,interaction_event\n"
                    try? header.write(to: logURL, atomically: true, encoding: .utf8)
                }

                var startupDropped: Int64 = 0
                var sampledStartupDrops = false
                var didPauseForBench = false
                var prevDropped: Int64 = 0
                var prevRendered: Int64 = 0
                var prevCPU = Double(ru0.ru_utime.tv_sec) + Double(ru0.ru_utime.tv_usec) / 1e6 + Double(ru0.ru_stime.tv_sec) + Double(ru0.ru_stime.tv_usec) / 1e6
                var prevSampleNs = t0
                var nextSustainedSampleSec = sustainedIntervalSec
                var nextInteractionSec = 120.0
                var interactionStep = 0

                let deadlineNs = t0 + UInt64(max(0.1, exitAfterSec) * 1_000_000_000.0)
                while DispatchTime.now().uptimeNanoseconds < deadlineNs {
                    let nowNs = DispatchTime.now().uptimeNanoseconds
                    let elapsedSec = Double(nowNs &- t0) / 1_000_000_000.0

                    if !sampledStartupDrops && elapsedSec >= min(2.0, exitAfterSec * 0.5) {
                        sampledStartupDrops = true
                        await viewModel.refreshDiagnostics()
                        startupDropped = viewModel.diagnostics.droppedFrameCount
                    }
                    if !didPauseForBench, let pauseAt = benchPauseAfterSec, elapsedSec >= pauseAt {
                        didPauseForBench = true
                        await viewModel.pause()
                    }
                    var interactionNote = "none"
                    if sustainedInteractions && elapsedSec >= nextInteractionSec {
                        nextInteractionSec += 120.0
                        interactionStep += 1
                        switch interactionStep % 5 {
                        case 1:
                            viewModel.setZoomScale(1.35)
                            viewModel.setPan(PanState(x: 0.05, y: -0.04))
                            interactionNote = "zoom_pan"
                        case 2:
                            _ = viewModel.addQuickBookmark(title: "Sustained Check #\(interactionStep)")
                            viewModel.resetZoomAndPan()
                            interactionNote = "bookmark_reset_zoom"
                        case 3:
                            await viewModel.seekBy(delta: 15.0, showOverlay: false)
                            interactionNote = "seek_plus_15s"
                        case 4:
                            _ = viewModel.saveNote(title: "Sustained Note #\(interactionStep)", bodyMarkdown: "Automated sustained check note.")
                            viewModel.setEqualizerBand(index: 2, gainDB: 2.0)
                            interactionNote = "note_eq"
                        default:
                            viewModel.updateSubtitleStyle { $0.fontSize = 44.0 }
                            interactionNote = "subtitle_style"
                        }
                    }

                    if let sustainedLogPath, elapsedSec >= nextSustainedSampleSec {
                        nextSustainedSampleSec += sustainedIntervalSec
                        var ruNow = rusage()
                        _ = getrusage(RUSAGE_SELF, &ruNow)
                        let cpuNow = Double(ruNow.ru_utime.tv_sec) + Double(ruNow.ru_utime.tv_usec) / 1e6 + Double(ruNow.ru_stime.tv_sec) + Double(ruNow.ru_stime.tv_usec) / 1e6
                        let dtWall = max(0.01, Double(nowNs &- prevSampleNs) / 1_000_000_000.0)
                        let intervalCPU = ((cpuNow - prevCPU) / dtWall) * 100.0
                        prevCPU = cpuNow
                        prevSampleNs = nowNs

                        let mem = Self.currentMemoryStatsMB()
                        await viewModel.refreshDiagnostics()
                        let diag = viewModel.diagnostics
                        let tel = await viewModel.currentRenderTelemetrySnapshot()
                        let droppedDelta = max(0, diag.droppedFrameCount - prevDropped)
                        let renderedDelta = max(0, tel.renderedFrameCount - prevRendered)
                        prevDropped = diag.droppedFrameCount
                        prevRendered = tel.renderedFrameCount

                        let vis = mainWindow.occlusionState.contains(.visible) ? 1 : 0
                        let act = NSApp.isActive ? 1 : 0
                        let therm = Self.thermalLabel(ProcessInfo.processInfo.thermalState)
                        let row = String(format: "%.1f,%.2f,%.2f,%.1f,%.2f,%.2f,%lld,%lld,%lld,%lld,%.2f,%d,%d,%@,%.2f,%@\n",
                                         elapsedSec, viewModel.playbackClock.currentTime, elapsedSec, intervalCPU,
                                         mem.rssMB, mem.physMB, diag.droppedFrameCount, droppedDelta,
                                         tel.renderedFrameCount, renderedDelta, tel.framePacingP95Ms,
                                         vis, act, therm, stallTracker.maxMainStallMs, interactionNote)
                        if let handle = FileHandle(forWritingAtPath: sustainedLogPath) {
                            _ = try? handle.seekToEnd()
                            if let data = row.data(using: .utf8) {
                                try? handle.write(contentsOf: data)
                            }
                            try? handle.close()
                        }
                    }

                    let remainingNs = deadlineNs - DispatchTime.now().uptimeNanoseconds
                    let sleepMs = min(500.0, max(10.0, Double(remainingNs) / 1_000_000.0))
                    try? await Task.sleep(for: .milliseconds(Int(sleepMs)))
                }

                stallTimer.invalidate()
                var ru1 = rusage()
                _ = getrusage(RUSAGE_SELF, &ru1)
                let wallSec = max(0.01, Double(DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000_000.0)
                let cpu0 = Double(ru0.ru_utime.tv_sec) + Double(ru0.ru_utime.tv_usec) / 1e6 + Double(ru0.ru_stime.tv_sec) + Double(ru0.ru_stime.tv_usec) / 1e6
                let cpu1 = Double(ru1.ru_utime.tv_sec) + Double(ru1.ru_utime.tv_usec) / 1e6 + Double(ru1.ru_stime.tv_sec) + Double(ru1.ru_stime.tv_usec) / 1e6
                let cpuPct = ((cpu1 - cpu0) / wallSec) * 100.0
                let mem = Self.currentMemoryStatsMB()
                await viewModel.refreshDiagnostics()
                let diag = viewModel.diagnostics
                let tel = await viewModel.currentRenderTelemetrySnapshot()
                let sustainedDropped = max(0, diag.droppedFrameCount - startupDropped)
                let firstDecMs: Double = {
                    if let s = tel.mediaLoadStartUptimeNs, let d = tel.firstDecodedUptimeNs, d >= s {
                        return Double(d - s) / 1_000_000.0
                    }
                    return -1
                }()
                let firstRenMs: Double = {
                    if let s = tel.mediaLoadStartUptimeNs, let r = tel.firstRenderedUptimeNs, r >= s {
                        return Double(r - s) / 1_000_000.0
                    }
                    return -1
                }()
                let isVisible = mainWindow.occlusionState.contains(.visible)
                let isActive = NSApp.isActive
                let therm = Self.thermalLabel(ProcessInfo.processInfo.thermalState)
                let errNote = viewModel.lastErrorBanner ?? "none"
                let recNote = viewModel.persistenceWarningBanner ?? "none"
                print(String(format: "AppSmokeResult: openMs=%.1f wallSec=%.2f cpu=%.1f%% rss=%.2fMB phys=%.2fMB dropped=%lld startupDropped=%lld sustainedDropped=%lld rendered=%lld firstDecMs=%.1f firstRenMs=%.1f pacingP50=%.2fms pacingP95=%.2fms pacingMax=%.2fms maxStallMs=%.2f visible=%@ active=%@ thermal=%@ time=%.2f rate=%.2f hwdec=%@ tls=%@ codec=%@ err=%@ recovery=%@",
                             openMs, wallSec, cpuPct, mem.rssMB, mem.physMB,
                             diag.droppedFrameCount, startupDropped, sustainedDropped, tel.renderedFrameCount,
                             firstDecMs, firstRenMs, tel.framePacingP50Ms, tel.framePacingP95Ms, tel.framePacingMaxMs,
                             stallTracker.maxMainStallMs, isVisible ? "true" : "false", isActive ? "true" : "false", therm,
                             viewModel.state.currentTime, viewModel.state.playbackRate,
                             diag.hwdecCurrent, diag.tlsVerifyEnabled ? "true" : "false", diag.videoCodec, errNote, recNote))
                viewModel.isBlindReviewPresented = false
                viewModel.isDiagnosticsPresented = false
                viewModel.isShortcutsPresented = false
                if let sheet = mainWindow.attachedSheet {
                    mainWindow.endSheet(sheet)
                }
                await viewModel.shutdown()
                NSApp.terminate(nil)
            }
        }
    }

    private static func currentMemoryStatsMB() -> (rssMB: Double, physMB: Double) {
        var taskInfo = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
        let kr = withUnsafeMutablePointer(to: &taskInfo) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        let rssMB = kr == KERN_SUCCESS ? Double(taskInfo.resident_size) / (1024.0 * 1024.0) : -1

        var vmInfo = task_vm_info_data_t()
        var vmCount = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size) / 4
        let vmKR = withUnsafeMutablePointer(to: &vmInfo) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(vmCount)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &vmCount)
            }
        }
        let physMB = vmKR == KERN_SUCCESS ? Double(vmInfo.phys_footprint) / (1024.0 * 1024.0) : -1
        return (rssMB, physMB)
    }

    private static func thermalLabel(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: "nominal"
        case .fair: "fair"
        case .serious: "serious"
        case .critical: "critical"
        @unknown default: "unknown"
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
                onOpenSubtitlePanel: { appDelegate.presentOpenSubtitlePanel() },
                onImportTranscriptPanel: { appDelegate.presentImportTranscriptPanel() },
                onOpenNotebookPanel: { appDelegate.presentOpenNotebookPanel() }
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

                Button("Import Transcript (TXT/SRT/VTT)…") {
                    appDelegate.presentImportTranscriptPanel()
                }
                .keyboardShortcut("t", modifiers: [.command, .option, .shift])
                .disabled(appDelegate.viewModel.activeMediaItemID == nil)

                Button("Open Notebook…") {
                    appDelegate.presentOpenNotebookPanel()
                }

                Divider()

                Button("Capture Video Screenshot") {
                    Task { _ = await appDelegate.viewModel.captureUserScreenshot() }
                }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(appDelegate.viewModel.state.media == nil)
            }

            CommandMenu("Playback") {
                Button("Open Network Stream…") {
                    appDelegate.viewModel.isOpenURLSheetPresented = true
                }
                .keyboardShortcut("u", modifiers: [.command])

                Button("Media Library") {
                    appDelegate.viewModel.toggleLibrary()
                }
                .keyboardShortcut("l", modifiers: [.command])

                Divider()

                Button(appDelegate.viewModel.layoutMode == .miniPlayer ? "Exit Mini Player" : "Mini Player") {
                    appDelegate.viewModel.toggleMiniPlayer()
                }
                .keyboardShortcut("m", modifiers: [.control, .command])

                Toggle("Always on Top", isOn: Binding(
                    get: { appDelegate.viewModel.isAlwaysOnTop },
                    set: { _ in appDelegate.viewModel.toggleAlwaysOnTop() }
                ))
                .keyboardShortcut("t", modifiers: [.control, .command])

                Toggle("Borderless Window", isOn: Binding(
                    get: { appDelegate.viewModel.isBorderlessWindow },
                    set: { _ in appDelegate.viewModel.toggleBorderlessWindow() }
                ))
                .keyboardShortcut("b", modifiers: [.control, .command])

                Divider()

                Menu("Sleep Timer") {
                    ForEach(SleepTimerOption.allCases) { opt in
                        Button(opt.displayTitle) {
                            appDelegate.viewModel.setSleepTimer(opt)
                        }
                    }
                }

                Divider()

                Button("Previous Timeline Marker") {
                    Task { await appDelegate.viewModel.jumpToPreviousTimelineMarker() }
                }
                .keyboardShortcut("[", modifiers: [.option])
                .disabled(appDelegate.viewModel.timelineMarkers.isEmpty)

                Button("Next Timeline Marker") {
                    Task { await appDelegate.viewModel.jumpToNextTimelineMarker() }
                }
                .keyboardShortcut("]", modifiers: [.option])
                .disabled(appDelegate.viewModel.timelineMarkers.isEmpty)

                Button("Timeline Zoom In") {
                    appDelegate.viewModel.zoomTimelineIn()
                }
                .disabled(appDelegate.viewModel.state.duration <= 0)

                Button("Timeline Zoom Out") {
                    appDelegate.viewModel.zoomTimelineOut()
                }
                .disabled(appDelegate.viewModel.timelineZoomLevel <= 1.01)

                Button("Reset Timeline Zoom") {
                    appDelegate.viewModel.resetTimelineZoom()
                }
                .disabled(appDelegate.viewModel.timelineZoomLevel <= 1.01)

                Divider()

                Button(appDelegate.viewModel.state.status == .playing ? "Pause" : "Play") {
                    Task { await appDelegate.viewModel.togglePlayPause() }
                }
                .keyboardShortcut(.space, modifiers: [])
                .disabled(appDelegate.viewModel.isTextEditingFocused)

                Button("Stop") {
                    Task { await appDelegate.viewModel.stopPlayback() }
                }
                .keyboardShortcut(".", modifiers: .command)

                Divider()

                Button("Seek Forward \(Int(appDelegate.viewModel.preferences.shortSeekInterval))s") {
                    Task { await appDelegate.viewModel.seekShort(forward: true) }
                }
                .keyboardShortcut(.rightArrow, modifiers: [])
                .disabled(appDelegate.viewModel.isTextEditingFocused)

                Button("Seek Backward \(Int(appDelegate.viewModel.preferences.shortSeekInterval))s") {
                    Task { await appDelegate.viewModel.seekShort(forward: false) }
                }
                .keyboardShortcut(.leftArrow, modifiers: [])
                .disabled(appDelegate.viewModel.isTextEditingFocused)

                Button("Seek Forward \(Int(appDelegate.viewModel.preferences.longSeekInterval))s") {
                    Task { await appDelegate.viewModel.seekLong(forward: true) }
                }
                .keyboardShortcut(.rightArrow, modifiers: .shift)
                .disabled(appDelegate.viewModel.isTextEditingFocused)

                Button("Seek Backward \(Int(appDelegate.viewModel.preferences.longSeekInterval))s") {
                    Task { await appDelegate.viewModel.seekLong(forward: false) }
                }
                .keyboardShortcut(.leftArrow, modifiers: .shift)
                .disabled(appDelegate.viewModel.isTextEditingFocused)

                Divider()

                Button("Step Forward One Frame") {
                    Task { await appDelegate.viewModel.stepFrameForward() }
                }
                .keyboardShortcut(".", modifiers: [])
                .disabled(appDelegate.viewModel.isTextEditingFocused)

                Button("Step Backward One Frame") {
                    Task { await appDelegate.viewModel.stepFrameBackward() }
                }
                .keyboardShortcut(",", modifiers: [])
                .disabled(appDelegate.viewModel.isTextEditingFocused)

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
                .disabled(appDelegate.viewModel.isTextEditingFocused)

                Button("Decrease Speed -0.05×") {
                    Task { await appDelegate.viewModel.stepPlaybackRate(delta: -PlaybackSpeedPreset.fineStep) }
                }
                .keyboardShortcut("[", modifiers: [])
                .disabled(appDelegate.viewModel.isTextEditingFocused)

                Button("Reset Speed 1.0×") {
                    Task { await appDelegate.viewModel.setPlaybackRate(1.0) }
                }
                .keyboardShortcut("\\", modifiers: [])
                .disabled(appDelegate.viewModel.isTextEditingFocused)

                Divider()

                Button("Cycle A–B Loop") {
                    Task { await appDelegate.viewModel.cycleABLoop() }
                }
                .keyboardShortcut("l", modifiers: [])
                .disabled(appDelegate.viewModel.isTextEditingFocused)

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
                .disabled(appDelegate.viewModel.isTextEditingFocused)

                Button("Volume Down") {
                    Task { await appDelegate.viewModel.adjustVolume(delta: -0.05) }
                }
                .keyboardShortcut(.downArrow, modifiers: [])
                .disabled(appDelegate.viewModel.isTextEditingFocused)

                Button("Mute / Unmute") {
                    Task { await appDelegate.viewModel.toggleMute() }
                }
                .keyboardShortcut("m", modifiers: [])
                .disabled(appDelegate.viewModel.isTextEditingFocused)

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
                .disabled(appDelegate.viewModel.isTextEditingFocused)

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
                .disabled(appDelegate.viewModel.isTextEditingFocused)

                Button("Toggle Theater Mode") {
                    appDelegate.viewModel.toggleTheaterMode()
                }
                .keyboardShortcut("t", modifiers: [.command, .option])

                Button("Toggle Minimal Mode") {
                    appDelegate.viewModel.toggleMinimalMode()
                }
                .keyboardShortcut("m", modifiers: [.command, .option])

                Button("Toggle Sidebar / Inspector") {
                    appDelegate.viewModel.toggleSidebarInspector()
                }
                .keyboardShortcut("i", modifiers: [.command, .option])

                Button("Restore Standard Layout") {
                    appDelegate.viewModel.restoreStandardLayout()
                }
                .keyboardShortcut("0", modifiers: [.command, .option, .shift])

                Button("Reset Floating Toolbox Position") {
                    appDelegate.viewModel.resetFloatingToolboxLayout()
                }
                .keyboardShortcut("0", modifiers: [.command, .option])

                Button("Show / Hide Controls") {
                    appDelegate.viewModel.toggleControlsVisibility()
                }
                .keyboardShortcut("h", modifiers: [])
                .disabled(appDelegate.viewModel.isTextEditingFocused)

                Button("Toggle Up Next Queue") {
                    appDelegate.viewModel.toggleInspector(.queue)
                }
                .keyboardShortcut("q", modifiers: [.command, .option])

                Button("Toggle Subtitle Studio") {
                    appDelegate.viewModel.toggleInspector(.subtitle)
                }
                .keyboardShortcut("s", modifiers: [.command, .option])

                Button("Toggle Video Studio") {
                    appDelegate.viewModel.toggleInspector(.video)
                }
                .keyboardShortcut("v", modifiers: [.command, .option])

                Button("Toggle Audio Studio") {
                    appDelegate.viewModel.toggleInspector(.audio)
                }
                .keyboardShortcut("a", modifiers: [.command, .option])

                Divider()

                Button("Playback Diagnostics…") {
                    Task {
                        await appDelegate.viewModel.refreshDiagnostics()
                        appDelegate.viewModel.isDiagnosticsPresented = true
                    }
                }
            }

            CommandMenu("Video") {
                Button("Zoom In") {
                    appDelegate.viewModel.zoomIn()
                }
                .keyboardShortcut("=", modifiers: .command)
                .disabled(appDelegate.viewModel.state.media == nil)

                Button("Zoom Out") {
                    appDelegate.viewModel.zoomOut()
                }
                .keyboardShortcut("-", modifiers: .command)
                .disabled(appDelegate.viewModel.state.media == nil)

                Button("Reset Zoom & Pan") {
                    appDelegate.viewModel.resetZoomAndPan()
                }
                .keyboardShortcut("0", modifiers: .command)
                .disabled(appDelegate.viewModel.state.media == nil)

                Divider()

                Button("Fit to Window") {
                    appDelegate.viewModel.setZoomMode(.fit)
                }
                .keyboardShortcut("1", modifiers: [.command, .option])

                Button("Fill Window") {
                    appDelegate.viewModel.setZoomMode(.fill)
                }
                .keyboardShortcut("2", modifiers: [.command, .option])

                Button("100% Original Size") {
                    appDelegate.viewModel.setZoomMode(.original)
                }

                Divider()

                Button("Rotate 90° Clockwise") {
                    appDelegate.viewModel.rotateClockwise()
                }
                .keyboardShortcut("r", modifiers: [.command, .option])
                .disabled(appDelegate.viewModel.state.media == nil)

                Button("Flip Horizontal") {
                    appDelegate.viewModel.toggleFlipHorizontal()
                }
                .disabled(appDelegate.viewModel.state.media == nil)

                Button("Reset All Video Adjustments") {
                    appDelegate.viewModel.resetAllVideoStudio()
                }
                .disabled(appDelegate.viewModel.state.media == nil)
            }

            CommandMenu("Study") {
                Button(appDelegate.viewModel.isStudyModePresented ? "Hide Study Mode" : "Show Study Mode") {
                    appDelegate.viewModel.toggleStudyMode()
                }
                .keyboardShortcut("k", modifiers: [.command, .option])

                Button(appDelegate.viewModel.isNotebookFullWindow ? "Return Notebook to Sidebar" : "Toggle Full-Window Notebook") {
                    appDelegate.viewModel.toggleNotebookFullWindow()
                }
                .keyboardShortcut("e", modifiers: [.command, .option])

                Divider()

                Button("Quick Bookmark at Current Time") {
                    _ = appDelegate.viewModel.addQuickBookmark()
                    if !appDelegate.viewModel.isStudyModePresented {
                        appDelegate.viewModel.toggleStudyMode()
                    }
                    appDelegate.viewModel.setStudyWorkspacePreferences { $0.selectedTabRaw = StudyWorkspaceTab.bookmarks.rawValue }
                }
                .keyboardShortcut("b", modifiers: .command)
                .disabled(appDelegate.viewModel.activeMediaItemID == nil)

                Button("New Timestamped Note") {
                    appDelegate.viewModel.prepareQuickNoteDraft()
                    if !appDelegate.viewModel.isStudyModePresented {
                        appDelegate.viewModel.toggleStudyMode()
                    }
                    appDelegate.viewModel.setStudyWorkspacePreferences { $0.selectedTabRaw = StudyWorkspaceTab.notes.rawValue }
                }
                .keyboardShortcut("n", modifiers: [.command, .option])
                .disabled(appDelegate.viewModel.activeMediaItemID == nil)

                Button("Add User Chapter at Current Time") {
                    _ = appDelegate.viewModel.addUserChapter(title: "")
                    if !appDelegate.viewModel.isStudyModePresented {
                        appDelegate.viewModel.toggleStudyMode()
                    }
                    appDelegate.viewModel.setStudyWorkspacePreferences { $0.selectedTabRaw = StudyWorkspaceTab.chapters.rawValue }
                }
                .keyboardShortcut("c", modifiers: [.command, .option])
                .disabled(appDelegate.viewModel.activeMediaItemID == nil)

                Divider()

                Button("Open Blind Review") {
                    appDelegate.viewModel.openBlindReview()
                }
                .keyboardShortcut("b", modifiers: [.command, .option])
                .disabled(appDelegate.viewModel.questionMarkers.isEmpty && appDelegate.viewModel.flashcards.isEmpty)

                Button(appDelegate.viewModel.isStudyTimerRunning ? "Pause Study Timer" : "Start / Resume Study Timer") {
                    if appDelegate.viewModel.isStudyTimerRunning {
                        appDelegate.viewModel.pauseStudySession()
                    } else {
                        appDelegate.viewModel.startOrResumeStudySession()
                    }
                }
                .keyboardShortcut("p", modifiers: [.command, .option])
                .disabled(appDelegate.viewModel.activeMediaItemID == nil)

                Divider()

                Menu("Export Notes & Bookmarks") {
                    ForEach(StudyExportFormat.allCases) { fmt in
                        Button(fmt.displayTitle) {
                            presentStudyExportPanel(viewModel: appDelegate.viewModel, format: fmt)
                        }
                    }
                }
                .disabled(appDelegate.viewModel.activeMediaItemID == nil)

                Button("Create Database Backup (.mvpbak)…") {
                    presentBackupSavePanel(viewModel: appDelegate.viewModel)
                }
            }

            CommandGroup(after: .help) {
                Button("Keyboard Shortcuts Guide…") {
                    appDelegate.viewModel.toggleShortcutsGuide()
                }
                .keyboardShortcut("/", modifiers: .command)
            }
        }

        Settings {
            SettingsView(viewModel: appDelegate.viewModel)
        }
    }
}
