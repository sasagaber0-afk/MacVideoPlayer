import AppKit
import Domain
import Foundation
import MediaServices
import Persistence
import Playback

public struct PendingTranscriptImport: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let mediaItemID: UUID
    public let fileURL: URL
    public let document: TranscriptDocument
    public let segments: [TranscriptSegment]
    public let result: TranscriptImportResult
    public let willReplaceExisting: Bool

    public init(
        id: UUID = UUID(),
        mediaItemID: UUID,
        fileURL: URL,
        document: TranscriptDocument,
        segments: [TranscriptSegment],
        result: TranscriptImportResult,
        willReplaceExisting: Bool
    ) {
        self.id = id
        self.mediaItemID = mediaItemID
        self.fileURL = fileURL
        self.document = document
        self.segments = segments
        self.result = result
        self.willReplaceExisting = willReplaceExisting
    }
}

extension PlayerViewModel {
    // MARK: - Loading & Lifecycle Isolation

    func loadTranscriptState(for mediaID: UUID) {
        transcriptGeneration &+= 1
        transcriptSearchTask?.cancel()
        transcriptSearchTask = nil
        pendingTranscriptImport = nil
        isEditingTranscriptSegment = false
        editingTranscriptSegmentID = nil
        hasUnsavedTranscriptEdits = false
        transcriptSearchQuery = ""
        transcriptSearchMatches = []
        currentTranscriptMatchIndex = 0

        guard let database else {
            activeTranscript = nil
            transcriptSegments = []
            transcriptIndex = TranscriptTimelineIndex(segments: [])
            activeTranscriptSegmentID = nil
            selectedTranscriptSegmentID = nil
            return
        }

        do {
            if let loaded = try database.fetchPrimaryTranscript(mediaItemID: mediaID) {
                activeTranscript = loaded.document
                transcriptSegments = loaded.segments
                transcriptIndex = TranscriptTimelineIndex(segments: loaded.segments)
                updateActiveTranscriptSegment(forMediaTime: state.currentTime)
            } else {
                activeTranscript = nil
                transcriptSegments = []
                transcriptIndex = TranscriptTimelineIndex(segments: [])
                activeTranscriptSegmentID = nil
            }
            selectedTranscriptSegmentID = nil
        } catch {
            persistenceWarningBanner = "Failed to load transcript: \(error.localizedDescription)"
        }
    }

    func clearTranscriptState() {
        transcriptGeneration &+= 1
        transcriptSearchTask?.cancel()
        transcriptSearchTask = nil
        transcriptImportTask?.cancel()
        transcriptImportTask = nil
        pendingTranscriptImport = nil
        activeTranscript = nil
        transcriptSegments = []
        transcriptIndex = TranscriptTimelineIndex(segments: [])
        activeTranscriptSegmentID = nil
        selectedTranscriptSegmentID = nil
        transcriptSearchQuery = ""
        transcriptSearchMatches = []
        currentTranscriptMatchIndex = 0
        isEditingTranscriptSegment = false
        editingTranscriptSegmentID = nil
        hasUnsavedTranscriptEdits = false
        isImportingTranscript = false
        clearTemporarySegmentRepeatOnMediaSwitch()
    }

    func rebuildTranscriptIndexAndActiveSegment() {
        transcriptIndex = TranscriptTimelineIndex(segments: transcriptSegments)
        updateActiveTranscriptSegment(forMediaTime: state.currentTime)
    }

    public func updateActiveTranscriptSegment(forMediaTime mediaTime: Double) {
        guard let doc = activeTranscript, !transcriptIndex.isEmpty else {
            if activeTranscriptSegmentID != nil {
                activeTranscriptSegmentID = nil
            }
            return
        }
        let duration: Double? = state.duration > 0 ? state.duration : nil
        let resolved = transcriptIndex.activeSegmentID(at: mediaTime, offset: doc.syncOffsetSec, mediaDuration: duration)
        if activeTranscriptSegmentID != resolved {
            activeTranscriptSegmentID = resolved
        }
    }

    // MARK: - Import (Zero AI, Non-Destructive, Background Parsing)

