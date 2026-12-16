import DesignSystem
import Domain
import SwiftUI

public struct ShortcutItem: Identifiable, Sendable {
    public let id = UUID()
    public let key: String
    public let description: String
}

public struct ShortcutGroup: Identifiable, Sendable {
    public let id = UUID()
    public let title: String
    public let items: [ShortcutItem]
}

public enum Phase2ShortcutCatalog {
    public static let groups: [ShortcutGroup] = [
        ShortcutGroup(
            title: "Transport & Navigation",
            items: [
                ShortcutItem(key: "Space", description: "Play / Pause"),
                ShortcutItem(key: "⌘ .", description: "Stop Playback"),
                ShortcutItem(key: "← / →", description: "Seek Backward / Forward (Short Interval)"),
                ShortcutItem(key: "⇧ ← / ⇧ →", description: "Seek Backward / Forward (Long Interval)"),
                ShortcutItem(key: ", / .", description: "Step Backward / Forward One Frame"),
                ShortcutItem(key: "⌥⌘ ← / ⌥⌘ →", description: "Previous / Next Queue Item")
            ]
        ),
        ShortcutGroup(
            title: "Speed, Audio & Subtitles",
            items: [
                ShortcutItem(key: "[ / ]", description: "Decrease / Increase Speed (±0.05×)"),
                ShortcutItem(key: "\\", description: "Reset Speed to 1.0×"),
                ShortcutItem(key: "↑ / ↓", description: "Volume Up / Down"),
                ShortcutItem(key: "M", description: "Mute / Unmute"),
                ShortcutItem(key: "S", description: "Toggle Subtitles Visibility"),
                ShortcutItem(key: "⌥⌘ O", description: "Load External Subtitle…")
            ]
        ),
        ShortcutGroup(
            title: "A–B Loop, Window & Tools",
            items: [
                ShortcutItem(key: "L", description: "Cycle A–B Loop (Set A → Set B → Clear)"),
                ShortcutItem(key: "F  or  ⌃⌘ F", description: "Toggle Fullscreen"),
                ShortcutItem(key: "⌥⌘ T", description: "Toggle Theater Mode"),
                ShortcutItem(key: "⌥⌘ M", description: "Toggle Minimal Mode"),
                ShortcutItem(key: "H", description: "Show / Hide Playback Controls"),
                ShortcutItem(key: "⌥⌘ Q", description: "Toggle Up Next Queue"),
                ShortcutItem(key: "⌥⌘ S", description: "Toggle Subtitle Studio"),
                ShortcutItem(key: "⌥⌘ V", description: "Toggle Video Studio"),
                ShortcutItem(key: "⌥⌘ A", description: "Toggle Audio Studio"),
                ShortcutItem(key: "⌥⌘ K", description: "Toggle Study Mode"),
                ShortcutItem(key: "⌘ = / ⌘ −", description: "Zoom In / Zoom Out"),
                ShortcutItem(key: "⌘ 0", description: "Reset Zoom & Pan"),
                ShortcutItem(key: "⌥⌘ 1 / ⌥⌘ 2", description: "Fit to Window / Fill Window"),
                ShortcutItem(key: "⌥⌘ R", description: "Rotate Video 90° Clockwise"),
                ShortcutItem(key: "⇧⌘ S", description: "Capture Video Screenshot"),
                ShortcutItem(key: "Esc", description: "Exit Fullscreen / Overlay Mode")
            ]
        ),
        ShortcutGroup(
            title: "Study Mode & Active Recall",
            items: [
                ShortcutItem(key: "⌘ B", description: "Quick Bookmark at Current Time"),
                ShortcutItem(key: "⌥⌘ N", description: "New Timestamped Note"),
                ShortcutItem(key: "⌥⌘ C", description: "Add User Chapter"),
                ShortcutItem(key: "⌥⌘ B", description: "Open Blind Review"),
                ShortcutItem(key: "⌥⌘ P", description: "Start / Pause Study Timer")
            ]
        )
    ]
}

public struct ShortcutsReferenceListView: View {
    public let customShortcuts: [ShortcutAction: CustomShortcutBinding]

    public init(customShortcuts: [ShortcutAction: CustomShortcutBinding] = [:]) {
        self.customShortcuts = customShortcuts
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MVPDesignTokens.Spacing.lg) {
                if !customShortcuts.isEmpty {
                    VStack(alignment: .leading, spacing: MVPDesignTokens.Spacing.sm) {
                        Text("Custom Shortcuts")
                            .font(MVPDesignTokens.Typography.section)

                        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                            ForEach(ShortcutAction.allCases) { action in
                                if let binding = customShortcuts[action] {
                                    GridRow {
                                        Text(binding.displayLabel)
                                            .font(.caption.monospaced().weight(.semibold))
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3)
                                            .background(Color.accentColor.opacity(0.18), in: RoundedRectangle(cornerRadius: 6))
                                            .gridColumnAlignment(.leading)

                                        Text(action.displayTitle)
                                            .font(.callout)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }

                ForEach(Phase2ShortcutCatalog.groups) { group in
                    VStack(alignment: .leading, spacing: MVPDesignTokens.Spacing.sm) {
                        Text(group.title)
                            .font(MVPDesignTokens.Typography.section)

                        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                            ForEach(group.items) { item in
                                GridRow {
                                    Text(item.key)
                                        .font(.caption.monospaced().weight(.semibold))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                                        .gridColumnAlignment(.leading)

                                    Text(item.description)
                                        .font(.callout)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

public struct ShortcutsReferenceSheet: View {
    @Environment(\.dismiss) private var dismiss
    public let customShortcuts: [ShortcutAction: CustomShortcutBinding]

    public init(customShortcuts: [ShortcutAction: CustomShortcutBinding] = [:]) {
        self.customShortcuts = customShortcuts
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: MVPDesignTokens.Spacing.md) {
            HStack {
                Text("Keyboard Shortcuts")
                    .font(MVPDesignTokens.Typography.title)
                Spacer()
                Button("Close") { dismiss() }
            }
            Divider()
            ShortcutsReferenceListView(customShortcuts: customShortcuts)
        }
        .padding(MVPDesignTokens.Spacing.xl)
        .frame(width: 500, height: 480)
    }
}
