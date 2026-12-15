import Foundation

public enum ZoomPresetMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case fit
    case fill
    case fitToWidth
    case fitToHeight
    case original
    case custom

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .fit: "Fit"
        case .fill: "Fill"
        case .fitToWidth: "Fit Width"
        case .fitToHeight: "Fit Height"
        case .original: "100% Original"
        case .custom: "Custom"
        }
    }
}

public enum ZoomPersistencePolicy: String, Codable, Sendable, CaseIterable, Identifiable {
    case resetOnNewVideo
    case perVideo
    case profile

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .resetOnNewVideo: "Reset on New Video"
        case .perVideo: "Remember Per Video"
        case .profile: "Remember in Profile"
        }
    }
}

public struct ZoomState: Codable, Sendable, Equatable {
    public static let minScale: Double = 0.50
    public static let maxScale: Double = 4.00
    public static let defaultStep: Double = 0.10

    public var mode: ZoomPresetMode
    public var scale: Double

    public init(mode: ZoomPresetMode = .fit, scale: Double = 1.0) {
        self.mode = mode
        self.scale = Self.clamp(scale)
    }

    public static func clamp(_ raw: Double) -> Double {
        guard raw.isFinite else { return 1.0 }
        let bounded = max(minScale, min(maxScale, raw))
        return (bounded * 100.0).rounded() / 100.0
    }

    public var clampedScale: Double {
        Self.clamp(scale)
    }

    public var mpvVideoZoom: Double {
        log2(clampedScale)
    }

    public var percentageLabel: String {
        "\(Int((clampedScale * 100.0).rounded()))%"
    }

    public var isDefault: Bool {
        mode == .fit && abs(clampedScale - 1.0) < 0.005
    }
}

public struct PanState: Codable, Sendable, Equatable {
    public var x: Double
    public var y: Double

    public init(x: Double = 0.0, y: Double = 0.0) {
        self.x = x.isFinite ? x : 0.0
        self.y = y.isFinite ? y : 0.0
    }

    public var isCentered: Bool {
        abs(x) < 0.0005 && abs(y) < 0.0005
    }
}

/// Pure deterministic geometry helpers for zoom anchoring, boundary clamping, and fit-width/height math.
public enum ZoomPanGeometry {
    public static func maxPan(forScale scale: Double, mode: ZoomPresetMode = .custom) -> Double {
        let s = ZoomState.clamp(scale)
        if s > 1.001 {
            return min(0.75, (s - 1.0) / (2.0 * s) + 0.05)
        }
        if mode == .fill || mode == .original || mode == .fitToWidth || mode == .fitToHeight {
            return 0.25
        }
        return 0.0
    }

    public static func clampedPan(_ pan: PanState, forScale scale: Double, mode: ZoomPresetMode = .custom) -> PanState {
        let limit = maxPan(forScale: scale, mode: mode)
        guard limit > 0 else { return PanState(x: 0, y: 0) }
        let cx = max(-limit, min(limit, pan.x.isFinite ? pan.x : 0))
        let cy = max(-limit, min(limit, pan.y.isFinite ? pan.y : 0))
        return PanState(
            x: (cx * 1000.0).rounded() / 1000.0,
            y: (cy * 1000.0).rounded() / 1000.0
        )
    }

    /// Computes updated normalized pan when zooming toward an anchor point in [0, 1] canvas coordinates
    /// (where (0.5, 0.5) is center). Falls back cleanly to center when unzooming toward 1.0x.
    public static func zoomAroundAnchor(
        currentScale: Double,
        newScale: Double,
        currentPan: PanState,
        anchorNormalized: (x: Double, y: Double),
        mode: ZoomPresetMode = .custom
    ) -> PanState {
        let oldS = max(ZoomState.minScale, currentScale)
        let nextS = ZoomState.clamp(newScale)
        guard nextS > 1.001 || mode == .fill || mode == .original else {
            return PanState(x: 0, y: 0)
        }
        let ax = max(0.0, min(1.0, anchorNormalized.x)) - 0.5
        let ay = max(0.0, min(1.0, anchorNormalized.y)) - 0.5
        let scaleDelta = (1.0 / oldS) - (1.0 / nextS)
        let raw = PanState(
            x: currentPan.x - ax * scaleDelta,
            y: currentPan.y - ay * scaleDelta
        )
        return clampedPan(raw, forScale: nextS, mode: mode)
    }

