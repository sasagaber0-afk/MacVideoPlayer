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

public enum ShortcutCategory: String, Codable, Sendable, CaseIterable, Identifiable {
    case playback = "Playback"
    case study = "Study"
    case timeline = "Timeline"
    case video = "Video"
    case audio = "Audio"
    case subtitles = "Subtitles"
    case library = "Library"
    case window = "Window"

    public var id: String { rawValue }
    public var displayTitle: String { rawValue }

    public var systemImage: String {
        switch self {
        case .playback: "play.circle"
        case .study: "books.vertical"
        case .timeline: "timeline.selection"
        case .video: "slider.horizontal.3"
        case .audio: "waveform"
        case .subtitles: "captions.bubble"
        case .library: "film.stack"
        case .window: "macwindow"
        }
    }
}

public enum TrackpadGestureMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case directManipulation
    case scrollToZoom

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .directManipulation: "Direct Manipulation (Scroll Pans, Pinch Zooms)"
        case .scrollToZoom: "Scroll to Zoom (Vertical Scroll Zooms, Horizontal Pans)"
        }
    }

    public var summaryDescription: String {
        switch self {
        case .directManipulation:
            "Two-finger scroll pans zoomed video in both axes; pinch zooms continuously."
        case .scrollToZoom:
            "Two-finger vertical scroll zooms continuously, horizontal scroll pans, and Option+scroll or drag pans vertically."
        }
    }
}

public struct FloatingToolboxLayout: Codable, Sendable, Equatable {
    public static let defaultWidth: Double = 740
    public static let minWidth: Double = 340
    public static let compactFloorWidth: Double = 220
    public static let maxWidth: Double = 980
    public static let defaultSafeInset: CGFloat = 12
    public static let `default` = FloatingToolboxLayout()

    public var normalizedCenterX: Double
    public var normalizedCenterY: Double
    public var width: Double
    public var isDocked: Bool
    public var isLocked: Bool

    public init(
        normalizedCenterX: Double = 0.5,
        normalizedCenterY: Double = 0.90,
        width: Double = FloatingToolboxLayout.defaultWidth,
        isDocked: Bool = true,
        isLocked: Bool = false
    ) {
        self.normalizedCenterX = Self.clampNormalized(normalizedCenterX, fallback: 0.5)
        self.normalizedCenterY = Self.clampNormalized(normalizedCenterY, fallback: 0.90)
        self.width = Self.clampWidth(width)
        self.isDocked = isDocked
        self.isLocked = isLocked
    }

    public static func clampNormalized(_ value: Double, fallback: Double = 0.5) -> Double {
        guard value.isFinite else { return fallback }
        return max(0.05, min(0.95, value))
    }

    public static func clampWidth(_ value: Double) -> Double {
        guard value.isFinite else { return defaultWidth }
        return max(minWidth, min(maxWidth, value))
    }

    /// Computes a responsive toolbox width that never exceeds the available canvas width.
    public static func resolvedWidth(
        requested: Double,
        canvasWidth: CGFloat,
        safeInset: CGFloat = defaultSafeInset
    ) -> CGFloat {
        let safeCanvas = max(1, canvasWidth)
        let available = max(1, safeCanvas - safeInset * 2)
        let clampedRequested = CGFloat(clampWidth(requested))
        if available >= CGFloat(minWidth) {
            return min(available, clampedRequested)
        }
        // Narrow canvas adaptation: never exceed available canvas width, never invert bounds.
        let narrowFloor = min(available, CGFloat(compactFloorWidth))
        return max(narrowFloor, min(available, safeCanvas - 8))
    }

