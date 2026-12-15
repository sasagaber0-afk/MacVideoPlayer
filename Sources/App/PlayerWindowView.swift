import AppKit
import Domain
import Foundation
import Playback
import SwiftUI
import UniformTypeIdentifiers

struct VideoSurfaceContainerView: NSViewRepresentable {
    let renderHost: any VideoRenderHost

    func makeNSView(context: Context) -> NSView {
        let host = renderHost.hostView
        host.translatesAutoresizingMaskIntoConstraints = true
        host.autoresizingMask = [.width, .height]
        return host
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        nsView.needsLayout = true
    }
}

struct PlayerWindowView: View {
    @ObservedObject var viewModel: PlayerViewModel
    let onOpenFilePanel: () -> Void
    let onOpenSubtitlePanel: () -> Void

    @State private var renderHost: (any VideoRenderHost)?
    @State private var isDropTargeted = false
    @State private var scrubPosition: Double?

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.ignoresSafeArea()

            if let renderHost {
                VideoSurfaceContainerView(renderHost: renderHost)
                    .ignoresSafeArea()
            }

            if viewModel.state.media == nil {
                emptyStateView
            }

            if let errorMessage = viewModel.lastErrorBanner {
                errorOverlay(message: errorMessage)
                    .padding(.bottom, 92)
                    .padding(.horizontal, 24)
            }

            if viewModel.state.media != nil {
                transportControlsBar
                    .padding(.horizontal, 20)
                    .padding(.bottom, 18)
            }

