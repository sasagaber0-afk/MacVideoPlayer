import AppKit
import DesignSystem
import Domain
import SwiftUI

public struct TimelineScrubberView: View {
    public let currentTime: TimeInterval
    public let duration: TimeInterval
    public let bufferedTime: TimeInterval
    public let abLoopA: TimeInterval?
    public let abLoopB: TimeInterval?
    public let markers: [StudyTimelineMarker]
    public let zoomWindow: TimelineZoomWindow?
    public let hoverPreview: HoverPreviewModel?
    public let hoverThumbnail: NSImage?
    public let isHoverThumbnailLoading: Bool
    public let showHoverThumbnails: Bool
    public let onScrubbingChanged: (Bool) -> Void
    public let onSeek: (TimeInterval) -> Void
    public let onPreviewSeek: ((TimeInterval) -> Void)?
    public let onHoverTimeChanged: ((TimeInterval?) -> Void)?
    public let onMarkerSelected: ((StudyTimelineMarker) -> Void)?

    @State private var isHovering = false
    @State private var hoverRatio: Double?
    @State private var isDragging = false
    @State private var dragStartTime: TimeInterval = 0
    @State private var dragTargetTime: TimeInterval?

    public init(
        currentTime: TimeInterval,
        duration: TimeInterval,
        bufferedTime: TimeInterval,
        abLoopA: TimeInterval?,
        abLoopB: TimeInterval?,
        markers: [StudyTimelineMarker] = [],
        zoomWindow: TimelineZoomWindow? = nil,
        hoverPreview: HoverPreviewModel? = nil,
        hoverThumbnail: NSImage? = nil,
        isHoverThumbnailLoading: Bool = false,
        showHoverThumbnails: Bool = true,
        onScrubbingChanged: @escaping (Bool) -> Void,
        onSeek: @escaping (TimeInterval) -> Void,
        onPreviewSeek: ((TimeInterval) -> Void)? = nil,
        onHoverTimeChanged: ((TimeInterval?) -> Void)? = nil,
        onMarkerSelected: ((StudyTimelineMarker) -> Void)? = nil
    ) {
        self.currentTime = currentTime
        self.duration = duration
        self.bufferedTime = bufferedTime
        self.abLoopA = abLoopA
        self.abLoopB = abLoopB
        self.markers = markers
        self.zoomWindow = zoomWindow
        self.hoverPreview = hoverPreview
        self.hoverThumbnail = hoverThumbnail
        self.isHoverThumbnailLoading = isHoverThumbnailLoading
        self.showHoverThumbnails = showHoverThumbnails
        self.onScrubbingChanged = onScrubbingChanged
        self.onSeek = onSeek
        self.onPreviewSeek = onPreviewSeek
        self.onHoverTimeChanged = onHoverTimeChanged
        self.onMarkerSelected = onMarkerSelected
    }

    private var safeDuration: TimeInterval { max(0.1, duration) }
    private var activeWindow: TimelineZoomWindow {
        if let zoomWindow, zoomWindow.duration > 0 {
            return zoomWindow
        }
        return TimelineZoomWindow(zoomLevel: 1.0, centerSec: currentTime, duration: safeDuration)
    }

    private var displayedTime: TimeInterval { dragTargetTime ?? currentTime }
    private var progressRatio: Double { activeWindow.normalizedX(forTime: displayedTime) }
    private var bufferedRatio: Double { max(progressRatio, activeWindow.normalizedX(forTime: bufferedTime)) }

