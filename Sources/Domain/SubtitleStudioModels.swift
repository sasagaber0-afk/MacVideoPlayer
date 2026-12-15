import Foundation

public enum SubtitleHorizontalAlignment: String, Codable, Sendable, CaseIterable, Identifiable {
    case left, center, right
    public var id: String { rawValue }
    public var displayTitle: String {
        switch self {
        case .left: "Left"
        case .center: "Center"
        case .right: "Right"
        }
    }
}

public enum SubtitleVerticalAlignment: String, Codable, Sendable, CaseIterable, Identifiable {
    case bottom, top
    public var id: String { rawValue }
    public var displayTitle: String {
        switch self {
        case .bottom: "Bottom"
        case .top: "Top"
        }
    }
}

/// Complete, engine-agnostic subtitle styling configuration.
public struct SubtitleStyle: Codable, Sendable, Equatable {
    // Typography
    public var fontFamily: String
    public var fontSize: Double
    public var isBold: Bool
    public var isItalic: Bool
    public var textColorHex: String
    public var lineSpacing: Double
    public var maxLineWidthPercent: Int

    // Outline & Shadow
    public var outlineColorHex: String
    public var outlineThickness: Double
    public var shadowEnabled: Bool
    public var shadowColorHex: String
    public var shadowOpacity: Double
    public var shadowOffset: Double

    // Background
    public var backgroundEnabled: Bool
    public var backgroundColorHex: String
    public var backgroundOpacity: Double
    public var backgroundPadding: Double

    // Position & Layout
    public var verticalAlignment: SubtitleVerticalAlignment
    public var horizontalAlignment: SubtitleHorizontalAlignment
    public var marginX: Double
    public var marginY: Double

    // Arabic / BiDi QA
    public var bidiNormalizationEnabled: Bool

    public init(
        fontFamily: String = "Geeza Pro",
        fontSize: Double = 48,
        isBold: Bool = false,
        isItalic: Bool = false,
        textColorHex: String = "#FFFFFFFF",
        lineSpacing: Double = 2,
        maxLineWidthPercent: Int = 90,
        outlineColorHex: String = "#000000FF",
        outlineThickness: Double = 2.0,
        shadowEnabled: Bool = true,
        shadowColorHex: String = "#000000FF",
        shadowOpacity: Double = 0.65,
        shadowOffset: Double = 1.5,
        backgroundEnabled: Bool = false,
        backgroundColorHex: String = "#000000FF",
        backgroundOpacity: Double = 0.55,
        backgroundPadding: Double = 10,
        verticalAlignment: SubtitleVerticalAlignment = .bottom,
        horizontalAlignment: SubtitleHorizontalAlignment = .center,
        marginX: Double = 24,
        marginY: Double = 36,
        bidiNormalizationEnabled: Bool = true
    ) {
        self.fontFamily = fontFamily
        self.fontSize = max(16, min(84, fontSize))
        self.isBold = isBold
        self.isItalic = isItalic
        self.textColorHex = textColorHex
        self.lineSpacing = max(0, min(20, lineSpacing))
        self.maxLineWidthPercent = max(40, min(100, maxLineWidthPercent))
        self.outlineColorHex = outlineColorHex
        self.outlineThickness = max(0, min(6, outlineThickness))
        self.shadowEnabled = shadowEnabled
        self.shadowColorHex = shadowColorHex
        self.shadowOpacity = max(0, min(1, shadowOpacity))
        self.shadowOffset = max(0, min(6, shadowOffset))
        self.backgroundEnabled = backgroundEnabled
        self.backgroundColorHex = backgroundColorHex
        self.backgroundOpacity = max(0, min(1, backgroundOpacity))
        self.backgroundPadding = max(2, min(24, backgroundPadding))
        self.verticalAlignment = verticalAlignment
        self.horizontalAlignment = horizontalAlignment
        self.marginX = max(10, min(180, marginX))
        self.marginY = max(10, min(200, marginY))
        self.bidiNormalizationEnabled = bidiNormalizationEnabled
    }
}

