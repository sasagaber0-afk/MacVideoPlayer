import Foundation

public enum StudyColorToken: String, Codable, Sendable, CaseIterable, Identifiable {
    case blue
    case amber
    case emerald
    case rose
    case violet
    case slate

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .blue: "Blue"
        case .amber: "Amber"
        case .emerald: "Emerald"
        case .rose: "Rose"
        case .violet: "Violet"
        case .slate: "Slate"
        }
    }

    /// Distinct symbol paired with color so markers never depend on color alone.
    public var systemImage: String {
        switch self {
        case .blue: "circle.fill"
        case .amber: "star.fill"
        case .emerald: "checkmark.seal.fill"
        case .rose: "exclamationmark.circle.fill"
        case .violet: "questionmark.circle.fill"
        case .slate: "tag.fill"
        }
    }
}

public enum StudyTimestampValidator {
    /// Rejects NaN/Inf/negative timestamps and clamps cleanly within valid bounds while preserving
    /// historical markers even if the player has not yet loaded a finite positive duration.
    public static func sanitize(_ seconds: TimeInterval, duration: TimeInterval? = nil) -> TimeInterval {
        guard seconds.isFinite else { return 0 }
        let nonNegative = max(0, seconds)
        if let duration, duration.isFinite, duration > 0 {
            return min(nonNegative, duration)
        }
        return nonNegative
    }

    public static func sanitizeOptional(_ seconds: TimeInterval?, duration: TimeInterval? = nil) -> TimeInterval? {
        guard let seconds, seconds.isFinite else { return nil }
        return sanitize(seconds, duration: duration)
    }

    public static func normalizedTags(_ tags: [String]) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for raw in tags {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let key = trimmed.lowercased()
            if seen.insert(key).inserted {
                result.append(trimmed)
            }
        }
        return result
    }

    public static func parseTagsCSV(_ text: String) -> [String] {
        normalizedTags(text.split(separator: ",").map(String.init))
    }
}

// MARK: - Bookmarks

public struct MediaBookmark: Identifiable, Codable, Sendable, Equatable, Hashable {
    public var id: UUID
    public var mediaItemID: UUID
    public var timestampSec: TimeInterval
    public var title: String
    public var details: String
    public var category: String
    public var colorToken: StudyColorToken
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        mediaItemID: UUID,
        timestampSec: TimeInterval,
        title: String,
        details: String = "",
        category: String = "General",
        colorToken: StudyColorToken = .blue,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.mediaItemID = mediaItemID
        self.timestampSec = StudyTimestampValidator.sanitize(timestampSec)
        self.title = title
        self.details = details
        self.category = category
        self.colorToken = colorToken
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public enum StudySortOrder: String, Codable, Sendable, CaseIterable, Identifiable {
    case timestampAscending
    case timestampDescending
    case newestFirst
    case titleAscending

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .timestampAscending: "Time (Early → Late)"
        case .timestampDescending: "Time (Late → Early)"
        case .newestFirst: "Recently Edited"
        case .titleAscending: "Title (A–Z)"
        }
    }
}

// MARK: - Timestamped Notes

public struct StudyNote: Identifiable, Codable, Sendable, Equatable, Hashable {
    public var id: UUID
    public var mediaItemID: UUID
    public var timestampSec: TimeInterval
    public var endTimestampSec: TimeInterval?
    public var title: String
    public var bodyMarkdown: String
    public var category: String
    public var tags: [String]
    public var colorToken: StudyColorToken
    public var chapterID: UUID?
    public var bookmarkID: UUID?
    /// Reserved nullable reference for Phase 7 Transcript Integration (never pre-populated in Phase 6).
    public var transcriptSegmentID: UUID?
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        mediaItemID: UUID,
        timestampSec: TimeInterval,
        endTimestampSec: TimeInterval? = nil,
        title: String = "",
        bodyMarkdown: String,
        category: String = "Lecture",
        tags: [String] = [],
        colorToken: StudyColorToken = .slate,
        chapterID: UUID? = nil,
        bookmarkID: UUID? = nil,
        transcriptSegmentID: UUID? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.mediaItemID = mediaItemID
        let cleanStart = StudyTimestampValidator.sanitize(timestampSec)
        self.timestampSec = cleanStart
        if let end = StudyTimestampValidator.sanitizeOptional(endTimestampSec), end >= cleanStart {
            self.endTimestampSec = end
        } else {
            self.endTimestampSec = nil
        }
        self.title = title
        self.bodyMarkdown = bodyMarkdown
        self.category = category
        self.tags = StudyTimestampValidator.normalizedTags(tags)
        self.colorToken = colorToken
        self.chapterID = chapterID
        self.bookmarkID = bookmarkID
        self.transcriptSegmentID = transcriptSegmentID
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var effectiveTitle: String {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedTitle.isEmpty { return trimmedTitle }
        let firstLine = bodyMarkdown
            .components(separatedBy: .newlines)
            .first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let firstLine, !firstLine.isEmpty {
            return String(firstLine.prefix(64))
        }
        return "Note at \(TimecodeFormatter.format(timestampSec))"
    }
}

