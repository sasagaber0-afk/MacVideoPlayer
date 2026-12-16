import AppKit
import Domain
import Foundation
import MediaServices
import Persistence
import Playback

extension PlayerViewModel {
    // MARK: - Computed Study Metrics (Never Conflated)

    public var uniqueWatchedSeconds: TimeInterval {
        let live = watchedTracker.uniqueWatchedSeconds
        if live > 0 { return live }
        return WatchedIntervalMerger.uniqueWatchedDuration(watchedIntervals)
    }

    public var watchedFraction: Double {
        guard state.duration > 0 else { return 0 }
        return max(0, min(1, uniqueWatchedSeconds / state.duration))
    }

    public var mergedChapters: [MediaChapter] {
        guard let mediaID = activeMediaItemID else {
            return state.chapters.enumerated().map { idx, ch in
                MediaChapter(
                    mediaItemID: UUID(),
                    source: .embedded,
                    title: ch.title,
                    startSec: ch.startTime,
                    sortOrder: idx
                )
            }
        }
        return ChapterMerger.merge(embedded: state.chapters, userChapters: userChapters, mediaItemID: mediaID)
    }

    public var unifiedStudyMarkers: [StudyTimelineMarker] {
        guard let mediaID = activeMediaItemID else { return [] }
        return StudyTimelineMarker.buildUnified(
            mediaItemID: mediaID,
            mergedChapters: mergedChapters,
            bookmarks: studyBookmarks,
            notes: studyNotes,
            questions: questionMarkers
        )
    }

    // MARK: - Study Mode Toggle & Lifecycle

    public func toggleStudyMode() {
        toggleInspector(.study)
    }

    public func setStudyWorkspacePreferences(_ mutate: (inout StudyWorkspacePreferences) -> Void) {
        mutate(&studyWorkspacePreferences)
        studyWorkspacePreferences.panelWidth = StudyWorkspacePreferences.clampPanelWidth(studyWorkspacePreferences.panelWidth)
        try? database?.saveStudyWorkspacePreferences(studyWorkspacePreferences)
    }

    func loadStudyCollections(for mediaID: UUID) {
        guard let database else {
            clearStudyCollections()
            return
        }
        do {
            studyBookmarks = try database.fetchBookmarks(mediaItemID: mediaID)
            studyNotes = try database.fetchNotes(mediaItemID: mediaID)
            userChapters = try database.fetchUserChapters(mediaItemID: mediaID)
            questionMarkers = try database.fetchQuestionMarkers(mediaItemID: mediaID)
            flashcards = try database.fetchFlashcards(mediaItemID: mediaID)
            reviewQueueItems = try database.fetchReviewQueue(mediaItemID: mediaID)
            watchedIntervals = try database.fetchWatchedIntervals(mediaItemID: mediaID)
            watchedTracker.reset(mediaItemID: mediaID, intervals: watchedIntervals)
            studySessions = try database.fetchStudySessions(mediaItemID: mediaID)
            savedABLoops = try database.fetchABLoopPresets(mediaItemID: mediaID)
            stagedABLoop = savedABLoops.first
            loadTranscriptState(for: mediaID)
            loadMediaSkipRange(for: mediaID)
            resetTimelineForMediaSwitch()
            persistenceWarningBanner = nil
        } catch {
            persistenceWarningBanner = "Failed to load study records: \(error.localizedDescription)"
        }
    }

    func clearStudyCollections() {
        studyBookmarks = []
        studyNotes = []
        userChapters = []
        questionMarkers = []
        flashcards = []
        reviewQueueItems = []
        watchedIntervals = []
        watchedTracker.reset(mediaItemID: nil, intervals: [])
        studySessions = []
        savedABLoops = []
        stagedABLoop = nil
        clearTranscriptState()
        clearMediaSkipRange()
        resetTimelineForMediaSwitch()
    }

    func flushStudyStateBeforeMediaSwitch() {
        flushPendingStudioAndTrackPersistence()
        flushUnsavedTranscriptEditsIfNeeded()
        saveUnsavedNoteDraftIfNeeded()
        clearTemporarySegmentRepeatOnMediaSwitch()
        if watchedTracker.closeOpenSegmentIfNeeded(), let activeID = activeMediaItemID {
            do {
                try database?.replaceWatchedIntervals(watchedTracker.currentIntervalsIncludingOpen, for: activeID)
                watchedIntervals = watchedTracker.currentIntervalsIncludingOpen
            } catch {
                persistenceWarningBanner = "Failed to save watched segments: \(error.localizedDescription)"
            }
        }
        if let activeID = activeMediaItemID, let startAt = currentMediaPlayStartAt {
            let pos = StudyTimestampValidator.sanitize(state.currentTime)
            let dur = StudyTimestampValidator.sanitize(state.duration)
            let completed = state.status == .ended || ResumePositionRecord.evaluateCompletion(position: pos, duration: dur)
            try? database?.recordPlaybackHistory(
                PlaybackHistoryEntry(
                    mediaItemID: activeID,
                    startedAt: startAt,
                    endedAt: Date(),
                    watchedSeconds: watchedTracker.uniqueWatchedSeconds,
                    completed: completed
                )
            )
            currentMediaPlayStartAt = nil
        }
        if activeStudySession != nil {
            endStudySession()
        }
    }

