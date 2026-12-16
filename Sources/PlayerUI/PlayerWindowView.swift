import AppKit
import DesignSystem
import Domain
import Foundation
import Playback
import SwiftUI
import UniformTypeIdentifiers

public struct VideoSurfaceContainerView: NSViewRepresentable {
    public let renderHost: any VideoRenderHost

    public init(renderHost: any VideoRenderHost) {
        self.renderHost = renderHost
    }

    public func makeNSView(context: Context) -> NSView {
        let host = renderHost.hostView
        host.translatesAutoresizingMaskIntoConstraints = true
        host.autoresizingMask = [.width, .height]
        return host
    }

    public func updateNSView(_ nsView: NSView, context: Context) {
        // Autoresizing mask keeps bounds synchronized without forcing redundant OpenGL redraws.
    }
}

public struct PlayerWindowView: View {
    @ObservedObject public var viewModel: PlayerViewModel
    public let onOpenFilePanel: () -> Void
    public let onAddQueuePanel: () -> Void
    public let onOpenSubtitlePanel: () -> Void
    public let onImportTranscriptPanel: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var systemColorScheme
    @State private var isDropTargeted = false
    @State private var dragStartPan: PanState?
    @State private var magnifyStartScale: Double?

    public init(
        viewModel: PlayerViewModel,
        onOpenFilePanel: @escaping () -> Void,
        onAddQueuePanel: @escaping () -> Void,
        onOpenSubtitlePanel: @escaping () -> Void,
        onImportTranscriptPanel: @escaping () -> Void = {}
    ) {
        self.viewModel = viewModel
        self.onOpenFilePanel = onOpenFilePanel
        self.onAddQueuePanel = onAddQueuePanel
        self.onOpenSubtitlePanel = onOpenSubtitlePanel
        self.onImportTranscriptPanel = onImportTranscriptPanel
    }

    private var effectiveColorScheme: ColorScheme? {
        if viewModel.layoutMode == .theater {
            return .dark
        }
        switch viewModel.preferences.appearance {
        case .system: return nil
        case .dark, .oled: return .dark
        case .light: return .light
        }
    }

    private var effectiveAccentColor: Color? {
        switch viewModel.preferences.accentColor {
        case .system: nil
        case .blue: .blue
        case .indigo: .indigo
        case .teal: .teal
        case .mint: .mint
        case .orange: .orange
        case .rose: .pink
        case .purple: .purple
        }
    }

