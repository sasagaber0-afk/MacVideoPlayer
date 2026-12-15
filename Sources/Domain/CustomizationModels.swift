import Foundation

public enum AppAccentColorPreference: String, Codable, Sendable, CaseIterable, Identifiable {
    case system
    case blue
    case indigo
    case teal
    case mint
    case orange
    case rose
    case purple

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .system: "System Accent"
        case .blue: "Blue"
        case .indigo: "Indigo"
        case .teal: "Teal"
        case .mint: "Mint"
        case .orange: "Orange"
        case .rose: "Rose"
        case .purple: "Purple"
        }
    }
}

public enum MaterialFallbackPreference: String, Codable, Sendable, CaseIterable, Identifiable {
    case liquidGlass
    case reducedTranslucency

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .liquidGlass: "Native Liquid Glass"
        case .reducedTranslucency: "Reduced Translucency"
        }
    }
}

public enum ScrollWheelBehavior: String, Codable, Sendable, CaseIterable, Identifiable {
    case volume
    case seek
    case disabled

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .volume: "Adjust Volume"
        case .seek: "Seek Timeline"
        case .disabled: "Disabled"
        }
    }
}

public struct PlaybackProfileRecord: Identifiable, Codable, Sendable, Equatable, Hashable {
    public var id: String
    public var name: String
    public var isBuiltIn: Bool
    public var playbackSpeed: Double
    public var preservePitch: Bool
    public var subtitlePresetID: String?
    public var videoPresetID: String?
    public var audioPresetID: String?
    public var layoutMode: WindowLayoutMode
    public var openStudyPanel: Bool
    public var appearance: AppAppearancePreference
    public var accentColor: AppAccentColorPreference
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: String = UUID().uuidString,
        name: String,
        isBuiltIn: Bool = false,
        playbackSpeed: Double = 1.0,
        preservePitch: Bool = true,
        subtitlePresetID: String? = nil,
        videoPresetID: String? = nil,
        audioPresetID: String? = nil,
        layoutMode: WindowLayoutMode = .standard,
        openStudyPanel: Bool = false,
        appearance: AppAppearancePreference = .dark,
        accentColor: AppAccentColorPreference = .system,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.isBuiltIn = isBuiltIn
        self.playbackSpeed = PlaybackSpeedPreset.clamp(playbackSpeed)
        self.preservePitch = preservePitch
        self.subtitlePresetID = subtitlePresetID
        self.videoPresetID = videoPresetID
        self.audioPresetID = audioPresetID
        self.layoutMode = layoutMode
        self.openStudyPanel = openStudyPanel
        self.appearance = appearance
        self.accentColor = accentColor
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public static let builtInProfiles: [PlaybackProfileRecord] = [
        PlaybackProfileRecord(
            id: "builtin.cinema",
            name: "Cinema",
            isBuiltIn: true,
            playbackSpeed: 1.0,
            preservePitch: true,
            subtitlePresetID: "minimal",
            videoPresetID: "standard",
            audioPresetID: "standard",
            layoutMode: .theater,
            openStudyPanel: false,
            appearance: .oled,
            accentColor: .blue
        ),
        PlaybackProfileRecord(
            id: "builtin.lecture",
            name: "Lecture",
            isBuiltIn: true,
            playbackSpeed: 1.25,
            preservePitch: true,
            subtitlePresetID: "english_lecture",
            videoPresetID: "lecture",
            audioPresetID: "lecture",
            layoutMode: .standard,
            openStudyPanel: true,
            appearance: .dark,
            accentColor: .indigo
        ),
        PlaybackProfileRecord(
            id: "builtin.medical_study",
            name: "Medical Study",
            isBuiltIn: true,
            playbackSpeed: 1.5,
            preservePitch: true,
            subtitlePresetID: "medical_lecture",
            videoPresetID: "lecture",
            audioPresetID: "speech",
            layoutMode: .standard,
            openStudyPanel: true,
            appearance: .dark,
            accentColor: .teal
        ),
        PlaybackProfileRecord(
            id: "builtin.minimal",
            name: "Minimal",
            isBuiltIn: true,
            playbackSpeed: 1.0,
            preservePitch: true,
            subtitlePresetID: "minimal",
            videoPresetID: "standard",
            audioPresetID: "standard",
            layoutMode: .minimal,
            openStudyPanel: false,
            appearance: .dark,
            accentColor: .system
        )
    ]
}

public enum ShortcutAction: String, Codable, Sendable, CaseIterable, Identifiable {
    case playPause
    case seekBackward
    case seekForward
    case toggleMute
    case toggleFullscreen
    case toggleStudyMode
    case toggleLibrary
    case toggleMiniPlayer
    case openNetworkStream
    case skipIntroOutro

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .playPause: "Play / Pause"
        case .seekBackward: "Seek Backward"
        case .seekForward: "Seek Forward"
        case .toggleMute: "Mute / Unmute"
        case .toggleFullscreen: "Toggle Fullscreen"
        case .toggleStudyMode: "Toggle Study Mode"
        case .toggleLibrary: "Open Media Library"
        case .toggleMiniPlayer: "Mini Player"
        case .openNetworkStream: "Open Network Stream"
        case .skipIntroOutro: "Skip Intro / Outro"
        }
    }

    public var defaultBinding: CustomShortcutBinding {
        switch self {
        case .playPause: CustomShortcutBinding(key: "Space", modifiers: [])
        case .seekBackward: CustomShortcutBinding(key: "Left", modifiers: [])
        case .seekForward: CustomShortcutBinding(key: "Right", modifiers: [])
        case .toggleMute: CustomShortcutBinding(key: "m", modifiers: [])
        case .toggleFullscreen: CustomShortcutBinding(key: "f", modifiers: [])
        case .toggleStudyMode: CustomShortcutBinding(key: "k", modifiers: ["option", "command"])
        case .toggleLibrary: CustomShortcutBinding(key: "l", modifiers: ["command"])
        case .toggleMiniPlayer: CustomShortcutBinding(key: "m", modifiers: ["control", "command"])
        case .openNetworkStream: CustomShortcutBinding(key: "u", modifiers: ["command"])
        case .skipIntroOutro: CustomShortcutBinding(key: "i", modifiers: ["option"])
        }
    }
}

