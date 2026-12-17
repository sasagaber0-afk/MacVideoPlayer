import DesignSystem
import Domain
import SwiftUI

public enum AudioStudioTab: String, CaseIterable, Identifiable {
    case equalizer = "Equalizer"
    case dsp = "DSP & Channels"
    case presets = "Presets"
    case output = "Output"

    public var compactTitle: String {
        switch self {
        case .equalizer: "EQ"
        case .dsp: "DSP"
        case .presets: "Presets"
        case .output: "Output"
        }
    }

    public var systemImage: String {
        switch self {
        case .equalizer: "slider.vertical.3"
        case .dsp: "waveform.path.ecg"
        case .presets: "sparkles.rectangle.stack"
        case .output: "hifispeaker"
        }
    }

    public var id: String { rawValue }
}

public struct AudioStudioView: View {
    @ObservedObject var viewModel: PlayerViewModel
    @State private var customPresetName: String = ""
    @State private var renameTargetID: String?
    @State private var renameDraft: String = ""

    private var selectedTabBinding: Binding<AudioStudioTab> {
        Binding(
            get: { AudioStudioTab(rawValue: viewModel.selectedAudioStudioTabRaw) ?? .equalizer },
            set: { viewModel.selectedAudioStudioTabRaw = $0.rawValue }
        )
    }

