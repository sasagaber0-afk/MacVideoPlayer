import Foundation

public enum PlaybackError: Error, Sendable, Equatable, LocalizedError {
    case fileNotFound(String)
    case permissionDenied(String)
    case unsupportedFormat(String)
    case corruptMedia(String)
    case subtitleLoadFailed(String)
    case networkUnavailable(String)
    case engineInitializationFailed(String)
    case commandFailed(String)
    case trackSelectionFailed(String)

    public var errorDescription: String? {
        switch self {
        case let .fileNotFound(path):
            "Media file could not be found: \(path)"
        case let .permissionDenied(path):
            "macOS denied read access to \(path). Re-open the file or grant folder access."
        case let .unsupportedFormat(detail):
            "Unsupported media format or codec: \(detail)"
        case let .corruptMedia(detail):
            "The file appears damaged or unreadable: \(detail)"
        case let .subtitleLoadFailed(detail):
            "Could not load subtitle track: \(detail)"
        case let .networkUnavailable(detail):
            "Network playback unavailable: \(detail)"
        case let .engineInitializationFailed(detail):
            "Playback engine failed to initialize: \(detail)"
        case let .commandFailed(detail):
            "Playback command failed: \(detail)"
        case let .trackSelectionFailed(detail):
            "Could not select track: \(detail)"
        }
    }
}

public enum PlaybackStatus: Sendable, Equatable {
    case idle
    case loading
    case buffering
    case playing
    case paused
    case ended
    case failed(PlaybackError)
}

public enum SeekMode: Sendable, Equatable {
    case exact
    case approximate
}

public enum DecoderMode: Sendable, Equatable {
    case unknown
    case hardware(backend: String)
    case software(codec: String)

    public var displayLabel: String {
        switch self {
        case .unknown: "Inactive"
        case let .hardware(backend): "HW (\(backend))"
        case let .software(codec): "SW (\(codec))"
        }
    }
}

public struct PlaybackCapabilities: Sendable, Equatable {
    public var supportsHardwareDecode: Bool
    public var activeDecoderMode: DecoderMode
    public var supportsExactSeek: Bool
    public var supportsFrameStepForward: Bool
    public var supportsFrameStepBackward: Bool
    public var supportsPitchCorrection: Bool
    public var supportsScreenshotCapture: Bool
    public var supportsDualSubtitles: Bool
    public var isTLSVerificationEnabled: Bool
    public var renderBackendName: String

    public init(
        supportsHardwareDecode: Bool = true,
        activeDecoderMode: DecoderMode = .unknown,
        supportsExactSeek: Bool = true,
        supportsFrameStepForward: Bool = true,
        supportsFrameStepBackward: Bool = true,
        supportsPitchCorrection: Bool = true,
        supportsScreenshotCapture: Bool = true,
        supportsDualSubtitles: Bool = true,
        isTLSVerificationEnabled: Bool = true,
        renderBackendName: String = "CAOpenGLLayer (MPV_RENDER_API_TYPE_OPENGL)"
    ) {
        self.supportsHardwareDecode = supportsHardwareDecode
        self.activeDecoderMode = activeDecoderMode
        self.supportsExactSeek = supportsExactSeek
        self.supportsFrameStepForward = supportsFrameStepForward
        self.supportsFrameStepBackward = supportsFrameStepBackward
        self.supportsPitchCorrection = supportsPitchCorrection
        self.supportsScreenshotCapture = supportsScreenshotCapture
        self.supportsDualSubtitles = supportsDualSubtitles
        self.isTLSVerificationEnabled = isTLSVerificationEnabled
        self.renderBackendName = renderBackendName
    }
}
