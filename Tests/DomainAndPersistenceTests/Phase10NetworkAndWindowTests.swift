import Domain
import Foundation
import XCTest

final class Phase10NetworkAndWindowTests: XCTestCase {
    func testNetworkURLValidatorProtocolsSanitizationAndRejections() {
        // HTTP & HTTPS
        if case let .success(http) = NetworkURLValidator.validate("http://127.0.0.1:8080/lecture.mp4") {
            XCTAssertEqual(http.protocolKind, .http)
            XCTAssertFalse(http.usesTLS)
        } else {
            XCTFail("Expected HTTP URL to validate")
        }

        if case let .success(https) = NetworkURLValidator.validate("https://user:secretpass@cdn.example.edu/video.mp4?token=xyz123&quality=hd") {
            XCTAssertEqual(https.protocolKind, .https)
            XCTAssertTrue(https.usesTLS)
            XCTAssertFalse(https.sanitizedDisplayString.contains("secretpass"))
            XCTAssertFalse(https.sanitizedDisplayString.contains("xyz123"))
            XCTAssertEqual(https.sanitizedDisplayString, "https://cdn.example.edu/video.mp4")
            XCTAssertTrue(NetworkURLValidator.persistentRepresentation(for: https.url).requiresReauthorization)
        } else {
            XCTFail("Expected HTTPS URL to validate")
        }

        // HLS, DASH, RTSP
        if case let .success(hls) = NetworkURLValidator.validate("https://stream.example.edu/live/index.m3u8") {
            XCTAssertEqual(hls.protocolKind, .hls)
            XCTAssertTrue(hls.usesTLS)
        } else {
            XCTFail("Expected HLS URL to validate")
        }

        if case let .success(dash) = NetworkURLValidator.validate("https://stream.example.edu/vod/manifest.mpd") {
            XCTAssertEqual(dash.protocolKind, .dash)
        } else {
            XCTFail("Expected DASH URL to validate")
        }

        if case let .success(rtsp) = NetworkURLValidator.validate("rtsp://cam.local:554/stream1") {
            XCTAssertEqual(rtsp.protocolKind, .rtsp)
            XCTAssertFalse(rtsp.usesTLS)
        } else {
            XCTFail("Expected RTSP URL to validate")
        }

        // Rejections
        XCTAssertEqual(NetworkURLValidator.validate("   "), .failure(.emptyURL))
        if case .failure(.unsupportedScheme) = NetworkURLValidator.validate("javascript:alert(1)") {} else {
            XCTFail("Expected javascript: scheme rejection")
        }
        if case .failure(.malformedURL) = NetworkURLValidator.validate("not a valid url") {} else {
            XCTFail("Expected malformed URL rejection")
        }
    }

    func testM3UPlaylistRemoteURLSupportPreservesDefaultLocalOnlyBehavior() {
        let m3u = """
        #EXTM3U
        #EXTINF:120,Remote HLS Lecture
        https://cdn.example.edu/lectures/01.m3u8
        #EXTINF:60,Local Clip
        local_clip.mp4
        """
        let baseDir = URL(fileURLWithPath: "/tmp")

        // Default preserves Phase 2 local-only parsing
        let localOnly = M3UPlaylistParser.parse(contents: m3u, baseDirectory: baseDir)
        XCTAssertEqual(localOnly.count, 1)
        XCTAssertTrue(localOnly[0].url.isFileURL)

        // Phase 10 includeRemoteURLs: true preserves validated remote URLs
        let withRemote = M3UPlaylistParser.parse(contents: m3u, baseDirectory: baseDir, includeRemoteURLs: true)
        XCTAssertEqual(withRemote.count, 2)
        XCTAssertEqual(withRemote[0].url.absoluteString, "https://cdn.example.edu/lectures/01.m3u8")
        XCTAssertEqual(withRemote[0].title, "Remote HLS Lecture")
    }

    func testWindowLayoutModeMiniPlayerAndNetworkStatus() {
        XCTAssertTrue(WindowLayoutMode.allCases.contains(.miniPlayer))
        XCTAssertEqual(WindowLayoutMode.miniPlayer.displayTitle, "Mini Player")
        XCTAssertTrue(NetworkPlaybackStatus.connecting(attempt: 1).isBusy)
        XCTAssertTrue(NetworkPlaybackStatus.reconnecting(attempt: 2, maxAttempts: 3).isBusy)
        XCTAssertFalse(NetworkPlaybackStatus.streaming.isBusy)
        XCTAssertFalse(NetworkPlaybackStatus.failed("Timeout").isBusy)
    }
}
