import Domain
import Foundation
import Persistence
import Playback

extension PlayerViewModel {
    public var isSubtitleStyleModifiedFromPreset: Bool {
        guard let presetID = activeSubtitlePresetID,
              let preset = subtitlePresets.first(where: { $0.id == presetID }) else {
            return false
        }
        return preset.style != subtitleStyle
    }

    public func loadSubtitleStudioState(for url: URL? = nil, generation: UInt64? = nil) async {
        let gen = generation ?? activeLoadGeneration
        guard gen == activeLoadGeneration, !isShutDown else { return }

        if let presets = try? database?.fetchSubtitlePresets(), !presets.isEmpty {
            subtitlePresets = presets
        } else {
            subtitlePresets = SubtitlePreset.builtInPresets
        }

        if let url,
           let saved = try? database?.fetchVideoSubtitleStyle(mediaKey: NetworkURLValidator.persistentSafeURLString(for: url)) {
            activeSubtitlePresetID = saved.presetID
            subtitleStyle = saved.style
            secondarySubtitlePosition = saved.secondaryVerticalPos
        } else if let profileStyle = try? database?.loadProfileSubtitleStyle() {
            activeSubtitlePresetID = nil
            subtitleStyle = profileStyle
        } else {
            activeSubtitlePresetID = nil
            subtitleStyle = SubtitleStyle()
        }

        guard gen == activeLoadGeneration, !isShutDown else { return }
        isSubtitleStyleDirty = false
        try? await session?.applySubtitleStyle(subtitleStyle, generation: gen)
        guard gen == activeLoadGeneration, !isShutDown else { return }
        try? await session?.setSecondarySubtitlePosition(secondarySubtitlePosition, generation: gen)
    }

    public func updateSubtitleStyle(_ mutate: (inout SubtitleStyle) -> Void) {
        var next = subtitleStyle
        mutate(&next)
        subtitleStyle = next
        enqueueSubtitleStyle(next)
        schedulePersistSubtitleStyle()
    }

