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

    public init() {}

    public func scanFolder(
        url folderURL: URL,
        isRecursive: Bool = true,
        knownEntriesByPath: [String: (fileSize: Int64, modifiedAt: Date?)] = [:],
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

        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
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
            guard Self.supportedVideoExtensions.contains(ext) else { continue }
            let values = try? itemURL.resourceValues(forKeys: Set(keys))
            guard values?.isRegularFile == true else { continue }

            presentPaths.insert(itemURL.path)
            scannedCount += 1

            let fileSize = Int64(values?.fileSize ?? 0)
            let modDate = values?.contentModificationDate
            if let modDate,
               let known = knownEntriesByPath[itemURL.path],
               let knownMod = known.modifiedAt,
               known.fileSize == fileSize,
               knownMod == modDate {
                // Incremental skip only when both size and non-nil modification timestamp match.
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
