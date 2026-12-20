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
    public let onOpenNotebookPanel: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var systemColorScheme
    @State private var isDropTargeted = false
    @State private var dragStartPan: PanState?

    public init(
        viewModel: PlayerViewModel,
        onOpenFilePanel: @escaping () -> Void,
        onAddQueuePanel: @escaping () -> Void,
        onOpenSubtitlePanel: @escaping () -> Void,
        onImportTranscriptPanel: @escaping () -> Void = {},
        onOpenNotebookPanel: @escaping () -> Void = {}
    ) {
        self.viewModel = viewModel
        self.onOpenFilePanel = onOpenFilePanel
        self.onAddQueuePanel = onAddQueuePanel
        self.onOpenSubtitlePanel = onOpenSubtitlePanel
        self.onImportTranscriptPanel = onImportTranscriptPanel
        self.onOpenNotebookPanel = onOpenNotebookPanel
    }

    private var effectiveColorScheme: ColorScheme? {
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
        ZStack {
            HStack(spacing: 0) {
                mainCanvasArea
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                if viewModel.isSubtitleStudioPresented && viewModel.layoutMode != .minimal && viewModel.layoutMode != .miniPlayer {
                    SubtitleStudioView(viewModel: viewModel)
                        .transition(.move(edge: .trailing))
                }

                if viewModel.isVideoStudioPresented && viewModel.layoutMode != .minimal && viewModel.layoutMode != .miniPlayer {
                    VideoStudioView(viewModel: viewModel)
                        .transition(.move(edge: .trailing))
                }

                if viewModel.isAudioStudioPresented && viewModel.layoutMode != .minimal && viewModel.layoutMode != .miniPlayer {
                    AudioStudioView(viewModel: viewModel)
                        .transition(.move(edge: .trailing))
                }

                if viewModel.isStudyModePresented && viewModel.layoutMode != .minimal && viewModel.layoutMode != .miniPlayer {
                    StudyWorkspaceView(
                        viewModel: viewModel,
                        onImportTranscriptPanel: onImportTranscriptPanel,
                        onOpenNotebookPanel: onOpenNotebookPanel
                    )
                    .transition(.move(edge: .trailing))
                }

                if viewModel.isQueuePresented && viewModel.layoutMode != .minimal && viewModel.layoutMode != .miniPlayer {
                    QueueDrawerView(viewModel: viewModel, onAddMediaPanel: onAddQueuePanel)
                        .transition(.move(edge: .trailing))
                }
            }

            if viewModel.isLibraryPresented {
                inWindowModalOverlay(
                    isPresented: $viewModel.isLibraryPresented,
                    preferredWidth: 960,
                    preferredHeight: 680,
                    minWidth: 520,
                    minHeight: 380
                ) {
                    MediaLibraryView(viewModel: viewModel)
                }
            }

            if viewModel.isDiagnosticsPresented {
                inWindowModalOverlay(
                    isPresented: $viewModel.isDiagnosticsPresented,
                    preferredWidth: 640,
                    preferredHeight: 520,
                    minWidth: 420,
                    minHeight: 320
                ) {
                    DiagnosticsSheetView(viewModel: viewModel)
                }
            }

            if viewModel.isBlindReviewPresented {
                inWindowModalOverlay(
                    isPresented: $viewModel.isBlindReviewPresented,
                    preferredWidth: 660,
                    preferredHeight: 520,
                    minWidth: 440,
                    minHeight: 320
                ) {
                    BlindReviewSheetView(viewModel: viewModel)
                }
            }

            if viewModel.isOpenURLSheetPresented {
                inWindowModalOverlay(
                    isPresented: $viewModel.isOpenURLSheetPresented,
                    preferredWidth: 540,
                    preferredHeight: 400,
                    minWidth: 400,
                    minHeight: 280
                ) {
                    OpenNetworkStreamSheetView(viewModel: viewModel)
                }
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
        .toolbar(viewModel.layoutMode == .standard && viewModel.controlsVisibilityState != .explicitlyHidden ? .visible : .hidden, for: .windowToolbar)
        .toolbar {
            if viewModel.layoutMode == .standard && viewModel.controlsVisibilityState != .explicitlyHidden {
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
                    toolbarToggleLabel("Subtitle Studio", systemImage: "textformat.size", isActive: viewModel.isSubtitleStudioPresented)
                }
                .help("Open Subtitle Studio (⌥⌘S)")
                .accessibilityIdentifier("toolbar.subtitleStudio")

                Button {
                    withAnimation(MVPDesignTokens.Motion.interactiveSpring(reduceMotion: reduceMotion)) {
                        viewModel.toggleInspector(.video)
                    }
                } label: {
                    toolbarToggleLabel("Video Studio", systemImage: "slider.horizontal.3", isActive: viewModel.isVideoStudioPresented)
                }
                .help("Open Video Studio (⌥⌘V)")
                .accessibilityIdentifier("toolbar.videoStudio")

                Button {
                    withAnimation(MVPDesignTokens.Motion.interactiveSpring(reduceMotion: reduceMotion)) {
                        viewModel.toggleInspector(.audio)
                    }
                } label: {
                    toolbarToggleLabel("Audio Studio", systemImage: "waveform", isActive: viewModel.isAudioStudioPresented)
                }
                .help("Open Audio Studio (⌥⌘A)")
                .accessibilityIdentifier("toolbar.audioStudio")

                AudioOutputMenuView(viewModel: viewModel)
                    .help("Switch Audio Output (Speakers / AirPods / Headphones)")
                    .accessibilityIdentifier("toolbar.audioOutput")

                Button {
                    viewModel.toggleLibrary()
                } label: {
                    toolbarToggleLabel("Media Library", systemImage: "film.stack", isActive: viewModel.isLibraryPresented)
                }
                .help("Open Media Library (⌘L)")
                .accessibilityIdentifier("toolbar.library")

                Button {
                    withAnimation(MVPDesignTokens.Motion.interactiveSpring(reduceMotion: reduceMotion)) {
                        viewModel.toggleInspector(.study)
                    }
                } label: {
                    toolbarToggleLabel("Study Mode", systemImage: "books.vertical", isActive: viewModel.isStudyModePresented)
                }
                .help("Open Study Workspace (⌥⌘K)")
                .accessibilityIdentifier("toolbar.studyMode")

                Button {
                    withAnimation(MVPDesignTokens.Motion.interactiveSpring(reduceMotion: reduceMotion)) {
                        viewModel.toggleInspector(.queue)
                    }
                } label: {
                    toolbarToggleLabel("Queue", systemImage: "list.and.film", isActive: viewModel.isQueuePresented)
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
                    viewModel.toggleShortcutsGuide()
                } label: {
                    toolbarToggleLabel("Shortcuts", systemImage: "keyboard", isActive: viewModel.isShortcutsPresented)
                }
                .help(viewModel.shortcutTooltip("Keyboard Shortcuts Guide", for: .toggleShortcutsGuide))
                .accessibilityIdentifier("toolbar.shortcuts")

                Button {
                    Task {
                        await viewModel.refreshDiagnostics()
                        viewModel.isDiagnosticsPresented = true
                    }
                } label: {
                    toolbarToggleLabel("Diagnostics", systemImage: "waveform.path.ecg", isActive: viewModel.isDiagnosticsPresented)
                }
                .help("Playback & Engine Diagnostics")
                .accessibilityIdentifier("toolbar.diagnostics")
                }
            }
        }
    }

    @ViewBuilder
    private func inWindowModalOverlay<Content: View>(
        isPresented: Binding<Bool>,
        preferredWidth: CGFloat,
        preferredHeight: CGFloat,
        minWidth: CGFloat,
        minHeight: CGFloat,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        GeometryReader { geo in
            let maxW = max(minWidth, geo.size.width - 56)
            let maxH = max(minHeight, geo.size.height - 64)
            let w = min(preferredWidth, maxW)
            let h = min(preferredHeight, maxH)
            ZStack {
                Color.black.opacity(0.42)
                    .ignoresSafeArea()
                    .onTapGesture {
                        isPresented.wrappedValue = false
                    }

                content()
                    .frame(width: w, height: h)
                    .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.32), radius: 24, y: 10)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .zIndex(50)
    }

    @ViewBuilder
    private func toolbarToggleLabel(_ title: String, systemImage: String, isActive: Bool) -> some View {
        Image(systemName: systemImage)
            .font(.system(size: 13.5, weight: isActive ? .semibold : .regular))
            .foregroundStyle(isActive ? Color.primary : Color.primary.opacity(0.85))
            .frame(width: 26, height: 22)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isActive ? Color.primary.opacity(0.16) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(isActive ? Color.primary.opacity(0.18) : Color.clear, lineWidth: 0.5)
            )
            .accessibilityLabel(title)
    }

    private var mainCanvasArea: some View {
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
                                    let t = viewModel.currentInteractiveTransform
                                    let canPan = t.zoom.scale > 1.001 || t.zoom.mode == .fill || t.zoom.mode == .original || t.zoom.mode == .fitToWidth || t.zoom.mode == .fitToHeight
                                    guard canPan else { return }
                                    if dragStartPan == nil {
                                        dragStartPan = t.pan
                                    }
                                    guard let start = dragStartPan else { return }
                                    let w = max(200.0, Double(geo.size.width))
                                    let h = max(200.0, Double(geo.size.height))
                                    let dx = Double(value.translation.width) / w
                                    let dy = Double(value.translation.height) / h
                                    viewModel.setInteractivePan(PanState(x: start.x + dx, y: start.y + dy))
                                }
                                .onEnded { _ in
                                    dragStartPan = nil
                                    viewModel.endInteractiveVideoTransformGesture()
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

                if viewModel.state.media == nil && !viewModel.isNotebookFullWindow {
                    emptyStateView
                } else if viewModel.isAudioOnlyMedia && !viewModel.isNotebookFullWindow, let media = viewModel.state.media {
                    VStack(spacing: 10) {
                        Image(systemName: "waveform.circle.fill")
                            .font(.system(size: 56, weight: .light))
                            .foregroundStyle(.secondary)
                        Text(media.title)
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 420)
                        Text("Audio")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                    .allowsHitTesting(false)
                }

                if viewModel.isNotebookFullWindow {
                    StudyNotebookContainerView(
                        viewModel: viewModel,
                        isFullWindow: true,
                        onOpenNotebookPanel: onOpenNotebookPanel
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity)
                }

                if viewModel.state.status == .loading || viewModel.state.status == .buffering {
                    ProgressView()
                        .controlSize(.regular)
                        .padding(MVPDesignTokens.Spacing.md)
                        .mvpGlassSurface(in: Circle(), interactive: false)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                        .allowsHitTesting(false)
                }

                if viewModel.state.media != nil && viewModel.shouldShowPlaybackChrome {
                    ZoomStatusOverlayView(
                        viewModel: viewModel,
                        transformDisplay: viewModel.videoTransformDisplay,
                        topPadding: viewModel.layoutMode == .standard ? 54 : 18
                    )
                }

                if (viewModel.layoutMode == .theater || viewModel.layoutMode == .minimal) && viewModel.shouldShowPlaybackChrome {
                    theaterRecoveryPill
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .padding(.top, 14)
                        .padding(.leading, 16)
                        .transition(.opacity)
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

                if viewModel.state.media != nil {
                    VStack(spacing: 8) {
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
                        }

                        if let missing = viewModel.missingMediaItem {
                            MissingMediaBannerView(viewModel: viewModel, missingItem: missing)
                                .frame(maxWidth: 540)
                        } else if let pending = viewModel.pendingIdentityResolution {
                            MediaIdentityConflictBanner(viewModel: viewModel, outcome: pending)
                                .frame(maxWidth: 540)
                        }
                        Spacer()
                    }
                    .padding(.top, viewModel.layoutMode == .standard ? 18 : 14)
                    .padding(.horizontal, MVPDesignTokens.Spacing.xl)

                    VStack(spacing: 8) {
                        Spacer()
                        if let warningMessage = viewModel.persistenceWarningBanner {
                            persistenceWarningCard(message: warningMessage)
                        }
                        if let errorMessage = viewModel.lastErrorBanner, viewModel.missingMediaItem == nil {
                            errorOverlay(message: errorMessage)
                        }
                    }
                    .padding(.bottom, viewModel.shouldShowPlaybackChrome ? 116 : 24)
                    .padding(.horizontal, MVPDesignTokens.Spacing.xl)
                }

                if viewModel.controlsVisibilityState != .explicitlyHidden {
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
                }

                if viewModel.layoutMode == .miniPlayer {
                    if viewModel.shouldShowPlaybackChrome {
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
                        .transition(.opacity)
                    }
                } else if viewModel.state.media != nil && viewModel.shouldShowPlaybackChrome {
                    FloatingToolboxOverlayView(
                        viewModel: viewModel,
                        canvasSize: geo.size,
                        onOpenSubtitlePanel: onOpenSubtitlePanel
                    )
                    .transition(.opacity)
                }

                if viewModel.isShortcutsPresented {
                    ShortcutsGuideOverlayView(viewModel: viewModel, canvasSize: geo.size)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                        .padding(16)
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                }

                if isDropTargeted {
                    RoundedRectangle(cornerRadius: MVPDesignTokens.Radius.lg)
                        .strokeBorder(Color.accentColor, lineWidth: 3)
                        .background(Color.accentColor.opacity(0.10))
                        .padding(MVPDesignTokens.Spacing.md)
                        .allowsHitTesting(false)
                }
            }
            .coordinateSpace(name: FloatingToolboxCoordinateSpace.name)
            .background(
                WindowFrameReporter(
                    onFrameChange: { rect in viewModel.videoCanvasWindowRect = rect },
                    onDetach: { viewModel.videoCanvasWindowRect = .zero }
                )
            )
            .onGeometryChange(for: CGSize.self) { proxy in
                proxy.size
            } action: { newSize in
                viewModel.updateCanvasSize(newSize)
            }
            .animation(MVPDesignTokens.Motion.controlsFade(reduceMotion: reduceMotion), value: viewModel.shouldShowPlaybackChrome)
            .clipped()
        }
    }

    private var theaterRecoveryPill: some View {
        HStack(spacing: 8) {
            Button {
                viewModel.restoreStandardLayout()
            } label: {
                Label(
                    viewModel.layoutMode == .theater ? "Exit Theater" : "Standard Layout",
                    systemImage: "rectangle.compress.vertical"
                )
                .font(.caption.weight(.medium))
            }
            .buttonStyle(.plain)
            .help(viewModel.shortcutTooltip("Exit Theater / Restore Standard Layout", for: .toggleTheaterMode))
            .accessibilityIdentifier("player.exitTheaterButton")

            Divider().frame(height: 12)

            Button {
                viewModel.toggleSidebarInspector()
            } label: {
                Label("Panels", systemImage: "sidebar.right")
                    .font(.caption.weight(.medium))
            }
            .buttonStyle(.plain)
            .help(viewModel.shortcutTooltip("Toggle Sidebar / Inspector", for: .toggleSidebarInspector))
            .accessibilityIdentifier("player.recoveryPanelsButton")
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .mvpGlassSurface(in: Capsule(), interactive: true)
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
        ScrollView {
            VStack(spacing: MVPDesignTokens.Spacing.lg) {
                if viewModel.missingMediaItem != nil || viewModel.pendingIdentityResolution != nil || viewModel.persistenceWarningBanner != nil || (viewModel.lastErrorBanner != nil && viewModel.missingMediaItem == nil) {
                    VStack(spacing: 10) {
                        if let missing = viewModel.missingMediaItem {
                            MissingMediaBannerView(viewModel: viewModel, missingItem: missing)
                        } else if let pending = viewModel.pendingIdentityResolution {
                            MediaIdentityConflictBanner(viewModel: viewModel, outcome: pending)
                        }
                        if let warningMessage = viewModel.persistenceWarningBanner {
                            persistenceWarningCard(message: warningMessage)
                        }
                        if let errorMessage = viewModel.lastErrorBanner, viewModel.missingMediaItem == nil {
                            errorOverlay(message: errorMessage)
                        }
                    }
                    .frame(maxWidth: 560)
                }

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
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func persistenceWarningCard(message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.icloud")
                .foregroundStyle(.orange)
            Text(message)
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
        .background(
            RoundedRectangle(cornerRadius: MVPDesignTokens.Radius.md, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor).opacity(0.96))
        )
        .overlay(
            RoundedRectangle(cornerRadius: MVPDesignTokens.Radius.md, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.28), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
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
            Button {
                viewModel.lastErrorBanner = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Dismiss")
            .accessibilityLabel("Dismiss Error")
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: MVPDesignTokens.Radius.md, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor).opacity(0.96))
        )
        .overlay(
            RoundedRectangle(cornerRadius: MVPDesignTokens.Radius.md, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
    }

    private func handleDroppedProviders(_ providers: [NSItemProvider]) -> Bool {
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !fileProviders.isEmpty else { return false }

        Task { @MainActor in
            var droppedURLs: [URL] = []
            droppedURLs.reserveCapacity(fileProviders.count)
            for provider in fileProviders {
                let url: URL? = await withCheckedContinuation { continuation in
                    provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                        if let data = item as? Data,
                           let parsed = URL(dataRepresentation: data, relativeTo: nil) {
                            continuation.resume(returning: parsed)
                        } else if let direct = item as? URL {
                            continuation.resume(returning: direct)
                        } else {
                            continuation.resume(returning: nil)
                        }
                    }
                }
                if let url {
                    droppedURLs.append(url)
                }
            }
            guard !droppedURLs.isEmpty else { return }

            let notebookURLs = droppedURLs.filter { PlayerViewModel.notebookExtensions.contains($0.pathExtension.lowercased()) }
            let subtitleURLs = droppedURLs.filter { PlayerViewModel.subtitleExtensions.contains($0.pathExtension.lowercased()) }
            let mediaURLs = droppedURLs.filter {
                let ext = $0.pathExtension.lowercased()
                return !PlayerViewModel.subtitleExtensions.contains(ext) && !PlayerViewModel.notebookExtensions.contains(ext)
            }

            if !mediaURLs.isEmpty {
                await viewModel.openFiles(urls: mediaURLs, replaceQueue: true)
            }
            for subURL in subtitleURLs {
                await viewModel.loadExternalSubtitle(url: subURL, selectImmediately: true)
            }
            if let firstNotebook = notebookURLs.first {
                viewModel.openNotebook(url: firstNotebook)
            }
        }
        return true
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

private struct ZoomStatusOverlayView: View {
    @ObservedObject var viewModel: PlayerViewModel
    @ObservedObject var transformDisplay: VideoTransformDisplayModel
    let topPadding: CGFloat

    var body: some View {
        if transformDisplay.isZoomedOrPanned {
            let zoom = transformDisplay.zoom
            VStack {
                HStack {
                    Spacer()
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
                        .help(viewModel.shortcutTooltip("Reset Zoom & Pan", for: .resetZoomAndPan))
                        .accessibilityIdentifier("canvas.resetZoomChipButton")
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .mvpGlassSurface(in: Capsule(), interactive: true)
                    .accessibilityIdentifier("canvas.zoomBadge")
                }
                Spacer()
            }
            .padding(.top, topPadding)
            .padding(.trailing, MVPDesignTokens.Spacing.lg)
        }
    }
}

private struct FloatingToolboxOverlayView: View {
    @ObservedObject var viewModel: PlayerViewModel
    let canvasSize: CGSize
    let onOpenSubtitlePanel: () -> Void

    @State private var dragOriginCenter: CGPoint?
    @State private var dragOriginPointer: CGPoint?
    @State private var liveCenterOverride: CGPoint?
    @State private var resizeStartWidth: Double?
    @State private var liveWidthOverride: CGFloat?
    @State private var measuredSize: CGSize = CGSize(width: FloatingToolboxLayout.defaultWidth, height: 94)

    var body: some View {
        let layout = viewModel.preferences.floatingToolboxLayout
        let activeWidth = liveWidthOverride ?? FloatingToolboxLayout.resolvedWidth(
            requested: layout.width,
            canvasWidth: canvasSize.width
        )
        let activeBoxSize = CGSize(width: activeWidth, height: max(48, measuredSize.height))
        let baseCenter = FloatingToolboxLayout.clampedCenter(
            for: layout,
            toolboxSize: activeBoxSize,
            in: canvasSize
        )
        let effectiveCenter = liveCenterOverride ?? baseCenter
        let isManipulating = (liveCenterOverride != nil || liveWidthOverride != nil)

        FloatingTransportBarView(
            viewModel: viewModel,
            availableWidth: activeWidth,
            canvasSize: canvasSize,
            onOpenSubtitlePanel: onOpenSubtitlePanel,
            onToggleFullscreen: {
                NSApp.keyWindow?.toggleFullScreen(nil)
            },
            onDragChanged: { startLocation, currentLocation in
                if dragOriginCenter == nil || dragOriginPointer == nil {
                    dragOriginCenter = baseCenter
                    dragOriginPointer = startLocation
                    viewModel.setToolboxManipulating(dragging: true)
                }
                guard let originCenter = dragOriginCenter, let originPointer = dragOriginPointer else { return }
                let rawCenter = CGPoint(
                    x: originCenter.x + (currentLocation.x - originPointer.x),
                    y: originCenter.y + (currentLocation.y - originPointer.y)
                )
                liveCenterOverride = FloatingToolboxLayout.clampedPoint(
                    rawCenter,
                    toolboxSize: activeBoxSize,
                    in: canvasSize
                )
            },
            onDragEnded: { startLocation, currentLocation in
                let originCenter = dragOriginCenter ?? baseCenter
                let originPointer = dragOriginPointer ?? startLocation
                let rawCenter = CGPoint(
                    x: originCenter.x + (currentLocation.x - originPointer.x),
                    y: originCenter.y + (currentLocation.y - originPointer.y)
                )
                let finalCenter = FloatingToolboxLayout.clampedPoint(
                    rawCenter,
                    toolboxSize: activeBoxSize,
                    in: canvasSize
                )
                dragOriginCenter = nil
                dragOriginPointer = nil
                liveCenterOverride = nil
                viewModel.setToolboxManipulating(dragging: false)

                var updated = viewModel.preferences.floatingToolboxLayout
                updated.isDocked = false
                updated.normalizedCenterX = FloatingToolboxLayout.clampNormalized(Double(finalCenter.x / max(1, canvasSize.width)))
                updated.normalizedCenterY = FloatingToolboxLayout.clampNormalized(Double(finalCenter.y / max(1, canvasSize.height)))
                viewModel.setFloatingToolboxLayout(updated)
            },
            onResizeChanged: { delta in
                if resizeStartWidth == nil {
                    resizeStartWidth = layout.width
                    viewModel.setToolboxManipulating(resizing: true)
                }
                let baseW = resizeStartWidth ?? layout.width
                liveWidthOverride = FloatingToolboxLayout.resolvedWidth(
                    requested: baseW + Double(delta),
                    canvasWidth: canvasSize.width
                )
            },
            onResizeEnded: { delta in
                let baseW = resizeStartWidth ?? layout.width
                let committedWidth = FloatingToolboxLayout.clampWidth(baseW + Double(delta))
                resizeStartWidth = nil
                liveWidthOverride = nil
                viewModel.setToolboxManipulating(resizing: false)

                var updated = viewModel.preferences.floatingToolboxLayout
                updated.width = committedWidth
                viewModel.setFloatingToolboxLayout(updated)
            }
        )
        .frame(width: activeWidth)
        .onGeometryChange(for: CGSize.self) { proxy in
            proxy.size
        } action: { newSize in
            if abs(newSize.width - measuredSize.width) > 0.5 || abs(newSize.height - measuredSize.height) > 0.5 {
                measuredSize = newSize
            }
        }
        .background(
            WindowFrameReporter(
                onFrameChange: { rect in viewModel.floatingToolboxWindowRect = rect },
                onDetach: { viewModel.floatingToolboxWindowRect = .zero }
            )
        )
        .position(x: effectiveCenter.x, y: effectiveCenter.y)
        .transaction { transaction in
            if isManipulating {
                transaction.animation = nil
            }
        }
        .onChange(of: layout.isLocked) { _, locked in
            if locked {
                dragOriginCenter = nil
                dragOriginPointer = nil
                liveCenterOverride = nil
                resizeStartWidth = nil
                liveWidthOverride = nil
                viewModel.setToolboxManipulating(dragging: false, resizing: false)
            }
        }
        .onDisappear {
            dragOriginCenter = nil
            dragOriginPointer = nil
            liveCenterOverride = nil
            resizeStartWidth = nil
            liveWidthOverride = nil
            viewModel.floatingToolboxWindowRect = .zero
            viewModel.setToolboxManipulating(dragging: false, resizing: false)
        }
    }
}

private struct WindowFrameReporter: NSViewRepresentable {
    let onFrameChange: @MainActor (CGRect) -> Void
    let onDetach: @MainActor () -> Void

    func makeNSView(context: Context) -> ReporterView {
        let v = ReporterView()
        v.onFrameChange = onFrameChange
        v.onDetach = onDetach
        return v
    }

    func updateNSView(_ nsView: ReporterView, context: Context) {
        nsView.onFrameChange = onFrameChange
        nsView.onDetach = onDetach
        nsView.reportFrameIfChanged()
    }

    static func dismantleNSView(_ nsView: ReporterView, coordinator: ()) {
        nsView.onDetach?()
    }

    final class ReporterView: NSView {
        var onFrameChange: (@MainActor (CGRect) -> Void)?
        var onDetach: (@MainActor () -> Void)?
        private var lastReportedRect: CGRect = .null

        override func layout() {
            super.layout()
            reportFrameIfChanged()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil {
                lastReportedRect = .null
                if Thread.isMainThread {
                    MainActor.assumeIsolated { onDetach?() }
                } else {
                    Task { @MainActor [onDetach] in onDetach?() }
                }
            } else {
                reportFrameIfChanged()
            }
        }

        func reportFrameIfChanged() {
            guard window != nil else { return }
            let rect = convert(bounds, to: nil)
            if !lastReportedRect.isNull,
               abs(rect.origin.x - lastReportedRect.origin.x) < 0.5,
               abs(rect.origin.y - lastReportedRect.origin.y) < 0.5,
               abs(rect.size.width - lastReportedRect.size.width) < 0.5,
               abs(rect.size.height - lastReportedRect.size.height) < 0.5 {
                return
            }
            lastReportedRect = rect
            if Thread.isMainThread {
                MainActor.assumeIsolated { onFrameChange?(rect) }
            } else {
                Task { @MainActor [onFrameChange] in onFrameChange?(rect) }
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
