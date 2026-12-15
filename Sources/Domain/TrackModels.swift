import Foundation

// MARK: - Track presentation helpers (never invent metadata)

public enum SubtitleFormatKind: Sendable, Equatable {
    case text
    case bitmap
    case unknown
}

public extension MediaTrack {
    /// Localized language name for the *reported* language code. Returns the raw code when the
    /// system cannot resolve it, and `nil` when the container reported no language (or `und`).
    var languageDisplayName: String? {
        guard let raw = languageCode?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty, raw.lowercased() != "und" else { return nil }
        if let name = Locale.current.localizedString(forLanguageCode: raw), name.lowercased() != raw.lowercased() {
            return name.prefix(1).uppercased() + name.dropFirst()
        }
        return raw
    }

    var subtitleFormatKind: SubtitleFormatKind {
        guard kind == .subtitle, let codec = codec?.lowercased(), !codec.isEmpty else { return .unknown }
        let bitmap: Set<String> = ["dvd_subtitle", "dvdsub", "hdmv_pgs_subtitle", "pgssub", "dvb_subtitle", "dvbsub", "xsub", "dvb_teletext"]
        return bitmap.contains(codec) ? .bitmap : .text
    }

    /// Human-friendly codec / format label (e.g. `subrip` → `SRT`). Unknown codecs are shown verbatim.
    var formatLabel: String? {
        guard let codec = codec?.trimmingCharacters(in: .whitespacesAndNewlines), !codec.isEmpty else { return nil }
        let map: [String: String] = [
            "subrip": "SRT", "srt": "SRT", "ass": "ASS", "ssa": "SSA", "webvtt": "WebVTT",
            "mov_text": "MP4 Text", "dvd_subtitle": "DVD (bitmap)", "hdmv_pgs_subtitle": "PGS (bitmap)",
            "dvb_subtitle": "DVB (bitmap)", "aac": "AAC", "ac3": "AC-3", "eac3": "E-AC-3", "dts": "DTS",
            "mp3": "MP3", "flac": "FLAC", "opus": "Opus", "vorbis": "Vorbis", "truehd": "TrueHD", "mp2": "MP2",
            "pcm_s16le": "PCM", "alac": "ALAC"
        ]
        return map[codec.lowercased()] ?? codec
    }

    /// Channel description from reported data only: the engine's layout name, else `N ch`.
    var channelDescription: String? {
        if let layout = channelLayout?.trimmingCharacters(in: .whitespacesAndNewlines), !layout.isEmpty {
            switch layout.lowercased() {
            case "mono": return "Mono"
            case "stereo": return "Stereo"
            default: return layout
            }
        }
        if let count = channelCount, count > 0 { return "\(count) ch" }
        return nil
    }

    var sampleRateDescription: String? {
        guard let rate = sampleRate, rate > 0 else { return nil }
        let khz = Double(rate) / 1000
        return khz.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(khz)) kHz" : String(format: "%.1f kHz", khz)
    }

    /// Primary menu label: the track title, else the language, else `Track N`.
    var menuTitle: String {
        if let title, !title.trimmingCharacters(in: .whitespaces).isEmpty { return title }
        if let language = languageDisplayName { return language }
        return "Track \(engineTrackID)"
    }

    /// Secondary line: only facts the container reported.
    var menuDetail: String {
        var parts: [String] = []
        if let title, !title.trimmingCharacters(in: .whitespaces).isEmpty, let language = languageDisplayName {
            parts.append(language)
        }
        if let label = formatLabel { parts.append(label) }
        if kind == .audio {
            if let ch = channelDescription { parts.append(ch) }
            if let sr = sampleRateDescription { parts.append(sr) }
        }
        if kind == .subtitle, subtitleFormatKind == .bitmap { parts.append("image-based") }
        if isDefault { parts.append("Default") }
        if isForced { parts.append("Forced") }
        if isExternal { parts.append("External") }
        return parts.joined(separator: " · ")
    }

    /// Single-line label used consistently in transport menus and menu bar commands.
    var menuLine: String {
        let detail = menuDetail
        return detail.isEmpty ? menuTitle : "\(menuTitle) — \(detail)"
    }
}

