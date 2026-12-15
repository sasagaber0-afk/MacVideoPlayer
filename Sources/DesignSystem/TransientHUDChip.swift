import SwiftUI

public struct TransientHUDMessage: Equatable, Sendable {
    public let id: UUID
    public let symbol: String
    public let text: String

    public init(id: UUID = UUID(), symbol: String, text: String) {
        self.id = id
        self.symbol = symbol
        self.text = text
    }
}

public struct TransientHUDChip: View {
    public let message: TransientHUDMessage

    public init(message: TransientHUDMessage) {
        self.message = message
    }

    public var body: some View {
        HStack(spacing: MVPDesignTokens.Spacing.sm) {
            Image(systemName: message.symbol)
                .font(.callout.weight(.semibold))
                .foregroundStyle(.primary)
            Text(message.text)
                .font(MVPDesignTokens.Typography.timecodeCallout)
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, MVPDesignTokens.Spacing.lg)
        .padding(.vertical, MVPDesignTokens.Spacing.sm + 1)
        .mvpGlassSurface(in: Capsule(), interactive: false)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("player.transientHUD")
    }
}
