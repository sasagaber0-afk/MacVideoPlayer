import AppKit
import DesignSystem
import Domain
import MediaServices
import SwiftUI
import UniformTypeIdentifiers

public struct MissingMediaBannerView: View {
    @ObservedObject public var viewModel: PlayerViewModel
    public let missingItem: MediaItemRecord

    public init(viewModel: PlayerViewModel, missingItem: MediaItemRecord) {
        self.viewModel = viewModel
        self.missingItem = missingItem
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Original File Missing or Offline", systemImage: "exclamationmark.triangle.fill")
                .font(.headline)
                .foregroundStyle(.orange)

            Text("\"\(missingItem.title)\" could not be found at its last recorded path. All your notes, bookmarks, chapters, and flashcards remain safely preserved.")
                .font(.callout)
                .foregroundStyle(.secondary)

            if !viewModel.relinkMismatches.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(viewModel.relinkMismatches, id: \.self) { warning in
                        Text("• \(warning)")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
            }

            HStack {
                Button("Locate & Relink File…") {
                    presentRelinkPicker(mediaItem: missingItem)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("study.relink.locate")

                Button("Dismiss") {
                    viewModel.missingMediaItem = nil
                    if viewModel.lastErrorBanner?.localizedCaseInsensitiveContains("missing") == true {
                        viewModel.lastErrorBanner = nil
                    }
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.orange.opacity(0.10))
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.32), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.14), radius: 12, y: 4)
    }

    private func presentRelinkPicker(mediaItem: MediaItemRecord) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.movie, .video, .audiovisualContent, .audio, .mpeg4Audio]
        panel.message = "Select the moved or renamed media for \"\(mediaItem.title)\""
        if panel.runModal() == .OK, let selectedURL = panel.url {
            Task {
                _ = await viewModel.relinkMissingMedia(mediaItemID: mediaItem.id, to: selectedURL)
            }
        }
    }
}

public struct MediaIdentityConflictBanner: View {
    @ObservedObject public var viewModel: PlayerViewModel
    public let outcome: MediaResolutionOutcome

    public init(viewModel: PlayerViewModel, outcome: MediaResolutionOutcome) {
        self.viewModel = viewModel
        self.outcome = outcome
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch outcome {
            case let .possibleRelink(candidate, incomingURL, sample):
                Label("Possible Match Found (Confirmation Required)", systemImage: "questionmark.folder.fill")
                    .font(.headline)
                    .foregroundStyle(.orange)

                Text("\"\(incomingURL.lastPathComponent)\" has a different filesystem identity/location and matches only a partial content fingerprint and byte size for previously studied \"\(candidate.title)\" whose prior location is unavailable. Relink existing study records or keep this video separate:")
                    .font(.callout)
                    .foregroundStyle(.secondary)

                HStack {
                    Button("Relink Old Study Data Here") {
                        Task {
                            await viewModel.resolveConflictAsRelink(existingMediaItem: candidate, incomingURL: incomingURL, sample: sample)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("identity.conflict.relink")

                    Button("Create Separate Study Record") {
                        Task {
                            await viewModel.resolveConflictAsNewMedia(incomingURL: incomingURL, sample: sample)
                        }
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("identity.conflict.newRecord")

                    Button("Cancel") {
                        viewModel.dismissPendingIdentityResolution()
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("identity.conflict.cancel")
                }

            case let .replacedAtPath(existing, incomingURL, sample):
                Label("Different File Detected at Existing Path", systemImage: "arrow.triangle.2.circlepath.circle")
                    .font(.headline)
                    .foregroundStyle(.orange)

                Text("\"\(incomingURL.lastPathComponent)\" does not match the filesystem identity or fingerprint of previously studied \"\(existing.title)\". To prevent mixing study records silently, choose how to proceed:")
                    .font(.callout)
                    .foregroundStyle(.secondary)

                HStack {
                    Button("Create Separate Study Record") {
                        Task {
                            await viewModel.resolveConflictAsNewMedia(incomingURL: incomingURL, sample: sample)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("identity.conflict.newRecord")

                    Button("Relink Old Study Data Here") {
                        Task {
                            await viewModel.resolveConflictAsRelink(existingMediaItem: existing, incomingURL: incomingURL, sample: sample)
                        }
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("identity.conflict.relink")

                    Button("Cancel") {
                        viewModel.dismissPendingIdentityResolution()
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("identity.conflict.cancel")
                }

            case let .ambiguousMatch(candidates, incomingURL, sample):
                Label("Multiple Matching Copies Found", systemImage: "doc.on.doc.fill")
                    .font(.headline)
                    .foregroundStyle(.orange)

                Text("\"\(incomingURL.lastPathComponent)\" matches \(candidates.count) existing study records by partial content fingerprint. Pick which study history to attach, or start fresh:")
                    .font(.callout)
                    .foregroundStyle(.secondary)

                ForEach(candidates) { candidate in
                    Button("Attach to \(candidate.title) (updated \(candidate.updatedAt.formatted(date: .abbreviated, time: .shortened)))") {
                        Task {
                            await viewModel.resolveConflictAsRelink(existingMediaItem: candidate, incomingURL: incomingURL, sample: sample)
                        }
                    }
                    .buttonStyle(.bordered)
                }

                HStack {
                    Button("Create Separate Study Record") {
                        Task {
                            await viewModel.resolveConflictAsNewMedia(incomingURL: incomingURL, sample: sample)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("identity.conflict.newRecord")

                    Button("Cancel") {
                        viewModel.dismissPendingIdentityResolution()
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("identity.conflict.cancel")
                }

            default:
                EmptyView()
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.orange.opacity(0.10))
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.32), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.14), radius: 12, y: 4)
    }
}
