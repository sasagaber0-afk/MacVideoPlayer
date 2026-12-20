import DesignSystem
import Domain
import SwiftUI

public enum TransportBarDensity: String, Sendable, Equatable {
    case regular
    case compact
    case ultraCompact
}

private struct MVPTransportIconButtonStyle: ButtonStyle {
    var isProminent: Bool = false
    var isActive: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                if isProminent {
                    Circle()
                        .fill(Color.primary.opacity(configuration.isPressed ? 0.24 : 0.14))
                } else if isActive {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.accentColor.opacity(configuration.isPressed ? 0.28 : 0.18))
                } else if configuration.isPressed {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.primary.opacity(0.12))
                }
            }
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.78 : 1.0)
            .scaleEffect(configuration.isPressed ? 0.94 : 1.0)
    }
}

private struct TransportTimelineRow: View {
    @ObservedObject var clock: PlaybackClockModel
    @ObservedObject var viewModel: PlayerViewModel
    let density: TransportBarDensity

    var body: some View {
        let state = viewModel.state
        HStack(spacing: density == .ultraCompact ? MVPDesignTokens.Spacing.xs : MVPDesignTokens.Spacing.sm + 2) {
            Text(TimecodeFormatter.format(clock.currentTime))
                .font(density == .ultraCompact ? .caption2.monospacedDigit() : MVPDesignTokens.Typography.timecode)
                .foregroundStyle(.primary)
                .frame(minWidth: density == .ultraCompact ? 40 : 48, alignment: .trailing)
                .accessibilityIdentifier("player.elapsedTime")

            TimelineScrubberView(
                currentTime: clock.currentTime,
                duration: clock.duration,
                bufferedTime: clock.bufferedTime,
                abLoopA: viewModel.timelineFilter.showABLoopRange ? state.abLoopA : nil,
                abLoopB: viewModel.timelineFilter.showABLoopRange ? state.abLoopB : nil,
                markers: viewModel.timelineMarkers,
                zoomWindow: viewModel.timelineZoomWindow,
                hoverPreview: viewModel.hoverPreview,
                showHoverThumbnails: viewModel.timelineFilter.showHoverThumbnails,
                onScrubbingChanged: { viewModel.setScrubbing($0) },
                onSeek: { target in
                    Task { await viewModel.seek(to: target, mode: .exact) }
                },
                onPreviewSeek: { target in
                    viewModel.scrubPreviewSeek(to: target)
                },
                onHoverTimeChanged: { previewTime in
                    viewModel.requestHoverThumbnail(at: previewTime)
                },
                onMarkerSelected: { marker in
                    Task { await viewModel.seekToTimelineMarker(marker) }
                }
            )

            Button {
                viewModel.updatePreferences { $0.showRemainingTime.toggle() }
            } label: {
                let text = viewModel.preferences.showRemainingTime
                    ? TimecodeFormatter.remaining(current: clock.currentTime, duration: clock.duration)
                    : TimecodeFormatter.format(clock.duration)
                Text(text)
                    .font(density == .ultraCompact ? .caption2.monospacedDigit() : MVPDesignTokens.Typography.timecode)
                    .foregroundStyle(.secondary)
                    .frame(minWidth: density == .ultraCompact ? 44 : 54, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(viewModel.preferences.showRemainingTime ? "Show Total Duration" : "Show Remaining Time")
            .accessibilityIdentifier("player.remainingTimeToggle")
            .accessibilityLabel(viewModel.preferences.showRemainingTime ? "Remaining Time" : "Total Duration")
        }
    }
}

public enum FloatingToolboxCoordinateSpace {
    public static let name = "videoCanvasSpace"
}

public struct FloatingTransportBarView: View {
    @ObservedObject public var viewModel: PlayerViewModel
    public let availableWidth: CGFloat?
    public let canvasSize: CGSize
    public let onOpenSubtitlePanel: () -> Void
    public let onToggleFullscreen: () -> Void
    public let onDragChanged: ((CGPoint, CGPoint) -> Void)?
    public let onDragEnded: ((CGPoint, CGPoint) -> Void)?
    public let onResizeChanged: ((CGFloat) -> Void)?
    public let onResizeEnded: ((CGFloat) -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        viewModel: PlayerViewModel,
        availableWidth: CGFloat? = nil,
        canvasSize: CGSize = CGSize(width: 1280, height: 720),
        onOpenSubtitlePanel: @escaping () -> Void,
        onToggleFullscreen: @escaping () -> Void,
        onDragChanged: ((CGPoint, CGPoint) -> Void)? = nil,
        onDragEnded: ((CGPoint, CGPoint) -> Void)? = nil,
        onResizeChanged: ((CGFloat) -> Void)? = nil,
        onResizeEnded: ((CGFloat) -> Void)? = nil
    ) {
        self.viewModel = viewModel
        self.availableWidth = availableWidth
        self.canvasSize = canvasSize
        self.onOpenSubtitlePanel = onOpenSubtitlePanel
        self.onToggleFullscreen = onToggleFullscreen
        self.onDragChanged = onDragChanged
        self.onDragEnded = onDragEnded
        self.onResizeChanged = onResizeChanged
        self.onResizeEnded = onResizeEnded
    }

    public static func density(forCanvasWidth width: CGFloat) -> TransportBarDensity {
        if width <= 0 || width >= 620 {
            return .regular
        } else if width >= 410 {
            return .compact
        } else {
            return .ultraCompact
        }
    }

    private func seekSymbolName(interval: TimeInterval, forward: Bool) -> String {
        let secs = Int(interval.rounded())
        let prefix = forward ? "goforward" : "gobackward"
        if [5, 10, 15, 30, 45, 60, 75, 90].contains(secs) {
            return "\(prefix).\(secs)"
        }
        return forward ? "goforward" : "gobackward"
    }

    public var body: some View {
        let state = viewModel.state
        let isPlaying = state.status == .playing
        let shortInterval = viewModel.preferences.shortSeekInterval
        let isFullscreen = NSApp.keyWindow?.styleMask.contains(.fullScreen) == true
        let resolvedWidth = availableWidth ?? viewModel.canvasSize.width
        let density = Self.density(forCanvasWidth: resolvedWidth)
        let buttonSize: CGFloat = density == .ultraCompact ? 24 : MVPDesignTokens.HitTarget.secondaryButtonSize
        let playSize: CGFloat = density == .ultraCompact ? 32 : 38
        let horizontalPad: CGFloat = density == .regular
            ? MVPDesignTokens.Spacing.lg
            : (density == .compact ? MVPDesignTokens.Spacing.md : MVPDesignTokens.Spacing.sm)
        let verticalPad: CGFloat = density == .ultraCompact ? 6 : 10
        let toolboxLayout = viewModel.preferences.floatingToolboxLayout

        let innerContent = VStack(spacing: density == .ultraCompact ? 4 : 7) {
            // Dedicated drag handle strip — dragging here moves the floating toolbox without touching video pan or scrubber.
            HStack(spacing: 6) {
                Spacer(minLength: 0)
                Capsule(style: .continuous)
                    .fill(Color.primary.opacity(toolboxLayout.isLocked ? 0.14 : 0.28))
                    .frame(width: 34, height: 3.5)
                if toolboxLayout.isLocked {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 8))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .frame(height: 10)
            .contentShape(Rectangle())
            .help(toolboxLayout.isLocked ? "Toolbox Position Locked (Right-click to unlock)" : "Drag to Move Playback Controls")
            .gesture(
                DragGesture(minimumDistance: 3, coordinateSpace: .named(FloatingToolboxCoordinateSpace.name))
                    .onChanged { value in
                        guard !toolboxLayout.isLocked else { return }
                        onDragChanged?(value.startLocation, value.location)
                    }
                    .onEnded { value in
                        guard !toolboxLayout.isLocked else { return }
                        onDragEnded?(value.startLocation, value.location)
                    }
            )
            .accessibilityIdentifier("player.toolboxDragHandle")

            TransportTimelineRow(clock: viewModel.playbackClock, viewModel: viewModel, density: density)

            HStack(spacing: density == .ultraCompact ? 4 : MVPDesignTokens.Spacing.sm) {
                // Zone 1: Leading Audio Cluster
                HStack(spacing: MVPDesignTokens.Spacing.xs) {
                    Button {
                        Task { await viewModel.toggleMute() }
                    } label: {
                        Image(systemName: state.isMuted || state.volume <= 0.001 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(.system(size: 13, weight: .medium))
                            .frame(width: buttonSize, height: buttonSize)
                    }
                    .buttonStyle(MVPTransportIconButtonStyle())
                    .help(viewModel.shortcutTooltip(state.isMuted ? "Unmute" : "Mute", for: .toggleMute))
                    .accessibilityIdentifier("player.muteButton")
                    .accessibilityLabel(state.isMuted ? "Unmute" : "Mute")

                    if density == .regular {
                        Slider(
                            value: Binding(
                                get: { state.volume },
                                set: { newVal in Task { await viewModel.setVolume(newVal) } }
                            ),
                            in: 0...1
                        )
                        .frame(width: 68)
                        .accessibilityIdentifier("player.volumeSlider")
                        .accessibilityLabel("Volume")
                        .accessibilityValue("\(Int((state.volume * 100).rounded())) percent")
                    }

                    if density != .ultraCompact {
                        AudioOutputMenuView(viewModel: viewModel, compact: density == .compact)
                    }
                }

                Spacer(minLength: 4)

                // Zone 2: Center Hero Transport Cluster
                HStack(spacing: density == .ultraCompact ? 2 : 6) {
                    if density == .regular {
                        Button {
                            Task { await viewModel.previousItem() }
                        } label: {
                            Image(systemName: "backward.end.fill")
                                .font(.system(size: 12, weight: .medium))
                                .frame(width: buttonSize, height: buttonSize)
                        }
                        .buttonStyle(MVPTransportIconButtonStyle())
                        .disabled(!viewModel.queue.hasPrevious)
                        .help(viewModel.shortcutTooltip("Previous Item", for: .previousMedia))
                        .accessibilityIdentifier("player.previousButton")
                        .accessibilityLabel("Previous Item")
                    }

                    Button {
                        Task { await viewModel.seekShort(forward: false) }
                    } label: {
                        Image(systemName: seekSymbolName(interval: shortInterval, forward: false))
                            .font(.system(size: 14, weight: .medium))
                            .frame(width: buttonSize, height: buttonSize)
                    }
                    .buttonStyle(MVPTransportIconButtonStyle())
                    .help(viewModel.shortcutTooltip("Seek Backward \(Int(shortInterval))s", for: .seekBackward))
                    .accessibilityIdentifier("player.seekBackwardButton")
                    .accessibilityLabel("Seek Backward \(Int(shortInterval)) Seconds")

                    Button {
                        Task { await viewModel.togglePlayPause() }
                    } label: {
                        Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                            .font(density == .ultraCompact ? .body.weight(.bold) : .title3.weight(.bold))
                            .frame(width: playSize, height: playSize)
                    }
                    .buttonStyle(MVPTransportIconButtonStyle(isProminent: true))
                    .help(viewModel.shortcutTooltip(isPlaying ? "Pause" : "Play", for: .playPause))
                    .accessibilityIdentifier("player.playPauseButton")
                    .accessibilityLabel(isPlaying ? "Pause" : "Play")

                    Button {
                        Task { await viewModel.seekShort(forward: true) }
                    } label: {
                        Image(systemName: seekSymbolName(interval: shortInterval, forward: true))
                            .font(.system(size: 14, weight: .medium))
                            .frame(width: buttonSize, height: buttonSize)
                    }
                    .buttonStyle(MVPTransportIconButtonStyle())
                    .help(viewModel.shortcutTooltip("Seek Forward \(Int(shortInterval))s", for: .seekForward))
                    .accessibilityIdentifier("player.seekForwardButton")
                    .accessibilityLabel("Seek Forward \(Int(shortInterval)) Seconds")

                    if density == .regular {
                        Button {
                            Task { await viewModel.nextItem(manual: true) }
                        } label: {
                            Image(systemName: "forward.end.fill")
                                .font(.system(size: 12, weight: .medium))
                                .frame(width: buttonSize, height: buttonSize)
                        }
                        .buttonStyle(MVPTransportIconButtonStyle())
                        .disabled(!viewModel.queue.hasNext)
                        .help(viewModel.shortcutTooltip("Next Item", for: .nextMedia))
                        .accessibilityIdentifier("player.nextButton")
                        .accessibilityLabel("Next Item")
                    }
                }

                Spacer(minLength: 4)

                // Zone 3: Trailing Speed, Quick Subtitles, Study, Shortcuts & Window
                HStack(spacing: density == .ultraCompact ? 2 : 5) {
                    if density != .ultraCompact {
                        speedMenuButton
                    }

                    if density == .regular {
                        AudioTrackMenuView(viewModel: viewModel)
                        SubtitleTrackMenuView(viewModel: viewModel, onOpenSubtitlePanel: onOpenSubtitlePanel)

                        Button {
                            withAnimation(MVPDesignTokens.Motion.interactiveSpring(reduceMotion: reduceMotion)) {
                                viewModel.toggleStudyMode()
                            }
                        } label: {
                            Image(systemName: viewModel.isStudyModePresented ? "books.vertical.fill" : "books.vertical")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(viewModel.isStudyModePresented ? Color.accentColor : .primary)
                                .frame(width: buttonSize, height: buttonSize)
                        }
                        .buttonStyle(MVPTransportIconButtonStyle(isActive: viewModel.isStudyModePresented))
                        .help(viewModel.shortcutTooltip("Study Workspace", for: .toggleStudyMode))
                        .accessibilityIdentifier("player.studyToggleButton")
                    }

                    if density != .ultraCompact {
                        Button {
                            viewModel.toggleShortcutsGuide()
                        } label: {
                            Image(systemName: "keyboard")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(viewModel.isShortcutsPresented ? Color.accentColor : .primary)
                                .frame(width: buttonSize, height: buttonSize)
                        }
                        .buttonStyle(MVPTransportIconButtonStyle(isActive: viewModel.isShortcutsPresented))
                        .help(viewModel.shortcutTooltip("Keyboard Shortcuts Guide", for: .toggleShortcutsGuide))
                        .accessibilityIdentifier("player.shortcutsGuideButton")
                        .accessibilityLabel("Keyboard Shortcuts Guide")
                    }

                    actionsMenu(density: density, buttonSize: buttonSize)

                    Button(action: onToggleFullscreen) {
                        Image(systemName: isFullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 13, weight: .medium))
                            .frame(width: buttonSize, height: buttonSize)
                    }
                    .buttonStyle(MVPTransportIconButtonStyle())
                    .help(viewModel.shortcutTooltip("Toggle Fullscreen", for: .toggleFullscreen))
                    .accessibilityIdentifier("player.fullscreenButton")
                    .accessibilityLabel(isFullscreen ? "Exit Fullscreen" : "Enter Fullscreen")
                }
                .popover(
                    isPresented: Binding(
                        get: { viewModel.isDelayPopoverPresented },
                        set: { next in
                            guard viewModel.isDelayPopoverPresented != next else { return }
                            Task { @MainActor in
                                viewModel.isDelayPopoverPresented = next
                            }
                        }
                    ),
                    arrowEdge: .top
                ) {
                    SyncDelayPopoverView(viewModel: viewModel)
                }
            }
        }
        .padding(.horizontal, horizontalPad)
        .padding(.top, 4)
        .padding(.bottom, verticalPad)
        .overlay(alignment: .leading) {
            if !toolboxLayout.isLocked {
                resizeEdgeHandle(isLeading: true)
            }
        }
        .overlay(alignment: .trailing) {
            if !toolboxLayout.isLocked {
                resizeEdgeHandle(isLeading: false)
            }
        }
        .contextMenu {
            toolboxLayoutMenuItems
        }
        .onHover { hovering in
            viewModel.setPointerHoveringControls(hovering)
        }
        .animation(MVPDesignTokens.Motion.controlsFade(reduceMotion: reduceMotion), value: state.abLoopA)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("player.transportBar.\(density.rawValue)")

        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: 10) {
                innerContent
                    .mvpGlassSurface(in: RoundedRectangle(cornerRadius: MVPDesignTokens.Radius.transport, style: .continuous), interactive: false)
            }
        } else {
            innerContent
                .mvpGlassSurface(in: RoundedRectangle(cornerRadius: MVPDesignTokens.Radius.transport, style: .continuous), interactive: false)
        }
    }

