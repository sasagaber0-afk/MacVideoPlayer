import Domain
import Foundation
import Persistence
import Playback

extension PlayerViewModel {
    public var isAudioProcessingModifiedFromPreset: Bool {
        guard let presetID = activeAudioPresetID,
              let preset = audioPresets.first(where: { $0.id == presetID }) else {
            return false
        }
        return preset.state != audioProcessingState
    }

    public func loadAudioStudioState(for url: URL? = nil, generation: UInt64? = nil) async {
        let gen = generation ?? activeLoadGeneration
        guard gen == activeLoadGeneration, !isShutDown else { return }

        if audioPresets.isEmpty {
            if let presets = try? database?.fetchAudioPresets(), !presets.isEmpty {
                audioPresets = presets
            } else {
                audioPresets = AudioPreset.builtInPresets
            }
        }

        var resolvedPresetID: String?
        var resolvedState: AudioProcessingState

        if let url,
           let perVideo = try? database?.fetchAudioStudioPreference(mediaKey: NetworkURLValidator.persistentSafeURLString(for: url)) {
            resolvedPresetID = perVideo.presetID
            resolvedState = perVideo.state
        } else if let profile = try? database?.loadProfileAudioStudioState() {
            resolvedPresetID = profile.presetID
            resolvedState = profile.state
        } else {
            resolvedPresetID = "builtin.audio.standard"
            resolvedState = AudioProcessingState()
        }

        guard gen == activeLoadGeneration, !isShutDown else { return }
        resolvedState.isPitchPreserved = preferences.preservePitch
        activeAudioPresetID = resolvedPresetID
        audioProcessingState = resolvedState
        isAudioStudioDirty = false

        await applyAudioProcessingToEngine(resolvedState, generation: gen)
        guard gen == activeLoadGeneration, !isShutDown else { return }
        if let targetDevice = resolvedState.preferredOutputDeviceID, targetDevice != "auto" {
            await refreshAudioOutputDevices()
            guard gen == activeLoadGeneration, !isShutDown else { return }
            await applyPreferredAudioDeviceIfAvailable(targetDevice, generation: gen)
        } else {
            Task { @MainActor [weak self] in
                guard let self, gen == self.activeLoadGeneration, !self.isShutDown else { return }
                await self.refreshAudioOutputDevices()
            }
        }
    }

    public func setEqualizerEnabled(_ enabled: Bool) {
        var next = audioProcessingState
        next.equalizer.isEnabled = enabled
        commitAudioProcessingState(next)
    }

    public func setEqualizerPreamp(_ db: Double) {
        var next = audioProcessingState
        next.equalizer.preampDB = AudioEqualizerState.clampGain(db)
        if !next.equalizer.isEnabled && abs(next.equalizer.preampDB) >= 0.05 {
            next.equalizer.isEnabled = true
        }
        commitAudioProcessingState(next)
    }

    public func setEqualizerBand(index: Int, gainDB: Double) {
        guard index >= 0, index < AudioEqualizerState.frequenciesHz.count else { return }
        var next = audioProcessingState
        next.equalizer.bandGainsDB[index] = AudioEqualizerState.clampGain(gainDB)
        if !next.equalizer.isEnabled && abs(gainDB) >= 0.05 {
            next.equalizer.isEnabled = true
        }
        commitAudioProcessingState(next)
    }

    public func resetEqualizerToFlat() {
        var next = audioProcessingState
        next.equalizer.resetToFlat()
        commitAudioProcessingState(next)
        showHUD(symbol: "slider.vertical.3", text: "Equalizer Reset to Flat")
    }

    public func setSpeechClarity(_ level: SpeechClarityLevel) {
        var next = audioProcessingState
        next.speechClarity = level
        commitAudioProcessingState(next)
        showHUD(symbol: "waveform.and.mic", text: "Speech Clarity: \(level.displayTitle)")
    }

    public func setVolumeNormalization(_ enabled: Bool) {
        var next = audioProcessingState
        next.isVolumeNormalizationEnabled = enabled
        commitAudioProcessingState(next)
        showHUD(symbol: "dial.medium", text: enabled ? "Dynamic Normalization On" : "Normalization Off")
    }

    public func setNoiseReduction(_ level: NoiseReductionLevel) {
        var next = audioProcessingState
        next.noiseReduction = level
        commitAudioProcessingState(next)
        showHUD(symbol: "ear.badge.waveform", text: "Noise Reduction: \(level.displayTitle)")
    }

