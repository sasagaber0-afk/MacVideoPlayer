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

public struct LibraryScanResult: Sendable {
    public let presentFilePaths: Set<String>
    public let scannedFiles: Int
    public let wasCancelled: Bool

    public init(presentFilePaths: Set<String>, scannedFiles: Int, wasCancelled: Bool) {
        self.presentFilePaths = presentFilePaths
        self.scannedFiles = scannedFiles
        self.wasCancelled = wasCancelled
    }
}

public actor MediaLibraryScanner {
    public static let supportedVideoExtensions: Set<String> = [
        "mp4", "m4v", "mov", "mkv", "webm", "avi", "ts", "m2ts", "mpg", "mpeg", "flv", "wmv", "ogv"
    ]

    public init() {}

    public func scanFolder(
        url folderURL: URL,
        isRecursive: Bool = true,
        knownEntriesByPath: [String: (fileSize: Int64, modifiedAt: Date?)] = [:],
        batchSize: Int = 20,
        onBatch: @Sendable ([ScannedMediaCandidate], Int) async -> Void
    ) async throws -> LibraryScanResult {
        let fm = FileManager.default
        guard fm.fileExists(atPath: folderURL.path) else {
            return LibraryScanResult(presentFilePaths: [], scannedFiles: 0, wasCancelled: false)
        }

        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        let options: FileManager.DirectoryEnumerationOptions = isRecursive
            ? [.skipsHiddenFiles, .skipsPackageDescendants]
            : [.skipsHiddenFiles, .skipsSubdirectoryDescendants, .skipsPackageDescendants]

        guard let enumerator = fm.enumerator(
            at: folderURL,
            includingPropertiesForKeys: keys,
            options: options
        ) else {
            return LibraryScanResult(presentFilePaths: [], scannedFiles: 0, wasCancelled: false)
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
                return LibraryScanResult(presentFilePaths: presentPaths, scannedFiles: scannedCount, wasCancelled: true)
            }

            let ext = itemURL.pathExtension.lowercased()
            guard Self.supportedVideoExtensions.contains(ext) else { continue }
            let values = try? itemURL.resourceValues(forKeys: Set(keys))
            guard values?.isRegularFile == true else { continue }

            presentPaths.insert(itemURL.path)
            scannedCount += 1

            let fileSize = Int64(values?.fileSize ?? 0)
            let modDate = values?.contentModificationDate
            if let known = knownEntriesByPath[itemURL.path],
               known.fileSize == fileSize,
               known.modifiedAt == modDate {
                // Incremental skip: file unchanged since last scan
                continue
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
                // Skip unreadable file without aborting folder scan
                continue
            }
        }

        if !batch.isEmpty {
            await onBatch(batch, scannedCount)
        }

        return LibraryScanResult(
            presentFilePaths: presentPaths,
            scannedFiles: scannedCount,
            wasCancelled: Task.isCancelled
        )
    }
}
