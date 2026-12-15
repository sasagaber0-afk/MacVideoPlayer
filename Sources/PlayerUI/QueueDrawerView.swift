import AppKit
import DesignSystem
import Domain
import SwiftUI

public struct QueueDrawerView: View {
    @ObservedObject public var viewModel: PlayerViewModel
    public let onAddMediaPanel: () -> Void

    public init(viewModel: PlayerViewModel, onAddMediaPanel: @escaping () -> Void) {
        self.viewModel = viewModel
        self.onAddMediaPanel = onAddMediaPanel
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: MVPDesignTokens.Spacing.sm) {
                Text("Up Next")
                    .font(MVPDesignTokens.Typography.section)
                Spacer()

                Button {
                    viewModel.cycleRepeatMode()
                } label: {
                    Image(systemName: viewModel.queue.repeatMode.systemImage)
                        .foregroundStyle(viewModel.queue.repeatMode == .off ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.accentColor))
                }
                .buttonStyle(.plain)
                .help(viewModel.queue.repeatMode.displayTitle)
                .accessibilityIdentifier("queue.repeatButton")

                Button {
                    viewModel.toggleShuffle()
                } label: {
                    Image(systemName: "shuffle")
                        .foregroundStyle(viewModel.queue.isShuffleEnabled ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
                }
                .buttonStyle(.plain)
                .help("Toggle Shuffle")
                .accessibilityIdentifier("queue.shuffleButton")

                Button(action: onAddMediaPanel) {
                    Image(systemName: "plus")
                }
                .buttonStyle(.plain)
                .help("Add Media or M3U Playlist to Queue")
                .accessibilityIdentifier("queue.addButton")

                Button {
                    viewModel.isQueuePresented = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Close Queue Drawer")
                .accessibilityIdentifier("queue.closeButton")
            }
            .padding(.horizontal, MVPDesignTokens.Spacing.md)
            .padding(.vertical, MVPDesignTokens.Spacing.md)

            Divider()

            if viewModel.queue.items.isEmpty {
                VStack(spacing: MVPDesignTokens.Spacing.sm) {
                    Image(systemName: "list.and.film")
                        .font(.system(size: 28, weight: .light))
                        .foregroundStyle(.secondary)
                    Text("Queue is Empty")
                        .font(MVPDesignTokens.Typography.control)
                    Text("Add videos or .m3u/.m3u8 playlists to play continuously.")
                        .font(MVPDesignTokens.Typography.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("Add Media…", action: onAddMediaPanel)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                }
                .padding(MVPDesignTokens.Spacing.xl)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(Array(viewModel.queue.items.enumerated()), id: \.element.id) { index, item in
                        let isCurrent = viewModel.queue.currentIndex == index
                        Button {
                            Task { await viewModel.playQueueItem(at: index) }
                        } label: {
                            HStack(spacing: MVPDesignTokens.Spacing.sm) {
                                Image(systemName: isCurrent ? "play.fill" : "film")
                                    .font(.caption)
                                    .foregroundStyle(isCurrent ? Color.accentColor : .secondary)
                                    .frame(width: 14)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title)
                                        .font(MVPDesignTokens.Typography.calloutWeight(isCurrent: isCurrent))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    if item.duration > 0 {
                                        Text(TimecodeFormatter.format(item.duration))
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                            }
                            .padding(.vertical, 3)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("Play Now") {
                                Task { await viewModel.playQueueItem(at: index) }
                            }
                            Button("Remove from Queue", role: .destructive) {
                                Task { await viewModel.removeQueueItem(at: index) }
                            }
                        }
                    }
                    .onMove { source, dest in
                        viewModel.moveQueueItems(fromOffsets: source, toOffset: dest)
                    }
                }
                .listStyle(.inset)

                Divider()

                HStack {
                    Text("\(viewModel.queue.items.count) items")
                        .font(MVPDesignTokens.Typography.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Clear") {
                        viewModel.clearQueue()
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .accessibilityIdentifier("queue.clearButton")
                }
                .padding(.horizontal, MVPDesignTokens.Spacing.md)
                .padding(.vertical, MVPDesignTokens.Spacing.sm)
            }
        }
        .frame(width: 280)
        // Content surface rule: solid adaptive window background, no stacked glass card
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(Color.primary.opacity(0.12))
                .frame(width: 1)
        }
        .accessibilityIdentifier("player.queueDrawer")
    }
}

private extension MVPDesignTokens.Typography {
    static func calloutWeight(isCurrent: Bool) -> Font {
        isCurrent ? .callout.weight(.semibold) : .callout
    }
}
