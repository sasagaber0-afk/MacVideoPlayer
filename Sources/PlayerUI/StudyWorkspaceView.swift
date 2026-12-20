import DesignSystem
import Domain
import SwiftUI

public enum StudyWorkspaceTab: String, CaseIterable, Identifiable {
    case notes = "Notes"
    case transcript = "Transcript"
    case bookmarks = "Bookmarks"
    case chapters = "Chapters"
    case flashcards = "Q & Cards"
    case review = "Review"
    case notebook = "Notebook"

    public var id: String { rawValue }

    public var compactTitle: String {
        switch self {
        case .notes: "Notes"
        case .transcript: "Script"
        case .bookmarks: "Marks"
        case .chapters: "Chaps"
        case .flashcards: "Cards"
        case .review: "Queue"
        case .notebook: "Book"
        }
    }

    public var systemImage: String {
        switch self {
        case .notes: "note.text"
        case .transcript: "doc.text.magnifyingglass"
        case .bookmarks: "bookmark"
        case .chapters: "list.bullet.rectangle"
        case .flashcards: "rectangle.on.rectangle.angled"
        case .review: "checklist"
        case .notebook: "book.pages"
        }
    }
}

public struct StudyWorkspaceView: View {
    @ObservedObject public var viewModel: PlayerViewModel
    public let onImportTranscriptPanel: () -> Void
    public let onOpenNotebookPanel: () -> Void
    @State private var dragStartWidth: Double?

    public init(
        viewModel: PlayerViewModel,
        onImportTranscriptPanel: @escaping () -> Void = {},
        onOpenNotebookPanel: @escaping () -> Void = {}
    ) {
        self.viewModel = viewModel
        self.onImportTranscriptPanel = onImportTranscriptPanel
        self.onOpenNotebookPanel = onOpenNotebookPanel
    }

    private var selectedTab: StudyWorkspaceTab {
        StudyWorkspaceTab(rawValue: viewModel.studyWorkspacePreferences.selectedTabRaw) ?? .notes
    }

    private var watchedPercentText: String {
        "\(Int((viewModel.watchedFraction * 100).rounded()))%"
    }

    public var body: some View {
        HStack(spacing: 0) {
            resizeDivider
            VStack(spacing: 0) {
                headerBar
                Divider()
                metricsStrip
                Divider()
                quickActionStrip
                Divider()
                tabPicker
                Divider()
                tabBody
            }
            .frame(width: viewModel.studyWorkspacePreferences.panelWidth)
            .frame(maxHeight: .infinity)
            .background(.regularMaterial)
        }
        .accessibilityIdentifier("study.workspace.panel")
    }

