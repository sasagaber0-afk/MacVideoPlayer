import Domain
import SwiftUI

public struct SettingsView: View {
    @ObservedObject public var viewModel: PlayerViewModel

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

            ShortcutsReferenceListView()
                .padding()
                .tabItem {
                    Label("Shortcuts", systemImage: "keyboard")
                }
        }
        .frame(width: 500, height: 380)
    }
}
