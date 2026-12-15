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
        try? database?.savePlaybackProfile(profile)
        playbackProfiles = (try? database?.fetchPlaybackProfiles()) ?? playbackProfiles
        updatePreferences { $0.activeProfileID = profile.id }
        return profile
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
        try? database?.savePlaybackProfile(copy)
        playbackProfiles = (try? database?.fetchPlaybackProfiles()) ?? playbackProfiles
        return copy
    }

    func deleteCustomProfile(_ profile: PlaybackProfileRecord) {
        guard !profile.isBuiltIn else { return }
        _ = try? database?.deletePlaybackProfile(id: profile.id)
        if preferences.activeProfileID == profile.id {
            updatePreferences { $0.activeProfileID = nil }
        }
        playbackProfiles = (try? database?.fetchPlaybackProfiles()) ?? PlaybackProfileRecord.builtInProfiles
    }

    func restoreBuiltInProfiles() {
        try? database?.restoreBuiltInPlaybackProfiles()
        playbackProfiles = (try? database?.fetchPlaybackProfiles()) ?? PlaybackProfileRecord.builtInProfiles
        showHUD(symbol: "arrow.counterclockwise", text: "Built-in profiles restored")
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

        sleepTimerRemainingSeconds = duration
        showHUD(symbol: "moon.zzz.fill", text: "Sleep Timer: \(option.displayTitle)")

        sleepTimerTask = Task { @MainActor [weak self] in
            var remaining = duration
            while remaining > 0, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                remaining -= 1
                self.sleepTimerRemainingSeconds = max(0, remaining)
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
        try? database?.saveMediaSkipRange(validated)
        activeSkipRange = validated
    }

    func setManualOutroRange(start: TimeInterval, end: TimeInterval) {
        guard let mediaID = activeMediaItemID else { return }
        var current = activeSkipRange ?? MediaSkipRangeRecord(mediaItemID: mediaID)
        let validated = MediaSkipRangeRecord(
            mediaItemID: mediaID,
            introStartSec: current.introStartSec,
            introEndSec: current.introEndSec,
            outroStartSec: start,
            outroEndSec: end
        )
        try? database?.saveMediaSkipRange(validated)
        activeSkipRange = validated
    }

    func clearManualSkipRanges() {
        guard let mediaID = activeMediaItemID else { return }
        try? database?.deleteMediaSkipRange(mediaItemID: mediaID)
        activeSkipRange = nil
        lastAutoSkippedSignature = nil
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

    func resetShortcutsToDefaults() {
        updatePreferences { prefs in
            prefs.customShortcuts.removeAll()
        }
        shortcutConflicts = []
        showHUD(symbol: "keyboard", text: "Shortcuts reset to defaults")
    }
}
