import Domain
import Foundation
import Persistence
import Playback

extension PlayerViewModel {
    public var currentCanvasAspectRatio: Double? {
        guard canvasSize.width > 10, canvasSize.height > 10 else { return nil }
        return Double(canvasSize.width / canvasSize.height)
    }

    public var isVideoStyleModifiedFromPreset: Bool {
        guard let presetID = activeVideoPresetID,
              let preset = videoPresets.first(where: { $0.id == presetID }) else {
            return false
        }
        return preset.state != videoStudioState
    }

    public func loadVideoStudioState(for url: URL? = nil, generation: UInt64? = nil) async {
        let gen = generation ?? activeLoadGeneration
        guard gen == activeLoadGeneration, !isShutDown else { return }

        if let presets = try? database?.fetchVideoPresets(), !presets.isEmpty {
            videoPresets = presets
        } else {
            videoPresets = VideoPreset.builtInPresets
        }
        if let policy = try? database?.loadZoomPersistencePolicy() {
            zoomPersistencePolicy = policy
        }

        let profile = (try? database?.loadProfileVideoStudioState()) ?? ("builtin.video.standard", VideoStudioState())
        var resolvedPresetID: String?
        var resolvedState: VideoStudioState

        switch zoomPersistencePolicy {
        case .resetOnNewVideo:
            if let url,
               let perVideo = try? database?.fetchVideoStudioPreference(mediaKey: NetworkURLValidator.persistentSafeURLString(for: url)) {
                resolvedPresetID = perVideo.presetID
                resolvedState = perVideo.state
            } else {
                resolvedPresetID = profile.presetID
                resolvedState = profile.state
            }
            // Always reset zoom & pan when opening another video unless user explicitly opted into perVideo/profile zoom persistence.
            resolvedState.transform.zoom = ZoomState()
            resolvedState.transform.pan = PanState()
        case .perVideo:
            if let url,
               let perVideo = try? database?.fetchVideoStudioPreference(mediaKey: NetworkURLValidator.persistentSafeURLString(for: url)) {
                resolvedPresetID = perVideo.presetID
                resolvedState = perVideo.state
            } else {
                resolvedPresetID = "builtin.video.standard"
                resolvedState = VideoStudioState()
            }
        case .profile:
            resolvedPresetID = profile.presetID
            resolvedState = profile.state
        }

        guard gen == activeLoadGeneration, !isShutDown else { return }
        activeVideoPresetID = resolvedPresetID
        interactiveVideoTransformDraft = nil
        interactiveMagnifyBaseScale = nil
        videoStudioState = resolvedState
        videoTransformDisplay.sync(from: resolvedState.transform)
        isVideoStudioDirty = false
        await applyVideoStudioToEngine(resolvedState, generation: gen)
    }

    public func setZoomPersistencePolicy(_ policy: ZoomPersistencePolicy) {
        zoomPersistencePolicy = policy
        do {
            try database?.saveZoomPersistencePolicy(policy)
        } catch {
            persistenceWarningBanner = "Failed to save zoom policy: \(error.localizedDescription)"
        }
        if policy == .profile {
            do {
                try database?.saveProfileVideoStudioState(presetID: activeVideoPresetID, state: videoStudioState)
            } catch {
                persistenceWarningBanner = "Failed to save video profile: \(error.localizedDescription)"
            }
        } else if policy == .perVideo {
            persistCurrentVideoStudioState()
        }
        showHUD(symbol: "arrow.triangle.2.circlepath", text: "Zoom Policy: \(policy.displayTitle)")
    }

    public func zoomIn(step: Double = ZoomState.defaultStep, anchorNormalized: (x: Double, y: Double)? = nil) {
        let next = ZoomState.clamp(videoStudioState.transform.zoom.scale + step)
        setZoomScale(next, anchorNormalized: anchorNormalized, showBadgeHUD: true)
    }