    /// Reads and parses an external transcript file asynchronously using security-scoped access.
    /// If `requireConfirmationIfExistingOrWarnings` is true and an existing transcript would be replaced
    /// or diagnostics were emitted, sets `pendingTranscriptImport` instead of overwriting silently.
    public func importTranscriptFile(
        url: URL,
        requireConfirmationIfExistingOrWarnings: Bool = true
    ) async {
        guard let mediaID = activeMediaItemID else {
            persistenceWarningBanner = "Open a video before importing a transcript."
            return
        }

        let targetGeneration = transcriptGeneration
        let targetMediaID = mediaID
        let willReplace = (activeTranscript != nil)

        transcriptImportTask?.cancel()
        isImportingTranscript = true

        let task = Task<Void, Never> { @MainActor [weak self] in
            guard let self else { return }
            let docID = UUID()
            let parsedOutcome: Result<(TranscriptDocument, TranscriptImportResult), Error> = await Task.detached(priority: .userInitiated) {
                let access = SecurityScopedAccessSession(url: url)
                defer { access.release() }
                do {
                    let format = try TranscriptParser.detectFormat(for: url)
                    let data = try Data(contentsOf: url)
                    let result = try TranscriptParser.parse(
                        data: data,
                        fileExtension: format.rawValue,
                        transcriptID: docID,
                        mediaItemID: targetMediaID
                    )
                    let doc = TranscriptDocument(
                        id: docID,
                        mediaItemID: targetMediaID,
                        title: url.deletingPathExtension().lastPathComponent,
                        sourceFormat: result.format,
                        sourceFilename: url.lastPathComponent,
                        sourceFilePath: url.path,
                        syncOffsetSec: 0,
                        isPrimary: true,
                        importDiagnostics: result.diagnostics
                    )
                    return .success((doc, result))
                } catch {
                    return .failure(error)
                }
            }.value

            guard !Task.isCancelled,
                  self.transcriptGeneration == targetGeneration,
                  self.activeMediaItemID == targetMediaID else {
                self.isImportingTranscript = false
                return
            }
            self.isImportingTranscript = false

            switch parsedOutcome {
            case let .failure(error):
                self.persistenceWarningBanner = "Transcript import failed: \(error.localizedDescription)"
            case let .success((doc, result)):
                let pending = PendingTranscriptImport(
                    mediaItemID: targetMediaID,
                    fileURL: url,
                    document: doc,
                    segments: result.segments,
                    result: result,
                    willReplaceExisting: willReplace
                )
                let hasWarnings = result.diagnostics.contains { $0.severity == .warning || $0.severity == .error }
                if requireConfirmationIfExistingOrWarnings && (willReplace || hasWarnings) {
                    self.pendingTranscriptImport = pending
                } else {
                    self.commitTranscriptImport(pending)
                }
            }
        }
        transcriptImportTask = task
        await task.value
    }

    public func confirmPendingTranscriptImport() {
        guard let pending = pendingTranscriptImport else { return }
        pendingTranscriptImport = nil
        commitTranscriptImport(pending)
    }

    public func cancelPendingTranscriptImport() {
        pendingTranscriptImport = nil
    }

    private func commitTranscriptImport(_ pending: PendingTranscriptImport) {
        guard let database, activeMediaItemID == pending.mediaItemID else { return }
        flushUnsavedTranscriptEditsIfNeeded()
        if temporarySegmentRepeat != nil {
            Task { await self.exitTemporarySegmentRepeat() }
        }
        do {
            try database.saveImportedTranscript(
                document: pending.document,
                segments: pending.segments,
                replaceExisting: true
            )
            activeTranscript = pending.document
            transcriptSegments = pending.segments
            rebuildTranscriptIndexAndActiveSegment()
            // Refresh notes & flashcards because replacing cleared stale transcriptSegmentID links safely.
            studyNotes = (try? database.fetchNotes(mediaItemID: pending.mediaItemID)) ?? studyNotes
            flashcards = (try? database.fetchFlashcards(mediaItemID: pending.mediaItemID)) ?? flashcards
            transcriptSearchQuery = ""
            transcriptSearchMatches = []
            currentTranscriptMatchIndex = 0
            showHUD(
                symbol: "doc.text.fill",
                text: "Imported \(pending.segments.count) transcript segment(s)"
            )
        } catch {
            persistenceWarningBanner = "Failed to store transcript: \(error.localizedDescription)"
        }
    }

    // MARK: - Manual Creation & Editing (Preserving Stable Segment IDs)

