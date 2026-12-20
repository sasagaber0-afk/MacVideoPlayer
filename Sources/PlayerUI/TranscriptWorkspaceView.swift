import AppKit
import DesignSystem
import Domain
import SwiftUI

public struct TranscriptWorkspaceView: View {
    @ObservedObject public var viewModel: PlayerViewModel
    public let onImportTranscriptPanel: () -> Void

    @State private var searchText: String = ""
    @State private var newSegmentText: String = ""
    @State private var newSegmentStartText: String = ""
    @State private var newSegmentEndText: String = ""
    @State private var isAddingSegment = false
    @State private var showSyncOffsetControls = false
    @State private var syncScrollTrigger: Int = 0
    @State private var studyComposerRequest: SegmentStudyComposerRequest?
    @FocusState private var isSearchFocused: Bool
    @FocusState private var isEditorFocused: Bool

    public init(
        viewModel: PlayerViewModel,
        onImportTranscriptPanel: @escaping () -> Void = {}
    ) {
        self.viewModel = viewModel
        self.onImportTranscriptPanel = onImportTranscriptPanel
    }

    private var isNarrowPanel: Bool {
        viewModel.studyWorkspacePreferences.panelWidth < 380
    }

    public var body: some View {
        VStack(spacing: 0) {
            if let doc = viewModel.activeTranscript {
                transcriptToolbar(doc: doc)
                Divider()
                if showSyncOffsetControls {
                    syncOffsetBar(doc: doc)
                    Divider()
                }
                if let rep = viewModel.temporarySegmentRepeat {
                    activeRepeatBanner(repeatState: rep)
                    Divider()
                }
                searchBar
                Divider()
                if isAddingSegment {
                    newSegmentComposer
                    Divider()
                }
                if viewModel.transcriptSegments.isEmpty {
                    emptySegmentsState(doc: doc)
                } else {
                    segmentListView(doc: doc)
                }
            } else {
                honestEmptyTranscriptState
            }
        }
        .onAppear {
            if searchText != viewModel.transcriptSearchQuery {
                searchText = viewModel.transcriptSearchQuery
            }
        }
        .onChange(of: isSearchFocused) { _, focused in
            updateEditingFocusFlag(focused: focused || isEditorFocused)
        }
        .onChange(of: isEditorFocused) { _, focused in
            updateEditingFocusFlag(focused: isSearchFocused || focused)
        }
        .onChange(of: viewModel.transcriptSearchQuery) { _, next in
            if searchText != next {
                searchText = next
            }
        }
        .onDisappear {
            Task { @MainActor in
                if viewModel.isTextEditingFocused {
                    viewModel.isTextEditingFocused = false
                }
                viewModel.flushUnsavedTranscriptEditsIfNeeded()
            }
        }
        .sheet(item: $viewModel.pendingTranscriptImport) { pending in
            TranscriptImportConfirmationSheet(viewModel: viewModel, pending: pending)
        }
        .sheet(item: $studyComposerRequest) { request in
            TranscriptStudyItemSheet(viewModel: viewModel, request: request)
        }
        .accessibilityIdentifier("study.transcript.workspace")
    }

    private func updateEditingFocusFlag(focused: Bool) {
        Task { @MainActor in
            if viewModel.isTextEditingFocused != focused {
                viewModel.isTextEditingFocused = focused
            }
        }
    }

    // MARK: - Top Controls

    private func transcriptToolbar(doc: TranscriptDocument) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(doc.title)
                        .font(.callout.weight(.semibold))
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Text(doc.sourceFormat.displayTitle)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                        Text("• \(viewModel.transcriptSegments.count) segment(s)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                        if abs(doc.syncOffsetSec) > 0.005 {
                            Text("• Offset \(Self.formatSignedOffset(doc.syncOffsetSec))")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                }
                Spacer(minLength: 4)

