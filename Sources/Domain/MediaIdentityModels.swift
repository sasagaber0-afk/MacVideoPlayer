import Foundation

public enum MediaAvailabilityState: String, Codable, Sendable, CaseIterable, Equatable {
    case available
    case offline
    case missing

    public var displayTitle: String {
        switch self {
        case .available: "Available"
        case .offline: "Offline"
        case .missing: "Missing"
        }
    }

    public var systemImage: String {
        switch self {
        case .available: "checkmark.circle.fill"
        case .offline: "externaldrive.badge.xmark"
        case .missing: "exclamationmark.triangle.fill"
        }
    }
}

public struct MediaItemRecord: Identifiable, Codable, Sendable, Equatable, Hashable {
    public var id: UUID
    public var title: String
    public var contentFingerprint: String?
    public var fileSizeBytes: Int64?
    public var modifiedAt: Date?
    public var isLibraryMember: Bool
    public var isFavorite: Bool
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        title: String,
        contentFingerprint: String? = nil,
        fileSizeBytes: Int64? = nil,
        modifiedAt: Date? = nil,
        isLibraryMember: Bool = false,
        isFavorite: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.contentFingerprint = contentFingerprint
        self.fileSizeBytes = fileSizeBytes
        self.modifiedAt = modifiedAt
        self.isLibraryMember = isLibraryMember
        self.isFavorite = isFavorite
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct MediaLocationRecord: Identifiable, Codable, Sendable, Equatable, Hashable {
    public var id: UUID
    public var mediaItemID: UUID
    public var urlString: String
    public var volumeUUID: String?
    public var fileResourceIDHash: String?
    public var relativePath: String?
    public var securityBookmarkData: Data?
    public var availabilityState: MediaAvailabilityState
    public var lastVerifiedAt: Date
    public var isPrimary: Bool

    public init(
        id: UUID = UUID(),
        mediaItemID: UUID,
        urlString: String,
        volumeUUID: String? = nil,
        fileResourceIDHash: String? = nil,
        relativePath: String? = nil,
        securityBookmarkData: Data? = nil,
        availabilityState: MediaAvailabilityState = .available,
        lastVerifiedAt: Date = Date(),
        isPrimary: Bool = true
    ) {
        self.id = id
        self.mediaItemID = mediaItemID
        self.urlString = urlString
        self.volumeUUID = volumeUUID
        self.fileResourceIDHash = fileResourceIDHash
        self.relativePath = relativePath
        self.securityBookmarkData = securityBookmarkData
        self.availabilityState = availabilityState
        self.lastVerifiedAt = lastVerifiedAt
        self.isPrimary = isPrimary
    }
}

public struct MediaFingerprintSample: Codable, Sendable, Equatable, Hashable {
    public var contentFingerprint: String
    public var fileSizeBytes: Int64
    public var modifiedAt: Date?
    public var volumeUUID: String?
    public var fileResourceIDHash: String?
    public var resolvedStandardizedPath: String?