    public static func clampedPoint(
        _ rawCenter: CGPoint,
        toolboxSize: CGSize,
        in canvasSize: CGSize,
        safeInset: CGFloat = defaultSafeInset
    ) -> CGPoint {
        let w = max(1, canvasSize.width)
        let h = max(1, canvasSize.height)
        let insetX = min(safeInset, max(0, (w - 1) * 0.5))
        let insetY = min(safeInset, max(0, (h - 1) * 0.5))
        let halfW = min(max(0, w * 0.5 - insetX), max(0, toolboxSize.width * 0.5))
        let halfH = min(max(0, h * 0.5 - insetY), max(0, toolboxSize.height * 0.5))
        let minX = insetX + halfW
        let maxX = max(minX, w - insetX - halfW)
        let minY = insetY + halfH
        let maxY = max(minY, h - insetY - halfH)
        return CGPoint(
            x: max(minX, min(maxX, rawCenter.x)),
            y: max(minY, min(maxY, rawCenter.y))
        )
    }

    public static func clampedCenter(
        for layout: FloatingToolboxLayout,
        toolboxSize: CGSize,
        in canvasSize: CGSize,
        safeInset: CGFloat = defaultSafeInset
    ) -> CGPoint {
        let w = max(1, canvasSize.width)
        let h = max(1, canvasSize.height)
        let insetY = min(safeInset, max(0, (h - 1) * 0.5))
        let halfH = min(max(0, h * 0.5 - insetY), max(0, toolboxSize.height * 0.5))
        let rawX = layout.isDocked ? w * 0.5 : CGFloat(layout.normalizedCenterX) * w
        let rawY = layout.isDocked ? (h - insetY - halfH) : CGFloat(layout.normalizedCenterY) * h
        return clampedPoint(
            CGPoint(x: rawX, y: rawY),
            toolboxSize: toolboxSize,
            in: canvasSize,
            safeInset: safeInset
        )
    }
}

public enum ShortcutAction: String, Codable, Sendable, CaseIterable, Identifiable {
    // Playback (preserve all existing RC6 rawValues!)
    case playPause
    case stopPlayback
    case seekBackward
    case seekForward
    case seekBackwardLong
    case seekForwardLong
    case previousMedia
    case nextMedia
    case stepFrameBackward
    case stepFrameForward
    case volumeUp
    case volumeDown
    case toggleMute
    case speedIncrease
    case speedDecrease
    case speedReset
    case cycleABLoop
    case clearABLoop
    case skipIntroOutro

    // Study
    case toggleStudyMode
    case showStudyNotes
    case showStudyTranscript
    case showStudyBookmarks
    case showStudyChapters
    case showStudyQuestionsCards
    case showStudyReviewQueue
    case showStudyNotebook
    case toggleNotebookFullWindow
    case quickBookmark
    case newTimestampedNote
    case addUserChapter
    case addQuestionMarker
    case createFlashcard
    case repeatTranscriptSegment
    case openBlindReview
    case toggleStudyTimer
    case importTranscript

    // Timeline
    case previousTimelineMarker
    case nextTimelineMarker
    case timelineZoomIn
    case timelineZoomOut
    case resetTimelineZoom

    // Video
    case zoomIn
    case zoomOut
    case panLeft
    case panRight
    case panUp
    case panDown
    case resetZoomAndPan
    case fitToWindow
    case toggleFillWindow
    case zoomOriginal100
    case rotateClockwise
    case toggleVideoStudio
    case captureScreenshot

    // Audio
    case toggleAudioStudio

    // Subtitles
    case toggleSubtitles
    case toggleSubtitleStudio
    case loadExternalSubtitle
    case toggleSyncDelay

    // Library
    case toggleLibrary
    case openNetworkStream
    case toggleQueue

    // Window & Navigation
    case toggleTheaterMode
    case toggleMinimalMode
    case toggleSidebarInspector
    case restoreStandardLayout
    case toggleFullscreen
    case toggleMiniPlayer
    case toggleControlsVisibility
    case resetToolboxPosition
    case toggleShortcutsGuide

    public var id: String { rawValue }