    public func zoomOut(step: Double = ZoomState.defaultStep, anchorNormalized: (x: Double, y: Double)? = nil) {
        let next = ZoomState.clamp(videoStudioState.transform.zoom.scale - step)
        setZoomScale(next, anchorNormalized: anchorNormalized, showBadgeHUD: true)
    }

    public func setZoomScale(
        _ scale: Double,
        anchorNormalized: (x: Double, y: Double)? = nil,
        showBadgeHUD: Bool = false
    ) {
        let oldScale = videoStudioState.transform.zoom.scale
        let clampedScale = ZoomState.clamp(scale)
        var next = videoStudioState
        let anchor = anchorNormalized ?? (0.5, 0.5)
        let targetMode: ZoomPresetMode = (abs(clampedScale - 1.0) < 0.005 && (next.transform.zoom.mode == .custom || next.transform.zoom.mode == .fit))
            ? .fit
            : (next.transform.zoom.mode == .fit && abs(clampedScale - 1.0) >= 0.005 ? .custom : next.transform.zoom.mode)
        next.transform.zoom = ZoomState(mode: targetMode, scale: clampedScale)
        next.transform.pan = ZoomPanGeometry.zoomAroundAnchor(
            currentScale: oldScale,
            newScale: clampedScale,
            currentPan: next.transform.pan,
            anchorNormalized: anchor,
            mode: targetMode
        )
        commitVideoStudioState(next)
        if showBadgeHUD {
            showHUD(symbol: "magnifyingglass", text: "Zoom \(next.transform.zoom.percentageLabel)")
        }
    }

    public func setZoomMode(_ mode: ZoomPresetMode) {
        var next = videoStudioState
        switch mode {
        case .fit:
            next.transform.zoom = ZoomState(mode: .fit, scale: 1.0)
            next.transform.pan = PanState()
        case .fill:
            next.transform.zoom = ZoomState(mode: .fill, scale: 1.0)
            next.transform.pan = ZoomPanGeometry.clampedPan(next.transform.pan, forScale: 1.0, mode: .fill)
        case .fitToWidth, .fitToHeight:
            next.transform.zoom = ZoomState(mode: mode, scale: 1.0)
            next.transform.pan = PanState()
        case .original:
            next.transform.zoom = ZoomState(mode: .original, scale: 1.0)
            next.transform.pan = ZoomPanGeometry.clampedPan(next.transform.pan, forScale: 1.0, mode: .original)
        case .custom:
            next.transform.zoom.mode = .custom
        }
        commitVideoStudioState(next)
        showHUD(symbol: "arrow.up.left.and.arrow.down.right", text: mode.displayTitle)
    }

    public func panBy(deltaNormalized: (x: Double, y: Double)) {
        var next = videoStudioState
        let raw = PanState(
            x: next.transform.pan.x + deltaNormalized.x,
            y: next.transform.pan.y + deltaNormalized.y
        )
        next.transform.pan = ZoomPanGeometry.clampedPan(
            raw,
            forScale: next.transform.zoom.scale,
            mode: next.transform.zoom.mode
        )
        commitVideoStudioState(next)
    }

    public func setPan(_ pan: PanState) {
        var next = videoStudioState
        next.transform.pan = ZoomPanGeometry.clampedPan(
            pan,
            forScale: next.transform.zoom.scale,
            mode: next.transform.zoom.mode
        )
        commitVideoStudioState(next)
    }

    public func resetPan() {
        var next = videoStudioState
        next.transform.pan = PanState()
        commitVideoStudioState(next)
        showHUD(symbol: "viewfinder", text: "Pan Centered")
    }

