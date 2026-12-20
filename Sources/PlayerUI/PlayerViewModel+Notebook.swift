import Domain
import Foundation

extension PlayerViewModel {
    private static let linkedNotebookDefaultsKey = "mvp.linkedNotebookByMediaKey"
    private static let notebookHighlightsDefaultsKey = "mvp.notebookHighlightsByPath"
    static let notebookExtensions: Set<String> = ["html", "htm"]

    // MARK: - Auto-Discovery

    public static func discoverMatchingNotebookURL(
        for mediaURL: URL,
        fileManager: FileManager = .default
    ) -> URL? {
        guard mediaURL.isFileURL else { return nil }
        let mediaDir = mediaURL.deletingLastPathComponent()
        let parentDir = mediaDir.deletingLastPathComponent()
        let grandParentDir = parentDir.deletingLastPathComponent()

        let mediaStem = mediaURL.deletingPathExtension().lastPathComponent
        let mediaTokens = normalizedMatchTokens(from: mediaStem)
            .union(normalizedMatchTokens(from: mediaDir.lastPathComponent))
            .union(normalizedMatchTokens(from: parentDir.lastPathComponent))
        let mediaPrefix = leadingNumericPrefix(from: mediaStem)
            ?? leadingNumericPrefix(from: parentDir.lastPathComponent)

        var searchDirs: [(url: URL, priority: Int)] = [(mediaDir, 3)]
        var visitedPaths = Set<String>([mediaDir.standardizedFileURL.path])

        let addDir: (URL, Int) -> Void = { dir, priority in
            let path = dir.standardizedFileURL.path
            guard !visitedPaths.contains(path) else { return }
            visitedPaths.insert(path)
            searchDirs.append((dir, priority))
        }

        addDir(parentDir, 2)
        addDir(grandParentDir, 1)

        // Check sibling *_Visual_Engine directories in parentDir and grandParentDir
        for container in [parentDir, grandParentDir] {
            guard let subdirs = try? fileManager.contentsOfDirectory(
                at: container,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { continue }
            for sub in subdirs {
                let isDir = (try? sub.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                guard isDir else { continue }
                if sub.lastPathComponent.lowercased().contains("visual_engine") {
                    addDir(sub, 2)
                }
            }
        }

        struct Candidate {
            let url: URL
            let score: Int
        }

        var candidates: [Candidate] = []
        var seenFiles = Set<String>()

        for entry in searchDirs {
            guard let contents = try? fileManager.contentsOfDirectory(
                at: entry.url,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else { continue }
            for file in contents {
                let ext = file.pathExtension.lowercased()
                guard notebookExtensions.contains(ext) else { continue }
                let fileNameLower = file.lastPathComponent.lowercased()
                guard fileNameLower.contains("interactive_notebook") else { continue }
                let stdPath = file.standardizedFileURL.path
                guard !seenFiles.contains(stdPath) else { continue }
                seenFiles.insert(stdPath)

                let candStem = file.deletingPathExtension().lastPathComponent
                let candTokens = normalizedMatchTokens(from: candStem)
                let candPrefix = leadingNumericPrefix(from: candStem)
                    ?? leadingNumericPrefix(from: entry.url.lastPathComponent)

                var score = entry.priority * 10
                if candStem.lowercased() == mediaStem.lowercased() {
                    score += 1000
                }
                if let mediaPrefix, let candPrefix, mediaPrefix == candPrefix {
                    score += 120
                }
                let overlap = mediaTokens.intersection(candTokens).count
                score += overlap * 15

                // Avoid picking an unrelated notebook from a distant folder just because it exists.
                let isSameFolder = entry.url.standardizedFileURL.path == mediaDir.standardizedFileURL.path
                let hasStrongMatch = (mediaPrefix != nil && mediaPrefix == candPrefix) || overlap >= 2
                if isSameFolder || hasStrongMatch {
                    candidates.append(Candidate(url: file, score: score))
                }
            }
        }

        guard let best = candidates.max(by: { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score < rhs.score }
            return lhs.url.lastPathComponent > rhs.url.lastPathComponent
        }) else {
            return nil
        }
        return best.url
    }

    private static func leadingNumericPrefix(from string: String) -> String? {
        var digits = ""
        for ch in string {
            if ch.isNumber {
                digits.append(ch)
            } else {
                break
            }
        }
        return digits.isEmpty ? nil : digits
    }

    private static func normalizedMatchTokens(from string: String) -> Set<String> {
        let ignored: Set<String> = [
            "interactive", "notebook", "visual", "engine", "production",
            "source", "hd", "m4a", "mp4", "mkv", "html", "htm"
        ]
        let lower = string.lowercased()
        let parts = lower.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        return Set(parts.map(String.init).filter { $0.count >= 2 && !ignored.contains($0) })
    }

    // MARK: - Persistence (Per-Media Linked Notebook)

    private func loadLinkedNotebookURL(for mediaKey: String) -> URL? {
        guard let map = UserDefaults.standard.dictionary(forKey: Self.linkedNotebookDefaultsKey) as? [String: String],
              let rawPath = map[mediaKey],
              !rawPath.isEmpty else {
            return nil
        }
        let url = URL(fileURLWithPath: rawPath)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    private func saveLinkedNotebookURL(_ url: URL, for mediaKey: String) {
        var map = (UserDefaults.standard.dictionary(forKey: Self.linkedNotebookDefaultsKey) as? [String: String]) ?? [:]
        map[mediaKey] = url.path
        UserDefaults.standard.set(map, forKey: Self.linkedNotebookDefaultsKey)
    }

    // MARK: - Actions

    public func resolveNotebookForMedia(url: URL, mediaKey: String?) {
        isNotebookTextInputFocused = false
        guard url.isFileURL else {
            isNotebookLoaded = false
            activeNotebookURL = nil
            return
        }
        let nextURL: URL?
        if let mediaKey, let remembered = loadLinkedNotebookURL(for: mediaKey) {
            nextURL = remembered
        } else {
            nextURL = Self.discoverMatchingNotebookURL(for: url)
        }
        if nextURL != activeNotebookURL {
            isNotebookLoaded = false
        }
        activeNotebookURL = nextURL
    }

    public func openNotebook(url: URL, openFullWindow: Bool? = nil) {
        let ext = url.pathExtension.lowercased()
        guard Self.notebookExtensions.contains(ext) else {
            lastErrorBanner = "Unsupported notebook file format (.\(ext)). Please choose an .html notebook."
            return
        }
        guard FileManager.default.fileExists(atPath: url.path) else {
            lastErrorBanner = "Notebook file not found: \(url.lastPathComponent)"
            return
        }
        isNotebookTextInputFocused = false
        if activeNotebookURL != url {
            isNotebookLoaded = false
        }
        activeNotebookURL = url
        if let key = currentMediaKey {
            saveLinkedNotebookURL(url, for: key)
        }
        if let openFullWindow {
            isNotebookFullWindow = openFullWindow
            if !openFullWindow {
                if !isStudyModePresented { toggleInspector(.study) }
                setStudyWorkspacePreferences { $0.selectedTabRaw = StudyWorkspaceTab.notebook.rawValue }
            }
        } else if !isNotebookFullWindow {
            if !isStudyModePresented { toggleInspector(.study) }
            setStudyWorkspacePreferences { $0.selectedTabRaw = StudyWorkspaceTab.notebook.rawValue }
        }
        showHUD(symbol: "book.pages.fill", text: "Notebook: \(url.deletingPathExtension().lastPathComponent)")
    }

    public func toggleNotebookFullWindow() {
        isNotebookTextInputFocused = false
        isNotebookFullWindow.toggle()
        if isNotebookFullWindow {
            showHUD(symbol: "arrow.up.left.and.arrow.down.right", text: "Full-Window Notebook")
        } else if activeNotebookURL != nil {
            if !isStudyModePresented { toggleInspector(.study) }
            setStudyWorkspacePreferences { $0.selectedTabRaw = StudyWorkspaceTab.notebook.rawValue }
            showHUD(symbol: "sidebar.right", text: "Notebook in Sidebar")
        }
    }

    public func showNotebookInSidebar() {
        isNotebookTextInputFocused = false
        isNotebookFullWindow = false
        if !isStudyModePresented {
            toggleInspector(.study)
        }
        setStudyWorkspacePreferences { $0.selectedTabRaw = StudyWorkspaceTab.notebook.rawValue }
    }

    public func seekFromNotebook(seconds: Double) async {
        guard seconds.isFinite else { return }
        let target = max(0, seconds)
        await seek(to: target, mode: .exact)
        if state.media != nil && state.status != .playing {
            await play()
        }
    }

    // MARK: - Persistent Notebook Highlights

    public func loadNotebookHighlightsJSON(for url: URL) -> String {
        let key = url.standardizedFileURL.path
        guard let map = UserDefaults.standard.dictionary(forKey: Self.notebookHighlightsDefaultsKey) as? [String: String],
              let json = map[key],
              !json.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "[]"
        }
        return json
    }

    public func saveNotebookHighlightsJSON(_ json: String, for url: URL) {
        let key = url.standardizedFileURL.path
        var map = (UserDefaults.standard.dictionary(forKey: Self.notebookHighlightsDefaultsKey) as? [String: String]) ?? [:]
        map[key] = json
        UserDefaults.standard.set(map, forKey: Self.notebookHighlightsDefaultsKey)
    }

    public func clearNotebookHighlights(for url: URL) {
        let key = url.standardizedFileURL.path
        var map = (UserDefaults.standard.dictionary(forKey: Self.notebookHighlightsDefaultsKey) as? [String: String]) ?? [:]
        map.removeValue(forKey: key)
        UserDefaults.standard.set(map, forKey: Self.notebookHighlightsDefaultsKey)
        notebookHighlightsClearToken &+= 1
        showHUD(symbol: "highlighter", text: "Notebook highlights cleared")
    }
}