    public var category: ShortcutCategory {
        switch self {
        case .playPause, .stopPlayback, .seekBackward, .seekForward, .seekBackwardLong, .seekForwardLong,
             .previousMedia, .nextMedia, .stepFrameBackward, .stepFrameForward, .volumeUp, .volumeDown,
             .toggleMute, .speedIncrease, .speedDecrease, .speedReset, .cycleABLoop, .clearABLoop, .skipIntroOutro:
            return .playback
        case .toggleStudyMode, .showStudyNotes, .showStudyTranscript, .showStudyBookmarks, .showStudyChapters,
             .showStudyQuestionsCards, .showStudyReviewQueue, .showStudyNotebook, .toggleNotebookFullWindow,
             .quickBookmark, .newTimestampedNote, .addUserChapter,
             .addQuestionMarker, .createFlashcard, .repeatTranscriptSegment, .openBlindReview, .toggleStudyTimer,
             .importTranscript:
            return .study
        case .previousTimelineMarker, .nextTimelineMarker, .timelineZoomIn, .timelineZoomOut, .resetTimelineZoom:
            return .timeline
        case .zoomIn, .zoomOut, .panLeft, .panRight, .panUp, .panDown, .resetZoomAndPan, .fitToWindow,
             .toggleFillWindow, .zoomOriginal100, .rotateClockwise, .toggleVideoStudio, .captureScreenshot:
            return .video
        case .toggleAudioStudio:
            return .audio
        case .toggleSubtitles, .toggleSubtitleStudio, .loadExternalSubtitle, .toggleSyncDelay:
            return .subtitles
        case .toggleLibrary, .openNetworkStream, .toggleQueue:
            return .library
        case .toggleTheaterMode, .toggleMinimalMode, .toggleSidebarInspector, .restoreStandardLayout,
             .toggleFullscreen, .toggleMiniPlayer, .toggleControlsVisibility, .resetToolboxPosition, .toggleShortcutsGuide:
            return .window
        }
    }

    public var displayTitle: String {
        switch self {
        case .playPause: "Play / Pause"
        case .stopPlayback: "Stop Playback"
        case .seekBackward: "Seek Backward"
        case .seekForward: "Seek Forward"
        case .seekBackwardLong: "Seek Backward (Long)"
        case .seekForwardLong: "Seek Forward (Long)"
        case .previousMedia: "Previous Media"
        case .nextMedia: "Next Media"
        case .stepFrameBackward: "Previous Frame"
        case .stepFrameForward: "Next Frame"
        case .volumeUp: "Volume Up"
        case .volumeDown: "Volume Down"
        case .toggleMute: "Mute / Unmute"
        case .speedIncrease: "Increase Speed (+0.05×)"
        case .speedDecrease: "Decrease Speed (−0.05×)"
        case .speedReset: "Reset Speed (1.0×)"
        case .cycleABLoop: "Cycle A–B Loop"
        case .clearABLoop: "Clear A–B Loop"
        case .skipIntroOutro: "Skip Intro / Outro"
        case .toggleStudyMode: "Toggle Study Workspace"
        case .showStudyNotes: "Show Study Notes"
        case .showStudyTranscript: "Show Transcript"
        case .showStudyBookmarks: "Show Bookmarks"
        case .showStudyChapters: "Show Chapters"
        case .showStudyQuestionsCards: "Show Questions & Cards"
        case .showStudyReviewQueue: "Show Review Queue"
        case .showStudyNotebook: "Show Study Notebook"
        case .toggleNotebookFullWindow: "Toggle Full-Window Notebook"
        case .quickBookmark: "Quick Bookmark"
        case .newTimestampedNote: "New Timestamped Note"
        case .addUserChapter: "Add User Chapter"
        case .addQuestionMarker: "Add Question Marker"
        case .createFlashcard: "Create Manual Flashcard"
        case .repeatTranscriptSegment: "Repeat Selected Transcript Segment"
        case .openBlindReview: "Open Blind Review"
        case .toggleStudyTimer: "Start / Pause Study Timer"
        case .importTranscript: "Import Transcript…"
        case .previousTimelineMarker: "Previous Timeline Marker"
        case .nextTimelineMarker: "Next Timeline Marker"
        case .timelineZoomIn: "Timeline Zoom In"
        case .timelineZoomOut: "Timeline Zoom Out"
        case .resetTimelineZoom: "Reset Timeline Zoom"
        case .zoomIn: "Zoom In"
        case .zoomOut: "Zoom Out"
        case .panLeft: "Pan Left"
        case .panRight: "Pan Right"
        case .panUp: "Pan Up"
        case .panDown: "Pan Down"
        case .resetZoomAndPan: "Reset Zoom & Pan"
        case .fitToWindow: "Fit to Window"
        case .toggleFillWindow: "Fill Window"
        case .zoomOriginal100: "100% Original Size"
        case .rotateClockwise: "Rotate 90° Clockwise"
        case .toggleVideoStudio: "Toggle Video Studio"
        case .captureScreenshot: "Capture Screenshot"
        case .toggleAudioStudio: "Toggle Audio Studio"
        case .toggleSubtitles: "Toggle Subtitles"
        case .toggleSubtitleStudio: "Toggle Subtitle Studio"
        case .loadExternalSubtitle: "Load External Subtitle…"
        case .toggleSyncDelay: "Toggle Audio / Subtitle Sync"
        case .toggleLibrary: "Open Media Library"
        case .openNetworkStream: "Open Network Stream…"
        case .toggleQueue: "Toggle Up Next Queue"
        case .toggleTheaterMode: "Toggle Theater Mode"
        case .toggleMinimalMode: "Toggle Minimal Mode"
        case .toggleSidebarInspector: "Toggle Sidebar / Inspector"
        case .restoreStandardLayout: "Restore Standard Layout"
        case .toggleFullscreen: "Toggle Fullscreen"
        case .toggleMiniPlayer: "Mini Player"
        case .toggleControlsVisibility: "Show / Hide Playback Controls"
        case .resetToolboxPosition: "Reset Floating Toolbox Position"
        case .toggleShortcutsGuide: "Show / Hide Shortcuts Guide"
        }
    }

