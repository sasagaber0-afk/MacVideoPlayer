import AppKit
import Domain
import Foundation
import MediaServices
import Persistence
import Playback

/// Phase 3: audio / subtitle track management, sync delays, sidecar matching and per-media persistence.
extension PlayerViewModel {
    // MARK: - Presentation helpers

    /// One-line description of where the active primary subtitle comes from, for menus and HUD.
    public var subtitleSourceDescription: String? {
        guard let id = state.activePrimarySubtitleID,
              let track = state.subtitleTracks.first(where: { $0.id == id }) else { return nil }
        if track.isExternal {
            let name = track.externalURL?.lastPathComponent ?? track.menuTitle
            let kind = externalSubtitleSources[id]?.label ?? "Loaded file"
            return "\(kind): \(name)"
        }
        return "Embedded: \(track.menuTitle)"
    }

    var currentMediaKey: String? {
        state.media.map { NetworkURLValidator.persistentSafeURLString(for: $0.url) }
    }

    // MARK: - Per-media state lifecycle (called once per media load)

    func applyTrackState(for url: URL, generation: UInt64? = nil) async {
        guard let session else { return }
        let gen = generation ?? activeLoadGeneration
        guard gen == activeLoadGeneration, !isShutDown else { return }

        sidecarCandidates = []
        externalSubtitleSources = [:]
        activeExternalSubtitleID = nil
        trackNotice = nil
        let key = NetworkURLValidator.persistentSafeURLString(for: url)
        let size = Self.fileSize(of: url)
        trackDraft = MediaTrackPreference(mediaKey: key, fileSize: size)
        isTrackPrefsDirty = false

        guard await session.waitUntilMediaReady(timeout: 8),
              gen == activeLoadGeneration,
              !isShutDown else { return }
        await syncStateFromSession()
        guard gen == activeLoadGeneration, !isShutDown else { return }

        var stored = (try? database?.fetchTrackPreference(mediaKey: key)) ?? nil
        if let s = stored, let storedSize = s.fileSize, let size, storedSize != size {
            // Same path, different file contents: never apply stale choices to a replaced file.
            try? database?.deleteTrackPreference(mediaKey: key)
            stored = nil
            showHUD(symbol: "arrow.triangle.2.circlepath", text: "File changed — track settings reset")
        }
        if let stored {
            trackDraft = stored
            trackDraft?.fileSize = size
            await restore(stored, for: url, generation: gen)
            guard gen == activeLoadGeneration, !isShutDown else { return }
        }
        if stored == nil || stored?.subtitle == .engineDefault {
            await autoMatchSidecar(for: url, generation: gen)
            guard gen == activeLoadGeneration, !isShutDown else { return }
        }
        await loadSubtitleStudioState(for: url, generation: gen)
        guard gen == activeLoadGeneration, !isShutDown else { return }
        await syncStateFromSession()
    }

    private func restore(_ pref: MediaTrackPreference, for url: URL, generation gen: UInt64) async {
        guard let session, gen == activeLoadGeneration, !isShutDown else { return }
        var notes: [String] = []

        switch pref.audio {
        case .engineDefault: break
        case .off:
            try? await session.selectAudioTrack(nil, generation: gen)
        case let .track(fp):
            if let match = TrackMatcher.match(fp, in: state.audioTracks) {
                do { try await session.selectAudioTrack(match.track.id, generation: gen) } catch { notes.append("saved audio track could not be selected") }
            } else {
                notes.append("saved audio track not found")
            }
        }
        guard gen == activeLoadGeneration, !isShutDown else { return }

        switch pref.subtitle {
        case .engineDefault: break
        case .off:
            try? await session.selectSubtitleTrack(nil, slot: .primary, generation: gen)
        case let .embedded(fp):
            if let match = TrackMatcher.match(fp, in: state.subtitleTracks) {
                do { try await session.selectSubtitleTrack(match.track.id, slot: .primary, generation: gen) } catch { notes.append("saved subtitle track could not be selected") }
            } else {
                notes.append("saved subtitle track not found")
            }
        case let .external(ref):
            if let resolved = Self.resolveExternalSubtitle(ref) {
                activeSubtitleAccessSessions.append(SecurityScopedAccessSession(url: resolved))
                do {
                    let id = try await session.loadExternalSubtitle(url: resolved, selectImmediately: true, generation: gen)
                    guard gen == activeLoadGeneration, !isShutDown else { return }
                    activeExternalSubtitleID = id
                    externalSubtitleSources[id] = .restored
                } catch {
                    notes.append("saved subtitle file could not be loaded (\(resolved.lastPathComponent))")
                }
            } else {
                notes.append("saved subtitle file is missing (\((ref.path as NSString).lastPathComponent))")
            }
        }
        guard gen == activeLoadGeneration, !isShutDown else { return }

        if !pref.subtitlesEnabled { try? await session.setSubtitlesVisible(false, generation: gen) }
        if pref.audioDelay != 0 { try? await session.setAudioDelay(pref.audioDelay, generation: gen) }
        if pref.subtitleDelay != 0 { try? await session.setSubtitleDelay(pref.subtitleDelay, generation: gen) }
        guard gen == activeLoadGeneration, !isShutDown else { return }

        if notes.isEmpty {
            showHUD(symbol: "arrow.counterclockwise", text: "Restored saved audio & subtitle settings")
        } else {
            let text = "Using default tracks: " + notes.joined(separator: "; ")
            trackNotice = text
            showHUD(symbol: "exclamationmark.triangle", text: text)
        }
    }

