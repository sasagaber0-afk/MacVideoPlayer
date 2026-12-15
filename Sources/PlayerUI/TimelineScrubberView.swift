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
    public let onScrubbingChanged: (Bool) -> Void
    public let onSeek: (TimeInterval) -> Void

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
        onScrubbingChanged: @escaping (Bool) -> Void,
        onSeek: @escaping (TimeInterval) -> Void
    ) {
        self.currentTime = currentTime
        self.duration = duration
        self.bufferedTime = bufferedTime
        self.abLoopA = abLoopA
        self.abLoopB = abLoopB
        self.onScrubbingChanged = onScrubbingChanged
        self.onSeek = onSeek
    }

    private var safeDuration: TimeInterval { max(0.1, duration) }
    private var displayedTime: TimeInterval { dragTargetTime ?? currentTime }
    private var progressRatio: Double { max(0, min(1, displayedTime / safeDuration)) }
    private var bufferedRatio: Double { max(progressRatio, min(1, bufferedTime / safeDuration)) }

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
                    let startRatio = max(0, min(1, a / safeDuration))
                    let endRatio = abLoopB.map { max(startRatio, min(1, $0 / safeDuration)) } ?? startRatio
                    let segX = width * startRatio
                    let segW = max(3, width * (endRatio - startRatio))

                    RoundedRectangle(cornerRadius: MVPDesignTokens.Radius.xs)
                        .fill(Color.orange.opacity(0.45))
                        .frame(width: segW, height: trackHeight + 2)
                        .offset(x: segX)

                    Circle()
                        .fill(Color.orange)
                        .frame(width: 8, height: 8)
                        .offset(x: max(0, min(width - 8, segX - 4)))

                    if abLoopB != nil {
                        Circle()
                            .fill(Color.orange)
                            .frame(width: 8, height: 8)
                            .offset(x: max(0, min(width - 8, width * endRatio - 4)))
                    }
                }

                // Elapsed fill
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: max(0, width * progressRatio), height: trackHeight)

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
                    let previewSec = safeDuration * ratio
                    let pillX = max(28, min(width - 28, width * ratio))
                    Text(TimecodeFormatter.format(previewSec))
                        .font(.caption2.monospacedDigit().weight(.medium))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .mvpGlassSurface(in: Capsule(), interactive: false)
                        .fixedSize()
                        .position(x: pillX, y: -14)
                        .allowsHitTesting(false)
                }
            }
            .onContinuousHover { phase in
                switch phase {
                case let .active(loc):
                    isHovering = true
                    hoverRatio = max(0, min(1, loc.x / width))
                case .ended:
                    isHovering = false
                    hoverRatio = nil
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
                            // Fine scrub at 25% sensitivity while Shift is held
                            let deltaRatio = (value.translation.width * 0.25) / width
                            dragTargetTime = max(0, min(safeDuration, dragStartTime + deltaRatio * safeDuration))
                        } else {
                            let ratio = max(0, min(1, value.location.x / width))
                            dragTargetTime = ratio * safeDuration
                        }
                        hoverRatio = max(0, min(1, (dragTargetTime ?? 0) / safeDuration))
                    }
                    .onEnded { value in
                        guard duration > 0 else {
                            isDragging = false
                            dragTargetTime = nil
                            onScrubbingChanged(false)
                            return
                        }
                        let finalTime: TimeInterval
                        if let t = dragTargetTime {
                            finalTime = t
                        } else {
                            let ratio = max(0, min(1, value.location.x / width))
                            finalTime = ratio * safeDuration
                        }
                        isDragging = false
                        dragTargetTime = nil
                        onScrubbingChanged(false)
                        onSeek(finalTime)
                    }
            )
        }
        .frame(height: MVPDesignTokens.HitTarget.scrubberHitHeight)
        .accessibilityElement()
        .accessibilityIdentifier("player.timelineScrubber")
        .accessibilityLabel("Playback Timeline")
        .accessibilityValue("\(TimecodeFormatter.format(displayedTime)) of \(TimecodeFormatter.format(duration))")
        .accessibilityAdjustableAction { direction in
            let delta: TimeInterval = direction == .increment ? 5 : -5
            onSeek(max(0, min(safeDuration, currentTime + delta)))
        }
    }
}
