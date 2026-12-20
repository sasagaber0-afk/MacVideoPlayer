import Foundation

public struct TrackID: Hashable, Sendable, Codable {
    public let rawValue: Int

    public init(_ rawValue: Int) {
        self.rawValue = rawValue
    }
}

public enum TrackKind: String, Sendable, Equatable, Codable {
    case video
    case audio
    case subtitle
}

public enum SubtitleSlot: Sendable, Equatable {
    case primary
    case secondary
}

public struct MediaTrack: Identifiable, Sendable, Equatable {
    public let id: TrackID
    public let engineTrackID: Int
    public let kind: TrackKind
    public let languageCode: String?
    public let title: String?
    public let codec: String?
    public let isExternal: Bool
    public let isDefault: Bool
    public let isForced: Bool
    public let externalURL: URL?
    /// Audio-only metadata. `nil` when the engine/container did not report it (never inferred).
    public let channelCount: Int?
    public let channelLayout: String?
    public let sampleRate: Int?

    public init(
        engineTrackID: Int,
        kind: TrackKind,
        languageCode: String? = nil,
        title: String? = nil,
        codec: String? = nil,
        isExternal: Bool = false,
        isDefault: Bool = false,
        isForced: Bool = false,
        externalURL: URL? = nil,
        channelCount: Int? = nil,
        channelLayout: String? = nil,
        sampleRate: Int? = nil
    ) {
        self.id = TrackID(engineTrackID)
        self.engineTrackID = engineTrackID
        self.kind = kind
        self.languageCode = languageCode
        self.title = title
        self.codec = codec
        self.isExternal = isExternal
        self.isDefault = isDefault
        self.isForced = isForced
        self.externalURL = externalURL
        self.channelCount = channelCount
        self.channelLayout = channelLayout
        self.sampleRate = sampleRate
    }

    public var displayName: String {
        var parts: [String] = []
        if let title, !title.isEmpty { parts.append(title) }
        if let languageCode, !languageCode.isEmpty { parts.append("[\(languageCode)]") }
        if let codec, !codec.isEmpty { parts.append("(\(codec))") }
        if isExternal { parts.append("External") }
        return parts.isEmpty ? "Track \(engineTrackID)" : parts.joined(separator: " ")
    }
}

public struct ChapterInfo: Identifiable, Sendable, Equatable {
    public let id: Int
    public let title: String
    public let startTime: TimeInterval

    public init(id: Int, title: String, startTime: TimeInterval) {
        self.id = id
        self.title = title
        self.startTime = startTime
    }
}

public struct MediaResolution: Sendable, Equatable {
    public let width: Int
    public let height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }
}

public struct MediaDescriptor: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let url: URL
    public let title: String
    public var duration: TimeInterval
    public var videoCodec: String?
    public var audioCodec: String?
    public var resolution: MediaResolution?
    public var fps: Double?
    public var isHDRSource: Bool

    public init(
        id: UUID = UUID(),
        url: URL,
        title: String? = nil,
        duration: TimeInterval = 0,
        videoCodec: String? = nil,
        audioCodec: String? = nil,
        resolution: MediaResolution? = nil,
        fps: Double? = nil,
        isHDRSource: Bool = false
    ) {
        self.id = id
        self.url = url
        self.title = title ?? url.lastPathComponent
        self.duration = duration
        self.videoCodec = videoCodec
        self.audioCodec = audioCodec
        self.resolution = resolution
        self.fps = fps
        self.isHDRSource = isHDRSource
    }
}

public struct PlaybackState: Sendable, Equatable {
    public var status: PlaybackStatus
    public var currentTime: TimeInterval
    public var duration: TimeInterval
    public var bufferedTime: TimeInterval
    public var playbackRate: Double
    public var isPitchPreserved: Bool
    public var isSubtitlesVisible: Bool
    public var abLoopA: TimeInterval?
    public var abLoopB: TimeInterval?
    public var audioDelay: TimeInterval
    public var subtitleDelay: TimeInterval
    public var volume: Double
    public var isMuted: Bool
    public var media: MediaDescriptor?
    public var audioTracks: [MediaTrack]
    public var subtitleTracks: [MediaTrack]
    public var chapters: [ChapterInfo]
    public var activeAudioTrackID: TrackID?
    public var activePrimarySubtitleID: TrackID?
    public var activeSecondarySubtitleID: TrackID?
    public var mediaGeneration: UInt64