    public var defaultBinding: CustomShortcutBinding {
        switch self {
        case .playPause: CustomShortcutBinding(key: "Space", modifiers: [])
        case .stopPlayback: CustomShortcutBinding(key: ".", modifiers: ["command"])
        case .seekBackward: CustomShortcutBinding(key: "Left", modifiers: [])
        case .seekForward: CustomShortcutBinding(key: "Right", modifiers: [])
        case .seekBackwardLong: CustomShortcutBinding(key: "Left", modifiers: ["shift"])
        case .seekForwardLong: CustomShortcutBinding(key: "Right", modifiers: ["shift"])
        case .previousMedia: CustomShortcutBinding(key: "Left", modifiers: ["option", "command"])
        case .nextMedia: CustomShortcutBinding(key: "Right", modifiers: ["option", "command"])
        case .stepFrameBackward: CustomShortcutBinding(key: ",", modifiers: [])
        case .stepFrameForward: CustomShortcutBinding(key: ".", modifiers: [])
        case .volumeUp: CustomShortcutBinding(key: "Up", modifiers: [])
        case .volumeDown: CustomShortcutBinding(key: "Down", modifiers: [])
        case .toggleMute: CustomShortcutBinding(key: "m", modifiers: [])
        case .speedIncrease: CustomShortcutBinding(key: "]", modifiers: [])
        case .speedDecrease: CustomShortcutBinding(key: "[", modifiers: [])
        case .speedReset: CustomShortcutBinding(key: "\\", modifiers: [])
        case .cycleABLoop: CustomShortcutBinding(key: "l", modifiers: [])
        case .clearABLoop: CustomShortcutBinding(key: "l", modifiers: ["shift"])
        case .skipIntroOutro: CustomShortcutBinding(key: "i", modifiers: ["option"])
        case .toggleStudyMode: CustomShortcutBinding(key: "k", modifiers: ["option", "command"])
        case .showStudyNotes: CustomShortcutBinding(key: "1", modifiers: ["control"])
        case .showStudyTranscript: CustomShortcutBinding(key: "2", modifiers: ["control"])
        case .showStudyBookmarks: CustomShortcutBinding(key: "3", modifiers: ["control"])
        case .showStudyChapters: CustomShortcutBinding(key: "4", modifiers: ["control"])
        case .showStudyQuestionsCards: CustomShortcutBinding(key: "5", modifiers: ["control"])
        case .showStudyReviewQueue: CustomShortcutBinding(key: "6", modifiers: ["control"])
        case .showStudyNotebook: CustomShortcutBinding(key: "7", modifiers: ["control"])
        case .toggleNotebookFullWindow: CustomShortcutBinding(key: "n", modifiers: [])
        case .quickBookmark: CustomShortcutBinding(key: "b", modifiers: ["command"])
        case .newTimestampedNote: CustomShortcutBinding(key: "n", modifiers: ["option", "command"])
        case .addUserChapter: CustomShortcutBinding(key: "c", modifiers: ["option", "command"])
        case .addQuestionMarker: CustomShortcutBinding(key: "j", modifiers: ["option", "command"])
        case .createFlashcard: CustomShortcutBinding(key: "f", modifiers: ["option", "command"])
        case .repeatTranscriptSegment: CustomShortcutBinding(key: "r", modifiers: ["option"])
        case .openBlindReview: CustomShortcutBinding(key: "b", modifiers: ["option", "command"])
        case .toggleStudyTimer: CustomShortcutBinding(key: "p", modifiers: ["option", "command"])
        case .importTranscript: CustomShortcutBinding(key: "t", modifiers: ["shift", "option", "command"])
        case .previousTimelineMarker: CustomShortcutBinding(key: "[", modifiers: ["option"])
        case .nextTimelineMarker: CustomShortcutBinding(key: "]", modifiers: ["option"])
        case .timelineZoomIn: CustomShortcutBinding(key: "=", modifiers: ["shift"])
        case .timelineZoomOut: CustomShortcutBinding(key: "-", modifiers: ["shift"])
        case .resetTimelineZoom: CustomShortcutBinding(key: "0", modifiers: ["shift"])
        case .zoomIn: CustomShortcutBinding(key: "=", modifiers: ["command"])
        case .zoomOut: CustomShortcutBinding(key: "-", modifiers: ["command"])
        case .panLeft: CustomShortcutBinding(key: "Left", modifiers: ["control", "option"])
        case .panRight: CustomShortcutBinding(key: "Right", modifiers: ["control", "option"])
        case .panUp: CustomShortcutBinding(key: "Up", modifiers: ["control", "option"])
        case .panDown: CustomShortcutBinding(key: "Down", modifiers: ["control", "option"])
        case .resetZoomAndPan: CustomShortcutBinding(key: "0", modifiers: ["command"])
        case .fitToWindow: CustomShortcutBinding(key: "1", modifiers: ["option", "command"])
        case .toggleFillWindow: CustomShortcutBinding(key: "2", modifiers: ["option", "command"])
        case .zoomOriginal100: CustomShortcutBinding(key: "3", modifiers: ["option", "command"])
        case .rotateClockwise: CustomShortcutBinding(key: "r", modifiers: ["option", "command"])
        case .toggleVideoStudio: CustomShortcutBinding(key: "v", modifiers: ["option", "command"])
        case .captureScreenshot: CustomShortcutBinding(key: "s", modifiers: ["shift", "command"])
        case .toggleAudioStudio: CustomShortcutBinding(key: "a", modifiers: ["option", "command"])
        case .toggleSubtitles: CustomShortcutBinding(key: "s", modifiers: [])
        case .toggleSubtitleStudio: CustomShortcutBinding(key: "s", modifiers: ["option", "command"])
        case .loadExternalSubtitle: CustomShortcutBinding(key: "o", modifiers: ["option", "command"])
        case .toggleSyncDelay: CustomShortcutBinding(key: "d", modifiers: [])
        case .toggleLibrary: CustomShortcutBinding(key: "l", modifiers: ["command"])
        case .openNetworkStream: CustomShortcutBinding(key: "u", modifiers: ["command"])
        case .toggleQueue: CustomShortcutBinding(key: "q", modifiers: ["option", "command"])
        case .toggleTheaterMode: CustomShortcutBinding(key: "t", modifiers: ["option", "command"])
        case .toggleMinimalMode: CustomShortcutBinding(key: "m", modifiers: ["option", "command"])
        case .toggleSidebarInspector: CustomShortcutBinding(key: "i", modifiers: ["option", "command"])
        case .restoreStandardLayout: CustomShortcutBinding(key: "0", modifiers: ["shift", "option", "command"])
        case .toggleFullscreen: CustomShortcutBinding(key: "f", modifiers: [])
        case .toggleMiniPlayer: CustomShortcutBinding(key: "m", modifiers: ["control", "command"])
        case .toggleControlsVisibility: CustomShortcutBinding(key: "h", modifiers: [])
        case .resetToolboxPosition: CustomShortcutBinding(key: "0", modifiers: ["option", "command"])
        case .toggleShortcutsGuide: CustomShortcutBinding(key: "/", modifiers: ["command"])
        }
    }
}

