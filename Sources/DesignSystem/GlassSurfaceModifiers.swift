import AppKit
import Domain
import SwiftUI

private struct MVPMaterialFallbackKey: EnvironmentKey {
    static let defaultValue: MaterialFallbackPreference = .liquidGlass
}

public extension EnvironmentValues {
    var mvpMaterialFallback: MaterialFallbackPreference {
        get { self[MVPMaterialFallbackKey.self] }
        set { self[MVPMaterialFallbackKey.self] = newValue }
    }
}

public struct MVPGlassSurfaceModifier<S: InsettableShape>: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.mvpMaterialFallback) private var materialFallback

    private let shape: S
    private let interactive: Bool

    public init(shape: S, interactive: Bool = false) {
        self.shape = shape
        self.interactive = interactive
    }

    public func body(content: Content) -> some View {
        let hairlineOpacity: Double = contrast == .increased ? 0.34 : 0.14

        if reduceTransparency || materialFallback == .reducedTranslucency {
            content
                .background(
                    Color(nsColor: .windowBackgroundColor).opacity(0.94),
                    in: shape
                )
                .overlay(
                    shape.strokeBorder(Color.primary.opacity(max(hairlineOpacity, 0.22)), lineWidth: 1)
                )
        } else if #available(macOS 26.0, *) {
            content
                .glassEffect(
                    interactive ? .regular.interactive() : .regular,
                    in: shape
                )
                .overlay {
                    if contrast == .increased {
                        shape.strokeBorder(Color.primary.opacity(0.32), lineWidth: 1)
                    } else {
                        shape.strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75)
                    }
                }
        } else {
            content
                .background(.ultraThinMaterial, in: shape)
                .overlay(
                    shape.strokeBorder(Color.primary.opacity(hairlineOpacity), lineWidth: 1)
                )
        }
    }
}

public extension View {
    func mvpGlassSurface<S: InsettableShape>(
        in shape: S,
        interactive: Bool = false
    ) -> some View {
        modifier(MVPGlassSurfaceModifier(shape: shape, interactive: interactive))
    }
}
