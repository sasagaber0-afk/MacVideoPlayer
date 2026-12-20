import AppKit
import DesignSystem
import Domain
import SwiftUI

public struct AudioOutputMenuView: View {
    @ObservedObject var viewModel: PlayerViewModel
    public var compact: Bool

    public init(viewModel: PlayerViewModel, compact: Bool = false) {
        self.viewModel = viewModel
        self.compact = compact
    }

    private var activeSymbol: String {
        let activeID = viewModel.activeAudioOutputDeviceID
        if activeID == "auto" || activeID.isEmpty {
            return "airplayaudio"
        }
        let activeName = viewModel.audioOutputDevices.first(where: { $0.id == activeID })?.displayName.lowercased() ?? ""
        if activeName.contains("speaker") {
            return "speaker.wave.2"
        }
        return "headphones"
    }

    public var body: some View {
        let devices = viewModel.audioOutputDevices.isEmpty
            ? [AudioOutputDevice(id: "auto", displayName: "System Default (Auto)", backend: "auto", isAuto: true)]
            : viewModel.audioOutputDevices
        Menu {
            Section("Audio Output") {
                ForEach(devices) { device in
                    Button {
                        Task { await viewModel.selectAudioOutputDevice(device.id) }
                    } label: {
                        if device.id == viewModel.activeAudioOutputDeviceID {
                            Label(device.displayName, systemImage: "checkmark")
                        } else {
                            Text(device.displayName)
                        }
                    }
                }
            }
            Divider()
            Button("Refresh Audio Devices") {
                Task { await viewModel.refreshAudioOutputDevices() }
            }
            Button("Open Audio Studio…") {
                viewModel.toggleInspector(.audio)
            }
        } label: {
            Image(systemName: activeSymbol)
                .font(.system(size: compact ? 12.5 : 13.5, weight: .medium))
                .frame(width: MVPDesignTokens.HitTarget.secondaryButtonSize, height: MVPDesignTokens.HitTarget.secondaryButtonSize)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .onAppear {
            if viewModel.audioOutputDevices.isEmpty {
                Task { await viewModel.refreshAudioOutputDevices() }
            }
        }
        .help("Switch Audio Output (Speakers / AirPods / Headphones)")
        .accessibilityIdentifier("player.audioOutputMenu")
        .accessibilityLabel("Audio Output Device")
    }
}

public struct AudioTrackMenuView: View {
    @ObservedObject var viewModel: PlayerViewModel

    public init(viewModel: PlayerViewModel) { self.viewModel = viewModel }

    public var body: some View {
        let state = viewModel.state
        Menu {
            Section("Audio Track") {
                Button {
                    Task { await viewModel.selectAudioTrack(nil) }
                } label: {
                    if state.activeAudioTrackID == nil { Label("Audio Off", systemImage: "checkmark") } else { Text("Audio Off") }
                }
                ForEach(state.audioTracks) { track in
                    Button {
                        Task { await viewModel.selectAudioTrack(track.id) }
                    } label: {
                        if track.id == state.activeAudioTrackID {
                            Label(track.menuLine, systemImage: "checkmark")
                        } else {
                            Text(track.menuLine)
                        }
                    }
                }
            }
            Divider()
            Button("Adjust Audio Delay… (\(SyncDelay.format(state.audioDelay)))") {
                viewModel.isDelayPopoverPresented = true
            }
            .accessibilityIdentifier("player.audioDelayMenu")
            Divider()
            Button("Reset Audio & Subtitle Settings for This Video") {
                Task { await viewModel.resetTrackSettingsToDefault() }
            }
        } label: {
            Image(systemName: state.audioDelay == 0 ? "waveform" : "waveform.badge.magnifyingglass")
                .frame(width: MVPDesignTokens.HitTarget.secondaryButtonSize, height: MVPDesignTokens.HitTarget.secondaryButtonSize)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .disabled(state.audioTracks.isEmpty)
        .help(state.audioTracks.isEmpty ? "No Audio Tracks Available" : "Audio Track & Delay")
        .accessibilityIdentifier("player.audioTrackMenu")
        .accessibilityLabel("Audio Tracks and Delay")
    }
}

public struct SubtitleTrackMenuView: View {
    @ObservedObject var viewModel: PlayerViewModel
    let onOpenSubtitlePanel: () -> Void