// MARK: - Stable track identity (survives engine-ID changes between sessions)

public struct TrackFingerprint: Codable, Sendable, Equatable {
    public var kind: TrackKind
    public var language: String?
    public var title: String?
    public var codec: String?
    public var channelCount: Int?
    /// Zero-based index among earlier tracks sharing the identical signature.
    public var ordinal: Int

    public init(kind: TrackKind, language: String?, title: String?, codec: String?, channelCount: Int?, ordinal: Int) {
        self.kind = kind
        self.language = language
        self.title = title
        self.codec = codec
        self.channelCount = channelCount
        self.ordinal = ordinal
    }

    static func norm(_ value: String?) -> String? {
        guard let v = value?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !v.isEmpty, v != "und" else { return nil }
        return v
    }

    fileprivate func sameSignature(as t: MediaTrack) -> Bool {
        Self.norm(language) == Self.norm(t.languageCode)
            && Self.norm(title) == Self.norm(t.title)
            && Self.norm(codec) == Self.norm(t.codec)
            && channelCount == t.channelCount
    }

    public static func make(for track: MediaTrack, among tracks: [MediaTrack]) -> TrackFingerprint {
        var fp = TrackFingerprint(
            kind: track.kind, language: norm(track.languageCode), title: norm(track.title),
            codec: norm(track.codec), channelCount: track.channelCount, ordinal: 0
        )
        var ordinal = 0
        for other in tracks where other.kind == track.kind && !other.isExternal {
            if other.engineTrackID == track.engineTrackID { break }
            if fp.sameSignature(as: other) { ordinal += 1 }
        }
        fp.ordinal = ordinal
        return fp
    }
}

public enum TrackMatchQuality: Sendable, Equatable {
    case exact
    case approximate
}

public struct TrackMatch: Sendable, Equatable {
    public let track: MediaTrack
    public let quality: TrackMatchQuality
}

public enum TrackMatcher {
    /// Resolves a stored fingerprint against the tracks of the current file. Returns `nil` (caller falls
    /// back to the engine default) when no track can be matched with confidence.
    public static func match(_ fp: TrackFingerprint, in tracks: [MediaTrack]) -> TrackMatch? {
        let pool = tracks.filter { $0.kind == fp.kind && !$0.isExternal }
        guard !pool.isEmpty else { return nil }

        // Tier 1: identical signature (language, title, codec, channels); ordinal disambiguates duplicates.
        let exact = pool.filter { fp.sameSignature(as: $0) }
        if !exact.isEmpty {
            return TrackMatch(track: exact.indices.contains(fp.ordinal) ? exact[fp.ordinal] : exact[0], quality: .exact)
        }
        // Tier 2: same language + title (codec/channel layout changed, e.g. re-encode).
        if let lang = norm(fp.language), let title = norm(fp.title) {
            let hits = pool.filter { norm($0.languageCode) == lang && norm($0.title) == title }
            if let first = hits.first { return TrackMatch(track: first, quality: .approximate) }
        }
        // Tier 3: same language + codec + channels when title is missing/changed.
        if let lang = norm(fp.language) {
            let hits = pool.filter {
                norm($0.languageCode) == lang && norm($0.codec) == norm(fp.codec) && $0.channelCount == fp.channelCount
            }
            if hits.count == 1 { return TrackMatch(track: hits[0], quality: .approximate) }
            // Tier 4: the language is unique in this file.
            let langOnly = pool.filter { norm($0.languageCode) == lang }
            if langOnly.count == 1 { return TrackMatch(track: langOnly[0], quality: .approximate) }
        }
        return nil
    }

    private static func norm(_ v: String?) -> String? { TrackFingerprint.norm(v) }
}

// MARK: - Per-media track preference model

