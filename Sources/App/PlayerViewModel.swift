import AppKit
import Combine
import Domain
import Foundation
import MediaServices
import Persistence
import Playback

@MainActor
public final class PlayerViewModel: ObservableObject {
    @Published public private(set) var state = PlaybackState()
    @Published public private(set) var capabilities = PlaybackCapabilities()
    @Published public private(set) var diagnostics = PlaybackDiagnostic()
    @Published public private(set) var auxiliaryInfo: AuxiliaryMediaInspection?
    @Published public var isDiagnosticsPresented = false
    @Published public var lastErrorBanner: String?

    private let engine: any PlaybackEngine
    private let database: AppDatabase?
    private var session: (any PlaybackSession)?
    private var activeSecurityAccess: SecurityScopedAccessSession?
    private var activeSubtitleAccessSessions: [SecurityScopedAccessSession] = []
    private var observationTasks: [Task<Void, Never>] = []
    private var isShutDown = false

    public init(engine: any PlaybackEngine, database: AppDatabase? = nil) {
        self.engine = engine
        self.database = database
    }

    public func ensureSessionStarted() async -> (any VideoRenderHost)? {
        if let session {
            return session.makeRenderHost()
        }
        do {
            let newSession = try await engine.makeSession()
            self.session = newSession
            startObserving(session: newSession)
            return newSession.makeRenderHost()
        } catch {
            lastErrorBanner = error.localizedDescription
            return nil
        }
    }

    public func openFile(url: URL) async {
        lastErrorBanner = nil
        _ = await ensureSessionStarted()
        guard let session else { return }

        activeSecurityAccess?.release()
        let access = SecurityScopedAccessSession(url: url)
        activeSecurityAccess = access
        let bookmark = access.makeBookmarkData()

        let descriptor = MediaDescriptor(url: url, title: url.lastPathComponent)
        do {
            try await session.load(media: descriptor)
            if let aux = await AVFoundationAuxiliaryInspector.inspectIfSupported(url: url) {
                auxiliaryInfo = aux
            } else {
                auxiliaryInfo = nil
            }
            let record = RecentMediaSessionRecord(
                urlString: url.absoluteString,
                title: descriptor.title,
                lastPositionSeconds: 0,
                durationSeconds: auxiliaryInfo?.durationSeconds ?? 0,
                lastOpenedAt: Date(),
                securityBookmarkData: bookmark
            )
            try? database?.upsertRecentSession(record)
        } catch {
            lastErrorBanner = error.localizedDescription
        }
    }

    public func loadExternalSubtitle(url: URL, selectImmediately: Bool = true) async {
        guard let session else { return }
        let subAccess = SecurityScopedAccessSession(url: url)
        activeSubtitleAccessSessions.append(subAccess)
        do {
            try await session.loadExternalSubtitle(url: url, selectImmediately: selectImmediately)
        } catch {
            lastErrorBanner = error.localizedDescription
        }
    }

    public func togglePlayPause() async {
        do { try await session?.togglePlayPause() } catch { lastErrorBanner = error.localizedDescription }
    }

    public func stopPlayback() async {
        do { try await session?.stop() } catch { lastErrorBanner = error.localizedDescription }
    }

    public func seek(to seconds: TimeInterval, mode: SeekMode = .exact) async {
        do { try await session?.seek(to: seconds, mode: mode) } catch { lastErrorBanner = error.localizedDescription }
    }

    public func seekBy(delta: TimeInterval) async {
        await seek(to: max(0, state.currentTime + delta), mode: .exact)
    }

    public func setVolume(_ value: Double) async {
        do { try await session?.setVolume(value) } catch { lastErrorBanner = error.localizedDescription }
    }

    public func toggleMute() async {
        do { try await session?.setMuted(!state.isMuted) } catch { lastErrorBanner = error.localizedDescription }
    }

    public func selectAudioTrack(_ id: TrackID?) async {
        do { try await session?.selectAudioTrack(id) } catch { lastErrorBanner = error.localizedDescription }
    }

    public func selectSubtitleTrack(_ id: TrackID?, slot: SubtitleSlot) async {
        do { try await session?.selectSubtitleTrack(id, slot: slot) } catch { lastErrorBanner = error.localizedDescription }
    }

    public func refreshDiagnostics() async {
        guard let session else { return }
        diagnostics = await session.currentDiagnostics()
    }

    public func captureRawScreenshot(to url: URL) async {
        do {
            try await session?.captureRawPNG(includeSubtitles: true, destination: url)
        } catch {
            lastErrorBanner = error.localizedDescription
        }
    }

    public func shutdown() async {
        guard !isShutDown else { return }
        isShutDown = true

        if let media = state.media {
            let record = RecentMediaSessionRecord(
                urlString: media.url.absoluteString,
                title: media.title,
                lastPositionSeconds: state.currentTime,
                durationSeconds: state.duration,
                lastOpenedAt: Date(),
                securityBookmarkData: activeSecurityAccess?.makeBookmarkData()
            )
            try? database?.upsertRecentSession(record)
        }

        observationTasks.forEach { $0.cancel() }
        observationTasks.removeAll()
        if let session {
            await session.shutdown()
            self.session = nil
        }
        activeSecurityAccess?.release()
        activeSecurityAccess = nil
        activeSubtitleAccessSessions.forEach { $0.release() }
        activeSubtitleAccessSessions.removeAll()
    }

    private func startObserving(session: any PlaybackSession) {
        observationTasks.forEach { $0.cancel() }
        observationTasks = [
            Task { [weak self] in
                for await newState in session.stateStream {
                    guard !Task.isCancelled else { break }
                    self?.state = newState
                    if case let .failed(err) = newState.status {
                        self?.lastErrorBanner = err.localizedDescription
                    }
                }
            },
            Task { [weak self] in
                for await newCaps in session.capabilitiesStream {
                    guard !Task.isCancelled else { break }
                    self?.capabilities = newCaps
                }
            },
            Task { [weak self] in
                for await event in session.eventStream {
                    guard !Task.isCancelled else { break }
                    if case let .error(err) = event {
                        self?.lastErrorBanner = err.localizedDescription
                    }
                }
            }
        ]
    }
}
