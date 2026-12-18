import AppKit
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
    public static var groups: [ShortcutGroup] {
        let result = ShortcutCategory.allCases.compactMap { category -> ShortcutGroup? in
            let actions = ShortcutAction.allCases.filter { $0.category == category }
            guard !actions.isEmpty else { return nil }
            var items = actions.map {
                ShortcutItem(key: $0.defaultBinding.displayLabel, description: $0.displayTitle)
            }
            if category == .window {
                items.append(ShortcutItem(key: "Esc", description: "Exit Fullscreen / Overlay Mode"))
            }
            return ShortcutGroup(title: category.displayTitle, items: items)
        }
        return result
    }
}

public struct ShortcutsReferenceListView: View {
    public let customShortcuts: [ShortcutAction: CustomShortcutBinding]
    @State private var searchQuery: String = ""
    @State private var selectedCategory: ShortcutCategory?

    public init(customShortcuts: [ShortcutAction: CustomShortcutBinding] = [:]) {
        self.customShortcuts = customShortcuts
    }

    private var filteredActions: [ShortcutAction] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return ShortcutAction.allCases.filter { action in
            if let selectedCategory, action.category != selectedCategory {
                return false
            }
            guard !q.isEmpty else { return true }
            let binding = (customShortcuts[action] ?? action.defaultBinding).displayLabel.lowercased()
            return action.displayTitle.lowercased().contains(q)
                || action.category.displayTitle.lowercased().contains(q)
                || binding.contains(q)
        }
    }

    private var groupedActions: [(category: ShortcutCategory, actions: [ShortcutAction])] {
        let list = filteredActions
        return ShortcutCategory.allCases.compactMap { cat in
            let matches = list.filter { $0.category == cat }
            return matches.isEmpty ? nil : (cat, matches)
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: MVPDesignTokens.Spacing.sm) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search commands or keys…", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .accessibilityIdentifier("shortcuts.searchField")
                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    categoryChip(title: "All", category: nil)
                    ForEach(ShortcutCategory.allCases) { cat in
                        categoryChip(title: cat.displayTitle, category: cat)
                    }
                }
                .padding(.vertical, 2)
            }

            if groupedActions.isEmpty {
                ContentUnavailableView {
                    Label("No Matching Commands", systemImage: "keyboard")
                } description: {
                    Text("Try another search term or category filter.")
                }
                .frame(maxWidth: .infinity, minHeight: 180)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: MVPDesignTokens.Spacing.md) {
                        ForEach(groupedActions, id: \.category.id) { group in
                            VStack(alignment: .leading, spacing: 6) {
                                Label(group.category.displayTitle, systemImage: group.category.systemImage)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)

                                VStack(spacing: 4) {
                                    ForEach(group.actions) { action in
                                        let binding = customShortcuts[action] ?? action.defaultBinding
                                        let isCustom = customShortcuts[action] != nil
                                        HStack(spacing: 10) {
                                            Text(action.displayTitle)
                                                .font(.callout)
                                                .lineLimit(1)
                                            Spacer(minLength: 8)
                                            Text(binding.displayLabel)
                                                .font(.caption.monospaced().weight(.semibold))
                                                .foregroundStyle(binding.isUnassigned ? .secondary : (isCustom ? Color.accentColor : .primary))
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 3)
                                                .background(
                                                    binding.isUnassigned
                                                        ? Color.primary.opacity(0.04)
                                                        : (isCustom ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.09)),
                                                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                )
                                        }
                                        .padding(.vertical, 2)
                                    }
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
                }
            }
        }
    }

    private func categoryChip(title: String, category: ShortcutCategory?) -> some View {
        let selected = selectedCategory == category
        return Button {
            selectedCategory = category
        } label: {
            Text(title)
                .font(.caption.weight(selected ? .semibold : .regular))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(selected ? Color.accentColor.opacity(0.20) : Color.primary.opacity(0.06), in: Capsule())
                .foregroundStyle(selected ? Color.accentColor : .primary)
        }
        .buttonStyle(.plain)
    }

    public static func formattedMarkdownTable(customShortcuts: [ShortcutAction: CustomShortcutBinding]) -> String {
        var lines = ["# MacVideoPlayer Keyboard Shortcuts", ""]
        for cat in ShortcutCategory.allCases {
            let items = ShortcutAction.allCases.filter { $0.category == cat }
            guard !items.isEmpty else { continue }
            lines.append("## \(cat.displayTitle)")
            for action in items {
                let binding = customShortcuts[action] ?? action.defaultBinding
                lines.append("- \(action.displayTitle): \(binding.displayLabel)")
            }
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }
}

/// Non-blocking floating Keyboard Shortcuts Guide overlay that stays accessible during study without interrupting playback.
public struct ShortcutsGuideOverlayView: View {
    @ObservedObject public var viewModel: PlayerViewModel
    public let canvasSize: CGSize

    public init(viewModel: PlayerViewModel, canvasSize: CGSize = CGSize(width: 1280, height: 720)) {
        self.viewModel = viewModel
        self.canvasSize = canvasSize
    }

    public static func resolvedOverlaySize(for canvasSize: CGSize) -> CGSize {
        let width = min(480, max(280, canvasSize.width - 32))
        let height = min(460, max(240, canvasSize.height - 32))
        return CGSize(width: width, height: height)
    }

    public var body: some View {
        let overlaySize = Self.resolvedOverlaySize(for: canvasSize)
        return VStack(alignment: .leading, spacing: MVPDesignTokens.Spacing.sm) {
            HStack(spacing: 8) {
                Label("Keyboard Shortcuts", systemImage: "keyboard")
                    .font(MVPDesignTokens.Typography.section)
                Spacer()
                Button {
                    let text = ShortcutsReferenceListView.formattedMarkdownTable(customShortcuts: viewModel.preferences.customShortcuts)
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    viewModel.showHUD(symbol: "doc.on.doc", text: "Copied Shortcuts Guide")
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Copy all shortcuts to clipboard")
                .accessibilityIdentifier("shortcuts.copyButton")

                Button {
                    NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
                } label: {
                    Label("Customize…", systemImage: "slider.horizontal.3")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityIdentifier("shortcuts.customizeButton")

                Button {
                    viewModel.isShortcutsPresented = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Close Shortcuts Guide (⌘/)")
                .accessibilityIdentifier("shortcuts.closeButton")
            }

            Divider()

            ShortcutsReferenceListView(customShortcuts: viewModel.preferences.customShortcuts)

            Divider()

            HStack {
                Toggle(
                    "Show shortcut hints in tooltips",
                    isOn: Binding(
                        get: { viewModel.preferences.showShortcutHintsInTooltips },
                        set: { val in viewModel.updatePreferences { $0.showShortcutHintsInTooltips = val } }
                    )
                )
                .font(.caption)
                .accessibilityIdentifier("shortcuts.tooltipHintsToggle")
                Spacer()
                Text("Press ⌘/ or Esc to close")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(MVPDesignTokens.Spacing.lg)
        .frame(width: overlaySize.width, height: overlaySize.height)
        .mvpGlassSurface(in: RoundedRectangle(cornerRadius: MVPDesignTokens.Radius.lg, style: .continuous), interactive: false)
        .shadow(color: .black.opacity(0.28), radius: 22, y: 10)
        .accessibilityIdentifier("player.shortcutsGuide")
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
        .frame(width: 520, height: 500)
    }
}
