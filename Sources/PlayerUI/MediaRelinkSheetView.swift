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
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(14)
        .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
    }

    private func presentRelinkPicker(mediaItem: MediaItemRecord) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.movie, .video, .audiovisualContent]
        panel.message = "Select the moved or renamed video for \"\(mediaItem.title)\""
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
            case let .replacedAtPath(existing, incomingURL, sample):
                Label("Different File Detected at Existing Path", systemImage: "arrow.triangle.2.circlepath.circle")
                    .font(.headline)
                    .foregroundStyle(.orange)

                Text("\"\(incomingURL.lastPathComponent)\" does not match the fingerprint or byte size of previously studied \"\(existing.title)\". To prevent mixing study records silently, choose how to proceed:")
                    .font(.callout)
                    .foregroundStyle(.secondary)

                HStack {
                    Button("Create Separate Study Record") {
                        viewModel.resolveConflictAsNewMedia(incomingURL: incomingURL, sample: sample)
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
                }

            case let .ambiguousMatch(candidates, incomingURL, sample):
                Label("Multiple Matching Copies Found", systemImage: "doc.on.doc.fill")
                    .font(.headline)
                    .foregroundStyle(.orange)

                Text("\"\(incomingURL.lastPathComponent)\" matches \(candidates.count) existing study records by content fingerprint. Pick which study history to attach, or start fresh:")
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

                Button("Create Separate Study Record") {
                    viewModel.resolveConflictAsNewMedia(incomingURL: incomingURL, sample: sample)
                }
                .buttonStyle(.borderedProminent)

            default:
                EmptyView()
            }
        }
        .padding(14)
        .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
    }
}