// MARK: - Chapters & Unified Markers

public enum ChapterSource: String, Codable, Sendable, Equatable {
    case embedded
    case user
}

public struct MediaChapter: Identifiable, Codable, Sendable, Equatable, Hashable {
    public var id: UUID
    public var mediaItemID: UUID
    public var source: ChapterSource
    public var title: String
    public var startSec: TimeInterval
    public var endSec: TimeInterval?
    public var sortOrder: Int
    public var isHidden: Bool

    public init(
        id: UUID = UUID(),
        mediaItemID: UUID,
        source: ChapterSource = .user,
        title: String,
        startSec: TimeInterval,
        endSec: TimeInterval? = nil,
        sortOrder: Int = 0,
        isHidden: Bool = false
    ) {
        self.id = id
        self.mediaItemID = mediaItemID
        self.source = source
        self.title = title
        let cleanStart = StudyTimestampValidator.sanitize(startSec)
        self.startSec = cleanStart
        if let endSec = StudyTimestampValidator.sanitizeOptional(endSec), endSec >= cleanStart {
            self.endSec = endSec
        } else {
            self.endSec = nil
        }
        self.sortOrder = sortOrder
        self.isHidden = isHidden
    }
}

public enum ChapterMerger {
    /// Merges read-only embedded container chapters with editable user-created chapters in deterministic temporal order.
    public static func merge(
        embedded: [ChapterInfo],
        userChapters: [MediaChapter],
        mediaItemID: UUID
    ) -> [MediaChapter] {
        let mappedEmbedded = embedded.enumerated().map { idx, ch in
            MediaChapter(
                id: deterministicEmbeddedChapterUUID(mediaItemID: mediaItemID, index: ch.id, startSec: ch.startTime),
                mediaItemID: mediaItemID,
                source: .embedded,
                title: ch.title,
                startSec: StudyTimestampValidator.sanitize(ch.startTime),
                endSec: nil,
                sortOrder: idx,
                isHidden: false
            )
        }
        let visibleUser = userChapters.filter { !$0.isHidden }
        return (mappedEmbedded + visibleUser).sorted { lhs, rhs in
            if abs(lhs.startSec - rhs.startSec) > 0.001 {
                return lhs.startSec < rhs.startSec
            }
            if lhs.source != rhs.source {
                return lhs.source == .embedded
            }
            if lhs.sortOrder != rhs.sortOrder {
                return lhs.sortOrder < rhs.sortOrder
            }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
    }

    private static func deterministicEmbeddedChapterUUID(mediaItemID: UUID, index: Int, startSec: TimeInterval) -> UUID {
        let base = "\(mediaItemID.uuidString)-embedded-\(index)-\(Int((startSec * 1000).rounded()))"
        var bytes = [UInt8](repeating: 0, count: 16)
        let utf8 = Array(base.utf8)
        for (i, b) in utf8.enumerated() {
            bytes[i % 16] ^= b &+ UInt8((i * 31) & 0xFF)
        }
        bytes[6] = (bytes[6] & 0x0F) | 0x40
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return NSUUID(uuidBytes: bytes) as UUID
    }
}

public enum StudyMarkerKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case chapter
    case bookmark
    case note
    case question
    case review
    case important

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .chapter: "Chapter"
        case .bookmark: "Bookmark"
        case .note: "Note"
        case .question: "Question"
        case .review: "Review"
        case .important: "Important"
        }
    }

    public var systemImage: String {
        switch self {
        case .chapter: "list.bullet.rectangle"
        case .bookmark: "bookmark.fill"
        case .note: "note.text"
        case .question: "questionmark.diamond.fill"
        case .review: "arrow.triangle.2.circlepath.circle.fill"
        case .important: "exclamationmark.triangle.fill"
        }
    }
}

/// Unified domain marker model reused in Phase 6 lists and Phase 8 Smart Timeline rendering.
public struct StudyTimelineMarker: Identifiable, Sendable, Equatable, Hashable {
    public var id: String
    public var mediaItemID: UUID
    public var recordID: UUID
    public var kind: StudyMarkerKind
    public var timestampSec: TimeInterval
    public var title: String
    public var subtitle: String
    public var colorToken: StudyColorToken
    public var isEditable: Bool

    public init(
        id: String,
        mediaItemID: UUID,
        recordID: UUID,
        kind: StudyMarkerKind,
        timestampSec: TimeInterval,
        title: String,
        subtitle: String = "",
        colorToken: StudyColorToken = .blue,
        isEditable: Bool = true
    ) {
        self.id = id
        self.mediaItemID = mediaItemID
        self.recordID = recordID
        self.kind = kind
        self.timestampSec = StudyTimestampValidator.sanitize(timestampSec)
        self.title = title
        self.subtitle = subtitle
        self.colorToken = colorToken
        self.isEditable = isEditable
    }