public struct CustomShortcutBinding: Codable, Sendable, Equatable, Hashable {
    public var key: String
    public var modifiers: [String]

    public init(key: String, modifiers: [String] = []) {
        self.key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        self.modifiers = modifiers.map { $0.lowercased() }.sorted()
    }

    public var normalizedSignature: String {
        let mods = modifiers.joined(separator: "+")
        return "\(mods):\(key.lowercased())"
    }

    public var displayLabel: String {
        var prefix = ""
        if modifiers.contains("control") { prefix += "⌃" }
        if modifiers.contains("option") { prefix += "⌥" }
        if modifiers.contains("shift") { prefix += "⇧" }
        if modifiers.contains("command") { prefix += "⌘" }
        return "\(prefix)\(key.uppercased())"
    }
}

public struct ShortcutConflict: Identifiable, Sendable, Equatable {
    public var id: String { "\(signature):\(actions.map(\.rawValue).joined(separator: ","))" }
    public var signature: String
    public var displayLabel: String
    public var actions: [ShortcutAction]

    public init(signature: String, displayLabel: String, actions: [ShortcutAction]) {
        self.signature = signature
        self.displayLabel = displayLabel
        self.actions = actions
    }
}

public enum ShortcutConflictDetector {
    public static func effectiveBindings(custom: [ShortcutAction: CustomShortcutBinding]) -> [ShortcutAction: CustomShortcutBinding] {
        var result: [ShortcutAction: CustomShortcutBinding] = [:]
        for action in ShortcutAction.allCases {
            result[action] = custom[action] ?? action.defaultBinding
        }
        return result
    }

    public static func conflicts(in bindings: [ShortcutAction: CustomShortcutBinding]) -> [ShortcutConflict] {
        var bySig: [String: (label: String, actions: [ShortcutAction])] = [:]
        for action in ShortcutAction.allCases {
            let binding = bindings[action] ?? action.defaultBinding
            guard !binding.key.isEmpty else { continue }
            let sig = binding.normalizedSignature
            var entry = bySig[sig] ?? (binding.displayLabel, [])
            entry.actions.append(action)
            bySig[sig] = entry
        }
        return bySig.compactMap { sig, value in
            guard value.actions.count > 1 else { return nil }
            return ShortcutConflict(signature: sig, displayLabel: value.label, actions: value.actions)
        }
        .sorted { $0.signature < $1.signature }
    }
}

public enum SleepTimerOption: String, Codable, Sendable, CaseIterable, Identifiable {
    case off
    case minutes15
    case minutes30
    case minutes45
    case minutes60
    case endOfCurrentItem

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .off: "Off"
        case .minutes15: "15 Minutes"
        case .minutes30: "30 Minutes"
        case .minutes45: "45 Minutes"
        case .minutes60: "60 Minutes"
        case .endOfCurrentItem: "End of Current Video"
        }
    }

    public var durationSeconds: TimeInterval? {
        switch self {
        case .off, .endOfCurrentItem: nil
        case .minutes15: 15 * 60
        case .minutes30: 30 * 60
        case .minutes45: 45 * 60
        case .minutes60: 60 * 60
        }
    }
}

public struct MediaSkipRangeRecord: Codable, Sendable, Equatable {
    public var mediaItemID: UUID
    public var introStartSec: TimeInterval?
    public var introEndSec: TimeInterval?
    public var outroStartSec: TimeInterval?
    public var outroEndSec: TimeInterval?
    public var updatedAt: Date

    public init(
        mediaItemID: UUID,
        introStartSec: TimeInterval? = nil,
        introEndSec: TimeInterval? = nil,
        outroStartSec: TimeInterval? = nil,
        outroEndSec: TimeInterval? = nil,
        updatedAt: Date = Date()
    ) {
        self.mediaItemID = mediaItemID
        if let s = introStartSec, let e = introEndSec, s.isFinite, e.isFinite, s >= 0, e > s {
            self.introStartSec = s
            self.introEndSec = e
        } else {
            self.introStartSec = nil
            self.introEndSec = nil
        }
        if let s = outroStartSec, let e = outroEndSec, s.isFinite, e.isFinite, s >= 0, e > s {
            self.outroStartSec = s
            self.outroEndSec = e
        } else {
            self.outroStartSec = nil
            self.outroEndSec = nil
        }
        self.updatedAt = updatedAt
    }

    public func activeSkipTarget(at time: TimeInterval) -> (label: String, targetSec: TimeInterval)? {
        if let s = introStartSec, let e = introEndSec, time >= s && time < e - 0.25 {
            return ("Skip Intro", e)
        }
        if let s = outroStartSec, let e = outroEndSec, time >= s && time < e - 0.25 {
            return ("Skip Outro", e)
        }
        return nil
    }
}
