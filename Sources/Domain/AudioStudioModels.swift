import Foundation

public struct AudioEqualizerState: Codable, Sendable, Equatable {
    public static let frequenciesHz: [Int] = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    public static let minGainDB: Double = -12.0
    public static let maxGainDB: Double = 12.0

    public var isEnabled: Bool
    public var preampDB: Double
    public var bandGainsDB: [Double]

    public init(
        isEnabled: Bool = false,
        preampDB: Double = 0.0,
        bandGainsDB: [Double] = Array(repeating: 0.0, count: 10)
    ) {
        self.isEnabled = isEnabled
        self.preampDB = Self.clampGain(preampDB)
        var padded = Array(bandGainsDB.prefix(Self.frequenciesHz.count)).map(Self.clampGain)
        while padded.count < Self.frequenciesHz.count {
            padded.append(0.0)
        }
        self.bandGainsDB = padded
    }

    public static func clampGain(_ g: Double) -> Double {
        guard g.isFinite else { return 0.0 }
        let bounded = max(minGainDB, min(maxGainDB, g))
        return (bounded * 10.0).rounded() / 10.0
    }

    public static func formatFrequency(_ hz: Int) -> String {
        hz >= 1000 ? "\(hz / 1000)k" : "\(hz)"
    }

    public var isFlat: Bool {
        abs(preampDB) < 0.05 && bandGainsDB.allSatisfy { abs($0) < 0.05 }
    }

    public mutating func resetToFlat() {
        preampDB = 0.0
        bandGainsDB = Array(repeating: 0.0, count: Self.frequenciesHz.count)
    }
}

public enum SpeechClarityLevel: String, Codable, Sendable, CaseIterable, Identifiable {
    case off
    case mild
    case moderate
    case strong

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .off: "Off"
        case .mild: "Mild"
        case .moderate: "Moderate"
        case .strong: "Strong"
        }
    }

    public var technicalSummary: String {
        switch self {
        case .off: "No voice DSP shaping"
        case .mild: "85 Hz highpass, -2 dB mud cut (320 Hz), +2.5 dB presence (2.8 kHz)"
        case .moderate: "95 Hz highpass, -3.5 dB mud cut, +4 dB presence, gentle 2.5:1 compressor"
        case .strong: "110 Hz highpass, -5 dB mud cut, +5.5 dB presence, 3.2:1 vocal compressor"
        }
    }
}

public enum NoiseReductionLevel: String, Codable, Sendable, CaseIterable, Identifiable {
    case off
    case light
    case moderate
    case strong

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .off: "Off"
        case .light: "Light (6 dB)"
        case .moderate: "Moderate (12 dB)"
        case .strong: "Strong (18 dB)"
        }
    }

    public var reductionDB: Double {
        switch self {
        case .off: 0
        case .light: 6
        case .moderate: 12
        case .strong: 18
        }
    }
}

public enum AudioChannelMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case auto
    case stereo
    case mono

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .auto: "Auto"
        case .stereo: "Stereo"
        case .mono: "Mono Downmix"
        }
    }

    public var mpvValue: String {
        switch self {
        case .auto: "auto-safe"
        case .stereo: "stereo"
        case .mono: "mono"
        }
    }
}

public struct AudioProcessingState: Codable, Sendable, Equatable {
    public var equalizer: AudioEqualizerState
    public var speechClarity: SpeechClarityLevel
    public var isVolumeNormalizationEnabled: Bool
    public var noiseReduction: NoiseReductionLevel
    public var channelMode: AudioChannelMode
    public var isPitchPreserved: Bool
    public var preferredOutputDeviceID: String?

    public init(
        equalizer: AudioEqualizerState = AudioEqualizerState(),
        speechClarity: SpeechClarityLevel = .off,
        isVolumeNormalizationEnabled: Bool = false,
        noiseReduction: NoiseReductionLevel = .off,
        channelMode: AudioChannelMode = .auto,
        isPitchPreserved: Bool = true,
        preferredOutputDeviceID: String? = nil
    ) {
        self.equalizer = equalizer
        self.speechClarity = speechClarity
        self.isVolumeNormalizationEnabled = isVolumeNormalizationEnabled
        self.noiseReduction = noiseReduction
        self.channelMode = channelMode
        self.isPitchPreserved = isPitchPreserved
        self.preferredOutputDeviceID = preferredOutputDeviceID
    }