    public init(viewModel: PlayerViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        let selectedTab = selectedTabBinding.wrappedValue
        let tabItems = AudioStudioTab.allCases.map { tab in
            NativePanelTabItem(
                tab: tab,
                title: tab.rawValue,
                compactTitle: tab.compactTitle,
                systemImage: tab.systemImage,
                accessibilityID: "audioStudio.tab.\(tab.id)"
            )
        }
        VStack(spacing: 0) {
            header
            Divider()
            NativePanelTabBar(items: tabItems, selection: selectedTabBinding, panelWidth: 344)
                .padding(.horizontal, MVPDesignTokens.Spacing.md)
                .padding(.vertical, MVPDesignTokens.Spacing.sm)
                .accessibilityIdentifier("audioStudio.tabPicker")

            ScrollView {
                VStack(alignment: .leading, spacing: MVPDesignTokens.Spacing.md) {
                    switch selectedTab {
                    case .equalizer: equalizerTab
                    case .dsp: dspTab
                    case .presets: presetsTab
                    case .output: outputTab
                    }
                }
                .padding(MVPDesignTokens.Spacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Divider()
            footer
        }
        .frame(width: 344)
        .frame(maxHeight: .infinity)
        .background(.regularMaterial)
        .clipped()
        .accessibilityIdentifier("player.audioStudio")
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Audio Studio")
                    .font(MVPDesignTokens.Typography.section)
                if viewModel.isAudioProcessingModifiedFromPreset {
                    Text("Modified from preset")
                        .font(.caption2)
                        .foregroundStyle(Color.accentColor)
                } else if viewModel.audioProcessingState.hasActiveDSPFilters {
                    Text("DSP filter graph active")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button {
                viewModel.isAudioStudioPresented = false
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("audioStudio.closeButton")
            .accessibilityLabel("Close Audio Studio")
        }
        .padding(.horizontal, MVPDesignTokens.Spacing.md)
        .padding(.vertical, MVPDesignTokens.Spacing.sm + 2)
    }

    // MARK: - Equalizer

    private var equalizerTab: some View {
        let eq = viewModel.audioProcessingState.equalizer
        return VStack(alignment: .leading, spacing: MVPDesignTokens.Spacing.md) {
            HStack {
                Toggle("10-Band Equalizer", isOn: Binding(
                    get: { eq.isEnabled },
                    set: { viewModel.setEqualizerEnabled($0) }
                ))
                .accessibilityIdentifier("audioStudio.eqEnabledToggle")
                Spacer()
                Button("Flat") {
                    viewModel.resetEqualizerToFlat()
                }
                .controlSize(.small)
                .disabled(eq.isFlat)
                .accessibilityIdentifier("audioStudio.eqFlatButton")
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(String(format: "Preamp: %+.1f dB", eq.preampDB))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("0 dB") {
                        viewModel.setEqualizerPreamp(0)
                    }
                    .font(.caption2)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
                Slider(
                    value: Binding(
                        get: { eq.preampDB },
                        set: { viewModel.setEqualizerPreamp($0) }
                    ),
                    in: AudioEqualizerState.minGainDB...AudioEqualizerState.maxGainDB,
                    step: 0.5
                )
                .accessibilityIdentifier("audioStudio.eqPreampSlider")
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(AudioEqualizerState.frequenciesHz.enumerated()), id: \.offset) { idx, hz in
                    let gain = idx < eq.bandGainsDB.count ? eq.bandGainsDB[idx] : 0
                    HStack(spacing: 8) {
                        Text("\(AudioEqualizerState.formatFrequency(hz)) Hz")
                            .font(.caption.monospacedDigit())
                            .frame(width: 52, alignment: .trailing)
                            .foregroundStyle(.secondary)

                        Slider(
                            value: Binding(
                                get: { idx < viewModel.audioProcessingState.equalizer.bandGainsDB.count ? viewModel.audioProcessingState.equalizer.bandGainsDB[idx] : 0 },
                                set: { viewModel.setEqualizerBand(index: idx, gainDB: $0) }
                            ),
                            in: AudioEqualizerState.minGainDB...AudioEqualizerState.maxGainDB,
                            step: 0.5
                        )
                        .accessibilityIdentifier("audioStudio.eqBand.\(hz)")

                        Text(String(format: "%+.1f", gain))
                            .font(.caption2.monospacedDigit())
                            .frame(width: 38, alignment: .trailing)
                            .foregroundStyle(abs(gain) >= 0.05 && eq.isEnabled ? .primary : .secondary)
                    }
                }
            }
        }
    }

    // MARK: - DSP & Channels

    private var dspTab: some View {
        let audio = viewModel.audioProcessingState
        return VStack(alignment: .leading, spacing: MVPDesignTokens.Spacing.md) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Speech Clarity (DSP Voice Shaping)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Picker("Speech Clarity", selection: Binding(
                    get: { audio.speechClarity },
                    set: { viewModel.setSpeechClarity($0) }
                )) {
                    ForEach(SpeechClarityLevel.allCases) { level in
                        Text(level.displayTitle).tag(level)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityIdentifier("audioStudio.speechClarityPicker")

                Text(audio.speechClarity.technicalSummary)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Toggle("Dynamic Volume Normalization", isOn: Binding(
                    get: { audio.isVolumeNormalizationEnabled },
                    set: { viewModel.setVolumeNormalization($0) }
                ))
                .accessibilityIdentifier("audioStudio.normalizationToggle")

                Text("Applies real-time FFmpeg dynaudnorm + peak limiter (alimiter) to level quiet and loud lecture passages.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("FFT Noise Reduction")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Picker("Noise Reduction", selection: Binding(
                    get: { audio.noiseReduction },
                    set: { viewModel.setNoiseReduction($0) }
                )) {
                    ForEach(NoiseReductionLevel.allCases) { level in
                        Text(level.displayTitle).tag(level)
                    }
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("audioStudio.noiseReductionPicker")

                Text("Uses stationary spectral subtraction (afftdn). Keep Off for music; Mild/Moderate for room hum or fan noise.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("Channel Routing & Pitch")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Picker("Channels", selection: Binding(
                    get: { audio.channelMode },
                    set: { viewModel.setAudioChannelMode($0) }
                )) {
                    ForEach(AudioChannelMode.allCases) { mode in
                        Text(mode.displayTitle).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityIdentifier("audioStudio.channelModePicker")

                Toggle("Preserve Pitch at Speed Changes", isOn: Binding(
                    get: { audio.isPitchPreserved },
                    set: { nextVal in
                        Task { await viewModel.setAudioStudioPitchPreservation(nextVal) }
                    }
                ))
                .accessibilityIdentifier("audioStudio.pitchToggle")
            }
        }
    }

    // MARK: - Presets

    private var presetsTab: some View {
        VStack(alignment: .leading, spacing: MVPDesignTokens.Spacing.sm) {
            Text("Audio Presets")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            ForEach(viewModel.audioPresets) { preset in
                HStack(spacing: 8) {
                    Button {
                        viewModel.applyAudioPreset(preset)
                    } label: {
                        HStack {
                            Image(systemName: viewModel.activeAudioPresetID == preset.id ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(viewModel.activeAudioPresetID == preset.id ? Color.accentColor : .secondary)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(preset.name)
                                    .font(.callout.weight(.medium))
                                Text("Clarity: \(preset.state.speechClarity.displayTitle) · Norm: \(preset.state.isVolumeNormalizationEnabled ? "On" : "Off")")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("audioStudio.preset.\(preset.id)")

                    if !preset.isBuiltIn {
                        Button {
                            renameTargetID = preset.id
                            renameDraft = preset.name
                        } label: {
                            Image(systemName: "pencil").font(.caption)
                        }
                        .buttonStyle(.plain)

                        Button(role: .destructive) {
                            viewModel.deleteCustomAudioPreset(id: preset.id)
                        } label: {
                            Image(systemName: "trash").font(.caption)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 3)
            }

            if let targetID = renameTargetID {
                HStack {
                    TextField("Preset name", text: $renameDraft)
                        .textFieldStyle(.roundedBorder)
                    Button("Save") {
                        viewModel.renameCustomAudioPreset(id: targetID, newName: renameDraft)
                        renameTargetID = nil
                    }
                    .controlSize(.small)
                }
            }

            Divider()

            HStack {
                TextField("New custom audio preset…", text: $customPresetName)
                    .textFieldStyle(.roundedBorder)
                Button("Save") {
                    viewModel.saveCustomAudioPreset(name: customPresetName)
                    customPresetName = ""
                }
                .disabled(customPresetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .controlSize(.small)
                .accessibilityIdentifier("audioStudio.savePresetButton")
            }

            Button("Restore Built-in Presets") {
                viewModel.restoreBuiltInAudioPresets()
            }
            .font(.caption)
            .buttonStyle(.link)
        }
    }

    // MARK: - Output Device

    private var outputTab: some View {
        VStack(alignment: .leading, spacing: MVPDesignTokens.Spacing.sm) {
            HStack {
                Text("CoreAudio Output Devices")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    Task { await viewModel.refreshAudioOutputDevices() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                        .font(.caption)
                }
                .controlSize(.small)
                .accessibilityIdentifier("audioStudio.refreshDevicesButton")
            }

            if viewModel.audioOutputDevices.isEmpty {
                Text("No audio output devices reported yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(viewModel.audioOutputDevices) { device in
                    Button {
                        Task { await viewModel.selectAudioOutputDevice(device.id) }
                    } label: {
                        HStack {
                            Image(systemName: viewModel.activeAudioOutputDeviceID == device.id ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(viewModel.activeAudioOutputDeviceID == device.id ? Color.accentColor : .secondary)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(device.displayName)
                                    .font(.callout)
                                Text(device.id)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.vertical, 3)
                    .accessibilityIdentifier("audioStudio.device.\(device.id)")
                }
            }

            Divider()

            Text("Uses libmpv CoreAudio/AVFoundation device routing. Unavailable saved devices automatically fall back to System Default.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var footer: some View {
        HStack {
            Button("Reset All") {
                viewModel.resetAllAudioStudio()
            }
            .controlSize(.small)
            .accessibilityIdentifier("audioStudio.resetAllButton")

            Spacer()

            Button("Save Profile") {
                viewModel.saveCurrentAudioStateAsProfile()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .accessibilityIdentifier("audioStudio.saveProfileButton")
        }
        .padding(.horizontal, MVPDesignTokens.Spacing.md)
        .padding(.vertical, MVPDesignTokens.Spacing.sm)
    }
}