    public static func buildUnified(
        mediaItemID: UUID,
        mergedChapters: [MediaChapter],
        bookmarks: [MediaBookmark],
        notes: [StudyNote],
        questions: [QuestionMarker]
    ) -> [StudyTimelineMarker] {
        var markers: [StudyTimelineMarker] = []
        markers.reserveCapacity(mergedChapters.count + bookmarks.count + notes.count + questions.count)
        for ch in mergedChapters {
            markers.append(
                StudyTimelineMarker(
                    id: "chapter-\(ch.id.uuidString)",
                    mediaItemID: mediaItemID,
                    recordID: ch.id,
                    kind: .chapter,
                    timestampSec: ch.startSec,
                    title: ch.title,
                    subtitle: ch.source == .embedded ? "Embedded Chapter" : "User Chapter",
                    colorToken: ch.source == .embedded ? .slate : .blue,
                    isEditable: ch.source == .user
                )
            )
        }
        for bm in bookmarks {
            markers.append(
                StudyTimelineMarker(
                    id: "bookmark-\(bm.id.uuidString)",
                    mediaItemID: mediaItemID,
                    recordID: bm.id,
                    kind: .bookmark,
                    timestampSec: bm.timestampSec,
                    title: bm.title,
                    subtitle: bm.category,
                    colorToken: bm.colorToken,
                    isEditable: true
                )
            )
        }
        for note in notes {
            markers.append(
                StudyTimelineMarker(
                    id: "note-\(note.id.uuidString)",
                    mediaItemID: mediaItemID,
                    recordID: note.id,
                    kind: .note,
                    timestampSec: note.timestampSec,
                    title: note.effectiveTitle,
                    subtitle: note.category,
                    colorToken: note.colorToken,
                    isEditable: true
                )
            )
        }
        for q in questions {
            let color: StudyColorToken = q.markerKind == .important ? .rose : (q.markerKind == .review ? .amber : .violet)
            markers.append(
                StudyTimelineMarker(
                    id: "question-\(q.id.uuidString)",
                    mediaItemID: mediaItemID,
                    recordID: q.id,
                    kind: q.markerKind.markerKind,
                    timestampSec: q.timestampSec,
                    title: q.promptText,
                    subtitle: q.status.displayTitle,
                    colorToken: color,
                    isEditable: true
                )
            )
        }
        return markers.sorted { lhs, rhs in
            if abs(lhs.timestampSec - rhs.timestampSec) > 0.001 {
                return lhs.timestampSec < rhs.timestampSec
            }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
    }
}

// MARK: - Questions, Flashcards & Blind Review

public enum QuestionMarkerKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case question
    case review
    case important

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .question: "Question"
        case .review: "Needs Review"
        case .important: "Important"
        }
    }

    public var markerKind: StudyMarkerKind {
        switch self {
        case .question: .question
        case .review: .review
        case .important: .important
        }
    }

    public var systemImage: String { markerKind.systemImage }
}

public enum ReviewStatus: String, Codable, Sendable, CaseIterable, Identifiable {
    case unresolved
    case needsReview
    case reviewed

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .unresolved: "Unresolved"
        case .needsReview: "Needs Review"
        case .reviewed: "Reviewed"
        }
    }

    public var systemImage: String {
        switch self {
        case .unresolved: "circle"
        case .needsReview: "exclamationmark.arrow.circlepath"
        case .reviewed: "checkmark.circle.fill"
        }
    }
}