    @discardableResult
    public func createManualTranscript(title: String? = nil) -> TranscriptDocument? {
        guard let mediaID = activeMediaItemID, let database else { return nil }
        guard activeTranscript == nil else { return activeTranscript }
        let resolvedTitle = (title?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? "\(activeMediaItem?.title ?? "Lecture") Transcript"
        let doc = TranscriptDocument(
            mediaItemID: mediaID,
            title: resolvedTitle,
            sourceFormat: .manual,
            syncOffsetSec: 0,
            isPrimary: true
        )
        do {
            try database.saveImportedTranscript(document: doc, segments: [], replaceExisting: false)
            activeTranscript = doc
            transcriptSegments = []
            rebuildTranscriptIndexAndActiveSegment()
            return doc
        } catch {
            persistenceWarningBanner = "Failed to create transcript: \(error.localizedDescription)"
            return nil
        }
    }

    @discardableResult
    public func addTranscriptSegment(
        text: String,
        startSec: Double? = nil,
        endSec: Double? = nil,
        insertAfterSegmentID: UUID? = nil
    ) -> TranscriptSegment? {
        guard let mediaID = activeMediaItemID, let database else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let doc = activeTranscript ?? createManualTranscript()
        guard let doc else { return nil }

        let now = Date()
        var insertionIndex = transcriptSegments.count
        if let insertAfterSegmentID,
           let idx = transcriptSegments.firstIndex(where: { $0.id == insertAfterSegmentID }) {
            insertionIndex = idx + 1
        }
        let seg = TranscriptSegment(
            transcriptID: doc.id,
            mediaItemID: mediaID,
            sortOrder: insertionIndex,
            startSec: startSec,
            endSec: endSec,
            text: trimmed,
            createdAt: now,
            updatedAt: now
        )
        var updatedList = transcriptSegments
        updatedList.insert(seg, at: insertionIndex)
        for idx in updatedList.indices {
            updatedList[idx].sortOrder = idx
        }

        do {
            try database.upsertTranscriptSegment(seg)
            if insertionIndex < updatedList.count - 1 {
                try database.reorderAndPersistTranscriptSegments(transcriptID: doc.id, orderedSegments: updatedList)
            }
            transcriptSegments = updatedList
            selectedTranscriptSegmentID = seg.id
            rebuildTranscriptIndexAndActiveSegment()
            if !transcriptSearchQuery.isEmpty {
                scheduleTranscriptSearch(query: transcriptSearchQuery)
            }
            return seg
        } catch {
            persistenceWarningBanner = "Failed to add segment: \(error.localizedDescription)"
            return nil
        }
    }

    public func beginEditingTranscriptSegment(_ segment: TranscriptSegment) {
        flushUnsavedTranscriptEditsIfNeeded()
        editingTranscriptSegmentID = segment.id
        editingTranscriptDraftText = segment.text
        editingTranscriptDraftStartText = segment.startSec.map { Self.formatEditableTimestamp($0) } ?? ""
        editingTranscriptDraftEndText = segment.endSec.map { Self.formatEditableTimestamp($0) } ?? ""
        isEditingTranscriptSegment = true
        hasUnsavedTranscriptEdits = false
    }

    public func cancelEditingTranscriptSegment() {
        isEditingTranscriptSegment = false
        editingTranscriptSegmentID = nil
        editingTranscriptDraftText = ""
        editingTranscriptDraftStartText = ""
        editingTranscriptDraftEndText = ""
        hasUnsavedTranscriptEdits = false
    }

    @discardableResult
    public func commitEditingTranscriptSegment() -> Bool {
        guard let segID = editingTranscriptSegmentID,
              let idx = transcriptSegments.firstIndex(where: { $0.id == segID }) else {
            cancelEditingTranscriptSegment()
            return false
        }
        let cleanedText = editingTranscriptDraftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedText.isEmpty else {
            persistenceWarningBanner = "Segment text cannot be empty."
            return false
        }

        let startTrimmed = editingTranscriptDraftStartText.trimmingCharacters(in: .whitespacesAndNewlines)
        let endTrimmed = editingTranscriptDraftEndText.trimmingCharacters(in: .whitespacesAndNewlines)

        let parsedStart: Double?
        if startTrimmed.isEmpty {
            parsedStart = nil
        } else if let s = Self.parseFlexibleTimestampInput(startTrimmed) {
            parsedStart = s
        } else {
            persistenceWarningBanner = "Invalid start time '\(startTrimmed)'. Use MM:SS, HH:MM:SS, or seconds."
            return false
        }

        let parsedEnd: Double?
        if endTrimmed.isEmpty {
            parsedEnd = nil
        } else if let e = Self.parseFlexibleTimestampInput(endTrimmed) {
            guard let s = parsedStart else {
                persistenceWarningBanner = "Set a valid start time before setting an end time."
                return false
            }
            guard e >= s else {
                persistenceWarningBanner = "End time must be greater than or equal to start time."
                return false
            }
            parsedEnd = e
        } else {
            persistenceWarningBanner = "Invalid end time '\(endTrimmed)'. Use MM:SS, HH:MM:SS, or seconds."
            return false
        }

        var updated = transcriptSegments[idx]
        updated.text = cleanedText
        updated.startSec = parsedStart
        updated.endSec = parsedEnd
        updated.updatedAt = Date()

        do {
            try database?.upsertTranscriptSegment(updated)
            transcriptSegments[idx] = updated
            rebuildTranscriptIndexAndActiveSegment()
            if !transcriptSearchQuery.isEmpty {
                scheduleTranscriptSearch(query: transcriptSearchQuery)
            }
            cancelEditingTranscriptSegment()
            return true
        } catch {
            persistenceWarningBanner = "Failed to save segment edit: \(error.localizedDescription)"
            return false
        }
    }

    @discardableResult
    public func updateTranscriptSegment(
        id: UUID,
        text: String,
        startSec: Double?,
        endSec: Double?
    ) -> Bool {
        guard let idx = transcriptSegments.firstIndex(where: { $0.id == id }) else { return false }
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return false }
        var updated = transcriptSegments[idx]
        updated.text = cleaned
        if let s = startSec, s.isFinite, s >= 0 {
            updated.startSec = s
            updated.endSec = (endSec.flatMap { $0.isFinite && $0 >= s ? $0 : nil })
        } else {
            updated.startSec = nil
            updated.endSec = nil
        }
        updated.updatedAt = Date()
        do {
            try database?.upsertTranscriptSegment(updated)
            transcriptSegments[idx] = updated
            rebuildTranscriptIndexAndActiveSegment()
            if !transcriptSearchQuery.isEmpty {
                scheduleTranscriptSearch(query: transcriptSearchQuery)
            }
            return true
        } catch {
            persistenceWarningBanner = "Failed to update segment: \(error.localizedDescription)"
            return false
        }
    }