    public var body: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width)
            let isActive = isHovering || isDragging
            let trackHeight = isActive
                ? MVPDesignTokens.HitTarget.scrubberTrackHeightActive
                : MVPDesignTokens.HitTarget.scrubberTrackHeightRest

            ZStack(alignment: .leading) {
                // Base track
                Capsule()
                    .fill(Color.primary.opacity(0.22))
                    .frame(height: trackHeight)

                // Buffered progress
                if bufferedRatio > 0.001 && duration > 0 {
                    Capsule()
                        .fill(Color.primary.opacity(0.32))
                        .frame(width: width * bufferedRatio, height: trackHeight)
                }

                // A-B loop range highlight
                if let a = abLoopA, duration > 0 {
                    let startRatio = activeWindow.normalizedX(forTime: a)
                    let endRatio = abLoopB.map { activeWindow.normalizedX(forTime: $0) } ?? startRatio
                    let segX = width * startRatio
                    let segW = max(3, width * max(0, endRatio - startRatio))

                    if activeWindow.contains(a) || (abLoopB.map { activeWindow.contains($0) } ?? false) || (a <= activeWindow.visibleStartSec && (abLoopB ?? a) >= activeWindow.visibleEndSec) {
                        RoundedRectangle(cornerRadius: MVPDesignTokens.Radius.xs)
                            .fill(Color.orange.opacity(0.45))
                            .frame(width: segW, height: trackHeight + 2)
                            .offset(x: segX)

                        if activeWindow.contains(a) {
                            Circle()
                                .fill(Color.orange)
                                .frame(width: 8, height: 8)
                                .offset(x: max(0, min(width - 8, segX - 4)))
                        }

                        if let b = abLoopB, activeWindow.contains(b) {
                            Circle()
                                .fill(Color.orange)
                                .frame(width: 8, height: 8)
                                .offset(x: max(0, min(width - 8, width * endRatio - 4)))
                        }
                    }
                }

                // Elapsed fill
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: max(0, width * progressRatio), height: trackHeight)

                // Study & Chapter Markers (equatable layer avoids 15 Hz re-clustering on clock ticks)
                TimelineMarkersLayer(
                    markers: markers,
                    activeWindow: activeWindow,
                    width: width,
                    isActive: isActive,
                    onMarkerSelected: onMarkerSelected,
                    onSeek: onSeek
                )
                .equatable()

                // Scrubber thumb
                Circle()
                    .fill(Color.white)
                    .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                    .frame(width: isActive ? 14 : 11, height: isActive ? 14 : 11)
                    .offset(x: max(0, min(width - (isActive ? 14 : 11), width * progressRatio - (isActive ? 7 : 5.5))))
            }
            .frame(height: MVPDesignTokens.HitTarget.scrubberHitHeight)
            .contentShape(Rectangle())
            .overlay(alignment: .topLeading) {
                if let hoverRatio, isHovering || isDragging, duration > 0 {
                    let ratio = isDragging ? progressRatio : hoverRatio
                    let previewSec = activeWindow.time(forNormalizedX: ratio)
                    let nearestMarker = nearestMarker(to: previewSec, trackWidth: Double(width))
                    hoverPreviewOverlay(previewSec: previewSec, width: width, ratio: ratio, nearestMarker: nearestMarker)
                }
            }
            .onContinuousHover { phase in
                switch phase {
                case let .active(loc):
                    isHovering = true
                    let ratio = max(0, min(1, loc.x / width))
                    hoverRatio = ratio
                    let previewSec = activeWindow.time(forNormalizedX: ratio)
                    onHoverTimeChanged?(previewSec)
                case .ended:
                    isHovering = false
                    hoverRatio = nil
                    if !isDragging {
                        onHoverTimeChanged?(nil)
                    }
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard duration > 0 else { return }
                        if !isDragging {
                            isDragging = true
                            dragStartTime = currentTime
                            onScrubbingChanged(true)
                        }
                        let shiftHeld = NSEvent.modifierFlags.contains(.shift)
                        if shiftHeld && abs(value.translation.width) > 1 {
                            let deltaRatio = (value.translation.width * 0.25) / width
                            let span = max(0.1, activeWindow.visibleEndSec - activeWindow.visibleStartSec)
                            dragTargetTime = max(0, min(safeDuration, dragStartTime + deltaRatio * span))
                        } else {
                            let ratio = max(0, min(1, value.location.x / width))
                            dragTargetTime = activeWindow.time(forNormalizedX: ratio)
                        }
                        if let t = dragTargetTime {
                            hoverRatio = activeWindow.normalizedX(forTime: t)
                            onHoverTimeChanged?(t)
                            onPreviewSeek?(t)
                        }
                    }
                    .onEnded { value in
                        guard duration > 0 else {
                            isDragging = false
                            dragTargetTime = nil
                            onScrubbingChanged(false)
                            onHoverTimeChanged?(nil)
                            return
                        }
                        let finalTime: TimeInterval
                        if let t = dragTargetTime {
                            finalTime = t
                        } else {
                            let ratio = max(0, min(1, value.location.x / width))
                            finalTime = activeWindow.time(forNormalizedX: ratio)
                        }
                        isDragging = false
                        dragTargetTime = nil
                        onScrubbingChanged(false)
                        if !isHovering {
                            onHoverTimeChanged?(nil)
                        }
                        onSeek(finalTime)
                    }
            )
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Playback Timeline")
            .accessibilityValue("\(TimecodeFormatter.format(displayedTime)) of \(TimecodeFormatter.format(duration))")
        }
        .frame(height: MVPDesignTokens.HitTarget.scrubberHitHeight)
    }

    @ViewBuilder
    private func hoverPreviewOverlay(
        previewSec: TimeInterval,
        width: CGFloat,
        ratio: Double,
        nearestMarker: StudyTimelineMarker?
    ) -> some View {
        if let hoverPreview {
            ObservedHoverPreviewBubble(
                hoverPreview: hoverPreview,
                previewSec: previewSec,
                width: width,
                ratio: ratio,
                nearestMarker: nearestMarker,
                showHoverThumbnails: showHoverThumbnails,
                activeWindow: activeWindow,
                markerColor: markerColor(for:)
            )
        } else {
            StaticHoverPreviewBubble(
                hoverThumbnail: hoverThumbnail,
                isHoverThumbnailLoading: isHoverThumbnailLoading,
                previewSec: previewSec,
                width: width,
                ratio: ratio,
                nearestMarker: nearestMarker,
                showHoverThumbnails: showHoverThumbnails,
                activeWindow: activeWindow,
                markerColor: markerColor(for:)
            )
        }
    }

    private func nearestMarker(to timestamp: TimeInterval, trackWidth: Double) -> StudyTimelineMarker? {
        let span = max(0.1, activeWindow.visibleEndSec - activeWindow.visibleStartSec)
        let thresholdSec = span * (12.0 / max(1, trackWidth))
        return markers
            .filter { abs($0.timestampSec - timestamp) <= thresholdSec }
            .min { abs($0.timestampSec - timestamp) < abs($1.timestampSec - timestamp) }
    }

    private func markerColor(for kind: StudyMarkerKind) -> Color {
        Self.markerColor(for: kind)
    }

    static func markerColor(for kind: StudyMarkerKind) -> Color {
        switch kind {
        case .chapter: .cyan
        case .bookmark: .yellow
        case .note: .mint
        case .question: .purple
        case .review: .orange
        case .important: .red
        }
    }

    static func clusterHelpText(_ cluster: TimelineMarkerCluster) -> String {
        if cluster.isCluster {
            let names = cluster.markers.prefix(3).map { "\($0.kind.displayTitle): \($0.title)" }.joined(separator: " • ")
            return "\(cluster.count) markers near \(TimecodeFormatter.format(cluster.representativeTimestampSec)) — \(names)"
        }
        let m = cluster.markers[0]
        return "\(m.kind.displayTitle) at \(TimecodeFormatter.format(m.timestampSec)): \(m.title)"
    }

    static func clusterAccessibilityLabel(_ cluster: TimelineMarkerCluster) -> String {
        if cluster.isCluster {
            return "\(cluster.count) timeline markers at \(TimecodeFormatter.format(cluster.representativeTimestampSec))"
        }
        let m = cluster.markers[0]
        return "\(m.kind.displayTitle) marker: \(m.title) at \(TimecodeFormatter.format(m.timestampSec))"
    }
}