    public func resetZoomAndPan() {
        videoTransformInteractionGeneration &+= 1
        interactiveVideoTransformDraft = nil
        interactiveMagnifyBaseScale = nil
        pendingVideoTransform = nil
        videoTransformPumpTask?.cancel()
        videoTransformPumpTask = nil
        isVideoTransformPumpRunning = false
        activeVideoTransformPumpID = nil
        session?.cancelPendingInteractiveTransform()

        var next = videoStudioState
        next.transform.zoom = ZoomState(mode: .fit, scale: 1.0)
        next.transform.pan = PanState()
        videoStudioState = next
        videoTransformDisplay.sync(from: next.transform)
        schedulePersistVideoStudioState()

        let gen = activeLoadGeneration
        let aspect = currentCanvasAspectRatio
        let targetTransform = next.transform
        Task { @MainActor [weak self] in
            guard let self, gen == self.activeLoadGeneration, !self.isShutDown else { return }
            do {
                try await self.session?.applyVideoTransform(targetTransform, canvasAspectRatio: aspect, generation: gen, forceApply: true)
            } catch {
                if gen == self.activeLoadGeneration {
                    self.lastErrorBanner = error.localizedDescription
                }
            }
        }
        showHUD(symbol: "1.magnifyingglass", text: "Zoom Reset (Fit)")
    }

    // MARK: - Interactive Gesture Pipeline (60-120 Hz, zero global SwiftUI invalidation)

    public var currentInteractiveTransform: VideoTransformState {
        interactiveVideoTransformDraft ?? videoStudioState.transform
    }

    public func setInteractiveZoomScale(
        _ scale: Double,
        anchorNormalized: (x: Double, y: Double)? = nil
    ) {
        var transform = currentInteractiveTransform
        let oldScale = transform.zoom.scale
        let clampedScale = ZoomState.clamp(scale)
        let anchor = anchorNormalized ?? (0.5, 0.5)
        let targetMode: ZoomPresetMode = (abs(clampedScale - 1.0) < 0.005 && (transform.zoom.mode == .custom || transform.zoom.mode == .fit))
            ? .fit
            : (transform.zoom.mode == .fit && abs(clampedScale - 1.0) >= 0.005 ? .custom : transform.zoom.mode)
        transform.zoom = ZoomState(mode: targetMode, scale: clampedScale)
        transform.pan = ZoomPanGeometry.zoomAroundAnchor(
            currentScale: oldScale,
            newScale: clampedScale,
            currentPan: transform.pan,
            anchorNormalized: anchor,
            mode: targetMode
        )
        applyInteractiveTransformDraft(transform)
    }

    public func zoomByInteractiveMagnification(
        _ magnificationDelta: Double,
        isBegan: Bool,
        anchorNormalized: (x: Double, y: Double)? = nil
    ) {
        if isBegan || interactiveMagnifyBaseScale == nil {
            interactiveMagnifyBaseScale = currentInteractiveTransform.zoom.scale
        }
        let base = interactiveMagnifyBaseScale ?? currentInteractiveTransform.zoom.scale
        let nextScale = base * (1.0 + magnificationDelta)
        setInteractiveZoomScale(nextScale, anchorNormalized: anchorNormalized)
    }

    public func zoomByInteractiveDelta(
        deltaY: Double,
        anchorNormalized: (x: Double, y: Double)? = nil
    ) {
        let current = currentInteractiveTransform.zoom.scale
        // Smooth multiplicative zoom response tuned for trackpad scrolling
        let factor = exp(deltaY * 0.006)
        setInteractiveZoomScale(current * factor, anchorNormalized: anchorNormalized)
    }

    public func panByInteractive(deltaNormalized: (x: Double, y: Double)) {
        var transform = currentInteractiveTransform
        let raw = PanState(
            x: transform.pan.x + deltaNormalized.x,
            y: transform.pan.y + deltaNormalized.y
        )
        transform.pan = ZoomPanGeometry.clampedPan(
            raw,
            forScale: transform.zoom.scale,
            mode: transform.zoom.mode
        )
        applyInteractiveTransformDraft(transform)
    }

    public func setInteractivePan(_ pan: PanState) {
        var transform = currentInteractiveTransform
        transform.pan = ZoomPanGeometry.clampedPan(
            pan,
            forScale: transform.zoom.scale,
            mode: transform.zoom.mode
        )
        applyInteractiveTransformDraft(transform)
    }

