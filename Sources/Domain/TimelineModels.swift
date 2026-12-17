import Foundation

public struct TimelineMarkerFilterState: Codable, Sendable, Equatable {
    public var showMarkers: Bool
    public var enabledKinds: Set<StudyMarkerKind>
    public var showABLoopRange: Bool
    public var showHoverThumbnails: Bool

    public init(
        showMarkers: Bool = true,
        enabledKinds: Set<StudyMarkerKind> = Set(StudyMarkerKind.allCases),
        showABLoopRange: Bool = true,
        showHoverThumbnails: Bool = true
    ) {
        self.showMarkers = showMarkers
        self.enabledKinds = enabledKinds
        self.showABLoopRange = showABLoopRange
        self.showHoverThumbnails = showHoverThumbnails
    }

    public func isVisible(_ marker: StudyTimelineMarker) -> Bool {
        showMarkers && enabledKinds.contains(marker.kind)
    }

    public mutating func toggleKind(_ kind: StudyMarkerKind) {
        if enabledKinds.contains(kind) {
            enabledKinds.remove(kind)
        } else {
            enabledKinds.insert(kind)
        }
    }
}

public struct TimelineZoomWindow: Sendable, Equatable {
    public static let minZoom: Double = 1.0
    public static let maxZoom: Double = 8.0
    public static let zoomPresets: [Double] = [1.0, 2.0, 4.0, 8.0]

    public let zoomLevel: Double
    public let centerSec: TimeInterval
    public let duration: TimeInterval

    public init(zoomLevel: Double = 1.0, centerSec: TimeInterval = 0, duration: TimeInterval) {
        let safeDuration = max(0, duration.isFinite ? duration : 0)
        let clampedZoom = max(Self.minZoom, min(Self.maxZoom, zoomLevel.isFinite ? zoomLevel : 1.0))
        self.duration = safeDuration
        self.zoomLevel = clampedZoom
        let safeCenter = max(0, min(safeDuration, centerSec.isFinite ? centerSec : 0))
        self.centerSec = safeCenter
    }

    public var isZoomed: Bool {
        zoomLevel > 1.001 && duration > 0
    }

    public var visibleDuration: TimeInterval {
        guard duration > 0 else { return 0 }
        return duration / zoomLevel
    }

    public var visibleStartSec: TimeInterval {
        guard duration > 0, isZoomed else { return 0 }
        let half = visibleDuration * 0.5
        let rawStart = centerSec - half
        return max(0, min(duration - visibleDuration, rawStart))
    }

    public var visibleEndSec: TimeInterval {
        guard duration > 0, isZoomed else { return duration }
        return min(duration, visibleStartSec + visibleDuration)
    }

    public func time(forNormalizedX ratio: Double) -> TimeInterval {
        guard duration > 0 else { return 0 }
        let clamped = max(0, min(1, ratio.isFinite ? ratio : 0))
        return visibleStartSec + clamped * max(0.0001, visibleEndSec - visibleStartSec)
    }

    public func normalizedX(forTime time: TimeInterval) -> Double {
        guard duration > 0 else { return 0 }
        let span = max(0.0001, visibleEndSec - visibleStartSec)
        return max(0, min(1, (time - visibleStartSec) / span))
    }

    public func contains(_ time: TimeInterval) -> Bool {
        guard duration > 0 else { return false }
        return time >= visibleStartSec - 0.0001 && time <= visibleEndSec + 0.0001
    }
}

public struct TimelineMarkerCluster: Identifiable, Sendable, Equatable {
    public var id: String
    public var markers: [StudyTimelineMarker]
    public var representativeTimestampSec: TimeInterval
    public var primaryKind: StudyMarkerKind
    public var normalizedX: Double

    public var isCluster: Bool { markers.count > 1 }
    public var count: Int { markers.count }

    public init(
        id: String,
        markers: [StudyTimelineMarker],
        representativeTimestampSec: TimeInterval,
        primaryKind: StudyMarkerKind,
        normalizedX: Double
    ) {
        self.id = id
        self.markers = markers
        self.representativeTimestampSec = representativeTimestampSec
        self.primaryKind = primaryKind
        self.normalizedX = normalizedX
    }

    public static func cluster(
        _ markers: [StudyTimelineMarker],
        in window: TimelineZoomWindow,
        trackWidth: Double,
        minSeparationPx: Double = 10.0
    ) -> [TimelineMarkerCluster] {
        guard window.duration > 0, trackWidth > 1 else { return [] }
        let visible = markers
            .filter { window.contains($0.timestampSec) }
            .sorted { $0.timestampSec < $1.timestampSec }
        guard !visible.isEmpty else { return [] }

        var clusters: [TimelineMarkerCluster] = []
        var bucket: [StudyTimelineMarker] = []
        var bucketAnchorX: Double = 0

        for marker in visible {
            let ratio = window.normalizedX(forTime: marker.timestampSec)
            let x = ratio * trackWidth
            if bucket.isEmpty {
                bucket = [marker]
                bucketAnchorX = x
            } else if abs(x - bucketAnchorX) <= minSeparationPx {
                bucket.append(marker)
            } else {
                clusters.append(makeCluster(from: bucket, window: window))
                bucket = [marker]
                bucketAnchorX = x
            }
        }
        if !bucket.isEmpty {
            clusters.append(makeCluster(from: bucket, window: window))
        }
        return clusters
    }

