import Domain
import SwiftUI

public struct OpenNetworkStreamSheetView: View {
    @ObservedObject public var viewModel: PlayerViewModel
    @State private var urlInput: String = ""

    public init(viewModel: PlayerViewModel) {
        self.viewModel = viewModel
    }

    private var validation: Result<ValidatedStreamURL, NetworkStreamValidationError> {
        NetworkURLValidator.validate(urlInput)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Open Network Stream", systemImage: "network")
                    .font(.headline)
                Spacer()
                Label("TLS Verify: On", systemImage: "lock.shield.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.green)
            }

            TextField("https://example.com/lecture.m3u8", text: $urlInput)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("network.urlField")

            switch validation {
            case let .success(validated):
                HStack(spacing: 8) {
                    Text(validated.protocolKind.displayTitle)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.accentColor.opacity(0.18), in: Capsule())
                    Text(validated.sanitizedDisplayString)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            case let .failure(err):
                if !urlInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(err.localizedDescription)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            Text("Supports direct HTTP/HTTPS media, HLS (.m3u8), MPEG-DASH (.mpd), RTSP, and mounted NAS folders. Does not bypass DRM, paywalls, or website logins.")
                .font(.caption)
                .foregroundStyle(.secondary)

            if !viewModel.recentStreamURLs.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Recent Streams")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(viewModel.recentStreamURLs.prefix(4), id: \.self) { recent in
                        Button {
                            urlInput = recent
                        } label: {
                            Text(recent)
                                .font(.caption)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            HStack {
                Spacer()
                Button("Cancel") {
                    viewModel.isOpenURLSheetPresented = false
                }
                .keyboardShortcut(.cancelAction)

                Button("Open Stream") {
                    let target = urlInput
                    Task { await viewModel.openNetworkStream(target) }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled({
                    if case .success = validation { return false }
                    return true
                }())
                .accessibilityIdentifier("network.openButton")
            }
        }
        .padding(18)
        .frame(width: 460)
    }
}