    func recordWatchedPlaybackTick(newState: PlaybackState) {
        guard let activeID = activeMediaItemID else { return }
        _ = watchedTracker.recordStateSample(
            mediaItemID: activeID,
            status: newState.status,
            currentTime: newState.currentTime,
            playbackRate: newState.playbackRate
        )
    }

    // MARK: - Study Timer & Sessions (Monotonic Uptime + Sleep-Safe)

    public func startOrResumeStudySession() {
        guard let mediaID = activeMediaItemID else {
            showHUD(symbol: "timer", text: "Open a media file to start a Study Session")
            return
        }
        if activeStudySession == nil {
            let newSession = StudySessionRecord(mediaItemID: mediaID, startedAt: Date(), isActive: true)
            activeStudySession = newSession
            studyTimer = StudySessionTimer(accumulatedSeconds: 0)
            try? database?.saveStudySession(newSession)
        }
        studyTimer.start()
        isStudyTimerRunning = true
        studyTimerPausedByVideoPause = false
        activeStudyElapsedSeconds = studyTimer.currentElapsed()
        installSleepObserversIfNeeded()
        startStudyTimerTicker()
    }

    public func pauseStudySession() {
        guard activeStudySession != nil else { return }
        studyTimer.pause()
        isStudyTimerRunning = false
        studyTimerPausedByVideoPause = false
        studyTimerTickTask?.cancel()
        studyTimerTickTask = nil
        persistActiveStudySessionSnapshot(ended: false)
    }

    func pauseStudyTimerForVideoPauseIfNeeded() {
        guard activeStudySession != nil, isStudyTimerRunning else { return }
        pauseStudySession()
        studyTimerPausedByVideoPause = true
    }

    func resumeStudyTimerFromVideoResumeIfNeeded() {
        guard activeStudySession != nil, !isStudyTimerRunning, studyTimerPausedByVideoPause else { return }
        startOrResumeStudySession()
    }

    public func endStudySession() {
        guard activeStudySession != nil else { return }
        studyTimer.pause()
        isStudyTimerRunning = false
        studyTimerPausedByVideoPause = false
        studyTimerTickTask?.cancel()
        studyTimerTickTask = nil
        removeSleepObservers()
        persistActiveStudySessionSnapshot(ended: true)
        activeStudySession = nil
        activeStudyElapsedSeconds = 0
        if let mediaID = activeMediaItemID {
            studySessions = (try? database?.fetchStudySessions(mediaItemID: mediaID)) ?? studySessions
        }
    }

    private func persistActiveStudySessionSnapshot(ended: Bool) {
        guard var session = activeStudySession else { return }
        session.activeSeconds = studyTimer.currentElapsed()
        if ended {
            session.endedAt = Date()
            session.isActive = false
        }
        activeStudySession = session
        activeStudyElapsedSeconds = session.activeSeconds
        do {
            try database?.saveStudySession(session)
        } catch {
            persistenceWarningBanner = "Failed to save study session: \(error.localizedDescription)"
        }
    }

