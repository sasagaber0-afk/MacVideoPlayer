import DesignSystem
import Domain
import SwiftUI

public struct DiagnosticsSheetView: View {
    @ObservedObject public var viewModel: PlayerViewModel
    @Environment(\.dismiss) private var dismiss

    public init(viewModel: PlayerViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Playback Diagnostics")
                    .font(.title3.weight(.semibold))
                Spacer()
                Button("Close") {
                    viewModel.isDiagnosticsPresented = false
                    dismiss()
                }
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
                GridRow { Text("Audio Output").foregroundStyle(.secondary); Text("\(viewModel.diagnostics.audioOutputDriver) (\(viewModel.diagnostics.audioOutputDevice))") }
                GridRow { Text("Audio Stream").foregroundStyle(.secondary); Text(viewModel.diagnostics.audioOutputParams) }
                GridRow { Text("Sync Delays").foregroundStyle(.secondary); Text("Audio \(SyncDelay.format(viewModel.state.audioDelay)) · Sub \(SyncDelay.format(viewModel.state.subtitleDelay))") }
                GridRow { Text("Subtitle Source").foregroundStyle(.secondary); Text(viewModel.subtitleSourceDescription ?? "None") }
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
