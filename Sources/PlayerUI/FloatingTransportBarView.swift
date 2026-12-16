import DesignSystem
import Domain
import SwiftUI

public enum TransportBarDensity: String, Sendable, Equatable {
    case regular
    case compact
    case ultraCompact
}

private struct MVPTransportIconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.65 : 1.0)
            .scaleEffect(configuration.isPressed ? 0.92 : 1.0)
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
                .frame(minWidth: density == .ultraCompact ? 40 : 50, alignment: .trailing)
                .accessibilityIdentifier("player.elapsedTime")

            TimelineScrubberView(
                currentTime: clock.currentTime,
                duration: clock.duration,
                bufferedTime: clock.bufferedTime,
                abLoopA: viewModel.timelineFilter.showABLoopRange ? state.abLoopA : nil,
                abLoopB: viewModel.timelineFilter.showABLoopRange ? state.abLoopB : nil,
                markers: viewModel.timelineMarkers,
                zoomWindow: viewModel.timelineZoomWindow,
                hoverThumbnail: viewModel.hoverPreviewThumbnail,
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
                    .frame(minWidth: density == .ultraCompact ? 44 : 58, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(viewModel.preferences.showRemainingTime ? "Show Total Duration" : "Show Remaining Time")
            .accessibilityIdentifier("player.remainingTimeToggle")
            .accessibilityLabel(viewModel.preferences.showRemainingTime ? "Remaining Time" : "Total Duration")
        }
    }
}

public struct FloatingTransportBarView: View {
    @ObservedObject public var viewModel: PlayerViewModel
    public let availableWidth: CGFloat?
    public let onOpenSubtitlePanel: () -> Void
    public let onToggleFullscreen: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    public init(
        viewModel: PlayerViewModel,
        availableWidth: CGFloat? = nil,
        onOpenSubtitlePanel: @escaping () -> Void,
        onToggleFullscreen: @escaping () -> Void
    ) {
        self.viewModel = viewModel
        self.availableWidth = availableWidth
        self.onOpenSubtitlePanel = onOpenSubtitlePanel
        self.onToggleFullscreen = onToggleFullscreen
    }

