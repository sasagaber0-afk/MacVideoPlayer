import Foundation

public enum NetworkStreamProtocol: String, Codable, Sendable, CaseIterable, Identifiable {
    case http
    case https
    case hls
    case dash
    case rtsp
    case networkFolder

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .http: "HTTP"
        case .https: "HTTPS"
        case .hls: "HLS"
        case .dash: "MPEG-DASH"
        case .rtsp: "RTSP"
        case .networkFolder: "Network Folder"
        }
    }

    public var usesTLS: Bool {
        self == .https
    }
}

public struct ValidatedStreamURL: Sendable, Equatable {
    public let url: URL
    public let protocolKind: NetworkStreamProtocol
    public let sanitizedDisplayString: String
    public let usesTLS: Bool

    public init(
        url: URL,
        protocolKind: NetworkStreamProtocol,
        sanitizedDisplayString: String,
        usesTLS: Bool
    ) {
        self.url = url
        self.protocolKind = protocolKind
        self.sanitizedDisplayString = sanitizedDisplayString
        self.usesTLS = usesTLS
    }
}

public enum NetworkStreamValidationError: LocalizedError, Sendable, Equatable {
    case emptyURL
    case malformedURL
    case unsupportedScheme(String)
    case unsupportedDRMOrWebpage(String)

    public var errorDescription: String? {
        switch self {
        case .emptyURL:
            "Enter a direct media stream URL (http, https, rtsp, .m3u8, or .mpd)."
        case .malformedURL:
            "The URL is malformed or missing a host."
        case let .unsupportedScheme(scheme):
            "Unsupported URL scheme '\(scheme)'. Supported protocols: http, https, rtsp, and mounted network folders."
        case let .unsupportedDRMOrWebpage(reason):
            reason
        }
    }
}

public struct PersistedRemoteURL: Sendable, Equatable {
    public let urlString: String
    public let displayTitle: String
    public let requiresReauthorization: Bool

    public init(urlString: String, displayTitle: String, requiresReauthorization: Bool) {
        self.urlString = urlString
        self.displayTitle = displayTitle
        self.requiresReauthorization = requiresReauthorization
    }
}

public enum NetworkURLValidator {
    private static let sensitivePathKeywords: Set<String> = [
        "token", "auth", "key", "secret", "sig", "signature", "session",
        "ticket", "bearer", "jwt", "apikey", "api_key", "access_token",
        "credential", "credentials"
    ]

    private static let mediaFilenameExtensions: Set<String> = [
        "mp4", "m4v", "mov", "mkv", "webm", "avi", "ts", "m2ts", "m3u8", "mpd", "m4a", "mp3", "aac", "wav", "flac", "ogg", "opus", "srt", "vtt", "ass"
    ]

    public static func validate(_ rawInput: String) -> Result<ValidatedStreamURL, NetworkStreamValidationError> {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(.emptyURL) }
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased() else {
            return .failure(.malformedURL)
        }