    private func resizeEdgeHandle(isLeading: Bool) -> some View {
        let isLocked = viewModel.preferences.floatingToolboxLayout.isLocked
        return Rectangle()
            .fill(Color.clear)
            .frame(width: 10)
            .contentShape(Rectangle())
            .onHover { hovering in
                guard !isLocked else { return }
                if hovering { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .gesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .named(FloatingToolboxCoordinateSpace.name))
                    .onChanged { value in
                        guard !isLocked else { return }
                        let dx = value.location.x - value.startLocation.x
                        let delta = isLeading ? -dx * 2 : dx * 2
                        onResizeChanged?(delta)
                    }
                    .onEnded { value in
                        guard !isLocked else { return }
                        let dx = value.location.x - value.startLocation.x
                        let delta = isLeading ? -dx * 2 : dx * 2
                        onResizeEnded?(delta)
                    }
            )
            .accessibilityLabel(isLeading ? "Resize Controls Left Edge" : "Resize Controls Right Edge")
    }

    private var speedMenuButton: some View {
        Menu {
            Section("Playback Speed") {
                ForEach(PlaybackSpeedPreset.presets, id: \.self) { preset in
                    Button {
                        Task { await viewModel.setPlaybackRate(preset) }
                    } label: {
                        if abs(viewModel.state.playbackRate - preset) < 0.01 {
                            Label(PlaybackSpeedPreset.format(preset), systemImage: "checkmark")
                        } else {
                            Text(PlaybackSpeedPreset.format(preset))
                        }
                    }
                }
            }
            Divider()
            Button("Increase +0.05× (])") {
                Task { await viewModel.stepPlaybackRate(delta: PlaybackSpeedPreset.fineStep) }
            }
            Button("Decrease -0.05× ([)") {
                Task { await viewModel.stepPlaybackRate(delta: -PlaybackSpeedPreset.fineStep) }
            }
            Button("Reset Speed to 1.0× (\\)") {
                Task { await viewModel.setPlaybackRate(1.0) }
            }
            Divider()
            Toggle(
                "Preserve Pitch",
                isOn: Binding(
                    get: { viewModel.state.isPitchPreserved },
                    set: { val in Task { await viewModel.setPreservePitch(val) } }
                )
            )
        } label: {
            Text(PlaybackSpeedPreset.format(viewModel.state.playbackRate))
                .font(.caption.monospacedDigit().weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.primary.opacity(0.12), in: Capsule())
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(viewModel.shortcutTooltip("Playback Speed", for: .speedIncrease))
        .accessibilityIdentifier("player.speedMenu")
        .accessibilityLabel("Playback Speed \(PlaybackSpeedPreset.format(viewModel.state.playbackRate))")
    }

    private func actionsMenu(density: TransportBarDensity, buttonSize: CGFloat) -> some View {
        Menu {
            if density != .regular {
                Section("Playback & Navigation") {
                    if density == .ultraCompact {
                        Menu("Playback Speed (\(PlaybackSpeedPreset.format(viewModel.state.playbackRate)))") {
                            ForEach(PlaybackSpeedPreset.presets, id: \.self) { preset in
                                Button(PlaybackSpeedPreset.format(preset)) {
                                    Task { await viewModel.setPlaybackRate(preset) }
                                }
                            }
                            Divider()
                            Button("Increase +0.05× (])") { Task { await viewModel.stepPlaybackRate(delta: PlaybackSpeedPreset.fineStep) } }
                            Button("Decrease -0.05× ([)") { Task { await viewModel.stepPlaybackRate(delta: -PlaybackSpeedPreset.fineStep) } }
                            Button("Reset Speed to 1.0× (\\)") { Task { await viewModel.setPlaybackRate(1.0) } }
                        }
                        Button("Keyboard Shortcuts Guide…") {
                            viewModel.toggleShortcutsGuide()
                        }
                    }

                    Button("Previous Item") {
                        Task { await viewModel.previousItem() }
                    }
                    .disabled(!viewModel.queue.hasPrevious)

                    Button("Next Item") {
                        Task { await viewModel.nextItem(manual: true) }
                    }
                    .disabled(!viewModel.queue.hasNext)
                }

                Section("Audio & Subtitles") {
                    Menu("Audio Track") {
                        Button("Audio Off") { Task { await viewModel.selectAudioTrack(nil) } }
                        ForEach(viewModel.state.audioTracks) { track in
                            Button {
                                Task { await viewModel.selectAudioTrack(track.id) }
                            } label: {
                                if track.id == viewModel.state.activeAudioTrackID {
                                    Label(track.menuLine, systemImage: "checkmark")
                                } else {
                                    Text(track.menuLine)
                                }
                            }
                        }
                    }
                    .disabled(viewModel.state.audioTracks.isEmpty)

                    Toggle("Show Subtitles (S)", isOn: Binding(
                        get: { viewModel.state.isSubtitlesVisible },
                        set: { _ in Task { await viewModel.toggleSubtitlesVisible() } }
                    ))

                    Menu("Subtitle Track") {
                        Button("Off") { Task { await viewModel.selectSubtitleTrack(nil, slot: .primary) } }
                        ForEach(viewModel.state.subtitleTracks) { track in
                            Button {
                                Task { await viewModel.selectSubtitleTrack(track.id, slot: .primary) }
                            } label: {
                                if track.id == viewModel.state.activePrimarySubtitleID {
                                    Label(track.menuLine, systemImage: "checkmark")
                                } else {
                                    Text(track.menuLine)
                                }
                            }
                        }
                        Divider()
                        Button("Load Subtitle File…", action: onOpenSubtitlePanel)
                        Button("Subtitle Studio…") { viewModel.toggleInspector(.subtitle) }
                    }
                }
            }

            Section("Studios & Sync") {
                Button("Video Studio (⌥⌘V)") { viewModel.toggleInspector(.video) }
                Button("Audio Studio (⌥⌘A)") { viewModel.toggleInspector(.audio) }
                Button("Subtitle Studio (⌥⌘S)") { viewModel.toggleInspector(.subtitle) }
                Button("Audio & Subtitle Sync Delay…") {
                    viewModel.isDelayPopoverPresented = true
                }
            }

            Menu("Smart Timeline") {
                smartTimelineMenuItems
            }

            Section("Frame Step & A–B Loop") {
                Button("Previous Frame (,)") {
                    Task { await viewModel.stepFrameBackward() }
                }
                .disabled(!viewModel.capabilities.supportsFrameStepBackward)

                Button("Next Frame (.)") {
                    Task { await viewModel.stepFrameForward() }
                }
                .disabled(!viewModel.capabilities.supportsFrameStepForward)

                Divider()
                Button("Set Point A") { Task { await viewModel.setABLoopA() } }
                Button("Set Point B") { Task { await viewModel.setABLoopB() } }
                Button("Clear A–B Loop") { Task { await viewModel.clearABLoop() } }
                    .disabled(viewModel.state.abLoopA == nil && viewModel.state.abLoopB == nil)
            }

            Section("Queue & Layout") {
                Button(viewModel.queue.repeatMode.displayTitle) { viewModel.cycleRepeatMode() }
                Toggle("Shuffle Queue", isOn: Binding(
                    get: { viewModel.queue.isShuffleEnabled },
                    set: { _ in viewModel.toggleShuffle() }
                ))
                Button(viewModel.isQueuePresented ? "Hide Queue" : "Show Queue") {
                    viewModel.toggleInspector(.queue)
                }
                Divider()
                ForEach(WindowLayoutMode.allCases) { mode in
                    Button {
                        viewModel.setLayoutMode(mode)
                    } label: {
                        if viewModel.layoutMode == mode {
                            Label(mode.displayTitle, systemImage: "checkmark")
                        } else {
                            Text(mode.displayTitle)
                        }
                    }
                }
            }

            Menu("Floating Toolbox") {
                toolboxLayoutMenuItems
            }

            Divider()

            Button("Capture Screenshot (⇧⌘S)") {
                Task { _ = await viewModel.captureUserScreenshot() }
            }
            .disabled(!viewModel.capabilities.supportsScreenshotCapture)

            Button("Playback Diagnostics…") {
                Task {
                    await viewModel.refreshDiagnostics()
                    viewModel.isDiagnosticsPresented = true
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 13, weight: .medium))
                .frame(width: buttonSize, height: buttonSize)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("More Playback, Studio & Toolbox Actions")
        .accessibilityIdentifier("player.actionsMenu")
        .accessibilityLabel("More Player Actions")
    }

    @ViewBuilder
    private var toolboxLayoutMenuItems: some View {
        Button("Dock to Bottom") {
            viewModel.dockFloatingToolboxToBottom()
        }
        .disabled(viewModel.preferences.floatingToolboxLayout.isDocked)

        Button(viewModel.preferences.floatingToolboxLayout.isLocked ? "Unlock Position & Size" : "Lock Position & Size") {
            viewModel.toggleFloatingToolboxLock()
        }

        Button("Reset Position & Size (⌥⌘0)") {
            viewModel.resetFloatingToolboxLayout()
        }
    }

    @ViewBuilder
    private var smartTimelineMenuItems: some View {
        Section("Timeline Markers") {
            Toggle(
                "Show Timeline Markers",
                isOn: Binding(
                    get: { viewModel.timelineFilter.showMarkers },
                    set: { viewModel.setTimelineShowMarkers($0) }
                )
            )
            ForEach(StudyMarkerKind.allCases) { kind in
                Toggle(
                    kind.displayTitle,
                    isOn: Binding(
                        get: { viewModel.timelineFilter.enabledKinds.contains(kind) },
                        set: { _ in viewModel.toggleTimelineMarkerKind(kind) }
                    )
                )
            }
            Button("Previous Marker (⌥[)") {
                Task { await viewModel.jumpToPreviousTimelineMarker() }
            }
            .disabled(viewModel.timelineMarkers.isEmpty)
            Button("Next Marker (⌥])") {
                Task { await viewModel.jumpToNextTimelineMarker() }
            }
            .disabled(viewModel.timelineMarkers.isEmpty)
        }

        Section("Timeline Zoom") {
            ForEach(TimelineZoomWindow.zoomPresets, id: \.self) { zoom in
                Button {
                    viewModel.setTimelineZoom(zoom)
                } label: {
                    let label = zoom == 1.0 ? "1× (Full)" : "\(Int(zoom))×"
                    if abs(viewModel.timelineZoomLevel - zoom) < 0.05 {
                        Label(label, systemImage: "checkmark")
                    } else {
                        Text(label)
                    }
                }
            }
            if viewModel.timelineZoomLevel > 1.01 {
                Button("Reset Timeline Zoom") {
                    viewModel.resetTimelineZoom()
                }
            }
        }

        Section("Thumbnails") {
            Toggle(
                "Hover Preview Thumbnails",
                isOn: Binding(
                    get: { viewModel.timelineFilter.showHoverThumbnails },
                    set: { viewModel.setShowHoverThumbnails($0) }
                )
            )
            Button("Clear Thumbnail Cache (\(viewModel.thumbnailCacheStats.formattedSize))") {
                Task { await viewModel.clearThumbnailCache() }
            }
        }
    }
}