    // MARK: - Sidecar auto-matching (one directory level, once per load)

    private func autoMatchSidecar(for url: URL, generation gen: UInt64) async {
        guard let session, url.isFileURL, gen == activeLoadGeneration, !isShutDown else { return }
        let dir = url.deletingLastPathComponent()
        let names: [String]
        do {
            names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        } catch {
            // Sandboxed builds may not be allowed to list the folder; the manual picker still works.
            return
        }
        guard gen == activeLoadGeneration, !isShutDown else { return }
        let found = SidecarSubtitleMatcher.candidates(mediaFileName: url.lastPathComponent, directory: dir, directoryFileNames: names)
        switch SidecarSubtitleMatcher.decide(found, preferredLanguages: sidecarPreferredLanguages) {
        case .none:
            return
        case let .unique(candidate):
            if state.subtitleTracks.contains(where: { !$0.isExternal }) {
                // The container already carries subtitles: offer the file, do not override them.
                sidecarCandidates = [candidate]
                trackNotice = "Subtitle file “\(candidate.displayName)” found. Choose it from the Subtitles menu."
                return
            }
            do {
                activeSubtitleAccessSessions.append(SecurityScopedAccessSession(url: candidate.url))
                let id = try await session.loadExternalSubtitle(url: candidate.url, selectImmediately: true, generation: gen)
                guard gen == activeLoadGeneration, !isShutDown else { return }
                activeExternalSubtitleID = id
                externalSubtitleSources[id] = .sidecarAuto
                showHUD(symbol: "captions.bubble.fill", text: "Auto-matched subtitle: \(candidate.displayName)")
            } catch {
                if gen == activeLoadGeneration {
                    sidecarCandidates = [candidate]
                    trackNotice = error.localizedDescription
                }
            }
        case let .ambiguous(list):
            sidecarCandidates = list
            trackNotice = "\(list.count) subtitle files found next to this video. Choose one from the Subtitles menu."
            showHUD(symbol: "captions.bubble", text: "\(list.count) subtitle files found — choose in Subtitles menu")
        }
    }

    public func loadSidecarCandidate(_ candidate: SidecarSubtitleCandidate) async {
        await loadExternalSubtitle(url: candidate.url, selectImmediately: true, kind: .sidecarChosen)
    }

    // MARK: - Audio tracks

    public func selectAudioTrack(_ id: TrackID?) async {
        guard let session else { return }
        let gen = activeLoadGeneration
        let before = state.currentTime
        do {
            try await session.selectAudioTrack(id, generation: gen)
            guard gen == activeLoadGeneration, !isShutDown else { return }
            await syncStateFromSession()
            guard gen == activeLoadGeneration, !isShutDown else { return }
            if let id, let track = state.audioTracks.first(where: { $0.id == id }) {
                trackDraft?.audio = .track(TrackFingerprint.make(for: track, among: state.audioTracks))
                showHUD(symbol: "waveform", text: track.menuTitle)
            } else {
                trackDraft?.audio = .off
                showHUD(symbol: "speaker.slash", text: "Audio Off")
            }
            persistTrackDraft()
            _ = before
        } catch {
            if gen == activeLoadGeneration {
                await syncStateFromSession()
                lastErrorBanner = error.localizedDescription
            }
        }
    }

    // MARK: - Subtitle tracks

    public func selectSubtitleTrack(_ id: TrackID?, slot: SubtitleSlot) async {
        guard let session else { return }
        let gen = activeLoadGeneration
        do {
            try await session.selectSubtitleTrack(id, slot: slot, generation: gen)
            guard gen == activeLoadGeneration, !isShutDown else { return }
            if slot == .primary, id != nil, !state.isSubtitlesVisible {
                try? await session.setSubtitlesVisible(true, generation: gen)
                guard gen == activeLoadGeneration, !isShutDown else { return }
                trackDraft?.subtitlesEnabled = true
            }
            await syncStateFromSession()
            guard gen == activeLoadGeneration, !isShutDown else { return }
            if slot == .primary {
                recordPrimarySubtitleChoice()
                persistTrackDraft()
                if let desc = subtitleSourceDescription {
                    showHUD(symbol: "captions.bubble.fill", text: desc)
                } else {
                    showHUD(symbol: "captions.bubble", text: "Subtitles Off")
                }
            }
        } catch {
            if gen == activeLoadGeneration {
                await syncStateFromSession()
                lastErrorBanner = error.localizedDescription
            }
        }
    }