    /// Returns the scale multiplier relative to mpv's default Fit sizing so Fit Width or Fit Height
    /// fills the corresponding window axis without stretching aspect ratio.
    public static func effectiveZoomForFitMode(
        _ mode: ZoomPresetMode,
        sourceAspect: Double,
        canvasAspect: Double
    ) -> Double? {
        guard sourceAspect > 0.05, canvasAspect > 0.05, sourceAspect.isFinite, canvasAspect.isFinite else {
            return nil
        }
        switch mode {
        case .fitToWidth:
            // In Fit mode, if video is narrower than canvas (sourceAspect < canvasAspect),
            // Fit binds height and leaves pillarboxes; scale by canvasAspect / sourceAspect to fill width.
            return sourceAspect < canvasAspect ? (canvasAspect / sourceAspect) : 1.0
        case .fitToHeight:
            // If video is wider than canvas (sourceAspect > canvasAspect),
            // Fit binds width and leaves letterboxes; scale by sourceAspect / canvasAspect to fill height.
            return sourceAspect > canvasAspect ? (sourceAspect / canvasAspect) : 1.0
        default:
            return nil
        }
    }
}

public enum AspectRatioMode: Codable, Sendable, Equatable, Hashable {
    case source
    case ratio16x9
    case ratio4x3
    case ratio21x9
    case ratio1x1
    case ratio9x16
    case custom(width: Double, height: Double)

    public static var standardCases: [AspectRatioMode] {
        [.source, .ratio16x9, .ratio4x3, .ratio21x9, .ratio1x1, .ratio9x16]
    }

    public var displayTitle: String {
        switch self {
        case .source: "Source"
        case .ratio16x9: "16:9"
        case .ratio4x3: "4:3"
        case .ratio21x9: "21:9"
        case .ratio1x1: "1:1"
        case .ratio9x16: "9:16"
        case let .custom(w, h): String(format: "%.2f:%.2f", w, h)
        }
    }

    public var mpvAspectOverrideString: String {
        switch self {
        case .source: return "-1"
        case .ratio16x9: return "16:9"
        case .ratio4x3: return "4:3"
        case .ratio21x9: return "21:9"
        case .ratio1x1: return "1:1"
        case .ratio9x16: return "9:16"
        case let .custom(w, h):
            let sw = max(0.1, w.isFinite ? w : 16.0)
            let sh = max(0.1, h.isFinite ? h : 9.0)
            return String(format: "%.4f", sw / sh)
        }
    }
}

public struct CropState: Codable, Sendable, Equatable {
    public var topPercent: Double
    public var bottomPercent: Double
    public var leftPercent: Double
    public var rightPercent: Double

    public init(
        topPercent: Double = 0,
        bottomPercent: Double = 0,
        leftPercent: Double = 0,
        rightPercent: Double = 0
    ) {
        self.topPercent = topPercent
        self.bottomPercent = bottomPercent
        self.leftPercent = leftPercent
        self.rightPercent = rightPercent
        self = clamped()
    }

    public func clamped() -> CropState {
        var t = max(0, min(45, topPercent.isFinite ? topPercent : 0))
        var b = max(0, min(45, bottomPercent.isFinite ? bottomPercent : 0))
        var l = max(0, min(45, leftPercent.isFinite ? leftPercent : 0))
        var r = max(0, min(45, rightPercent.isFinite ? rightPercent : 0))
        if t + b > 80 {
            let scale = 80.0 / (t + b)
            t *= scale
            b *= scale
        }
        if l + r > 80 {
            let scale = 80.0 / (l + r)
            l *= scale
            r *= scale
        }
        var copy = CropState(unsafeRaw: ())
        copy.topPercent = (t * 10.0).rounded() / 10.0
        copy.bottomPercent = (b * 10.0).rounded() / 10.0
        copy.leftPercent = (l * 10.0).rounded() / 10.0
        copy.rightPercent = (r * 10.0).rounded() / 10.0
        return copy
    }