private struct TimelineMarkersLayer: View, Equatable {
    let markers: [StudyTimelineMarker]
    let activeWindow: TimelineZoomWindow
    let width: CGFloat
    let isActive: Bool
    let onMarkerSelected: ((StudyTimelineMarker) -> Void)?
    let onSeek: (TimeInterval) -> Void

    nonisolated static func == (lhs: TimelineMarkersLayer, rhs: TimelineMarkersLayer) -> Bool {
        lhs.isActive == rhs.isActive &&
        abs(lhs.width - rhs.width) < 0.5 &&
        abs(lhs.activeWindow.visibleStartSec - rhs.activeWindow.visibleStartSec) < 0.001 &&
        abs(lhs.activeWindow.visibleEndSec - rhs.activeWindow.visibleEndSec) < 0.001 &&
        lhs.markers == rhs.markers
    }

    var body: some View {
        let clusters = TimelineMarkerCluster.cluster(markers, in: activeWindow, trackWidth: Double(width), minSeparationPx: 12)
        ZStack(alignment: .leading) {
            ForEach(clusters) { cluster in
                let markerX = max(4, min(width - 4, width * cluster.normalizedX))
                markerTickView(cluster: cluster)
                    .position(x: markerX, y: MVPDesignTokens.HitTarget.scrubberHitHeight * 0.5 - (isActive ? 7 : 5))
            }
        }
    }

