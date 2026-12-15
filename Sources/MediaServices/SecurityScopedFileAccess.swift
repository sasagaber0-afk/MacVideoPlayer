import Foundation

public final class SecurityScopedAccessSession: @unchecked Sendable {
    public let url: URL
    private let didStartScope: Bool
    private var released = false
    private let lock = NSLock()

    public init(url: URL) {
        self.url = url
        self.didStartScope = url.startAccessingSecurityScopedResource()
    }

    public func makeBookmarkData() -> Data? {
        try? url.bookmarkData(
            options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
    }

    public func release() {
        lock.withLock {
            guard !released else { return }
            released = true
            if didStartScope {
                url.stopAccessingSecurityScopedResource()
            }
        }
    }

    deinit {
        release()
    }
}
