import AppKit
import DesignSystem
import Domain
import SwiftUI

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
            Button("Adjust Subtitle Delay… (\(SyncDelay.format(state.subtitleDelay)))") {
                viewModel.isDelayPopoverPresented = true
            }
            .accessibilityIdentifier("player.subtitleDelayMenu")
            Divider()
            Button("Reset Audio & Subtitle Settings for This Video") {
                Task { await viewModel.resetTrackSettingsToDefault() }
            }
        } label: {
            Image(systemName: "text.bubble")
                .frame(width: MVPDesignTokens.HitTarget.secondaryButtonSize, height: MVPDesignTokens.HitTarget.secondaryButtonSize)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(subtitleMenuHelp)
        .accessibilityIdentifier("player.subtitleTrackMenu")
        .accessibilityLabel("Subtitle Tracks and Delay")
    }

    private var subtitleMenuHelp: String {
        var parts = ["Subtitle Track, Files & Delay"]
        if let src = viewModel.subtitleSourceDescription { parts.append(src) }
        if viewModel.state.subtitleDelay != 0 { parts.append("Delay \(SyncDelay.format(viewModel.state.subtitleDelay))") }
        return parts.joined(separator: " · ")
    }
}
