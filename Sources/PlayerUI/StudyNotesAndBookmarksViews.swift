import AppKit
import DesignSystem
import Domain
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Study Notes Tab

private struct NoteDraftTimestampLabel: View {
    @ObservedObject var clock: PlaybackClockModel
    @ObservedObject var viewModel: PlayerViewModel

    var body: some View {
        Text("Add Note at \(TimecodeFormatter.format(viewModel.hasUnsavedNoteDraft ? viewModel.pendingNoteDraftTimestamp : clock.currentTime))")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
    }
}

public struct StudyNotesTabView: View {
    @ObservedObject public var viewModel: PlayerViewModel
    @State private var searchQuery: String = ""
    @State private var selectedCategory: String = "All"
    @State private var sortOrder: StudySortOrder = .timestampAscending
    @State private var draftCategory: String = "Lecture"
    @State private var draftTagsText: String = ""
    @State private var draftColor: StudyColorToken = .slate
    @State private var editingNote: StudyNote?
    @FocusState private var isComposerFocused: Bool

    public init(viewModel: PlayerViewModel) {
        self.viewModel = viewModel
    }

    private var filteredNotes: [StudyNote] {
        viewModel.searchNotes(query: searchQuery, category: selectedCategory, sort: sortOrder)
    }

    private var availableCategories: [String] {
        let cats = Set(viewModel.studyNotes.map(\.category)).filter { !$0.isEmpty }
        return ["All"] + cats.sorted()
    }

    public var body: some View {
        VStack(spacing: 0) {
            composerSection
            Divider()
            searchAndFilterBar
            Divider()
            notesList
        }
        .onChange(of: isComposerFocused) { _, focused in
            viewModel.isTextEditingFocused = focused
        }
        .onDisappear {
            Task { @MainActor in
                if viewModel.isTextEditingFocused {
                    viewModel.isTextEditingFocused = false
                }
                if viewModel.hasUnsavedNoteDraft {
                    viewModel.saveUnsavedNoteDraftIfNeeded()
                }
            }
        }
        .sheet(item: $editingNote) { note in
            EditStudyNoteSheet(viewModel: viewModel, note: note)
        }
    }

