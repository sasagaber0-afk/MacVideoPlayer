import Foundation

public enum TranscriptFormat: String, Codable, Sendable, CaseIterable, Identifiable {
    case txt
    case srt
    case vtt
    case ass
    case ssa
    case manual

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .txt: "TXT (Untimed)"
        case .srt: "SRT"
        case .vtt: "WebVTT"
        case .ass: "ASS"
        case .ssa: "SSA"
        case .manual: "Manual"
        }
    }

    public static let supportedImportExtensions: Set<String> = ["txt", "srt", "vtt", "ass", "ssa"]
}

public enum TranscriptDiagnosticSeverity: String, Codable, Sendable, Equatable {
    case info
    case warning
    case error
}

public struct TranscriptImportDiagnostic: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: UUID
    public var severity: TranscriptDiagnosticSeverity
    public var lineNumber: Int?
    public var message: String

    public init(
        id: UUID = UUID(),
        severity: TranscriptDiagnosticSeverity,
        lineNumber: Int? = nil,
        message: String
    ) {
        self.id = id
        self.severity = severity
        self.lineNumber = lineNumber
        self.message = message
    }
}

public struct TranscriptDocument: Identifiable, Codable, Sendable, Equatable, Hashable {
    public var id: UUID
    public var mediaItemID: UUID
    public var title: String
    public var sourceFormat: TranscriptFormat
    public var sourceFilename: String?
    public var sourceFilePath: String?
    public var syncOffsetSec: Double
    public var isPrimary: Bool
    public var importDiagnostics: [TranscriptImportDiagnostic]
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        mediaItemID: UUID,
        title: String,
        sourceFormat: TranscriptFormat,
        sourceFilename: String? = nil,
        sourceFilePath: String? = nil,
        syncOffsetSec: Double = 0,
        isPrimary: Bool = true,
        importDiagnostics: [TranscriptImportDiagnostic] = [],
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.mediaItemID = mediaItemID
        self.title = title
        self.sourceFormat = sourceFormat
        self.sourceFilename = sourceFilename
        self.sourceFilePath = sourceFilePath
        self.syncOffsetSec = syncOffsetSec.isFinite ? syncOffsetSec : 0
        self.isPrimary = isPrimary
        self.importDiagnostics = importDiagnostics
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// Explicit sign convention across MacVideoPlayer Phase 7:
    /// Effective media timestamp = source transcript timestamp + syncOffsetSec.
    public static func effectiveTimestamp(source: Double, offset: Double) -> Double {
        let s = source.isFinite ? source : 0
        let o = offset.isFinite ? offset : 0
        return s + o
    }
}

public struct TranscriptSegment: Identifiable, Codable, Sendable, Equatable, Hashable {
    public var id: UUID
    public var transcriptID: UUID
    public var mediaItemID: UUID
    public var sortOrder: Int
    public var startSec: Double?
    public var endSec: Double?
    public var text: String
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        transcriptID: UUID,
        mediaItemID: UUID,
        sortOrder: Int,
        startSec: Double? = nil,
        endSec: Double? = nil,
        text: String,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.transcriptID = transcriptID
        self.mediaItemID = mediaItemID
        self.sortOrder = max(0, sortOrder)

        if let s = startSec, s.isFinite, s >= 0 {
            self.startSec = s
            if let e = endSec, e.isFinite, e >= s {
                self.endSec = e
            } else {
                self.endSec = nil
            }
        } else {
            self.startSec = nil
            self.endSec = nil
        }

        self.text = text
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var isTimed: Bool {
        startSec != nil
    }

    public func effectiveStart(offset: Double) -> Double? {
        guard let startSec else { return nil }
        return TranscriptDocument.effectiveTimestamp(source: startSec, offset: offset)
    }

    public func effectiveEnd(offset: Double) -> Double? {
        guard let endSec else { return nil }
        return TranscriptDocument.effectiveTimestamp(source: endSec, offset: offset)
    }

    /// Computes a clamped, positive-duration playback interval `[start, end]` inside `[0, mediaDuration]`
    /// if possible, or returns `nil` when untimed, negative/inverted, or completely outside media bounds.
    public func effectiveRepeatInterval(offset: Double, mediaDuration: Double?) -> (start: Double, end: Double)? {
        guard let rawStart = effectiveStart(offset: offset),
              let rawEnd = effectiveEnd(offset: offset),
              rawStart.isFinite, rawEnd.isFinite, rawEnd > rawStart else {
            return nil
        }

        let clampedStart = max(0, rawStart)
        let clampedEnd: Double
        if let duration = mediaDuration, duration.isFinite, duration > 0 {
            clampedEnd = min(duration, rawEnd)
        } else {
            clampedEnd = rawEnd
        }
        guard clampedEnd - clampedStart >= 0.05 else {
            return nil
        }
        return (clampedStart, clampedEnd)
    }

    public func isEffectiveStartOutOfBounds(offset: Double, mediaDuration: Double?) -> Bool {
        guard let eff = effectiveStart(offset: offset) else { return false }
        if eff < 0 { return true }
        if let mediaDuration, mediaDuration.isFinite, mediaDuration > 0, eff > mediaDuration {
            return true
        }
        return false
    }
}

public struct TranscriptImportResult: Sendable, Equatable {
    public var format: TranscriptFormat
    public var segments: [TranscriptSegment]
    public var diagnostics: [TranscriptImportDiagnostic]

    public var hasTiming: Bool {
        segments.contains(where: \.isTimed)
    }

