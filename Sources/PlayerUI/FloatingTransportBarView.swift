import DesignSystem
import Domain
import SwiftUI

public struct FloatingTransportBarView: View {
    @ObservedObject public var viewModel: PlayerViewModel
    public let onOpenSubtitlePanel: () -> Void
    public let onToggleFullscreen: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    public init(
        viewModel: PlayerViewModel,
        onOpenSubtitlePanel: @escaping () -> Void,
        onToggleFullscreen: @escaping () -> Void
    ) {
        self.viewModel = viewModel
        self.onOpenSubtitlePanel = onOpenSubtitlePanel
        self.onToggleFullscreen = onToggleFullscreen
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

        let content = VStack(spacing: MVPDesignTokens.Spacing.sm) {
            HStack(spacing: MVPDesignTokens.Spacing.sm + 2) {
                Text(TimecodeFormatter.format(state.currentTime))
                    .font(MVPDesignTokens.Typography.timecode)
                    .foregroundStyle(.primary)
                    .frame(minWidth: 50, alignment: .trailing)
                    .accessibilityIdentifier("player.elapsedTime")

                TimelineScrubberView(
                    currentTime: state.currentTime,
                    duration: state.duration,
                    bufferedTime: state.bufferedTime,
                    abLoopA: state.abLoopA,
                    abLoopB: state.abLoopB,
                    onScrubbingChanged: { viewModel.setScrubbing($0) },
                    onSeek: { target in
                        Task { await viewModel.seek(to: target, mode: .exact) }
                    }
                )

                Button {
                    viewModel.updatePreferences { $0.showRemainingTime.toggle() }
                } label: {
                    let text = viewModel.preferences.showRemainingTime
                        ? TimecodeFormatter.remaining(current: state.currentTime, duration: state.duration)
                        : TimecodeFormatter.format(state.duration)
                    Text(text)
                        .font(MVPDesignTokens.Typography.timecode)
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 58, alignment: .leading)
                }
                .buttonStyle(.plain)
                .help(viewModel.preferences.showRemainingTime ? "Show Total Duration" : "Show Remaining Time")
                .accessibilityIdentifier("player.remainingTimeToggle")
                .accessibilityLabel(viewModel.preferences.showRemainingTime ? "Remaining Time" : "Total Duration")
            }

            HStack(spacing: MVPDesignTokens.Spacing.sm) {
                // Primary Transport Group
                HStack(spacing: MVPDesignTokens.Spacing.xs) {
                    Button {
                        Task { await viewModel.previousItem() }
                    } label: {
                        Image(systemName: "backward.end.fill")
                            .frame(width: MVPDesignTokens.HitTarget.secondaryButtonSize, height: MVPDesignTokens.HitTarget.secondaryButtonSize)
                    }
                    .buttonStyle(.plain)
                    .disabled(!viewModel.queue.hasPrevious)
                    .help("Previous Item")
                    .accessibilityIdentifier("player.previousButton")
                    .accessibilityLabel("Previous Item")

                    Button {
                        Task { await viewModel.seekShort(forward: false) }
                    } label: {
                        Image(systemName: seekSymbolName(interval: shortInterval, forward: false))
                            .frame(width: MVPDesignTokens.HitTarget.secondaryButtonSize, height: MVPDesignTokens.HitTarget.secondaryButtonSize)
                    }
                    .buttonStyle(.plain)
                    .help("Seek Backward \(Int(shortInterval)) Seconds (←)")
                    .accessibilityIdentifier("player.seekBackwardButton")
                    .accessibilityLabel("Seek Backward \(Int(shortInterval)) Seconds")

                    Button {
                        Task { await viewModel.togglePlayPause() }
                    } label: {
                        Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                            .font(.title3.weight(.semibold))
                            .frame(width: MVPDesignTokens.HitTarget.playPauseSize, height: MVPDesignTokens.HitTarget.playPauseSize)
                    }
                    .buttonStyle(.plain)
                    .help(isPlaying ? "Pause (Space)" : "Play (Space)")
                    .accessibilityIdentifier("player.playPauseButton")
                    .accessibilityLabel(isPlaying ? "Pause" : "Play")

                    Button {
                        Task { await viewModel.seekShort(forward: true) }
                    } label: {
                        Image(systemName: seekSymbolName(interval: shortInterval, forward: true))
                            .frame(width: MVPDesignTokens.HitTarget.secondaryButtonSize, height: MVPDesignTokens.HitTarget.secondaryButtonSize)
                    }
                    .buttonStyle(.plain)
                    .help("Seek Forward \(Int(shortInterval)) Seconds (→)")
                    .accessibilityIdentifier("player.seekForwardButton")
                    .accessibilityLabel("Seek Forward \(Int(shortInterval)) Seconds")

                    Button {
                        Task { await viewModel.nextItem(manual: true) }
                    } label: {
                        Image(systemName: "forward.end.fill")
                            .frame(width: MVPDesignTokens.HitTarget.secondaryButtonSize, height: MVPDesignTokens.HitTarget.secondaryButtonSize)
                    }
                    .buttonStyle(.plain)
                    .disabled(!viewModel.queue.hasNext)
                    .help("Next Item")
                    .accessibilityIdentifier("player.nextButton")
                    .accessibilityLabel("Next Item")
                }

                Divider().frame(height: 16)

                // Volume Cluster
                HStack(spacing: MVPDesignTokens.Spacing.xs) {
                    Button {
                        Task { await viewModel.toggleMute() }
                    } label: {
                        Image(systemName: state.isMuted || state.volume <= 0.001 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .frame(width: MVPDesignTokens.HitTarget.secondaryButtonSize, height: MVPDesignTokens.HitTarget.secondaryButtonSize)
                    }
                    .buttonStyle(.plain)
                    .help(state.isMuted ? "Unmute (M)" : "Mute (M)")
                    .accessibilityIdentifier("player.muteButton")
                    .accessibilityLabel(state.isMuted ? "Unmute" : "Mute")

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

                Spacer(minLength: MVPDesignTokens.Spacing.xs)

                // Speed, Tracks, Actions & Fullscreen Cluster
                HStack(spacing: MVPDesignTokens.Spacing.xs) {
                    speedMenuButton
                    audioTrackMenu
                    subtitleToggleButton
                    subtitleTrackMenu
                    actionsMenu

                    Button(action: onToggleFullscreen) {
                        Image(systemName: isFullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                            .frame(width: MVPDesignTokens.HitTarget.secondaryButtonSize, height: MVPDesignTokens.HitTarget.secondaryButtonSize)
                    }
                    .buttonStyle(.plain)
                    .help("Toggle Fullscreen (F)")
                    .accessibilityIdentifier("player.fullscreenButton")
                    .accessibilityLabel(isFullscreen ? "Exit Fullscreen" : "Enter Fullscreen")
                }
            }
        }
        .padding(.horizontal, MVPDesignTokens.Spacing.lg)
        .padding(.vertical, MVPDesignTokens.Spacing.md)
        .frame(maxWidth: 780)
        .onHover { hovering in
            viewModel.setPointerHoveringControls(hovering)
        }
        .animation(MVPDesignTokens.Motion.controlsFade(reduceMotion: reduceMotion), value: state.abLoopA)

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
        Menu {
            Button {
                Task { await viewModel.selectAudioTrack(nil) }
            } label: {
                if viewModel.state.activeAudioTrackID == nil {
                    Label("Disable Audio", systemImage: "checkmark")
                } else {
                    Text("Disable Audio")
                }
            }
            if !viewModel.state.audioTracks.isEmpty {
                Divider()
                ForEach(viewModel.state.audioTracks) { track in
                    Button {
                        Task { await viewModel.selectAudioTrack(track.id) }
                    } label: {
                        if track.id == viewModel.state.activeAudioTrackID {
                            Label(track.displayName, systemImage: "checkmark")
                        } else {
                            Text(track.displayName)
                        }
                    }
                }
            }
        } label: {
            Image(systemName: "waveform")
                .frame(width: MVPDesignTokens.HitTarget.secondaryButtonSize, height: MVPDesignTokens.HitTarget.secondaryButtonSize)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .disabled(viewModel.state.audioTracks.isEmpty)
        .help(viewModel.state.audioTracks.isEmpty ? "No Audio Tracks Available" : "Select Audio Track")
        .accessibilityIdentifier("player.audioTrackMenu")
        .accessibilityLabel("Audio Tracks")
    }

    private var subtitleToggleButton: some View {
        Button {
            Task { await viewModel.toggleSubtitlesVisible() }
        } label: {
            Image(systemName: viewModel.state.isSubtitlesVisible ? "captions.bubble.fill" : "captions.bubble")
                .frame(width: MVPDesignTokens.HitTarget.secondaryButtonSize, height: MVPDesignTokens.HitTarget.secondaryButtonSize)
        }
        .buttonStyle(.plain)
        .help("Toggle Subtitles (S)")
        .accessibilityIdentifier("player.subtitleVisibilityToggle")
        .accessibilityLabel(viewModel.state.isSubtitlesVisible ? "Hide Subtitles" : "Show Subtitles")
    }

    private var subtitleTrackMenu: some View {
        Menu {
            Toggle(
                "Show Subtitles (S)",
                isOn: Binding(
                    get: { viewModel.state.isSubtitlesVisible },
                    set: { _ in Task { await viewModel.toggleSubtitlesVisible() } }
                )
            )
            Section("Primary Subtitle") {
                Button("Off") {
                    Task { await viewModel.selectSubtitleTrack(nil, slot: .primary) }
                }
                ForEach(viewModel.state.subtitleTracks) { track in
                    Button {
                        Task { await viewModel.selectSubtitleTrack(track.id, slot: .primary) }
                    } label: {
                        if track.id == viewModel.state.activePrimarySubtitleID {
                            Label(track.displayName, systemImage: "checkmark")
                        } else {
                            Text(track.displayName)
                        }
                    }
                }
            }
            if viewModel.capabilities.supportsDualSubtitles {
                Section("Secondary Subtitle") {
                    Button("Off") {
                        Task { await viewModel.selectSubtitleTrack(nil, slot: .secondary) }
                    }
                    ForEach(viewModel.state.subtitleTracks) { track in
                        Button {
                            Task { await viewModel.selectSubtitleTrack(track.id, slot: .secondary) }
                        } label: {
                            if track.id == viewModel.state.activeSecondarySubtitleID {
                                Label(track.displayName, systemImage: "checkmark")
                            } else {
                                Text(track.displayName)
                            }
                        }
                    }
                }
            }
            Divider()
            Button("Load External Subtitle…", action: onOpenSubtitlePanel)
        } label: {
            Image(systemName: "text.bubble")
                .frame(width: MVPDesignTokens.HitTarget.secondaryButtonSize, height: MVPDesignTokens.HitTarget.secondaryButtonSize)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Subtitle Tracks & External Subtitles")
        .accessibilityIdentifier("player.subtitleTrackMenu")
        .accessibilityLabel("Subtitle Tracks")
    }

    private var actionsMenu: some View {
        Menu {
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
        } label: {
            Image(systemName: "ellipsis.circle")
                .frame(width: MVPDesignTokens.HitTarget.secondaryButtonSize, height: MVPDesignTokens.HitTarget.secondaryButtonSize)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("More Player Actions")
        .accessibilityIdentifier("player.actionsMenu")
        .accessibilityLabel("More Player Actions")
    }
}
