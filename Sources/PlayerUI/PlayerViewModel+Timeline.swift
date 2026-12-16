import AppKit
import Domain
import Foundation
import MediaServices
import Persistence

@MainActor
public extension PlayerViewModel {
    var timelineMarkers: [StudyTimelineMarker] {
        if let cached = cachedTimelineMarkers {
            return cached
        }
        let built = unifiedStudyMarkers.filter { timelineFilter.isVisible($0) }
        cachedTimelineMarkers = built
        return built
    }

    func invalidateTimelineMarkersCache() {
        cachedTimelineMarkers = nil
    }

    var timelineZoomWindow: TimelineZoomWindow {
        TimelineZoomWindow(
            zoomLevel: timelineZoomLevel,
            centerSec: timelineZoomCenterSec,
            duration: state.duration
        )
    }

    func resetTimelineForMediaSwitch() {
        cancelHoverThumbnail()
        timelineZoomLevel = 1.0
        timelineZoomCenterSec = 0
        hoverPreviewUnsupportedReason = nil
        Task { [weak self] in
            guard let self else { return }
            await self.timelineThumbnailService.cancelPendingExtractions()
            await self.refreshThumbnailCacheStats()
        }
    }

    func toggleTimelineMarkerKind(_ kind: StudyMarkerKind) {
        timelineFilter.toggleKind(kind)
    }

    func setTimelineShowMarkers(_ show: Bool) {
        timelineFilter.showMarkers = show
    }

    func setShowHoverThumbnails(_ show: Bool) {
        timelineFilter.showHoverThumbnails = show
        updatePreferences { $0.showHoverThumbnails = show }
        if !show {
            cancelHoverThumbnail()
        }
    }

    func setTimelineZoom(_ zoom: Double, centerSec: TimeInterval? = nil) {
        let clamped = max(TimelineZoomWindow.minZoom, min(TimelineZoomWindow.maxZoom, zoom.isFinite ? zoom : 1.0))
        timelineZoomLevel = clamped
        if let centerSec {
            timelineZoomCenterSec = max(0, min(max(0, state.duration), centerSec))
        } else {
            timelineZoomCenterSec = state.currentTime
        }
    }

    func zoomTimelineIn() {
        let presets = TimelineZoomWindow.zoomPresets
        if let next = presets.first(where: { $0 > timelineZoomLevel + 0.05 }) {
            setTimelineZoom(next)
        } else {
            setTimelineZoom(TimelineZoomWindow.maxZoom)
        }
    }

    func zoomTimelineOut() {
        let presets = TimelineZoomWindow.zoomPresets.reversed()
        if let prev = presets.first(where: { $0 < timelineZoomLevel - 0.05 }) {
            setTimelineZoom(prev)
        } else {
            resetTimelineZoom()
        }
    }

    func resetTimelineZoom() {
        timelineZoomLevel = 1.0
        timelineZoomCenterSec = state.currentTime
    }

    func seekToTimelineMarker(_ marker: StudyTimelineMarker) async {
        await seek(to: marker.timestampSec, mode: .exact)
        showHUD(symbol: marker.kind.systemImage, text: marker.title)
    }

    func jumpToNextTimelineMarker() async {
        let markers = timelineMarkers.sorted { $0.timestampSec < $1.timestampSec }
        guard !markers.isEmpty else { return }
        let now = state.currentTime
        if let next = markers.first(where: { $0.timestampSec > now + 0.35 }) {
            await seekToTimelineMarker(next)
        } else if let first = markers.first {
            await seekToTimelineMarker(first)
        }
    }

    func jumpToPreviousTimelineMarker() async {
        let markers = timelineMarkers.sorted { $0.timestampSec < $1.timestampSec }
        guard !markers.isEmpty else { return }
        let now = state.currentTime
        if let prev = markers.last(where: { $0.timestampSec < now - 0.75 }) {
            await seekToTimelineMarker(prev)
        } else if let last = markers.last {
            await seekToTimelineMarker(last)
        }
    }