    private func recordPrimarySubtitleChoice() {
        guard let id = state.activePrimarySubtitleID,
              let track = state.subtitleTracks.first(where: { $0.id == id }) else {
            trackDraft?.subtitle = .off
            return
        }
        if track.isExternal, let url = track.externalURL {
            let bookmark = SecurityScopedAccessSession(url: url).makeBookmarkData()
            trackDraft?.subtitle = .external(ExternalSubtitleRef(path: url.path, bookmark: bookmark))
        } else {
            trackDraft?.subtitle = .embedded(TrackFingerprint.make(for: track, among: state.subtitleTracks))
        }
    }

    public func toggleSubtitlesVisible() async {
        let gen = activeLoadGeneration
        let next = !state.isSubtitlesVisible
        do {
            try await session?.setSubtitlesVisible(next, generation: gen)
            guard gen == activeLoadGeneration, !isShutDown else { return }
            await syncStateFromSession()
            guard gen == activeLoadGeneration, !isShutDown else { return }
            trackDraft?.subtitlesEnabled = next
            persistTrackDraft()
            showHUD(symbol: next ? "captions.bubble.fill" : "captions.bubble", text: next ? "Subtitles On" : "Subtitles Off")
        } catch {
            if gen == activeLoadGeneration {
                lastErrorBanner = error.localizedDescription
            }
        }
    }

    // MARK: - External subtitles

    public func loadExternalSubtitle(url: URL, selectImmediately: Bool = true) async {
        await loadExternalSubtitle(url: url, selectImmediately: selectImmediately, kind: .externalFile)
    }

    func loadExternalSubtitle(url: URL, selectImmediately: Bool, kind: SubtitleSourceKind) async {
        guard let session else { return }
        let gen = activeLoadGeneration
        guard state.media != nil else {
            lastErrorBanner = "Open a video before loading a subtitle."
            return
        }
        let ext = url.pathExtension.lowercased()
        guard SidecarSubtitleMatcher.subtitleExtensions.contains(ext) else {
            lastErrorBanner = PlaybackError.subtitleLoadFailed("Unsupported subtitle format “.\(ext)”. Use SRT, VTT, ASS or SSA.").localizedDescription
            return
        }
        let access = SecurityScopedAccessSession(url: url)
        guard FileManager.default.fileExists(atPath: url.path) else {
            access.release()
            lastErrorBanner = PlaybackError.subtitleLoadFailed("File not found: \(url.lastPathComponent)").localizedDescription
            return
        }
        guard FileManager.default.isReadableFile(atPath: url.path) else {
            access.release()
            lastErrorBanner = PlaybackError.permissionDenied(url.lastPathComponent).localizedDescription
            return
        }
        do {
            let previous = activeExternalSubtitleID
            let newID = try await session.loadExternalSubtitle(url: url, selectImmediately: selectImmediately, generation: gen)
            guard gen == activeLoadGeneration, !isShutDown else {
                access.release()
                return
            }
            activeSubtitleAccessSessions.append(access)
            // Replace semantics: drop the previously loaded external file only after the new one succeeded.
            if let previous, previous != newID {
                try? await session.removeExternalSubtitle(previous, generation: gen)
                externalSubtitleSources[previous] = nil
            }
            activeExternalSubtitleID = newID
            externalSubtitleSources[newID] = kind
            sidecarCandidates.removeAll { $0.url.standardizedFileURL.path == url.standardizedFileURL.path }
            if selectImmediately, !state.isSubtitlesVisible {
                try? await session.setSubtitlesVisible(true, generation: gen)
                guard gen == activeLoadGeneration, !isShutDown else { return }
                trackDraft?.subtitlesEnabled = true
            }
            await syncStateFromSession()
            guard gen == activeLoadGeneration, !isShutDown else { return }
            if selectImmediately {
                trackDraft?.subtitle = .external(ExternalSubtitleRef(path: url.path, bookmark: access.makeBookmarkData()))
                persistTrackDraft()
            }
            showHUD(symbol: "captions.bubble.fill", text: url.lastPathComponent)
        } catch {
            access.release()
            if gen == activeLoadGeneration {
                await syncStateFromSession()
                lastErrorBanner = error.localizedDescription
            }
        }
    }

