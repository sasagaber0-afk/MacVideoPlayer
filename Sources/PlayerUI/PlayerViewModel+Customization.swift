import Domain
import Foundation
import Persistence

@MainActor
public extension PlayerViewModel {
    func applyPlaybackProfile(_ profile: PlaybackProfileRecord) async {
        // Profiles never overwrite per-video study data (notes, bookmarks, transcripts, resume positions).
        updatePreferences { prefs in
            prefs.activeProfileID = profile.id
            prefs.preferredPlaybackSpeed = profile.playbackSpeed
            prefs.preservePitch = profile.preservePitch
            prefs.appearance = profile.appearance
            prefs.accentColor = profile.accentColor
        }
        await setPlaybackRate(profile.playbackSpeed)
        await setPreservePitch(profile.preservePitch)
        setLayoutMode(profile.layoutMode)
        if profile.openStudyPanel != isStudyModePresented {
            toggleStudyMode()
        }
        if let subID = profile.subtitlePresetID,
           let subPreset = subtitlePresets.first(where: { $0.id == subID }) {
            applySubtitlePreset(subPreset)
        }
        if let vidID = profile.videoPresetID,
           let vidPreset = videoPresets.first(where: { $0.id == vidID }) {
            await applyVideoPreset(vidPreset)
        }
        if let audID = profile.audioPresetID,
           let audPreset = audioPresets.first(where: { $0.id == audID }) {
            await applyAudioPreset(audPreset)
        }
        showHUD(symbol: "person.crop.rectangle", text: "Profile: \(profile.name)")
    }