    func requestHoverThumbnail(at timestampSec: TimeInterval?) {
        guard let timestampSec else {
            cancelHoverThumbnail()
            return
        }
        hoverPreviewTime = timestampSec
        guard timelineFilter.showHoverThumbnails,
              let media = state.media,
              state.duration > 0 else {
            hoverPreviewThumbnail = nil
            lastHoverThumbnailBucketKey = nil
            return
        }

        let duration = state.duration
        let quantized = ThumbnailCachePolicy.quantize(timestamp: timestampSec, duration: duration)
        let mediaIDKey = activeMediaItem?.id.uuidString ?? media.url.absoluteString
        let bucketKey = "\(mediaIDKey)|\(String(format: "%.3f", quantized))"
        if bucketKey == lastHoverThumbnailBucketKey && hoverPreviewThumbnail != nil {
            return
        }

        hoverThumbnailTask?.cancel()
        hoverThumbnailGeneration &+= 1
        let gen = hoverThumbnailGeneration
        let fingerprint = activeMediaItem?.contentFingerprint ?? media.url.lastPathComponent
        let fileSize = activeMediaItem?.fileSizeBytes ?? 0
        let url = media.url
        let db = self.database
        let service = self.timelineThumbnailService

        hoverThumbnailTask = Task { [weak self] in
            // Light debounce prevents thrashing AVAssetImageGenerator on rapid pointer sweeps.
            try? await Task.sleep(for: .milliseconds(55))
            guard !Task.isCancelled else { return }

            let result = await service.thumbnail(
                for: url,
                at: timestampSec,
                duration: duration,
                mediaIdentityKey: mediaIDKey,
                contentFingerprint: fingerprint,
                fileSizeBytes: fileSize,
                exact: false
            )
            guard !Task.isCancelled else { return }

            switch result {
            case let .image(data, actualSec, width, height):
                let image = NSImage(data: data)
                let key = TimelineThumbnailService.makeCacheKey(
                    mediaIdentityKey: mediaIDKey,
                    contentFingerprint: fingerprint,
                    fileSizeBytes: fileSize,
                    quantizedSec: quantized
                )
                let entry = ThumbnailCacheEntryRecord(
                    cacheKey: key,
                    mediaIdentityKey: mediaIDKey,
                    contentFingerprint: fingerprint,
                    timestampSec: actualSec,
                    fileName: "\(key).jpg",
                    byteSize: Int64(data.count),
                    width: width,
                    height: height
                )
                Task.detached(priority: .utility) {
                    try? db?.upsertThumbnailCacheEntry(entry)
                }
                await MainActor.run { [weak self] in
                    guard let self, self.hoverThumbnailGeneration == gen else { return }
                    self.lastHoverThumbnailBucketKey = bucketKey
                    self.hoverPreviewThumbnail = image
                    self.hoverPreviewUnsupportedReason = nil
                }
            case let .unsupportedFormat(reason):
                await MainActor.run { [weak self] in
                    guard let self, self.hoverThumbnailGeneration == gen else { return }
                    self.lastHoverThumbnailBucketKey = bucketKey
                    self.hoverPreviewThumbnail = nil
                    self.hoverPreviewUnsupportedReason = reason
                }
            case .unavailable:
                await MainActor.run { [weak self] in
                    guard let self, self.hoverThumbnailGeneration == gen else { return }
                    self.hoverPreviewThumbnail = nil
                }
            }
        }
    }

    func cancelHoverThumbnail() {
        hoverThumbnailTask?.cancel()
        hoverThumbnailTask = nil
        hoverThumbnailGeneration &+= 1
        lastHoverThumbnailBucketKey = nil
        hoverPreviewTime = nil
        hoverPreviewThumbnail = nil
    }

    func refreshThumbnailCacheStats() async {
        let stats = await timelineThumbnailService.cacheStats()
        thumbnailCacheStats = stats
    }

    func clearThumbnailCache() async {
        let stats = await timelineThumbnailService.clearAllCache()
        try? database?.clearThumbnailCacheEntries()
        hoverPreviewThumbnail = nil
        thumbnailCacheStats = stats
        showHUD(symbol: "trash", text: "Thumbnail cache cleared")
    }
}
