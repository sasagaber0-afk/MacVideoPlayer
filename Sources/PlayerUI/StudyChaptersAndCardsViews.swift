import DesignSystem
import Domain
import SwiftUI

// MARK: - Chapters, Unified Markers & Saved A-B Loops

public struct StudyChaptersAndMarkersTabView: View {
    @ObservedObject public var viewModel: PlayerViewModel
    @State private var chapterTitle: String = ""
    @State private var selectedMarkerFilter: StudyMarkerKind?
    @State private var editingChapter: MediaChapter?
    @FocusState private var focused: Bool

    public init(viewModel: PlayerViewModel) {
        self.viewModel = viewModel
    }

    private var filteredMarkers: [StudyTimelineMarker] {
        let all = viewModel.unifiedStudyMarkers
        guard let selectedMarkerFilter else { return all }
        return all.filter { $0.kind == selectedMarkerFilter }
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Add User Chapter at \(TimecodeFormatter.format(viewModel.state.currentTime))")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        TextField("Chapter title", text: $chapterTitle)
                            .textFieldStyle(.roundedBorder)
                            .focused($focused)
                            .accessibilityIdentifier("study.chapter.titleField")
                        Button("Add") {
                            _ = viewModel.addUserChapter(title: chapterTitle)
                            chapterTitle = ""
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .accessibilityIdentifier("study.chapter.add")
                    }
                }

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    Text("Chapters (\(viewModel.mergedChapters.count))")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    if viewModel.mergedChapters.isEmpty {
                        Text("No embedded or user chapters yet.")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    } else {
                        ForEach(viewModel.mergedChapters) { chapter in
                            HStack(spacing: 8) {
                                Button {
                                    Task { await viewModel.jumpToStudyTimestamp(chapter.startSec) }
                                } label: {
                                    Text(TimecodeFormatter.format(chapter.startSec))
                                        .font(.caption.monospacedDigit().weight(.semibold))
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)

                                VStack(alignment: .leading, spacing: 1) {
                                    Text(chapter.title)
                                        .font(.callout)
                                        .lineLimit(1)
                                    Text(chapter.source == .embedded ? "Embedded (Read-Only)" : "User Chapter")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if chapter.source == .user {
                                    Button {
                                        editingChapter = chapter
                                    } label: {
                                        Image(systemName: "pencil")
                                    }
                                    .buttonStyle(.borderless)
                                    .accessibilityLabel("Edit User Chapter")

                                    Button(role: .destructive) {
                                        viewModel.deleteUserChapter(chapter)
                                    } label: {
                                        Image(systemName: "trash")
                                    }
                                    .buttonStyle(.borderless)
                                    .accessibilityLabel("Delete User Chapter")
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Saved A–B Loops (\(viewModel.savedABLoops.count))")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Save Current A–B") {
                            if let a = viewModel.state.abLoopA, let b = viewModel.state.abLoopB, b > a {
                                viewModel.saveActiveABLoopPreset(startSec: a, endSec: b)
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .disabled(viewModel.state.abLoopA == nil || viewModel.state.abLoopB == nil)
                    }

                    if viewModel.savedABLoops.isEmpty {
                        Text("Press L twice to mark A and B points and save a loop range.")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    } else {
                        ForEach(viewModel.savedABLoops) { loop in
                            HStack(spacing: 8) {
                                Button {
                                    Task { await viewModel.activateSavedABLoop(loop) }
                                } label: {
                                    Label(
                                        "\(TimecodeFormatter.format(loop.startSec))–\(TimecodeFormatter.format(loop.endSec))",
                                        systemImage: "repeat.circle"
                                    )
                                    .font(.caption.monospacedDigit())
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)

                                Text(loop.label)
                                    .font(.caption)
                                    .lineLimit(1)
                                Spacer()
                                Button(role: .destructive) {
                                    viewModel.deleteSavedABLoop(loop)
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Delete Saved Loop")
                            }
                        }
                    }
                }

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    Text("Intro / Outro Skip Ranges")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        Button("Set Intro End") {
                            let start = viewModel.activeSkipRange?.introStartSec ?? 0
                            let end = max(start + 1, viewModel.state.currentTime)
                            viewModel.setManualIntroRange(start: start, end: end)
                        }
                        .controlSize(.mini)
                        .disabled(viewModel.activeMediaItemID == nil)

                        Button("Set Outro Start") {
                            let start = viewModel.state.currentTime
                            let end = max(start + 1, viewModel.state.duration)
                            viewModel.setManualOutroRange(start: start, end: end)
                        }
                        .controlSize(.mini)
                        .disabled(viewModel.activeMediaItemID == nil)

                        if viewModel.activeSkipRange != nil {
                            Button("Clear") {
                                viewModel.clearManualSkipRanges()
                            }
                            .controlSize(.mini)
                        }
                    }
                    if let skip = viewModel.activeSkipRange {
                        HStack(spacing: 10) {
                            if let isec = skip.introStartSec, let ie = skip.introEndSec {
                                Text("Intro: \(TimecodeFormatter.format(isec))–\(TimecodeFormatter.format(ie))")
                                    .font(.caption2.monospacedDigit())
                            }
                            if let os = skip.outroStartSec, let oe = skip.outroEndSec {
                                Text("Outro: \(TimecodeFormatter.format(os))–\(TimecodeFormatter.format(oe))")
                                    .font(.caption2.monospacedDigit())
                            }
                        }
                        .foregroundStyle(.secondary)
                    }
                    Toggle(
                        "Auto-Skip Intro/Outro",
                        isOn: Binding(
                            get: { viewModel.preferences.autoSkipManualIntroOutro },
                            set: { val in viewModel.updatePreferences { $0.autoSkipManualIntroOutro = val } }
                        )
                    )
                    .font(.caption)
                }

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("All Study Markers (\(filteredMarkers.count))")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Picker("Filter", selection: $selectedMarkerFilter) {
                            Text("All Types").tag(StudyMarkerKind?.none)
                            ForEach(StudyMarkerKind.allCases) { kind in
                                Label(kind.displayTitle, systemImage: kind.systemImage).tag(StudyMarkerKind?.some(kind))
                            }
                        }
                        .labelsHidden()
                        .frame(width: 120)
                    }

                    ForEach(filteredMarkers) { marker in
                        HStack(spacing: 8) {
                            Button {
                                Task { await viewModel.jumpToStudyTimestamp(marker.timestampSec) }
                            } label: {
                                Label(TimecodeFormatter.format(marker.timestampSec), systemImage: marker.kind.systemImage)
                                    .font(.caption.monospacedDigit())
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)

                            VStack(alignment: .leading, spacing: 1) {
                                Text(marker.title)
                                    .font(.caption.weight(.medium))
                                    .lineLimit(1)
                                Text("\(marker.kind.displayTitle) · \(marker.subtitle)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                    }
                }
            }
            .padding(12)
        }
        .onChange(of: focused) { _, val in viewModel.isTextEditingFocused = val }
        .onDisappear {
            Task { @MainActor in
                if viewModel.isTextEditingFocused {
                    viewModel.isTextEditingFocused = false
                }
            }
        }
        .sheet(item: $editingChapter) { ch in
            EditUserChapterSheet(viewModel: viewModel, chapter: ch)
        }
    }
}

private struct EditUserChapterSheet: View {
    @ObservedObject var viewModel: PlayerViewModel
    @State var chapter: MediaChapter
    @State private var timestampText: String
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool

    init(viewModel: PlayerViewModel, chapter: MediaChapter) {
        self.viewModel = viewModel
        _chapter = State(initialValue: chapter)
        _timestampText = State(initialValue: String(format: "%.1f", chapter.startSec))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Edit User Chapter")
                .font(MVPDesignTokens.Typography.title)
            TextField("Chapter Title", text: $chapter.title)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
            HStack {
                Text("Timestamp (sec)")
                TextField("Seconds", text: $timestampText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 110)
                    .focused($focused)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Save") {
                    if let secs = Double(timestampText) {
                        chapter.startSec = StudyTimestampValidator.sanitize(secs)
                    }
                    viewModel.updateUserChapter(chapter)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 360)
        .onChange(of: focused) { _, val in viewModel.isTextEditingFocused = val }
        .onDisappear {
            Task { @MainActor in
                if viewModel.isTextEditingFocused {
                    viewModel.isTextEditingFocused = false
                }
            }
        }
    }
}

// MARK: - Questions & Manual Flashcards Tab

public struct StudyQuestionsAndCardsTabView: View {
    @ObservedObject public var viewModel: PlayerViewModel
    @State private var mode: Int = 0 // 0 = Questions, 1 = Flashcards
    @State private var qPrompt: String = ""
    @State private var qAnswer: String = ""
    @State private var qKind: QuestionMarkerKind = .question
    @State private var cardFront: String = ""
    @State private var cardBack: String = ""
    @State private var cardTagsText: String = ""
    @State private var searchText: String = ""
    @FocusState private var focused: Bool

    public init(viewModel: PlayerViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        VStack(spacing: 0) {
            Picker("Sub-section", selection: $mode) {
                Text("Questions (\(viewModel.questionMarkers.count))").tag(0)
                Text("Flashcards (\(viewModel.flashcards.count))").tag(1)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(10)

            Divider()

            if mode == 0 {
                questionSection
            } else {
                flashcardSection
            }
        }
        .onChange(of: focused) { _, val in viewModel.isTextEditingFocused = val }
        .onDisappear {
            Task { @MainActor in
                if viewModel.isTextEditingFocused {
                    viewModel.isTextEditingFocused = false
                }
            }
        }
    }

    private var questionSection: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Manual Question / Review Marker at \(TimecodeFormatter.format(viewModel.state.currentTime))")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Picker("Kind", selection: $qKind) {
                        ForEach(QuestionMarkerKind.allCases) { kind in
                            Label(kind.displayTitle, systemImage: kind.systemImage).tag(kind)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 120)
                }

                TextField("Question prompt (user-authored)", text: $qPrompt)
                    .textFieldStyle(.roundedBorder)
                    .focused($focused)
                    .accessibilityIdentifier("study.question.promptField")

                TextField("Optional answer / explanation", text: $qAnswer)
                    .textFieldStyle(.roundedBorder)
                    .focused($focused)
                    .accessibilityIdentifier("study.question.answerField")

                HStack {
                    Spacer()
                    Button("Add Question") {
                        _ = viewModel.addQuestionMarker(promptText: qPrompt, answerText: qAnswer, kind: qKind)
                        qPrompt = ""
                        qAnswer = ""
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(qPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("study.question.add")
                }
            }
            .padding(12)

            Divider()

            if viewModel.questionMarkers.isEmpty {
                ContentUnavailableView {
                    Label("No Question Markers", systemImage: "questionmark.diamond")
                } description: {
                    Text("Add manual self-test questions at tricky lecture segments, then practice them in Blind Review.")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(viewModel.questionMarkers) { marker in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Button {
                                    Task { await viewModel.jumpToStudyTimestamp(marker.timestampSec) }
                                } label: {
                                    Label(TimecodeFormatter.format(marker.timestampSec), systemImage: marker.markerKind.systemImage)
                                        .font(.caption.monospacedDigit())
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)

                                Text(marker.status.displayTitle)
                                    .font(.caption2)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.primary.opacity(0.08), in: Capsule())

                                Spacer()

                                let isQueued = viewModel.reviewQueueItems.contains { $0.targetKind == .question && $0.targetID == marker.id }
                                Button {
                                    viewModel.toggleQueueMembership(targetKind: .question, targetID: marker.id)
                                } label: {
                                    Image(systemName: isQueued ? "checklist.checked" : "text.badge.plus")
                                }
                                .buttonStyle(.borderless)
                                .help(isQueued ? "Remove from Review Queue" : "Add to Review Queue")

                                Button {
                                    viewModel.openBlindReview(startingAtTargetID: marker.id)
                                } label: {
                                    Image(systemName: "eye.slash")
                                }
                                .buttonStyle(.borderless)
                                .help("Quiz in Blind Review")

                                Button(role: .destructive) {
                                    viewModel.deleteQuestionMarker(marker)
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                            }
                            Text(marker.promptText)
                                .font(.callout.weight(.medium))
                        }
                        .padding(.vertical, 3)
                    }
                }
                .listStyle(.inset)
            }
        }
    }

    private var flashcardSection: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Manual Flashcard at \(TimecodeFormatter.format(viewModel.state.currentTime))")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                TextField("Front (question / prompt)", text: $cardFront)
                    .textFieldStyle(.roundedBorder)
                    .focused($focused)
                    .accessibilityIdentifier("study.flashcard.frontField")

                TextField("Back (hidden until revealed)", text: $cardBack)
                    .textFieldStyle(.roundedBorder)
                    .focused($focused)
                    .accessibilityIdentifier("study.flashcard.backField")

                HStack(spacing: 6) {
                    TextField("Tags", text: $cardTagsText)
                        .textFieldStyle(.roundedBorder)
                        .focused($focused)

                    Button("Create Card") {
                        _ = viewModel.addFlashcard(
                            frontText: cardFront,
                            backText: cardBack,
                            tags: StudyTimestampValidator.parseTagsCSV(cardTagsText)
                        )
                        cardFront = ""
                        cardBack = ""
                        cardTagsText = ""
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(
                        cardFront.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                            cardBack.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )
                    .accessibilityIdentifier("study.flashcard.add")
                }
            }
            .padding(12)

            Divider()

            TextField("Filter flashcards…", text: $searchText)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)

            let cards = searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? viewModel.flashcards
                : viewModel.flashcards.filter {
                    $0.frontText.localizedCaseInsensitiveContains(searchText) ||
                        $0.backText.localizedCaseInsensitiveContains(searchText) ||
                        $0.tags.contains { $0.localizedCaseInsensitiveContains(searchText) }
                }

            if cards.isEmpty {
                ContentUnavailableView {
                    Label("No Flashcards", systemImage: "rectangle.on.rectangle.angled")
                } description: {
                    Text("Author active-recall flashcards linked directly to lecture timestamps. Zero auto-generation.")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(cards) { card in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Button {
                                    Task { await viewModel.jumpToStudyTimestamp(card.timestampSec) }
                                } label: {
                                    Text(TimecodeFormatter.format(card.timestampSec))
                                        .font(.caption.monospacedDigit())
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)

                                Text(card.reviewStatus.displayTitle)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)

                                Spacer()

                                Button {
                                    viewModel.openBlindReview(startingAtTargetID: card.id)
                                } label: {
                                    Image(systemName: "eye.slash")
                                }
                                .buttonStyle(.borderless)
                                .help("Quiz in Blind Review")

                                Button(role: .destructive) {
                                    viewModel.deleteFlashcard(card)
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                            }
                            Text(card.frontText)
                                .font(.callout.weight(.medium))
                            Text(card.tags.isEmpty ? "Answer concealed during Blind Review" : card.tags.map { "#\($0)" }.joined(separator: " "))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 3)
                    }
                }
                .listStyle(.inset)
            }
        }
    }
}