    func enqueueSubtitleStyle(_ style: SubtitleStyle) {
        let gen = activeLoadGeneration
        pendingSubtitleStyle = (style, gen)
        guard !isSubtitleStylePumpRunning else { return }
        isSubtitleStylePumpRunning = true
        let myPumpID = UUID()
        activeSubtitleStylePumpID = myPumpID
        subtitleStylePumpTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.activeSubtitleStylePumpID == myPumpID {
                    self.isSubtitleStylePumpRunning = false
                    self.subtitleStylePumpTask = nil
                    self.activeSubtitleStylePumpID = nil
                }
            }
            while let next = self.pendingSubtitleStyle {
                self.pendingSubtitleStyle = nil
                guard self.activeSubtitleStylePumpID == myPumpID,
                      next.generation == self.activeLoadGeneration,
                      !self.isShutDown else { continue }
                try? await self.session?.applySubtitleStyle(next.style, generation: next.generation)
            }
        }
    }

    func enqueueSecondarySubtitlePosition(_ percent: Int) {
        let gen = activeLoadGeneration
        pendingSecondarySubtitlePosition = (percent, gen)
        guard !isSecondarySubtitlePositionPumpRunning else { return }
        isSecondarySubtitlePositionPumpRunning = true
        let myPumpID = UUID()
        activeSecondarySubtitlePositionPumpID = myPumpID
        secondarySubtitlePositionPumpTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.activeSecondarySubtitlePositionPumpID == myPumpID {
                    self.isSecondarySubtitlePositionPumpRunning = false
                    self.secondarySubtitlePositionPumpTask = nil
                    self.activeSecondarySubtitlePositionPumpID = nil
                }
            }
            while let next = self.pendingSecondarySubtitlePosition {
                self.pendingSecondarySubtitlePosition = nil
                guard self.activeSecondarySubtitlePositionPumpID == myPumpID,
                      next.generation == self.activeLoadGeneration,
                      !self.isShutDown else { continue }
                try? await self.session?.setSecondarySubtitlePosition(next.percent, generation: next.generation)
            }
        }
    }

    private func schedulePersistSubtitleStyle() {
        isSubtitleStyleDirty = true
        subtitleStylePersistTask?.cancel()
        subtitleStylePersistTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let self else { return }
            self.subtitleStylePersistTask = nil
            self.persistCurrentSubtitleStyle()
        }
    }

    @discardableResult
    func flushPendingStudioAndTrackPersistence() -> Bool {
        var allOK = true
        if !flushVideoStudioPersistenceIfNeeded() { allOK = false }
        if !flushAudioStudioPersistenceIfNeeded() { allOK = false }
        if isSubtitleStyleDirty || subtitleStylePersistTask != nil {
            subtitleStylePersistTask?.cancel()
            subtitleStylePersistTask = nil
            if !persistCurrentSubtitleStyle() { allOK = false }
        }
        if isVolumePrefsDirty || volumePrefsPersistTask != nil {
            volumePrefsPersistTask?.cancel()
            volumePrefsPersistTask = nil
            if !persistPreferences() { allOK = false }
        }
        if isStudyWorkspacePrefsDirty || studyPrefsSaveTask != nil {
            studyPrefsSaveTask?.cancel()
            studyPrefsSaveTask = nil
            if !persistStudyWorkspacePreferencesSynchronously() { allOK = false }
        }
        if isTrackPrefsDirty {
            if !persistTrackDraft() { allOK = false }
        }
        return allOK
    }

    public func applySubtitlePreset(_ preset: SubtitlePreset) {
        activeSubtitlePresetID = preset.id
        subtitleStyle = preset.style
        enqueueSubtitleStyle(preset.style)
        persistCurrentSubtitleStyle()
        showHUD(symbol: "textformat.size", text: "Preset: \(preset.name)")
    }

    public func saveCustomSubtitlePreset(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let preset = SubtitlePreset(name: trimmed, isBuiltIn: false, style: subtitleStyle)
        try? database?.saveCustomSubtitlePreset(preset)
        if let updated = try? database?.fetchSubtitlePresets() {
            subtitlePresets = updated
        }
        activeSubtitlePresetID = preset.id
        persistCurrentSubtitleStyle()
        showHUD(symbol: "bookmark.fill", text: "Saved Preset: \(trimmed)")
    }

    public func renameCustomSubtitlePreset(id: String, newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        try? database?.renameCustomSubtitlePreset(id: id, newName: trimmed)
        if let updated = try? database?.fetchSubtitlePresets() {
            subtitlePresets = updated
        }
    }

    public func deleteCustomSubtitlePreset(id: String) {
        try? database?.deleteCustomSubtitlePreset(id: id)
        if activeSubtitlePresetID == id {
            activeSubtitlePresetID = nil
        }
        if let updated = try? database?.fetchSubtitlePresets() {
            subtitlePresets = updated
        }
    }

    public func restoreBuiltInSubtitlePresets() {
        try? database?.restoreBuiltInSubtitlePresets()
        if let updated = try? database?.fetchSubtitlePresets() {
            subtitlePresets = updated
        }
        showHUD(symbol: "arrow.counterclockwise", text: "Built-in Presets Restored")
    }

    public func resetCurrentVideoSubtitleStyle() {
        if let key = currentMediaKey {
            try? database?.deleteVideoSubtitleStyle(mediaKey: key)
        }
        let profile = (try? database?.loadProfileSubtitleStyle()) ?? SubtitleStyle()
        activeSubtitlePresetID = nil
        subtitleStyle = profile
        secondarySubtitlePosition = 8
        isSubtitleStyleDirty = false
        enqueueSubtitleStyle(profile)
        enqueueSecondarySubtitlePosition(8)
        showHUD(symbol: "arrow.counterclockwise", text: "Subtitle Style Reset")
    }

    public func saveCurrentStyleAsProfileDefault() {
        do {
            try database?.saveProfileSubtitleStyle(subtitleStyle)
            showHUD(symbol: "person.crop.circle.badge.checkmark", text: "Saved as Default Profile Style")
        } catch {
            persistenceWarningBanner = "Failed to save default subtitle profile: \(error.localizedDescription)"
        }
    }

    public func setSecondarySubtitlePosition(_ percent: Int) {
        let clamped = max(0, min(100, percent))
        secondarySubtitlePosition = clamped
        enqueueSecondarySubtitlePosition(clamped)
        persistCurrentSubtitleStyle()
    }

    @discardableResult
    private func persistCurrentSubtitleStyle() -> Bool {
        do {
            guard let database else { throw PersistenceError.recordNotFound("Database unavailable") }
            if let key = currentMediaKey {
                try database.saveVideoSubtitleStyle(
                    mediaKey: key,
                    presetID: activeSubtitlePresetID,
                    style: subtitleStyle,
                    secondaryVerticalPos: secondarySubtitlePosition
                )
            } else {
                try database.saveProfileSubtitleStyle(subtitleStyle)
            }
            isSubtitleStyleDirty = false
            return true
        } catch {
            isSubtitleStyleDirty = true
            persistenceWarningBanner = "Subtitle style save failed: \(error.localizedDescription)"
            return false
        }
    }
}