public struct ExternalSubtitleRef: Codable, Sendable, Equatable {
    public var path: String
    public var bookmark: Data?

    public init(path: String, bookmark: Data? = nil) {
        self.path = path
        self.bookmark = bookmark
    }
}

public enum AudioTrackChoice: Sendable, Equatable {
    case engineDefault
    case track(TrackFingerprint)
    case off
}

public enum SubtitleTrackChoice: Sendable, Equatable {
    case engineDefault
    case embedded(TrackFingerprint)
    case external(ExternalSubtitleRef)
    case off
}

public struct MediaTrackPreference: Sendable, Equatable {
    public var mediaKey: String
    public var fileSize: Int64?
    public var audio: AudioTrackChoice
    public var subtitle: SubtitleTrackChoice
    public var subtitlesEnabled: Bool
    public var audioDelay: TimeInterval
    public var subtitleDelay: TimeInterval
    public var updatedAt: Date

    public init(
        mediaKey: String,
        fileSize: Int64? = nil,
        audio: AudioTrackChoice = .engineDefault,
        subtitle: SubtitleTrackChoice = .engineDefault,
        subtitlesEnabled: Bool = true,
        audioDelay: TimeInterval = 0,
        subtitleDelay: TimeInterval = 0,
        updatedAt: Date = Date()
    ) {
        self.mediaKey = mediaKey
        self.fileSize = fileSize
        self.audio = audio
        self.subtitle = subtitle
        self.subtitlesEnabled = subtitlesEnabled
        self.audioDelay = audioDelay
        self.subtitleDelay = subtitleDelay
        self.updatedAt = updatedAt
    }

    public var isDefault: Bool {
        audio == .engineDefault && subtitle == .engineDefault && subtitlesEnabled
            && audioDelay == 0 && subtitleDelay == 0
    }
}

// MARK: - Delay helpers

public enum SyncDelay {
    public static let range: ClosedRange<TimeInterval> = -60...60
    public static let coarseStep: TimeInterval = 0.1
    public static let fineStep: TimeInterval = 0.01

    /// Clamp to ±60 s and round to whole milliseconds (avoids floating-point drift on repeated steps).
    public static func normalize(_ seconds: TimeInterval) -> TimeInterval {
        guard seconds.isFinite else { return 0 }
        let clamped = min(range.upperBound, max(range.lowerBound, seconds))
        return (clamped * 1000).rounded() / 1000
    }

    public static func format(_ seconds: TimeInterval) -> String {
        let ms = Int((normalize(seconds) * 1000).rounded())
        if ms == 0 { return "0 ms" }
        return ms > 0 ? "+\(ms) ms" : "\(ms) ms"
    }
}

// MARK: - Sidecar subtitle auto-matching

public struct SidecarSubtitleCandidate: Identifiable, Sendable, Equatable {
    public var id: String { url.path }
    public let url: URL
    /// Language tag parsed from the filename (`Lecture.ar.srt` → `ar`), if any.
    public let languageTag: String?
    public let flags: [String]
    /// `true` when the subtitle shares the media's exact base name (`Lecture.srt`).
    public let isExactName: Bool

    public var displayName: String { url.lastPathComponent }
}

public enum SidecarSubtitleDecision: Sendable, Equatable {
    case none
    case unique(SidecarSubtitleCandidate)
    /// More than one plausible file: never auto-load, offer all to the user.
    case ambiguous([SidecarSubtitleCandidate])
}

public enum SidecarSubtitleMatcher {
    public static let subtitleExtensions: Set<String> = ["srt", "vtt", "ass", "ssa"]
    private static let flagTokens: Set<String> = ["forced", "sdh", "cc", "hi", "default", "full", "signs"]

    private static let isoCodes: Set<String> = {
        var set = Set<String>()
        for code in Locale.LanguageCode.isoLanguageCodes { set.insert(code.identifier.lowercased()) }
        return set
    }()

