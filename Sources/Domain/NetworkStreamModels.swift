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

public enum NetworkURLValidator {
    private static let sensitiveQueryKeys: Set<String> = [
        "token", "sig", "signature", "key", "auth", "password", "secret", "access_token", "apikey", "api_key"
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
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url.lastPathComponent
        }
        return sanitize(components: components)
    }

    public static func containsSensitiveCredentials(_ url: URL) -> Bool {
        guard !url.isFileURL,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return false
        }
        if components.user != nil || components.password != nil {
            return true
        }
        if let items = components.queryItems {
            return items.contains { sensitiveQueryKeys.contains($0.name.lowercased()) }
        }
        return false
    }

    public static func persistentSafeURLString(for url: URL) -> String {
        if url.isFileURL {
            return url.standardizedFileURL.absoluteString
        }
        return sanitize(url)
    }

    private static func sanitize(components: URLComponents) -> String {
        var copy = components
        copy.user = nil
        copy.password = nil
        if let items = copy.queryItems, !items.isEmpty {
            copy.queryItems = items.map { item in
                if sensitiveQueryKeys.contains(item.name.lowercased()) {
                    return URLQueryItem(name: item.name, value: "REDACTED")
                }
                return item
            }
        }
        return copy.string ?? (components.host ?? "stream")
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