public struct QuestionMarker: Identifiable, Codable, Sendable, Equatable, Hashable {
    public var id: UUID
    public var mediaItemID: UUID
    public var timestampSec: TimeInterval
    public var promptText: String
    public var answerText: String
    public var explanationText: String
    public var markerKind: QuestionMarkerKind
    public var status: ReviewStatus
    public var category: String
    public var tags: [String]
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        mediaItemID: UUID,
        timestampSec: TimeInterval,
        promptText: String,
        answerText: String = "",
        explanationText: String = "",
        markerKind: QuestionMarkerKind = .question,
        status: ReviewStatus = .unresolved,
        category: String = "Review",
        tags: [String] = [],
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.mediaItemID = mediaItemID
        self.timestampSec = StudyTimestampValidator.sanitize(timestampSec)
        self.promptText = promptText
        self.answerText = answerText
        self.explanationText = explanationText
        self.markerKind = markerKind
        self.status = status
        self.category = category
        self.tags = StudyTimestampValidator.normalizedTags(tags)
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var isValid: Bool {
        !promptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

public struct Flashcard: Identifiable, Codable, Sendable, Equatable, Hashable {
    public var id: UUID
    public var mediaItemID: UUID
    /// Reserved nullable FK target for Phase 7 Transcript Integration.
    public var transcriptSegmentID: UUID?
    public var timestampSec: TimeInterval
    public var frontText: String
    public var backText: String
    public var category: String
    public var tags: [String]
    public var reviewStatus: ReviewStatus
    public var blindReviewDefaultHidden: Bool
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        mediaItemID: UUID,
        transcriptSegmentID: UUID? = nil,
        timestampSec: TimeInterval,
        frontText: String,
        backText: String,
        category: String = "Active Recall",
        tags: [String] = [],
        reviewStatus: ReviewStatus = .unresolved,
        blindReviewDefaultHidden: Bool = true,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.mediaItemID = mediaItemID
        self.transcriptSegmentID = transcriptSegmentID
        self.timestampSec = StudyTimestampValidator.sanitize(timestampSec)
        self.frontText = frontText
        self.backText = backText
        self.category = category
        self.tags = StudyTimestampValidator.normalizedTags(tags)
        self.reviewStatus = reviewStatus
        self.blindReviewDefaultHidden = blindReviewDefaultHidden
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var isValid: Bool {
        !frontText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !backText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

public enum ReviewQueueTargetKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case question
    case flashcard
    case bookmark
    case note

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .question: "Question"
        case .flashcard: "Flashcard"
        case .bookmark: "Bookmark"
        case .note: "Note"
        }
    }

    public var systemImage: String {
        switch self {
        case .question: "questionmark.diamond"
        case .flashcard: "rectangle.on.rectangle.angled"
        case .bookmark: "bookmark"
        case .note: "note.text"
        }
    }
}

public enum ReviewQueueStatus: String, Codable, Sendable, CaseIterable, Identifiable {
    case pending
    case reviewed

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .pending: "Pending"
        case .reviewed: "Reviewed"
        }
    }
}

public struct ReviewQueueItem: Identifiable, Codable, Sendable, Equatable, Hashable {
    public var id: UUID
    public var mediaItemID: UUID
    public var targetKind: ReviewQueueTargetKind
    public var targetID: UUID
    public var status: ReviewQueueStatus
    public var priorityOrder: Int
    public var dueDate: Date?
    public var lastReviewedAt: Date?
    public var reviewCount: Int
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        mediaItemID: UUID,
        targetKind: ReviewQueueTargetKind,
        targetID: UUID,
        status: ReviewQueueStatus = .pending,
        priorityOrder: Int = 0,
        dueDate: Date? = nil,
        lastReviewedAt: Date? = nil,
        reviewCount: Int = 0,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.mediaItemID = mediaItemID
        self.targetKind = targetKind
        self.targetID = targetID
        self.status = status
        self.priorityOrder = priorityOrder
        self.dueDate = dueDate
        self.lastReviewedAt = lastReviewedAt
        self.reviewCount = max(0, reviewCount)
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public enum BlindReviewConcealMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case concealAnswer
    case concealPrompt

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .concealAnswer: "Hide Answer"
        case .concealPrompt: "Hide Prompt"
        }
    }
}

public struct BlindReviewEntry: Identifiable, Sendable, Equatable, Hashable {
    public var id: String
    public var mediaItemID: UUID
    public var targetKind: ReviewQueueTargetKind
    public var targetID: UUID
    public var timestampSec: TimeInterval
    public var promptText: String
    public var answerText: String
    public var explanationText: String
    public var status: ReviewStatus
    public var category: String
    public var tags: [String]

    public init(
        id: String,
        mediaItemID: UUID,
        targetKind: ReviewQueueTargetKind,
        targetID: UUID,
        timestampSec: TimeInterval,
        promptText: String,
        answerText: String,
        explanationText: String = "",
        status: ReviewStatus,
        category: String = "",
        tags: [String] = []
    ) {
        self.id = id
        self.mediaItemID = mediaItemID
        self.targetKind = targetKind
        self.targetID = targetID
        self.timestampSec = StudyTimestampValidator.sanitize(timestampSec)
        self.promptText = promptText
        self.answerText = answerText
        self.explanationText = explanationText
        self.status = status
        self.category = category
        self.tags = tags
    }
}

public struct BlindReviewControllerState: Sendable, Equatable {
    public var entries: [BlindReviewEntry]
    public var currentIndex: Int
    public var isAnswerRevealed: Bool
    public var concealMode: BlindReviewConcealMode

    public init(
        entries: [BlindReviewEntry] = [],
        currentIndex: Int = 0,
        isAnswerRevealed: Bool = false,
        concealMode: BlindReviewConcealMode = .concealAnswer
    ) {
        self.entries = entries
        if entries.isEmpty {
            self.currentIndex = 0
        } else {
            self.currentIndex = max(0, min(entries.count - 1, currentIndex))
        }
        self.isAnswerRevealed = isAnswerRevealed
        self.concealMode = concealMode
    }

    public var currentEntry: BlindReviewEntry? {
        guard entries.indices.contains(currentIndex) else { return nil }
        return entries[currentIndex]
    }