    public func setAudioChannelMode(_ mode: AudioChannelMode) {
        var next = audioProcessingState
        next.channelMode = mode
        commitAudioProcessingState(next)
        showHUD(symbol: "hifispeaker.2", text: "Channels: \(mode.displayTitle)")
    }

    public func setAudioStudioPitchPreservation(_ enabled: Bool) async {
        await setPreservePitch(enabled)
    }

    public func refreshAudioOutputDevices() async {
        guard let session else {
            audioOutputDevices = [AudioOutputDevice(id: "auto", displayName: "System Default (Auto)", backend: "auto", isAuto: true)]
            activeAudioOutputDeviceID = "auto"
            return
        }
        audioOutputDevices = await session.availableAudioOutputDevices()
        activeAudioOutputDeviceID = await session.activeAudioOutputDeviceID()
    }

    public func selectAudioOutputDevice(_ deviceID: String) async {
        guard let session else { return }
        let gen = activeLoadGeneration
        do {
            try await session.setAudioOutputDevice(deviceID, generation: gen)
            guard gen == activeLoadGeneration, !isShutDown else { return }
            activeAudioOutputDeviceID = await session.activeAudioOutputDeviceID()
            guard gen == activeLoadGeneration, !isShutDown else { return }
            var next = audioProcessingState
            next.preferredOutputDeviceID = deviceID
            audioProcessingState = next
            persistCurrentAudioStudioState()
            let label = audioOutputDevices.first(where: { $0.id == deviceID })?.displayName ?? deviceID
            showHUD(symbol: "airplayaudio", text: "Output: \(label)")
        } catch {
            if gen == activeLoadGeneration {
                lastErrorBanner = error.localizedDescription
                await refreshAudioOutputDevices()
            }
        }
    }

    public func applyAudioPreset(_ preset: AudioPreset) {
        activeAudioPresetID = preset.id
        var target = preset.state
        target.isPitchPreserved = preferences.preservePitch
        target.preferredOutputDeviceID = audioProcessingState.preferredOutputDeviceID
        audioProcessingState = target
        enqueueAudioProcessing(target)
        persistCurrentAudioStudioState()
        showHUD(symbol: "waveform", text: "Audio Preset: \(preset.name)")
    }

    public func saveCustomAudioPreset(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let preset = AudioPreset(name: trimmed, isBuiltIn: false, state: audioProcessingState)
        try? database?.saveCustomAudioPreset(preset)
        if let updated = try? database?.fetchAudioPresets() {
            audioPresets = updated
        }
        activeAudioPresetID = preset.id
        persistCurrentAudioStudioState()
        showHUD(symbol: "bookmark.fill", text: "Saved Audio Preset: \(trimmed)")
    }

    public func renameCustomAudioPreset(id: String, newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        try? database?.renameCustomAudioPreset(id: id, newName: trimmed)
        if let updated = try? database?.fetchAudioPresets() {
            audioPresets = updated
        }
    }

    public func deleteCustomAudioPreset(id: String) {
        try? database?.deleteCustomAudioPreset(id: id)
        if activeAudioPresetID == id {
            activeAudioPresetID = nil
        }
        if let updated = try? database?.fetchAudioPresets() {
            audioPresets = updated
        }
    }

    public func restoreBuiltInAudioPresets() {
        try? database?.restoreBuiltInAudioPresets()
        if let updated = try? database?.fetchAudioPresets() {
            audioPresets = updated
        }
        showHUD(symbol: "arrow.counterclockwise", text: "Built-in Audio Presets Restored")
    }

    public func resetAllAudioStudio() {
        if let key = currentMediaKey {
            try? database?.deleteAudioStudioPreference(mediaKey: key)
        }
        activeAudioPresetID = "builtin.audio.standard"
        var clean = AudioProcessingState()
        clean.isPitchPreserved = preferences.preservePitch
        audioProcessingState = clean
        isAudioStudioDirty = false
        enqueueAudioProcessing(clean)
        let gen = activeLoadGeneration
        Task { @MainActor [weak self] in
            guard let self, gen == self.activeLoadGeneration, !self.isShutDown else { return }
            if let session = self.session {
                try? await session.setAudioOutputDevice("auto", generation: gen)
                guard gen == self.activeLoadGeneration, !self.isShutDown else { return }
                self.activeAudioOutputDeviceID = await session.activeAudioOutputDeviceID()
            }
        }
        showHUD(symbol: "arrow.counterclockwise", text: "Audio Reset to Standard")
    }