    @discardableResult
    func createCustomProfile(name: String) -> PlaybackProfileRecord? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let profile = PlaybackProfileRecord(
            name: trimmed,
            isBuiltIn: false,
            playbackSpeed: state.playbackRate,
            preservePitch: state.isPitchPreserved,
            subtitlePresetID: activeSubtitlePresetID,
            videoPresetID: activeVideoPresetID,
            audioPresetID: activeAudioPresetID,
            layoutMode: layoutMode,
            openStudyPanel: isStudyModePresented,
            appearance: preferences.appearance,
            accentColor: preferences.accentColor
        )
        do {
            try database?.savePlaybackProfile(profile)
            playbackProfiles = (try? database?.fetchPlaybackProfiles()) ?? playbackProfiles
            updatePreferences { $0.activeProfileID = profile.id }
            return profile
        } catch {
            persistenceWarningBanner = "Failed to save profile: \(error.localizedDescription)"
            return nil
        }
    }

    func updateCustomProfileFromCurrentSettings(_ profile: PlaybackProfileRecord) {
        guard !profile.isBuiltIn else { return }
        var updated = profile
        updated.playbackSpeed = state.playbackRate
        updated.preservePitch = state.isPitchPreserved
        updated.subtitlePresetID = activeSubtitlePresetID
        updated.videoPresetID = activeVideoPresetID
        updated.audioPresetID = activeAudioPresetID
        updated.layoutMode = layoutMode
        updated.openStudyPanel = isStudyModePresented
        updated.appearance = preferences.appearance
        updated.accentColor = preferences.accentColor
        updated.updatedAt = Date()
        do {
            try database?.savePlaybackProfile(updated)
            playbackProfiles = (try? database?.fetchPlaybackProfiles()) ?? playbackProfiles
            showHUD(symbol: "checkmark.circle", text: "Updated profile: \(updated.name)")
        } catch {
            persistenceWarningBanner = "Failed to update profile: \(error.localizedDescription)"
        }
    }

    @discardableResult
    func duplicateProfile(_ source: PlaybackProfileRecord) -> PlaybackProfileRecord? {
        let copy = PlaybackProfileRecord(
            name: "\(source.name) Copy",
            isBuiltIn: false,
            playbackSpeed: source.playbackSpeed,
            preservePitch: source.preservePitch,
            subtitlePresetID: source.subtitlePresetID,
            videoPresetID: source.videoPresetID,
            audioPresetID: source.audioPresetID,
            layoutMode: source.layoutMode,
            openStudyPanel: source.openStudyPanel,
            appearance: source.appearance,
            accentColor: source.accentColor
        )
        do {
            try database?.savePlaybackProfile(copy)
            playbackProfiles = (try? database?.fetchPlaybackProfiles()) ?? playbackProfiles
            return copy
        } catch {
            persistenceWarningBanner = "Failed to duplicate profile: \(error.localizedDescription)"
            return nil
        }
    }

    func deleteCustomProfile(_ profile: PlaybackProfileRecord) {
        guard !profile.isBuiltIn else { return }
        do {
            _ = try database?.deletePlaybackProfile(id: profile.id)
            if preferences.activeProfileID == profile.id {
                updatePreferences { $0.activeProfileID = nil }
            }
            playbackProfiles = (try? database?.fetchPlaybackProfiles()) ?? PlaybackProfileRecord.builtInProfiles
        } catch {
            persistenceWarningBanner = "Failed to delete profile: \(error.localizedDescription)"
        }
    }

    func restoreBuiltInProfiles() {
        do {
            try database?.restoreBuiltInPlaybackProfiles()
            playbackProfiles = (try? database?.fetchPlaybackProfiles()) ?? PlaybackProfileRecord.builtInProfiles
            showHUD(symbol: "arrow.counterclockwise", text: "Built-in profiles restored")
        } catch {
            persistenceWarningBanner = "Failed to restore built-in profiles: \(error.localizedDescription)"
        }
    }

    func setSleepTimer(_ option: SleepTimerOption) {
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
        sleepTimerOption = option

        guard let duration = option.durationSeconds else {
            sleepTimerRemainingSeconds = nil
            if option == .endOfCurrentItem {
                showHUD(symbol: "moon.zzz", text: "Sleep: End of video")
            }
            return
        }

        startSleepTimer(durationSeconds: duration, option: option)
    }

    func startSleepTimer(durationSeconds: TimeInterval, option: SleepTimerOption = .minutes15) {
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
        sleepTimerOption = option
        let total = max(0.05, durationSeconds)
        sleepTimerRemainingSeconds = total
        showHUD(symbol: "moon.zzz.fill", text: "Sleep Timer: \(option.displayTitle)")

        let tick = sleepTimerTickInterval
        sleepTimerTask = Task { @MainActor [weak self] in
            var remaining = total
            while remaining > 0, !Task.isCancelled {
                try? await Task.sleep(for: tick)
                guard let self, !Task.isCancelled else { return }
                remaining = max(0, remaining - 1)
                self.sleepTimerRemainingSeconds = remaining
            }
            guard let self, !Task.isCancelled else { return }
            await self.pause()
            self.sleepTimerOption = .off
            self.sleepTimerRemainingSeconds = nil
            self.showHUD(symbol: "moon.zzz.fill", text: "Sleep Timer expired — Paused")
        }
    }

    func loadMediaSkipRange(for mediaID: UUID) {
        activeSkipRange = try? database?.fetchMediaSkipRange(mediaItemID: mediaID)
        lastAutoSkippedSignature = nil
    }

    func clearMediaSkipRange() {
        activeSkipRange = nil
        lastAutoSkippedSignature = nil
    }

    func setManualIntroRange(start: TimeInterval, end: TimeInterval) {
        guard let mediaID = activeMediaItemID else { return }
        var current = activeSkipRange ?? MediaSkipRangeRecord(mediaItemID: mediaID)
        current.introStartSec = start
        current.introEndSec = end
        let validated = MediaSkipRangeRecord(
            mediaItemID: mediaID,
            introStartSec: current.introStartSec,
            introEndSec: current.introEndSec,
            outroStartSec: current.outroStartSec,
            outroEndSec: current.outroEndSec
        )
        do {
            try database?.saveMediaSkipRange(validated)
            activeSkipRange = validated
        } catch {
            persistenceWarningBanner = "Failed to save intro skip range: \(error.localizedDescription)"
        }
    }

    func setManualOutroRange(start: TimeInterval, end: TimeInterval) {
        guard let mediaID = activeMediaItemID else { return }
        let current = activeSkipRange ?? MediaSkipRangeRecord(mediaItemID: mediaID)
        let validated = MediaSkipRangeRecord(
            mediaItemID: mediaID,
            introStartSec: current.introStartSec,
            introEndSec: current.introEndSec,
            outroStartSec: start,
            outroEndSec: end
        )
        do {
            try database?.saveMediaSkipRange(validated)
            activeSkipRange = validated
        } catch {
            persistenceWarningBanner = "Failed to save outro skip range: \(error.localizedDescription)"
        }
    }

    func clearManualSkipRanges() {
        guard let mediaID = activeMediaItemID else { return }
        do {
            try database?.deleteMediaSkipRange(mediaItemID: mediaID)
            activeSkipRange = nil
            lastAutoSkippedSignature = nil
        } catch {
            persistenceWarningBanner = "Failed to clear skip ranges: \(error.localizedDescription)"
        }
    }

    func skipActiveIntroOrOutro() async {
        guard let target = activeSkipRange?.activeSkipTarget(at: state.currentTime) else { return }
        await seek(to: target.targetSec, mode: .exact)
        showHUD(symbol: "forward.end.fill", text: target.label)
    }

    func updateCustomShortcut(action: ShortcutAction, binding: CustomShortcutBinding) {
        updatePreferences { prefs in
            prefs.customShortcuts[action] = binding
        }
        shortcutConflicts = ShortcutConflictDetector.conflicts(in: preferences.customShortcuts)
    }

    func removeCustomShortcut(action: ShortcutAction) {
        updatePreferences { prefs in
            prefs.customShortcuts.removeValue(forKey: action)
        }
        shortcutConflicts = ShortcutConflictDetector.conflicts(in: preferences.customShortcuts)
    }

    func resetShortcutsToDefaults() {
        updatePreferences { prefs in
            prefs.customShortcuts.removeAll()
        }
        shortcutConflicts = []
        showHUD(symbol: "keyboard", text: "Shortcuts reset to defaults")
    }

    @discardableResult
    func handleCustomShortcut(key: String, modifiers: [String] = []) async -> Bool {
        guard !isTextEditingFocused else { return false }
        let incoming = CustomShortcutBinding(key: key, modifiers: modifiers).normalizedSignature
        let effective = ShortcutConflictDetector.effectiveBindings(custom: preferences.customShortcuts)

        guard let matchedAction = ShortcutAction.allCases.first(where: {
            effective[$0]?.normalizedSignature == incoming
        }) else {
            return false
        }

        switch matchedAction {
        case .playPause:
            await togglePlayPause()
        case .seekBackward:
            await seekBy(delta: -preferences.shortSeekInterval)
        case .seekForward:
            await seekBy(delta: preferences.shortSeekInterval)
        case .toggleMute:
            await toggleMute()
        case .toggleFullscreen:
            // Handled via NSWindow fullscreen action when attached, fallback HUD if headless
            showHUD(symbol: "arrow.up.left.and.arrow.down.right", text: "Toggle Fullscreen")
        case .toggleStudyMode:
            toggleStudyMode()
        case .toggleLibrary:
            toggleLibrary()
        case .toggleMiniPlayer:
            toggleMiniPlayer()
        case .openNetworkStream:
            isOpenURLSheetPresented = true
        case .skipIntroOutro:
            await skipActiveIntroOrOutro()
        }
        return true
    }

    func handleVideoSurfaceScroll(deltaY: Double) async {
        guard abs(deltaY) > 0.01, state.media != nil else { return }
        switch preferences.scrollWheelBehavior {
        case .disabled:
            return
        case .volume:
            let step = deltaY > 0 ? 0.04 : -0.04
            await setVolume(max(0, min(1, state.volume + step)))
        case .seek:
            let step = deltaY > 0 ? preferences.shortSeekInterval : -preferences.shortSeekInterval
            await seekBy(delta: step)
        }
    }
}