        switch scheme {
        case "http", "https", "rtsp":
            guard let host = components.host, !host.isEmpty,
                  let url = components.url else {
                return .failure(.malformedURL)
            }
            let ext = url.pathExtension.lowercased()
            let kind: NetworkStreamProtocol
            if ext == "m3u8" {
                kind = .hls
            } else if ext == "mpd" {
                kind = .dash
            } else if scheme == "rtsp" {
                kind = .rtsp
            } else if scheme == "https" {
                kind = .https
            } else {
                kind = .http
            }
            return .success(
                ValidatedStreamURL(
                    url: url,
                    protocolKind: kind,
                    sanitizedDisplayString: sanitize(components: components),
                    usesTLS: scheme == "https"
                )
            )
        case "file":
            guard let url = components.url, url.isFileURL else {
                return .failure(.malformedURL)
            }
            return .success(
                ValidatedStreamURL(
                    url: url,
                    protocolKind: .networkFolder,
                    sanitizedDisplayString: url.lastPathComponent,
                    usesTLS: false
                )
            )
        default:
            return .failure(.unsupportedScheme(scheme))
        }
    }

    public static func sanitize(_ url: URL) -> String {
        persistentRepresentation(for: url).displayTitle
    }

    public static func containsSensitiveCredentials(_ url: URL) -> Bool {
        guard !url.isFileURL,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return false
        }
        if components.user != nil || components.password != nil {
            return true
        }
        if let query = components.percentEncodedQuery, !query.isEmpty {
            return true
        }
        if let items = components.queryItems, !items.isEmpty {
            return true
        }
        if let fragment = components.percentEncodedFragment, !fragment.isEmpty {
            return true
        }
        return hasSensitivePathSegment(in: components.path)
    }

    public static func persistentSafeURLString(for url: URL) -> String {
        persistentRepresentation(for: url).urlString
    }

    public static func persistentRepresentation(for url: URL) -> PersistedRemoteURL {
        if url.isFileURL {
            return PersistedRemoteURL(
                urlString: url.standardizedFileURL.absoluteString,
                displayTitle: url.lastPathComponent,
                requiresReauthorization: false
            )
        }
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            let fallback = url.host ?? url.lastPathComponent
            return PersistedRemoteURL(urlString: fallback, displayTitle: fallback, requiresReauthorization: true)
        }
        let hadSensitive = containsSensitiveCredentials(url)
        let safe = sanitize(components: components)
        return PersistedRemoteURL(
            urlString: safe,
            displayTitle: safe,
            requiresReauthorization: hadSensitive
        )
    }

    public static func isNonReplayablePersistedURL(_ url: URL) -> Bool {
        guard !url.isFileURL else { return false }
        let s = url.absoluteString
        if s.contains("REDACTED") || s.contains("[redacted]") || s.contains("%5Bredacted%5D") {
            return true
        }
        let segments = url.pathComponents.map { $0.lowercased() }
        return segments.contains("redacted")
    }

    private static func sanitize(components: URLComponents) -> String {
        var copy = components
        copy.user = nil
        copy.password = nil
        copy.queryItems = nil
        copy.percentEncodedQuery = nil
        copy.fragment = nil
        copy.percentEncodedFragment = nil
        copy.path = redactSensitivePathSegments(in: components.path)
        return copy.string ?? (components.host ?? "stream")
    }

    private static func hasSensitivePathSegment(in path: String) -> Bool {
        let segments = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        for (idx, seg) in segments.enumerated() {
            if isSensitiveSegment(seg, previousSegment: idx > 0 ? segments[idx - 1] : nil) {
                return true
            }
        }
        return false
    }

    private static func redactSensitivePathSegments(in path: String) -> String {
        guard !path.isEmpty else { return path }
        let leadingSlash = path.hasPrefix("/") ? "/" : ""
        let trailingSlash = path.count > 1 && path.hasSuffix("/") ? "/" : ""
        let segments = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        var out: [String] = []
        out.reserveCapacity(segments.count)
        for (idx, seg) in segments.enumerated() {
            let prev = idx > 0 ? segments[idx - 1] : nil
            if isSensitiveSegment(seg, previousSegment: prev) {
                out.append("redacted")
            } else {
                out.append(seg)
            }
        }
        if out.isEmpty {
            return leadingSlash
        }
        return leadingSlash + out.joined(separator: "/") + trailingSlash
    }

    private static func isSensitiveSegment(_ segment: String, previousSegment: String?) -> Bool {
        let lower = segment.lowercased()
        if lower == "[redacted]" || lower == "redacted" {
            return true
        }
        if let prev = previousSegment?.lowercased(), sensitivePathKeywords.contains(prev) {
            return true
        }
        // JWT-like 3-part dot-separated token
        let dotParts = segment.split(separator: ".", omittingEmptySubsequences: false)
        if dotParts.count == 3, segment.count >= 20, dotParts.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") } }) {
            return true
        }
        // Opaque token-like path segments (e.g. long mixed-char secrets) without known media extensions
        let ext = (segment as NSString).pathExtension.lowercased()
        if !mediaFilenameExtensions.contains(ext), segment.count >= 24 {
            let hasLetter = segment.contains(where: { $0.isLetter })
            let hasDigit = segment.contains(where: { $0.isNumber })
            let isTokenChars = segment.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == "~") }
            if hasLetter && hasDigit && isTokenChars {
                return true
            }
        }
        return false
    }
}

public enum NetworkPlaybackStatus: Sendable, Equatable {
    case idle
    case connecting(attempt: Int)
    case buffering
    case streaming
    case reconnecting(attempt: Int, maxAttempts: Int)
    case failed(String)

    public var displayLabel: String? {
        switch self {
        case .idle, .streaming: nil
        case let .connecting(attempt): attempt > 1 ? "Connecting (Attempt \(attempt))…" : "Connecting…"
        case .buffering: "Buffering stream…"
        case let .reconnecting(attempt, max): "Reconnecting (\(attempt)/\(max))…"
        case let .failed(msg): msg
        }
    }

    public var isBusy: Bool {
        switch self {
        case .connecting, .buffering, .reconnecting: true
        case .idle, .streaming, .failed: false
        }
    }
}
