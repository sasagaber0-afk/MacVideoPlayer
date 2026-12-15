import AVFoundation
import CoreMedia
import Domain
import Foundation

public struct AuxiliaryMediaInspection: Sendable, Equatable {
    public let durationSeconds: TimeInterval
    public let width: Int?
    public let height: Int?
    public let isSupportedByAVFoundation: Bool

    public init(durationSeconds: TimeInterval, width: Int?, height: Int?, isSupportedByAVFoundation: Bool) {
        self.durationSeconds = durationSeconds
        self.width = width
        self.height = height
        self.isSupportedByAVFoundation = isSupportedByAVFoundation
    }
}

/// Uses AVFoundation strictly for native auxiliary metadata inspection
/// when the particular media container/codec is natively supported.
public enum AVFoundationAuxiliaryInspector {
    public static func inspectIfSupported(url: URL) async -> AuxiliaryMediaInspection? {
        let asset = AVURLAsset(url: url)
        do {
            let playable = try await asset.load(.isPlayable)
            guard playable else { return nil }
            let dur = try await asset.load(.duration)
            let seconds = CMTimeGetSeconds(dur)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            var width: Int?
            var height: Int?
            if let videoTrack = tracks.first {
                let size = try await videoTrack.load(.naturalSize)
                width = Int(size.width)
                height = Int(size.height)
            }
            return AuxiliaryMediaInspection(
                durationSeconds: seconds.isFinite ? seconds : 0,
                width: width,
                height: height,
                isSupportedByAVFoundation: true
            )
        } catch {
            return nil
        }
    }
}