    public var isDefault: Bool {
        !equalizer.isEnabled &&
        equalizer.isFlat &&
        speechClarity == .off &&
        !isVolumeNormalizationEnabled &&
        noiseReduction == .off &&
        channelMode == .auto &&
        isPitchPreserved &&
        (preferredOutputDeviceID == nil || preferredOutputDeviceID == "auto")
    }

    public var hasActiveDSPFilters: Bool {
        (equalizer.isEnabled && !equalizer.isFlat) ||
        speechClarity != .off ||
        isVolumeNormalizationEnabled ||
        noiseReduction != .off
    }

    public mutating func resetDSP(preserveOutputDevice: Bool = true) {
        let savedDevice = preserveOutputDevice ? preferredOutputDeviceID : nil
        self = AudioProcessingState(preferredOutputDeviceID: savedDevice)
    }
}

/// Builds genuine LGPL FFmpeg `libavfilter` graphs for libmpv `af`.
public enum AudioFilterGraphBuilder {
    public static func buildLavfiGraph(for state: AudioProcessingState) -> String {
        var stages: [String] = []
        var needsLimiter = false

        // 1. Stationary FFT noise reduction (`afftdn`) when requested.
        if state.noiseReduction != .off {
            stages.append(String(format: "afftdn=nr=%.0f:nf=-25:tn=1", state.noiseReduction.reductionDB))
        }

        // 2. Non-AI DSP speech clarity (highpass + mud cut + vocal presence + soft compressor).
        switch state.speechClarity {
        case .off:
            break
        case .mild:
            stages.append("highpass=f=85")
            stages.append("equalizer=f=320:t=q:w=1.2:g=-2.0")
            stages.append("equalizer=f=2800:t=q:w=1.2:g=2.5")
            needsLimiter = true
        case .moderate:
            stages.append("highpass=f=95")
            stages.append("equalizer=f=320:t=q:w=1.2:g=-3.5")
            stages.append("equalizer=f=2800:t=q:w=1.2:g=4.0")
            stages.append("acompressor=threshold=-20dB:ratio=2.5:attack=15:release=180:makeup=1.5")
            needsLimiter = true
        case .strong:
            stages.append("highpass=f=110")
            stages.append("equalizer=f=320:t=q:w=1.2:g=-5.0")
            stages.append("equalizer=f=2800:t=q:w=1.2:g=5.5")
            stages.append("acompressor=threshold=-22dB:ratio=3.2:attack=12:release=160:makeup=2.0")
            needsLimiter = true
        }

        // 3. 10-band parametric EQ + preamp.
        if state.equalizer.isEnabled {
            let preamp = AudioEqualizerState.clampGain(state.equalizer.preampDB)
            if abs(preamp) >= 0.05 {
                stages.append(String(format: "volume=%.1fdB", preamp))
                if preamp > 0 { needsLimiter = true }
            }
            for (idx, hz) in AudioEqualizerState.frequenciesHz.enumerated() where idx < state.equalizer.bandGainsDB.count {
                let g = AudioEqualizerState.clampGain(state.equalizer.bandGainsDB[idx])
                if abs(g) >= 0.05 {
                    stages.append(String(format: "equalizer=f=%d:t=q:w=1.41:g=%.1f", hz, g))
                    if g > 0 { needsLimiter = true }
                }
            }
        }

        // 4. Real-time dynamic volume normalization (`dynaudnorm`).
        if state.isVolumeNormalizationEnabled {
            stages.append("dynaudnorm=f=150:g=15:p=0.90:m=10.0")
            needsLimiter = true
        }

        guard !stages.isEmpty else { return "" }

        // 5. Peak protection limiter whenever any boosting/leveling stage is active.
        if needsLimiter {
            stages.append("alimiter=limit=0.95:attack=5:release=50")
        }

        return "lavfi=[\(stages.joined(separator: ","))]"
    }
}

