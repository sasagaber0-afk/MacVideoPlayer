import Foundation

public struct WatchedFolderRecord: Identifiable, Codable, Sendable, Equatable, Hashable {
    public var id: UUID
    public var displayName: String
    public var path: String
    public var securityBookmarkData: Data?
    public var isRecursive: Bool
    public var isEnabled: Bool
    public var lastScannedAt: Date?
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        displayName: String,
        path: String,
        securityBookmarkData: Data? = nil,
        isRecursive: Bool = true,
        isEnabled: Bool = true,
        lastScannedAt: Date? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.displayName = displayName
        self.path = path
        self.securityBookmarkData = securityBookmarkData
        self.isRecursive = isRecursive
        self.isEnabled = isEnabled
        self.lastScannedAt = lastScannedAt
        self.createdAt = createdAt
    }
}

public enum LibraryCollectionKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case collection
    case playlist
    case course
    case subject

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .collection: "Collection"
        case .playlist: "Playlist"
        case .course: "Course"
        case .subject: "Subject"
        }
    }

    public var systemImage: String {
        switch self {
        case .collection: "folder"
        case .playlist: "music.note.list"
        case .course: "graduationcap"
        case .subject: "book.closed"
        }
    }
}

public struct LibraryCollectionRecord: Identifiable, Codable, Sendable, Equatable, Hashable {
    public var id: UUID
    public var name: String
    public var kind: LibraryCollectionKind
    public var parentID: UUID?
    public var colorToken: StudyColorToken
    public var sortOrder: Int
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        kind: LibraryCollectionKind,
        parentID: UUID? = nil,
        colorToken: StudyColorToken = .blue,
        sortOrder: Int = 0,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.parentID = parentID
        self.colorToken = colorToken
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct LibraryCollectionItemRecord: Codable, Sendable, Equatable, Hashable {
    public var collectionID: UUID
    public var mediaItemID: UUID
    public var sortOrder: Int
    public var addedAt: Date

    public init(
        collectionID: UUID,
        mediaItemID: UUID,
        sortOrder: Int = 0,
        addedAt: Date = Date()
    ) {
        self.collectionID = collectionID
        self.mediaItemID = mediaItemID
        self.sortOrder = sortOrder
        self.addedAt = addedAt
    }
}

public enum LibrarySmartFilter: String, Codable, Sendable, CaseIterable, Identifiable {
    case all
    case continueWatching
    case recentlyPlayed
    case favorites
    case history
    case offline
    case duplicates

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .all: "All Media"
        case .continueWatching: "Continue Watching"
        case .recentlyPlayed: "Recently Played"
        case .favorites: "Favorites"
        case .history: "History"
        case .offline: "Offline & Missing"
        case .duplicates: "Duplicates"
        }
    }

    public var systemImage: String {
        switch self {
        case .all: "film.stack"
        case .continueWatching: "play.circle"
        case .recentlyPlayed: "clock"
        case .favorites: "star.fill"
        case .history: "clock.arrow.circlepath"
        case .offline: "externaldrive.badge.xmark"
        case .duplicates: "doc.on.doc"
        }
    }
}

public enum LibrarySortOption: String, Codable, Sendable, CaseIterable, Identifiable {
    case titleAscending
    case titleDescending
    case recentlyAdded
    case recentlyPlayed
    case fileSizeDescending

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .titleAscending: "Title (A–Z)"
        case .titleDescending: "Title (Z–A)"
        case .recentlyAdded: "Recently Added"
        case .recentlyPlayed: "Recently Played"
        case .fileSizeDescending: "Largest File"
        }
    }
}

public enum LibraryViewMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case grid
    case list

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .grid: "Grid"
        case .list: "List"
        }
    }

    public var systemImage: String {
        switch self {
        case .grid: "square.grid.2x2"
        case .list: "list.bullet"
        }
    }
}

public struct LibraryScanProgress: Sendable, Equatable {
    public var isScanning: Bool
    public var folderID: UUID?
    public var folderName: String
    public var scannedFiles: Int
    public var discoveredMedia: Int
    public var updatedMedia: Int
    public var offlineMarked: Int
    public var needsReviewCount: Int
    public var wasCancelled: Bool
    public var lastError: String?

    public static let idle = LibraryScanProgress()

    public init(
        isScanning: Bool = false,
        folderID: UUID? = nil,
        folderName: String = "",
        scannedFiles: Int = 0,
        discoveredMedia: Int = 0,
        updatedMedia: Int = 0,
        offlineMarked: Int = 0,
        needsReviewCount: Int = 0,
        wasCancelled: Bool = false,
        lastError: String? = nil
    ) {
        self.isScanning = isScanning
        self.folderID = folderID
        self.folderName = folderName
        self.scannedFiles = scannedFiles
        self.discoveredMedia = discoveredMedia
        self.updatedMedia = updatedMedia
        self.offlineMarked = offlineMarked
        self.needsReviewCount = needsReviewCount
        self.wasCancelled = wasCancelled
        self.lastError = lastError
    }
}

public struct LibraryItemSummary: Identifiable, Sendable, Equatable {
    public var mediaItem: MediaItemRecord
    public var primaryLocation: MediaLocationRecord?
    public var resumePosition: ResumePositionRecord?
    public var lastPlayedAt: Date?
    public var noteCount: Int
    public var bookmarkCount: Int
    public var collectionIDs: [UUID]

    public var id: UUID { mediaItem.id }

    public var availabilityState: MediaAvailabilityState {
        primaryLocation?.availabilityState ?? .missing
    }

    public var progressRatio: Double {
        guard let resume = resumePosition, resume.durationSec > 0 else { return 0 }
        return max(0, min(1, resume.positionSec / resume.durationSec))
    }

    public var isContinueWatching: Bool {
        guard let resume = resumePosition, !resume.isCompleted else { return false }
        return ResumePositionPolicy.shouldResume(position: resume.positionSec, duration: resume.durationSec)
    }

    public init(
        mediaItem: MediaItemRecord,
        primaryLocation: MediaLocationRecord? = nil,
        resumePosition: ResumePositionRecord? = nil,
        lastPlayedAt: Date? = nil,
        noteCount: Int = 0,
        bookmarkCount: Int = 0,
        collectionIDs: [UUID] = []
    ) {
        self.mediaItem = mediaItem
        self.primaryLocation = primaryLocation
        self.resumePosition = resumePosition
        self.lastPlayedAt = lastPlayedAt
        self.noteCount = noteCount
        self.bookmarkCount = bookmarkCount
        self.collectionIDs = collectionIDs
    }
}

public struct DuplicateMediaGroup: Identifiable, Sendable, Equatable {
    public var id: String
    public var fileSizeBytes: Int64
    public var items: [LibraryItemSummary]

    public init(id: String, fileSizeBytes: Int64, items: [LibraryItemSummary]) {
        self.id = id
        self.fileSizeBytes = fileSizeBytes
        self.items = items
    }
}