    private var composerSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                NoteDraftTimestampLabel(clock: viewModel.playbackClock, viewModel: viewModel)
                Spacer()
                Button("Capture Time") {
                    viewModel.pendingNoteDraftTimestamp = StudyTimestampValidator.sanitize(viewModel.state.currentTime)
                    viewModel.hasUnsavedNoteDraft = true
                }
                .buttonStyle(.borderless)
                .font(.caption)
            }

            TextField("Optional note title", text: $viewModel.pendingNoteDraftTitle)
                .textFieldStyle(.roundedBorder)
                .focused($isComposerFocused)
                .onChange(of: viewModel.pendingNoteDraftTitle) { _, _ in
                    viewModel.hasUnsavedNoteDraft = true
                }
                .accessibilityIdentifier("study.note.titleField")

            TextEditor(text: $viewModel.pendingNoteDraftBody)
                .font(.callout)
                .frame(height: 68)
                .padding(4)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.12)))
                .focused($isComposerFocused)
                .onChange(of: viewModel.pendingNoteDraftBody) { _, _ in
                    viewModel.hasUnsavedNoteDraft = true
                }
                .accessibilityLabel("Timestamped Note Body")
                .accessibilityIdentifier("study.note.bodyEditor")

            HStack(spacing: 6) {
                TextField("Category", text: $draftCategory)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 92)
                    .focused($isComposerFocused)

                TextField("Tags (comma-separated)", text: $draftTagsText)
                    .textFieldStyle(.roundedBorder)
                    .focused($isComposerFocused)

                Button("Save Note") {
                    let ts = viewModel.hasUnsavedNoteDraft ? viewModel.pendingNoteDraftTimestamp : viewModel.state.currentTime
                    _ = viewModel.saveNote(
                        timestampSec: ts,
                        title: viewModel.pendingNoteDraftTitle,
                        bodyMarkdown: viewModel.pendingNoteDraftBody,
                        category: draftCategory,
                        tags: StudyTimestampValidator.parseTagsCSV(draftTagsText),
                        colorToken: draftColor
                    )
                    draftTagsText = ""
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(
                    viewModel.pendingNoteDraftBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                        viewModel.pendingNoteDraftTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                )
                .accessibilityIdentifier("study.note.save")
            }
        }
        .padding(12)
    }

    private var searchAndFilterBar: some View {
        HStack(spacing: 6) {
            TextField("Search Arabic / English notes…", text: $searchQuery)
                .textFieldStyle(.roundedBorder)
                .focused($isComposerFocused)
                .accessibilityIdentifier("study.note.search")

            Picker("Category", selection: $selectedCategory) {
                ForEach(availableCategories, id: \.self) { cat in
                    Text(cat).tag(cat)
                }
            }
            .labelsHidden()
            .frame(width: 88)

            Menu {
                ForEach(StudySortOrder.allCases) { order in
                    Button(order.displayTitle) { sortOrder = order }
                }
                Divider()
                ForEach(StudyExportFormat.allCases) { fmt in
                    Button("Export \(fmt.displayTitle)…") {
                        presentStudyExportPanel(viewModel: viewModel, format: fmt)
                    }
                }
            } label: {
                Image(systemName: "square.and.arrow.up")
            }
            .help("Sort & Export Notes and Bookmarks")
            .accessibilityLabel("Sort and Export Notes")
            .accessibilityIdentifier("study.note.exportMenu")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var notesList: some View {
        Group {
            if filteredNotes.isEmpty {
                ContentUnavailableView {
                    Label("No Notes Yet", systemImage: "note.text")
                } description: {
                    Text(searchQuery.isEmpty ? "Write a manual timestamped note above while watching or paused." : "No notes match \"\(searchQuery)\".")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(filteredNotes) { note in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Button {
                                    Task { await viewModel.jumpToStudyTimestamp(note.timestampSec) }
                                } label: {
                                    Label(TimecodeFormatter.format(note.timestampSec), systemImage: note.colorToken.systemImage)
                                        .font(.caption.monospacedDigit().weight(.semibold))
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)

                                Text(note.effectiveTitle)
                                    .font(.callout.weight(.semibold))
                                    .lineLimit(1)

                                Spacer()

                                Button {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(note.bodyMarkdown, forType: .string)
                                } label: {
                                    Image(systemName: "doc.on.doc")
                                }
                                .buttonStyle(.borderless)
                                .help("Copy Note Text")
                                .accessibilityLabel("Copy Note")

                                Button {
                                    editingNote = note
                                } label: {
                                    Image(systemName: "pencil")
                                }
                                .buttonStyle(.borderless)
                                .help("Edit Note")
                                .accessibilityLabel("Edit Note")

                                Button(role: .destructive) {
                                    viewModel.deleteNote(note)
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                                .help("Delete Note")
                                .accessibilityLabel("Delete Note")
                            }

                            Text(note.bodyMarkdown)
                                .font(.callout)
                                .foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)

                            HStack(spacing: 6) {
                                Text(note.category)
                                    .font(.caption2)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.primary.opacity(0.08), in: Capsule())

                                ForEach(note.tags, id: \.self) { tag in
                                    Text("#\(tag)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                .listStyle(.inset)
            }
        }
    }
}

private struct EditStudyNoteSheet: View {
    @ObservedObject var viewModel: PlayerViewModel
    let note: StudyNote
    @Environment(\.dismiss) private var dismiss

    @State private var title: String
    @State private var bodyText: String
    @State private var category: String
    @State private var tagsText: String
    @State private var color: StudyColorToken
    @FocusState private var focused: Bool

    init(viewModel: PlayerViewModel, note: StudyNote) {
        self.viewModel = viewModel
        self.note = note
        _title = State(initialValue: note.title)
        _bodyText = State(initialValue: note.bodyMarkdown)
        _category = State(initialValue: note.category)
        _tagsText = State(initialValue: note.tags.joined(separator: ", "))
        _color = State(initialValue: note.colorToken)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Edit Note (\(TimecodeFormatter.format(note.timestampSec)))")
                .font(MVPDesignTokens.Typography.title)

            TextField("Title", text: $title)
                .textFieldStyle(.roundedBorder)
                .focused($focused)

            TextEditor(text: $bodyText)
                .frame(minHeight: 140)
                .padding(4)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.15)))
                .focused($focused)

            HStack {
                TextField("Category", text: $category)
                    .textFieldStyle(.roundedBorder)
                TextField("Tags", text: $tagsText)
                    .textFieldStyle(.roundedBorder)
                Picker("Color", selection: $color) {
                    ForEach(StudyColorToken.allCases) { token in
                        Label(token.displayName, systemImage: token.systemImage).tag(token)
                    }
                }
                .frame(width: 120)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Save Changes") {
                    _ = viewModel.saveNote(
                        existing: note,
                        title: title,
                        bodyMarkdown: bodyText,
                        category: category,
                        tags: StudyTimestampValidator.parseTagsCSV(tagsText),
                        colorToken: color
                    )
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 480)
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

// MARK: - Bookmarks Tab

public struct StudyBookmarksTabView: View {
    @ObservedObject public var viewModel: PlayerViewModel
    @State private var titleInput: String = ""
    @State private var detailsInput: String = ""
    @State private var categoryInput: String = "High-Yield"
    @State private var colorToken: StudyColorToken = .amber
    @State private var searchQuery: String = ""
    @State private var sortOrder: StudySortOrder = .timestampAscending
    @State private var capturedTimestamp: TimeInterval?
    @State private var editingBookmark: MediaBookmark?
    @FocusState private var isFocused: Bool

    public init(viewModel: PlayerViewModel) {
        self.viewModel = viewModel
    }

    private var bookmarks: [MediaBookmark] {
        viewModel.searchBookmarks(query: searchQuery, sort: sortOrder)
    }

    public var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Bookmark at \(TimecodeFormatter.format(capturedTimestamp ?? viewModel.state.currentTime))")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Capture Current Time") {
                        capturedTimestamp = StudyTimestampValidator.sanitize(viewModel.state.currentTime)
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                }

                TextField("Bookmark title", text: $titleInput)
                    .textFieldStyle(.roundedBorder)
                    .focused($isFocused)
                    .onChange(of: titleInput) { _, newValue in
                        if !newValue.isEmpty && capturedTimestamp == nil {
                            capturedTimestamp = StudyTimestampValidator.sanitize(viewModel.state.currentTime)
                        }
                    }
                    .accessibilityIdentifier("study.bookmark.titleField")

                HStack(spacing: 6) {
                    TextField("Category", text: $categoryInput)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 95)
                        .focused($isFocused)

                    Picker("Color", selection: $colorToken) {
                        ForEach(StudyColorToken.allCases) { token in
                            Label(token.displayName, systemImage: token.systemImage).tag(token)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 100)

                    Button("Add Bookmark") {
                        _ = viewModel.addQuickBookmark(
                            title: titleInput,
                            details: detailsInput,
                            category: categoryInput,
                            color: colorToken,
                            capturedTimestamp: capturedTimestamp
                        )
                        titleInput = ""
                        detailsInput = ""
                        capturedTimestamp = nil
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .accessibilityIdentifier("study.bookmark.add")
                }

                TextField("Optional description", text: $detailsInput)
                    .textFieldStyle(.roundedBorder)
                    .focused($isFocused)
            }
            .padding(12)

            Divider()

            HStack(spacing: 6) {
                TextField("Search bookmarks…", text: $searchQuery)
                    .textFieldStyle(.roundedBorder)
                    .focused($isFocused)
                Menu {
                    ForEach(StudySortOrder.allCases) { order in
                        Button(order.displayTitle) { sortOrder = order }
                    }
                    Divider()
                    ForEach(StudyExportFormat.allCases) { fmt in
                        Button("Export \(fmt.displayTitle)…") {
                            presentStudyExportPanel(viewModel: viewModel, format: fmt)
                        }
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down.circle")
                }
                .accessibilityLabel("Sort and Export Bookmarks")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider()

            if bookmarks.isEmpty {
                ContentUnavailableView {
                    Label("No Bookmarks", systemImage: "bookmark")
                } description: {
                    Text("Click + Bookmark or press ⌘B at any key moment to jump back instantly.")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(bookmarks) { bm in
                        HStack(alignment: .top, spacing: 8) {
                            Button {
                                Task { await viewModel.jumpToStudyTimestamp(bm.timestampSec) }
                            } label: {
                                Label(TimecodeFormatter.format(bm.timestampSec), systemImage: bm.colorToken.systemImage)
                                    .font(.caption.monospacedDigit().weight(.semibold))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(bm.title)
                                    .font(.callout.weight(.medium))
                                if !bm.details.isEmpty {
                                    Text(bm.details)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Text("\(bm.category) · \(bm.colorToken.displayName)")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                            Spacer()

                            Button { editingBookmark = bm } label: {
                                Image(systemName: "pencil")
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Edit Bookmark")

                            Button(role: .destructive) {
                                viewModel.deleteBookmark(bm)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Delete Bookmark")
                        }
                        .padding(.vertical, 3)
                    }
                }
                .listStyle(.inset)
            }
        }
        .onChange(of: isFocused) { _, val in viewModel.isTextEditingFocused = val }
        .onDisappear {
            Task { @MainActor in
                if viewModel.isTextEditingFocused {
                    viewModel.isTextEditingFocused = false
                }
            }
        }
        .sheet(item: $editingBookmark) { bm in
            EditBookmarkSheet(viewModel: viewModel, bookmark: bm)
        }
    }
}

private struct EditBookmarkSheet: View {
    @ObservedObject var viewModel: PlayerViewModel
    @State var bookmark: MediaBookmark
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Edit Bookmark (\(TimecodeFormatter.format(bookmark.timestampSec)))")
                .font(MVPDesignTokens.Typography.title)
            TextField("Title", text: $bookmark.title)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
            TextField("Description", text: $bookmark.details)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
            HStack {
                TextField("Category", text: $bookmark.category)
                    .textFieldStyle(.roundedBorder)
                    .focused($focused)
                Picker("Color", selection: $bookmark.colorToken) {
                    ForEach(StudyColorToken.allCases) { token in
                        Label(token.displayName, systemImage: token.systemImage).tag(token)
                    }
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Save") {
                    viewModel.saveBookmark(bookmark)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 400)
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

@MainActor
public func presentStudyExportPanel(viewModel: PlayerViewModel, format: StudyExportFormat) {
    let panel = NSSavePanel()
    panel.canCreateDirectories = true
    let baseName = (viewModel.activeMediaItem?.title ?? "StudyExport")
        .replacingOccurrences(of: "/", with: "-")
    panel.nameFieldStringValue = "\(baseName)-Study.\(format.fileExtension)"
    if let ut = UTType(filenameExtension: format.fileExtension) {
        panel.allowedContentTypes = [ut]
    }
    if panel.runModal() == .OK, let dest = panel.url {
        do {
            try viewModel.exportStudyData(format: format, to: dest)
        } catch {
            viewModel.persistenceWarningBanner = "Export failed: \(error.localizedDescription)"
        }
    }
}