public struct SubtitlePreset: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public var name: String
    public let isBuiltIn: Bool
    public var style: SubtitleStyle
    public var updatedAt: Date

    public init(id: String = UUID().uuidString, name: String, isBuiltIn: Bool, style: SubtitleStyle, updatedAt: Date = Date()) {
        self.id = id
        self.name = name
        self.isBuiltIn = isBuiltIn
        self.style = style
        self.updatedAt = updatedAt
    }

    public static let builtInPresets: [SubtitlePreset] = [
        SubtitlePreset(
            id: "builtin.arabic_lecture",
            name: "Arabic Lecture",
            isBuiltIn: true,
            style: SubtitleStyle(
                fontFamily: "Geeza Pro", fontSize: 52, isBold: true, textColorHex: "#FFFFFFFF",
                lineSpacing: 4, maxLineWidthPercent: 88, outlineThickness: 2.0,
                shadowEnabled: true, shadowOpacity: 0.6, shadowOffset: 1.5,
                backgroundEnabled: true, backgroundColorHex: "#000000FF", backgroundOpacity: 0.45,
                marginX: 32, marginY: 44, bidiNormalizationEnabled: true
            )
        ),
        SubtitlePreset(
            id: "builtin.english_lecture",
            name: "English Lecture",
            isBuiltIn: true,
            style: SubtitleStyle(
                fontFamily: "Helvetica Neue", fontSize: 46, isBold: false, textColorHex: "#FFFFFFFF",
                lineSpacing: 2, maxLineWidthPercent: 90, outlineThickness: 2.0,
                shadowEnabled: true, shadowOpacity: 0.5, shadowOffset: 1.2,
                backgroundEnabled: false, marginX: 28, marginY: 36, bidiNormalizationEnabled: true
            )
        ),
        SubtitlePreset(
            id: "builtin.arabic_english",
            name: "Arabic + English",
            isBuiltIn: true,
            style: SubtitleStyle(
                fontFamily: "Geeza Pro", fontSize: 48, isBold: true, textColorHex: "#FFF8E7FF",
                lineSpacing: 3, maxLineWidthPercent: 86, outlineThickness: 2.2,
                shadowEnabled: false, backgroundEnabled: true, backgroundColorHex: "#10141AFF", backgroundOpacity: 0.58,
                marginX: 36, marginY: 42, bidiNormalizationEnabled: true
            )
        ),
        SubtitlePreset(
            id: "builtin.medical_lecture",
            name: "Medical Lecture",
            isBuiltIn: true,
            style: SubtitleStyle(
                fontFamily: "Geeza Pro", fontSize: 46, isBold: true, textColorHex: "#FFFFFFFF",
                lineSpacing: 3, maxLineWidthPercent: 85, outlineThickness: 1.8,
                shadowEnabled: false, backgroundEnabled: true, backgroundColorHex: "#000000FF", backgroundOpacity: 0.72,
                marginX: 40, marginY: 40, bidiNormalizationEnabled: true
            )
        ),
        SubtitlePreset(
            id: "builtin.large_text",
            name: "Large Text",
            isBuiltIn: true,
            style: SubtitleStyle(
                fontFamily: "Geeza Pro", fontSize: 66, isBold: true, textColorHex: "#FFFFFFFF",
                lineSpacing: 5, maxLineWidthPercent: 84, outlineThickness: 2.8,
                shadowEnabled: true, shadowOpacity: 0.7, shadowOffset: 2.0,
                backgroundEnabled: true, backgroundColorHex: "#000000FF", backgroundOpacity: 0.50,
                marginX: 36, marginY: 48, bidiNormalizationEnabled: true
            )
        ),
        SubtitlePreset(
            id: "builtin.high_contrast",
            name: "High Contrast",
            isBuiltIn: true,
            style: SubtitleStyle(
                fontFamily: "Geeza Pro", fontSize: 54, isBold: true, textColorHex: "#FFEB3BFF",
                lineSpacing: 4, maxLineWidthPercent: 88, outlineThickness: 2.5,
                shadowEnabled: false, backgroundEnabled: true, backgroundColorHex: "#000000FF", backgroundOpacity: 0.90,
                marginX: 32, marginY: 44, bidiNormalizationEnabled: true
            )
        ),
        SubtitlePreset(
            id: "builtin.minimal",
            name: "Minimal",
            isBuiltIn: true,
            style: SubtitleStyle(
                fontFamily: "Helvetica Neue", fontSize: 40, isBold: false, textColorHex: "#FFFFFFFF",
                lineSpacing: 1, maxLineWidthPercent: 92, outlineThickness: 1.2,
                shadowEnabled: false, backgroundEnabled: false,
                marginX: 20, marginY: 28, bidiNormalizationEnabled: true
            )
        )
    ]
}