    public func saveCurrentAudioStateAsProfile() {
        do {
            try database?.saveProfileAudioStudioState(presetID: activeAudioPresetID, state: audioProcessingState)
            showHUD(symbol: "person.crop.circle.badge.checkmark", text: "Saved Default Audio Profile")
        } catch {
            persistenceWarningBanner = "Failed to save default audio profile: \(error.localizedDescription)"
        }
    }

    private func applyPreferredAudioDeviceIfAvailable(_ deviceID: String, generation: UInt64? = nil) async {
        guard let session else { return }
        let gen = generation ?? activeLoadGeneration
        guard gen == activeLoadGeneration, !isShutDown else { return }
        do {
            try await session.setAudioOutputDevice(deviceID, generation: gen)
            guard gen == activeLoadGeneration, !isShutDown else { return }
            activeAudioOutputDeviceID = await session.activeAudioOutputDeviceID()
        } catch {
            guard gen == activeLoadGeneration, !isShutDown else { return }
            // Unavailable external device falls back gracefully to System Default ("auto") without interrupting playback.
            try? await session.setAudioOutputDevice("auto", generation: gen)
            guard gen == activeLoadGeneration, !isShutDown else { return }
            activeAudioOutputDeviceID = await session.activeAudioOutputDeviceID()
        }
    }

    private func commitAudioProcessingState(_ next: AudioProcessingState) {
        audioProcessingState = next
        schedulePersistAudioStudioState()
        enqueueAudioProcessing(next)
    }

    func enqueueAudioProcessing(_ nextState: AudioProcessingState) {
        let gen = activeLoadGeneration
        pendingAudioProcessing = (nextState, gen)
        guard !isAudioProcessingPumpRunning else { return }
        isAudioProcessingPumpRunning = true
        let myPumpID = UUID()
        activeAudioProcessingPumpID = myPumpID
        audioProcessingPumpTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.activeAudioProcessingPumpID == myPumpID {
                    self.isAudioProcessingPumpRunning = false
                    self.audioProcessingPumpTask = nil
                    self.activeAudioProcessingPumpID = nil
                }
            }
            while let next = self.pendingAudioProcessing {
                self.pendingAudioProcessing = nil
                guard self.activeAudioProcessingPumpID == myPumpID,
                      next.generation == self.activeLoadGeneration,
                      !self.isShutDown else { continue }
                await self.applyAudioProcessingToEngine(next.state, generation: next.generation)
            }
        }
    }

    private func applyAudioProcessingToEngine(_ state: AudioProcessingState, generation: UInt64? = nil) async {
        let gen = generation ?? activeLoadGeneration
        guard gen == activeLoadGeneration, !isShutDown else { return }
        do {
            try await session?.applyAudioProcessing(state, generation: gen)
        } catch {
            if gen == activeLoadGeneration {
                lastErrorBanner = error.localizedDescription
            }
        }
    }

    private func schedulePersistAudioStudioState() {
        isAudioStudioDirty = true
        audioStudioPersistTask?.cancel()
        audioStudioPersistTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let self else { return }
            self.audioStudioPersistTask = nil
            self.persistCurrentAudioStudioState()
        }
    }

    @discardableResult
    func flushAudioStudioPersistenceIfNeeded() -> Bool {
        guard isAudioStudioDirty || audioStudioPersistTask != nil else { return true }
        audioStudioPersistTask?.cancel()
        audioStudioPersistTask = nil
        return persistCurrentAudioStudioState()
    }

    @discardableResult
    func persistCurrentAudioStudioState() -> Bool {
        guard let key = currentMediaKey else {
            isAudioStudioDirty = false
            return true
        }
        do {
            guard let database else { throw PersistenceError.recordNotFound("Database unavailable") }
            try database.saveAudioStudioPreference(mediaKey: key, presetID: activeAudioPresetID, state: audioProcessingState)
            isAudioStudioDirty = false
            return true
        } catch {
            isAudioStudioDirty = true
            persistenceWarningBanner = "Audio Studio save failed: \(error.localizedDescription)"
            return false
        }
    }
}
