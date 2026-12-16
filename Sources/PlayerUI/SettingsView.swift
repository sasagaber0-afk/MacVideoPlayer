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

            ShortcutsReferenceListView(customShortcuts: viewModel.preferences.customShortcuts)
                .padding()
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

                Section("Input, Scroll Wheel & Media Keys") {
                    Picker(
                        "Scroll Wheel Over Video",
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

                    Text("System-wide global shortcuts are deferred (requires an Accessibility hotkey daemon outside the App Sandbox).")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Section("Custom In-App Shortcuts") {
                    ForEach(ShortcutAction.allCases) { action in
                        let current = viewModel.preferences.customShortcuts[action] ?? action.defaultBinding
                        HStack(spacing: 8) {
                            Text(action.displayTitle)
                                .font(.caption)
                            Spacer()
                            TextField(
                                "Key",
                                text: Binding(
                                    get: { current.key },
                                    set: { newKey in
                                        let trimmed = String(newKey.trimmingCharacters(in: .whitespaces).prefix(6))
                                        if trimmed.isEmpty {
                                            viewModel.removeCustomShortcut(action: action)
                                        } else {
                                            viewModel.updateCustomShortcut(
                                                action: action,
                                                binding: CustomShortcutBinding(key: trimmed, modifiers: current.modifiers)
                                            )
                                        }
                                    }
                                )
                            )
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 64)
                            Toggle("⌘", isOn: Binding(
                                get: { current.modifiers.contains("command") },
                                set: { on in
                                    var mods = Set(current.modifiers)
                                    if on { mods.insert("command") } else { mods.remove("command") }
                                    viewModel.updateCustomShortcut(action: action, binding: CustomShortcutBinding(key: current.key, modifiers: Array(mods)))
                                }
                            ))
                            .toggleStyle(.button)
                            .controlSize(.mini)
                            Toggle("⌥", isOn: Binding(
                                get: { current.modifiers.contains("option") },
                                set: { on in
                                    var mods = Set(current.modifiers)
                                    if on { mods.insert("option") } else { mods.remove("option") }
                                    viewModel.updateCustomShortcut(action: action, binding: CustomShortcutBinding(key: current.key, modifiers: Array(mods)))
                                }
                            ))
                            .toggleStyle(.button)
                            .controlSize(.mini)
                            if viewModel.preferences.customShortcuts[action] != nil {
                                Button("Reset") {
                                    viewModel.removeCustomShortcut(action: action)
                                }
                                .controlSize(.mini)
                            }
                        }
                    }

                    if !viewModel.shortcutConflicts.isEmpty {
                        Text("Shortcut conflict detected: \(viewModel.shortcutConflicts.map(\.displayLabel).joined(separator: ", "))")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }

                    Button("Reset All Custom Shortcuts to Defaults") {
                        viewModel.resetShortcutsToDefaults()
                    }
                    .font(.caption)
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