    public var body: some View {
        HStack(spacing: 0) {
            mainCanvasArea
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if viewModel.isSubtitleStudioPresented && viewModel.layoutMode != .minimal && viewModel.layoutMode != .miniPlayer {
                SubtitleStudioView(viewModel: viewModel)
                    .transition(.move(edge: .trailing))
            }

            if viewModel.isVideoStudioPresented && viewModel.layoutMode != .minimal {
                VideoStudioView(viewModel: viewModel)
                    .transition(.move(edge: .trailing))
            }

            if viewModel.isAudioStudioPresented && viewModel.layoutMode != .minimal {
                AudioStudioView(viewModel: viewModel)
                    .transition(.move(edge: .trailing))
            }

            if viewModel.isStudyModePresented && viewModel.layoutMode != .minimal {
                StudyWorkspaceView(viewModel: viewModel, onImportTranscriptPanel: onImportTranscriptPanel)
                    .transition(.move(edge: .trailing))
            }

            if viewModel.isQueuePresented && viewModel.layoutMode != .minimal {
                QueueDrawerView(viewModel: viewModel, onAddMediaPanel: onAddQueuePanel)
                    .transition(.move(edge: .trailing))
            }
        }
        .preferredColorScheme(effectiveColorScheme)
        .tint(effectiveAccentColor)
        .environment(\.mvpMaterialFallback, viewModel.preferences.materialFallback)
        .background(viewModel.preferences.appearance == .oled ? Color.black : Color.clear)
        .frame(minWidth: 760, minHeight: 480)
        .task {
            if viewModel.renderHost == nil {
                _ = await viewModel.ensureSessionStarted()
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDroppedProviders(providers)
        }
        .onKeyPress(.escape) {
            let isFS = NSApp.keyWindow?.styleMask.contains(.fullScreen) == true
            viewModel.handleEscape(isWindowFullscreen: isFS)
            return .handled
        }
        .sheet(isPresented: $viewModel.isDiagnosticsPresented) {
            DiagnosticsSheetView(viewModel: viewModel)
        }
        .sheet(isPresented: $viewModel.isLibraryPresented) {
            MediaLibraryView(viewModel: viewModel)
        }
        .sheet(isPresented: $viewModel.isShortcutsPresented) {
            ShortcutsReferenceSheet(customShortcuts: viewModel.preferences.customShortcuts)
        }
        .sheet(isPresented: $viewModel.isBlindReviewPresented) {
            BlindReviewSheetView(viewModel: viewModel)
        }
        .sheet(isPresented: $viewModel.isOpenURLSheetPresented) {
            OpenNetworkStreamSheetView(viewModel: viewModel)
        }
        .toolbar(viewModel.layoutMode == .standard ? .visible : .hidden, for: .windowToolbar)
        .toolbar {
            ToolbarItemGroup(placement: .automatic) {
                Button(action: onOpenFilePanel) {
                    Label("Open Media", systemImage: "folder")
                }
                .help("Open Media File or Playlist (⌘O)")
                .accessibilityIdentifier("toolbar.openMedia")

                Button(action: onOpenSubtitlePanel) {
                    Label("Load Subtitle", systemImage: "captions.bubble")
                }
                .disabled(viewModel.state.media == nil)
                .help("Load External Subtitle (⌥⌘O)")
                .accessibilityIdentifier("toolbar.loadSubtitle")

                Button {
                    Task { _ = await viewModel.captureUserScreenshot() }
                } label: {
                    Label("Screenshot", systemImage: "camera")
                }
                .disabled(viewModel.state.media == nil || !viewModel.capabilities.supportsScreenshotCapture)
                .help("Capture Video Screenshot (⇧⌘S)")
                .accessibilityIdentifier("toolbar.screenshot")

                Button {
                    withAnimation(MVPDesignTokens.Motion.interactiveSpring(reduceMotion: reduceMotion)) {
                        viewModel.toggleInspector(.subtitle)
                    }
                } label: {
                    Label("Subtitle Studio", systemImage: "textformat.size")
                }
                .help("Open Subtitle Studio (⌥⌘S)")
                .accessibilityIdentifier("toolbar.subtitleStudio")

                Button {
                    withAnimation(MVPDesignTokens.Motion.interactiveSpring(reduceMotion: reduceMotion)) {
                        viewModel.toggleInspector(.video)
                    }
                } label: {
                    Label("Video Studio", systemImage: "slider.horizontal.3")
                }
                .help("Open Video Studio (⌥⌘V)")
                .accessibilityIdentifier("toolbar.videoStudio")

                Button {
                    withAnimation(MVPDesignTokens.Motion.interactiveSpring(reduceMotion: reduceMotion)) {
                        viewModel.toggleInspector(.audio)
                    }
                } label: {
                    Label("Audio Studio", systemImage: "waveform")
                }
                .help("Open Audio Studio (⌥⌘A)")
                .accessibilityIdentifier("toolbar.audioStudio")

                Button {
                    viewModel.toggleLibrary()
                } label: {
                    Label("Media Library", systemImage: "film.stack")
                }
                .help("Open Media Library (⌘L)")
                .accessibilityIdentifier("toolbar.library")

                Button {
                    withAnimation(MVPDesignTokens.Motion.interactiveSpring(reduceMotion: reduceMotion)) {
                        viewModel.toggleInspector(.study)
                    }
                } label: {
                    Label("Study Mode", systemImage: "books.vertical")
                }
                .help("Open Study Workspace (⌥⌘K)")
                .accessibilityIdentifier("toolbar.studyMode")

                Button {
                    withAnimation(MVPDesignTokens.Motion.interactiveSpring(reduceMotion: reduceMotion)) {
                        viewModel.toggleInspector(.queue)
                    }
                } label: {
                    Label("Queue", systemImage: "list.and.film")
                }
                .help("Toggle Queue Drawer (⌥⌘Q)")
                .accessibilityIdentifier("toolbar.queue")

                Menu {
                    ForEach(WindowLayoutMode.allCases) { mode in
                        Button {
                            viewModel.setLayoutMode(mode)
                        } label: {
                            if viewModel.layoutMode == mode {
                                Label(mode.displayTitle, systemImage: "checkmark")
                            } else {
                                Label(mode.displayTitle, systemImage: mode.systemImage)
                            }
                        }
                    }
                } label: {
                    Label(viewModel.layoutMode.displayTitle, systemImage: viewModel.layoutMode.systemImage)
                }
                .help("Window Layout Mode")
                .accessibilityIdentifier("toolbar.layoutMode")

                Button {
                    Task {
                        await viewModel.refreshDiagnostics()
                        viewModel.isDiagnosticsPresented = true
                    }
                } label: {
                    Label("Diagnostics", systemImage: "waveform.path.ecg")
                }
                .help("Playback & Engine Diagnostics")
                .accessibilityIdentifier("toolbar.diagnostics")
            }
        }
    }

    private var mainCanvasArea: some View {
        let zoom = viewModel.videoStudioState.transform.zoom
        let pan = viewModel.videoStudioState.transform.pan
        let isZoomedOrPanned = abs(zoom.scale - 1.0) >= 0.01 || zoom.mode != .fit || !pan.isCentered
        let canPanOnCanvas = zoom.scale > 1.001 || zoom.mode == .fill || zoom.mode == .original || zoom.mode == .fitToWidth || zoom.mode == .fitToHeight

        return GeometryReader { geo in
            ZStack(alignment: .bottom) {
                Color.black.ignoresSafeArea()

                if let renderHost = viewModel.renderHost {
                    VideoSurfaceContainerView(renderHost: renderHost)
                        .ignoresSafeArea()
                }

                if viewModel.state.media == nil {
                    Color(nsColor: .windowBackgroundColor).ignoresSafeArea()
                } else if viewModel.renderHost != nil {
                    // Transparent pointer catcher purely on canvas area below controls
                    Color.clear
                        .contentShape(Rectangle())
                        .onContinuousHover { phase in
                            switch phase {
                            case .active:
                                viewModel.notifyUserHoverActivity()
                            case .ended:
                                break
                            }
                        }
                        .gesture(
                            DragGesture(minimumDistance: 6)
                                .onChanged { value in
                                    guard canPanOnCanvas else { return }
                                    if dragStartPan == nil {
                                        dragStartPan = viewModel.videoStudioState.transform.pan
                                    }
                                    guard let start = dragStartPan else { return }
                                    let w = max(200.0, Double(geo.size.width))
                                    let h = max(200.0, Double(geo.size.height))
                                    // Moving pointer right reveals left side of zoomed video if mpv pan-x increases cleanly, or moves image with finger:
                                    let dx = Double(value.translation.width) / w
                                    let dy = Double(value.translation.height) / h
                                    viewModel.setPan(PanState(x: start.x + dx, y: start.y + dy))
                                }
                                .onEnded { _ in
                                    dragStartPan = nil
                                }
                        )
                        .simultaneousGesture(
                            MagnifyGesture()
                                .onChanged { value in
                                    if magnifyStartScale == nil {
                                        magnifyStartScale = viewModel.videoStudioState.transform.zoom.scale
                                    }
                                    guard let base = magnifyStartScale else { return }
                                    viewModel.setZoomScale(base * value.magnification)
                                }
                                .onEnded { _ in
                                    magnifyStartScale = nil
                                }
                        )
                        .onTapGesture(count: 2) {
                            if viewModel.preferences.doubleClickTogglesFullscreen {
                                NSApp.keyWindow?.toggleFullScreen(nil)
                            }
                        }
                        .onTapGesture(count: 1) {
                            viewModel.notifyUserActivity(showControls: true)
                        }
                        .contextMenu {
                            canvasContextMenu
                        }
                }

                if viewModel.state.media == nil {
                    emptyStateView
                }

                if viewModel.state.status == .loading || viewModel.state.status == .buffering {
                    ProgressView()
                        .controlSize(.regular)
                        .padding(MVPDesignTokens.Spacing.md)
                        .mvpGlassSurface(in: Circle(), interactive: false)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                        .allowsHitTesting(false)
                }

                if viewModel.state.media != nil && isZoomedOrPanned {
                    VStack {
                        HStack {
                            Spacer()
                            zoomStatusChip(zoom: zoom)
                        }
                        Spacer()
                    }
                    .padding(.top, viewModel.layoutMode == .standard ? 54 : 18)
                    .padding(.trailing, MVPDesignTokens.Spacing.lg)
                }

                if let hud = viewModel.hudMessage {
                    VStack {
                        if #available(macOS 26.0, *) {
                            GlassEffectContainer(spacing: 8) {
                                TransientHUDChip(message: hud)
                            }
                        } else {
                            TransientHUDChip(message: hud)
                        }
                        Spacer()
                    }
                    .padding(.top, viewModel.layoutMode == .standard ? 56 : 24)
                    .allowsHitTesting(false)
                    .transition(.opacity)
                }

                if let errorMessage = viewModel.lastErrorBanner {
                    errorOverlay(message: errorMessage)
                        .padding(.bottom, 108)
                        .padding(.horizontal, MVPDesignTokens.Spacing.xl)
                }

                if let warningMessage = viewModel.persistenceWarningBanner {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.icloud")
                            .foregroundStyle(.orange)
                        Text(warningMessage)
                            .font(.caption)
                            .lineLimit(2)
                        Spacer()
                        Button("Dismiss") {
                            viewModel.persistenceWarningBanner = nil
                        }
                        .buttonStyle(.borderless)
                        .font(.caption)
                    }
                    .padding(10)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: MVPDesignTokens.Radius.md))
                    .padding(.bottom, 160)
                    .padding(.horizontal, MVPDesignTokens.Spacing.xl)
                }