    /// Returns the prompt side for the active conceal mode. While concealed under `.concealPrompt`,
    /// this intentionally returns `nil` so concealed content never leaks into the view or VoiceOver.
    public var visibleFrontText: String? {
        guard let entry = currentEntry else { return nil }
        switch concealMode {
        case .concealAnswer:
            return entry.promptText
        case .concealPrompt:
            return isAnswerRevealed ? entry.promptText : entry.answerText
        }
    }

    /// Strictly `nil` until `reveal()` is explicitly called by the user.
    public var visibleHiddenText: String? {
        guard isAnswerRevealed, let entry = currentEntry else { return nil }
        switch concealMode {
        case .concealAnswer:
            return entry.answerText.isEmpty ? "No written answer saved." : entry.answerText
        case .concealPrompt:
            return entry.promptText
        }
    }

    public var visibleExplanationText: String? {
        guard isAnswerRevealed, let entry = currentEntry, !entry.explanationText.isEmpty else { return nil }
        return entry.explanationText
    }

    public mutating func reveal() {
        guard currentEntry != nil else { return }
        isAnswerRevealed = true
    }

    public mutating func conceal() {
        isAnswerRevealed = false
    }

    public mutating func select(index: Int) {
        guard entries.indices.contains(index) else { return }
        currentIndex = index
        isAnswerRevealed = false
    }

    public mutating func next() {
        guard !entries.isEmpty else { return }
        currentIndex = (currentIndex + 1) % entries.count
        isAnswerRevealed = false
    }

    public mutating func previous() {
        guard !entries.isEmpty else { return }
        currentIndex = (currentIndex - 1 + entries.count) % entries.count
        isAnswerRevealed = false
    }

    public mutating func setConcealMode(_ mode: BlindReviewConcealMode) {
        concealMode = mode
        isAnswerRevealed = false
    }
}

// MARK: - Watched Intervals & Study Sessions

public struct WatchedInterval: Identifiable, Codable, Sendable, Equatable, Hashable {
    public var id: UUID
    public var startSec: TimeInterval
    public var endSec: TimeInterval

    public init(id: UUID = UUID(), startSec: TimeInterval, endSec: TimeInterval) {
        self.id = id
        let s = StudyTimestampValidator.sanitize(startSec)
        let e = max(s, StudyTimestampValidator.sanitize(endSec))
        self.startSec = s
        self.endSec = e
    }

    public var duration: TimeInterval { max(0, endSec - startSec) }
}

public enum WatchedIntervalMerger {
    public static func merge(_ intervals: [WatchedInterval], tolerance: TimeInterval = 1.0) -> [WatchedInterval] {
        let valid = intervals
            .filter { $0.endSec - $0.startSec > 0.05 }
            .sorted { lhs, rhs in
                if abs(lhs.startSec - rhs.startSec) > 0.0001 {
                    return lhs.startSec < rhs.startSec
                }
                return lhs.endSec < rhs.endSec
            }
        guard var current = valid.first else { return [] }
        var merged: [WatchedInterval] = []
        let cleanTol = max(0, tolerance)
        for next in valid.dropFirst() {
            if next.startSec <= current.endSec + cleanTol {
                current = WatchedInterval(
                    id: current.id,
                    startSec: current.startSec,
                    endSec: max(current.endSec, next.endSec)
                )
            } else {
                merged.append(current)
                current = next
            }
        }
        merged.append(current)
        return merged
    }

    public static func uniqueWatchedDuration(_ intervals: [WatchedInterval], tolerance: TimeInterval = 1.0) -> TimeInterval {
        merge(intervals, tolerance: tolerance).reduce(0) { $0 + $1.duration }
    }

    public static func watchedPercentage(intervals: [WatchedInterval], duration: TimeInterval, tolerance: TimeInterval = 1.0) -> Double {
        guard duration.isFinite, duration > 0 else { return 0 }
        let unique = uniqueWatchedDuration(intervals, tolerance: tolerance)
        return max(0, min(1, unique / duration))
    }
}

/// Tracks genuine watched media segments without counting seeks, paused intervals, buffering, or replay inflation.
public struct WatchedSegmentTracker: Sendable, Equatable {
    public private(set) var mediaItemID: UUID?
    public private(set) var committedIntervals: [WatchedInterval] = []
    private var openStartSec: TimeInterval?
    private var openLastSec: TimeInterval?

    public init(mediaItemID: UUID? = nil, initialIntervals: [WatchedInterval] = []) {
        self.mediaItemID = mediaItemID
        self.committedIntervals = WatchedIntervalMerger.merge(initialIntervals)
    }

    public mutating func reset(mediaItemID: UUID?, intervals: [WatchedInterval] = []) {
        self.mediaItemID = mediaItemID
        self.committedIntervals = WatchedIntervalMerger.merge(intervals)
        self.openStartSec = nil
        self.openLastSec = nil
    }

