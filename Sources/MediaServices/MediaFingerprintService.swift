import CryptoKit
import Domain
import Foundation

public enum MediaFingerprintError: Error, LocalizedError, Sendable {
    case unreadableFile(String)

    public var errorDescription: String? {
        switch self {
        case let .unreadableFile(path):
            return "Cannot inspect media file at \(path)."
        }
    }
}

/// Asynchronous lightweight content fingerprinter (head + middle + tail 64 KB chunks + exact byte size)
/// paired with macOS volume UUID and file resource identifier metadata.
public enum MediaFingerprintService {
    public static let chunkByteCount = 64 * 1024

    public static func sample(url: URL) async throws -> MediaFingerprintSample {
        try await Task.detached(priority: .utility) {
            try computeSyncSample(url: url)
        }.value
    }

    public static func resourceIdentifierHash(for resourceIdentifier: Any) -> String {
        if let archiveData = try? NSKeyedArchiver.archivedData(withRootObject: resourceIdentifier, requiringSecureCoding: false) {
            return sha256Hex(archiveData)
        }
        return sha256Hex(Data(String(describing: resourceIdentifier).utf8))
    }

    public static func computeSyncSample(url: URL) throws -> MediaFingerprintSample {
        let resolvedURL = url.resolvingSymlinksInPath().standardizedFileURL
        guard FileManager.default.isReadableFile(atPath: resolvedURL.path) else {
            throw MediaFingerprintError.unreadableFile(resolvedURL.path)
        }

        let keys: Set<URLResourceKey> = [
            .fileSizeKey,
            .contentModificationDateKey,
            .volumeUUIDStringKey,
            .fileResourceIdentifierKey
        ]
        let values = try resolvedURL.resourceValues(forKeys: keys)
        let attrs = try FileManager.default.attributesOfItem(atPath: resolvedURL.path)
        let size = Int64(values.fileSize ?? (attrs[.size] as? NSNumber)?.intValue ?? 0)
        let modDate = values.contentModificationDate ?? (attrs[.modificationDate] as? Date)
        let volumeUUID = values.volumeUUIDString

        var resourceIDHash: String?
        if let resID = values.fileResourceIdentifier {
            resourceIDHash = resourceIdentifierHash(for: resID)
        }

        let handle = try FileHandle(forReadingFrom: resolvedURL)
        defer { try? handle.close() }

        var hasher = SHA256()
        let chunk = chunkByteCount
        if size <= Int64(chunk * 3) {
            while let slice = try handle.read(upToCount: chunk), !slice.isEmpty {
                hasher.update(data: slice)
            }
        } else {
            // Head 64 KB
            try handle.seek(toOffset: 0)
            if let head = try handle.read(upToCount: chunk) {
                hasher.update(data: head)
            }
            // Middle 64 KB
            let midOffset = UInt64(max(0, (size / 2) - Int64(chunk / 2)))
            try handle.seek(toOffset: midOffset)
            if let mid = try handle.read(upToCount: chunk) {
                hasher.update(data: mid)
            }
            // Tail 64 KB
            let tailOffset = UInt64(max(0, size - Int64(chunk)))
            try handle.seek(toOffset: tailOffset)
            if let tail = try handle.read(upToCount: chunk) {
                hasher.update(data: tail)
            }
        }

        var bigEndianSize = size.bigEndian
        withUnsafeBytes(of: &bigEndianSize) { bytes in
            hasher.update(bufferPointer: bytes)
        }
        let digest = hasher.finalize()
        let hex = digest.map { String(format: "%02x", $0) }.joined()

        return MediaFingerprintSample(
            contentFingerprint: hex,
            fileSizeBytes: size,
            modifiedAt: modDate,
            volumeUUID: volumeUUID,
            fileResourceIDHash: resourceIDHash,
            resolvedStandardizedPath: resolvedURL.path
        )
    }

    public static func resolveSecurityBookmark(_ data: Data) -> (url: URL, isStale: Bool)? {
        var stale = false
        if let url = try? URL(
            resolvingBookmarkData: data,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        ) {
            return (url, stale)
        }
        if let url = try? URL(
            resolvingBookmarkData: data,
            options: [],
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        ) {
            return (url, stale)
        }
        return nil
    }

    private static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
