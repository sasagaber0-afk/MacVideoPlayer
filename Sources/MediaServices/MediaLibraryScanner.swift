import Domain
import Foundation

public struct ScannedMediaCandidate: Sendable {
    public let url: URL
    public let sample: MediaFingerprintSample

    public init(url: URL, sample: MediaFingerprintSample) {
        self.url = url
        self.sample = sample
    }
}

public struct KnownLibraryScanEntry: Sendable {
    public let fileSize: Int64
    public let modifiedAt: Date?
    public let fileResourceIDHash: String?
    public let isAvailable: Bool

    public init(
        fileSize: Int64,
        modifiedAt: Date?,
        fileResourceIDHash: String? = nil,
        isAvailable: Bool = true
    ) {
        self.fileSize = fileSize
        self.modifiedAt = modifiedAt
        self.fileResourceIDHash = fileResourceIDHash
        self.isAvailable = isAvailable
    }
}

public struct LibraryScanResult: Sendable {
    public let presentFilePaths: Set<String>
    public let scannedFiles: Int
    public let wasCancelled: Bool
    public let enumerationCompleted: Bool

    public init(presentFilePaths: Set<String>, scannedFiles: Int, wasCancelled: Bool, enumerationCompleted: Bool) {
        self.presentFilePaths = presentFilePaths
        self.scannedFiles = scannedFiles
        self.wasCancelled = wasCancelled
        self.enumerationCompleted = enumerationCompleted
    }
}

public actor MediaLibraryScanner {
    public static let supportedVideoExtensions: Set<String> = [
        "mp4", "m4v", "mov", "mkv", "webm", "avi", "ts", "m2ts", "mpg", "mpeg", "flv", "wmv", "ogv"
    ]

    public static let supportedAudioExtensions: Set<String> = [
        "m4a", "mp3", "aac", "wav", "flac", "ogg", "opus", "caf", "aiff"
    ]

    public static let supportedMediaExtensions: Set<String> = supportedVideoExtensions.union(supportedAudioExtensions)

    public init() {}

    public func scanFolder(
        url folderURL: URL,
        isRecursive: Bool = true,
        knownEntriesByPath: [String: KnownLibraryScanEntry] = [:],
        batchSize: Int = 20,
        onBatch: @Sendable ([ScannedMediaCandidate], Int) async -> Void
    ) async throws -> LibraryScanResult {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: folderURL.path, isDirectory: &isDir),
              isDir.boolValue,
              fm.isReadableFile(atPath: folderURL.path) else {
            return LibraryScanResult(presentFilePaths: [], scannedFiles: 0, wasCancelled: false, enumerationCompleted: false)
        }

        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .fileSizeKey, .contentModificationDateKey, .fileResourceIdentifierKey]
        let options: FileManager.DirectoryEnumerationOptions = isRecursive
            ? [.skipsHiddenFiles, .skipsPackageDescendants]
            : [.skipsHiddenFiles, .skipsSubdirectoryDescendants, .skipsPackageDescendants]

        var hadEnumerationError = false
        guard let enumerator = fm.enumerator(
            at: folderURL,
            includingPropertiesForKeys: keys,
            options: options,
            errorHandler: { _, _ in
                hadEnumerationError = true
                return true
            }
        ) else {
            return LibraryScanResult(presentFilePaths: [], scannedFiles: 0, wasCancelled: false, enumerationCompleted: false)
        }

        var presentPaths: Set<String> = []
        var scannedCount = 0
        var batch: [ScannedMediaCandidate] = []
        batch.reserveCapacity(batchSize)

        while let itemURL = enumerator.nextObject() as? URL {
            if Task.isCancelled {
                if !batch.isEmpty {
                    await onBatch(batch, scannedCount)
                }
                return LibraryScanResult(presentFilePaths: presentPaths, scannedFiles: scannedCount, wasCancelled: true, enumerationCompleted: false)
            }

            let ext = itemURL.pathExtension.lowercased()
            guard Self.supportedMediaExtensions.contains(ext) else { continue }
            let values: URLResourceValues
            do {
                values = try itemURL.resourceValues(forKeys: Set(keys))
            } catch {
                hadEnumerationError = true
                continue
            }
            guard values.isRegularFile == true else { continue }

            presentPaths.insert(itemURL.path)
            scannedCount += 1

            if let fileSizeNum = values.fileSize,
               let modDate = values.contentModificationDate,
               let known = knownEntriesByPath[itemURL.path] ?? knownEntriesByPath[itemURL.resolvingSymlinksInPath().standardizedFileURL.path],
               known.isAvailable,
               let knownMod = known.modifiedAt,
               known.fileSize == Int64(fileSizeNum),
               abs(knownMod.timeIntervalSince(modDate)) < 0.001 {
                let currentResHash = values.fileResourceIdentifier.map { MediaFingerprintService.resourceIdentifierHash(for: $0) }
                if let knownHash = known.fileResourceIDHash, let currentResHash, knownHash == currentResHash {
                    // Incremental skip only when available, size/modDate match, and resource identifier matches.
                    continue
                }
            }

            do {
                let sample = try await MediaFingerprintService.sample(url: itemURL)
                batch.append(ScannedMediaCandidate(url: itemURL, sample: sample))
                if batch.count >= batchSize {
                    let flush = batch
                    batch.removeAll(keepingCapacity: true)
                    await onBatch(flush, scannedCount)
                }
            } catch {
                hadEnumerationError = true
                continue
            }
        }

        if !batch.isEmpty {
            await onBatch(batch, scannedCount)
        }

        let cancelled = Task.isCancelled
        return LibraryScanResult(
            presentFilePaths: presentPaths,
            scannedFiles: scannedCount,
            wasCancelled: cancelled,
            enumerationCompleted: !cancelled && !hadEnumerationError
        )
    }
}