    public mutating func recordStateSample(
        mediaItemID: UUID?,
        status: PlaybackStatus,
        currentTime: TimeInterval,
        playbackRate: Double
    ) -> Bool {
        guard let activeID = self.mediaItemID, activeID == mediaItemID else { return false }
        let cleanTime = StudyTimestampValidator.sanitize(currentTime)

        guard status == .playing, currentTime.isFinite else {
            return closeOpenSegmentIfNeeded()
        }

        guard let start = openStartSec, let last = openLastSec else {
            openStartSec = cleanTime
            openLastSec = cleanTime
            return false
        }

        let delta = cleanTime - last
        let forwardSeekThreshold = max(2.5, max(0.25, playbackRate) * 2.5)
        // Backward jump (e.g. backward seek or A-B loop wrap) or large forward skip: close previous continuous segment cleanly.
        if delta < -0.5 || delta > forwardSeekThreshold {
            var changed = false
            if last - start > 0.2 {
                committedIntervals = WatchedIntervalMerger.merge(
                    committedIntervals + [WatchedInterval(startSec: start, endSec: last)]
                )
                changed = true
            }
            openStartSec = cleanTime
            openLastSec = cleanTime
            return changed
        }

        if delta > 0 {
            openLastSec = cleanTime
        }
        return false
    }

    @discardableResult
    public mutating func closeOpenSegmentIfNeeded() -> Bool {
        guard let start = openStartSec, let last = openLastSec else {
            openStartSec = nil
            openLastSec = nil
            return false
        }
        openStartSec = nil
        openLastSec = nil
        guard last - start > 0.2 else { return false }
        committedIntervals = WatchedIntervalMerger.merge(
            committedIntervals + [WatchedInterval(startSec: start, endSec: last)]
        )
        return true
    }

    public var currentIntervalsIncludingOpen: [WatchedInterval] {
        guard let start = openStartSec, let last = openLastSec, last - start > 0.2 else {
            return committedIntervals
        }
        return WatchedIntervalMerger.merge(
            committedIntervals + [WatchedInterval(startSec: start, endSec: last)]
        )
    }

    public var uniqueWatchedSeconds: TimeInterval {
        WatchedIntervalMerger.uniqueWatchedDuration(currentIntervalsIncludingOpen)
    }

    public func watchedFraction(duration: TimeInterval) -> Double {
        WatchedIntervalMerger.watchedPercentage(intervals: currentIntervalsIncludingOpen, duration: duration)
    }
}

public struct StudySessionRecord: Identifiable, Codable, Sendable, Equatable, Hashable {
    public var id: UUID
    public var mediaItemID: UUID
    public var startedAt: Date
    public var endedAt: Date?
    public var activeSeconds: TimeInterval
    public var notesCreatedCount: Int
    public var flashcardsReviewedCount: Int
    public var isActive: Bool

    public init(
        id: UUID = UUID(),
        mediaItemID: UUID,
        startedAt: Date = Date(),
        endedAt: Date? = nil,
        activeSeconds: TimeInterval = 0,
        notesCreatedCount: Int = 0,
        flashcardsReviewedCount: Int = 0,
        isActive: Bool = true
    ) {
        self.id = id
        self.mediaItemID = mediaItemID
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.activeSeconds = max(0, activeSeconds.isFinite ? activeSeconds : 0)
        self.notesCreatedCount = max(0, notesCreatedCount)
        self.flashcardsReviewedCount = max(0, flashcardsReviewedCount)
        self.isActive = isActive
    }
}

/// Monotonic uptime-based study timer so Mac sleep or clock adjustments never inflate elapsed study duration.
public struct StudySessionTimer: Sendable, Equatable {
    public private(set) var accumulatedSeconds: TimeInterval
    private var runningSinceUptimeNs: UInt64?

    public init(accumulatedSeconds: TimeInterval = 0) {
        self.accumulatedSeconds = max(0, accumulatedSeconds.isFinite ? accumulatedSeconds : 0)
    }

    public var isRunning: Bool { runningSinceUptimeNs != nil }

    public mutating func start(nowUptimeNs: UInt64 = DispatchTime.now().uptimeNanoseconds) {
        guard runningSinceUptimeNs == nil else { return }
        runningSinceUptimeNs = nowUptimeNs
    }

    public mutating func pause(nowUptimeNs: UInt64 = DispatchTime.now().uptimeNanoseconds) {
        guard let since = runningSinceUptimeNs else { return }
        if nowUptimeNs >= since {
            accumulatedSeconds += Double(nowUptimeNs - since) / 1_000_000_000.0
        }
        runningSinceUptimeNs = nil
    }

    public mutating func reset() {
        accumulatedSeconds = 0
        runningSinceUptimeNs = nil
    }

    public func currentElapsed(nowUptimeNs: UInt64 = DispatchTime.now().uptimeNanoseconds) -> TimeInterval {
        guard let since = runningSinceUptimeNs, nowUptimeNs >= since else {
            return accumulatedSeconds
        }
        return accumulatedSeconds + Double(nowUptimeNs - since) / 1_000_000_000.0
    }
}