    private func startStudyTimerTicker() {
        studyTimerTickTask?.cancel()
        studyTimerTickTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self, self.isStudyTimerRunning else { break }
                let elapsed = self.studyTimer.currentElapsed()
                self.activeStudyElapsedSeconds = elapsed
                if Int(elapsed) % 10 == 0 {
                    self.persistActiveStudySessionSnapshot(ended: false)
                }
            }
        }
    }

    private func installSleepObserversIfNeeded() {
        guard sleepObserverTokens.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        let sleepToken = center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.pauseStudySession()
            }
        }
        sleepObserverTokens.append(sleepToken)
    }

    func removeSleepObservers() {
        let center = NSWorkspace.shared.notificationCenter
        sleepObserverTokens.forEach { center.removeObserver($0) }
        sleepObserverTokens.removeAll()
    }

    // MARK: - Timestamp Jump

    public func jumpToStudyTimestamp(_ seconds: TimeInterval) async {
        await seek(to: StudyTimestampValidator.sanitize(seconds, duration: state.duration > 0 ? state.duration : nil), mode: .exact)
    }

    // MARK: - Bookmarks CRUD & Query

    @discardableResult
    public func addQuickBookmark(
        title: String? = nil,
        details: String = "",
        category: String = "General",
        color: StudyColorToken = .amber,
        capturedTimestamp: TimeInterval? = nil
    ) -> MediaBookmark? {
        guard let mediaID = activeMediaItemID else { return nil }
        let ts = StudyTimestampValidator.sanitize(capturedTimestamp ?? state.currentTime)
        let resolvedTitle = (title?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? "Bookmark at \(TimecodeFormatter.format(ts))"
        let bookmark = MediaBookmark(
            mediaItemID: mediaID,
            timestampSec: ts,
            title: resolvedTitle,
            details: details,
            category: category.isEmpty ? "General" : category,
            colorToken: color
        )
        do {
            try database?.saveBookmark(bookmark)
            studyBookmarks = (try? database?.fetchBookmarks(mediaItemID: mediaID)) ?? studyBookmarks
            showHUD(symbol: "bookmark.fill", text: "Bookmark saved at \(TimecodeFormatter.format(ts))")
            return bookmark
        } catch {
            persistenceWarningBanner = "Bookmark save failed: \(error.localizedDescription)"
            return nil
        }
    }

    public func saveBookmark(_ bookmark: MediaBookmark) {
        do {
            var updated = bookmark
            updated.updatedAt = Date()
            try database?.saveBookmark(updated)
            if let mediaID = activeMediaItemID {
                studyBookmarks = (try? database?.fetchBookmarks(mediaItemID: mediaID)) ?? studyBookmarks
            }
        } catch {
            persistenceWarningBanner = "Bookmark update failed: \(error.localizedDescription)"
        }
    }

    public func deleteBookmark(_ bookmark: MediaBookmark) {
        do {
            try database?.deleteBookmark(id: bookmark.id)
            if let mediaID = activeMediaItemID {
                studyBookmarks = (try? database?.fetchBookmarks(mediaItemID: mediaID)) ?? []
                studyNotes = (try? database?.fetchNotes(mediaItemID: mediaID)) ?? studyNotes
                reviewQueueItems = (try? database?.fetchReviewQueue(mediaItemID: mediaID)) ?? reviewQueueItems
            }
        } catch {
            persistenceWarningBanner = "Bookmark deletion failed: \(error.localizedDescription)"
        }
    }

    public func searchBookmarks(query: String, category: String? = nil, sort: StudySortOrder = .timestampAscending) -> [MediaBookmark] {
        guard activeMediaItemID != nil else { return [] }
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = studyBookmarks.filter { bm in
            if let category, !category.isEmpty, bm.category != category {
                return false
            }
            if trimmedQuery.isEmpty {
                return true
            }
            return bm.title.localizedCaseInsensitiveContains(trimmedQuery)
                || bm.details.localizedCaseInsensitiveContains(trimmedQuery)
                || bm.category.localizedCaseInsensitiveContains(trimmedQuery)
        }
        switch sort {
        case .timestampAscending:
            return filtered.sorted { $0.timestampSec < $1.timestampSec }
        case .timestampDescending:
            return filtered.sorted { $0.timestampSec > $1.timestampSec }
        case .newestFirst:
            return filtered.sorted { $0.updatedAt > $1.updatedAt }
        case .titleAscending:
            return filtered.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        }
    }

    // MARK: - Timestamped Notes CRUD, Draft Safety & FTS5 Search

    public func prepareQuickNoteDraft() {
        pendingNoteDraftTimestamp = StudyTimestampValidator.sanitize(state.currentTime)
        if pendingNoteDraftBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            pendingNoteDraftTitle = ""
            hasUnsavedNoteDraft = true
        }
        if studyWorkspacePreferences.autoPauseOnQuickNote && state.status == .playing {
            Task { @MainActor [weak self] in
                await self?.pause()
            }
        }
    }

    @discardableResult
    public func saveNote(
        existing: StudyNote? = nil,
        timestampSec: TimeInterval? = nil,
        title: String,
        bodyMarkdown: String,
        category: String = "Lecture",
        tags: [String] = [],
        colorToken: StudyColorToken = .slate,
        chapterID: UUID? = nil,
        bookmarkID: UUID? = nil,
        transcriptSegmentID: UUID? = nil
    ) -> StudyNote? {
        guard let mediaID = activeMediaItemID else { return nil }
        let trimmedBody = bodyMarkdown.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedBody.isEmpty || !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }

        let now = Date()
        var note: StudyNote
        if var existing {
            existing.title = title
            existing.bodyMarkdown = bodyMarkdown
            existing.category = category.isEmpty ? "Lecture" : category
            existing.tags = StudyTimestampValidator.normalizedTags(tags)
            existing.colorToken = colorToken
            existing.chapterID = chapterID
            existing.bookmarkID = bookmarkID
            if let transcriptSegmentID {
                existing.transcriptSegmentID = transcriptSegmentID
            }
            existing.updatedAt = now
            note = existing
        } else {
            let ts = StudyTimestampValidator.sanitize(timestampSec ?? state.currentTime)
            note = StudyNote(
                mediaItemID: mediaID,
                timestampSec: ts,
                title: title,
                bodyMarkdown: bodyMarkdown,
                category: category.isEmpty ? "Lecture" : category,
                tags: tags,
                colorToken: colorToken,
                chapterID: chapterID,
                bookmarkID: bookmarkID,
                transcriptSegmentID: transcriptSegmentID,
                createdAt: now,
                updatedAt: now
            )
            if var activeSess = activeStudySession {
                activeSess.notesCreatedCount += 1
                activeStudySession = activeSess
                try? database?.saveStudySession(activeSess)
            }
        }

        do {
            try database?.saveNote(note)
            studyNotes = (try? database?.fetchNotes(mediaItemID: mediaID)) ?? studyNotes
            hasUnsavedNoteDraft = false
            pendingNoteDraftTitle = ""
            pendingNoteDraftBody = ""
            return note
        } catch {
            persistenceWarningBanner = "Note save failed: \(error.localizedDescription)"
            return nil
        }
    }

    public func saveUnsavedNoteDraftIfNeeded() {
        let trimmedBody = pendingNoteDraftBody.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTitle = pendingNoteDraftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard hasUnsavedNoteDraft && (!trimmedBody.isEmpty || !trimmedTitle.isEmpty) else { return }
        _ = saveNote(
            timestampSec: pendingNoteDraftTimestamp,
            title: pendingNoteDraftTitle,
            bodyMarkdown: trimmedBody.isEmpty ? pendingNoteDraftTitle : pendingNoteDraftBody
        )
    }

    public func deleteNote(_ note: StudyNote) {
        do {
            try database?.deleteNote(id: note.id)
            if let mediaID = activeMediaItemID {
                studyNotes = (try? database?.fetchNotes(mediaItemID: mediaID)) ?? []
                reviewQueueItems = (try? database?.fetchReviewQueue(mediaItemID: mediaID)) ?? reviewQueueItems
            }
        } catch {
            persistenceWarningBanner = "Note deletion failed: \(error.localizedDescription)"
        }
    }

    public func searchNotes(
        query: String,
        category: String? = nil,
        tag: String? = nil,
        sort: StudySortOrder = .timestampAscending
    ) -> [StudyNote] {
        guard let mediaID = activeMediaItemID else { return [] }
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedQuery.isEmpty {
            let filtered = studyNotes.filter { note in
                if let category, !category.isEmpty, note.category != category {
                    return false
                }
                if let tag, !tag.isEmpty, !note.tags.contains(where: { $0.localizedCaseInsensitiveCompare(tag) == .orderedSame }) {
                    return false
                }
                return true
            }
            switch sort {
            case .timestampAscending:
                return filtered.sorted { $0.timestampSec < $1.timestampSec }
            case .timestampDescending:
                return filtered.sorted { $0.timestampSec > $1.timestampSec }
            case .newestFirst:
                return filtered.sorted { $0.updatedAt > $1.updatedAt }
            case .titleAscending:
                return filtered.sorted { $0.effectiveTitle.localizedCaseInsensitiveCompare($1.effectiveTitle) == .orderedAscending }
            }
        }
        return (try? database?.fetchNotes(mediaItemID: mediaID, query: trimmedQuery, category: category, tag: tag, sort: sort)) ?? studyNotes
    }

    // MARK: - User Chapters

    @discardableResult
    public func addUserChapter(title: String, startSec: TimeInterval? = nil) -> MediaChapter? {
        guard let mediaID = activeMediaItemID else { return nil }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let ts = StudyTimestampValidator.sanitize(startSec ?? state.currentTime)
        let chapter = MediaChapter(
            mediaItemID: mediaID,
            source: .user,
            title: trimmed.isEmpty ? "Chapter at \(TimecodeFormatter.format(ts))" : trimmed,
            startSec: ts,
            sortOrder: userChapters.count
        )
        do {
            try database?.saveUserChapter(chapter)
            userChapters = (try? database?.fetchUserChapters(mediaItemID: mediaID)) ?? userChapters
            showHUD(symbol: "list.bullet.rectangle", text: "Chapter added")
            return chapter
        } catch {
            persistenceWarningBanner = "Chapter save failed: \(error.localizedDescription)"
            return nil
        }
    }

    public func updateUserChapter(_ chapter: MediaChapter) {
        guard chapter.source == .user else { return }
        do {
            try database?.saveUserChapter(chapter)
            if let mediaID = activeMediaItemID {
                userChapters = (try? database?.fetchUserChapters(mediaItemID: mediaID)) ?? userChapters
            }
        } catch {
            persistenceWarningBanner = "Chapter update failed: \(error.localizedDescription)"
        }
    }

    public func deleteUserChapter(_ chapter: MediaChapter) {
        guard chapter.source == .user else { return }
        do {
            try database?.deleteUserChapter(id: chapter.id)
            if let mediaID = activeMediaItemID {
                userChapters = (try? database?.fetchUserChapters(mediaItemID: mediaID)) ?? []
            }
        } catch {
            persistenceWarningBanner = "Chapter deletion failed: \(error.localizedDescription)"
        }
    }

    // MARK: - Question Markers & Flashcards & Review Queue

    @discardableResult
    public func addQuestionMarker(
        promptText: String,
        answerText: String = "",
        explanationText: String = "",
        kind: QuestionMarkerKind = .question,
        category: String = "Review",
        tags: [String] = [],
        timestampSec: TimeInterval? = nil,
        enqueueImmediately: Bool = true
    ) -> QuestionMarker? {
        guard let mediaID = activeMediaItemID else { return nil }
        let trimmedPrompt = promptText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPrompt.isEmpty else { return nil }
        let marker = QuestionMarker(
            mediaItemID: mediaID,
            timestampSec: StudyTimestampValidator.sanitize(timestampSec ?? state.currentTime),
            promptText: trimmedPrompt,
            answerText: answerText,
            explanationText: explanationText,
            markerKind: kind,
            status: .unresolved,
            category: category.isEmpty ? "Review" : category,
            tags: tags
        )
        do {
            try database?.saveQuestionMarker(marker)
            if enqueueImmediately {
                try database?.enqueueForReview(
                    ReviewQueueItem(mediaItemID: mediaID, targetKind: .question, targetID: marker.id)
                )
            }
            questionMarkers = (try? database?.fetchQuestionMarkers(mediaItemID: mediaID)) ?? questionMarkers
            reviewQueueItems = (try? database?.fetchReviewQueue(mediaItemID: mediaID)) ?? reviewQueueItems
            return marker
        } catch {
            persistenceWarningBanner = "Question save failed: \(error.localizedDescription)"
            return nil
        }
    }

    public func saveQuestionMarker(_ marker: QuestionMarker) {
        do {
            var updated = marker
            updated.updatedAt = Date()
            try database?.saveQuestionMarker(updated)
            if let mediaID = activeMediaItemID {
                questionMarkers = (try? database?.fetchQuestionMarkers(mediaItemID: mediaID)) ?? questionMarkers
            }
        } catch {
            persistenceWarningBanner = "Question update failed: \(error.localizedDescription)"
        }
    }

    public func deleteQuestionMarker(_ marker: QuestionMarker) {
        do {
            try database?.deleteQuestionMarker(id: marker.id)
            if let mediaID = activeMediaItemID {
                questionMarkers = (try? database?.fetchQuestionMarkers(mediaItemID: mediaID)) ?? []
                reviewQueueItems = (try? database?.fetchReviewQueue(mediaItemID: mediaID)) ?? []
            }
        } catch {
            persistenceWarningBanner = "Question deletion failed: \(error.localizedDescription)"
        }
    }

    @discardableResult
    public func addFlashcard(
        frontText: String,
        backText: String,
        category: String = "Active Recall",
        tags: [String] = [],
        timestampSec: TimeInterval? = nil,
        transcriptSegmentID: UUID? = nil,
        enqueueImmediately: Bool = true
    ) -> Flashcard? {
        guard let mediaID = activeMediaItemID else { return nil }
        let card = Flashcard(
            mediaItemID: mediaID,
            transcriptSegmentID: transcriptSegmentID,
            timestampSec: StudyTimestampValidator.sanitize(timestampSec ?? state.currentTime),
            frontText: frontText.trimmingCharacters(in: .whitespacesAndNewlines),
            backText: backText.trimmingCharacters(in: .whitespacesAndNewlines),
            category: category.isEmpty ? "Active Recall" : category,
            tags: tags
        )
        guard card.isValid else { return nil }
        do {
            try database?.saveFlashcard(card)
            if enqueueImmediately {
                try database?.enqueueForReview(
                    ReviewQueueItem(mediaItemID: mediaID, targetKind: .flashcard, targetID: card.id)
                )
            }
            flashcards = (try? database?.fetchFlashcards(mediaItemID: mediaID)) ?? flashcards
            reviewQueueItems = (try? database?.fetchReviewQueue(mediaItemID: mediaID)) ?? reviewQueueItems
            return card
        } catch {
            persistenceWarningBanner = "Flashcard save failed: \(error.localizedDescription)"
            return nil
        }
    }

    public func saveFlashcard(_ card: Flashcard) {
        guard card.isValid else { return }
        do {
            var updated = card
            updated.updatedAt = Date()
            try database?.saveFlashcard(updated)
            if let mediaID = activeMediaItemID {
                flashcards = (try? database?.fetchFlashcards(mediaItemID: mediaID)) ?? flashcards
            }
        } catch {
            persistenceWarningBanner = "Flashcard update failed: \(error.localizedDescription)"
        }
    }

    public func deleteFlashcard(_ card: Flashcard) {
        do {
            try database?.deleteFlashcard(id: card.id)
            if let mediaID = activeMediaItemID {
                flashcards = (try? database?.fetchFlashcards(mediaItemID: mediaID)) ?? []
                reviewQueueItems = (try? database?.fetchReviewQueue(mediaItemID: mediaID)) ?? []
            }
        } catch {
            persistenceWarningBanner = "Flashcard deletion failed: \(error.localizedDescription)"
        }
    }

    public func toggleQueueMembership(targetKind: ReviewQueueTargetKind, targetID: UUID) {
        guard let mediaID = activeMediaItemID else { return }
        if let existing = reviewQueueItems.first(where: { $0.targetKind == targetKind && $0.targetID == targetID }) {
            removeReviewQueueItem(existing)
        } else {
            let item = ReviewQueueItem(mediaItemID: mediaID, targetKind: targetKind, targetID: targetID)
            _ = try? database?.enqueueForReview(item)
            reviewQueueItems = (try? database?.fetchReviewQueue(mediaItemID: mediaID)) ?? reviewQueueItems
        }
    }

    public func removeReviewQueueItem(_ item: ReviewQueueItem) {
        do {
            try database?.removeFromReviewQueue(queueItemID: item.id)
            if let mediaID = activeMediaItemID {
                reviewQueueItems = (try? database?.fetchReviewQueue(mediaItemID: mediaID)) ?? []
            }
        } catch {
            persistenceWarningBanner = "Review queue update failed: \(error.localizedDescription)"
        }
    }

    public func setReviewQueueItemStatus(_ item: ReviewQueueItem, status: ReviewQueueStatus) {
        do {
            try database?.updateReviewQueueStatus(queueItemID: item.id, status: status, incrementReviewCount: true)
            if let mediaID = activeMediaItemID {
                reviewQueueItems = (try? database?.fetchReviewQueue(mediaItemID: mediaID)) ?? []
                questionMarkers = (try? database?.fetchQuestionMarkers(mediaItemID: mediaID)) ?? questionMarkers
                flashcards = (try? database?.fetchFlashcards(mediaItemID: mediaID)) ?? flashcards
            }
        } catch {
            persistenceWarningBanner = "Review status update failed: \(error.localizedDescription)"
        }
    }

    public func moveReviewQueueItem(_ item: ReviewQueueItem, delta: Int) {
        guard let idx = reviewQueueItems.firstIndex(where: { $0.id == item.id }) else { return }
        let targetIdx = max(0, min(reviewQueueItems.count - 1, idx + delta))
        guard targetIdx != idx else { return }
        var reordered = reviewQueueItems
        let moved = reordered.remove(at: idx)
        reordered.insert(moved, at: targetIdx)
        for (order, element) in reordered.enumerated() {
            try? database?.updateReviewQueuePriority(queueItemID: element.id, priorityOrder: order)
        }
        if let mediaID = activeMediaItemID {
            reviewQueueItems = (try? database?.fetchReviewQueue(mediaItemID: mediaID)) ?? reordered
        }
    }

    // MARK: - Blind Review Mode

    public func openBlindReview(startingAtTargetID: UUID? = nil, includeReviewed: Bool = true) {
        var entries: [BlindReviewEntry] = []

        for q in questionMarkers {
            if !includeReviewed && q.status == .reviewed { continue }
            entries.append(
                BlindReviewEntry(
                    id: "question-\(q.id.uuidString)",
                    mediaItemID: q.mediaItemID,
                    targetKind: .question,
                    targetID: q.id,
                    timestampSec: q.timestampSec,
                    promptText: q.promptText,
                    answerText: q.answerText,
                    explanationText: q.explanationText,
                    status: q.status,
                    category: q.category,
                    tags: q.tags
                )
            )
        }
        for c in flashcards {
            if !includeReviewed && c.reviewStatus == .reviewed { continue }
            entries.append(
                BlindReviewEntry(
                    id: "flashcard-\(c.id.uuidString)",
                    mediaItemID: c.mediaItemID,
                    targetKind: .flashcard,
                    targetID: c.id,
                    timestampSec: c.timestampSec,
                    promptText: c.frontText,
                    answerText: c.backText,
                    explanationText: "",
                    status: c.reviewStatus,
                    category: c.category,
                    tags: c.tags
                )
            )
        }
        entries.sort { $0.timestampSec < $1.timestampSec }

        let startIndex = startingAtTargetID.flatMap { id in entries.firstIndex(where: { $0.targetID == id }) } ?? 0
        blindReviewState = BlindReviewControllerState(
            entries: entries,
            currentIndex: startIndex,
            isAnswerRevealed: false,
            concealMode: blindReviewState.concealMode
        )
        isBlindReviewPresented = true
    }

    public func markCurrentBlindReviewItem(_ status: ReviewStatus) {
        guard let entry = blindReviewState.currentEntry else { return }
        switch entry.targetKind {
        case .question:
            if var q = questionMarkers.first(where: { $0.id == entry.targetID }) {
                q.status = status
                saveQuestionMarker(q)
            }
        case .flashcard:
            if var c = flashcards.first(where: { $0.id == entry.targetID }) {
                c.reviewStatus = status
                saveFlashcard(c)
            }
        case .bookmark, .note:
            break
        }
        if let qItem = reviewQueueItems.first(where: { $0.targetKind == entry.targetKind && $0.targetID == entry.targetID }) {
            let queueStatus: ReviewQueueStatus = (status == .reviewed) ? .reviewed : .pending
            try? database?.updateReviewQueueStatus(queueItemID: qItem.id, status: queueStatus, incrementReviewCount: true)
            if let mediaID = activeMediaItemID {
                reviewQueueItems = (try? database?.fetchReviewQueue(mediaItemID: mediaID)) ?? reviewQueueItems
            }
        }
        if var activeSess = activeStudySession, status == .reviewed {
            activeSess.flashcardsReviewedCount += 1
            activeStudySession = activeSess
            try? database?.saveStudySession(activeSess)
        }
        if blindReviewState.entries.indices.contains(blindReviewState.currentIndex) {
            blindReviewState.entries[blindReviewState.currentIndex].status = status
        }
    }

    // MARK: - Saved A-B Loops (Staged, Non-Trapping Restoration)

    func saveActiveABLoopPreset(startSec: TimeInterval, endSec: TimeInterval, label: String? = nil) {
        guard let mediaID = activeMediaItemID, endSec > startSec else { return }
        let title = label ?? "Loop \(TimecodeFormatter.format(startSec))–\(TimecodeFormatter.format(endSec))"
        let preset = ABLoopPresetRecord(mediaItemID: mediaID, label: title, startSec: startSec, endSec: endSec)
        guard preset.isValid(duration: state.duration > 0 ? state.duration : nil) else { return }
        try? database?.saveABLoopPreset(preset)
        savedABLoops = (try? database?.fetchABLoopPresets(mediaItemID: mediaID)) ?? savedABLoops
        stagedABLoop = preset
    }

    public func activateSavedABLoop(_ preset: ABLoopPresetRecord) async {
        guard preset.isValid(duration: state.duration > 0 ? state.duration : nil) else {
            persistenceWarningBanner = "Saved A–B loop exceeds loaded media duration."
            return
        }
        do {
            try await session?.setABLoop(a: preset.startSec, b: preset.endSec)
            try await session?.seek(to: preset.startSec, mode: .exact)
            await syncStateFromSession()
            stagedABLoop = preset
            showHUD(symbol: "repeat.circle.fill", text: "Loop Active: \(TimecodeFormatter.format(preset.startSec)) – \(TimecodeFormatter.format(preset.endSec))")
        } catch {
            lastErrorBanner = error.localizedDescription
        }
    }

    public func deleteSavedABLoop(_ preset: ABLoopPresetRecord) {
        try? database?.deleteABLoopPreset(id: preset.id)
        if stagedABLoop?.id == preset.id {
            stagedABLoop = nil
        }
        if let mediaID = activeMediaItemID {
            savedABLoops = (try? database?.fetchABLoopPresets(mediaItemID: mediaID)) ?? []
        }
    }

    // MARK: - Identity Conflict Resolution & Missing Media Relinking

    public func resolveConflictAsRelink(existingMediaItem: MediaItemRecord, incomingURL: URL, sample: MediaFingerprintSample) async {
        guard let database else { return }
        let access = SecurityScopedAccessSession(url: incomingURL)
        let bookmark = access.makeBookmarkData()
        access.release()
        do {
            let updated = try database.relinkMediaItem(
                mediaItemID: existingMediaItem.id,
                to: incomingURL,
                title: incomingURL.lastPathComponent,
                sample: sample,
                securityBookmarkData: bookmark
            )
            pendingIdentityResolution = nil
            activeMediaItemID = updated.id
            activeMediaItem = updated
            loadStudyCollections(for: updated.id)
            await applyTrackState(for: incomingURL)
            await loadVideoStudioState(for: incomingURL)
            await loadAudioStudioState(for: incomingURL)
            showHUD(symbol: "link.circle.fill", text: "Study data relinked")
        } catch {
            persistenceWarningBanner = "Relink failed: \(error.localizedDescription)"
        }
    }

    public func resolveConflictAsNewMedia(incomingURL: URL, sample: MediaFingerprintSample) async {
        guard let database else { return }
        let access = SecurityScopedAccessSession(url: incomingURL)
        let bookmark = access.makeBookmarkData()
        access.release()
        do {
            let created = try database.createMediaItem(
                url: incomingURL,
                title: incomingURL.lastPathComponent,
                sample: sample,
                securityBookmarkData: bookmark
            )
            pendingIdentityResolution = nil
            activeMediaItemID = created.id
            activeMediaItem = created
            loadStudyCollections(for: created.id)
            await applyTrackState(for: incomingURL)
            await loadVideoStudioState(for: incomingURL)
            await loadAudioStudioState(for: incomingURL)
            showHUD(symbol: "plus.circle.fill", text: "Created separate study record")
        } catch {
            persistenceWarningBanner = "Failed to create separate record: \(error.localizedDescription)"
        }
    }

    public func dismissPendingIdentityResolution() {
        pendingIdentityResolution = nil
    }

    public func relinkMissingMedia(mediaItemID: UUID, to newURL: URL) async -> Bool {
        guard let database else { return false }
        do {
            let sample = try await MediaFingerprintService.sample(url: newURL)
            if let existing = try database.fetchMediaItem(id: mediaItemID) {
                relinkMismatches = MediaIdentityMatcher.relinkWarnings(
                    existing: existing,
                    candidateURL: newURL,
                    candidateSample: sample
                )
            }
            let access = SecurityScopedAccessSession(url: newURL)
            let bookmark = access.makeBookmarkData()
            access.release()

            let updated = try database.relinkMediaItem(
                mediaItemID: mediaItemID,
                to: newURL,
                title: newURL.lastPathComponent,
                sample: sample,
                securityBookmarkData: bookmark
            )
            missingMediaItem = nil
            activeMediaItemID = updated.id
            activeMediaItem = updated
            await loadURLIntoSessionDirect(newURL, title: updated.title)
            return true
        } catch {
            persistenceWarningBanner = "Relink failed: \(error.localizedDescription)"
            return false
        }
    }

    private func loadURLIntoSessionDirect(_ url: URL, title: String) async {
        await openFile(url: url)
    }

    // MARK: - Local Export & Database Backup / Restore

    public func exportStudyData(format: StudyExportFormat, to destinationURL: URL) throws {
        guard let mediaID = activeMediaItemID else {
            throw PersistenceError.recordNotFound("No active media study record to export.")
        }
        let title = activeMediaItem?.title ?? state.media?.title ?? "Untitled Lecture"
        let data = try StudyExportFormatter.format(
            format,
            mediaTitle: title,
            mediaID: mediaID,
            notes: studyNotes,
            bookmarks: studyBookmarks
        )
        try data.write(to: destinationURL, options: [.atomic])
        showHUD(symbol: "square.and.arrow.up", text: "Exported \(format.displayTitle)")
    }

    @discardableResult
    public func createDatabaseBackup(at destinationBundleURL: URL) throws -> DatabaseBackupManifest {
        guard let database else {
            throw PersistenceError.recordNotFound("Database unavailable for backup.")
        }
        flushStudyStateBeforeMediaSwitch()
        let manifest = try DatabaseBackupService.createBackup(
            from: database,
            destinationBundleURL: destinationBundleURL,
            appVersion: "1.0.0-rc3"
        )
        showHUD(symbol: "externaldrive.badge.checkmark", text: "Backup saved (.mvpbak)")
        return manifest
    }

    @discardableResult
    public func restoreDatabaseBackup(
        from bundleURL: URL,
        faultHook: ((DatabaseBackupService.RestoreStage) throws -> Void)? = nil
    ) async throws -> DatabaseBackupManifest {
        guard let targetURL = databaseURL else {
            throw PersistenceError.invalidData("In-memory test database cannot be restored over a disk path.")
        }
        // Pre-validate before disturbing active playback or closing live database handles.
        _ = try DatabaseBackupService.validateBackup(at: bundleURL)

        // Cancel all DB-dependent background tasks & release active DB references before atomic replacement.
        let pendingLibraryScan = libraryScanTask
        cancelLibraryScan()
        await pendingLibraryScan?.value
        libraryPosterTasks.values.forEach { $0.cancel() }
        libraryPosterTasks.removeAll()
        transcriptSearchTask?.cancel()
        transcriptSearchTask = nil
        transcriptImportTask?.cancel()
        transcriptImportTask = nil
        hoverThumbnailTask?.cancel()
        hoverThumbnailTask = nil
        networkRetryTask?.cancel()
        networkRetryTask = nil
        sleepTimerTask?.cancel()
        sleepTimerTask = nil

        flushStudyStateBeforeMediaSwitch()
        await persistCurrentPositionAndFlush(force: true)
        progressPersistenceCoordinator.gate.advanceDatabaseGeneration()
        await progressPersistenceCoordinator.drain()
        if state.media != nil {
            try? await session?.stop()
        }
        try? database?.close()
        database = nil

        do {
            let outcome = try DatabaseBackupService.restoreBackup(from: bundleURL, to: targetURL, faultHook: faultHook)
            let reopened = try AppDatabase.openOnDisk(at: targetURL, createPreMigrationBackup: false, runRestoreRecovery: false)
            try reopened.finalizeOrphanedActiveStudySessions()
            reloadViewModelState(from: reopened)
            showHUD(symbol: "arrow.uturn.backward.circle.fill", text: "Backup restored cleanly")
            return outcome.manifest
        } catch {
            let isRollbackFailure: Bool = {
                if case DatabaseBackupError.restoreAndRollbackFailed = error { return true }
                return false
            }()
            if !isRollbackFailure, FileManager.default.fileExists(atPath: targetURL.path),
               let recovered = try? AppDatabase.openOnDisk(at: targetURL, createPreMigrationBackup: false, runRestoreRecovery: true) {
                try? recovered.finalizeOrphanedActiveStudySessions()
                reloadViewModelState(from: recovered)
            }
            persistenceWarningBanner = error.localizedDescription
            throw error
        }
    }

    private func reloadViewModelState(from db: AppDatabase) {
        progressPersistenceCoordinator.gate.advanceDatabaseGeneration()
        self.database = db
        self.preferences = (try? db.loadPreferences()) ?? PlayerPreferences()
        self.timelineFilter.showHoverThumbnails = self.preferences.showHoverThumbnails
        self.shortcutConflicts = ShortcutConflictDetector.conflicts(in: self.preferences.customShortcuts)
        self.recentSessions = (try? db.fetchRecentSessions(limit: 12)) ?? []
        self.studyWorkspacePreferences = (try? db.loadStudyWorkspacePreferences()) ?? StudyWorkspacePreferences()
        if let vPresets = try? db.fetchVideoPresets(), !vPresets.isEmpty {
            self.videoPresets = vPresets
        }
        if let aPresets = try? db.fetchAudioPresets(), !aPresets.isEmpty {
            self.audioPresets = aPresets
        }
        if let sPresets = try? db.fetchSubtitlePresets(), !sPresets.isEmpty {
            self.subtitlePresets = sPresets
        }
        if let profiles = try? db.fetchPlaybackProfiles(), !profiles.isEmpty {
            self.playbackProfiles = profiles
        }
        if let activeID = activeMediaItemID, let item = try? db.fetchMediaItem(id: activeID) {
            self.activeMediaItem = item
            loadStudyCollections(for: activeID)
        } else {
            self.activeMediaItemID = nil
            self.activeMediaItem = nil
            clearStudyCollections()
        }
        refreshLibrary()
        Task { [weak self] in
            await self?.refreshThumbnailCacheStats()
        }
    }
}
