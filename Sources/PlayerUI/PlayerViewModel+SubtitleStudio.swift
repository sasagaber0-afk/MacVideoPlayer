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

    public func loadSubtitleStudioState(for url: URL? = nil) async {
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

        try? await session?.applySubtitleStyle(subtitleStyle)
        try? await session?.setSecondarySubtitlePosition(secondarySubtitlePosition)
    }

    public func updateSubtitleStyle(_ mutate: (inout SubtitleStyle) -> Void) {
        var next = subtitleStyle
        mutate(&next)
        subtitleStyle = next
        enqueueSubtitleStyle(next)
        schedulePersistSubtitleStyle()
    }

    private func enqueueSubtitleStyle(_ style: SubtitleStyle) {
        pendingSubtitleStyle = style
        guard !isSubtitleStylePumpRunning else { return }
        isSubtitleStylePumpRunning = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isSubtitleStylePumpRunning = false }
            while let next = self.pendingSubtitleStyle {
                self.pendingSubtitleStyle = nil
                try? await self.session?.applySubtitleStyle(next)
            }
        }
    }

    private func schedulePersistSubtitleStyle() {
        subtitleStylePersistTask?.cancel()
        subtitleStylePersistTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let self else { return }
            self.persistCurrentSubtitleStyle()
        }
    }

    func flushPendingStudioAndTrackPersistence() {
        flushVideoStudioPersistenceIfNeeded()
        flushAudioStudioPersistenceIfNeeded()
        if subtitleStylePersistTask != nil {
            subtitleStylePersistTask?.cancel()
            subtitleStylePersistTask = nil
            persistCurrentSubtitleStyle()
        }
        if volumePrefsPersistTask != nil {
            volumePrefsPersistTask?.cancel()
            volumePrefsPersistTask = nil
            try? database?.savePreferences(preferences)
        }
    }

    public func applySubtitlePreset(_ preset: SubtitlePreset) {
        activeSubtitlePresetID = preset.id
        subtitleStyle = preset.style
        Task {
            try? await session?.applySubtitleStyle(preset.style)
        }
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
        Task {
            try? await session?.applySubtitleStyle(profile)
            try? await session?.setSecondarySubtitlePosition(8)
        }
        showHUD(symbol: "arrow.counterclockwise", text: "Subtitle Style Reset")
    }

    public func saveCurrentStyleAsProfileDefault() {
        try? database?.saveProfileSubtitleStyle(subtitleStyle)
        showHUD(symbol: "person.crop.circle.badge.checkmark", text: "Saved as Default Profile Style")
    }

    public func setSecondarySubtitlePosition(_ percent: Int) {
        let clamped = max(0, min(100, percent))
        secondarySubtitlePosition = clamped
        Task {
            try? await session?.setSecondarySubtitlePosition(clamped)
        }
        persistCurrentSubtitleStyle()
    }

    private func persistCurrentSubtitleStyle() {
        if let key = currentMediaKey {
            try? database?.saveVideoSubtitleStyle(
                mediaKey: key,
                presetID: activeSubtitlePresetID,
                style: subtitleStyle,
                secondaryVerticalPos: secondarySubtitlePosition
            )
        } else {
            try? database?.saveProfileSubtitleStyle(subtitleStyle)
        }
    }
}