    /// Unloads the currently loaded external subtitle file (embedded tracks are not removable).
    public func unloadExternalSubtitle() async {
        guard let session, let id = activeExternalSubtitleID else { return }
        let gen = activeLoadGeneration
        do {
            try await session.removeExternalSubtitle(id, generation: gen)
            guard gen == activeLoadGeneration, !isShutDown else { return }
            externalSubtitleSources[id] = nil
            activeExternalSubtitleID = nil
            await syncStateFromSession()
            guard gen == activeLoadGeneration, !isShutDown else { return }
            // Pin the decision so the same sidecar is not silently re-attached next time.
            recordPrimarySubtitleChoice()
            persistTrackDraft()
            showHUD(symbol: "xmark.circle", text: "External subtitle unloaded")
        } catch {
            if gen == activeLoadGeneration {
                lastErrorBanner = error.localizedDescription
            }
        }
    }

    public var hasLoadedExternalSubtitle: Bool {
        guard let id = activeExternalSubtitleID else { return false }
        return state.subtitleTracks.contains { $0.id == id }
    }

    // MARK: - Delays

    public func setAudioDelay(_ seconds: TimeInterval) async {
        let gen = activeLoadGeneration
        do {
            try await session?.setAudioDelay(seconds, generation: gen)
            guard gen == activeLoadGeneration, !isShutDown else { return }
            await syncStateFromSession()
            guard gen == activeLoadGeneration, !isShutDown else { return }
            trackDraft?.audioDelay = state.audioDelay
            persistTrackDraft()
            showHUD(symbol: "waveform.badge.magnifyingglass", text: "Audio delay \(SyncDelay.format(state.audioDelay))")
        } catch {
            if gen == activeLoadGeneration {
                lastErrorBanner = error.localizedDescription
            }
        }
    }

    public func adjustAudioDelay(by delta: TimeInterval) async { await setAudioDelay(state.audioDelay + delta) }
    public func resetAudioDelay() async { await setAudioDelay(0) }

    public func setSubtitleDelay(_ seconds: TimeInterval) async {
        let gen = activeLoadGeneration
        do {
            try await session?.setSubtitleDelay(seconds, generation: gen)
            guard gen == activeLoadGeneration, !isShutDown else { return }
            await syncStateFromSession()
            guard gen == activeLoadGeneration, !isShutDown else { return }
            trackDraft?.subtitleDelay = state.subtitleDelay
            persistTrackDraft()
            showHUD(symbol: "captions.bubble", text: "Subtitle delay \(SyncDelay.format(state.subtitleDelay))")
        } catch {
            if gen == activeLoadGeneration {
                lastErrorBanner = error.localizedDescription
            }
        }
    }

    public func adjustSubtitleDelay(by delta: TimeInterval) async { await setSubtitleDelay(state.subtitleDelay + delta) }
    public func resetSubtitleDelay() async { await setSubtitleDelay(0) }

    // MARK: - Reset

    /// Clears this video's saved track choices and returns to the engine's default tracks, delays and subtitle visibility.
    public func resetTrackSettingsToDefault() async {
        guard let key = currentMediaKey else { return }
        let gen = activeLoadGeneration
        do {
            try await session?.restoreDefaultTrackSelection(generation: gen)
            guard gen == activeLoadGeneration, !isShutDown else { return }
            try database?.deleteTrackPreference(mediaKey: key)
            trackDraft = MediaTrackPreference(mediaKey: key, fileSize: Self.fileSize(of: state.media?.url))
            isTrackPrefsDirty = false
            await syncStateFromSession()
            showHUD(symbol: "arrow.counterclockwise", text: "Audio & subtitle settings reset")
        } catch {
            if gen == activeLoadGeneration {
                lastErrorBanner = error.localizedDescription
            }
        }
    }

    // MARK: - Persistence

    @discardableResult
    func persistTrackDraft() -> Bool {
        guard var draft = trackDraft else {
            isTrackPrefsDirty = false
            return true
        }
        draft.updatedAt = Date()
        trackDraft = draft
        do {
            guard let database else { throw PersistenceError.recordNotFound("Database unavailable") }
            try database.saveTrackPreference(draft)
            isTrackPrefsDirty = false
            return true
        } catch {
            isTrackPrefsDirty = true
            persistenceWarningBanner = "Track preferences save failed: \(error.localizedDescription)"
            return false
        }
    }

    static func fileSize(of url: URL?) -> Int64? {
        guard let url, url.isFileURL,
              let values = try? url.resourceValues(forKeys: [.fileSizeKey]), let size = values.fileSize else { return nil }
        return Int64(size)
    }

    static func resolveExternalSubtitle(_ ref: ExternalSubtitleRef) -> URL? {
        if let data = ref.bookmark {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stale),
               FileManager.default.fileExists(atPath: url.path) || url.startAccessingSecurityScopedResource() {
                if FileManager.default.fileExists(atPath: url.path) { return url }
            }
        }
        let direct = URL(fileURLWithPath: ref.path)
        return FileManager.default.fileExists(atPath: direct.path) ? direct : nil
    }
}