            if isDropTargeted {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(Color.accentColor, lineWidth: 3)
                    .background(Color.accentColor.opacity(0.10))
                    .padding(12)
            }
        }
        .frame(minWidth: 760, minHeight: 480)
        .task {
            if renderHost == nil {
                renderHost = await viewModel.ensureSessionStarted()
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDroppedProviders(providers)
        }
        .sheet(isPresented: $viewModel.isDiagnosticsPresented) {
            DiagnosticsSheetView(viewModel: viewModel)
        }
        .toolbar {
            ToolbarItemGroup(placement: .automatic) {
                Button(action: onOpenFilePanel) {
                    Label("Open Media", systemImage: "folder")
                }
                .accessibilityIdentifier("toolbar.openMedia")

                Button(action: onOpenSubtitlePanel) {
                    Label("Load Subtitle", systemImage: "captions.bubble")
                }
                .disabled(viewModel.state.media == nil)
                .accessibilityIdentifier("toolbar.loadSubtitle")

                Button {
                    Task {
                        await viewModel.refreshDiagnostics()
                        viewModel.isDiagnosticsPresented = true
                    }
                } label: {
                    Label("Diagnostics", systemImage: "waveform.path.ecg")
                }
                .accessibilityIdentifier("toolbar.diagnostics")
            }
        }
    }

    private var emptyStateView: some View {
        VStack(spacing: 14) {
            Image(systemName: "play.rectangle.on.rectangle")
                .font(.system(size: 46, weight: .light))
                .foregroundStyle(.secondary)
            Text("MacVideoPlayer")
                .font(.title2.weight(.semibold))
            Text("Open a video file (⌘O) or drop media and subtitle files here.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Open Video…", action: onOpenFilePanel)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut("o", modifiers: .command)
                .accessibilityIdentifier("empty.openVideoButton")
        }
        .padding(32)
    }

    private func errorOverlay(message: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
            Text(message)
                .font(.callout)
                .lineLimit(2)
            Spacer()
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
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder
    private var transportControlsBar: some View {
        let duration = max(1.0, viewModel.state.duration)
        let displayedTime = scrubPosition ?? viewModel.state.currentTime
        let isPlaying = viewModel.state.status == .playing

        let controls = VStack(spacing: 8) {
            HStack(spacing: 10) {
                Text(TimecodeFormatter.format(displayedTime))
                    .font(.caption.monospacedDigit())
                    .frame(minWidth: 52, alignment: .trailing)

                Slider(
                    value: Binding(
                        get: { scrubPosition ?? viewModel.state.currentTime },
                        set: { scrubPosition = $0 }
                    ),
                    in: 0...duration,
                    onEditingChanged: { editing in
                        if !editing, let target = scrubPosition {
                            scrubPosition = nil
                            Task { await viewModel.seek(to: target, mode: .exact) }
                        }
                    }
                )
                .accessibilityIdentifier("player.timelineSlider")
                .accessibilityLabel("Playback Timeline")

                Text(TimecodeFormatter.remaining(current: displayedTime, duration: viewModel.state.duration))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 58, alignment: .leading)
            }

            HStack(spacing: 12) {
                Button {
                    Task { await viewModel.togglePlayPause() }
                } label: {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("player.playPauseButton")
                .accessibilityLabel(isPlaying ? "Pause" : "Play")

                Button {
                    Task { await viewModel.stopPlayback() }
                } label: {
                    Image(systemName: "stop.fill")
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("player.stopButton")
                .accessibilityLabel("Stop")

                Button {
                    Task { await viewModel.seekBy(delta: -10) }
                } label: {
                    Image(systemName: "gobackward.10")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Seek Backward 10 Seconds")

                Button {
                    Task { await viewModel.seekBy(delta: 10) }
                } label: {
                    Image(systemName: "goforward.10")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Seek Forward 10 Seconds")

                Divider().frame(height: 16)

                Button {
                    Task { await viewModel.toggleMute() }
                } label: {
                    Image(systemName: viewModel.state.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                }
                .buttonStyle(.plain)
                .accessibilityLabel(viewModel.state.isMuted ? "Unmute" : "Mute")

                Slider(
                    value: Binding(
                        get: { viewModel.state.volume },
                        set: { newVal in Task { await viewModel.setVolume(newVal) } }
                    ),
                    in: 0...1
                )
                .frame(width: 84)
                .accessibilityLabel("Volume")

                Spacer(minLength: 8)

                Menu {
                    Button("Disable Audio") {
                        Task { await viewModel.selectAudioTrack(nil) }
                    }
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
                } label: {
                    Label("Audio", systemImage: "waveform")
                        .font(.caption)
                }
                .menuStyle(.borderlessButton)
                .disabled(viewModel.state.audioTracks.isEmpty)
                .accessibilityIdentifier("player.audioTrackMenu")

                Menu {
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
                    Divider()
                    Button("Load External Subtitle…", action: onOpenSubtitlePanel)
                } label: {
                    Label("Subtitles", systemImage: "captions.bubble")
                        .font(.caption)
                }
                .menuStyle(.borderlessButton)
                .accessibilityIdentifier("player.subtitleTrackMenu")

                Text(viewModel.capabilities.activeDecoderMode.displayLabel)
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.14), in: Capsule())

                Button {
                    NSApp.keyWindow?.toggleFullScreen(nil)
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Toggle Fullscreen")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: 780)

        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: 10) {
                controls
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        } else {
            controls
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    private func handleDroppedProviders(_ providers: [NSItemProvider]) -> Bool {
        let subtitleExtensions = Set(["srt", "vtt", "ass", "ssa"])
        var accepted = false
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            accepted = true
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                guard let data = item as? Data,
                      let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                Task { @MainActor in
                    if subtitleExtensions.contains(url.pathExtension.lowercased()) {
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

struct DiagnosticsSheetView: View {
    @ObservedObject var viewModel: PlayerViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Playback Diagnostics")
                    .font(.title3.weight(.semibold))
                Spacer()
                Button("Close") { dismiss() }
            }

            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                GridRow { Text("Engine").foregroundStyle(.secondary); Text(viewModel.diagnostics.engineVersion) }
                GridRow { Text("FFmpeg").foregroundStyle(.secondary); Text(viewModel.diagnostics.ffmpegVersion) }
                GridRow { Text("libass").foregroundStyle(.secondary); Text(viewModel.diagnostics.libassVersion) }
                GridRow { Text("Render Backend").foregroundStyle(.secondary); Text(viewModel.diagnostics.renderBackend) }
                GridRow { Text("Decoder Mode").foregroundStyle(.secondary); Text(viewModel.diagnostics.hwdecCurrent) }
                GridRow { Text("TLS Verification").foregroundStyle(.secondary); Text(viewModel.diagnostics.tlsVerifyEnabled ? "Enabled (SecureTransport)" : "Disabled") }
                GridRow { Text("Video Codec").foregroundStyle(.secondary); Text(viewModel.diagnostics.videoCodec) }
                GridRow { Text("Audio Codec").foregroundStyle(.secondary); Text(viewModel.diagnostics.audioCodec) }
                GridRow { Text("Pixel Format").foregroundStyle(.secondary); Text(viewModel.diagnostics.pixelFormat) }
                GridRow { Text("Dropped Frames").foregroundStyle(.secondary); Text("\(viewModel.diagnostics.droppedFrameCount)") }
            }
            .font(.callout)

            if let aux = viewModel.auxiliaryInfo {
                Text("AVFoundation Auxiliary Metadata: \(aux.width ?? 0)×\(aux.height ?? 0), duration \(TimecodeFormatter.format(aux.durationSeconds))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if viewModel.state.media != nil {
                Text("AVFoundation Auxiliary Metadata: Format handled exclusively by libmpv.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if !viewModel.diagnostics.recentLogs.isEmpty {
                Text("Recent Engine Log")
                    .font(.headline)
                ScrollView {
                    Text(viewModel.diagnostics.recentLogs.joined(separator: "\n"))
                        .font(.caption.monospaced())
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 120)
                .padding(8)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(20)
        .frame(width: 520)
    }
}