    public init(viewModel: PlayerViewModel, onOpenSubtitlePanel: @escaping () -> Void) {
        self.viewModel = viewModel
        self.onOpenSubtitlePanel = onOpenSubtitlePanel
    }

    public var body: some View {
        let state = viewModel.state
        Menu {
            Toggle("Show Subtitles (S)", isOn: Binding(
                get: { state.isSubtitlesVisible },
                set: { _ in Task { await viewModel.toggleSubtitlesVisible() } }
            ))
            if let source = viewModel.subtitleSourceDescription {
                Text(source)
            }
            Section("Subtitle Track") {
                Button {
                    Task { await viewModel.selectSubtitleTrack(nil, slot: .primary) }
                } label: {
                    if state.activePrimarySubtitleID == nil { Label("Off", systemImage: "checkmark") } else { Text("Off") }
                }
                ForEach(state.subtitleTracks) { track in
                    Button {
                        Task { await viewModel.selectSubtitleTrack(track.id, slot: .primary) }
                    } label: {
                        if track.id == state.activePrimarySubtitleID {
                            Label(track.menuLine, systemImage: "checkmark")
                        } else {
                            Text(track.menuLine)
                        }
                    }
                }
            }
            if !viewModel.sidecarCandidates.isEmpty {
                Section("Files Next to This Video") {
                    ForEach(viewModel.sidecarCandidates) { candidate in
                        Button("Load \(candidate.displayName)") {
                            Task { await viewModel.loadSidecarCandidate(candidate) }
                        }
                    }
                }
            }
            if viewModel.capabilities.supportsDualSubtitles, state.subtitleTracks.count > 1 {
                Menu("Secondary Subtitle") {
                    Button("Off") { Task { await viewModel.selectSubtitleTrack(nil, slot: .secondary) } }
                    ForEach(state.subtitleTracks) { track in
                        Button {
                            Task { await viewModel.selectSubtitleTrack(track.id, slot: .secondary) }
                        } label: {
                            if track.id == state.activeSecondarySubtitleID {
                                Label(track.menuLine, systemImage: "checkmark")
                            } else {
                                Text(track.menuLine)
                            }
                        }
                    }
                }
            }
            Divider()
            Button("Load Subtitle File…", action: onOpenSubtitlePanel)
            Button("Unload External Subtitle") { Task { await viewModel.unloadExternalSubtitle() } }
                .disabled(!viewModel.hasLoadedExternalSubtitle)
            Divider()
            Button("Subtitle Studio…") {
                viewModel.isSubtitleStudioPresented = true
            }
            .accessibilityIdentifier("player.openSubtitleStudio")
            Divider()
            Button("Reset Subtitle Track Selection") {
                Task { await viewModel.resetTrackSettingsToDefault() }
            }
        } label: {
            Image(systemName: (state.isSubtitlesVisible && state.activePrimarySubtitleID != nil) ? "captions.bubble.fill" : "captions.bubble")
                .frame(width: MVPDesignTokens.HitTarget.secondaryButtonSize, height: MVPDesignTokens.HitTarget.secondaryButtonSize)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(subtitleMenuHelp)
        .accessibilityIdentifier("player.subtitleTrackMenu")
        .accessibilityLabel("Subtitles")
    }

    private var subtitleMenuHelp: String {
        var parts = [viewModel.shortcutTooltip("Subtitles", for: .toggleSubtitles)]
        if let src = viewModel.subtitleSourceDescription { parts.append(src) }
        return parts.joined(separator: " · ")
    }
}