    public func endInteractiveVideoTransformGesture() {
        interactiveMagnifyBaseScale = nil
        guard let draft = interactiveVideoTransformDraft else { return }
        interactiveVideoTransformDraft = nil
        var next = videoStudioState
        next.transform = draft
        videoStudioState = next
        videoTransformDisplay.sync(from: draft)
        schedulePersistVideoStudioState()
    }

    private func applyInteractiveTransformDraft(_ transform: VideoTransformState) {
        interactiveVideoTransformDraft = transform
        videoTransformDisplay.sync(from: transform)
        session?.submitInteractiveVideoTransform(
            transform,
            canvasAspectRatio: currentCanvasAspectRatio,
            generation: activeLoadGeneration
        )
    }

    public func setAspectRatio(_ aspect: AspectRatioMode) {
        var next = videoStudioState
        next.transform.aspectRatio = aspect
        commitVideoStudioState(next)
        showHUD(symbol: "aspectratio", text: "Aspect: \(aspect.displayTitle)")
    }

    public func updateCrop(_ mutate: (inout CropState) -> Void) {
        var next = videoStudioState
        var crop = next.transform.crop
        mutate(&crop)
        next.transform.crop = crop.clamped()
        commitVideoStudioState(next)
    }

    public func resetCrop() {
        var next = videoStudioState
        next.transform.crop.reset()
        commitVideoStudioState(next)
        showHUD(symbol: "crop", text: "Crop Reset")
    }

    public func rotateClockwise() {
        setRotation(videoStudioState.transform.rotation.rotatedClockwise())
    }

    public func rotateCounterclockwise() {
        setRotation(videoStudioState.transform.rotation.rotatedCounterclockwise())
    }

    public func setRotation(_ rotation: VideoRotation) {
        var next = videoStudioState
        next.transform.rotation = rotation
        commitVideoStudioState(next)
        showHUD(symbol: "rotate.right", text: "Rotation \(rotation.displayTitle)")
    }

    public func toggleFlipHorizontal() {
        var next = videoStudioState
        next.transform.flipHorizontal.toggle()
        commitVideoStudioState(next)
        showHUD(symbol: "arrow.left.and.right.righttriangle.left.righttriangle.right", text: next.transform.flipHorizontal ? "Flipped Horizontally" : "Horizontal Flip Off")
    }

    public func toggleFlipVertical() {
        var next = videoStudioState
        next.transform.flipVertical.toggle()
        commitVideoStudioState(next)
        showHUD(symbol: "arrow.up.and.down.righttriangle.up.righttriangle.down", text: next.transform.flipVertical ? "Flipped Vertically" : "Vertical Flip Off")
    }

    public func updateVideoAdjustments(_ mutate: (inout VideoAdjustmentState) -> Void) {
        var next = videoStudioState
        var adj = next.adjustments
        mutate(&adj)
        next.adjustments = adj.clamped()
        commitVideoStudioState(next)
    }

    public func resetVideoAdjustments() {
        var next = videoStudioState
        next.adjustments.reset()
        commitVideoStudioState(next)
        showHUD(symbol: "slider.horizontal.3", text: "Image Adjustments Reset")
    }

    public func resetAllVideoStudio() {
        if let key = currentMediaKey {
            try? database?.deleteVideoStudioPreference(mediaKey: key)
        }
        activeVideoPresetID = "builtin.video.standard"
        interactiveVideoTransformDraft = nil
        interactiveMagnifyBaseScale = nil
        let clean = VideoStudioState()
        videoStudioState = clean
        videoTransformDisplay.sync(from: clean.transform)
        enqueueVideoTransform(clean.transform, aspect: currentCanvasAspectRatio)
        enqueueVideoAdjustments(clean.adjustments)
        if zoomPersistencePolicy == .profile {
            try? database?.saveProfileVideoStudioState(presetID: activeVideoPresetID, state: clean)
        }
        isVideoStudioDirty = false
        showHUD(symbol: "arrow.counterclockwise", text: "Video Restored to Original")
    }

