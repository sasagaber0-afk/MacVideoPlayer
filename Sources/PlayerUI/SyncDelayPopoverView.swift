import DesignSystem
import Domain
import SwiftUI

/// Stable, anchored popover for adjusting Audio and Subtitle sync delays independently
/// without closing on repeated button presses or playback state updates.
public struct SyncDelayPopoverView: View {
    @ObservedObject var viewModel: PlayerViewModel

    public init(viewModel: PlayerViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: MVPDesignTokens.Spacing.md) {
            HStack {
                Text("Audio & Subtitle Sync")
                    .font(MVPDesignTokens.Typography.section)
                Spacer()
                Button("Done") {
                    viewModel.isDelayPopoverPresented = false
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .accessibilityIdentifier("delayPopover.doneButton")
            }

            Divider()

            delayRow(
                title: "Audio Delay",
                subtitle: "Negative = earlier · Positive = later",
                value: viewModel.state.audioDelay,
                prefix: "delayPopover.audio",
                adjust: { delta in Task { await viewModel.adjustAudioDelay(by: delta) } },
                reset: { Task { await viewModel.resetAudioDelay() } }
            )
            .disabled(viewModel.state.audioTracks.isEmpty)

            Divider()

            delayRow(
                title: "Subtitle Delay",
                subtitle: "Negative = earlier · Positive = later",
                value: viewModel.state.subtitleDelay,
                prefix: "delayPopover.subtitle",
                adjust: { delta in Task { await viewModel.adjustSubtitleDelay(by: delta) } },
                reset: { Task { await viewModel.resetSubtitleDelay() } }
            )
        }
        .padding(MVPDesignTokens.Spacing.md + 2)
        .frame(width: 316)
        .accessibilityIdentifier("player.syncDelayPopover")
    }

    @ViewBuilder
    private func delayRow(
        title: String,
        subtitle: String,
        value: TimeInterval,
        prefix: String,
        adjust: @escaping (TimeInterval) -> Void,
        reset: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: MVPDesignTokens.Spacing.xs + 2) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.callout.weight(.semibold))
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(SyncDelay.format(value))
                    .font(.callout.monospacedDigit().weight(.semibold))
                    .foregroundStyle(value == 0 ? .secondary : .primary)
                    .accessibilityIdentifier("\(prefix).value")
            }

            HStack(spacing: 6) {
                Button("−100 ms") { adjust(-SyncDelay.coarseStep) }
                    .accessibilityIdentifier("\(prefix).minus100")
                Button("−10 ms") { adjust(-SyncDelay.fineStep) }
                    .accessibilityIdentifier("\(prefix).minus10")
                Button("+10 ms") { adjust(SyncDelay.fineStep) }
                    .accessibilityIdentifier("\(prefix).plus10")
                Button("+100 ms") { adjust(SyncDelay.coarseStep) }
                    .accessibilityIdentifier("\(prefix).plus100")
                Spacer()
                Button("Reset", action: reset)
                    .disabled(value == 0)
                    .accessibilityIdentifier("\(prefix).reset")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }
}