    public init(
        status: PlaybackStatus = .idle,
        currentTime: TimeInterval = 0,
        duration: TimeInterval = 0,
        bufferedTime: TimeInterval = 0,
        playbackRate: Double = 1.0,
        isPitchPreserved: Bool = true,
        isSubtitlesVisible: Bool = true,
        abLoopA: TimeInterval? = nil,
        abLoopB: TimeInterval? = nil,
        audioDelay: TimeInterval = 0,
        subtitleDelay: TimeInterval = 0,
        volume: Double = 1.0,
        isMuted: Bool = false,
        media: MediaDescriptor? = nil,
        audioTracks: [MediaTrack] = [],
        subtitleTracks: [MediaTrack] = [],
        chapters: [ChapterInfo] = [],
        activeAudioTrackID: TrackID? = nil,
        activePrimarySubtitleID: TrackID? = nil,
        activeSecondarySubtitleID: TrackID? = nil,
        mediaGeneration: UInt64 = 0
    ) {
        self.status = status
        self.currentTime = currentTime
        self.duration = duration
        self.bufferedTime = bufferedTime
        self.playbackRate = playbackRate
        self.isPitchPreserved = isPitchPreserved
        self.isSubtitlesVisible = isSubtitlesVisible
        self.abLoopA = abLoopA
        self.abLoopB = abLoopB
        self.audioDelay = audioDelay
        self.subtitleDelay = subtitleDelay
        self.volume = volume
        self.isMuted = isMuted
        self.media = media
        self.audioTracks = audioTracks
        self.subtitleTracks = subtitleTracks
        self.chapters = chapters
        self.activeAudioTrackID = activeAudioTrackID
        self.activePrimarySubtitleID = activePrimarySubtitleID
        self.activeSecondarySubtitleID = activeSecondarySubtitleID
        self.mediaGeneration = mediaGeneration
    }
}

public struct RenderTelemetrySnapshot: Sendable, Equatable {
    public let renderedFrameCount: Int64
    public let firstDecodedUptimeNs: UInt64?
    public let firstRenderedUptimeNs: UInt64?
    public let mediaLoadStartUptimeNs: UInt64?
    public let framePacingP50Ms: Double
    public let framePacingP95Ms: Double
    public let framePacingMaxMs: Double

    public init(
        renderedFrameCount: Int64 = 0,
        firstDecodedUptimeNs: UInt64? = nil,
        firstRenderedUptimeNs: UInt64? = nil,
        mediaLoadStartUptimeNs: UInt64? = nil,
        framePacingP50Ms: Double = 0,
        framePacingP95Ms: Double = 0,
        framePacingMaxMs: Double = 0
    ) {
        self.renderedFrameCount = renderedFrameCount
        self.firstDecodedUptimeNs = firstDecodedUptimeNs
        self.firstRenderedUptimeNs = firstRenderedUptimeNs
        self.mediaLoadStartUptimeNs = mediaLoadStartUptimeNs
        self.framePacingP50Ms = framePacingP50Ms
        self.framePacingP95Ms = framePacingP95Ms
        self.framePacingMaxMs = framePacingMaxMs
    }
}

public enum PlaybackEvent: Sendable, Equatable {
    case mediaLoaded(MediaDescriptor)
    case seekCompleted(actualSeconds: TimeInterval)
    case tracksChanged
    case audioOutputDevicesChanged
    case endOfFile(reason: String)
    case warning(String)
    case error(PlaybackError)
}

public struct PlaybackDiagnostic: Sendable, Equatable {
    public let engineVersion: String
    public let ffmpegVersion: String
    public let libassVersion: String
    public let renderBackend: String
    public let hwdecCurrent: String
    public let tlsVerifyEnabled: Bool
    public let videoCodec: String
    public let audioCodec: String
    public let pixelFormat: String
    public let droppedFrameCount: Int64
    public let recentLogs: [String]
    public let audioOutputDriver: String
    public let audioOutputDevice: String
    public let audioOutputParams: String

    public init(
        engineVersion: String = "unknown",
        ffmpegVersion: String = "unknown",
        libassVersion: String = "unknown",
        renderBackend: String = "CAOpenGLLayer (MPV_RENDER_API_TYPE_OPENGL)",
        hwdecCurrent: String = "none",
        tlsVerifyEnabled: Bool = false,
        videoCodec: String = "—",
        audioCodec: String = "—",
        pixelFormat: String = "—",
        droppedFrameCount: Int64 = 0,
        recentLogs: [String] = [],
        audioOutputDriver: String = "—",
        audioOutputDevice: String = "—",
        audioOutputParams: String = "—"
    ) {
        self.engineVersion = engineVersion
        self.ffmpegVersion = ffmpegVersion
        self.libassVersion = libassVersion
        self.renderBackend = renderBackend
        self.hwdecCurrent = hwdecCurrent
        self.tlsVerifyEnabled = tlsVerifyEnabled
        self.videoCodec = videoCodec
        self.audioCodec = audioCodec
        self.pixelFormat = pixelFormat
        self.droppedFrameCount = droppedFrameCount
        self.recentLogs = recentLogs
        self.audioOutputDriver = audioOutputDriver
        self.audioOutputDevice = audioOutputDevice
        self.audioOutputParams = audioOutputParams
    }
}
