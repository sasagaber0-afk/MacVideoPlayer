import Foundation

public enum PlaybackSpeedPreset {
    public static let presets: [Double] = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0]
    public static let minRate: Double = 0.25
    public static let maxRate: Double = 4.0
    public static let fineStep: Double = 0.05
    public static let coarseStep: Double = 0.25

    public static func clamp(_ rate: Double) -> Double {
        guard rate.isFinite else { return 1.0 }
        let clamped = max(minRate, min(maxRate, rate))
        return (clamped * 100.0).rounded() / 100.0
    }

    public static func step(from current: Double, delta: Double) -> Double {
        clamp(current + delta)
    }

    public static func format(_ rate: Double) -> String {
        let normalized = clamp(rate)
        let scaled10 = (normalized * 10.0).rounded()
        if abs(normalized * 10.0 - scaled10) < 0.01 {
            return String(format: "%.1f×", normalized)
        }
        return String(format: "%.2f×", normalized)
    }
}

public enum WindowLayoutMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case standard
    case theater
    case minimal
    case miniPlayer

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .standard: "Standard"
        case .theater: "Theater"
        case .minimal: "Minimal"
        case .miniPlayer: "Mini Player"
        }
    }

    public var systemImage: String {
        switch self {
        case .standard: "rectangle"
        case .theater: "rectangle.inset.filled"
        case .minimal: "rectangle.dashed"
        case .miniPlayer: "pip.enter"
        }
    }
}

public enum RepeatMode: String, Codable, Sendable, CaseIterable {
    case off
    case one
    case all

    public func next() -> RepeatMode {
        switch self {
        case .off: .all
        case .all: .one
        case .one: .off
        }
    }

    public var displayTitle: String {
        switch self {
        case .off: "Repeat Off"
        case .all: "Repeat All"
        case .one: "Repeat One"
        }
    }

    public var systemImage: String {
        switch self {
        case .off: "repeat"
        case .all: "repeat"
        case .one: "repeat.1"
        }
    }
}

public enum AppAppearancePreference: String, Codable, Sendable, CaseIterable, Identifiable {
    case system
    case dark
    case oled
    case light

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .system: "System"
        case .dark: "Dark"
        case .oled: "OLED Pure Black"
        case .light: "Light"
        }
    }
}

public struct QueueItem: Identifiable, Sendable, Equatable, Codable {
    public let id: UUID
    public let url: URL
    public let title: String
    public var duration: TimeInterval

    public init(id: UUID = UUID(), url: URL, title: String? = nil, duration: TimeInterval = 0) {
        self.id = id
        self.url = url
        self.title = title ?? url.lastPathComponent
        self.duration = duration
    }
}

public struct PlaybackQueueState: Sendable, Equatable {
    public private(set) var items: [QueueItem]
    public private(set) var currentIndex: Int?
    public var repeatMode: RepeatMode
    public var isShuffleEnabled: Bool

    public init(
        items: [QueueItem] = [],
        currentIndex: Int? = nil,
        repeatMode: RepeatMode = .off,
        isShuffleEnabled: Bool = false
    ) {
        self.items = items
        if let currentIndex, items.indices.contains(currentIndex) {
            self.currentIndex = currentIndex
        } else {
            self.currentIndex = nil
        }
        self.repeatMode = repeatMode
        self.isShuffleEnabled = isShuffleEnabled
    }

    public var currentItem: QueueItem? {
        guard let idx = currentIndex, items.indices.contains(idx) else { return nil }
        return items[idx]
    }

    public var hasNext: Bool {
        guard !items.isEmpty else { return false }
        if repeatMode != .off || isShuffleEnabled { return true }
        guard let idx = currentIndex else { return !items.isEmpty }
        return idx + 1 < items.count
    }

    public var hasPrevious: Bool {
        guard !items.isEmpty else { return false }
        if repeatMode == .all { return true }
        guard let idx = currentIndex else { return false }
        return idx > 0
    }

    public mutating func setQueue(_ newItems: [QueueItem], startAt index: Int = 0) {
        items = newItems
        currentIndex = newItems.indices.contains(index) ? index : (newItems.isEmpty ? nil : 0)
    }