    private static func makeCluster(from markers: [StudyTimelineMarker], window: TimelineZoomWindow) -> TimelineMarkerCluster {
        let first = markers[0]
        let avgTime = markers.reduce(0.0) { $0 + $1.timestampSec } / Double(markers.count)
        let primary = prioritizedKind(in: markers)
        let id = markers.map(\.id).joined(separator: "|")
        return TimelineMarkerCluster(
            id: id,
            markers: markers,
            representativeTimestampSec: markers.count == 1 ? first.timestampSec : avgTime,
            primaryKind: primary,
            normalizedX: window.normalizedX(forTime: markers.count == 1 ? first.timestampSec : avgTime)
        )
    }

    private static func prioritizedKind(in markers: [StudyTimelineMarker]) -> StudyMarkerKind {
        let priority: [StudyMarkerKind] = [.important, .question, .review, .chapter, .bookmark, .note]
        for kind in priority {
            if markers.contains(where: { $0.kind == kind }) {
                return kind
            }
        }
        return markers[0].kind
    }
}

public struct ThumbnailCachePolicy: Sendable, Equatable {
    public var maxDiskBytes: Int64
    public var maxMemoryEntries: Int
    public var maxImageWidth: Int
    public var jpegQuality: Double

    public static let `default` = ThumbnailCachePolicy()

    public init(
        maxDiskBytes: Int64 = 128 * 1024 * 1024,
        maxMemoryEntries: Int = 120,
        maxImageWidth: Int = 320,
        jpegQuality: Double = 0.78
    ) {
        self.maxDiskBytes = max(256 * 1024, maxDiskBytes)
        self.maxMemoryEntries = max(4, maxMemoryEntries)
        self.maxImageWidth = max(96, min(640, maxImageWidth))
        self.jpegQuality = max(0.3, min(0.95, jpegQuality))
    }

    /// Adaptive quantization bucket to balance crisp slide accuracy and cache hits across 1–3 hour lectures.
    public static func bucketStep(forDuration duration: TimeInterval) -> TimeInterval {
        let safeDuration = max(0, duration.isFinite ? duration : 0)
        if safeDuration < 120 {
            return 0.5
        } else if safeDuration < 1200 {
            return 1.0
        } else if safeDuration < 3600 {
            return 1.5
        } else {
            return 2.0
        }
    }

    public static func maxAcceptableDrift(forDuration duration: TimeInterval) -> TimeInterval {
        max(2.0, bucketStep(forDuration: duration) * 1.75)
    }

    public static func quantize(timestamp: TimeInterval, duration: TimeInterval) -> TimeInterval {
        let safeTime = max(0, timestamp.isFinite ? timestamp : 0)
        let safeDuration = max(0, duration.isFinite ? duration : 0)
        let step = bucketStep(forDuration: safeDuration)
        let quantized = (safeTime / step).rounded() * step
        return safeDuration > 0 ? min(safeDuration, max(0, quantized)) : quantized
    }
}

public struct ThumbnailCacheEntryRecord: Codable, Sendable, Equatable, Identifiable {
    public var id: String { cacheKey }
    public var cacheKey: String
    public var mediaIdentityKey: String
    public var contentFingerprint: String
    public var timestampSec: TimeInterval
    public var fileName: String
    public var byteSize: Int64
    public var width: Int
    public var height: Int
    public var createdAt: Date
    public var lastAccessedAt: Date

    public init(
        cacheKey: String,
        mediaIdentityKey: String,
        contentFingerprint: String,
        timestampSec: TimeInterval,
        fileName: String,
        byteSize: Int64,
        width: Int,
        height: Int,
        createdAt: Date = Date(),
        lastAccessedAt: Date = Date()
    ) {
        self.cacheKey = cacheKey
        self.mediaIdentityKey = mediaIdentityKey
        self.contentFingerprint = contentFingerprint
        self.timestampSec = max(0, timestampSec.isFinite ? timestampSec : 0)
        self.fileName = fileName
        self.byteSize = max(0, byteSize)
        self.width = max(0, width)
        self.height = max(0, height)
        self.createdAt = createdAt
        self.lastAccessedAt = lastAccessedAt
    }
}

public struct ThumbnailCacheStats: Sendable, Equatable {
    public var entryCount: Int
    public var totalBytes: Int64

    public static let empty = ThumbnailCacheStats(entryCount: 0, totalBytes: 0)

    public init(entryCount: Int, totalBytes: Int64) {
        self.entryCount = max(0, entryCount)
        self.totalBytes = max(0, totalBytes)
    }

    public var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
    }
}

public enum TimelineThumbnailResult: Sendable, Equatable {
    case image(Data, timestampSec: TimeInterval, width: Int, height: Int)
    case unsupportedFormat(String)
    case unavailable(String)
}