    public func deleteTranscriptSegment(_ segment: TranscriptSegment) {
        guard let mediaID = activeMediaItemID, let database else { return }
        do {
            try database.deleteTranscriptSegment(segmentID: segment.id, mediaItemID: mediaID)
            var next = transcriptSegments.filter { $0.id != segment.id }
            for idx in next.indices { next[idx].sortOrder = idx }
            if let doc = activeTranscript {
                try? database.reorderAndPersistTranscriptSegments(transcriptID: doc.id, orderedSegments: next)
            }
            transcriptSegments = next
            if editingTranscriptSegmentID == segment.id {
                cancelEditingTranscriptSegment()
            }
            if selectedTranscriptSegmentID == segment.id {
                selectedTranscriptSegmentID = nil
            }
            if temporarySegmentRepeat?.segmentID == segment.id {
                Task { await self.exitTemporarySegmentRepeat() }
            }
            // Refresh linked notes & flashcards since transcriptSegmentID was cleared without deleting user records.
            studyNotes = (try? database.fetchNotes(mediaItemID: mediaID)) ?? studyNotes
            flashcards = (try? database.fetchFlashcards(mediaItemID: mediaID)) ?? flashcards
            rebuildTranscriptIndexAndActiveSegment()
            if !transcriptSearchQuery.isEmpty {
                scheduleTranscriptSearch(query: transcriptSearchQuery)
            }
        } catch {
            persistenceWarningBanner = "Failed to delete segment: \(error.localizedDescription)"
        }
    }

    public func moveTranscriptSegment(_ segment: TranscriptSegment, offset: Int) {
        guard let doc = activeTranscript,
              let database,
              let currentIdx = transcriptSegments.firstIndex(where: { $0.id == segment.id }) else { return }
        let targetIdx = max(0, min(transcriptSegments.count - 1, currentIdx + offset))
        guard targetIdx != currentIdx else { return }

        var reordered = transcriptSegments
        let item = reordered.remove(at: currentIdx)
        reordered.insert(item, at: targetIdx)
        for idx in reordered.indices {
            reordered[idx].sortOrder = idx
        }
        do {
            try database.reorderAndPersistTranscriptSegments(transcriptID: doc.id, orderedSegments: reordered)
            transcriptSegments = reordered
            rebuildTranscriptIndexAndActiveSegment()
        } catch {
            persistenceWarningBanner = "Failed to reorder segments: \(error.localizedDescription)"
        }
    }

