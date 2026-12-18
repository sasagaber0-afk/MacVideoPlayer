import AppKit
import DesignSystem
import Domain
import SwiftUI
import UniformTypeIdentifiers

public struct MediaLibraryView: View {
    @ObservedObject public var viewModel: PlayerViewModel

    @State private var isAddCollectionSheetPresented = false
    @State private var newCollectionKind: LibraryCollectionKind = .course
    @State private var newCollectionParentID: UUID?
    @State private var newCollectionName: String = ""

    public init(viewModel: PlayerViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        GeometryReader { geo in
            let isCompact = geo.size.width < 760
            Group {
                if isCompact {
                    VStack(spacing: 0) {
                        compactFilterBar
                        Divider()
                        mainContent
                    }
                } else {
                    HSplitView {
                        sidebar
                            .frame(minWidth: 210, idealWidth: 230, maxWidth: 270)
                        mainContent
                            .frame(minWidth: 480)
                    }
                }
            }
        }
        .frame(minWidth: 520, minHeight: 380)
        .environment(\.mvpMaterialFallback, viewModel.preferences.materialFallback)
        .onAppear {
            viewModel.refreshLibrary()
        }
        .overlay {
            if isAddCollectionSheetPresented {
                ZStack {
                    Color.black.opacity(0.35)
                        .ignoresSafeArea()
                        .onTapGesture {
                            isAddCollectionSheetPresented = false
                        }
                    addCollectionSheet
                        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
                        )
                        .shadow(color: .black.opacity(0.28), radius: 20, y: 8)
                }
            }
        }
    }

    private var compactFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(LibrarySmartFilter.allCases) { filter in
                    Button {
                        viewModel.setLibraryFilter(filter)
                    } label: {
                        Label(filter.displayTitle, systemImage: filter.systemImage)
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                viewModel.librarySelectedCollectionID == nil && viewModel.libraryFilter == filter
                                    ? Color.accentColor.opacity(0.2)
                                    : Color.primary.opacity(0.08),
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                }
                Button("Add Folder…") {
                    presentAddWatchedFolderPanel()
                }
                .controlSize(.small)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }

    private var sidebar: some View {
        List {
            Section("Library") {
                ForEach(LibrarySmartFilter.allCases) { filter in
                    Button {
                        viewModel.setLibraryFilter(filter)
                    } label: {
                        Label(filter.displayTitle, systemImage: filter.systemImage)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 2)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(
                        viewModel.librarySelectedCollectionID == nil && viewModel.libraryFilter == filter
                            ? Color.accentColor.opacity(0.18)
                            : Color.clear
                    )
                }
            }

            Section {
                ForEach(viewModel.watchedFolders) { folder in
                    HStack(spacing: 6) {
                        Image(systemName: "folder.badge.gearshape")
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(folder.displayName)
                                .font(.caption.weight(.medium))
                                .lineLimit(1)
                            if let last = folder.lastScannedAt {
                                Text("Scanned \(last, style: .relative) ago")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                    }
                    .contextMenu {
                        Button("Rescan Folder") {
                            viewModel.rescanWatchedFolders(folderID: folder.id)
                        }
                        Button("Remove Watched Folder (Keep Files)", role: .destructive) {
                            viewModel.removeWatchedFolder(folder)
                        }
                    }
                }
                Button {
                    presentAddWatchedFolderPanel()
                } label: {
                    Label("Add Watched Folder…", systemImage: "folder.badge.plus")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("library.addWatchedFolder")
            } header: {
                HStack {
                    Text("Watched Folders")
                    Spacer()
                    if !viewModel.watchedFolders.isEmpty {
                        Button {
                            viewModel.rescanWatchedFolders()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.caption)
                        }
                        .buttonStyle(.plain)
                        .help("Rescan All Folders")
                    }
                }
            }

            Section {
                let courses = viewModel.libraryCollections.filter { $0.kind == .course }
                let subjects = viewModel.libraryCollections.filter { $0.kind == .subject }
                ForEach(courses) { course in
                    collectionSidebarRow(course, indent: 0)
                    ForEach(subjects.filter { $0.parentID == course.id }) { subject in
                        collectionSidebarRow(subject, indent: 14)
                    }
                }
                ForEach(subjects.filter { $0.parentID == nil }) { orphanSubject in
                    collectionSidebarRow(orphanSubject, indent: 0)
                }
                HStack(spacing: 8) {
                    Button("+ Course") {
                        newCollectionKind = .course
                        newCollectionParentID = nil
                        newCollectionName = ""
                        isAddCollectionSheetPresented = true
                    }
                    .font(.caption)
                    .buttonStyle(.plain)
                    Button("+ Subject") {
                        newCollectionKind = .subject
                        newCollectionParentID = courses.first?.id
                        newCollectionName = ""
                        isAddCollectionSheetPresented = true
                    }
                    .font(.caption)
                    .buttonStyle(.plain)
                }
            } header: {
                Text("Courses & Subjects")
            }

            Section {
                let others = viewModel.libraryCollections.filter { $0.kind == .collection || $0.kind == .playlist }
                ForEach(others) { col in
                    collectionSidebarRow(col, indent: 0)
                }
                HStack(spacing: 8) {
                    Button("+ Collection") {
                        newCollectionKind = .collection
                        newCollectionParentID = nil
                        newCollectionName = ""
                        isAddCollectionSheetPresented = true
                    }
                    .font(.caption)
                    .buttonStyle(.plain)
                    Button("+ Playlist") {
                        newCollectionKind = .playlist
                        newCollectionParentID = nil
                        newCollectionName = ""
                        isAddCollectionSheetPresented = true
                    }
                    .font(.caption)
                    .buttonStyle(.plain)
                }
            } header: {
                Text("Collections & Playlists")
            }
        }
        .listStyle(.sidebar)
    }

    @ViewBuilder
    private func collectionSidebarRow(_ col: LibraryCollectionRecord, indent: CGFloat) -> some View {
        Button {
            viewModel.selectLibraryCollection(col.id)
        } label: {
            Label(col.name, systemImage: col.kind.systemImage)
                .font(.caption)
                .lineLimit(1)
                .padding(.leading, indent)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(
            viewModel.librarySelectedCollectionID == col.id
                ? Color.accentColor.opacity(0.18)
                : Color.clear
        )
        .contextMenu {
            if col.kind == .course {
                Button("Add Subject Under Course…") {
                    newCollectionKind = .subject
                    newCollectionParentID = col.id
                    newCollectionName = ""
                    isAddCollectionSheetPresented = true
                }
            }
            Button("Delete \(col.kind.displayTitle) (Keep Files)", role: .destructive) {
                viewModel.deleteLibraryCollection(col)
            }
        }
    }

    private var mainContent: some View {
        VStack(spacing: 0) {
            topToolbar
            Divider()

            if viewModel.libraryScanProgress.isScanning {
                scanProgressBanner
                Divider()
            } else if viewModel.libraryScanProgress.needsReviewCount > 0 {
                needsReviewBanner
                Divider()
            }

            if viewModel.libraryFilter == .duplicates && viewModel.librarySelectedCollectionID == nil {
                duplicatesContent
            } else if viewModel.libraryItems.isEmpty {
                emptyState
            } else if viewModel.libraryViewMode == .grid {
                gridContent
            } else {
                listContent
            }
        }
    }

    private var topToolbar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField(
                    "Search lectures, courses, or paths…",
                    text: Binding(
                        get: { viewModel.librarySearchQuery },
                        set: { viewModel.scheduleLibrarySearchQuery($0) }
                    )
                )
                .textFieldStyle(.plain)
                .accessibilityIdentifier("library.searchField")
                if !viewModel.librarySearchQuery.isEmpty {
                    Button {
                        viewModel.setLibrarySearchQuery("")
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            Picker(
                "Sort",
                selection: Binding(
                    get: { viewModel.librarySort },
                    set: { viewModel.setLibrarySort($0) }
                )
            ) {
                ForEach(LibrarySortOption.allCases) { opt in
                    Text(opt.displayTitle).tag(opt)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .frame(maxWidth: 150)

            Picker("View", selection: $viewModel.libraryViewMode) {
                ForEach(LibraryViewMode.allCases) { mode in
                    Image(systemName: mode.systemImage).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 74)
            .accessibilityIdentifier("library.viewModePicker")

            Button("Done") {
                viewModel.isLibraryPresented = false
            }
            .keyboardShortcut(.cancelAction)
            .accessibilityIdentifier("library.closeButton")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var scanProgressBanner: some View {
        HStack(spacing: 10) {
            ProgressView()
                .controlSize(.small)
            Text("Scanning \(viewModel.libraryScanProgress.folderName)… \(viewModel.libraryScanProgress.scannedFiles) media file(s) checked (\(viewModel.libraryScanProgress.discoveredMedia) new)")
                .font(.caption)
                .lineLimit(1)
            Spacer()
            Button("Cancel") {
                viewModel.cancelLibraryScan()
            }
            .controlSize(.small)
            .accessibilityIdentifier("library.cancelScanButton")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(Color.accentColor.opacity(0.1))
    }

    private var needsReviewBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text("\(viewModel.libraryScanProgress.needsReviewCount) changed or candidate-matched file(s) were kept isolated to protect existing study data. Open a file to review or relink.")
                .font(.caption)
                .lineLimit(2)
            Spacer()
            Button("Dismiss") {
                viewModel.dismissNeedsReviewBanner()
            }
            .controlSize(.small)
            .accessibilityIdentifier("library.dismissNeedsReviewButton")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(Color.orange.opacity(0.12))
    }

    private var gridContent: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 185, maximum: 240), spacing: 12)], spacing: 12) {
                ForEach(viewModel.libraryItems) { summary in
                    libraryGridCard(summary)
                        .onAppear {
                            viewModel.loadLibraryPosterIfNeeded(for: summary)
                        }
                }
            }
            .padding(14)
        }
    }

    private func libraryGridCard(_ summary: LibraryItemSummary) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottomLeading) {
                Group {
                    if let poster = viewModel.libraryPosterCache[summary.id] {
                        Image(nsImage: poster)
                            .resizable()
                            .aspectRatio(16 / 9, contentMode: .fill)
                    } else {
                        Rectangle()
                            .fill(Color.primary.opacity(0.08))
                            .aspectRatio(16 / 9, contentMode: .fit)
                            .overlay {
                                Image(systemName: summary.availabilityState == .available ? "film" : summary.availabilityState.systemImage)
                                    .font(.title2)
                                    .foregroundStyle(.secondary)
                            }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                if summary.progressRatio > 0.01 {
                    GeometryReader { geo in
                        Rectangle()
                            .fill(Color.accentColor)
                            .frame(width: geo.size.width * summary.progressRatio, height: 3)
                            .frame(maxHeight: .infinity, alignment: .bottom)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }

            HStack(alignment: .top, spacing: 4) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(summary.mediaItem.title)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(2)
                    HStack(spacing: 6) {
                        if summary.availabilityState != .available {
                            Label(summary.availabilityState.displayTitle, systemImage: summary.availabilityState.systemImage)
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        } else if let size = summary.mediaItem.fileSizeBytes {
                            Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        if summary.noteCount > 0 {
                            Label("\(summary.noteCount)", systemImage: "note.text")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Spacer()
                Button {
                    viewModel.toggleFavorite(mediaItemID: summary.id)
                } label: {
                    Image(systemName: summary.mediaItem.isFavorite ? "star.fill" : "star")
                        .foregroundStyle(summary.mediaItem.isFavorite ? .yellow : .secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(8)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            Task { await viewModel.openLibraryItem(summary) }
        }
        .contextMenu {
            itemContextMenu(summary)
        }
    }

    private var listContent: some View {
        ScrollView {
            LazyVStack(spacing: 6) {
                ForEach(viewModel.libraryItems) { summary in
                    HStack(spacing: 10) {
                        Image(systemName: summary.availabilityState == .available ? "play.rectangle.fill" : summary.availabilityState.systemImage)
                            .foregroundStyle(summary.availabilityState == .available ? Color.accentColor : .orange)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(summary.mediaItem.title)
                                .font(.subheadline.weight(.medium))
                                .lineLimit(1)
                            HStack(spacing: 8) {
                                Text(summary.availabilityState.displayTitle)
                                    .font(.caption2)
                                    .foregroundStyle(summary.availabilityState == .available ? Color.secondary : .orange)
                                if let size = summary.mediaItem.fileSizeBytes {
                                    Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                if let pos = summary.resumePosition, pos.positionSec >= 5 {
                                    Text("Resume \(TimecodeFormatter.format(pos.positionSec))")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        Spacer()
                        Button {
                            viewModel.toggleFavorite(mediaItemID: summary.id)
                        } label: {
                            Image(systemName: summary.mediaItem.isFavorite ? "star.fill" : "star")
                                .foregroundStyle(summary.mediaItem.isFavorite ? .yellow : .secondary)
                        }
                        .buttonStyle(.plain)
                        Button("Play") {
                            Task { await viewModel.openLibraryItem(summary) }
                        }
                        .controlSize(.small)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .contextMenu {
                        itemContextMenu(summary)
                    }
                }
            }
            .padding(14)
        }
    }

    private var duplicatesContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle")
                        .foregroundStyle(.secondary)
                    Text("Duplicate detection reports identical sampled fingerprints for review. MacVideoPlayer never deletes or merges original media files automatically.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
                .padding(.top, 12)

                if viewModel.duplicateGroups.isEmpty {
                    emptyState
                } else {
                    ForEach(viewModel.duplicateGroups) { group in
                        VStack(alignment: .leading, spacing: 6) {
                            Text("\(group.items.count) matching copies • \(ByteCountFormatter.string(fromByteCount: group.fileSizeBytes, countStyle: .file))")
                                .font(.caption.weight(.semibold))
                            ForEach(group.items) { item in
                                HStack {
                                    Text(item.primaryLocation?.urlString ?? item.mediaItem.title)
                                        .font(.caption)
                                        .lineLimit(1)
                                    Spacer()
                                    Button("Play") {
                                        Task { await viewModel.openLibraryItem(item) }
                                    }
                                    .controlSize(.mini)
                                }
                            }
                        }
                        .padding(10)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .padding(.horizontal, 14)
                    }
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "books.vertical")
                .font(.system(size: 34))
                .foregroundStyle(.secondary)
            Text("No Media Matching Filter")
                .font(.headline)
            Text("Direct file open (⌘O) works anytime without importing. Add a watched folder to organize Courses, Subjects, and Lectures.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)
            Button("Add Watched Folder…") {
                presentAddWatchedFolderPanel()
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }

    @ViewBuilder
    private func itemContextMenu(_ summary: LibraryItemSummary) -> some View {
        Button("Play") {
            Task { await viewModel.openLibraryItem(summary) }
        }
        Button("Add to Queue") {
            viewModel.enqueueLibraryItem(summary)
        }
        Button(summary.mediaItem.isFavorite ? "Remove from Favorites" : "Add to Favorites") {
            viewModel.toggleFavorite(mediaItemID: summary.id)
        }
        if !viewModel.libraryCollections.isEmpty {
            Menu("Add to Course / Collection") {
                ForEach(viewModel.libraryCollections) { col in
                    Button(col.name) {
                        viewModel.assignMedia(summary.id, toCollection: col.id)
                    }
                }
            }
        }
        Divider()
        Button("Remove from Library (Keep File on Disk)", role: .destructive) {
            viewModel.removeFromLibraryOnly(mediaItemID: summary.id)
        }
    }

    private var addCollectionSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New \(newCollectionKind.displayTitle)")
                .font(.headline)
            TextField("Name", text: $newCollectionName)
                .textFieldStyle(.roundedBorder)
            if newCollectionKind == .subject {
                let courses = viewModel.libraryCollections.filter { $0.kind == .course }
                Picker("Course", selection: $newCollectionParentID) {
                    Text("None").tag(UUID?.none)
                    ForEach(courses) { course in
                        Text(course.name).tag(UUID?.some(course.id))
                    }
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { isAddCollectionSheetPresented = false }
                Button("Create") {
                    _ = viewModel.createLibraryCollection(
                        name: newCollectionName,
                        kind: newCollectionKind,
                        parentID: newCollectionParentID
                    )
                    isAddCollectionSheetPresented = false
                }
                .buttonStyle(.borderedProminent)
                .disabled(newCollectionName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(16)
        .frame(width: 320)
    }

    private func presentAddWatchedFolderPanel() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Watch Folder"
        if panel.runModal() == .OK, let url = panel.url {
            viewModel.addWatchedFolder(url: url)
        }
    }
}