public struct CustomShortcutBinding: Codable, Sendable, Equatable, Hashable {
    public static let unassigned = CustomShortcutBinding(key: "", modifiers: [])

    /// Maps physical macOS ANSI hardware keyCodes to canonical English key names so
    /// keyboard shortcuts work identically on Arabic, English, or any other input layout.
    public static func canonicalKey(forKeyCode keyCode: UInt16, fallbackCharacters: String?) -> String {
        switch keyCode {
        // Letters (ANSI physical layout)
        case 0: return "a"
        case 1: return "s"
        case 2: return "d"
        case 3: return "f"
        case 4: return "h"
        case 5: return "g"
        case 6: return "z"
        case 7: return "x"
        case 8: return "c"
        case 9: return "v"
        case 11: return "b"
        case 12: return "q"
        case 13: return "w"
        case 14: return "e"
        case 15: return "r"
        case 16: return "y"
        case 17: return "t"
        case 31: return "o"
        case 32: return "u"
        case 34: return "i"
        case 35: return "p"
        case 37: return "l"
        case 38: return "j"
        case 40: return "k"
        case 45: return "n"
        case 46: return "m"
        // Digits
        case 18: return "1"
        case 19: return "2"
        case 20: return "3"
        case 21: return "4"
        case 22: return "6"
        case 23: return "5"
        case 25: return "9"
        case 26: return "7"
        case 28: return "8"
        case 29: return "0"
        // Punctuation
        case 24: return "="
        case 27: return "-"
        case 30: return "]"
        case 33: return "["
        case 39: return "'"
        case 41: return ";"
        case 42: return "\\"
        case 43: return ","
        case 44: return "/"
        case 47: return "."
        case 50: return "`"
        // Navigation & Special
        case 36: return "Return"
        case 48: return "Tab"
        case 49: return "Space"
        case 123: return "Left"
        case 124: return "Right"
        case 125: return "Down"
        case 126: return "Up"
        default:
            return fallbackCharacters ?? ""
        }
    }

    public var key: String
    public var modifiers: [String]

    public init(key: String, modifiers: [String] = []) {
        self.key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        self.modifiers = Array(Set(modifiers.map { $0.lowercased() })).sorted()
    }

    public var isUnassigned: Bool {
        key.isEmpty
    }

    public var normalizedSignature: String {
        guard !key.isEmpty else { return "" }
        let mods = modifiers.joined(separator: "+")
        return "\(mods):\(key.lowercased())"
    }

    public var displayLabel: String {
        guard !key.isEmpty else { return "Unassigned" }
        var prefix = ""
        if modifiers.contains("control") { prefix += "⌃" }
        if modifiers.contains("option") { prefix += "⌥" }
        if modifiers.contains("shift") { prefix += "⇧" }
        if modifiers.contains("command") { prefix += "⌘" }
        let keyLabel: String
        switch key.lowercased() {
        case "space": keyLabel = "Space"
        case "left": keyLabel = "←"
        case "right": keyLabel = "→"
        case "up": keyLabel = "↑"
        case "down": keyLabel = "↓"
        default: keyLabel = key.uppercased()
        }
        return "\(prefix)\(keyLabel)"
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
