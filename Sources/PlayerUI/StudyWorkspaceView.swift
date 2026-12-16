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

    public var id: String { rawValue }

    public var compactTitle: String {
        switch self {
        case .notes: "Notes"
        case .transcript: "Script"
        case .bookmarks: "Marks"
        case .chapters: "Chaps"
        case .flashcards: "Cards"
        case .review: "Queue"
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
        }
    }
}

public struct StudyWorkspaceView: View {
    @ObservedObject public var viewModel: PlayerViewModel
    public let onImportTranscriptPanel: () -> Void
    @State private var dragStartWidth: Double?

    public init(viewModel: PlayerViewModel, onImportTranscriptPanel: @escaping () -> Void = {}) {
        self.viewModel = viewModel
        self.onImportTranscriptPanel = onImportTranscriptPanel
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
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Watched")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(watchedPercentText)
                    .font(.callout.monospacedDigit().weight(.semibold))
                    .help("Unique non-repeated playback watched across \(viewModel.watchedIntervals.count) segment(s)")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Unique watched progress \(watchedPercentText)")

            VStack(alignment: .leading, spacing: 2) {
                Text("Study Time")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(TimecodeFormatter.format(viewModel.activeStudyElapsedSeconds))
                    .font(.callout.monospacedDigit().weight(.semibold))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Study session time \(TimecodeFormatter.format(viewModel.activeStudyElapsedSeconds))")

            HStack(spacing: 6) {
                if viewModel.isStudyTimerRunning {
                    Button {
                        viewModel.pauseStudySession()
                    } label: {
                        Label("Pause", systemImage: "pause.fill")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityIdentifier("study.timer.pause")
                } else {
                    Button {
                        viewModel.startOrResumeStudySession()
                    } label: {
                        Label(viewModel.activeStudySession == nil ? "Start" : "Resume", systemImage: "play.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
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
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private var quickActionStrip: some View {
        HStack(spacing: 6) {
            Button {
                _ = viewModel.addQuickBookmark()
                viewModel.setStudyWorkspacePreferences { $0.selectedTabRaw = StudyWorkspaceTab.bookmarks.rawValue }
            } label: {
                Label("Bookmark", systemImage: "bookmark.fill")
                    .lineLimit(1)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(viewModel.activeMediaItemID == nil)
            .accessibilityIdentifier("study.quickAdd.bookmark")

            Button {
                viewModel.prepareQuickNoteDraft()
                viewModel.setStudyWorkspacePreferences { $0.selectedTabRaw = StudyWorkspaceTab.notes.rawValue }
            } label: {
                Label("Note", systemImage: "note.text.badge.plus")
                    .lineLimit(1)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(viewModel.activeMediaItemID == nil)
            .accessibilityIdentifier("study.quickAdd.note")

            Button {
                viewModel.setStudyWorkspacePreferences { $0.selectedTabRaw = StudyWorkspaceTab.chapters.rawValue }
            } label: {
                Label("Markers", systemImage: "flag.fill")
                    .lineLimit(1)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(viewModel.activeMediaItemID == nil)
            .accessibilityIdentifier("study.quickAdd.markers")

            Spacer(minLength: 0)

            Button {
                viewModel.openBlindReview()
            } label: {
                Label("Quiz", systemImage: "eye.slash.fill")
                    .lineLimit(1)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(viewModel.questionMarkers.isEmpty && viewModel.flashcards.isEmpty)
            .accessibilityIdentifier("study.quickAdd.blindReview")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var tabPicker: some View {
        let isNarrow = viewModel.studyWorkspacePreferences.panelWidth < 430
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(StudyWorkspaceTab.allCases) { tab in
                    let isSelected = selectedTab == tab
                    Button {
                        viewModel.setStudyWorkspacePreferences { $0.selectedTabRaw = tab.rawValue }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: tab.systemImage)
                                .font(.caption2)
                            Text(isNarrow ? tab.compactTitle : tab.rawValue)
                                .font(.caption.weight(isSelected ? .semibold : .regular))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, isNarrow ? 7 : 9)
                        .padding(.vertical, 5)
                        .background(
                            isSelected ? Color.accentColor.opacity(0.18) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 6)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .strokeBorder(isSelected ? Color.accentColor.opacity(0.45) : Color.clear, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tab.rawValue)
                    .accessibilityAddTraits(isSelected ? [.isSelected] : [])
                    .accessibilityIdentifier("study.tab.\(tab.id)")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .accessibilityIdentifier("study.tabPicker")
    }

    @ViewBuilder
    private var tabBody: some View {
        if let pending = viewModel.pendingIdentityResolution {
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
            }
        }
    }
}