    public mutating func enqueue(_ newItems: [QueueItem]) {
        guard !newItems.isEmpty else { return }
        items.append(contentsOf: newItems)
        if currentIndex == nil {
            currentIndex = 0
        }
    }

    public mutating func remove(at index: Int) {
        guard items.indices.contains(index) else { return }
        items.remove(at: index)
        guard let cur = currentIndex else { return }
        if items.isEmpty {
            currentIndex = nil
        } else if index < cur {
            currentIndex = cur - 1
        } else if index == cur {
            currentIndex = min(cur, items.count - 1)
        }
    }

    public mutating func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        let currentID = currentItem?.id
        var moving: [QueueItem] = []
        for idx in source.sorted(by: >) {
            if items.indices.contains(idx) {
                moving.insert(items.remove(at: idx), at: 0)
            }
        }
        let adjustedDest = min(items.count, max(0, destination - source.filter { $0 < destination }.count))
        items.insert(contentsOf: moving, at: adjustedDest)
        if let currentID {
            currentIndex = items.firstIndex(where: { $0.id == currentID })
        }
    }

    public mutating func clear() {
        items.removeAll()
        currentIndex = nil
    }

    @discardableResult
    public mutating func select(at index: Int) -> QueueItem? {
        guard items.indices.contains(index) else { return nil }
        currentIndex = index
        return items[index]
    }

    @discardableResult
    public mutating func advanceNext(
        manual: Bool,
        randomIndex: (Range<Int>) -> Int = { Int.random(in: $0) }
    ) -> QueueItem? {
        guard !items.isEmpty else { return nil }
        if !manual, repeatMode == .one, let idx = currentIndex, items.indices.contains(idx) {
            return items[idx]
        }
        if isShuffleEnabled, items.count > 1 {
            var pick = randomIndex(0..<items.count)
            if pick == currentIndex {
                pick = (pick + 1) % items.count
            }
            currentIndex = pick
            return items[pick]
        }
        let nextIdx = (currentIndex ?? -1) + 1
        if items.indices.contains(nextIdx) {
            currentIndex = nextIdx
            return items[nextIdx]
        }
        if repeatMode != .off {
            currentIndex = 0
            return items[0]
        }
        return nil
    }

    @discardableResult
    public mutating func advancePrevious() -> QueueItem? {
        guard !items.isEmpty else { return nil }
        if let cur = currentIndex, cur > 0 {
            currentIndex = cur - 1
            return items[cur - 1]
        }
        if repeatMode != .off {
            let last = items.count - 1
            currentIndex = last
            return items[last]
        }
        return nil
    }
}

public struct PlayerPreferences: Codable, Sendable, Equatable {
    public static let seekIntervalOptions: [TimeInterval] = [3, 5, 10, 15, 30, 60, 90]

    public var preferredPlaybackSpeed: Double
    public var preservePitch: Bool
    public var shortSeekInterval: TimeInterval
    public var longSeekInterval: TimeInterval
    public var defaultVolume: Double
    public var rememberVolume: Bool
    public var showRemainingTime: Bool
    public var autoHideControlsDelay: TimeInterval
    public var appearance: AppAppearancePreference
    public var doubleClickTogglesFullscreen: Bool
    public var resumePlaybackBehavior: Bool
    public var showHoverThumbnails: Bool
    public var accentColor: AppAccentColorPreference
    public var materialFallback: MaterialFallbackPreference
    public var scrollWheelBehavior: ScrollWheelBehavior
    public var mediaKeysEnabled: Bool
    public var globalShortcutsOptIn: Bool
    public var autoSkipManualIntroOutro: Bool
    public var activeProfileID: String?
    public var customShortcuts: [ShortcutAction: CustomShortcutBinding]
    public var trackpadGestureMode: TrackpadGestureMode
    public var floatingToolboxLayout: FloatingToolboxLayout
    public var showShortcutHintsInTooltips: Bool