    /// Matches subtitle files in `directoryFileNames` to `mediaFileName`.
    /// Accepted: `Base.ext`, `Base.<lang>[.flag].ext`, and `Base.<media-ext>[.<lang>].ext`. Anything with an
    /// unrecognized trailing token (e.g. `Lecture 2.srt`, `Lecture.final.srt`) is rejected, never guessed.
    public static func candidates(
        mediaFileName: String,
        directory: URL,
        directoryFileNames: [String]
    ) -> [SidecarSubtitleCandidate] {
        let mediaFull = mediaFileName.lowercased()
        let mediaBase = (mediaFileName as NSString).deletingPathExtension.lowercased()
        guard !mediaBase.isEmpty else { return [] }

        var result: [SidecarSubtitleCandidate] = []
        for name in directoryFileNames {
            let ext = (name as NSString).pathExtension.lowercased()
            guard subtitleExtensions.contains(ext) else { continue }
            let base = (name as NSString).deletingPathExtension.lowercased()

            var suffix: String?
            if base == mediaBase || base == mediaFull {
                suffix = ""
            } else if base.hasPrefix(mediaBase + ".") {
                suffix = String(base.dropFirst(mediaBase.count + 1))
            } else if base.hasPrefix(mediaFull + ".") {
                suffix = String(base.dropFirst(mediaFull.count + 1))
            }
            guard let suffix else { continue }

            var language: String?
            var flags: [String] = []
            var valid = true
            if !suffix.isEmpty {
                for token in suffix.split(separator: ".", omittingEmptySubsequences: false).map(String.init) {
                    if flagTokens.contains(token) { flags.append(token); continue }
                    let langPart = token.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? token
                    if language == nil, isoCodes.contains(langPart) { language = token; continue }
                    valid = false
                    break
                }
            }
            guard valid else { continue }
            result.append(SidecarSubtitleCandidate(
                url: directory.appendingPathComponent(name),
                languageTag: language, flags: flags, isExactName: suffix.isEmpty
            ))
        }
        // Deterministic order: exact name, then language tag, then file name.
        return result.sorted {
            if $0.isExactName != $1.isExactName { return $0.isExactName }
            let l0 = $0.languageTag ?? "", l1 = $1.languageTag ?? ""
            if l0 != l1 { return l0 < l1 }
            return $0.displayName.lowercased() < $1.displayName.lowercased()
        }
    }

    public static func decide(
        _ candidates: [SidecarSubtitleCandidate],
        preferredLanguages: [String] = []
    ) -> SidecarSubtitleDecision {
        switch candidates.count {
        case 0: return .none
        case 1: return .unique(candidates[0])
        default:
            let wanted = preferredLanguages.compactMap(canonicalLanguage)
            if !wanted.isEmpty {
                let hits = candidates.filter { c in c.languageTag.flatMap(canonicalLanguage).map(wanted.contains) ?? false }
                if hits.count == 1 { return .unique(hits[0]) }
            }
            return .ambiguous(candidates)
        }
    }

    /// Normalizes `ar` / `ara` / `ar-EG` to a comparable ISO 639-1 value when known.
    public static func canonicalLanguage(_ tag: String) -> String? {
        let part = tag.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? tag.lowercased()
        let code = Locale.LanguageCode(part)
        return code.identifier(.alpha2) ?? (isoCodes.contains(part) ? part : nil)
    }
}

// MARK: - Where the active subtitle came from (shown to the user)

public enum SubtitleSourceKind: Sendable, Equatable {
    /// Chosen by the user through the file picker / drag & drop.
    case externalFile
    /// Auto-matched next to the video by filename and loaded automatically.
    case sidecarAuto
    /// A sidecar file the user explicitly picked from the "Files next to this video" list.
    case sidecarChosen
    /// Re-attached from this video's saved preferences.
    case restored

    public var label: String {
        switch self {
        case .externalFile: "Loaded file"
        case .sidecarAuto: "Auto-matched sidecar"
        case .sidecarChosen: "Sidecar file"
        case .restored: "Saved choice"
        }
    }
}