    private init(unsafeRaw: ()) {
        self.topPercent = 0
        self.bottomPercent = 0
        self.leftPercent = 0
        self.rightPercent = 0
    }

    public var isActive: Bool {
        topPercent > 0.05 || bottomPercent > 0.05 || leftPercent > 0.05 || rightPercent > 0.05
    }

    public var visibleWidthPercent: Double { max(20.0, 100.0 - leftPercent - rightPercent) }
    public var visibleHeightPercent: Double { max(20.0, 100.0 - topPercent - bottomPercent) }

    public var mpvVideoCropString: String {
        let c = clamped()
        guard c.isActive else { return "" }
        let w = Int(c.visibleWidthPercent.rounded())
        let h = Int(c.visibleHeightPercent.rounded())
        let x = Int(c.leftPercent.rounded())
        let y = Int(c.topPercent.rounded())
        return "\(w)%x\(h)%+\(x)%+\(y)%"
    }

    public mutating func reset() {
        self = CropState()
    }
}

public enum VideoRotation: Int, Codable, Sendable, CaseIterable, Identifiable {
    case deg0 = 0
    case deg90 = 90
    case deg180 = 180
    case deg270 = 270

    public var id: Int { rawValue }

    public var displayTitle: String { "\(rawValue)°" }

    public func rotatedClockwise() -> VideoRotation {
        switch self {
        case .deg0: .deg90
        case .deg90: .deg180
        case .deg180: .deg270
        case .deg270: .deg0
        }
    }

    public func rotatedCounterclockwise() -> VideoRotation {
        switch self {
        case .deg0: .deg270
        case .deg90: .deg0
        case .deg180: .deg90
        case .deg270: .deg180
        }
    }
}

public struct VideoTransformState: Codable, Sendable, Equatable {
    public var zoom: ZoomState
    public var pan: PanState
    public var aspectRatio: AspectRatioMode
    public var crop: CropState
    public var rotation: VideoRotation
    public var flipHorizontal: Bool
    public var flipVertical: Bool

    public init(
        zoom: ZoomState = ZoomState(),
        pan: PanState = PanState(),
        aspectRatio: AspectRatioMode = .source,
        crop: CropState = CropState(),
        rotation: VideoRotation = .deg0,
        flipHorizontal: Bool = false,
        flipVertical: Bool = false
    ) {
        self.zoom = zoom
        self.pan = ZoomPanGeometry.clampedPan(pan, forScale: zoom.scale, mode: zoom.mode)
        self.aspectRatio = aspectRatio
        self.crop = crop.clamped()
        self.rotation = rotation
        self.flipHorizontal = flipHorizontal
        self.flipVertical = flipVertical
    }

    public var isDefault: Bool {
        zoom.isDefault &&
        pan.isCentered &&
        aspectRatio == .source &&
        !crop.isActive &&
        rotation == .deg0 &&
        !flipHorizontal &&
        !flipVertical
    }

    public var mpvFlipVideoFilter: String {
        switch (flipHorizontal, flipVertical) {
        case (false, false): ""
        case (true, false): "lavfi=[hflip]"
        case (false, true): "lavfi=[vflip]"
        case (true, true): "lavfi=[hflip,vflip]"
        }
    }

    public mutating func reset() {
        self = VideoTransformState()
    }
}

public struct VideoAdjustmentState: Codable, Sendable, Equatable {
    public var brightness: Double
    public var contrast: Double
    public var saturation: Double
    public var gamma: Double
    public var hue: Double
    public var sharpen: Double

