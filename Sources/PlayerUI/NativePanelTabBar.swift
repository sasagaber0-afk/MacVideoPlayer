import DesignSystem
import SwiftUI

public struct NativePanelTabItem<Tab: Hashable>: Identifiable {
    public let tab: Tab
    public let title: String
    public let compactTitle: String
    public let systemImage: String
    public let accessibilityID: String

    public var id: Tab { tab }

    public init(
        tab: Tab,
        title: String,
        compactTitle: String? = nil,
        systemImage: String,
        accessibilityID: String
    ) {
        self.tab = tab
        self.title = title
        self.compactTitle = compactTitle ?? title
        self.systemImage = systemImage
        self.accessibilityID = accessibilityID
    }
}

private struct NativePanelTabButtonStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(
                        isSelected
                            ? Color.accentColor.opacity(configuration.isPressed ? 0.28 : 0.18)
                            : Color.primary.opacity(configuration.isPressed ? 0.10 : 0.001)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(isSelected ? Color.accentColor.opacity(0.45) : Color.clear, lineWidth: 1)
            )
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
    }
}

/// Non-scrolling, full-hit-area adaptive tab bar that avoids SwiftUI ScrollView/onHover tracking lockups
/// and guarantees zero horizontal overflow or clipped labels across narrow and wide inspector panels.
public struct NativePanelTabBar<Tab: Hashable>: View {
    public let items: [NativePanelTabItem<Tab>]
    @Binding public var selection: Tab
    public let panelWidth: CGFloat

    public init(
        items: [NativePanelTabItem<Tab>],
        selection: Binding<Tab>,
        panelWidth: CGFloat = 356
    ) {
        self.items = items
        self._selection = selection
        self.panelWidth = panelWidth
    }

    private var iconOnly: Bool {
        items.count >= 5 && panelWidth < 340
    }

    private var useCompactTitle: Bool {
        panelWidth < 430
    }

    public var body: some View {
        HStack(spacing: 3) {
            ForEach(items) { item in
                let isSelected = selection == item.tab
                Button {
                    selection = item.tab
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: item.systemImage)
                            .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                        if !iconOnly {
                            Text(useCompactTitle ? item.compactTitle : item.title)
                                .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                    }
                    .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                    .frame(maxWidth: .infinity, minHeight: iconOnly ? 28 : 34)
                    .padding(.horizontal, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(NativePanelTabButtonStyle(isSelected: isSelected))
                .help(item.title)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(isSelected ? [.isSelected] : [])
                .accessibilityIdentifier(item.accessibilityID)
            }
        }
        .padding(4)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}