    private var resizeDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.08))
            .frame(width: 5)
            .contentShape(Rectangle())
            .onHover { hovering in
                if hovering { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .gesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { value in
                        if dragStartWidth == nil {
                            dragStartWidth = viewModel.studyWorkspacePreferences.panelWidth
                        }
                        if let base = dragStartWidth {
                            let next = base - Double(value.translation.width)
                            viewModel.studyWorkspacePreferences.panelWidth = StudyWorkspacePreferences.clampPanelWidth(next)
                        }
                    }
                    .onEnded { _ in
                        dragStartWidth = nil
                        viewModel.scheduleSaveStudyWorkspacePreferences()
                    }
            )
            .accessibilityLabel("Resize Study Panel")
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            Label("Study Mode", systemImage: "books.vertical.fill")
                .font(MVPDesignTokens.Typography.section)
                .lineLimit(1)

            Spacer()

            Button {
                viewModel.toggleStudyMode()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Close Study Mode (Esc)")
            .accessibilityLabel("Close Study Mode")
            .accessibilityIdentifier("study.close")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var metricsStrip: some View {
        let isCompactPanel = viewModel.studyWorkspacePreferences.panelWidth < 360
        return HStack(spacing: isCompactPanel ? 6 : 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Watched")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(watchedPercentText)
                    .font(.callout.monospacedDigit().weight(.semibold))
                    .lineLimit(1)
                    .help("Unique non-repeated playback watched across \(viewModel.watchedIntervals.count) segment(s)")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Unique watched progress \(watchedPercentText)")

            StudyElapsedTimeLabel(studyClock: viewModel.studyClock)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 4) {
                if viewModel.isStudyTimerRunning {
                    Button {
                        viewModel.pauseStudySession()
                    } label: {
                        Label("Pause", systemImage: "pause.fill")
                            .lineLimit(1)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize(horizontal: true, vertical: false)
                    .accessibilityIdentifier("study.timer.pause")
                } else {
                    Button {
                        viewModel.startOrResumeStudySession()
                    } label: {
                        Label(viewModel.activeStudySession == nil ? "Start" : "Resume", systemImage: "play.fill")
                            .lineLimit(1)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .fixedSize(horizontal: true, vertical: false)
                    .accessibilityIdentifier("study.timer.start")
                }

                if viewModel.activeStudySession != nil {
                    Button {
                        viewModel.endStudySession()
                    } label: {
                        Image(systemName: "stop.fill")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("End Study Session")
                    .accessibilityLabel("End Study Session")
                    .accessibilityIdentifier("study.timer.end")
                }
            }
        }
        .padding(.horizontal, isCompactPanel ? 10 : 14)
        .padding(.vertical, 8)
    }

    private var quickActionStrip: some View {
        let isCompactPanel = viewModel.studyWorkspacePreferences.panelWidth < 370
        return Group {
            if isCompactPanel {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                    quickBookmarkButton(fullWidth: true)
                    quickNoteButton(fullWidth: true)
                    quickMarkersButton(fullWidth: true)
                    quickQuizButton(fullWidth: true)
                }
            } else {
                HStack(spacing: 6) {
                    quickBookmarkButton(fullWidth: false)
                    quickNoteButton(fullWidth: false)
                    quickMarkersButton(fullWidth: false)
                    Spacer(minLength: 0)
                    quickQuizButton(fullWidth: false)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func quickBookmarkButton(fullWidth: Bool) -> some View {
        Button {
            _ = viewModel.addQuickBookmark()
            viewModel.setStudyWorkspacePreferences { $0.selectedTabRaw = StudyWorkspaceTab.bookmarks.rawValue }
        } label: {
            Label("Bookmark", systemImage: "bookmark.fill")
                .lineLimit(1)
                .frame(maxWidth: fullWidth ? .infinity : nil)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(viewModel.activeMediaItemID == nil)
        .accessibilityIdentifier("study.quickAdd.bookmark")
    }

    private func quickNoteButton(fullWidth: Bool) -> some View {
        Button {
            viewModel.prepareQuickNoteDraft()
            viewModel.setStudyWorkspacePreferences { $0.selectedTabRaw = StudyWorkspaceTab.notes.rawValue }
        } label: {
            Label("Note", systemImage: "note.text.badge.plus")
                .lineLimit(1)
                .frame(maxWidth: fullWidth ? .infinity : nil)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(viewModel.activeMediaItemID == nil)
        .accessibilityIdentifier("study.quickAdd.note")
    }

    private func quickMarkersButton(fullWidth: Bool) -> some View {
        Button {
            viewModel.setStudyWorkspacePreferences { $0.selectedTabRaw = StudyWorkspaceTab.chapters.rawValue }
        } label: {
            Label("Markers", systemImage: "flag.fill")
                .lineLimit(1)
                .frame(maxWidth: fullWidth ? .infinity : nil)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(viewModel.activeMediaItemID == nil)
        .accessibilityIdentifier("study.quickAdd.markers")
    }

    private func quickQuizButton(fullWidth: Bool) -> some View {
        Button {
            viewModel.openBlindReview()
        } label: {
            Label("Quiz", systemImage: "eye.slash.fill")
                .lineLimit(1)
                .frame(maxWidth: fullWidth ? .infinity : nil)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.small)
        .disabled(viewModel.questionMarkers.isEmpty && viewModel.flashcards.isEmpty)
        .accessibilityIdentifier("study.quickAdd.blindReview")
    }

    private var tabPicker: some View {
        let items = StudyWorkspaceTab.allCases.map { tab in
            NativePanelTabItem(
                tab: tab,
                title: tab.rawValue,
                compactTitle: tab.compactTitle,
                systemImage: tab.systemImage,
                accessibilityID: "study.tab.\(tab.id)"
            )
        }
        return NativePanelTabBar(
            items: items,
            selection: Binding(
                get: { selectedTab },
                set: { newTab in
                    viewModel.setStudyWorkspacePreferences { $0.selectedTabRaw = newTab.rawValue }
                }
            ),
            panelWidth: viewModel.studyWorkspacePreferences.panelWidth
        )
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .accessibilityIdentifier("study.tabPicker")
    }

    @ViewBuilder
    private var tabBody: some View {
        if selectedTab == .notebook {
            if viewModel.isNotebookFullWindow {
                ContentUnavailableView {
                    Label("Notebook Expanded", systemImage: "arrow.up.left.and.arrow.down.right")
                } description: {
                    Text("The Interactive Study Notebook is currently open in Full-Window Mode.")
                } actions: {
                    Button("Return to Sidebar") {
                        viewModel.showNotebookInSidebar()
                    }
                    .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(16)
            } else {
                StudyNotebookContainerView(
                    viewModel: viewModel,
                    isFullWindow: false,
                    onOpenNotebookPanel: onOpenNotebookPanel
                )
            }
        } else if let pending = viewModel.pendingIdentityResolution {
            MediaIdentityConflictBanner(viewModel: viewModel, outcome: pending)
                .padding(12)
        } else if let missing = viewModel.missingMediaItem {
            MissingMediaBannerView(viewModel: viewModel, missingItem: missing)
                .padding(12)
        } else if viewModel.activeMediaItemID == nil {
            ContentUnavailableView {
                Label("No Study Media Active", systemImage: "film.stack")
            } description: {
                Text("Open a local video file to create persistent bookmarks, timestamped notes, manual chapters, questions, and flashcards.")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            switch selectedTab {
            case .notes:
                StudyNotesTabView(viewModel: viewModel)
            case .transcript:
                TranscriptWorkspaceView(viewModel: viewModel, onImportTranscriptPanel: onImportTranscriptPanel)
            case .bookmarks:
                StudyBookmarksTabView(viewModel: viewModel)
            case .chapters:
                StudyChaptersAndMarkersTabView(viewModel: viewModel)
            case .flashcards:
                StudyQuestionsAndCardsTabView(viewModel: viewModel)
            case .review:
                StudyReviewQueueTabView(viewModel: viewModel)
            case .notebook:
                EmptyView()
            }
        }
    }
}

private struct StudyElapsedTimeLabel: View {
    @ObservedObject var studyClock: StudyClockModel

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Study Time")
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(TimecodeFormatter.format(studyClock.elapsedSeconds))
                .font(.callout.monospacedDigit().weight(.semibold))
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Study session time \(TimecodeFormatter.format(studyClock.elapsedSeconds))")
    }
}