// MARK: - Playback History, Resume & A-B Loop Presets

public struct ResumePositionRecord: Codable, Sendable, Equatable {
    public var mediaItemID: UUID
    public var positionSec: TimeInterval
    public var durationSec: TimeInterval
    public var isCompleted: Bool
    public var updatedAt: Date

    public init(
        mediaItemID: UUID,
        positionSec: TimeInterval,
        durationSec: TimeInterval,
        isCompleted: Bool = false,
        updatedAt: Date = Date()
    ) {
        self.mediaItemID = mediaItemID
        self.positionSec = StudyTimestampValidator.sanitize(positionSec)
        self.durationSec = StudyTimestampValidator.sanitize(durationSec)
        self.isCompleted = isCompleted
        self.updatedAt = updatedAt
    }

    public static func evaluateCompletion(position: TimeInterval, duration: TimeInterval) -> Bool {
        guard duration.isFinite, duration > 10.0, position.isFinite else { return false }
        return position >= duration * 0.95
    }
}

public struct PlaybackHistoryEntry: Identifiable, Codable, Sendable, Equatable {
    public var id: UUID
    public var mediaItemID: UUID
    public var startedAt: Date
    public var endedAt: Date
    public var watchedSeconds: TimeInterval
    public var completed: Bool

    public init(
        id: UUID = UUID(),
        mediaItemID: UUID,
        startedAt: Date = Date(),
        endedAt: Date = Date(),
        watchedSeconds: TimeInterval = 0,
        completed: Bool = false
    ) {
        self.id = id
        self.mediaItemID = mediaItemID
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.watchedSeconds = max(0, watchedSeconds.isFinite ? watchedSeconds : 0)
        self.completed = completed
    }
}

public struct ABLoopPresetRecord: Identifiable, Codable, Sendable, Equatable, Hashable {
    public var id: UUID
    public var mediaItemID: UUID
    public var label: String
    public var startSec: TimeInterval
    public var endSec: TimeInterval
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        mediaItemID: UUID,
        label: String,
        startSec: TimeInterval,
        endSec: TimeInterval,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.mediaItemID = mediaItemID
        self.label = label
        self.startSec = StudyTimestampValidator.sanitize(startSec)
        self.endSec = StudyTimestampValidator.sanitize(endSec)
        self.createdAt = createdAt
    }

    public func isValid(duration: TimeInterval?) -> Bool {
        guard startSec.isFinite, endSec.isFinite, startSec >= 0, endSec > startSec else { return false }
        if let duration, duration.isFinite, duration > 0 {
            return startSec < duration && endSec <= duration + 0.25
        }
        return true
    }
}

public struct StudyWorkspacePreferences: Codable, Sendable, Equatable {
    public static let minPanelWidth: Double = 320
    public static let maxPanelWidth: Double = 560

    public var isStudyModeEnabled: Bool
    public var selectedTabRaw: String
    public var panelWidth: Double
    /// Documented default: `true` because learners pause lecture video while typing detailed notes.
    public var timerContinuesDuringVideoPause: Bool
    public var autoPauseOnQuickNote: Bool

    public init(
        isStudyModeEnabled: Bool = false,
        selectedTabRaw: String = "Notes",
        panelWidth: Double = 380,
        timerContinuesDuringVideoPause: Bool = true,
        autoPauseOnQuickNote: Bool = false
    ) {
        self.isStudyModeEnabled = isStudyModeEnabled
        self.selectedTabRaw = selectedTabRaw
        self.panelWidth = Self.clampPanelWidth(panelWidth)
        self.timerContinuesDuringVideoPause = timerContinuesDuringVideoPause
        self.autoPauseOnQuickNote = autoPauseOnQuickNote
    }

    public static func clampPanelWidth(_ width: Double) -> Double {
        guard width.isFinite else { return 380 }
        return max(minPanelWidth, min(maxPanelWidth, width))
    }
}

// MARK: - Study Export Formatter (Markdown, Plain Text, Safe CSV, JSON)

public enum StudyExportFormat: String, Codable, Sendable, CaseIterable, Identifiable {
    case markdown
    case plainText
    case csv
    case json

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .markdown: "Markdown (.md)"
        case .plainText: "Plain Text (.txt)"
        case .csv: "CSV (.csv)"
        case .json: "JSON (.json)"
        }
    }

    public var fileExtension: String {
        switch self {
        case .markdown: "md"
        case .plainText: "txt"
        case .csv: "csv"
        case .json: "json"
        }
    }
}

public enum StudyExportFormatter {
    public struct ExportBundlePayload: Codable, Sendable, Equatable {
        public var schemaVersion: Int = 1
        public var exportedAt: Date
        public var mediaID: UUID
        public var mediaTitle: String
        public var bookmarks: [MediaBookmark]
        public var notes: [StudyNote]
    }