    public static func density(forCanvasWidth width: CGFloat) -> TransportBarDensity {
        if width <= 0 || width >= 640 {
            return .regular
        } else if width >= 380 {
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
        let playSize: CGFloat = density == .ultraCompact ? 30 : MVPDesignTokens.HitTarget.playPauseSize
        let horizontalPad: CGFloat = density == .regular
            ? MVPDesignTokens.Spacing.lg
            : (density == .compact ? MVPDesignTokens.Spacing.md : MVPDesignTokens.Spacing.sm)
        let verticalPad: CGFloat = density == .ultraCompact ? MVPDesignTokens.Spacing.sm : MVPDesignTokens.Spacing.md
        let rowSpacing: CGFloat = density == .ultraCompact ? MVPDesignTokens.Spacing.xs : MVPDesignTokens.Spacing.sm

        let content = VStack(spacing: density == .ultraCompact ? MVPDesignTokens.Spacing.xs : MVPDesignTokens.Spacing.sm) {
            TransportTimelineRow(clock: viewModel.playbackClock, viewModel: viewModel, density: density)

            HStack(spacing: rowSpacing) {
                // Primary Transport Group
                HStack(spacing: density == .ultraCompact ? 2 : MVPDesignTokens.Spacing.xs) {
                    if density == .regular {
                        Button {
                            Task { await viewModel.previousItem() }
                        } label: {
                            Image(systemName: "backward.end.fill")
                                .frame(width: buttonSize, height: buttonSize)
                        }
                        .buttonStyle(MVPTransportIconButtonStyle())
                        .disabled(!viewModel.queue.hasPrevious)
                        .help("Previous Item")
                        .accessibilityIdentifier("player.previousButton")
                        .accessibilityLabel("Previous Item")
                    }

                    Button {
                        Task { await viewModel.seekShort(forward: false) }
                    } label: {
                        Image(systemName: seekSymbolName(interval: shortInterval, forward: false))
                            .frame(width: buttonSize, height: buttonSize)
                    }
                    .buttonStyle(MVPTransportIconButtonStyle())
                    .help("Seek Backward \(Int(shortInterval)) Seconds (←)")
                    .accessibilityIdentifier("player.seekBackwardButton")
                    .accessibilityLabel("Seek Backward \(Int(shortInterval)) Seconds")

                    Button {
                        Task { await viewModel.togglePlayPause() }
                    } label: {
                        Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                            .font(density == .ultraCompact ? .body.weight(.semibold) : .title3.weight(.semibold))
                            .frame(width: playSize, height: playSize)
                    }
                    .buttonStyle(MVPTransportIconButtonStyle())
                    .help(isPlaying ? "Pause (Space)" : "Play (Space)")
                    .accessibilityIdentifier("player.playPauseButton")
                    .accessibilityLabel(isPlaying ? "Pause" : "Play")

                    Button {
                        Task { await viewModel.seekShort(forward: true) }
                    } label: {
                        Image(systemName: seekSymbolName(interval: shortInterval, forward: true))
                            .frame(width: buttonSize, height: buttonSize)
                    }
                    .buttonStyle(MVPTransportIconButtonStyle())
                    .help("Seek Forward \(Int(shortInterval)) Seconds (→)")
                    .accessibilityIdentifier("player.seekForwardButton")
                    .accessibilityLabel("Seek Forward \(Int(shortInterval)) Seconds")

                    if density == .regular {
                        Button {
                            Task { await viewModel.nextItem(manual: true) }
                        } label: {
                            Image(systemName: "forward.end.fill")
                                .frame(width: buttonSize, height: buttonSize)
                        }
                        .buttonStyle(MVPTransportIconButtonStyle())
                        .disabled(!viewModel.queue.hasNext)
                        .help("Next Item")
                        .accessibilityIdentifier("player.nextButton")
                        .accessibilityLabel("Next Item")
                    }
                }

                if density != .ultraCompact {
                    Divider().frame(height: 16)
                }

                // Volume Cluster
                HStack(spacing: MVPDesignTokens.Spacing.xs) {
                    Button {
                        Task { await viewModel.toggleMute() }
                    } label: {
                        Image(systemName: state.isMuted || state.volume <= 0.001 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .frame(width: buttonSize, height: buttonSize)
                    }
                    .buttonStyle(MVPTransportIconButtonStyle())
                    .help(state.isMuted ? "Unmute (M)" : "Mute (M)")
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
                        .frame(width: 72)
                        .accessibilityIdentifier("player.volumeSlider")
                        .accessibilityLabel("Volume")
                        .accessibilityValue("\(Int((state.volume * 100).rounded())) percent")
                    }
                }

                Spacer(minLength: density == .ultraCompact ? 2 : MVPDesignTokens.Spacing.xs)

                // Speed, Tracks, Actions & Fullscreen Cluster (adapts cleanly without clipping or dropping the Delay popover anchor)
                HStack(spacing: density == .ultraCompact ? 2 : MVPDesignTokens.Spacing.xs) {
                    if density != .ultraCompact {
                        speedMenuButton
                    }

                    if density == .regular {
                        audioTrackMenu
                        subtitleToggleButton
                        subtitleTrackMenu
                        timelineMenuButton(buttonSize: buttonSize)
                    }

                    if density != .ultraCompact {
                        delayPopoverButton(buttonSize: buttonSize)
                    }

                    actionsMenu(density: density, buttonSize: buttonSize)

                    Button(action: onToggleFullscreen) {
                        Image(systemName: isFullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                            .frame(width: buttonSize, height: buttonSize)
                    }
                    .buttonStyle(MVPTransportIconButtonStyle())
                    .help("Toggle Fullscreen (F)")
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
        .padding(.vertical, verticalPad)
        .frame(maxWidth: 780)
        .onHover { hovering in
            viewModel.setPointerHoveringControls(hovering)
        }
        .animation(MVPDesignTokens.Motion.controlsFade(reduceMotion: reduceMotion), value: state.abLoopA)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("player.transportBar.\(density.rawValue)")

        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: 10) {
                content
                    .mvpGlassSurface(in: RoundedRectangle(cornerRadius: MVPDesignTokens.Radius.transport, style: .continuous), interactive: false)
            }
        } else {
            content
                .mvpGlassSurface(in: RoundedRectangle(cornerRadius: MVPDesignTokens.Radius.transport, style: .continuous), interactive: false)
        }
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
        .help("Playback Speed ([ / ] / \\)")
        .accessibilityIdentifier("player.speedMenu")
        .accessibilityLabel("Playback Speed \(PlaybackSpeedPreset.format(viewModel.state.playbackRate))")
    }

    private var audioTrackMenu: some View {
        AudioTrackMenuView(viewModel: viewModel)
    }

    private var subtitleToggleButton: some View {
        Button {
            Task { await viewModel.toggleSubtitlesVisible() }
        } label: {
            Image(systemName: viewModel.state.isSubtitlesVisible ? "captions.bubble.fill" : "captions.bubble")
                .frame(width: MVPDesignTokens.HitTarget.secondaryButtonSize, height: MVPDesignTokens.HitTarget.secondaryButtonSize)
        }
        .buttonStyle(MVPTransportIconButtonStyle())
        .help("Toggle Subtitles (S)")
        .accessibilityIdentifier("player.subtitleVisibilityToggle")
        .accessibilityLabel(viewModel.state.isSubtitlesVisible ? "Hide Subtitles" : "Show Subtitles")
    }

    private var subtitleTrackMenu: some View {
        SubtitleTrackMenuView(viewModel: viewModel, onOpenSubtitlePanel: onOpenSubtitlePanel)
    }

    private func delayPopoverButton(buttonSize: CGFloat) -> some View {
        let hasDelay = viewModel.state.audioDelay != 0 || viewModel.state.subtitleDelay != 0
        return Button {
            viewModel.isDelayPopoverPresented.toggle()
        } label: {
            Image(systemName: hasDelay ? "timer.circle.fill" : "timer")
                .frame(width: buttonSize, height: buttonSize)
        }
        .buttonStyle(MVPTransportIconButtonStyle())
        .help("Audio & Subtitle Sync Delay")
        .accessibilityIdentifier("player.delayButton")
        .accessibilityLabel("Audio and Subtitle Delay")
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
                        Button("Audio & Subtitle Sync Delay…") {
                            viewModel.isDelayPopoverPresented = true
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

                    Button("Volume Up (+5%)") {
                        Task { await viewModel.setVolume(min(1.0, viewModel.state.volume + 0.05)) }
                    }
                    Button("Volume Down (-5%)") {
                        Task { await viewModel.setVolume(max(0.0, viewModel.state.volume - 0.05)) }
                    }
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
                        Button("Subtitle Studio…") { viewModel.isSubtitleStudioPresented = true }
                    }
                }
            }

            Section("Frame Step") {
                Button("Previous Frame (,)") {
                    Task { await viewModel.stepFrameBackward() }
                }
                .disabled(!viewModel.capabilities.supportsFrameStepBackward)

                Button("Next Frame (.)") {
                    Task { await viewModel.stepFrameForward() }
                }
                .disabled(!viewModel.capabilities.supportsFrameStepForward)
            }

            Section("A–B Loop") {
                Button("Set Point A") {
                    Task { await viewModel.setABLoopA() }
                }
                Button("Set Point B") {
                    Task { await viewModel.setABLoopB() }
                }
                Button("Clear A–B Loop") {
                    Task { await viewModel.clearABLoop() }
                }
                .disabled(viewModel.state.abLoopA == nil && viewModel.state.abLoopB == nil)
            }

            Section("Queue & Modes") {
                Button(viewModel.queue.repeatMode.displayTitle) {
                    viewModel.cycleRepeatMode()
                }
                Toggle(
                    "Shuffle Queue",
                    isOn: Binding(
                        get: { viewModel.queue.isShuffleEnabled },
                        set: { _ in viewModel.toggleShuffle() }
                    )
                )
                Button(viewModel.isQueuePresented ? "Hide Queue" : "Show Queue") {
                    viewModel.isQueuePresented.toggle()
                }
            }

            Section("Layout") {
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

            if density != .regular {
                Menu("Smart Timeline") {
                    smartTimelineMenuItems
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .frame(width: buttonSize, height: buttonSize)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(density == .regular ? "More Player Actions" : "More Playback, Audio & Subtitle Controls")
        .accessibilityIdentifier("player.actionsMenu")
        .accessibilityLabel(density == .regular ? "More Player Actions" : "More Player and Track Controls")
    }

    private func timelineMenuButton(buttonSize: CGFloat) -> some View {
        Menu {
            smartTimelineMenuItems
        } label: {
            Image(systemName: viewModel.timelineZoomLevel > 1.01 ? "timeline.selection" : "slider.horizontal.below.rectangle")
                .foregroundStyle(viewModel.timelineZoomLevel > 1.01 ? Color.accentColor : .primary)
                .frame(width: buttonSize, height: buttonSize)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Smart Timeline & Markers")
        .accessibilityIdentifier("player.timelineMenu")
        .accessibilityLabel("Smart Timeline")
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
