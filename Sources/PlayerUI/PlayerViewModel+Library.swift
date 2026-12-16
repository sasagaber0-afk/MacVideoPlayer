import AppKit
import Domain
import Foundation
import MediaServices
import Persistence

@MainActor
public extension PlayerViewModel {
    func toggleLibrary() {
        isLibraryPresented.toggle()
        if isLibraryPresented {
            refreshLibrary()
        }
    }

    func refreshLibrary() {
        guard let database else {
            libraryItems = []
            watchedFolders = []
            libraryCollections = []
            duplicateGroups = []
            return
        }
        do {
            watchedFolders = try database.fetchWatchedFolders()
            libraryCollections = try database.fetchLibraryCollections()
            if libraryFilter == .duplicates && librarySelectedCollectionID == nil {
                duplicateGroups = try database.fetchDuplicateMediaGroups()
                libraryItems = duplicateGroups.flatMap(\.items)
            } else {
                duplicateGroups = []
                libraryItems = try database.fetchLibraryItemSummaries(
                    filter: libraryFilter,
                    searchQuery: librarySearchQuery,
                    collectionID: librarySelectedCollectionID,
                    sort: librarySort
                )
            }
        } catch {
            persistenceWarningBanner = "Failed to query media library: \(error.localizedDescription)"
        }
    }

    func setLibraryFilter(_ filter: LibrarySmartFilter) {
        librarySelectedCollectionID = nil
        libraryFilter = filter
        refreshLibrary()
    }

    func selectLibraryCollection(_ collectionID: UUID?) {
        librarySelectedCollectionID = collectionID
        refreshLibrary()
    }

    func setLibrarySearchQuery(_ query: String) {
        librarySearchQuery = query
        librarySearchTask?.cancel()
        refreshLibrary()
    }