                Menu {
                    Button {
                        presentNativeImportOrFallback()
                    } label: {
                        Label("Import Transcript (TXT/SRT/VTT/ASS)…", systemImage: "square.and.arrow.down")
                    }

                    Button {
                        isAddingSegment.toggle()
                    } label: {
                        Label(isAddingSegment ? "Hide Segment Composer" : "Add Manual Segment", systemImage: "plus.bubble")
                    }

                    Button {
                        showSyncOffsetControls.toggle()
                    } label: {
                        Label("Sync Offset Controls", systemImage: "clock.arrow.2.circlepath")
                    }

                    Divider()

                    Button(role: .destructive) {
                        viewModel.deleteActiveTranscript()
                    } label: {
                        Label("Delete Transcript (Keep Study Notes)", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .help("Transcript Actions")
                .accessibilityLabel("Transcript Actions")
                .accessibilityIdentifier("transcript.actionsMenu")
            }

            HStack(spacing: 6) {
                Toggle(isOn: $viewModel.isFollowPlaybackEnabled) {
                    Label("Follow", systemImage: "arrow.down.to.line")
                        .font(.caption)
                        .lineLimit(1)
                }
                .toggleStyle(.button)
                .controlSize(.small)
                .help("Automatically scroll to the active timed segment while playing")
                .accessibilityIdentifier("transcript.followToggle")

                Button {
                    syncScrollTrigger += 1
                } label: {
                    Label("Sync", systemImage: "scope")
                        .font(.caption)
                        .lineLimit(1)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Jump to current playback position in transcript")
                .accessibilityIdentifier("transcript.syncToCurrentButton")

                Button {
                    showSyncOffsetControls.toggle()
                } label: {
                    Label(isNarrowPanel ? "Offset" : "Sync Offset", systemImage: "timer")
                        .lineLimit(1)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityIdentifier("transcript.offsetToggle")

                Button {
                    isAddingSegment.toggle()
                } label: {
                    Label("Add", systemImage: "plus")
                        .lineLimit(1)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityIdentifier("transcript.addSegmentButton")

                Spacer(minLength: 0)

                Button {
                    presentNativeImportOrFallback()
                } label: {
                    Label("Import", systemImage: "square.and.arrow.down")
                        .lineLimit(1)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityIdentifier("transcript.importButton")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func syncOffsetBar(doc: TranscriptDocument) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Sync Offset: \(Self.formatSignedOffset(doc.syncOffsetSec))")
                        .font(.caption.monospacedDigit().weight(.semibold))
                    Text("Effective time = source + offset (source timestamps preserved)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer()
                Button("Reset") {
                    viewModel.resetTranscriptSyncOffset()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(abs(doc.syncOffsetSec) < 0.005)
                .accessibilityIdentifier("transcript.offset.reset")
            }
            HStack(spacing: 6) {
                Button("−0.5s") { viewModel.adjustTranscriptSyncOffset(by: -0.5) }
                Button("−0.1s") { viewModel.adjustTranscriptSyncOffset(by: -0.1) }
                Button("+0.1s") { viewModel.adjustTranscriptSyncOffset(by: 0.1) }
                Button("+0.5s") { viewModel.adjustTranscriptSyncOffset(by: 0.5) }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private func activeRepeatBanner(repeatState: TemporarySegmentRepeatState) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "repeat.1")
                .foregroundStyle(Color.accentColor)
            Text("Repeating \(TimecodeFormatter.format(repeatState.startSec)) – \(TimecodeFormatter.format(repeatState.endSec))")
                .font(.caption.monospacedDigit().weight(.medium))
                .lineLimit(1)
            Spacer()
            Button("Exit Repeat") {
                Task { await viewModel.exitTemporarySegmentRepeat() }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .accessibilityIdentifier("transcript.repeat.exit")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.accentColor.opacity(0.12))
    }

    private var searchBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search Arabic / English transcript…", text: $searchText)
                .textFieldStyle(.plain)
                .focused($isSearchFocused)
                .onChange(of: searchText) { _, next in
                    viewModel.scheduleTranscriptSearch(query: next)
                }
                .onSubmit {
                    viewModel.nextTranscriptSearchMatch()
                }
                .accessibilityIdentifier("transcript.searchField")

            if !searchText.isEmpty {
                let total = viewModel.transcriptSearchMatches.count
                let pos = total == 0 ? 0 : (viewModel.currentTranscriptMatchIndex + 1)
                Text("\(pos)/\(total)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("transcript.searchCount")

                Button {
                    viewModel.previousTranscriptSearchMatch()
                } label: {
                    Image(systemName: "chevron.up")
                }
                .buttonStyle(.borderless)
                .disabled(total == 0)
                .accessibilityLabel("Previous Search Match")

                Button {
                    viewModel.nextTranscriptSearchMatch()
                } label: {
                    Image(systemName: "chevron.down")
                }
                .buttonStyle(.borderless)
                .disabled(total == 0)
                .accessibilityLabel("Next Search Match")

                Button {
                    searchText = ""
                    viewModel.clearTranscriptSearch()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Clear Transcript Search")
                .accessibilityIdentifier("transcript.searchClear")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color(nsColor: .textBackgroundColor))
    }

    private var newSegmentComposer: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                TextField("Start (optional, e.g. 01:12)", text: $newSegmentStartText)
                    .textFieldStyle(.roundedBorder)
                    .focused($isEditorFocused)
                TextField("End (optional)", text: $newSegmentEndText)
                    .textFieldStyle(.roundedBorder)
                    .focused($isEditorFocused)
                Button("Now") {
                    newSegmentStartText = PlayerViewModel.formatEditableTimestamp(viewModel.state.currentTime)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Fill start timestamp from current playback time")
            }

            TextEditor(text: $newSegmentText)
                .font(.callout)
                .frame(height: 58)
                .padding(4)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.14)))
                .focused($isEditorFocused)
                .accessibilityLabel("New Transcript Segment Text")

            HStack {
                Button("Cancel") {
                    newSegmentText = ""
                    newSegmentStartText = ""
                    newSegmentEndText = ""
                    isAddingSegment = false
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Spacer()
                Button("Add Segment") {
                    let s = PlayerViewModel.parseFlexibleTimestampInput(newSegmentStartText)
                    let e = PlayerViewModel.parseFlexibleTimestampInput(newSegmentEndText)
                    if viewModel.addTranscriptSegment(text: newSegmentText, startSec: s, endSec: e) != nil {
                        newSegmentText = ""
                        newSegmentStartText = ""
                        newSegmentEndText = ""
                        isAddingSegment = false
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(newSegmentText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("transcript.newSegment.save")
            }
        }
        .padding(10)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    // MARK: - Segment List

    private func segmentListView(doc: TranscriptDocument) -> some View {
        let matchedIDs = Set(viewModel.transcriptSearchMatches.map(\.segmentID))
        let focusedMatchID: UUID? = viewModel.transcriptSearchMatches.indices.contains(viewModel.currentTranscriptMatchIndex)
            ? viewModel.transcriptSearchMatches[viewModel.currentTranscriptMatchIndex].segmentID
            : nil

        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(viewModel.transcriptSegments) { segment in
                        TranscriptSegmentRowView(
                            viewModel: viewModel,
                            segment: segment,
                            syncOffsetSec: doc.syncOffsetSec,
                            isActive: viewModel.activeTranscriptSegmentID == segment.id,
                            isSelected: viewModel.selectedTranscriptSegmentID == segment.id,
                            isSearchMatch: matchedIDs.contains(segment.id),
                            isFocusedSearchMatch: focusedMatchID == segment.id,
                            isRepeating: viewModel.temporarySegmentRepeat?.segmentID == segment.id,
                            searchQuery: viewModel.transcriptSearchQuery,
                            isEditorFocused: $isEditorFocused,
                            onRequestStudyComposer: { kind in
                                studyComposerRequest = SegmentStudyComposerRequest(kind: kind, segment: segment)
                            }
                        )
                        .id(segment.id)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }
            .onChange(of: viewModel.activeTranscriptSegmentID) { _, nextActiveID in
                guard let nextActiveID,
                      viewModel.isFollowPlaybackEnabled,
                      !viewModel.isEditingTranscriptSegment,
                      !isSearchFocused,
                      viewModel.transcriptSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return
                }
                withAnimation(.easeInOut(duration: 0.18)) {
                    proxy.scrollTo(nextActiveID, anchor: .center)
                }
            }
            .onChange(of: syncScrollTrigger) { _, _ in
                let targetID: UUID? = {
                    if let activeID = viewModel.activeTranscriptSegmentID {
                        return activeID
                    }
                    let current = viewModel.state.currentTime
                    let timed = viewModel.transcriptSegments.compactMap { seg -> (UUID, Double)? in
                        guard let start = seg.startSec else { return nil }
                        return (seg.id, start + doc.syncOffsetSec)
                    }.sorted { $0.1 < $1.1 }
                    if let lastBefore = timed.last(where: { $0.1 <= current }) {
                        return lastBefore.0
                    }
                    return timed.first?.0
                }()
                guard let targetID else { return }
                viewModel.selectedTranscriptSegmentID = targetID
                withAnimation(.easeInOut(duration: 0.22)) {
                    proxy.scrollTo(targetID, anchor: .center)
                }
            }
            .onChange(of: focusedMatchID) { _, nextMatchID in
                guard let nextMatchID else { return }
                withAnimation(.easeInOut(duration: 0.18)) {
                    proxy.scrollTo(nextMatchID, anchor: .center)
                }
            }
        }
    }

    // MARK: - Empty States

    private var honestEmptyTranscriptState: some View {
        ContentUnavailableView {
            Label("No Transcript Available", systemImage: "doc.text")
        } description: {
            Text("No transcript has been imported or created for this media. Automatic speech transcription is not used.")
        } actions: {
            HStack(spacing: 8) {
                Button("Import TXT / SRT / VTT…") {
                    presentNativeImportOrFallback()
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("transcript.empty.import")

                Button("Create Manual Transcript") {
                    _ = viewModel.createManualTranscript()
                    isAddingSegment = true
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("transcript.empty.createManual")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func emptySegmentsState(doc: TranscriptDocument) -> some View {
        ContentUnavailableView {
            Label("Transcript Has No Segments", systemImage: "text.badge.plus")
        } description: {
            Text("Add segments manually with optional timestamps, or import an external TXT, SRT, VTT, or ASS file.")
        } actions: {
            Button("Add First Segment") {
                isAddingSegment = true
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func presentNativeImportOrFallback() {
        onImportTranscriptPanel()
    }

    private static func formatSignedOffset(_ seconds: Double) -> String {
        if abs(seconds) < 0.005 { return "0.0s" }
        let sign = seconds >= 0 ? "+" : "−"
        return String(format: "%@%.2fs", sign, abs(seconds))
    }
}

// MARK: - Segment Row

private struct TranscriptSegmentRowView: View {
    @ObservedObject var viewModel: PlayerViewModel
    let segment: TranscriptSegment
    let syncOffsetSec: Double
    let isActive: Bool
    let isSelected: Bool
    let isSearchMatch: Bool
    let isFocusedSearchMatch: Bool
    let isRepeating: Bool
    let searchQuery: String
    var isEditorFocused: FocusState<Bool>.Binding
    let onRequestStudyComposer: (SegmentStudyActionKind) -> Void

    private var isBeingEdited: Bool {
        viewModel.isEditingTranscriptSegment && viewModel.editingTranscriptSegmentID == segment.id
    }

    private var effectiveStart: Double? {
        segment.effectiveStart(offset: syncOffsetSec)
    }

    private var canSeek: Bool {
        guard let eff = effectiveStart else { return false }
        let dur = viewModel.state.duration
        if dur > 0 { return eff >= -0.05 && eff <= dur + 0.05 }
        return eff >= 0
    }

    private var canRepeat: Bool {
        segment.effectiveRepeatInterval(
            offset: syncOffsetSec,
            mediaDuration: viewModel.state.duration > 0 ? viewModel.state.duration : nil
        ) != nil
    }

    private var outOfBoundsWarning: String? {
        guard let eff = effectiveStart else { return nil }
        if eff < 0 {
            return "Offset places start before 00:00 (\(String(format: "%.1fs", eff)))"
        }
        let dur = viewModel.state.duration
        if dur > 0 && eff > dur {
            return "Offset exceeds media duration (\(TimecodeFormatter.format(eff)))"
        }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if isActive {
                    Label("Playing", systemImage: "speaker.wave.2.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .accessibilityLabel("Currently playing segment")
                }

                if let eff = effectiveStart {
                    let displayTime = max(0, eff)
                    if canSeek {
                        Button {
                            Task { await viewModel.seekToTranscriptSegment(segment) }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "play.fill")
                                    .font(.caption2)
                                Text(TimecodeFormatter.format(displayTime))
                                    .font(.caption.monospacedDigit().weight(.semibold))
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.14), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .help("Jump playback to \(TimecodeFormatter.format(displayTime))")
                        .accessibilityLabel("Seek to \(TimecodeFormatter.format(displayTime))")
                        .accessibilityIdentifier("transcript.segment.seek.\(segment.sortOrder)")
                    } else {
                        Label(TimecodeFormatter.format(displayTime), systemImage: "exclamationmark.triangle")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.orange)
                    }
                } else {
                    Text("Untimed")
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.16), in: Capsule())
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Untimed segment")
                }

                if let warn = outOfBoundsWarning {
                    Text(warn)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                actionCluster
            }

            if isBeingEdited {
                inlineEditor
            } else {
                Text(highlightedAttributedText(segment.text, query: searchQuery))
                    .font(.callout)
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(9)
        .background(rowBackground, in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            HStack(spacing: 0) {
                if isActive {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.accentColor)
                        .frame(width: 4)
                        .padding(.vertical, 4)
                }
                Spacer()
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(rowBorderColor, lineWidth: isActive || isFocusedSearchMatch ? 1.5 : 1)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            viewModel.selectedTranscriptSegmentID = segment.id
            if canSeek && !isBeingEdited {
                Task { await viewModel.seekToTranscriptSegment(segment) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("transcript.segment.\(segment.sortOrder)")
    }

    private var rowBackground: Color {
        if isFocusedSearchMatch {
            return Color.orange.opacity(0.16)
        } else if isActive {
            return Color.accentColor.opacity(0.11)
        } else if isSelected {
            return Color(nsColor: .selectedContentBackgroundColor).opacity(0.14)
        }
        return Color(nsColor: .textBackgroundColor)
    }

    private var rowBorderColor: Color {
        if isFocusedSearchMatch { return .orange }
        if isActive { return .accentColor }
        if isSearchMatch { return .orange.opacity(0.55) }
        return Color.primary.opacity(0.10)
    }

    private var actionCluster: some View {
        HStack(spacing: 4) {
            Button {
                viewModel.copyTranscriptSegmentText(segment)
            } label: {
                Image(systemName: "doc.on.doc")
            }
            .buttonStyle(.borderless)
            .help("Copy Segment Text")
            .accessibilityLabel("Copy Segment Text")

            Button {
                Task { await viewModel.toggleRepeatTranscriptSegment(segment) }
            } label: {
                Image(systemName: isRepeating ? "repeat.1.circle.fill" : "repeat.1")
                    .foregroundStyle(isRepeating ? Color.accentColor : (canRepeat ? Color.primary : Color.secondary.opacity(0.4)))
            }
            .buttonStyle(.borderless)
            .disabled(!canRepeat && !isRepeating)
            .help(canRepeat ? "Repeat This Segment" : "Repeat unavailable (requires valid timed start and end)")
            .accessibilityLabel(isRepeating ? "Stop Segment Repeat" : "Repeat Segment")
            .accessibilityIdentifier("transcript.segment.repeat.\(segment.sortOrder)")

            Menu {
                Button("Add Timestamped Note") { onRequestStudyComposer(.note) }
                Button("Add Bookmark") {
                    if segment.isTimed {
                        _ = viewModel.createBookmarkFromTranscriptSegment(segment)
                    } else {
                        onRequestStudyComposer(.bookmark)
                    }
                }
                Button("Add Question Marker…") { onRequestStudyComposer(.question) }
                Button("Add Flashcard…") { onRequestStudyComposer(.flashcard) }

                Divider()

                Button("Edit Segment…") {
                    viewModel.beginEditingTranscriptSegment(segment)
                }
                Button("Move Up") {
                    viewModel.moveTranscriptSegment(segment, offset: -1)
                }
                .disabled(segment.sortOrder == 0)
                Button("Move Down") {
                    viewModel.moveTranscriptSegment(segment, offset: 1)
                }
                .disabled(segment.sortOrder >= viewModel.transcriptSegments.count - 1)

                Divider()

                Button("Delete Segment", role: .destructive) {
                    viewModel.deleteTranscriptSegment(segment)
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .help("Segment Study & Edit Actions")
            .accessibilityLabel("Segment Actions")
        }
    }

    private var inlineEditor: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                TextField("Start", text: $viewModel.editingTranscriptDraftStartText)
                    .textFieldStyle(.roundedBorder)
                    .focused(isEditorFocused)
                    .onChange(of: viewModel.editingTranscriptDraftStartText) { _, _ in
                        viewModel.hasUnsavedTranscriptEdits = true
                    }
                TextField("End", text: $viewModel.editingTranscriptDraftEndText)
                    .textFieldStyle(.roundedBorder)
                    .focused(isEditorFocused)
                    .onChange(of: viewModel.editingTranscriptDraftEndText) { _, _ in
                        viewModel.hasUnsavedTranscriptEdits = true
                    }
                Button("Clear Timing") {
                    viewModel.editingTranscriptDraftStartText = ""
                    viewModel.editingTranscriptDraftEndText = ""
                    viewModel.hasUnsavedTranscriptEdits = true
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            TextEditor(text: $viewModel.editingTranscriptDraftText)
                .font(.callout)
                .frame(minHeight: 54, maxHeight: 110)
                .padding(4)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.accentColor.opacity(0.5)))
                .focused(isEditorFocused)
                .onChange(of: viewModel.editingTranscriptDraftText) { _, _ in
                    viewModel.hasUnsavedTranscriptEdits = true
                }

            HStack {
                Button("Cancel") {
                    viewModel.cancelEditingTranscriptSegment()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Spacer()
                Button("Save Edit") {
                    _ = viewModel.commitEditingTranscriptSegment()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
    }

    private func highlightedAttributedText(_ source: String, query: String) -> AttributedString {
        var attributed = AttributedString(source)
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return attributed }

        var searchStart = attributed.startIndex
        while searchStart < attributed.endIndex,
              let range = attributed[searchStart..<attributed.endIndex].range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) {
            attributed[range].backgroundColor = .yellow.opacity(0.35)
            attributed[range].font = .callout.weight(.semibold)
            searchStart = range.upperBound
        }
        return attributed
    }
}

// MARK: - Import Confirmation & Study Item Sheets

private struct TranscriptImportConfirmationSheet: View {
    @ObservedObject var viewModel: PlayerViewModel
    let pending: PendingTranscriptImport

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(
                pending.willReplaceExisting ? "Replace Existing Transcript?" : "Review Transcript Import",
                systemImage: "doc.text.magnifyingglass"
            )
            .font(.headline)

            Text("File: \(pending.fileURL.lastPathComponent) (\(pending.result.format.displayTitle))")
                .font(.callout.weight(.medium))

            Text("Parsed \(pending.segments.count) segment(s): \(pending.result.timedCount) timed, \(pending.result.untimedCount) untimed.")
                .font(.callout)
                .foregroundStyle(.secondary)

            if pending.willReplaceExisting {
                Text("Replacing clears old transcript-segment links on existing notes and flashcards while keeping every note, flashcard, bookmark, and timestamp intact.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if !pending.result.diagnostics.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(pending.result.diagnostics.prefix(20)) { diag in
                            Text(diag.lineNumber.map { "Line \($0): \(diag.message)" } ?? diag.message)
                                .font(.caption)
                                .foregroundStyle(diag.severity == .warning ? .orange : .secondary)
                        }
                    }
                }
                .frame(maxHeight: 130)
            }

            HStack {
                Button("Cancel") {
                    viewModel.cancelPendingTranscriptImport()
                }
                .buttonStyle(.bordered)
                Spacer()
                Button(pending.willReplaceExisting ? "Replace Transcript" : "Import Transcript") {
                    viewModel.confirmPendingTranscriptImport()
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("transcript.import.confirm")
            }
        }
        .padding(18)
        .frame(width: 440)
    }
}

private enum SegmentStudyActionKind: String, Identifiable {
    case note
    case bookmark
    case question
    case flashcard
    var id: String { rawValue }
}

private struct SegmentStudyComposerRequest: Identifiable {
    let id = UUID()
    let kind: SegmentStudyActionKind
    let segment: TranscriptSegment
}

private struct TranscriptStudyItemSheet: View {
    @ObservedObject var viewModel: PlayerViewModel
    let request: SegmentStudyComposerRequest
    @Environment(\.dismiss) private var dismiss

    @State private var primaryText: String = ""
    @State private var secondaryText: String = ""
    @State private var explicitTimeText: String = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(sheetTitle)
                .font(.headline)

            if request.segment.isTimed,
               let eff = request.segment.effectiveStart(offset: viewModel.activeTranscript?.syncOffsetSec ?? 0) {
                Text("Media Timestamp: \(TimecodeFormatter.format(max(0, eff)))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Untimed segment: enter or confirm an explicit timestamp before linking.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    HStack {
                        TextField("Timestamp (MM:SS)", text: $explicitTimeText)
                            .textFieldStyle(.roundedBorder)
                            .focused($focused)
                        LiveClockActionButton(clock: viewModel.playbackClock, prefix: "Use Current (", suffix: ")") { current in
                            explicitTimeText = PlayerViewModel.formatEditableTimestamp(current)
                        }
                    }
                }
            }

            TextField(primaryPlaceholder, text: $primaryText)
                .textFieldStyle(.roundedBorder)
                .focused($focused)

            if request.kind != .bookmark {
                TextEditor(text: $secondaryText)
                    .font(.callout)
                    .frame(height: 90)
                    .padding(4)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.14)))
                    .focused($focused)
            }

            HStack {
                Button("Cancel") { dismiss() }
                    .buttonStyle(.bordered)
                Spacer()
                Button("Save") { saveItem() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
        .frame(width: 400)
        .onAppear {
            explicitTimeText = PlayerViewModel.formatEditableTimestamp(viewModel.state.currentTime)
            if request.kind == .note {
                primaryText = String(request.segment.text.prefix(48))
                secondaryText = request.segment.text
            } else if request.kind == .bookmark {
                primaryText = String(request.segment.text.prefix(64))
            } else {
                secondaryText = request.segment.text
            }
        }
        .onChange(of: focused) { _, val in
            Task { @MainActor in
                if viewModel.isTextEditingFocused != val {
                    viewModel.isTextEditingFocused = val
                }
            }
        }
        .onDisappear {
            Task { @MainActor in
                if viewModel.isTextEditingFocused {
                    viewModel.isTextEditingFocused = false
                }
            }
        }
    }

    private var sheetTitle: String {
        switch request.kind {
        case .note: "New Note from Transcript Segment"
        case .bookmark: "Bookmark at Transcript Segment"
        case .question: "Manual Question Marker"
        case .flashcard: "Manual Flashcard from Segment"
        }
    }

    private var primaryPlaceholder: String {
        switch request.kind {
        case .note: "Note title"
        case .bookmark: "Bookmark title"
        case .question: "Your question prompt"
        case .flashcard: "Flashcard front (your prompt)"
        }
    }

    private func saveItem() {
        let fallbackTS = request.segment.isTimed
            ? nil
            : PlayerViewModel.parseFlexibleTimestampInput(explicitTimeText)
        guard request.segment.isTimed || fallbackTS != nil else { return }

        switch request.kind {
        case .note:
            _ = viewModel.createNoteFromTranscriptSegment(
                request.segment,
                title: primaryText,
                bodyMarkdown: secondaryText,
                explicitFallbackTimestamp: fallbackTS
            )
        case .bookmark:
            _ = viewModel.createBookmarkFromTranscriptSegment(
                request.segment,
                explicitFallbackTimestamp: fallbackTS
            )
        case .question:
            _ = viewModel.createQuestionFromTranscriptSegment(
                request.segment,
                promptText: primaryText,
                answerText: secondaryText,
                explicitFallbackTimestamp: fallbackTS
            )
        case .flashcard:
            _ = viewModel.createFlashcardFromTranscriptSegment(
                request.segment,
                frontText: primaryText,
                backText: secondaryText,
                explicitFallbackTimestamp: fallbackTS
            )
        }
        dismiss()
    }
}
