import DesignSystem
import Domain
import SwiftUI

// MARK: - Review Queue Tab

public struct StudyReviewQueueTabView: View {
    @ObservedObject public var viewModel: PlayerViewModel
    @State private var statusFilter: ReviewQueueStatus?

    public init(viewModel: PlayerViewModel) {
        self.viewModel = viewModel
    }

    private var visibleQueueItems: [ReviewQueueItem] {
        guard let statusFilter else { return viewModel.reviewQueueItems }
        return viewModel.reviewQueueItems.filter { $0.status == statusFilter }
    }

    private func summary(for item: ReviewQueueItem) -> (title: String, timestamp: TimeInterval) {
        switch item.targetKind {
        case .question:
            if let q = viewModel.questionMarkers.first(where: { $0.id == item.targetID }) {
                return (q.promptText, q.timestampSec)
            }
        case .flashcard:
            if let c = viewModel.flashcards.first(where: { $0.id == item.targetID }) {
                return (c.frontText, c.timestampSec)
            }
        case .bookmark:
            if let b = viewModel.studyBookmarks.first(where: { $0.id == item.targetID }) {
                return (b.title, b.timestampSec)
            }
        case .note:
            if let n = viewModel.studyNotes.first(where: { $0.id == item.targetID }) {
                return (n.effectiveTitle, n.timestampSec)
            }
        }
        return ("Study Item", 0)
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("Queue Filter", selection: $statusFilter) {
                    Text("All").tag(ReviewQueueStatus?.none)
                    Text("Pending").tag(ReviewQueueStatus?.some(.pending))
                    Text("Reviewed").tag(ReviewQueueStatus?.some(.reviewed))
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                Button {
                    viewModel.openBlindReview(includeReviewed: false)
                } label: {
                    Label("Start Blind Review", systemImage: "eye.slash.fill")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(viewModel.questionMarkers.isEmpty && viewModel.flashcards.isEmpty)
                .accessibilityIdentifier("study.reviewQueue.launchBlind")
            }
            .padding(10)

            Divider()

            if visibleQueueItems.isEmpty {
                ContentUnavailableView {
                    Label("Review Queue Empty", systemImage: "checklist")
                } description: {
                    Text("Add manual questions or flashcards to the Review Queue to practice them without seeing answers prematurely.")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(visibleQueueItems) { item in
                        let info = summary(for: item)
                        HStack(spacing: 8) {
                            Button {
                                Task { await viewModel.jumpToStudyTimestamp(info.timestamp) }
                            } label: {
                                Label(TimecodeFormatter.format(info.timestamp), systemImage: item.targetKind.systemImage)
                                    .font(.caption.monospacedDigit())
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(info.title)
                                    .font(.callout)
                                    .lineLimit(2)
                                Text("\(item.status.displayTitle) · Reviews: \(item.reviewCount)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()

                            Button {
                                viewModel.moveReviewQueueItem(item, delta: -1)
                            } label: {
                                Image(systemName: "arrow.up")
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Move Up")

                            Button {
                                viewModel.moveReviewQueueItem(item, delta: 1)
                            } label: {
                                Image(systemName: "arrow.down")
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Move Down")

                            Button {
                                let next: ReviewQueueStatus = (item.status == .pending) ? .reviewed : .pending
                                viewModel.setReviewQueueItemStatus(item, status: next)
                            } label: {
                                Image(systemName: item.status == .reviewed ? "checkmark.circle.fill" : "circle")
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(item.status == .reviewed ? "Mark Pending" : "Mark Reviewed")

                            Button(role: .destructive) {
                                viewModel.removeReviewQueueItem(item)
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.borderless)
                            .help("Remove from Queue (keeps underlying item)")
                            .accessibilityLabel("Remove from Review Queue")
                        }
                        .padding(.vertical, 3)
                    }
                }
                .listStyle(.inset)
            }
        }
    }
}

// MARK: - Blind Review Mode Sheet (Strict Non-Leak Concealment)

public struct BlindReviewSheetView: View {
    @ObservedObject public var viewModel: PlayerViewModel
    @Environment(\.dismiss) private var dismiss

    public init(viewModel: PlayerViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Blind Review", systemImage: "eye.slash.fill")
                    .font(MVPDesignTokens.Typography.title)
                Spacer()

                HStack(spacing: 6) {
                    Text("Conceal")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker(
                        "Conceal Mode",
                        selection: Binding(
                            get: { viewModel.blindReviewState.concealMode },
                            set: { viewModel.blindReviewState.setConcealMode($0) }
                        )
                    ) {
                        ForEach(BlindReviewConcealMode.allCases) { mode in
                            Text(mode.displayTitle).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 128)
                    .accessibilityLabel("Conceal Mode")
                    .accessibilityIdentifier("blindReview.concealMode")
                }

                Button("Close") {
                    viewModel.isBlindReviewPresented = false
                    dismiss()
                }
                .keyboardShortcut(.escape, modifiers: [])
                .accessibilityIdentifier("blindReview.close")
            }

            Divider()

            if let entry = viewModel.blindReviewState.currentEntry {
                HStack {
                    Text("\(entry.targetKind.displayTitle) \(viewModel.blindReviewState.currentIndex + 1) of \(viewModel.blindReviewState.entries.count)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        Task { await viewModel.jumpToStudyTimestamp(entry.timestampSec) }
                    } label: {
                        Label("Jump to \(TimecodeFormatter.format(entry.timestampSec))", systemImage: "play.circle")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityIdentifier("blindReview.jump")
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text(viewModel.blindReviewState.concealMode == .concealAnswer ? "Prompt" : "Answer Cue")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    Text(viewModel.blindReviewState.visibleFrontText ?? "")
                        .font(.title3.weight(.medium))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                        .accessibilityIdentifier("blindReview.frontText")
                }

                // STRICT CONCEALMENT: Hidden text MUST NOT exist in the view hierarchy or accessibility
                // tree until `isAnswerRevealed` is explicitly toggled true by the user.
                if viewModel.blindReviewState.isAnswerRevealed,
                   let revealed = viewModel.blindReviewState.visibleHiddenText {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(viewModel.blindReviewState.concealMode == .concealAnswer ? "Answer" : "Prompt")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        Text(revealed)
                            .font(.body)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                            .accessibilityIdentifier("blindReview.revealedAnswer")

                        if let explanation = viewModel.blindReviewState.visibleExplanationText {
                            Text(explanation)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "eye.slash")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                        Text("Answer concealed for active recall")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Button {
                            viewModel.blindReviewState.reveal()
                        } label: {
                            Label("Reveal Answer", systemImage: "eye.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.return, modifiers: [])
                        .accessibilityIdentifier("blindReview.reveal")
                    }
                    .frame(maxWidth: .infinity)
                    .padding(24)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
                }

                Spacer()
                Divider()

                HStack(spacing: 10) {
                    Button {
                        viewModel.blindReviewState.previous()
                    } label: {
                        Label("Previous", systemImage: "chevron.left")
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("blindReview.previous")

                    Button {
                        viewModel.blindReviewState.next()
                    } label: {
                        Label("Next", systemImage: "chevron.right")
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("blindReview.next")

                    Spacer()

                    Button {
                        viewModel.markCurrentBlindReviewItem(.needsReview)
                    } label: {
                        Label("Needs Review", systemImage: "exclamationmark.arrow.circlepath")
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("blindReview.needsReview")

                    Button {
                        viewModel.markCurrentBlindReviewItem(.reviewed)
                    } label: {
                        Label("Mark Reviewed", systemImage: "checkmark.circle.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("blindReview.markReviewed")
                }
            } else {
                ContentUnavailableView {
                    Label("Nothing to Review", systemImage: "checkmark.seal")
                } description: {
                    Text("Create manual questions or flashcards first to begin Blind Review.")
                }
            }
        }
        .padding(20)
        .frame(width: 560, height: 460)
    }
}