    public func applyVideoPreset(_ preset: VideoPreset) {
        activeVideoPresetID = preset.id
        interactiveVideoTransformDraft = nil
        interactiveMagnifyBaseScale = nil
        videoStudioState = preset.state
        videoTransformDisplay.sync(from: preset.state.transform)
        enqueueVideoTransform(preset.state.transform, aspect: currentCanvasAspectRatio)
        enqueueVideoAdjustments(preset.state.adjustments)
        persistCurrentVideoStudioState()
        showHUD(symbol: "tv", text: "Video Preset: \(preset.name)")
    }

    public func saveCustomVideoPreset(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let preset = VideoPreset(name: trimmed, isBuiltIn: false, state: videoStudioState)
        try? database?.saveCustomVideoPreset(preset)
        if let updated = try? database?.fetchVideoPresets() {
            videoPresets = updated
        }
        activeVideoPresetID = preset.id
        persistCurrentVideoStudioState()
        showHUD(symbol: "bookmark.fill", text: "Saved Video Preset: \(trimmed)")
    }

    public func renameCustomVideoPreset(id: String, newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        try? database?.renameCustomVideoPreset(id: id, newName: trimmed)
        if let updated = try? database?.fetchVideoPresets() {
            videoPresets = updated
        }
    }

    public func deleteCustomVideoPreset(id: String) {
        try? database?.deleteCustomVideoPreset(id: id)
        if activeVideoPresetID == id {
            activeVideoPresetID = nil
        }
        if let updated = try? database?.fetchVideoPresets() {
            videoPresets = updated
        }
    }

    public func restoreBuiltInVideoPresets() {
        try? database?.restoreBuiltInVideoPresets()
        if let updated = try? database?.fetchVideoPresets() {
            videoPresets = updated
        }
        showHUD(symbol: "arrow.counterclockwise", text: "Built-in Video Presets Restored")
    }

    public func saveCurrentVideoStateAsProfile() {
        try? database?.saveProfileVideoStudioState(presetID: activeVideoPresetID, state: videoStudioState)
        showHUD(symbol: "person.crop.circle.badge.checkmark", text: "Saved Default Video Profile")
    }

    public func updateCanvasSize(_ size: CGSize) {
        guard size.width > 10, size.height > 10 else { return }
        if abs(canvasSize.width - size.width) < 1 && abs(canvasSize.height - size.height) < 1 {
            return
        }
        canvasSize = size
        if videoStudioState.transform.zoom.mode == .fitToWidth || videoStudioState.transform.zoom.mode == .fitToHeight {
            enqueueVideoTransform(videoStudioState.transform, aspect: currentCanvasAspectRatio)
        }
    }

    private func commitVideoStudioState(_ next: VideoStudioState) {
        let old = videoStudioState
        interactiveVideoTransformDraft = nil
        videoStudioState = next
        videoTransformDisplay.sync(from: next.transform)
        schedulePersistVideoStudioState()
        let transformChanged = old.transform != next.transform
        let adjustmentsChanged = old.adjustments != next.adjustments
        let aspect = currentCanvasAspectRatio
        if transformChanged {
            enqueueVideoTransform(next.transform, aspect: aspect)
        }
        if adjustmentsChanged {
            enqueueVideoAdjustments(next.adjustments)
        }
    }