    public var timedCount: Int {
        segments.count(where: \.isTimed)
    }

    public var untimedCount: Int {
        segments.count - timedCount
    }

    public init(
        format: TranscriptFormat,
        segments: [TranscriptSegment],
        diagnostics: [TranscriptImportDiagnostic] = []
    ) {
        self.format = format
        self.segments = segments
        self.diagnostics = diagnostics
    }
}

public struct TranscriptSearchMatch: Identifiable, Codable, Sendable, Equatable, Hashable {
    public var segmentID: UUID
    public var sortOrder: Int
    public var startSec: Double?
    public var snippet: String

    public var id: UUID { segmentID }

    public init(segmentID: UUID, sortOrder: Int, startSec: Double?, snippet: String) {
        self.segmentID = segmentID
        self.sortOrder = sortOrder
        self.startSec = startSec
        self.snippet = snippet
    }
}

public struct TemporarySegmentRepeatState: Sendable, Equatable {
    public var segmentID: UUID
    public var startSec: Double
    public var endSec: Double
    public var previousABLoopA: Double?
    public var previousABLoopB: Double?

    public init(
        segmentID: UUID,
        startSec: Double,
        endSec: Double,
        previousABLoopA: Double? = nil,
        previousABLoopB: Double? = nil
    ) {
        self.segmentID = segmentID
        self.startSec = startSec
        self.endSec = endSec
        self.previousABLoopA = previousABLoopA
        self.previousABLoopB = previousABLoopB
    }
}

/// Binary-search temporal index over timed segments (`O(log N)` amortized lookup without scanning all rows on every tick).
public struct TranscriptTimelineIndex: Sendable {
    private struct Entry: Sendable {
        let segmentID: UUID
        let start: Double
        let end: Double?
        let resolvedEndForActiveWindow: Double
        let sortOrder: Int
        var maxResolvedEndPrefix: Double
    }

    private let entries: [Entry]
    public var isEmpty: Bool { entries.isEmpty }

    public init(segments: [TranscriptSegment]) {
        let timed = segments
            .compactMap { seg -> (UUID, Double, Double?, Int)? in
                guard let start = seg.startSec, start.isFinite else { return nil }
                return (seg.id, start, seg.endSec, seg.sortOrder)
            }
            .sorted { lhs, rhs in
                if abs(lhs.1 - rhs.1) > 0.0001 {
                    return lhs.1 < rhs.1
                }
                return lhs.3 < rhs.3
            }

        var built: [Entry] = []
        built.reserveCapacity(timed.count)
        var runningMaxEnd = -Double.infinity
        for idx in timed.indices {
            let (id, start, explicitEnd, sortOrder) = timed[idx]
            let activeEnd: Double
            if let explicitEnd, explicitEnd >= start {
                activeEnd = explicitEnd
            } else if idx + 1 < timed.count {
                activeEnd = max(start, timed[idx + 1].1)
            } else {
                activeEnd = Double.infinity
            }
            runningMaxEnd = max(runningMaxEnd, activeEnd)
            built.append(
                Entry(
                    segmentID: id,
                    start: start,
                    end: explicitEnd,
                    resolvedEndForActiveWindow: activeEnd,
                    sortOrder: sortOrder,
                    maxResolvedEndPrefix: runningMaxEnd
                )
            )
        }
        self.entries = built
    }

    /// Resolves the active segment ID for a given media playback timestamp and transcript sync offset.
    /// Deterministic policy:
    /// - Timed intervals use half-open `[effectiveStart, effectiveEnd)` (with tolerance at exact end of open-ended/final cue).
    /// - Gaps between closed cues return `nil` rather than highlighting an unrelated cue.
    /// - For overlapping active cues, the latest-starting active cue wins (tie-breaker: lowest `sortOrder`).
    public func activeSegmentID(at mediaTime: Double, offset: Double, mediaDuration: Double? = nil) -> UUID? {
        guard !entries.isEmpty, mediaTime.isFinite else { return nil }
        let safeOffset = offset.isFinite ? offset : 0
        // Convert mediaTime into transcript source time: mediaTime = sourceTime + offset => sourceTime = mediaTime - offset.
        let sourceTime = mediaTime - safeOffset
        guard sourceTime.isFinite else { return nil }

        // Binary search for upper bound index where entry.start <= sourceTime
        var lo = 0
        var hi = entries.count
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            if entries[mid].start <= sourceTime + 0.0005 {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        guard lo > 0 else { return nil }

        var best: Entry?
        for idx in stride(from: lo - 1, through: 0, by: -1) {
            let entry = entries[idx]
            // Prefix max-end pruning guarantees O(log N) lookup without full array scans.
            if entry.maxResolvedEndPrefix < sourceTime - 0.0005 {
                break
            }
            let isWithinEnd: Bool
            if entry.resolvedEndForActiveWindow == .infinity {
                if let mediaDuration, mediaDuration.isFinite, mediaDuration > 0 {
                    isWithinEnd = (mediaTime <= mediaDuration + 0.05)
                } else {
                    isWithinEnd = true
                }
            } else {
                isWithinEnd = sourceTime < entry.resolvedEndForActiveWindow
            }
            if entry.start <= sourceTime + 0.0005 && isWithinEnd {
                if let currentBest = best {
                    if abs(entry.start - currentBest.start) <= 0.0005 && entry.sortOrder < currentBest.sortOrder {
                        best = entry
                    } else if entry.start > currentBest.start {
                        best = entry
                    }
                } else {
                    best = entry
                }
            }
        }
        return best?.segmentID
    }
}
