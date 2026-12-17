import AVFoundation
import AppKit
import CoreMedia
import CryptoKit
import Domain
import Foundation

public actor TimelineThumbnailService {
    public let cacheDirectory: URL
    public let policy: ThumbnailCachePolicy

    private struct MemoryCacheEntry {
        var data: Data
        var width: Int
        var height: Int
        var timestampSec: TimeInterval
        var lastAccessed: Date
    }

    private struct DiskEntryMeta {
        var url: URL
        var fileName: String
        var byteSize: Int64
        var modifiedAt: Date
    }

    private struct SendableGeneratorBox: @unchecked Sendable {
        let generator: AVAssetImageGenerator
    }

    private var memoryCache: [String: MemoryCacheEntry] = [:]
    private var activeMediaKey: String?
    private var playableCache: [URL: Bool] = [:]
    private var cachedGeneratorURL: URL?
    private var cachedGenerator: SendableGeneratorBox?
    private let activeGeneratorLock = NSLock()
    private nonisolated(unsafe) var activeInFlightGenerator: SendableGeneratorBox?

    public init(
        cacheDirectory: URL? = nil,
        policy: ThumbnailCachePolicy = .default
    ) {
        if let cacheDirectory {
            self.cacheDirectory = cacheDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.cacheDirectory = appSupport
                .appendingPathComponent("MacVideoPlayer", isDirectory: true)
                .appendingPathComponent("ThumbnailCache", isDirectory: true)
        }
        self.policy = policy
    }

    public static func makeCacheKey(
        mediaIdentityKey: String,
        contentFingerprint: String,
        fileSizeBytes: Int64,
        quantizedSec: TimeInterval
    ) -> String {
        let raw = "\(mediaIdentityKey)|\(contentFingerprint)|\(fileSizeBytes)|\(String(format: "%.3f", quantizedSec))"
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public func thumbnail(
        for url: URL,
        at timestampSec: TimeInterval,
        duration: TimeInterval,
        mediaIdentityKey: String,
        contentFingerprint: String,
        fileSizeBytes: Int64,
        exact: Bool = false
    ) async -> TimelineThumbnailResult {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return .unavailable("Media file is unavailable.")
        }

        let quantized = ThumbnailCachePolicy.quantize(timestamp: timestampSec, duration: duration)
        let key = Self.makeCacheKey(
            mediaIdentityKey: mediaIdentityKey,
            contentFingerprint: contentFingerprint,
            fileSizeBytes: fileSizeBytes,
            quantizedSec: quantized
        )

        if var hit = memoryCache[key] {
            hit.lastAccessed = Date()
            memoryCache[key] = hit
            return .image(hit.data, timestampSec: hit.timestampSec, width: hit.width, height: hit.height)
        }

        let diskFileURL = cacheDirectory.appendingPathComponent("\(key).jpg")
        if let data = try? Data(contentsOf: diskFileURL), !data.isEmpty {
            let (w, h) = Self.pixelDimensions(ofJPEGData: data)
            touchDiskFile(diskFileURL)
            storeInMemory(key: key, data: data, width: w, height: h, timestampSec: quantized)
            return .image(data, timestampSec: quantized, width: w, height: h)
        }

        let isPlayable: Bool
        if let cachedPlayable = playableCache[url] {
            isPlayable = cachedPlayable
        } else {
            let asset = AVURLAsset(url: url)
            do {
                let playable = try await asset.load(.isPlayable)
                let hasVideo = playable ? !(try await asset.loadTracks(withMediaType: .video)).isEmpty : false
                playableCache[url] = hasVideo
                isPlayable = hasVideo
            } catch {
                playableCache[url] = false
                isPlayable = false
            }
        }
        guard isPlayable else {
            return .unsupportedFormat("Container/codec not supported by native AVFoundation thumbnailer.")
        }

        try? Task.checkCancellation()

        if activeMediaKey != mediaIdentityKey {
            activeMediaKey = mediaIdentityKey
        }

        let generatorBox = reusableGenerator(for: url)
        activeGeneratorLock.withLock {
            activeInFlightGenerator = generatorBox
        }
        defer {
            activeGeneratorLock.withLock {
                if activeInFlightGenerator?.generator === generatorBox.generator {
                    activeInFlightGenerator = nil
                }
            }
        }

        do {
            let (cgImage, resolvedSec) = try await Self.extractImageOffActor(
                generatorBox: generatorBox,
                quantizedSec: quantized,
                maxImageWidth: policy.maxImageWidth,
                exact: exact
            )
            try Task.checkCancellation()
            guard let jpegData = Self.encodeJPEG(cgImage: cgImage, quality: policy.jpegQuality) else {
                return .unavailable("Failed to encode thumbnail.")
            }
            let width = cgImage.width
            let height = cgImage.height

            ensureCacheDirectory()
            try? jpegData.write(to: diskFileURL, options: .atomic)
            storeInMemory(key: key, data: jpegData, width: width, height: height, timestampSec: resolvedSec)
            enforceDiskLimitIfNeeded()

            return .image(jpegData, timestampSec: resolvedSec, width: width, height: height)
        } catch is CancellationError {
            return .unavailable("Cancelled")
        } catch {
            return .unavailable(error.localizedDescription)
        }
    }

    public func extractPosterThumbnail(
        for url: URL,
        duration: TimeInterval,
        mediaIdentityKey: String,
        contentFingerprint: String,
        fileSizeBytes: Int64
    ) async -> TimelineThumbnailResult {
        let posterSec = duration > 10 ? duration * 0.10 : min(1.0, max(0, duration * 0.25))
        return await thumbnail(
            for: url,
            at: posterSec,
            duration: duration,
            mediaIdentityKey: mediaIdentityKey,
            contentFingerprint: contentFingerprint,
            fileSizeBytes: fileSizeBytes,
            exact: false
        )
    }

    public nonisolated func cancelActiveGenerationNonisolated() {
        let box = activeGeneratorLock.withLock { activeInFlightGenerator }
        box?.generator.cancelAllCGImageGeneration()
    }

    public func cancelPendingExtractions() {
        activeMediaKey = nil
        cancelActiveGenerationNonisolated()
    }

    private func reusableGenerator(for url: URL) -> SendableGeneratorBox {
        if cachedGeneratorURL == url, let cachedGenerator {
            return cachedGenerator
        }
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: policy.maxImageWidth, height: policy.maxImageWidth)
        let box = SendableGeneratorBox(generator: generator)
        cachedGeneratorURL = url
        cachedGenerator = box
        return box
    }

    public func cachedMemoryThumbnail(
        mediaIdentityKey: String,
        contentFingerprint: String,
        fileSizeBytes: Int64,
        at timestampSec: TimeInterval,
        duration: TimeInterval
    ) -> TimelineThumbnailResult? {
        let quantized = ThumbnailCachePolicy.quantize(timestamp: timestampSec, duration: duration)
        let key = Self.makeCacheKey(
            mediaIdentityKey: mediaIdentityKey,
            contentFingerprint: contentFingerprint,
            fileSizeBytes: fileSizeBytes,
            quantizedSec: quantized
        )
        guard var hit = memoryCache[key] else { return nil }
        hit.lastAccessed = Date()
        memoryCache[key] = hit
        return .image(hit.data, timestampSec: hit.timestampSec, width: hit.width, height: hit.height)
    }

    nonisolated private static func extractImageOffActor(
        generatorBox: SendableGeneratorBox,
        quantizedSec: TimeInterval,
        maxImageWidth: Int,
        exact: Bool
    ) async throws -> (CGImage, TimeInterval) {
        try await Task.detached(priority: .utility) {
            try Task.checkCancellation()
            let generator = generatorBox.generator
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: maxImageWidth, height: maxImageWidth)
            if exact {
                generator.requestedTimeToleranceBefore = .zero
                generator.requestedTimeToleranceAfter = .zero
            } else {
                let tol = CMTime(seconds: 0.25, preferredTimescale: 600)
                generator.requestedTimeToleranceBefore = tol
                generator.requestedTimeToleranceAfter = tol
            }
            let targetTime = CMTime(seconds: quantizedSec, preferredTimescale: 600)
            let (cgImage, actualTime) = try await generator.image(at: targetTime)
            try Task.checkCancellation()
            let actualSec = CMTimeGetSeconds(actualTime)
            let resolvedSec = actualSec.isFinite ? max(0, actualSec) : quantizedSec
            return (cgImage, resolvedSec)
        }.value
    }

    public func invalidateCache(forMediaIdentityKey mediaIdentityKey: String, knownFileNames: [String] = []) {
        if activeMediaKey == mediaIdentityKey {
            cancelPendingExtractions()
            activeMediaKey = nil
        }
        memoryCache.removeAll()
        for name in knownFileNames {
            let fileURL = cacheDirectory.appendingPathComponent(name)
            try? FileManager.default.removeItem(at: fileURL)
        }
    }

    @discardableResult
    public func clearAllCache() -> ThumbnailCacheStats {
        cancelPendingExtractions()
        memoryCache.removeAll()
        if FileManager.default.fileExists(atPath: cacheDirectory.path) {
            let files = (try? FileManager.default.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: nil)) ?? []
            for file in files {
                try? FileManager.default.removeItem(at: file)
            }
        }
        return cacheStats()
    }

    public func cacheStats() -> ThumbnailCacheStats {
        let metas = scanDiskEntries()
        let total = metas.reduce(Int64(0)) { $0 + $1.byteSize }
        return ThumbnailCacheStats(entryCount: metas.count, totalBytes: total)
    }

    private func storeInMemory(key: String, data: Data, width: Int, height: Int, timestampSec: TimeInterval) {
        memoryCache[key] = MemoryCacheEntry(
            data: data,
            width: width,
            height: height,
            timestampSec: timestampSec,
            lastAccessed: Date()
        )
        if memoryCache.count > policy.maxMemoryEntries {
            let overflow = memoryCache.count - policy.maxMemoryEntries
            let oldestKeys = memoryCache
                .sorted { $0.value.lastAccessed < $1.value.lastAccessed }
                .prefix(overflow)
                .map(\.key)
            for k in oldestKeys {
                memoryCache.removeValue(forKey: k)
            }
        }
    }

    private func ensureCacheDirectory() {
        if !FileManager.default.fileExists(atPath: cacheDirectory.path) {
            try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        }
    }

    private func touchDiskFile(_ url: URL) {
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
    }

    private func scanDiskEntries() -> [DiskEntryMeta] {
        guard FileManager.default.fileExists(atPath: cacheDirectory.path),
              let urls = try? FileManager.default.contentsOfDirectory(
                at: cacheDirectory,
                includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
                options: [.skipsHiddenFiles]
              ) else {
            return []
        }
        var items: [DiskEntryMeta] = []
        items.reserveCapacity(urls.count)
        for url in urls where url.pathExtension.lowercased() == "jpg" {
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let bytes = Int64(values?.fileSize ?? 0)
            let mod = values?.contentModificationDate ?? Date.distantPast
            items.append(DiskEntryMeta(url: url, fileName: url.lastPathComponent, byteSize: bytes, modifiedAt: mod))
        }
        return items
    }

    private func enforceDiskLimitIfNeeded() {
        var metas = scanDiskEntries()
        var totalBytes = metas.reduce(Int64(0)) { $0 + $1.byteSize }
        guard totalBytes > policy.maxDiskBytes else { return }

        metas.sort { $0.modifiedAt < $1.modifiedAt }
        for meta in metas {
            if totalBytes <= policy.maxDiskBytes { break }
            if (try? FileManager.default.removeItem(at: meta.url)) != nil {
                totalBytes -= meta.byteSize
                let key = meta.url.deletingPathExtension().lastPathComponent
                memoryCache.removeValue(forKey: key)
            }
        }
    }

    private static func encodeJPEG(cgImage: CGImage, quality: Double) -> Data? {
        let rep = NSBitmapImageRep(cgImage: cgImage)
        return rep.representation(using: .jpeg, properties: [.compressionFactor: quality])
    }

    private static func pixelDimensions(ofJPEGData data: Data) -> (Int, Int) {
        guard let rep = NSBitmapImageRep(data: data) else { return (0, 0) }
        return (rep.pixelsWide, rep.pixelsHigh)
    }
}