    func enqueueVideoTransform(_ transform: VideoTransformState, aspect: Double?) {
        let gen = activeLoadGeneration
        pendingVideoTransform = (transform, aspect, gen)
        guard !isVideoTransformPumpRunning else { return }
        isVideoTransformPumpRunning = true
        let myPumpID = UUID()
        activeVideoTransformPumpID = myPumpID
        videoTransformPumpTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.activeVideoTransformPumpID == myPumpID {
                    self.isVideoTransformPumpRunning = false
                    self.videoTransformPumpTask = nil
                    self.activeVideoTransformPumpID = nil
                }
            }
            while let next = self.pendingVideoTransform {
                self.pendingVideoTransform = nil
                guard self.activeVideoTransformPumpID == myPumpID,
                      next.generation == self.activeLoadGeneration,
                      !self.isShutDown else { continue }
                do {
                    try await self.session?.applyVideoTransform(next.transform, canvasAspectRatio: next.aspect, generation: next.generation)
                } catch {
                    if next.generation == self.activeLoadGeneration {
                        self.lastErrorBanner = error.localizedDescription
                    }
                }
            }
        }
    }

    func enqueueVideoAdjustments(_ adjustments: VideoAdjustmentState) {
        let gen = activeLoadGeneration
        pendingVideoAdjustments = (adjustments, gen)
        guard !isVideoAdjustmentsPumpRunning else { return }
        isVideoAdjustmentsPumpRunning = true
        let myPumpID = UUID()
        activeVideoAdjustmentsPumpID = myPumpID
        videoAdjustmentsPumpTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.activeVideoAdjustmentsPumpID == myPumpID {
                    self.isVideoAdjustmentsPumpRunning = false
                    self.videoAdjustmentsPumpTask = nil
                    self.activeVideoAdjustmentsPumpID = nil
                }
            }
            while let next = self.pendingVideoAdjustments {
                self.pendingVideoAdjustments = nil
                guard self.activeVideoAdjustmentsPumpID == myPumpID,
                      next.generation == self.activeLoadGeneration,
                      !self.isShutDown else { continue }
                do {
                    try await self.session?.applyVideoAdjustments(next.adjustments, generation: next.generation)
                } catch {
                    if next.generation == self.activeLoadGeneration {
                        self.lastErrorBanner = error.localizedDescription
                    }
                }
            }
        }
    }

    private func applyVideoStudioToEngine(_ state: VideoStudioState, generation: UInt64? = nil) async {
        let gen = generation ?? activeLoadGeneration
        guard gen == activeLoadGeneration, !isShutDown else { return }
        do {
            try await session?.applyVideoTransform(state.transform, canvasAspectRatio: currentCanvasAspectRatio, generation: gen)
            guard gen == activeLoadGeneration, !isShutDown else { return }
            try await session?.applyVideoAdjustments(state.adjustments, generation: gen)
        } catch {
            if gen == activeLoadGeneration {
                lastErrorBanner = error.localizedDescription
            }
        }
    }

    private func schedulePersistVideoStudioState() {
        isVideoStudioDirty = true
        videoStudioPersistTask?.cancel()
        videoStudioPersistTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let self else { return }
            self.videoStudioPersistTask = nil
            self.persistCurrentVideoStudioState()
        }
    }

    @discardableResult
    func persistCurrentVideoStudioState() -> Bool {
        do {
            guard let database else { throw PersistenceError.recordNotFound("Database unavailable") }
            if zoomPersistencePolicy == .profile {
                try database.saveProfileVideoStudioState(presetID: activeVideoPresetID, state: videoStudioState)
            }
            if let key = currentMediaKey {
                var stateToSave = videoStudioState
                if zoomPersistencePolicy == .resetOnNewVideo {
                    // Keep adjustments/aspect/crop/rotation per-video, while not carrying zoom/pan unless policy permits.
                    stateToSave.transform.zoom = ZoomState()
                    stateToSave.transform.pan = PanState()
                }
                try database.saveVideoStudioPreference(mediaKey: key, presetID: activeVideoPresetID, state: stateToSave)
            }
            isVideoStudioDirty = false
            return true
        } catch {
            isVideoStudioDirty = true
            persistenceWarningBanner = "Video Studio save failed: \(error.localizedDescription)"
            return false
        }
    }

    @discardableResult
    func flushVideoStudioPersistenceIfNeeded() -> Bool {
        guard isVideoStudioDirty || videoStudioPersistTask != nil else { return true }
        videoStudioPersistTask?.cancel()
        videoStudioPersistTask = nil
        return persistCurrentVideoStudioState()
    }
}
