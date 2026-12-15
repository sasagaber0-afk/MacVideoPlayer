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
        nsView.needsLayout = true
    }
}

public struct PlayerWindowView: View {
    @ObservedObject public var viewModel: PlayerViewModel
    public let onOpenFilePanel: () -> Void
    public let onAddQueuePanel: () -> Void
    public let onOpenSubtitlePanel: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var systemColorScheme
    @State private var isDropTargeted = false

    public init(
        viewModel: PlayerViewModel,
        onOpenFilePanel: @escaping () -> Void,
        onAddQueuePanel: @escaping () -> Void,
        onOpenSubtitlePanel: @escaping () -> Void
    ) {
        self.viewModel = viewModel
        self.onOpenFilePanel = onOpenFilePanel
        self.onAddQueuePanel = onAddQueuePanel
        self.onOpenSubtitlePanel = onOpenSubtitlePanel
    }

    private var effectiveColorScheme: ColorScheme? {
        if viewModel.layoutMode == .theater {
            return .dark
        }
        switch viewModel.preferences.appearance {
        case .system: return nil
        case .dark: return .dark
        case .light: return .light
        }
    }

    public var body: some View {
        HStack(spacing: 0) {
            mainCanvasArea
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if viewModel.isSubtitleStudioPresented && viewModel.layoutMode != .minimal {
                SubtitleStudioView(viewModel: viewModel)
                    .transition(.move(edge: .trailing))
            }

            if viewModel.isQueuePresented && viewModel.layoutMode != .minimal {
                QueueDrawerView(viewModel: viewModel, onAddMediaPanel: onAddQueuePanel)
                    .transition(.move(edge: .trailing))
            }
        }
        .preferredColorScheme(effectiveColorScheme)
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
        .sheet(isPresented: $viewModel.isShortcutsPresented) {
            ShortcutsReferenceSheet()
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
                        viewModel.isSubtitleStudioPresented.toggle()
                        if viewModel.isSubtitleStudioPresented {
                            viewModel.isQueuePresented = false
                        }
                    }
                } label: {
                    Label("Subtitle Studio", systemImage: "textformat.size")
                }
                .help("Open Subtitle Studio (⌥⌘S)")
                .accessibilityIdentifier("toolbar.subtitleStudio")

                Button {
                    withAnimation(MVPDesignTokens.Motion.interactiveSpring(reduceMotion: reduceMotion)) {
                        viewModel.isQueuePresented.toggle()
                        if viewModel.isQueuePresented {
                            viewModel.isSubtitleStudioPresented = false
                        }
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
                            viewModel.notifyUserActivity(showControls: true)
                        case .ended:
                            break
                        }
                    }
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

            if viewModel.state.media != nil && (viewModel.isControlsVisible || viewModel.state.status != .playing) {
                FloatingTransportBarView(
                    viewModel: viewModel,
                    onOpenSubtitlePanel: onOpenSubtitlePanel,
                    onToggleFullscreen: {
                        NSApp.keyWindow?.toggleFullScreen(nil)
                    }
                )
                .padding(.horizontal, MVPDesignTokens.Spacing.lg)
                .padding(.bottom, MVPDesignTokens.Spacing.lg)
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
        .animation(MVPDesignTokens.Motion.controlsFade(reduceMotion: reduceMotion), value: viewModel.isControlsVisible)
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
                            if let url = URL(string: rec.urlString), url.isFileURL {
                                Button {
                                    Task { await viewModel.openFile(url: url) }
                                } label: {
                                    HStack {
                                        Image(systemName: "clock")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                        Text(rec.title)
                                            .font(MVPDesignTokens.Typography.caption)
                                            .lineLimit(1)
                                        Spacer()
                                        if rec.lastPositionSeconds >= 5 {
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
            if viewModel.state.media != nil {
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