public struct AudioPreset: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public var name: String
    public let isBuiltIn: Bool
    public var state: AudioProcessingState
    public var updatedAt: Date

    public init(
        id: String = UUID().uuidString,
        name: String,
        isBuiltIn: Bool = false,
        state: AudioProcessingState,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.isBuiltIn = isBuiltIn
        self.state = state
        self.updatedAt = updatedAt
    }

    public static let builtInPresets: [AudioPreset] = [
        AudioPreset(
            id: "builtin.audio.standard",
            name: "Standard",
            isBuiltIn: true,
            state: AudioProcessingState()
        ),
        AudioPreset(
            id: "builtin.audio.speech",
            name: "Speech",
            isBuiltIn: true,
            state: AudioProcessingState(
                equalizer: AudioEqualizerState(
                    isEnabled: true,
                    preampDB: 0,
                    // [31, 62, 125, 250, 500, 1k, 2k, 4k, 8k, 16k]
                    bandGainsDB: [-4.0, -3.0, -1.5, -1.0, 1.0, 3.0, 4.0, 2.5, 0.5, -1.0]
                ),
                speechClarity: .mild
            )
        ),
        AudioPreset(
            id: "builtin.audio.lecture",
            name: "Lecture",
            isBuiltIn: true,
            state: AudioProcessingState(
                equalizer: AudioEqualizerState(
                    isEnabled: true,
                    preampDB: 0,
                    bandGainsDB: [-5.0, -3.5, -2.0, -1.0, 2.0, 3.5, 4.5, 3.0, 1.0, -1.5]
                ),
                speechClarity: .moderate,
                isVolumeNormalizationEnabled: true
            )
        ),
        AudioPreset(
            id: "builtin.audio.headphones",
            name: "Headphones",
            isBuiltIn: true,
            state: AudioProcessingState(
                equalizer: AudioEqualizerState(
                    isEnabled: true,
                    preampDB: -1.0,
                    bandGainsDB: [2.5, 2.0, 1.0, 0.0, 0.0, 0.5, 1.5, 2.0, 2.0, 1.5]
                ),
                channelMode: .stereo
            )
        )
    ]
}

public struct AudioOutputDevice: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let displayName: String
    public let backend: String
    public let isAuto: Bool

    public init(id: String, displayName: String, backend: String, isAuto: Bool = false) {
        self.id = id
        self.displayName = displayName
        self.backend = backend
        self.isAuto = isAuto
    }

    public static func parseMpvDeviceListJSON(_ json: String) -> [AudioOutputDevice] {
        guard let data = json.data(using: .utf8),
              let raw = try? JSONDecoder().decode([RawDevice].self, from: data) else {
            return [AudioOutputDevice(id: "auto", displayName: "System Default (Auto)", backend: "auto", isAuto: true)]
        }

        // Track AVFoundation suffixes so we prefer avfoundation/* over coreaudio/*
        // (on macOS 26/27 CoreAudio AudioUnit rejects stereo channel-layout tag -50).
        let avFoundationSuffixes = Set(
            raw.compactMap { entry -> String? in
                guard entry.name.hasPrefix("avfoundation/") else { return nil }
                return String(entry.name.dropFirst("avfoundation/".count))
            }
        )

        var seen = Set<String>()
        var devices: [AudioOutputDevice] = []
        for entry in raw {
            if entry.name.hasPrefix("coreaudio/") {
                let suffix = String(entry.name.dropFirst("coreaudio/".count))
                if avFoundationSuffixes.contains(suffix) {
                    continue
                }
            }
            guard !seen.contains(entry.name) else { continue }
            seen.insert(entry.name)
            let isAuto = entry.name == "auto"
            let backend = isAuto ? "auto" : String(entry.name.split(separator: "/").first ?? "avfoundation")
            let label = isAuto ? "System Default (Auto)" : entry.description
            devices.append(AudioOutputDevice(id: entry.name, displayName: label, backend: backend, isAuto: isAuto))
        }

        if !devices.contains(where: { $0.isAuto }) {
            devices.insert(AudioOutputDevice(id: "auto", displayName: "System Default (Auto)", backend: "auto", isAuto: true), at: 0)
        }
        return devices
    }

    private struct RawDevice: Decodable {
        let name: String
        let description: String
    }
}