    private func markerTickView(cluster: TimelineMarkerCluster) -> some View {
        let color = TimelineScrubberView.markerColor(for: cluster.primaryKind)
        return Button {
            if let first = cluster.markers.first {
                if let onMarkerSelected {
                    onMarkerSelected(first)
                } else {
                    onSeek(first.timestampSec)
                }
            }
        } label: {
            HStack(spacing: 2) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(color)
                    .frame(width: cluster.isCluster ? 5 : 3, height: isActive ? 10 : 7)
                if cluster.isCluster {
                    Text("+\(cluster.count - 1)")
                        .font(.system(size: 8, weight: .bold).monospacedDigit())
                        .foregroundStyle(color)
                }
            }
            .padding(.horizontal, 2)
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(TimelineScrubberView.clusterHelpText(cluster))
        .accessibilityLabel(TimelineScrubberView.clusterAccessibilityLabel(cluster))
    }
}

private struct ObservedHoverPreviewBubble: View {
    @ObservedObject var hoverPreview: HoverPreviewModel
    let previewSec: TimeInterval
    let width: CGFloat
    let ratio: Double
    let nearestMarker: StudyTimelineMarker?
    let showHoverThumbnails: Bool
    let activeWindow: TimelineZoomWindow
    let markerColor: (StudyMarkerKind) -> Color

    var body: some View {
        StaticHoverPreviewBubble(
            hoverThumbnail: hoverPreview.thumbnail,
            isHoverThumbnailLoading: hoverPreview.isLoading,
            previewSec: previewSec,
            width: width,
            ratio: ratio,
            nearestMarker: nearestMarker,
            showHoverThumbnails: showHoverThumbnails,
            activeWindow: activeWindow,
            markerColor: markerColor
        )
    }
}

private struct StaticHoverPreviewBubble: View {
    let hoverThumbnail: NSImage?
    let isHoverThumbnailLoading: Bool
    let previewSec: TimeInterval
    let width: CGFloat
    let ratio: Double
    let nearestMarker: StudyTimelineMarker?
    let showHoverThumbnails: Bool
    let activeWindow: TimelineZoomWindow
    let markerColor: (StudyMarkerKind) -> Color

    var body: some View {
        let hasThumb = showHoverThumbnails && hoverThumbnail != nil
        let showLoadingThumb = showHoverThumbnails && !hasThumb && isHoverThumbnailLoading
        let hasVisualCard = hasThumb || showLoadingThumb
        let cardWidth: CGFloat = hasVisualCard ? 164 : 80
        let halfCard = cardWidth * 0.5
        let pillX = max(halfCard, min(width - halfCard, width * ratio))
        let yOffset: CGFloat = hasVisualCard ? -68 : (nearestMarker != nil ? -22 : -14)

        VStack(spacing: 4) {
            if hasThumb, let nsImage = hoverThumbnail {
                Image(nsImage: nsImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 156, height: 88)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            } else if showLoadingThumb {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.black.opacity(0.45))
                    ProgressView()
                        .controlSize(.small)
                }
                .frame(width: 156, height: 88)
            }

            HStack(spacing: 4) {
                Text(TimecodeFormatter.format(previewSec))
                    .font(.caption2.monospacedDigit().weight(.semibold))
                if activeWindow.isZoomed {
                    Text("\(String(format: "%.0fx", activeWindow.zoomLevel))")
                        .font(.system(size: 9, weight: .bold).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            if let nearestMarker {
                HStack(spacing: 3) {
                    Image(systemName: nearestMarker.kind.systemImage)
                        .font(.system(size: 9))
                        .foregroundStyle(markerColor(nearestMarker.kind))
                    Text(nearestMarker.title)
                        .font(.caption2)
                        .lineLimit(1)
                }
                .frame(maxWidth: 148)
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, hasVisualCard ? 6 : 3)
        .mvpGlassSurface(in: RoundedRectangle(cornerRadius: hasVisualCard ? 10 : 12, style: .continuous), interactive: false)
        .fixedSize()
        .position(x: pillX, y: yOffset)
        .allowsHitTesting(false)
    }
}