    public init(
        contentFingerprint: String,
        fileSizeBytes: Int64,
        modifiedAt: Date? = nil,
        volumeUUID: String? = nil,
        fileResourceIDHash: String? = nil,
        resolvedStandardizedPath: String? = nil
    ) {
        self.contentFingerprint = contentFingerprint
        self.fileSizeBytes = fileSizeBytes
        self.modifiedAt = modifiedAt
        self.volumeUUID = volumeUUID
        self.fileResourceIDHash = fileResourceIDHash
        self.resolvedStandardizedPath = resolvedStandardizedPath
    }
}

public enum MediaResolutionOutcome: Sendable, Equatable {
    case exactMatch(mediaID: UUID, needsLocationUpdate: Bool)
    case possibleRelink(candidate: MediaItemRecord, incomingURL: URL, sample: MediaFingerprintSample)
    case replacedAtPath(existingMedia: MediaItemRecord, incomingURL: URL, sample: MediaFingerprintSample)
    case ambiguousMatch(candidates: [MediaItemRecord], incomingURL: URL, sample: MediaFingerprintSample)
    case newMedia(url: URL, sample: MediaFingerprintSample)
}

public enum MediaIdentityMatcher {
    /// Resolves an incoming media file URL + sampled fingerprint conservatively against stored
    /// `MediaItemRecord` and `MediaLocationRecord` rows without silently merging distinct videos.
    public static func resolve(
        incomingURL: URL,
        sample: MediaFingerprintSample,
        existingItems: [MediaItemRecord],
        existingLocations: [MediaLocationRecord],
        locationExistsOnDisk: (MediaLocationRecord) -> Bool = { _ in false }
    ) -> MediaResolutionOutcome {
        let normalizedURLString = incomingURL.standardizedFileURL.absoluteString
        let resolvedURLString = sample.resolvedStandardizedPath.map {
            URL(fileURLWithPath: $0).standardizedFileURL.absoluteString
        }
        let itemsByID = Dictionary(uniqueKeysWithValues: existingItems.map { ($0.id, $0) })

        // Tier 1: Matching volume UUID + file resource identifier hash on APFS/HFS+ (renames/moves on same volume).
        if let vol = sample.volumeUUID, !vol.isEmpty,
           let resHash = sample.fileResourceIDHash, !resHash.isEmpty {
            let resourceMatches = existingLocations.filter { loc in
                loc.volumeUUID == vol && loc.fileResourceIDHash == resHash
            }
            let uniqueItemIDs = Array(Set(resourceMatches.map(\.mediaItemID)))
            if uniqueItemIDs.count == 1, let matchedID = uniqueItemIDs.first, let item = itemsByID[matchedID] {
                let sizeMatches = item.fileSizeBytes.map { $0 == sample.fileSizeBytes } ?? true
                if let existingFP = item.contentFingerprint, !existingFP.isEmpty {
                    if existingFP == sample.contentFingerprint && sizeMatches {
                        let urlChanged = !resourceMatches.contains { $0.urlString == normalizedURLString }
                        return .exactMatch(mediaID: matchedID, needsLocationUpdate: urlChanged)
                    } else {
                        return .replacedAtPath(existingMedia: item, incomingURL: incomingURL, sample: sample)
                    }
                } else if let existingSize = item.fileSizeBytes, existingSize != sample.fileSizeBytes {
                    return .replacedAtPath(existingMedia: item, incomingURL: incomingURL, sample: sample)
                } else {
                    let urlChanged = !resourceMatches.contains { $0.urlString == normalizedURLString }
                    return .exactMatch(mediaID: matchedID, needsLocationUpdate: urlChanged)
                }
            }
        }

        // Tier 2: Exact path match (or symlink-resolved canonical path match).
        // Reached only when Tier 1 did not confirm the same filesystem inode/volume identity.
        let pathCandidates = existingLocations.filter { loc in
            loc.urlString == normalizedURLString ||
                (resolvedURLString != nil && loc.urlString == resolvedURLString)
        }
        if let pathLoc = pathCandidates.first, let existingItem = itemsByID[pathLoc.mediaItemID] {
            // If both records carry filesystem resource IDs and they differ (Tier 1 missed),
            // the path was reused by a distinct filesystem object (e.g. replaced file or collision).
            // Never auto-merge solely from partial fingerprint or byte length across distinct inodes.
            if let recordedRes = pathLoc.fileResourceIDHash, !recordedRes.isEmpty,
               let incomingRes = sample.fileResourceIDHash, !incomingRes.isEmpty,
               (recordedRes != incomingRes || pathLoc.volumeUUID != sample.volumeUUID) {
                return .replacedAtPath(existingMedia: existingItem, incomingURL: incomingURL, sample: sample)
            }

            if let existingFP = existingItem.contentFingerprint, !existingFP.isEmpty {
                if existingFP == sample.contentFingerprint &&
                    (existingItem.fileSizeBytes == nil || existingItem.fileSizeBytes == sample.fileSizeBytes) {
                    let needsLoc = pathLoc.urlString != normalizedURLString ||
                        pathLoc.availabilityState != .available ||
                        pathLoc.fileResourceIDHash != sample.fileResourceIDHash
                    return .exactMatch(mediaID: existingItem.id, needsLocationUpdate: needsLoc)
                }
                return .replacedAtPath(existingMedia: existingItem, incomingURL: incomingURL, sample: sample)
            }

            if let legacySize = existingItem.fileSizeBytes, legacySize != sample.fileSizeBytes {
                return .replacedAtPath(existingMedia: existingItem, incomingURL: incomingURL, sample: sample)
            }
            // Legacy record had no fingerprint/resource ID yet (e.g. migrated from Phase 1-5 session); safe to attach now.
            return .exactMatch(mediaID: existingItem.id, needsLocationUpdate: true)
        }

        // Tier 3: Unavailable prior locations sharing partial (contentFingerprint, fileSizeBytes).
        // Because partial sampling (head+mid+tail 64 KB + byte length) cannot establish complete content equality,
        // Tier 3 NEVER auto-links as .exactMatch; even a single match requires explicit user confirmation.
        // If an existing copy still exists on disk at another inode/path, treat incoming as .newMedia.
        let contentMatches = existingItems.filter { item in
            guard let fp = item.contentFingerprint, !fp.isEmpty, fp == sample.contentFingerprint else {
                return false
            }
            let sizeMatch = item.fileSizeBytes.map { $0 == sample.fileSizeBytes } ?? true
            guard sizeMatch else { return false }
            let primaryStillOnDisk = existingLocations.contains { loc in
                loc.mediaItemID == item.id && loc.isPrimary && locationExistsOnDisk(loc)
            }
            return !primaryStillOnDisk
        }
        if contentMatches.count == 1, let uniqueItem = contentMatches.first {
            return .possibleRelink(candidate: uniqueItem, incomingURL: incomingURL, sample: sample)
        }
        if contentMatches.count > 1 {
            return .ambiguousMatch(
                candidates: contentMatches.sorted { $0.updatedAt > $1.updatedAt },
                incomingURL: incomingURL,
                sample: sample
            )
        }

        return .newMedia(url: incomingURL, sample: sample)
    }

    /// Evaluates whether relinking a missing/offline media item to a user-selected file should warn
    /// about mismatched size, partial content fingerprint, or filename before committing.
    public static func relinkWarnings(
        existing: MediaItemRecord,
        candidateURL: URL,
        candidateSample: MediaFingerprintSample
    ) -> [String] {
        var warnings: [String] = []
        if let expectedSize = existing.fileSizeBytes, expectedSize != candidateSample.fileSizeBytes {
            warnings.append("File size differs from the original record (\(expectedSize) bytes vs \(candidateSample.fileSizeBytes) bytes).")
        }
        if let expectedFP = existing.contentFingerprint,
           !expectedFP.isEmpty,
           expectedFP != candidateSample.contentFingerprint {
            warnings.append("Sampled partial content fingerprint does not match the original video. Relinking will keep all notes, bookmarks, and flashcards attached to this replacement file.")
        }
        if candidateURL.lastPathComponent != existing.title && !existing.title.isEmpty {
            warnings.append("Selected filename (\(candidateURL.lastPathComponent)) differs from recorded title (\(existing.title)).")
        }
        return warnings
    }
}