    func scheduleLibrarySearchQuery(_ query: String) {
        librarySearchQuery = query
        librarySearchTask?.cancel()
        let capturedQuery = query
        let capturedFilter = libraryFilter
        let capturedCollectionID = librarySelectedCollectionID
        let capturedSort = librarySort
        guard let database else {
            libraryItems = []
            return
        }
        librarySearchTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled, let self else { return }
            let results = await Task.detached(priority: .userInitiated) {
                (try? database.fetchLibraryItemSummaries(
                    filter: capturedFilter,
                    searchQuery: capturedQuery,
                    collectionID: capturedCollectionID,
                    sort: capturedSort
                )) ?? []
            }.value
            guard !Task.isCancelled,
                  self.librarySearchQuery == capturedQuery,
                  self.libraryFilter == capturedFilter,
                  self.librarySelectedCollectionID == capturedCollectionID,
                  self.librarySort == capturedSort else { return }
            self.libraryItems = results
        }
    }

    func setLibrarySort(_ sort: LibrarySortOption) {
        librarySort = sort
        refreshLibrary()
    }

    func addWatchedFolder(url: URL, isRecursive: Bool = true) {
        guard let database else { return }
        let bookmark = try? url.bookmarkData(
            options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        let folder = WatchedFolderRecord(
            displayName: url.lastPathComponent,
            path: url.path,
            securityBookmarkData: bookmark,
            isRecursive: isRecursive,
            isEnabled: true
        )
        do {
            try database.upsertWatchedFolder(folder)
            refreshLibrary()
            startLibraryScan(folders: [folder])
        } catch {
            persistenceWarningBanner = "Failed to add watched folder: \(error.localizedDescription)"
        }
    }

    func removeWatchedFolder(_ folder: WatchedFolderRecord) {
        guard let database else { return }
        do {
            try database.deleteWatchedFolder(id: folder.id)
            refreshLibrary()
        } catch {
            persistenceWarningBanner = "Failed to remove watched folder: \(error.localizedDescription)"
        }
    }

    func rescanWatchedFolders(folderID: UUID? = nil) {
        let targets: [WatchedFolderRecord]
        if let folderID {
            targets = watchedFolders.filter { $0.id == folderID }
        } else {
            targets = watchedFolders.filter(\.isEnabled)
        }
        guard !targets.isEmpty else { return }
        startLibraryScan(folders: targets)
    }

    func cancelLibraryScan() {
        libraryScanGeneration &+= 1
        libraryScanTask?.cancel()
        libraryScanTask = nil
        libraryScanProgress.isScanning = false
        libraryScanProgress.wasCancelled = true
    }

    func dismissNeedsReviewBanner() {
        libraryScanProgress.needsReviewCount = 0
    }

    private func startLibraryScan(folders: [WatchedFolderRecord]) {
        guard let database else { return }
        libraryScanGeneration &+= 1
        let scanGen = libraryScanGeneration
        libraryScanTask?.cancel()
        let scanner = libraryScanner

        libraryScanTask = Task { [weak self] in
            guard let self else { return }
            var totalScanned = 0
            var totalDiscovered = 0
            var totalUpdated = 0
            var totalOffline = 0
            var totalNeedsReview = 0
            var cancelled = false
            var lastScanError: String?

            let existing = await Task.detached(priority: .utility) {
                (try? database.fetchLibraryItemSummaries(filter: .all, limit: 10_000)) ?? []
            }.value
            var knownByPath: [String: KnownLibraryScanEntry] = [:]
            for item in existing {
                if let urlStr = item.primaryLocation?.urlString,
                   let url = URL(string: urlStr),
                   url.isFileURL,
                   let size = item.mediaItem.fileSizeBytes {
                    knownByPath[url.path] = KnownLibraryScanEntry(
                        fileSize: size,
                        modifiedAt: item.mediaItem.modifiedAt,
                        fileResourceIDHash: item.primaryLocation?.fileResourceIDHash,
                        isAvailable: item.availabilityState == .available
                    )
                }
            }

            for folder in folders {
                if Task.isCancelled { cancelled = true; break }

                let resolvedBookmarkURL = folder.securityBookmarkData.flatMap { MediaFingerprintService.resolveSecurityBookmark($0)?.url }
                let folderURL = resolvedBookmarkURL ?? URL(fileURLWithPath: folder.path, isDirectory: true)
                let securityAccess = SecurityScopedAccessSession(url: folderURL)
                defer { _ = securityAccess }

                await MainActor.run {
                    self.libraryScanProgress = LibraryScanProgress(
                        isScanning: true,
                        folderID: folder.id,
                        folderName: folder.displayName,
                        scannedFiles: totalScanned,
                        discoveredMedia: totalDiscovered,
                        updatedMedia: totalUpdated,
                        offlineMarked: totalOffline
                    )
                }

                do {
                    let baseScanned = totalScanned
                    let result = try await scanner.scanFolder(
                        url: folderURL,
                        isRecursive: folder.isRecursive,
                        knownEntriesByPath: knownByPath,
                        batchSize: 20
                    ) { batch, folderScannedCount in
                        let shouldMutate = await MainActor.run { [weak self] in
                            guard let self else { return false }
                            return !Task.isCancelled && self.libraryScanGeneration == scanGen && self.database === database
                        }
                        guard shouldMutate else { return }
                        let payload = batch.map { ($0.url, $0.sample, Data?.none) }
                        let ingestOutcome: (discovered: Int, updated: Int, needsReview: Int, error: String?) = await Task.detached(priority: .utility) {
                            do {
                                let stats = try database.ingestScannedFiles(payload)
                                return (stats.discovered, stats.updated, stats.needsReview, nil)
                            } catch {
                                return (0, 0, 0, "Library ingestion error: \(error.localizedDescription)")
                            }
                        }.value
                        await MainActor.run { [weak self] in
                            guard let self, !Task.isCancelled, self.libraryScanGeneration == scanGen, self.database === database else { return }
                            self.libraryScanProgress.scannedFiles = baseScanned + folderScannedCount
                            self.libraryScanProgress.discoveredMedia += ingestOutcome.discovered
                            self.libraryScanProgress.updatedMedia += ingestOutcome.updated
                            self.libraryScanProgress.needsReviewCount += ingestOutcome.needsReview
                            if let batchError = ingestOutcome.error {
                                self.libraryScanProgress.lastError = batchError
                                self.persistenceWarningBanner = batchError
                            }
                            self.refreshLibrary()
                        }
                    }

                    let stillValid = await MainActor.run { [weak self] in
                        guard let self else { return false }
                        return !Task.isCancelled && self.libraryScanGeneration == scanGen && self.database === database
                    }
                    guard stillValid else { return }
                    totalScanned += result.scannedFiles
                    totalDiscovered = self.libraryScanProgress.discoveredMedia
                    totalUpdated = self.libraryScanProgress.updatedMedia
                    totalNeedsReview = self.libraryScanProgress.needsReviewCount
                    if result.wasCancelled {
                        cancelled = true
                        break
                    }

                    if result.enumerationCompleted {
                        let offlineCount = await Task.detached(priority: .utility) {
                            let count = (try? database.markMissingLocationsOffline(
                                underFolderPath: folder.path,
                                isRecursive: folder.isRecursive,
                                presentFilePaths: result.presentFilePaths
                            )) ?? 0
                            try? database.updateWatchedFolderLastScanned(id: folder.id, date: Date())
                            return count
                        }.value
                        totalOffline += offlineCount
                    } else if lastScanError == nil {
                        lastScanError = "Folder '\(folder.displayName)' was unreadable or partially enumerated; offline status was not altered."
                    }
                } catch {
                    lastScanError = error.localizedDescription
                }
            }

            await MainActor.run { [weak self] in
                guard let self, self.libraryScanGeneration == scanGen else { return }
                self.libraryScanProgress = LibraryScanProgress(
                    isScanning: false,
                    folderID: nil,
                    folderName: "",
                    scannedFiles: totalScanned,
                    discoveredMedia: totalDiscovered,
                    updatedMedia: totalUpdated,
                    offlineMarked: totalOffline,
                    needsReviewCount: totalNeedsReview,
                    wasCancelled: cancelled,
                    lastError: lastScanError ?? self.libraryScanProgress.lastError
                )
                if let err = self.libraryScanProgress.lastError {
                    self.persistenceWarningBanner = err
                }
                self.refreshLibrary()
            }
        }
    }

    func toggleFavorite(mediaItemID: UUID) {
        guard let database else { return }
        let current = libraryItems.first(where: { $0.id == mediaItemID })?.mediaItem.isFavorite ?? false
        try? database.setMediaFavorite(mediaItemID: mediaItemID, isFavorite: !current)
        refreshLibrary()
    }

    func openLibraryItem(_ summary: LibraryItemSummary) async {
        guard let loc = summary.primaryLocation,
              let url = URL(string: loc.urlString) else { return }
        if url.isFileURL && !FileManager.default.fileExists(atPath: url.path) {
            showHUD(symbol: "externaldrive.badge.xmark", text: "File offline — locate or relink")
            return
        }
        isLibraryPresented = false
        await openFiles(urls: [url], replaceQueue: true)
    }

    func enqueueLibraryItem(_ summary: LibraryItemSummary) {
        guard let loc = summary.primaryLocation,
              let url = URL(string: loc.urlString) else { return }
        Task { await openFiles(urls: [url], replaceQueue: false) }
        showHUD(symbol: "text.badge.plus", text: "Added to Queue")
    }

    func removeFromLibraryOnly(mediaItemID: UUID) {
        guard let database else { return }
        try? database.removeMediaFromLibrary(mediaItemID: mediaItemID)
        refreshLibrary()
        showHUD(symbol: "minus.circle", text: "Removed from Library (file kept)")
    }

    @discardableResult
    func createLibraryCollection(
        name: String,
        kind: LibraryCollectionKind,
        parentID: UUID? = nil,
        colorToken: StudyColorToken = .blue
    ) -> LibraryCollectionRecord? {
        guard let database else { return nil }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let col = LibraryCollectionRecord(
            name: trimmed,
            kind: kind,
            parentID: parentID,
            colorToken: colorToken,
            sortOrder: libraryCollections.count
        )
        try? database.saveLibraryCollection(col)
        refreshLibrary()
        return col
    }

    func renameLibraryCollection(_ collection: LibraryCollectionRecord, to newName: String) {
        guard let database else { return }
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var updated = collection
        updated.name = trimmed
        updated.updatedAt = Date()
        try? database.saveLibraryCollection(updated)
        refreshLibrary()
    }

    func deleteLibraryCollection(_ collection: LibraryCollectionRecord) {
        guard let database else { return }
        try? database.deleteLibraryCollection(id: collection.id)
        if librarySelectedCollectionID == collection.id {
            librarySelectedCollectionID = nil
        }
        refreshLibrary()
    }

    func assignMedia(_ mediaItemID: UUID, toCollection collectionID: UUID) {
        guard let database else { return }
        try? database.addMedia(mediaItemID, toCollection: collectionID)
        refreshLibrary()
    }

    func removeMedia(_ mediaItemID: UUID, fromCollection collectionID: UUID) {
        guard let database else { return }
        try? database.removeMedia(mediaItemID, fromCollection: collectionID)
        refreshLibrary()
    }

    func loadLibraryPosterIfNeeded(for summary: LibraryItemSummary) {
        let id = summary.id
        guard libraryPosterCache[id] == nil,
              libraryPosterTasks[id] == nil,
              !libraryPosterQueue.contains(where: { $0.id == id }),
              summary.availabilityState == .available,
              let urlStr = summary.primaryLocation?.urlString,
              let url = URL(string: urlStr),
              url.isFileURL else { return }

        let duration = summary.resumePosition?.durationSec ?? 10.0
        let fp = summary.mediaItem.contentFingerprint ?? url.lastPathComponent
        let size = summary.mediaItem.fileSizeBytes ?? 0
        libraryPosterQueue.append((id: id, url: url, duration: duration, fingerprint: fp, fileSize: size))
        pumpLibraryPosterQueue()
    }

    private func pumpLibraryPosterQueue() {
        let maxConcurrentPosters = 2
        while activeLibraryPosterCount < maxConcurrentPosters, !libraryPosterQueue.isEmpty {
            let job = libraryPosterQueue.removeFirst()
            guard libraryPosterCache[job.id] == nil, libraryPosterTasks[job.id] == nil else { continue }
            activeLibraryPosterCount += 1
            let service = timelineThumbnailService
            libraryPosterTasks[job.id] = Task.detached(priority: .utility) { [weak self] in
                let res = await service.extractPosterThumbnail(
                    for: job.url,
                    duration: job.duration,
                    mediaIdentityKey: job.id.uuidString,
                    contentFingerprint: job.fingerprint,
                    fileSizeBytes: job.fileSize
                )
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.libraryPosterTasks[job.id] = nil
                    self.activeLibraryPosterCount = max(0, self.activeLibraryPosterCount - 1)
                    if case let .image(data, _, _, _) = res, let image = NSImage(data: data) {
                        self.libraryPosterCache[job.id] = image
                        self.libraryPosterOrder.removeAll { $0 == job.id }
                        self.libraryPosterOrder.append(job.id)
                        while self.libraryPosterOrder.count > 120 {
                            let evicted = self.libraryPosterOrder.removeFirst()
                            self.libraryPosterCache.removeValue(forKey: evicted)
                        }
                    }
                    self.pumpLibraryPosterQueue()
                }
            }
        }
    }
}