    public init(
        preferredPlaybackSpeed: Double = 1.0,
        preservePitch: Bool = true,
        shortSeekInterval: TimeInterval = 5.0,
        longSeekInterval: TimeInterval = 30.0,
        defaultVolume: Double = 1.0,
        rememberVolume: Bool = true,
        showRemainingTime: Bool = true,
        autoHideControlsDelay: TimeInterval = 3.0,
        appearance: AppAppearancePreference = .dark,
        doubleClickTogglesFullscreen: Bool = true,
        resumePlaybackBehavior: Bool = true,
        showHoverThumbnails: Bool = true,
        accentColor: AppAccentColorPreference = .system,
        materialFallback: MaterialFallbackPreference = .liquidGlass,
        scrollWheelBehavior: ScrollWheelBehavior = .volume,
        mediaKeysEnabled: Bool = true,
        globalShortcutsOptIn: Bool = false,
        autoSkipManualIntroOutro: Bool = false,
        activeProfileID: String? = nil,
        customShortcuts: [ShortcutAction: CustomShortcutBinding] = [:],
        trackpadGestureMode: TrackpadGestureMode = .directManipulation,
        floatingToolboxLayout: FloatingToolboxLayout = .default,
        showShortcutHintsInTooltips: Bool = true
    ) {
        self.preferredPlaybackSpeed = PlaybackSpeedPreset.clamp(preferredPlaybackSpeed)
        self.preservePitch = preservePitch
        self.shortSeekInterval = max(1, min(120, shortSeekInterval))
        self.longSeekInterval = max(5, min(300, longSeekInterval))
        self.defaultVolume = max(0, min(1, defaultVolume))
        self.rememberVolume = rememberVolume
        self.showRemainingTime = showRemainingTime
        self.autoHideControlsDelay = max(1.0, min(10.0, autoHideControlsDelay))
        self.appearance = appearance
        self.doubleClickTogglesFullscreen = doubleClickTogglesFullscreen
        self.resumePlaybackBehavior = resumePlaybackBehavior
        self.showHoverThumbnails = showHoverThumbnails
        self.accentColor = accentColor
        self.materialFallback = materialFallback
        self.scrollWheelBehavior = scrollWheelBehavior
        self.mediaKeysEnabled = mediaKeysEnabled
        self.globalShortcutsOptIn = globalShortcutsOptIn
        self.autoSkipManualIntroOutro = autoSkipManualIntroOutro
        self.activeProfileID = activeProfileID
        self.customShortcuts = customShortcuts
        self.trackpadGestureMode = trackpadGestureMode
        self.floatingToolboxLayout = floatingToolboxLayout
        self.showShortcutHintsInTooltips = showShortcutHintsInTooltips
    }

