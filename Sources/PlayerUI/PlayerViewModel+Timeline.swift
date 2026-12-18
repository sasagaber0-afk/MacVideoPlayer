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
        thumbnailPrewarmTask?.cancel()
        thumbnailPrewarmTask = nil
        hoverImageCache.removeAll()
        prewarmedThumbnails.removeAll()
        prewarmedStepSec = 0
        prewarmedMediaGeneration = nil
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

    func startTimelineThumbnailPrewarmIfNeeded() {
        guard timelineFilter.showHoverThumbnails,
              !isShutDown,
              !isAudioOnlyMedia,
              let media = state.media,
              media.url.isFileURL,
              state.duration > 0 else {
            return
        }
        let loadGen = activeLoadGeneration
        guard prewarmedMediaGeneration != loadGen else { return }
        prewarmedMediaGeneration = loadGen
        thumbnailPrewarmTask?.cancel()
        thumbnailPrewarmTask = nil
        prewarmedThumbnails.removeAll()

        let duration = state.duration
        let targetFrames = 96
        let stepFromCount = duration / Double(max(1, targetFrames - 1))
        prewarmedStepSec = max(ThumbnailCachePolicy.bucketStep(forDuration: duration), stepFromCount)

        let mediaIDKey = activeMediaItem?.id.uuidString ?? media.url.absoluteString
        let fingerprint = activeMediaItem?.contentFingerprint ?? media.url.lastPathComponent
        let fileSize = activeMediaItem?.fileSizeBytes ?? 0
        let url = media.url
        let service = self.timelineThumbnailService

        thumbnailPrewarmTask = Task.detached(priority: .utility) { [weak vm = self] in
            await service.prewarmStoryboard(
                for: url,
                duration: duration,
                mediaIdentityKey: mediaIDKey,
                contentFingerprint: fingerprint,
                fileSizeBytes: fileSize,
                frameCount: targetFrames
            ) { actualSec, jpegData in
                guard !Task.isCancelled else { return }
                let image = NSImage(data: jpegData)
                guard let image else { return }
                await MainActor.run {
                    guard let vm,
                          !vm.isShutDown,
                          vm.activeLoadGeneration == loadGen else { return }
                    let quantized = ThumbnailCachePolicy.quantize(timestamp: actualSec, duration: duration)
                    let bucketKey = "\(mediaIDKey)|\(String(format: "%.3f", quantized))"
                    vm.storeHoverImageCache(bucketKey: bucketKey, image: image, timestampSec: actualSec)
                    vm.insertPrewarmedThumbnail(timestampSec: actualSec, image: image)
                }
            }
        }
    }

    private func storeHoverImageCache(bucketKey: String, image: NSImage, timestampSec: TimeInterval) {
        hoverImageCache[bucketKey] = (image: image, timestampSec: timestampSec)
        if hoverImageCache.count > 160 {
            let overflow = hoverImageCache.count - 160
            for key in hoverImageCache.keys.prefix(overflow) {
                hoverImageCache.removeValue(forKey: key)
            }
        }
    }

    private func insertPrewarmedThumbnail(timestampSec: TimeInterval, image: NSImage) {
        if prewarmedThumbnails.isEmpty {
            prewarmedThumbnails.append((timestampSec: timestampSec, image: image))
            return
        }
        var low = 0
        var high = prewarmedThumbnails.count
        while low < high {
            let mid = (low + high) / 2
            if prewarmedThumbnails[mid].timestampSec < timestampSec {
                low = mid + 1
            } else {
                high = mid
            }
        }
        if low < prewarmedThumbnails.count && abs(prewarmedThumbnails[low].timestampSec - timestampSec) < 0.05 {
            prewarmedThumbnails[low] = (timestampSec: timestampSec, image: image)
        } else {
            prewarmedThumbnails.insert((timestampSec: timestampSec, image: image), at: low)
        }
    }

    private func nearestPrewarmedThumbnail(to timestampSec: TimeInterval) -> (timestampSec: TimeInterval, image: NSImage)? {
        guard !prewarmedThumbnails.isEmpty else { return nil }
        var low = 0
        var high = prewarmedThumbnails.count
        while low < high {
            let mid = (low + high) / 2
            if prewarmedThumbnails[mid].timestampSec < timestampSec {
                low = mid + 1
            } else {
                high = mid
            }
        }
        if low == 0 { return prewarmedThumbnails[0] }
        if low >= prewarmedThumbnails.count { return prewarmedThumbnails[prewarmedThumbnails.count - 1] }
        let before = prewarmedThumbnails[low - 1]
        let after = prewarmedThumbnails[low]
        return abs(before.timestampSec - timestampSec) <= abs(after.timestampSec - timestampSec) ? before : after
    }

    func requestHoverThumbnail(at timestampSec: TimeInterval?) {
        guard let timestampSec else {
            cancelHoverThumbnail()
            return
        }
        hoverPreviewTime = timestampSec
        guard timelineFilter.showHoverThumbnails,
              !isAudioOnlyMedia,
              hoverPreviewUnsupportedReason == nil,
              let media = state.media,
              state.duration > 0 else {
            hoverPreviewThumbnail = nil
            hoverPreviewThumbnailTime = nil
            isHoverThumbnailLoading = false
            lastHoverThumbnailBucketKey = nil
            return
        }

        let duration = state.duration
        let quantized = ThumbnailCachePolicy.quantize(timestamp: timestampSec, duration: duration)
        let maxDrift = ThumbnailCachePolicy.maxAcceptableDrift(forDuration: duration)
        let mediaIDKey = activeMediaItem?.id.uuidString ?? media.url.absoluteString
        let bucketKey = "\(mediaIDKey)|\(String(format: "%.3f", quantized))"

        // Fast Path 1: Instant synchronous hit from in-memory NSImage cache.
        if let cached = hoverImageCache[bucketKey] {
            lastHoverThumbnailBucketKey = bucketKey
            hoverPreviewThumbnail = cached.image
            hoverPreviewThumbnailTime = cached.timestampSec
            isHoverThumbnailLoading = false
            pendingHoverThumbnailRequest = nil
            return
        }

        // Fast Path 2: Instant synchronous hit from nearest pre-warmed storyboard frame.
        var hasInstantPreview = false
        let prewarmTolerance = max(maxDrift, prewarmedStepSec * 0.75)
        if let nearest = nearestPrewarmedThumbnail(to: timestampSec),
           abs(nearest.timestampSec - timestampSec) <= prewarmTolerance {
            lastHoverThumbnailBucketKey = bucketKey
            hoverPreviewThumbnail = nearest.image
            hoverPreviewThumbnailTime = nearest.timestampSec
            isHoverThumbnailLoading = false
            hasInstantPreview = true
            if abs(nearest.timestampSec - timestampSec) <= ThumbnailCachePolicy.bucketStep(forDuration: duration) {
                pendingHoverThumbnailRequest = nil
                return
            }
        }

        if !hasInstantPreview,
           let shownTime = hoverPreviewThumbnailTime,
           abs(shownTime - timestampSec) > maxDrift {
            // Never display an obsolete slide/frame from a different timestamp while loading the new one.
            hoverPreviewThumbnail = nil
            hoverPreviewThumbnailTime = nil
            lastHoverThumbnailBucketKey = nil
        }

        if bucketKey == lastHoverThumbnailBucketKey && hoverPreviewThumbnail != nil {
            isHoverThumbnailLoading = false
            return
        }

        hoverThumbnailGeneration &+= 1
        let gen = hoverThumbnailGeneration
        pendingHoverThumbnailRequest = (timestampSec, bucketKey, gen)
        if !hasInstantPreview {
            isHoverThumbnailLoading = true
        }

        if let inFlight = inFlightHoverTimestamp,
           abs(inFlight - timestampSec) > max(1.5, ThumbnailCachePolicy.bucketStep(forDuration: duration)) {
            timelineThumbnailService.cancelActiveGenerationNonisolated()
        }

        guard hoverThumbnailTask == nil else { return }

        let fingerprint = activeMediaItem?.contentFingerprint ?? media.url.lastPathComponent
        let fileSize = activeMediaItem?.fileSizeBytes ?? 0
        let url = media.url
        let db = self.database
        let service = self.timelineThumbnailService
        let loadGen = self.activeLoadGeneration

        hoverThumbnailTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.hoverThumbnailTask = nil
                self.inFlightHoverTimestamp = nil
                if self.pendingHoverThumbnailRequest == nil {
                    self.isHoverThumbnailLoading = false
                }
            }

            while let req = self.pendingHoverThumbnailRequest {
                self.pendingHoverThumbnailRequest = nil
                guard !Task.isCancelled,
                      !self.isShutDown,
                      self.activeLoadGeneration == loadGen else { return }

                self.inFlightHoverTimestamp = req.timestampSec
                let result = await service.thumbnail(
                    for: url,
                    at: req.timestampSec,
                    duration: duration,
                    mediaIdentityKey: mediaIDKey,
                    contentFingerprint: fingerprint,
                    fileSizeBytes: fileSize,
                    exact: false
                )

                guard !Task.isCancelled,
                      !self.isShutDown,
                      self.activeLoadGeneration == loadGen else { return }

                // If the pointer already moved much farther away, drop this stale frame instead of flashing it.
                if let latestTime = self.hoverPreviewTime,
                   abs(latestTime - req.timestampSec) > maxDrift {
                    continue
                }

                switch result {
                case let .image(data, actualSec, width, height):
                    let image = NSImage(data: data)
                    let reqQuantized = ThumbnailCachePolicy.quantize(timestamp: req.timestampSec, duration: duration)
                    let key = TimelineThumbnailService.makeCacheKey(
                        mediaIdentityKey: mediaIDKey,
                        contentFingerprint: fingerprint,
                        fileSizeBytes: fileSize,
                        quantizedSec: reqQuantized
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
                    if let image {
                        self.storeHoverImageCache(bucketKey: req.bucketKey, image: image, timestampSec: actualSec)
                    }
                    if self.hoverThumbnailGeneration == req.generation || self.pendingHoverThumbnailRequest == nil {
                        self.lastHoverThumbnailBucketKey = req.bucketKey
                        self.hoverPreviewThumbnail = image
                        self.hoverPreviewThumbnailTime = actualSec
                        self.hoverPreviewUnsupportedReason = nil
                        self.isHoverThumbnailLoading = false
                    }
                case let .unsupportedFormat(reason):
                    self.lastHoverThumbnailBucketKey = req.bucketKey
                    self.hoverPreviewThumbnail = nil
                    self.hoverPreviewThumbnailTime = nil
                    self.hoverPreviewUnsupportedReason = reason
                    self.isHoverThumbnailLoading = false
                case .unavailable:
                    if self.pendingHoverThumbnailRequest == nil {
                        self.hoverPreviewThumbnail = nil
                        self.hoverPreviewThumbnailTime = nil
                        self.isHoverThumbnailLoading = false
                    }
                }
            }
        }
    }

    func cancelHoverThumbnail() {
        hoverThumbnailTask?.cancel()
        hoverThumbnailTask = nil
        pendingHoverThumbnailRequest = nil
        inFlightHoverTimestamp = nil
        hoverThumbnailGeneration &+= 1
        lastHoverThumbnailBucketKey = nil
        hoverPreviewTime = nil
        hoverPreviewThumbnail = nil
        hoverPreviewThumbnailTime = nil
        isHoverThumbnailLoading = false
        timelineThumbnailService.cancelActiveGenerationNonisolated()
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