    public static func format(
        _ format: StudyExportFormat,
        mediaTitle: String,
        mediaID: UUID,
        notes: [StudyNote],
        bookmarks: [MediaBookmark],
        exportedAt: Date = Date()
    ) throws -> Data {
        let sortedNotes = notes.sorted { $0.timestampSec < $1.timestampSec }
        let sortedBookmarks = bookmarks.sorted { $0.timestampSec < $1.timestampSec }

        switch format {
        case .markdown:
            var lines: [String] = []
            lines.append("# Study Export — \(mediaTitle)")
            lines.append("")
            lines.append("- Media ID: `\(mediaID.uuidString)`")
            lines.append("- Bookmarks: \(sortedBookmarks.count)")
            lines.append("- Notes: \(sortedNotes.count)")
            lines.append("")
            if !sortedBookmarks.isEmpty {
                lines.append("## Bookmarks")
                lines.append("")
                for bm in sortedBookmarks {
                    let cat = bm.category.isEmpty ? "General" : bm.category
                    lines.append("- **[\(TimecodeFormatter.format(bm.timestampSec))] \(bm.title)** (`\(cat)` · \(bm.colorToken.displayName))")
                    if !bm.details.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        lines.append("  \(bm.details)")
                    }
                }
                lines.append("")
            }
            if !sortedNotes.isEmpty {
                lines.append("## Timestamped Notes")
                lines.append("")
                for note in sortedNotes {
                    let tags = note.tags.isEmpty ? "" : " | Tags: \(note.tags.joined(separator: ", "))"
                    lines.append("### [\(TimecodeFormatter.format(note.timestampSec))] \(note.effectiveTitle)")
                    lines.append("Category: `\(note.category)`\(tags)")
                    lines.append("")
                    lines.append(note.bodyMarkdown)
                    lines.append("")
                }
            }
            return Data(lines.joined(separator: "\n").utf8)

        case .plainText:
            var lines: [String] = []
            lines.append("STUDY EXPORT: \(mediaTitle)")
            lines.append("Media ID: \(mediaID.uuidString)")
            lines.append(String(repeating: "-", count: 48))
            for bm in sortedBookmarks {
                lines.append("[BOOKMARK \(TimecodeFormatter.format(bm.timestampSec))] \(bm.title) (\(bm.category))")
                if !bm.details.isEmpty { lines.append("  \(bm.details)") }
            }
            if !sortedBookmarks.isEmpty && !sortedNotes.isEmpty { lines.append("") }
            for note in sortedNotes {
                let tagPart = note.tags.isEmpty ? "" : " [Tags: \(note.tags.joined(separator: "; "))]"
                lines.append("[NOTE \(TimecodeFormatter.format(note.timestampSec))] \(note.effectiveTitle) (\(note.category))\(tagPart)")
                lines.append(note.bodyMarkdown)
                lines.append("")
            }
            return Data(lines.joined(separator: "\n").utf8)

        case .csv:
            var rows: [String] = []
            rows.append("kind,timestamp_sec,timestamp_formatted,title,body,category,tags,color,media_id")
            for bm in sortedBookmarks {
                let fields = [
                    "bookmark",
                    String(format: "%.3f", bm.timestampSec),
                    TimecodeFormatter.format(bm.timestampSec),
                    bm.title,
                    bm.details,
                    bm.category,
                    "",
                    bm.colorToken.rawValue,
                    mediaID.uuidString
                ]
                rows.append(fields.map(escapeCSVField).joined(separator: ","))
            }
            for note in sortedNotes {
                let fields = [
                    "note",
                    String(format: "%.3f", note.timestampSec),
                    TimecodeFormatter.format(note.timestampSec),
                    note.effectiveTitle,
                    note.bodyMarkdown,
                    note.category,
                    note.tags.joined(separator: "; "),
                    note.colorToken.rawValue,
                    mediaID.uuidString
                ]
                rows.append(fields.map(escapeCSVField).joined(separator: ","))
            }
            // UTF-8 BOM ensures Excel/Numbers opens Arabic + Unicode cleanly on macOS.
            let bom = Data([0xEF, 0xBB, 0xBF])
            var out = bom
            out.append(Data(rows.joined(separator: "\r\n").utf8))
            return out

        case .json:
            let payload = ExportBundlePayload(
                exportedAt: exportedAt,
                mediaID: mediaID,
                mediaTitle: mediaTitle,
                bookmarks: sortedBookmarks,
                notes: sortedNotes
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            return try encoder.encode(payload)
        }
    }

    /// Escapes RFC-4180 CSV fields and neutralizes spreadsheet formula injection (`=`, `+`, `-`, `@`, `\t`, `\r`).
    public static func escapeCSVField(_ raw: String) -> String {
        var sanitized = raw
        if let first = sanitized.first, ["=", "+", "-", "@", "\t", "\r"].contains(first) {
            sanitized = "'" + sanitized
        }
        let escaped = sanitized.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"\(escaped)\""
    }
}
