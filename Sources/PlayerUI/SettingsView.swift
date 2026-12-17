import AppKit
import Domain
import Persistence
import SwiftUI
import UniformTypeIdentifiers

public struct SettingsView: View {
    @ObservedObject public var viewModel: PlayerViewModel
    @State private var pendingRestoreURL: URL?
    @State private var backupStatusMessage: String?
    @State private var newProfileName: String = ""
    @State private var shortcutSearchQuery: String = ""
    @State private var shortcutCategoryFilter: ShortcutCategory?
    @State private var recordingAction: ShortcutAction?

    public init(viewModel: PlayerViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        TabView {
            Form {
                Section("Playback Behavior") {
                    Picker(
                        "Default Speed",
                        selection: Binding(
                            get: { viewModel.preferences.preferredPlaybackSpeed },
                            set: { val in
                                Task { await viewModel.setPlaybackRate(val, persistAsDefault: true) }
                            }
                        )
                    ) {
                        ForEach(PlaybackSpeedPreset.presets, id: \.self) { rate in
                            Text(PlaybackSpeedPreset.format(rate)).tag(rate)
                        }
                    }

                    Toggle(
                        "Preserve Audio Pitch When Changing Speed",
                        isOn: Binding(
                            get: { viewModel.preferences.preservePitch },
                            set: { val in
                                Task { await viewModel.setPreservePitch(val) }
                            }
                        )
                    )

                    Toggle(
                        "Resume Playback from Last Position",
                        isOn: Binding(
                            get: { viewModel.preferences.resumePlaybackBehavior },
                            set: { val in
                                viewModel.updatePreferences { $0.resumePlaybackBehavior = val }
                            }
                        )
                    )

                    Toggle(
                        "Hover Preview Thumbnails on Timeline",
                        isOn: Binding(
                            get: { viewModel.timelineFilter.showHoverThumbnails },
                            set: { val in
                                viewModel.setShowHoverThumbnails(val)
                            }
                        )
                    )
                    .accessibilityIdentifier("settings.timeline.hoverThumbnails")

                    HStack {
                        Text("Thumbnail Cache (\(viewModel.thumbnailCacheStats.entryCount) items, \(viewModel.thumbnailCacheStats.formattedSize))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Clear Thumbnail Cache") {
                            Task { await viewModel.clearThumbnailCache() }
                        }
                        .accessibilityIdentifier("settings.timeline.clearCache")
                    }
                    .task {
                        await viewModel.refreshThumbnailCacheStats()
                    }

                    Toggle(
                        "Remember Volume Across Launches",
                        isOn: Binding(
                            get: { viewModel.preferences.rememberVolume },
                            set: { val in
                                viewModel.updatePreferences { $0.rememberVolume = val }
                            }
                        )
                    )
                }

                Section("Seek Intervals") {
                    Picker(
                        "Short Seek (← / →)",
                        selection: Binding(
                            get: { viewModel.preferences.shortSeekInterval },
                            set: { val in
                                viewModel.updatePreferences { $0.shortSeekInterval = val }
                            }
                        )
                    ) {
                        ForEach([3.0, 5.0, 10.0, 15.0], id: \.self) { sec in
                            Text("\(Int(sec)) seconds").tag(sec)
                        }
                    }

                    Picker(
                        "Long Seek (⇧← / ⇧→)",
                        selection: Binding(
                            get: { viewModel.preferences.longSeekInterval },
                            set: { val in
                                viewModel.updatePreferences { $0.longSeekInterval = val }
                            }
                        )
                    ) {
                        ForEach([15.0, 30.0, 60.0, 90.0], id: \.self) { sec in
                            Text("\(Int(sec)) seconds").tag(sec)
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .tabItem {
                Label("Playback", systemImage: "play.circle")
            }

            Form {
                Section("Appearance & Controls") {
                    Picker(
                        "Appearance",
                        selection: Binding(
                            get: { viewModel.preferences.appearance },
                            set: { val in
                                viewModel.updatePreferences { $0.appearance = val }
                            }
                        )
                    ) {
                        ForEach(AppAppearancePreference.allCases) { item in
                            Text(item.displayTitle).tag(item)
                        }
                    }

                    Picker(
                        "Auto-Hide Controls After",
                        selection: Binding(
                            get: { viewModel.preferences.autoHideControlsDelay },
                            set: { val in
                                viewModel.updatePreferences { $0.autoHideControlsDelay = val }
                            }
                        )
                    ) {
                        Text("1.5 seconds").tag(1.5)
                        Text("3.0 seconds").tag(3.0)
                        Text("5.0 seconds").tag(5.0)
                        Text("8.0 seconds").tag(8.0)
                    }

                    Toggle(
                        "Show Remaining Time by Default",
                        isOn: Binding(
                            get: { viewModel.preferences.showRemainingTime },
                            set: { val in
                                viewModel.updatePreferences { $0.showRemainingTime = val }
                            }
                        )
                    )

                    Toggle(
                        "Double-Click Video to Toggle Fullscreen",
                        isOn: Binding(
                            get: { viewModel.preferences.doubleClickTogglesFullscreen },
                            set: { val in
                                viewModel.updatePreferences { $0.doubleClickTogglesFullscreen = val }
                            }
                        )
                    )

                    Picker(
                        "Accent Color",
                        selection: Binding(
                            get: { viewModel.preferences.accentColor },
                            set: { val in
                                viewModel.updatePreferences { $0.accentColor = val }
                            }
                        )
                    ) {
                        ForEach(AppAccentColorPreference.allCases) { accent in
                            Text(accent.displayTitle).tag(accent)
                        }
                    }

                    Picker(
                        "Control Surface Material",
                        selection: Binding(
                            get: { viewModel.preferences.materialFallback },
                            set: { val in
                                viewModel.updatePreferences { $0.materialFallback = val }
                            }
                        )
                    ) {
                        ForEach(MaterialFallbackPreference.allCases) { mat in
                            Text(mat.displayTitle).tag(mat)
                        }
                    }

                    Picker(
                        "Sleep Timer",
                        selection: Binding(
                            get: { viewModel.sleepTimerOption },
                            set: { opt in viewModel.setSleepTimer(opt) }
                        )
                    ) {
                        ForEach(SleepTimerOption.allCases) { opt in
                            Text(opt.displayTitle).tag(opt)
                        }
                    }
                }

                Section {
                    Button("Reset Player Preferences to Defaults") {
                        viewModel.resetPreferences()
                    }
                }
            }
            .formStyle(.grouped)
            .tabItem {
                Label("Interface", systemImage: "macwindow")
            }

            shortcutEditorTab
                .tabItem {
                    Label("Shortcuts", systemImage: "keyboard")
                }

            Form {
                Section("Viewing & Study Profiles") {
                    ForEach(viewModel.playbackProfiles) { profile in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(profile.name)
                                    .font(.body.weight(viewModel.preferences.activeProfileID == profile.id ? .semibold : .regular))
                                Text("\(PlaybackSpeedPreset.format(profile.playbackSpeed)) • \(profile.layoutMode.displayTitle) • \(profile.appearance.displayTitle)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Apply") {
                                Task { await viewModel.applyPlaybackProfile(profile) }
                            }
                            .controlSize(.small)
                            if !profile.isBuiltIn {
                                Button("Update") {
                                    viewModel.updateCustomProfileFromCurrentSettings(profile)
                                }
                                .controlSize(.small)
                            }
                            Button("Duplicate") {
                                _ = viewModel.duplicateProfile(profile)
                            }
                            .controlSize(.small)
                            if !profile.isBuiltIn {
                                Button("Delete", role: .destructive) {
                                    viewModel.deleteCustomProfile(profile)
                                }
                                .controlSize(.small)
                            }
                        }
                    }

                    HStack {
                        TextField("New profile name…", text: $newProfileName)
                            .textFieldStyle(.roundedBorder)
                        Button("Save Current") {
                            _ = viewModel.createCustomProfile(name: newProfileName)
                            newProfileName = ""
                        }
                        .disabled(newProfileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    Button("Restore Built-in Profiles") {
                        viewModel.restoreBuiltInProfiles()
                    }
                    .font(.caption)
                }

                Section("Trackpad, Scroll Wheel & Toolbox") {
                    Picker(
                        "Trackpad Gestures",
                        selection: Binding(
                            get: { viewModel.preferences.trackpadGestureMode },
                            set: { val in viewModel.updatePreferences { $0.trackpadGestureMode = val } }
                        )
                    ) {
                        ForEach(TrackpadGestureMode.allCases) { mode in
                            Text(mode.displayTitle).tag(mode)
                        }
                    }
                    .accessibilityIdentifier("settings.trackpadGestureMode")

                    Text(viewModel.preferences.trackpadGestureMode.summaryDescription)
                        .font(.caption2)
                        .foregroundStyle(.secondary)

                    Picker(
                        "Mouse Scroll Wheel Over Video",
                        selection: Binding(
                            get: { viewModel.preferences.scrollWheelBehavior },
                            set: { val in viewModel.updatePreferences { $0.scrollWheelBehavior = val } }
                        )
                    ) {
                        ForEach(ScrollWheelBehavior.allCases) { opt in
                            Text(opt.displayTitle).tag(opt)
                        }
                    }

                    Toggle(
                        "Respond to Mac Media Keys (Play/Pause/Next/Prev)",
                        isOn: Binding(
                            get: { viewModel.preferences.mediaKeysEnabled },
                            set: { val in viewModel.updatePreferences { $0.mediaKeysEnabled = val } }
                        )
                    )

                    HStack {
                        Text("Floating Playback Toolbox")
                            .font(.callout)
                        Spacer()
                        Button("Dock & Reset Position") {
                            viewModel.resetFloatingToolboxLayout()
                        }
                        .controlSize(.small)
                        Button(viewModel.preferences.floatingToolboxLayout.isLocked ? "Unlock" : "Lock") {
                            viewModel.toggleFloatingToolboxLock()
                        }
                        .controlSize(.small)
                    }

                    Text("System-wide global shortcuts are deferred (requires an Accessibility hotkey daemon outside the App Sandbox).")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .tabItem {
                Label("Profiles & Input", systemImage: "slider.horizontal.3")
            }

            Form {
                Section("Study Session Behavior") {
                    Toggle(
                        "Continue Study Timer While Video Is Paused",
                        isOn: Binding(
                            get: { viewModel.studyWorkspacePreferences.timerContinuesDuringVideoPause },
                            set: { val in
                                viewModel.setStudyWorkspacePreferences { $0.timerContinuesDuringVideoPause = val }
                            }
                        )
                    )

                    Toggle(
                        "Auto-Pause Video When Creating a Quick Note",
                        isOn: Binding(
                            get: { viewModel.studyWorkspacePreferences.autoPauseOnQuickNote },
                            set: { val in
                                viewModel.setStudyWorkspacePreferences { $0.autoPauseOnQuickNote = val }
                            }
                        )
                    )
                }

                Section("Export & Database Backup (.mvpbak)") {
                    HStack {
                        Button("Create Local Backup…") {
                            presentBackupSavePanel(viewModel: viewModel) { msg in
                                backupStatusMessage = msg
                            }
                        }
                        .accessibilityIdentifier("settings.backup.create")

                        Button("Restore Backup…") {
                            presentBackupOpenPanel { url in
                                pendingRestoreURL = url
                            }
                        }
                        .accessibilityIdentifier("settings.backup.restore")

                        if let dbURL = viewModel.databaseURL {
                            Button("Reveal Data Folder") {
                                NSWorkspace.shared.activateFileViewerSelecting([dbURL])
                            }
                        }
                    }

                    Text("Backups archive personal study notes, bookmarks, chapters, flashcards, and preferences via a consistent SQLite snapshot. Original media files are not copied.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if let backupStatusMessage {
                        Text(backupStatusMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .formStyle(.grouped)
            .tabItem {
                Label("Study & Data", systemImage: "externaldrive.badge.checkmark")
            }
        }
        .frame(width: 540, height: 460)
        .environment(\.mvpMaterialFallback, viewModel.preferences.materialFallback)
        .alert("Replace Current Study Database?", isPresented: Binding(
            get: { pendingRestoreURL != nil },
            set: { if !$0 { pendingRestoreURL = nil } }
        )) {
            Button("Cancel", role: .cancel) {
                pendingRestoreURL = nil
            }
            Button("Restore & Replace", role: .destructive) {
                guard let url = pendingRestoreURL else { return }
                pendingRestoreURL = nil
                Task {
                    do {
                        let manifest = try await viewModel.restoreDatabaseBackup(from: url)
                        backupStatusMessage = "Restored backup from \(manifest.createdAt.formatted(date: .abbreviated, time: .shortened))."
                    } catch {
                        backupStatusMessage = "Restore failed: \(error.localizedDescription)"
                    }
                }
            }
        } message: {
            Text("Restoring a .mvpbak bundle replaces your current study database (a safety recovery snapshot of your existing database will be saved automatically before replacement). Original video files on disk are never modified.")
        }
        .onDisappear {
            recordingAction = nil
            viewModel.isRecordingShortcut = false
        }
    }

    private var filteredShortcutActions: [ShortcutAction] {
        let q = shortcutSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return ShortcutAction.allCases.filter { action in
            if let cat = shortcutCategoryFilter, action.category != cat {
                return false
            }
            guard !q.isEmpty else { return true }
            let binding = viewModel.effectiveBinding(for: action).displayLabel.lowercased()
            return action.displayTitle.lowercased().contains(q)
                || action.category.displayTitle.lowercased().contains(q)
                || binding.contains(q)
        }
    }

    private var shortcutEditorTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                TextField("Search commands or shortcuts…", text: $shortcutSearchQuery)
                    .textFieldStyle(.roundedBorder)
                Picker("Category", selection: $shortcutCategoryFilter) {
                    Text("All Categories").tag(ShortcutCategory?.none)
                    ForEach(ShortcutCategory.allCases) { cat in
                        Text(cat.displayTitle).tag(ShortcutCategory?.some(cat))
                    }
                }
                .labelsHidden()
                .frame(width: 140)
            }

            if !viewModel.shortcutConflicts.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(viewModel.shortcutConflicts) { conflict in
                        HStack {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                            Text("Conflict (\(conflict.displayLabel)): \(conflict.actions.map(\.displayTitle).joined(separator: " vs "))")
                                .font(.caption)
                            Spacer()
                            if let extra = conflict.actions.dropFirst().first {
                                Button("Clear \(extra.displayTitle)") {
                                    viewModel.clearCustomShortcut(action: extra)
                                }
                                .controlSize(.mini)
                            }
                        }
                    }
                }
                .padding(8)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            }

            List(filteredShortcutActions) { action in
                let binding = viewModel.effectiveBinding(for: action)
                let isCustom = viewModel.preferences.customShortcuts[action] != nil
                let isRecording = recordingAction == action
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(action.displayTitle)
                            .font(.callout)
                        Text(action.category.displayTitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()

                    Button {
                        if isRecording {
                            recordingAction = nil
                            viewModel.isRecordingShortcut = false
                        } else {
                            recordingAction = action
                            viewModel.isRecordingShortcut = true
                        }
                    } label: {
                        Text(isRecording ? "Press Key…" : binding.displayLabel)
                            .font(.caption.monospaced().weight(.semibold))
                            .frame(minWidth: 88)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(isRecording ? .orange : (isCustom ? .accentColor : .secondary.opacity(0.3)))
                    .controlSize(.small)
                    .accessibilityIdentifier("settings.shortcut.record.\(action.rawValue)")

                    Button("Clear") {
                        recordingAction = nil
                        viewModel.isRecordingShortcut = false
                        viewModel.clearCustomShortcut(action: action)
                    }
                    .controlSize(.mini)
                    .disabled(binding.isUnassigned)

                    if isCustom {
                        Button("Reset") {
                            recordingAction = nil
                            viewModel.isRecordingShortcut = false
                            viewModel.removeCustomShortcut(action: action)
                        }
                        .controlSize(.mini)
                    }
                }
                .padding(.vertical, 2)
            }
            .background {
                if let activeAction = recordingAction {
                    ShortcutKeyCaptureHelper { key, mods in
                        recordingAction = nil
                        viewModel.isRecordingShortcut = false
                        if key == "__CANCEL__" { return }
                        viewModel.updateCustomShortcut(
                            action: activeAction,
                            binding: CustomShortcutBinding(key: key, modifiers: mods)
                        )
                    }
                    .frame(width: 0, height: 0)
                }
            }

            HStack {
                Toggle(
                    "Show shortcut hints in tooltips",
                    isOn: Binding(
                        get: { viewModel.preferences.showShortcutHintsInTooltips },
                        set: { val in viewModel.updatePreferences { $0.showShortcutHintsInTooltips = val } }
                    )
                )
                .font(.caption)
                Spacer()
                Button("Reset All to Defaults") {
                    recordingAction = nil
                    viewModel.isRecordingShortcut = false
                    viewModel.resetShortcutsToDefaults()
                }
                .controlSize(.small)
            }
        }
        .padding(14)
    }
}

private struct ShortcutKeyCaptureHelper: NSViewRepresentable {
    let onCapture: (String, [String]) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onCapture: onCapture)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.start()
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.onCapture = onCapture
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.stop()
    }

    final class Coordinator {
        var onCapture: (String, [String]) -> Void
        private var monitor: Any?

        init(onCapture: @escaping (String, [String]) -> Void) {
            self.onCapture = onCapture
        }

        func start() {
            stop()
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self else { return event }
                if event.keyCode == 53 {
                    self.onCapture("__CANCEL__", [])
                    return nil
                }
                var mods: [String] = []
                if event.modifierFlags.contains(.command) { mods.append("command") }
                if event.modifierFlags.contains(.option) { mods.append("option") }
                if event.modifierFlags.contains(.control) { mods.append("control") }
                if event.modifierFlags.contains(.shift) { mods.append("shift") }
                let key: String
                switch event.keyCode {
                case 49: key = "Space"
                case 123: key = "Left"
                case 124: key = "Right"
                case 125: key = "Down"
                case 126: key = "Up"
                default: key = event.charactersIgnoringModifiers ?? ""
                }
                guard !key.isEmpty else { return nil }
                self.onCapture(key, mods)
                return nil
            }
        }

        func stop() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }
    }
}

@MainActor
public func presentBackupSavePanel(viewModel: PlayerViewModel, onComplete: ((String) -> Void)? = nil) {
    let panel = NSSavePanel()
    panel.canCreateDirectories = true
    panel.nameFieldStringValue = "MacVideoPlayer-StudyBackup.\(DatabaseBackupService.bundleExtension)"
    if panel.runModal() == .OK, let dest = panel.url {
        do {
            let manifest = try viewModel.createDatabaseBackup(at: dest)
            onComplete?("Saved backup v\(manifest.formatVersion) at \(dest.lastPathComponent).")
        } catch {
            onComplete?("Backup failed: \(error.localizedDescription)")
        }
    }
}

@MainActor
public func presentBackupOpenPanel(onSelect: @escaping (URL) -> Void) {
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    if panel.runModal() == .OK, let url = panel.url {
        onSelect(url)
    }
}