    public init(
        brightness: Double = 0,
        contrast: Double = 0,
        saturation: Double = 0,
        gamma: Double = 0,
        hue: Double = 0,
        sharpen: Double = 0
    ) {
        self.brightness = Self.clampColor(brightness)
        self.contrast = Self.clampColor(contrast)
        self.saturation = Self.clampColor(saturation)
        self.gamma = Self.clampColor(gamma)
        self.hue = Self.clampColor(hue)
        self.sharpen = Self.clampSharpen(sharpen)
    }

    public static func clampColor(_ v: Double) -> Double {
        guard v.isFinite else { return 0 }
        return max(-100.0, min(100.0, v)).rounded()
    }

    public static func clampSharpen(_ v: Double) -> Double {
        guard v.isFinite else { return 0 }
        let bounded = max(0.0, min(1.5, v))
        return (bounded * 100.0).rounded() / 100.0
    }

    public func clamped() -> VideoAdjustmentState {
        VideoAdjustmentState(
            brightness: brightness,
            contrast: contrast,
            saturation: saturation,
            gamma: gamma,
            hue: hue,
            sharpen: sharpen
        )
    }

    public var isDefault: Bool {
        brightness == 0 && contrast == 0 && saturation == 0 && gamma == 0 && hue == 0 && sharpen == 0
    }

    public mutating func reset() {
        self = VideoAdjustmentState()
    }
}

public struct VideoStudioState: Codable, Sendable, Equatable {
    public static let medicalViewingDisclaimer =
        "Display convenience adjustments only — not intended for diagnostic medical imaging."

    public var transform: VideoTransformState
    public var adjustments: VideoAdjustmentState

    public init(
        transform: VideoTransformState = VideoTransformState(),
        adjustments: VideoAdjustmentState = VideoAdjustmentState()
    ) {
        self.transform = transform
        self.adjustments = adjustments.clamped()
    }

    public var isDefault: Bool {
        transform.isDefault && adjustments.isDefault
    }

    public mutating func reset() {
        transform.reset()
        adjustments.reset()
    }
}

public struct VideoPreset: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public var name: String
    public let isBuiltIn: Bool
    public var state: VideoStudioState
    public var updatedAt: Date

    public init(
        id: String = UUID().uuidString,
        name: String,
        isBuiltIn: Bool = false,
        state: VideoStudioState,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.isBuiltIn = isBuiltIn
        self.state = state
        self.updatedAt = updatedAt
    }

    public static let builtInPresets: [VideoPreset] = [
        VideoPreset(
            id: "builtin.video.standard",
            name: "Standard",
            isBuiltIn: true,
            state: VideoStudioState()
        ),
        VideoPreset(
            id: "builtin.video.lecture",
            name: "Lecture",
            isBuiltIn: true,
            state: VideoStudioState(
                adjustments: VideoAdjustmentState(brightness: 3, contrast: 8, saturation: -5, gamma: 2, sharpen: 0.30)
            )
        ),
        VideoPreset(
            id: "builtin.video.dark",
            name: "Dark Room",
            isBuiltIn: true,
            state: VideoStudioState(
                adjustments: VideoAdjustmentState(brightness: -8, contrast: 6, saturation: -4, gamma: -6, sharpen: 0.10)
            )
        ),
        VideoPreset(
            id: "builtin.video.high_contrast",
            name: "High Contrast",
            isBuiltIn: true,
            state: VideoStudioState(
                adjustments: VideoAdjustmentState(brightness: 2, contrast: 22, saturation: 0, gamma: -4, sharpen: 0.40)
            )
        ),
        VideoPreset(
            id: "builtin.video.presentation",
            name: "Presentation",
            isBuiltIn: true,
            state: VideoStudioState(
                adjustments: VideoAdjustmentState(brightness: 4, contrast: 12, saturation: 8, gamma: 0, sharpen: 0.35)
            )
        )
    ]
}