    public func deleteActiveTranscript() {
        guard let doc = activeTranscript, let mediaID = activeMediaItemID, let database else { return }
        cancelEditingTranscriptSegment()
        if temporarySegmentRepeat != nil {
            Task { await self.exitTemporarySegmentRepeat() }
        }
        do {
            try database.deleteTranscript(transcriptID: doc.id, mediaItemID: mediaID)
            activeTranscript = nil
            transcriptSegments = []
            transcriptIndex = TranscriptTimelineIndex(segments: [])
            activeTranscriptSegmentID = nil
            selectedTranscriptSegmentID = nil
            transcriptSearchQuery = ""
            transcriptSearchMatches = []
            currentTranscriptMatchIndex = 0
            studyNotes = (try? database.fetchNotes(mediaItemID: mediaID)) ?? studyNotes
            flashcards = (try? database.fetchFlashcards(mediaItemID: mediaID)) ?? flashcards
            showHUD(symbol: "trash", text: "Transcript deleted (study notes & cards preserved)")
        } catch {
            persistenceWarningBanner = "Failed to delete transcript: \(error.localizedDescription)"
        }
    }

    public func flushUnsavedTranscriptEditsIfNeeded() {
        guard isEditingTranscriptSegment && hasUnsavedTranscriptEdits else { return }
        _ = commitEditingTranscriptSegment()
    }

    // MARK: - Playback Seek & Synchronization Offset

    public func seekToTranscriptSegment(_ segment: TranscriptSegment) async {
        guard let doc = activeTranscript,
              let rawEffective = segment.effectiveStart(offset: doc.syncOffsetSec) else {
            return
        }
        selectedTranscriptSegmentID = segment.id
        let clamped: Double
        if state.duration > 0 {
            clamped = max(0, min(state.duration, rawEffective))
        } else {
            clamped = max(0, rawEffective)
        }
        if let session {
            _ = await session.waitUntilMediaReady(timeout: 8)
        }
        await seek(to: clamped, mode: .exact)
    }

    public func adjustTranscriptSyncOffset(by deltaSeconds: Double) {
        let current = activeTranscript?.syncOffsetSec ?? 0
        setTranscriptSyncOffset(current + deltaSeconds)
    }

    public func setTranscriptSyncOffset(_ seconds: Double) {
        guard var doc = activeTranscript, seconds.isFinite else { return }
        let clamped = max(-3600, min(3600, (seconds * 100).rounded() / 100))
        doc.syncOffsetSec = clamped
        doc.updatedAt = Date()
        do {
            try database?.updateTranscriptSyncOffset(transcriptID: doc.id, offsetSec: clamped)
            activeTranscript = doc
            updateActiveTranscriptSegment(forMediaTime: state.currentTime)
        } catch {
            persistenceWarningBanner = "Failed to save transcript offset: \(error.localizedDescription)"
        }
    }

    public func resetTranscriptSyncOffset() {
        setTranscriptSyncOffset(0)
    }

    // MARK: - Search & Navigation (Off-Main-Actor Debounced FTS5 / Safe Fallback)