                if viewModel.missingMediaItem != nil || viewModel.pendingIdentityResolution != nil {
                    VStack {
                        if let missing = viewModel.missingMediaItem {
                            MissingMediaBannerView(viewModel: viewModel, missingItem: missing)
                        } else if let pending = viewModel.pendingIdentityResolution {
                            MediaIdentityConflictBanner(viewModel: viewModel, outcome: pending)
                        }
                        Spacer()
                    }
                    .frame(maxWidth: 540)
                    .padding(.top, 56)
                }

                if viewModel.networkStatus.isBusy, let statusLabel = viewModel.networkStatus.displayLabel {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text(statusLabel)
                            .font(.caption.weight(.medium))
                        Button("Cancel") {
                            Task { await viewModel.cancelNetworkStream() }
                        }
                        .controlSize(.mini)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .mvpGlassSurface(in: Capsule(), interactive: true)
                    .padding(.top, 18)
                }

                IntroOutroSkipOverlay(clock: viewModel.playbackClock, viewModel: viewModel)

                if viewModel.sleepTimerOption != .off {
                    VStack {
                        HStack {
                            Spacer()
                            HStack(spacing: 5) {
                                Image(systemName: "moon.zzz.fill")
                                if let rem = viewModel.sleepTimerRemainingSeconds {
                                    Text(TimecodeFormatter.format(rem))
                                        .monospacedDigit()
                                } else {
                                    Text("End of Video")
                                }
                            }
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .mvpGlassSurface(in: Capsule(), interactive: false)
                            .padding(.top, 16)
                            .padding(.trailing, 16)
                        }
                        Spacer()
                    }
                    .allowsHitTesting(false)
                }