    private enum CodingKeys: String, CodingKey {
        case preferredPlaybackSpeed
        case preservePitch
        case shortSeekInterval
        case longSeekInterval
        case defaultVolume
        case rememberVolume
        case showRemainingTime
        case autoHideControlsDelay
        case appearance
        case doubleClickTogglesFullscreen
        case resumePlaybackBehavior
        case showHoverThumbnails
        case accentColor
        case materialFallback
        case scrollWheelBehavior
        case mediaKeysEnabled
        case globalShortcutsOptIn
        case autoSkipManualIntroOutro
        case activeProfileID
        case customShortcuts
        case trackpadGestureMode
        case floatingToolboxLayout
        case showShortcutHintsInTooltips
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            preferredPlaybackSpeed: try c.decodeIfPresent(Double.self, forKey: .preferredPlaybackSpeed) ?? 1.0,
            preservePitch: try c.decodeIfPresent(Bool.self, forKey: .preservePitch) ?? true,
            shortSeekInterval: try c.decodeIfPresent(TimeInterval.self, forKey: .shortSeekInterval) ?? 5.0,
            longSeekInterval: try c.decodeIfPresent(TimeInterval.self, forKey: .longSeekInterval) ?? 30.0,
            defaultVolume: try c.decodeIfPresent(Double.self, forKey: .defaultVolume) ?? 1.0,
            rememberVolume: try c.decodeIfPresent(Bool.self, forKey: .rememberVolume) ?? true,
            showRemainingTime: try c.decodeIfPresent(Bool.self, forKey: .showRemainingTime) ?? true,
            autoHideControlsDelay: try c.decodeIfPresent(TimeInterval.self, forKey: .autoHideControlsDelay) ?? 3.0,
            appearance: try c.decodeIfPresent(AppAppearancePreference.self, forKey: .appearance) ?? .dark,
            doubleClickTogglesFullscreen: try c.decodeIfPresent(Bool.self, forKey: .doubleClickTogglesFullscreen) ?? true,
            resumePlaybackBehavior: try c.decodeIfPresent(Bool.self, forKey: .resumePlaybackBehavior) ?? true,
            showHoverThumbnails: try c.decodeIfPresent(Bool.self, forKey: .showHoverThumbnails) ?? true,
            accentColor: try c.decodeIfPresent(AppAccentColorPreference.self, forKey: .accentColor) ?? .system,
            materialFallback: try c.decodeIfPresent(MaterialFallbackPreference.self, forKey: .materialFallback) ?? .liquidGlass,
            scrollWheelBehavior: try c.decodeIfPresent(ScrollWheelBehavior.self, forKey: .scrollWheelBehavior) ?? .volume,
            mediaKeysEnabled: try c.decodeIfPresent(Bool.self, forKey: .mediaKeysEnabled) ?? true,
            globalShortcutsOptIn: try c.decodeIfPresent(Bool.self, forKey: .globalShortcutsOptIn) ?? false,
            autoSkipManualIntroOutro: try c.decodeIfPresent(Bool.self, forKey: .autoSkipManualIntroOutro) ?? false,
            activeProfileID: try c.decodeIfPresent(String.self, forKey: .activeProfileID),
            customShortcuts: try c.decodeIfPresent([ShortcutAction: CustomShortcutBinding].self, forKey: .customShortcuts) ?? [:],
            trackpadGestureMode: try c.decodeIfPresent(TrackpadGestureMode.self, forKey: .trackpadGestureMode) ?? .directManipulation,
            floatingToolboxLayout: try c.decodeIfPresent(FloatingToolboxLayout.self, forKey: .floatingToolboxLayout) ?? .default,
            showShortcutHintsInTooltips: try c.decodeIfPresent(Bool.self, forKey: .showShortcutHintsInTooltips) ?? true
        )
    }
}

public enum ResumePositionPolicy {
    public static func shouldResume(position: TimeInterval, duration: TimeInterval) -> Bool {
        guard position.isFinite, position >= 5.0 else { return false }
        if duration.isFinite, duration > 10.0 {
            return position < duration * 0.95
        }
        return true
    }
}

public enum M3UPlaylistParser {
    /// Parses M3U / M3U8 playlists cleanly; ignores remote URLs unless `includeRemoteURLs` is true.
    public static func parse(contents: String, baseDirectory: URL, includeRemoteURLs: Bool = false) -> [QueueItem] {
        var items: [QueueItem] = []
        var pendingTitle: String?
        var pendingDuration: TimeInterval = 0

        for rawLine in contents.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            if line.hasPrefix("#EXTINF:") {
                let payload = String(line.dropFirst("#EXTINF:".count))
                let parts = payload.split(separator: ",", maxSplits: 1, omittingEmptySubsequences: false)
                if let dur = parts.first.flatMap({ Double($0.trimmingCharacters(in: .whitespaces)) }), dur > 0 {
                    pendingDuration = dur
                }
                if parts.count == 2 {
                    let title = String(parts[1]).trimmingCharacters(in: .whitespaces)
                    if !title.isEmpty { pendingTitle = title }
                }
                continue
            }

            if line.hasPrefix("#") {
                continue
            }

            let resolvedURL: URL?
            if line.hasPrefix("file://"), let parsed = URL(string: line), parsed.isFileURL {
                resolvedURL = parsed.standardizedFileURL
            } else if line.contains("://") {
                if includeRemoteURLs, case let .success(validated) = NetworkURLValidator.validate(line) {
                    resolvedURL = validated.url
                } else {
                    resolvedURL = nil
                }
            } else if line.hasPrefix("/") {
                resolvedURL = URL(fileURLWithPath: line).standardizedFileURL
            } else {
                resolvedURL = baseDirectory.appendingPathComponent(line).standardizedFileURL
            }

            if let url = resolvedURL, (!url.isFileURL || !url.path.isEmpty) {
                items.append(QueueItem(url: url, title: pendingTitle, duration: pendingDuration))
            }
            pendingTitle = nil
            pendingDuration = 0
        }
        return items
    }
}
