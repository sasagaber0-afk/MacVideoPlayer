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
            applyVideoPreset(vidPreset)
        }
        if let audID = profile.audioPresetID,
           let audPreset = audioPresets.first(where: { $0.id == audID }) {
            applyAudioPreset(audPreset)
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

    func effectiveBinding(for action: ShortcutAction) -> CustomShortcutBinding {
        preferences.customShortcuts[action] ?? action.defaultBinding
    }

    func shortcutTooltip(_ base: String, for action: ShortcutAction) -> String {
        guard preferences.showShortcutHintsInTooltips else { return base }
        let binding = effectiveBinding(for: action)
        guard !binding.isUnassigned else { return base }
        return "\(base) (\(binding.displayLabel))"
    }

    func updateCustomShortcut(action: ShortcutAction, binding: CustomShortcutBinding) {
        updatePreferences { prefs in
            prefs.customShortcuts[action] = binding
        }
        shortcutConflicts = ShortcutConflictDetector.conflicts(in: preferences.customShortcuts)
    }

    func clearCustomShortcut(action: ShortcutAction) {
        updatePreferences { prefs in
            prefs.customShortcuts[action] = .unassigned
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

    func toggleShortcutsGuide() {
        isShortcutsPresented.toggle()
    }

    func setFloatingToolboxLayout(_ layout: FloatingToolboxLayout) {
        updatePreferences { prefs in
            prefs.floatingToolboxLayout = layout
        }
    }

    func resetFloatingToolboxLayout() {
        updatePreferences { prefs in
            prefs.floatingToolboxLayout = .default
        }
        showHUD(symbol: "dock.rectangle", text: "Playback Controls Docked & Reset")
    }

    func dockFloatingToolboxToBottom() {
        updatePreferences { prefs in
            prefs.floatingToolboxLayout.isDocked = true
            prefs.floatingToolboxLayout.normalizedCenterX = 0.5
            prefs.floatingToolboxLayout.normalizedCenterY = 0.90
        }
        showHUD(symbol: "dock.arrow.down.rectangle", text: "Controls Docked to Bottom")
    }

    func toggleFloatingToolboxLock() {
        let nextLocked = !preferences.floatingToolboxLayout.isLocked
        updatePreferences { prefs in
            prefs.floatingToolboxLayout.isLocked = nextLocked
        }
        showHUD(symbol: nextLocked ? "lock.fill" : "lock.open", text: nextLocked ? "Controls Position Locked" : "Controls Position Unlocked")
    }

    func resolveShortcutAction(key: String, modifiers: [String] = []) -> ShortcutAction? {
        let incoming = CustomShortcutBinding(key: key, modifiers: modifiers).normalizedSignature
        guard !incoming.isEmpty else { return nil }
        let effective = ShortcutConflictDetector.effectiveBindings(custom: preferences.customShortcuts)
        return ShortcutAction.allCases.first { effective[$0]?.normalizedSignature == incoming }
    }

    @discardableResult
    func handleCustomShortcut(key: String, modifiers: [String] = []) async -> Bool {
        guard !isTextEditingFocused, !isRecordingShortcut else { return false }
        guard let matchedAction = resolveShortcutAction(key: key, modifiers: modifiers) else {
            return false
        }
        return await executeShortcutAction(matchedAction)
    }

    @discardableResult
    func executeShortcutAction(
        _ matchedAction: ShortcutAction,
        toggleFullscreen: (() -> Void)? = nil,
        onImportTranscript: (() -> Void)? = nil,
        onLoadExternalSubtitle: (() -> Void)? = nil
    ) async -> Bool {
        switch matchedAction {
        case .playPause:
            await togglePlayPause()
        case .stopPlayback:
            await stopPlayback()
        case .seekBackward:
            await seekShort(forward: false)
        case .seekForward:
            await seekShort(forward: true)
        case .seekBackwardLong:
            await seekLong(forward: false)
        case .seekForwardLong:
            await seekLong(forward: true)
        case .previousMedia:
            await previousItem()
        case .nextMedia:
            await nextItem(manual: true)
        case .stepFrameBackward:
            await stepFrameBackward()
        case .stepFrameForward:
            await stepFrameForward()
        case .volumeUp:
            await adjustVolume(delta: 0.05)
        case .volumeDown:
            await adjustVolume(delta: -0.05)
        case .toggleMute:
            await toggleMute()
        case .speedIncrease:
            await stepPlaybackRate(delta: PlaybackSpeedPreset.fineStep)
        case .speedDecrease:
            await stepPlaybackRate(delta: -PlaybackSpeedPreset.fineStep)
        case .speedReset:
            await setPlaybackRate(1.0)
        case .cycleABLoop:
            await cycleABLoop()
        case .clearABLoop:
            await clearABLoop()
        case .skipIntroOutro:
            await skipActiveIntroOrOutro()
        case .toggleStudyMode:
            toggleStudyMode()
        case .showStudyNotes:
            if !isStudyModePresented { toggleInspector(.study) }
            setStudyWorkspacePreferences { $0.selectedTabRaw = "Notes" }
        case .showStudyTranscript:
            if !isStudyModePresented { toggleInspector(.study) }
            setStudyWorkspacePreferences { $0.selectedTabRaw = "Transcript" }
        case .showStudyBookmarks:
            if !isStudyModePresented { toggleInspector(.study) }
            setStudyWorkspacePreferences { $0.selectedTabRaw = "Bookmarks" }
        case .showStudyChapters:
            if !isStudyModePresented { toggleInspector(.study) }
            setStudyWorkspacePreferences { $0.selectedTabRaw = "Chapters" }
        case .showStudyQuestionsCards:
            if !isStudyModePresented { toggleInspector(.study) }
            setStudyWorkspacePreferences { $0.selectedTabRaw = "Q & Cards" }
        case .showStudyReviewQueue:
            if !isStudyModePresented { toggleInspector(.study) }
            setStudyWorkspacePreferences { $0.selectedTabRaw = "Review" }
        case .showStudyNotebook:
            showNotebookInSidebar()
        case .toggleNotebookFullWindow:
            toggleNotebookFullWindow()
        case .toggleSyncDelay:
            isDelayPopoverPresented.toggle()
        case .quickBookmark:
            _ = addQuickBookmark()
            if !isStudyModePresented { toggleInspector(.study) }
            setStudyWorkspacePreferences { $0.selectedTabRaw = "Bookmarks" }
        case .newTimestampedNote:
            prepareQuickNoteDraft()
            if !isStudyModePresented { toggleInspector(.study) }
            setStudyWorkspacePreferences { $0.selectedTabRaw = "Notes" }
        case .addUserChapter:
            _ = addUserChapter(title: "")
            if !isStudyModePresented { toggleInspector(.study) }
            setStudyWorkspacePreferences { $0.selectedTabRaw = "Chapters" }
        case .addQuestionMarker:
            _ = addQuestionMarker(
                promptText: "Question @ \(TimecodeFormatter.format(state.currentTime))",
                answerText: "",
                kind: .question
            )
            if !isStudyModePresented { toggleInspector(.study) }
            setStudyWorkspacePreferences { $0.selectedTabRaw = "Q & Cards" }
        case .createFlashcard:
            _ = addFlashcard(
                frontText: "Flashcard @ \(TimecodeFormatter.format(state.currentTime))",
                backText: ""
            )
            if !isStudyModePresented { toggleInspector(.study) }
            setStudyWorkspacePreferences { $0.selectedTabRaw = "Q & Cards" }
        case .repeatTranscriptSegment:
            if let segID = selectedTranscriptSegmentID ?? activeTranscriptSegmentID,
               let seg = transcriptSegments.first(where: { $0.id == segID }) {
                await toggleRepeatTranscriptSegment(seg)
            }
        case .openBlindReview:
            openBlindReview()
        case .toggleStudyTimer:
            if isStudyTimerRunning {
                pauseStudySession()
            } else {
                startOrResumeStudySession()
            }
        case .importTranscript:
            onImportTranscript?()
        case .previousTimelineMarker:
            await jumpToPreviousTimelineMarker()
        case .nextTimelineMarker:
            await jumpToNextTimelineMarker()
        case .timelineZoomIn:
            zoomTimelineIn()
        case .timelineZoomOut:
            zoomTimelineOut()
        case .resetTimelineZoom:
            resetTimelineZoom()
        case .zoomIn:
            zoomIn()
        case .zoomOut:
            zoomOut()
        case .panLeft:
            panBy(deltaNormalized: (-0.06, 0))
        case .panRight:
            panBy(deltaNormalized: (0.06, 0))
        case .panUp:
            panBy(deltaNormalized: (0, -0.06))
        case .panDown:
            panBy(deltaNormalized: (0, 0.06))
        case .resetZoomAndPan:
            resetZoomAndPan()
        case .fitToWindow:
            setZoomMode(.fit)
        case .toggleFillWindow:
            setZoomMode(videoStudioState.transform.zoom.mode == .fill ? .fit : .fill)
        case .zoomOriginal100:
            setZoomMode(.original)
        case .rotateClockwise:
            rotateClockwise()
        case .toggleVideoStudio:
            toggleInspector(.video)
        case .captureScreenshot:
            _ = await captureUserScreenshot()
        case .toggleAudioStudio:
            toggleInspector(.audio)
        case .toggleSubtitles:
            await toggleSubtitlesVisible()
        case .toggleSubtitleStudio:
            toggleInspector(.subtitle)
        case .loadExternalSubtitle:
            onLoadExternalSubtitle?()
        case .toggleLibrary:
            toggleLibrary()
        case .openNetworkStream:
            isOpenURLSheetPresented = true
        case .toggleQueue:
            toggleInspector(.queue)
        case .toggleTheaterMode:
            toggleTheaterMode()
        case .toggleMinimalMode:
            toggleMinimalMode()
        case .toggleSidebarInspector:
            toggleSidebarInspector()
        case .restoreStandardLayout:
            restoreStandardLayout()
        case .toggleFullscreen:
            if let toggleFullscreen {
                toggleFullscreen()
            } else {
                showHUD(symbol: "arrow.up.left.and.arrow.down.right", text: "Toggle Fullscreen")
            }
        case .toggleMiniPlayer:
            toggleMiniPlayer()
        case .toggleControlsVisibility:
            toggleControlsVisibility()
        case .resetToolboxPosition:
            resetFloatingToolboxLayout()
        case .toggleShortcutsGuide:
            toggleShortcutsGuide()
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