                if viewModel.layoutMode == .miniPlayer {
                    HStack(spacing: 12) {
                        Button {
                            Task { await viewModel.togglePlayPause() }
                        } label: {
                            Image(systemName: viewModel.state.status == .playing ? "pause.fill" : "play.fill")
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(viewModel.state.status == .playing ? "Pause" : "Play")

                        Button {
                            viewModel.toggleAlwaysOnTop()
                        } label: {
                            Image(systemName: viewModel.isAlwaysOnTop ? "pin.fill" : "pin.slash")
                        }
                        .buttonStyle(.plain)
                        .help("Toggle Always on Top (⌃⌘T)")

                        Button {
                            viewModel.toggleMiniPlayer()
                        } label: {
                            Image(systemName: "pip.exit")
                        }
                        .buttonStyle(.plain)
                        .help("Exit Mini Player (⌃⌘M)")
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .mvpGlassSurface(in: Capsule(), interactive: true)
                    .padding(.bottom, 12)
                } else if viewModel.state.media != nil && (viewModel.isControlsVisible || viewModel.state.status != .playing) {
                    FloatingTransportBarView(
                        viewModel: viewModel,
                        availableWidth: geo.size.width,
                        onOpenSubtitlePanel: onOpenSubtitlePanel,
                        onToggleFullscreen: {
                            NSApp.keyWindow?.toggleFullScreen(nil)
                        }
                    )
                    .padding(.horizontal, geo.size.width < 380 ? MVPDesignTokens.Spacing.xs : MVPDesignTokens.Spacing.lg)
                    .padding(.bottom, geo.size.width < 380 ? MVPDesignTokens.Spacing.sm : MVPDesignTokens.Spacing.lg)
                    .transition(.opacity)
                }

                if isDropTargeted {
                    RoundedRectangle(cornerRadius: MVPDesignTokens.Radius.lg)
                        .strokeBorder(Color.accentColor, lineWidth: 3)
                        .background(Color.accentColor.opacity(0.10))
                        .padding(MVPDesignTokens.Spacing.md)
                        .allowsHitTesting(false)
                }
            }
            .onGeometryChange(for: CGSize.self) { proxy in
                proxy.size
            } action: { newSize in
                viewModel.updateCanvasSize(newSize)
            }
            .animation(MVPDesignTokens.Motion.controlsFade(reduceMotion: reduceMotion), value: viewModel.isControlsVisible)
            .clipped()
        }
    }

    private func zoomStatusChip(zoom: ZoomState) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.caption2.weight(.semibold))
            Text(zoom.mode == .fit ? zoom.percentageLabel : "\(zoom.mode.displayTitle) \(zoom.percentageLabel)")
                .font(.caption.monospacedDigit().weight(.semibold))
            Button {
                viewModel.resetZoomAndPan()
            } label: {
                Text("Reset")
                    .font(.caption2.weight(.semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.accentColor)
            .accessibilityIdentifier("canvas.resetZoomChipButton")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .mvpGlassSurface(in: Capsule(), interactive: true)
        .accessibilityIdentifier("canvas.zoomBadge")
    }

    @ViewBuilder
    private var canvasContextMenu: some View {
        Button(viewModel.state.status == .playing ? "Pause" : "Play") {
            Task { await viewModel.togglePlayPause() }
        }
        Divider()
        Button("Seek Forward \(Int(viewModel.preferences.shortSeekInterval))s") {
            Task { await viewModel.seekShort(forward: true) }
        }
        Button("Seek Backward \(Int(viewModel.preferences.shortSeekInterval))s") {
            Task { await viewModel.seekShort(forward: false) }
        }
        Button("Next Frame") {
            Task { await viewModel.stepFrameForward() }
        }
        Button("Previous Frame") {
            Task { await viewModel.stepFrameBackward() }
        }
        Divider()
        Button(viewModel.state.isSubtitlesVisible ? "Hide Subtitles" : "Show Subtitles") {
            Task { await viewModel.toggleSubtitlesVisible() }
        }
        Button("Cycle A–B Loop") {
            Task { await viewModel.cycleABLoop() }
        }
        Button("Capture Screenshot") {
            Task { _ = await viewModel.captureUserScreenshot() }
        }
        Divider()
        Menu("Layout Mode") {
            ForEach(WindowLayoutMode.allCases) { mode in
                Button(mode.displayTitle) {
                    viewModel.setLayoutMode(mode)
                }
            }
        }
        Button("Open Media…", action: onOpenFilePanel)
    }

    private var emptyStateView: some View {
        VStack(spacing: MVPDesignTokens.Spacing.lg) {
            VStack(spacing: MVPDesignTokens.Spacing.sm + 2) {
                Image(systemName: "play.rectangle.on.rectangle")
                    .font(.system(size: 46, weight: .light))
                    .foregroundStyle(.secondary)
                Text("MacVideoPlayer")
                    .font(MVPDesignTokens.Typography.title)
                Text("Open a video or playlist (⌘O), or drop media and subtitle files here.")
                    .font(MVPDesignTokens.Typography.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)

                HStack(spacing: MVPDesignTokens.Spacing.md) {
                    Button("Open Video…", action: onOpenFilePanel)
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut("o", modifiers: .command)
                        .accessibilityIdentifier("empty.openVideoButton")

                    Button("Shortcuts") {
                        viewModel.isShortcutsPresented = true
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("empty.shortcutsButton")
                }
                .padding(.top, MVPDesignTokens.Spacing.xs)
            }

            if !viewModel.recentSessions.isEmpty {
                VStack(alignment: .leading, spacing: MVPDesignTokens.Spacing.sm) {
                    Text("Recent Playback")
                        .font(MVPDesignTokens.Typography.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    VStack(spacing: 2) {
                        ForEach(viewModel.recentSessions.prefix(4), id: \.id) { rec in
                            Button {
                                Task { await viewModel.openRecentSession(rec) }
                            } label: {
                                HStack {
                                    Image(systemName: rec.requiresReauthorization ? "lock.fill" : "clock")
                                        .font(.caption)
                                        .foregroundStyle(rec.requiresReauthorization ? .orange : .secondary)
                                    Text(rec.title)
                                        .font(MVPDesignTokens.Typography.caption)
                                        .lineLimit(1)
                                    Spacer()
                                    if rec.requiresReauthorization {
                                        Text("Re-auth")
                                            .font(.caption2)
                                            .foregroundStyle(.orange)
                                    } else if rec.lastPositionSeconds >= 5 {
                                        Text(TimecodeFormatter.format(rec.lastPositionSeconds))
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .padding(.horizontal, MVPDesignTokens.Spacing.sm)
                                .padding(.vertical, 5)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(MVPDesignTokens.Spacing.xs)
                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: MVPDesignTokens.Radius.md))
                }
                .frame(maxWidth: 420)
            }
        }
        .padding(MVPDesignTokens.Spacing.xxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorOverlay(message: String) -> some View {
        HStack(spacing: MVPDesignTokens.Spacing.md) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
            Text(message)
                .font(.callout)
                .lineLimit(2)
            Spacer()
            if viewModel.lastRequestedStreamURL != nil {
                Button("Retry Stream") {
                    Task { await viewModel.retryCurrentStream() }
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("player.retryStreamButton")

                Button("Cancel") {
                    Task { await viewModel.cancelNetworkStream() }
                }
                .buttonStyle(.bordered)
            } else if viewModel.state.media != nil {
                Button("Retry") {
                    Task { await viewModel.retryCurrentMedia() }
                }
                .buttonStyle(.bordered)
            }
            Button("Diagnostics") {
                Task {
                    await viewModel.refreshDiagnostics()
                    viewModel.isDiagnosticsPresented = true
                }
            }
            .buttonStyle(.bordered)
            Button("Open Another…", action: onOpenFilePanel)
                .buttonStyle(.borderedProminent)
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: MVPDesignTokens.Radius.md))
    }

    private func handleDroppedProviders(_ providers: [NSItemProvider]) -> Bool {
        var accepted = false
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            accepted = true
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                guard let data = item as? Data,
                      let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                Task { @MainActor in
                    if PlayerViewModel.subtitleExtensions.contains(url.pathExtension.lowercased()) {
                        await viewModel.loadExternalSubtitle(url: url, selectImmediately: true)
                    } else {
                        await viewModel.openFile(url: url)
                    }
                }
            }
        }
        return accepted
    }
}

private struct IntroOutroSkipOverlay: View {
    @ObservedObject var clock: PlaybackClockModel
    @ObservedObject var viewModel: PlayerViewModel

    var body: some View {
        if let skip = viewModel.activeSkipRange?.activeSkipTarget(at: clock.currentTime) {
            VStack {
                Spacer()
                HStack {
                    Spacer()
                    Button {
                        Task { await viewModel.skipActiveIntroOrOutro() }
                    } label: {
                        Label(skip.label, systemImage: "forward.end.fill")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .mvpGlassSurface(in: Capsule(), interactive: true)
                    .accessibilityIdentifier("player.skipIntroOutroButton")
                    .padding(.trailing, 20)
                    .padding(.bottom, 92)
                }
            }
        }
    }
}

#if DEBUG
private final class PreviewDummyEngine: PlaybackEngine {
    let engineIdentifier = "preview-dummy"
    func makeSession() async throws -> any PlaybackSession {
        fatalError("Preview does not execute native session")
    }
}

#Preview("Empty Compact Light 800x520") {
    PlayerWindowView(
        viewModel: PlayerViewModel(engine: PreviewDummyEngine()),
        onOpenFilePanel: {},
        onAddQueuePanel: {},
        onOpenSubtitlePanel: {}
    )
    .frame(width: 800, height: 520)
    .preferredColorScheme(.light)
}

#Preview("Empty Standard Dark 1280x800") {
    PlayerWindowView(
        viewModel: PlayerViewModel(engine: PreviewDummyEngine()),
        onOpenFilePanel: {},
        onAddQueuePanel: {},
        onOpenSubtitlePanel: {}
    )
    .frame(width: 1280, height: 800)
    .preferredColorScheme(.dark)
}

#Preview("Empty Wide Dark 1600x960") {
    PlayerWindowView(
        viewModel: PlayerViewModel(engine: PreviewDummyEngine()),
        onOpenFilePanel: {},
        onAddQueuePanel: {},
        onOpenSubtitlePanel: {}
    )
    .frame(width: 1600, height: 960)
    .preferredColorScheme(.dark)
}
#endif