    public func scheduleTranscriptSearch(query: String) {
        transcriptSearchQuery = query
        transcriptSearchTask?.cancel()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let doc = activeTranscript, let database else {
            transcriptSearchMatches = []
            currentTranscriptMatchIndex = 0
            return
        }

        let targetGen = transcriptGeneration
        let targetDocID = doc.id
        transcriptSearchTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled, let self else { return }
            let matches = await self.performTranscriptSearch(query: trimmed, transcriptID: targetDocID, database: database)
            guard !Task.isCancelled,
                  self.transcriptGeneration == targetGen,
                  self.activeTranscript?.id == targetDocID else { return }
            self.transcriptSearchMatches = matches
            self.currentTranscriptMatchIndex = matches.isEmpty ? 0 : 0
            if let first = matches.first {
                self.selectedTranscriptSegmentID = first.segmentID
            }
        }
    }

    public func runTranscriptSearchNow(query: String) async {
        transcriptSearchQuery = query
        transcriptSearchTask?.cancel()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let doc = activeTranscript, let database else {
            transcriptSearchMatches = []
            currentTranscriptMatchIndex = 0
            return
        }
        let targetGen = transcriptGeneration
        let matches = await performTranscriptSearch(query: trimmed, transcriptID: doc.id, database: database)
        guard transcriptGeneration == targetGen, activeTranscript?.id == doc.id else { return }
        transcriptSearchMatches = matches
        currentTranscriptMatchIndex = 0
        if let first = matches.first {
            selectedTranscriptSegmentID = first.segmentID
        }
    }

    private func performTranscriptSearch(
        query: String,
        transcriptID: UUID,
        database: AppDatabase
    ) async -> [TranscriptSearchMatch] {
        await Task.detached(priority: .userInitiated) {
            (try? database.searchTranscriptSegments(transcriptID: transcriptID, query: query)) ?? []
        }.value
    }

    public func nextTranscriptSearchMatch() {
        guard !transcriptSearchMatches.isEmpty else { return }
        currentTranscriptMatchIndex = (currentTranscriptMatchIndex + 1) % transcriptSearchMatches.count
        selectedTranscriptSegmentID = transcriptSearchMatches[currentTranscriptMatchIndex].segmentID
    }

    public func previousTranscriptSearchMatch() {
        guard !transcriptSearchMatches.isEmpty else { return }
        currentTranscriptMatchIndex = (currentTranscriptMatchIndex - 1 + transcriptSearchMatches.count) % transcriptSearchMatches.count
        selectedTranscriptSegmentID = transcriptSearchMatches[currentTranscriptMatchIndex].segmentID
    }

    public func clearTranscriptSearch() {
        transcriptSearchTask?.cancel()
        transcriptSearchTask = nil
        transcriptSearchQuery = ""
        transcriptSearchMatches = []
        currentTranscriptMatchIndex = 0
    }

    // MARK: - Study Item Creation From Segment

    public func copyTranscriptSegmentText(_ segment: TranscriptSegment) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(segment.text, forType: .string)
        showHUD(symbol: "doc.on.doc", text: "Copied segment text")
    }

    public func resolvedStudyTimestamp(for segment: TranscriptSegment, explicitFallbackTimestamp: TimeInterval?) -> TimeInterval? {
        if let effective = segment.effectiveStart(offset: activeTranscript?.syncOffsetSec ?? 0) {
            return StudyTimestampValidator.sanitize(effective, duration: state.duration > 0 ? state.duration : nil)
        }
        if let explicitFallbackTimestamp, explicitFallbackTimestamp.isFinite, explicitFallbackTimestamp >= 0 {
            return StudyTimestampValidator.sanitize(explicitFallbackTimestamp, duration: state.duration > 0 ? state.duration : nil)
        }
        return nil
    }

    @discardableResult
    public func createBookmarkFromTranscriptSegment(
        _ segment: TranscriptSegment,
        explicitFallbackTimestamp: TimeInterval? = nil
    ) -> MediaBookmark? {
        guard let ts = resolvedStudyTimestamp(for: segment, explicitFallbackTimestamp: explicitFallbackTimestamp) else {
            persistenceWarningBanner = "Untimed transcript segment requires an explicit valid timestamp before creating a timestamped bookmark."
            return nil
        }
        let preview = String(segment.text.prefix(64))
        return addQuickBookmark(
            title: preview.isEmpty ? nil : preview,
            details: segment.text,
            category: "Transcript",
            capturedTimestamp: ts
        )
    }

    @discardableResult
    public func createNoteFromTranscriptSegment(
        _ segment: TranscriptSegment,
        title: String = "",
        bodyMarkdown: String? = nil,
        explicitFallbackTimestamp: TimeInterval? = nil
    ) -> StudyNote? {
        guard let ts = resolvedStudyTimestamp(for: segment, explicitFallbackTimestamp: explicitFallbackTimestamp) else {
            persistenceWarningBanner = "Untimed transcript segment requires an explicit valid timestamp before creating a timestamped note."
            return nil
        }
        let resolvedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? String(segment.text.prefix(48))
            : title
        let resolvedBody = bodyMarkdown ?? segment.text
        return saveNote(
            timestampSec: ts,
            title: resolvedTitle,
            bodyMarkdown: resolvedBody,
            category: "Transcript",
            transcriptSegmentID: segment.id
        )
    }

    @discardableResult
    public func createQuestionFromTranscriptSegment(
        _ segment: TranscriptSegment,
        promptText: String,
        answerText: String = "",
        explicitFallbackTimestamp: TimeInterval? = nil
    ) -> QuestionMarker? {
        guard let ts = resolvedStudyTimestamp(for: segment, explicitFallbackTimestamp: explicitFallbackTimestamp) else {
            persistenceWarningBanner = "Untimed transcript segment requires an explicit valid timestamp before creating a question marker."
            return nil
        }
        return addQuestionMarker(
            promptText: promptText,
            answerText: answerText,
            category: "Transcript",
            timestampSec: ts
        )
    }

    @discardableResult
    public func createFlashcardFromTranscriptSegment(
        _ segment: TranscriptSegment,
        frontText: String,
        backText: String,
        explicitFallbackTimestamp: TimeInterval? = nil
    ) -> Flashcard? {
        guard let ts = resolvedStudyTimestamp(for: segment, explicitFallbackTimestamp: explicitFallbackTimestamp) else {
            persistenceWarningBanner = "Untimed transcript segment requires an explicit valid timestamp before creating a flashcard."
            return nil
        }
        return addFlashcard(
            frontText: frontText,
            backText: backText,
            category: "Transcript",
            timestampSec: ts,
            transcriptSegmentID: segment.id
        )
    }

    // MARK: - Temporary Segment Repeat (Non-Destructive over Saved A-B Presets)

    public func toggleRepeatTranscriptSegment(_ segment: TranscriptSegment) async {
        if temporarySegmentRepeat?.segmentID == segment.id {
            await exitTemporarySegmentRepeat()
            return
        }
        guard let doc = activeTranscript,
              let interval = segment.effectiveRepeatInterval(
                  offset: doc.syncOffsetSec,
                  mediaDuration: state.duration > 0 ? state.duration : nil
              ) else {
            persistenceWarningBanner = "Selected segment cannot repeat (untimed, missing end time, or outside media bounds)."
            return
        }

        let prevA = temporarySegmentRepeat?.previousABLoopA ?? state.abLoopA
        let prevB = temporarySegmentRepeat?.previousABLoopB ?? state.abLoopB
        temporarySegmentRepeat = TemporarySegmentRepeatState(
            segmentID: segment.id,
            startSec: interval.start,
            endSec: interval.end,
            previousABLoopA: prevA,
            previousABLoopB: prevB
        )
        selectedTranscriptSegmentID = segment.id

        do {
            try await session?.setABLoop(a: interval.start, b: interval.end)
            if state.currentTime < interval.start - 0.05 || state.currentTime >= interval.end {
                await seek(to: interval.start, mode: .exact)
            } else {
                await syncStateFromSession()
            }
            showHUD(
                symbol: "repeat.1",
                text: "Repeating \(TimecodeFormatter.format(interval.start))–\(TimecodeFormatter.format(interval.end))"
            )
        } catch {
            lastErrorBanner = "Segment repeat failed: \(error.localizedDescription)"
        }
    }

    public func exitTemporarySegmentRepeat() async {
        guard let active = temporarySegmentRepeat else { return }
        temporarySegmentRepeat = nil
        do {
            try await session?.setABLoop(a: active.previousABLoopA, b: active.previousABLoopB)
            await syncStateFromSession()
            showHUD(symbol: "repeat", text: "Exited segment repeat")
        } catch {
            lastErrorBanner = "Could not clear segment repeat: \(error.localizedDescription)"
        }
    }

    func clearTemporarySegmentRepeatOnMediaSwitch() {
        guard temporarySegmentRepeat != nil else { return }
        temporarySegmentRepeat = nil
        Task {
            try? await session?.setABLoop(a: nil, b: nil)
        }
    }

    // MARK: - Timestamp Input Helpers

    public static func formatEditableTimestamp(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "" }
        let whole = Int(seconds.rounded(.down))
        let ms = Int(((seconds - Double(whole)) * 1000).rounded())
        let h = whole / 3600
        let m = (whole % 3600) / 60
        let s = whole % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d.%03d", h, m, s, ms)
        }
        return String(format: "%02d:%02d.%03d", m, s, ms)
    }

    public static func parseFlexibleTimestampInput(_ raw: String) -> Double? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if !trimmed.contains(":"), let secs = Double(trimmed.replacingOccurrences(of: ",", with: ".")),
           secs.isFinite, secs >= 0 {
            return secs
        }
        return TranscriptParser.parseTimecode(trimmed, isVTT: true)
    }
}
