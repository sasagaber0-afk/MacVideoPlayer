# MacVideoPlayer — Local Data Architecture & SQLite Schema

**Persistence Engine Candidate:** SQLite via `GRDB.swift` (`v7.12.1`, MIT License — see [ADR-003](decisions/ADR-003-persistence-sqlite-grdb.md))  
**Target Implementation Phase:** Phase 3 (lightweight per-media track preferences) → Phase 6 (full relational Study Mode schema & migrations)

---

## 1. Core Data-Integrity Principles

1. **Path-independent identity:** Every `MediaItem` receives an immutable UUID primary key (`id`). Moving or renaming a video file updates `MediaLocation` via a relinking workflow without losing notes, bookmarks, chapters, flashcards, transcript links, or resume position.
2. **Never delete original user media:** Removing a record from the library deletes database rows and cached thumbnails only. Original files on disk or removable drives are never trashed or modified.
3. **Security-scoped bookmarks:** Store macOS security-scoped bookmark `Data` blobs in `MediaLocation` and watched-folder records so access persists cleanly across launches under App Sandbox.
4. **Direct playback without import:** Opening a video directly does not pollute the curated library unless the user imports it or enables history/resume tracking; transient/direct playback records are flagged cleanly (`isLibraryMember`).
5. **Migration & crash safety:** WAL journaling (`PRAGMA journal_mode = WAL`), `PRAGMA foreign_keys = ON`, atomic transactions for multi-table edits, forward-only numbered `DatabaseMigrator` migrations, and user-initiated export/backup + restore with pre-restore safety snapshot.
6. **Zero AI schema or placeholders:** `Flashcard`, `ReviewQueueItem`, `TranscriptDocument`, `QuestionMarker`, and `Chapter` store strictly user-authored or imported data.

---

## 2. Entity Relationship Overview

```mermaid
erDiagram
    MediaItem ||--o{ MediaLocation : "has locations"
    MediaItem ||--o| MediaMetadata : "has metadata"
    MediaItem ||--o| ResumePosition : "tracks resume"
    MediaItem ||--o{ PlaybackHistory : "logs plays"
    MediaItem ||--o{ Chapter : "has chapters"
    MediaItem ||--o{ Bookmark : "has bookmarks"
    MediaItem ||--o{ StudyNote : "has notes"
    MediaItem ||--o{ StudySession : "logs study"
    MediaItem ||--o{ TranscriptDocument : "has transcripts"
    TranscriptDocument ||--o{ TranscriptSegment : "contains"
    MediaItem ||--o{ QuestionMarker : "has questions"
    MediaItem ||--o{ Flashcard : "links flashcards"
    TranscriptSegment ||--o{ Flashcard : "optional source"
    MediaItem ||--o{ ReviewQueueItem : "queued in"
    MediaItem ||--o{ ABLoopPreset : "has loops"
    MediaItem ||--o| SubtitlePreference : "overrides subs"
    MediaItem ||--o| AudioPreference : "overrides audio"
    MediaItem ||--o| VideoPreference : "overrides video"
    MediaItem ||--o{ ThumbnailCacheEntry : "caches thumbs"
    Playlist ||--o{ PlaylistEntry : "orders"
    MediaItem ||--o{ PlaylistEntry : "appears in"
    Collection ||--o{ CollectionItem : "organizes"
    MediaItem ||--o{ CollectionItem : "member of"
    StudyProfile ||--o{ MediaItem : "optional default"
    PlaybackProfile ||--o{ UserSetting : "stores presets"
```

---

## 3. Complete Entity Catalog (All 26 Domain Entities)

### 3.1 Media Identity & Library Entities

| Entity | Primary Key | Key Columns | Foreign Keys & Indexes |
|---|---|---|---|
| `MediaItem` | `id: TEXT (UUID)` | `title`, `contentFingerprint` (partial SHA-256 head+tail+size for relinking/duplicate detection), `isLibraryMember`, `isFavorite`, `mediaType`, `createdAt`, `updatedAt` | `INDEX(contentFingerprint)`, `INDEX(isFavorite)` |
| `MediaLocation` | `id: TEXT (UUID)` | `mediaItemId`, `urlString`, `volumeUUID`, `relativePath`, `securityBookmarkData: BLOB?`, `availabilityState` (`available`/`offline`/`missing`), `lastVerifiedAt`, `isPrimary` | `FK mediaItemId → MediaItem(id) ON DELETE CASCADE`; `INDEX(mediaItemId, isPrimary)`, `UNIQUE(urlString)` |
| `MediaMetadata` | `mediaItemId: TEXT (PK/FK)` | `durationSec`, `width`, `height`, `fps`, `videoCodec`, `videoProfile`, `bitDepth`, `audioCodec`, `audioChannels`, `containerFormat`, `fileSizeBytes`, `hasHDR`, `embeddedTrackSummaryJSON` | `FK mediaItemId → MediaItem(id) ON DELETE CASCADE` |
| `PlaybackHistory` | `id: TEXT (UUID)` | `mediaItemId`, `startedAt`, `endedAt`, `watchedSeconds`, `completed` | `FK mediaItemId → MediaItem(id) ON DELETE CASCADE`; `INDEX(startedAt DESC)` |
| `ResumePosition` | `mediaItemId: TEXT (PK/FK)` | `positionSec`, `durationSec`, `updatedAt`, `isCompleted` | `FK mediaItemId → MediaItem(id) ON DELETE CASCADE`; `INDEX(updatedAt DESC)` |
| `Playlist` | `id: TEXT (UUID)` | `name`, `repeatMode`, `shuffleEnabled`, `createdAt`, `updatedAt` | — |
| `PlaylistEntry` | `id: TEXT (UUID)` | `playlistId`, `mediaItemId`, `sortOrder`, `addedAt` | `FK playlistId → Playlist(id) ON DELETE CASCADE`, `FK mediaItemId → MediaItem(id) ON DELETE CASCADE`; `INDEX(playlistId, sortOrder)` |
| `Collection` | `id: TEXT (UUID)` | `parentId?`, `name`, `kind` (`course`/`subject`/`custom`), `colorToken`, `sortOrder`, `createdAt` | `FK parentId → Collection(id) ON DELETE CASCADE`; `INDEX(parentId, sortOrder)` |
| `CollectionItem` | `collectionId, mediaItemId` | `sortOrder`, `addedAt` | `FK collectionId → Collection(id) ON DELETE CASCADE`, `FK mediaItemId → MediaItem(id) ON DELETE CASCADE` |
| `ThumbnailCacheEntry` | `id: TEXT (UUID)` | `mediaItemId`, `timestampSec`, `width`, `height`, `relativeCachePath`, `byteSize`, `lastAccessedAt` | `FK mediaItemId → MediaItem(id) ON DELETE CASCADE`; `UNIQUE(mediaItemId, timestampSec, width)` |

### 3.2 Study Mode & Transcript Entities (100% User-Authored / Imported)

| Entity | Primary Key | Key Columns | Foreign Keys & Indexes |
|---|---|---|---|
| `Chapter` | `id: TEXT (UUID)` | `mediaItemId`, `source` (`embedded`/`user`), `title`, `startSec`, `endSec?`, `sortOrder`, `isHidden` | `FK mediaItemId → MediaItem(id) ON DELETE CASCADE`; `INDEX(mediaItemId, startSec)` |
| `Bookmark` | `id: TEXT (UUID)` | `mediaItemId`, `timestampSec`, `title`, `description`, `category`, `colorToken`, `createdAt`, `updatedAt` | `FK mediaItemId → MediaItem(id) ON DELETE CASCADE`; `INDEX(mediaItemId, timestampSec)` |
| `StudyNote` | `id: TEXT (UUID)` | `mediaItemId`, `timestampSec`, `endTimestampSec?`, `title`, `bodyMarkdown`, `category`, `tagsJSON`, `colorToken`, `chapterId?`, `bookmarkId?`, `transcriptSegmentId?`, `createdAt`, `updatedAt` | `FK mediaItemId → MediaItem(id) ON DELETE CASCADE`, optional nullable FKs with `ON DELETE SET NULL`; `INDEX(mediaItemId, timestampSec)` + FTS5 virtual table `StudyNoteFTS` |
| `StudySession` | `id: TEXT (UUID)` | `mediaItemId`, `studyProfileId?`, `startedAt`, `endedAt?`, `activeSeconds`, `notesCreatedCount`, `flashcardsReviewedCount` | `FK mediaItemId → MediaItem(id) ON DELETE CASCADE` |
| `TranscriptDocument` | `id: TEXT (UUID)` | `mediaItemId`, `title`, `sourceFormat` (`srt`/`vtt`/`txt`/`manual`), `sourceFilename?`, `languageCode`, `syncOffsetSec`, `createdAt`, `updatedAt` | `FK mediaItemId → MediaItem(id) ON DELETE CASCADE` |
| `TranscriptSegment` | `id: TEXT (UUID)` | `documentId`, `sequenceIndex`, `startSec`, `endSec`, `text`, `isEditedByUser` | `FK documentId → TranscriptDocument(id) ON DELETE CASCADE`; `INDEX(documentId, startSec)` + FTS5 virtual table `TranscriptSegmentFTS` |
| `QuestionMarker` | `id: TEXT (UUID)` | `mediaItemId`, `timestampSec`, `promptText`, `answerText?`, `markerKind` (`question`/`review_important`), `status` (`unresolved`/`reviewed`), `tagsJSON`, `createdAt` | `FK mediaItemId → MediaItem(id) ON DELETE CASCADE`; `INDEX(mediaItemId, timestampSec)` |
| `Flashcard` | `id: TEXT (UUID)` | `mediaItemId`, `transcriptSegmentId?`, `timestampSec`, `frontText`, `backText`, `tagsJSON`, `blindReviewDefaultHidden`, `createdAt`, `updatedAt` | `FK mediaItemId → MediaItem(id) ON DELETE CASCADE`, `FK transcriptSegmentId → TranscriptSegment(id) ON DELETE SET NULL`; `INDEX(mediaItemId, timestampSec)` |
| `ReviewQueueItem` | `id: TEXT (UUID)` | `mediaItemId`, `targetKind` (`media`/`segment`/`question`/`flashcard`), `targetId`, `status` (`queued`/`in_review`/`mastered`), `priorityOrder`, `dueDate?`, `lastReviewedAt?`, `reviewCount` | `FK mediaItemId → MediaItem(id) ON DELETE CASCADE`; `INDEX(status, dueDate)` |
| `ABLoopPreset` | `id: TEXT (UUID)` | `mediaItemId`, `label`, `startSec`, `endSec`, `repeatCountLimit?`, `createdAt` | `FK mediaItemId → MediaItem(id) ON DELETE CASCADE`; `INDEX(mediaItemId)` |

### 3.3 Preferences, Profiles & Settings Entities

| Entity | Primary Key | Key Columns | Foreign Keys & Notes |
|---|---|---|---|
| `SubtitlePreference` | `id: TEXT (UUID)` | `scopeKind` (`media`/`profile`/`global`), `mediaItemId?`, `profileId?`, `enabled`, `primaryTrackSelector`, `secondaryTrackSelector?`, `delaySec`, `presetName`, `fontFamily`, `fontSize`, `fontWeight`, `textColorHex`, `outlineWidth`, `outlineColorHex`, `shadowOpacity`, `backgroundOpacity`, `backgroundColorHex`, `verticalMarginPt`, `horizontalMarginPt`, `lineSpacing`, `alignment`, `maxLineWidthPercent`, `secondaryStyleJSON?` | Unique constraint per `(scopeKind, mediaItemId, profileId)` |
| `AudioPreference` | `id: TEXT (UUID)` | `scopeKind` (`media`/`profile`/`global`), `mediaItemId?`, `profileId?`, `trackSelector`, `delaySec`, `volume`, `isMuted`, `channelMode` (`auto`/`stereo`/`mono`), `eqPresetName`, `eqBandsJSON`, `normalizeLoudness`, `speechClarityEnabled`, `noiseReductionEnabled`, `pitchCorrectionEnabled`, `outputDeviceUID?` | Unique constraint per `(scopeKind, mediaItemId, profileId)` |
| `VideoPreference` | `id: TEXT (UUID)` | `scopeKind` (`media`/`profile`/`global`), `mediaItemId?`, `profileId?`, `presetName`, `brightness`, `contrast`, `saturation`, `gamma`, `hue`, `sharpness`, `zoomFactor`, `panX`, `panY`, `aspectRatioOverride`, `rotationDegrees`, `cropRectString?`, `flipHorizontal`, `flipVertical` | Unique constraint per `(scopeKind, mediaItemId, profileId)` |
| `PlaybackProfile` | `id: TEXT (UUID)` | `name` (`Cinema`/`Lecture`/`Medical Study`/`Minimal`/`Custom`), `isBuiltIn`, `defaultSpeed`, `seekForwardSec`, `seekBackwardSec`, `preferredLayoutMode`, `panelsStateJSON`, `updatedAt` | Referenced by scoped preference tables |
| `StudyProfile` | `id: TEXT (UUID)` | `name`, `defaultSpeedPresetsJSON`, `blindReviewEnabled`, `autoPauseOnNote`, `preferredPanelsJSON`, `skipIntroSec?`, `skipOutroSec?`, `updatedAt` | Never overwrites per-video notes/bookmarks |
| `UserSetting` | `key: TEXT (PK)` | `valueJSON`, `updatedAt` | Appearance, accent color, shortcuts, watched folders config, cache limits; Phase 4–5 also store `subtitle_presets`, `video_subtitle_styles`, `video_presets`, `video_studio_preferences`, `audio_presets`, `audio_studio_preferences`, `zoom_persistence_policy_v1`, and profile payloads via GRDB migrations `v1`–`v5` |

---

## 4. Relinking & Duplicate Detection Strategy

- **Identity matching on file move/rename:**
  1. Primary check: resolve `securityBookmarkData` (`URL(resolvingBookmarkData:options:)` handles Finder moves/renames on the same APFS/HFS+ volume automatically!).
  2. Fallback check (cross-volume or copy): compare `fileSizeBytes` + `contentFingerprint` (SHA-256 of first 64 KB + middle 64 KB + last 64 KB + exact byte length) so relinking matches reliably in < 5 ms even on 4 GB lectures.
- **Duplicate reporting:** Group `MediaItem` rows sharing identical `contentFingerprint` and surface them in a user-controlled inspection sheet. Never delete duplicates automatically.

---

## 5. Backup, Export & Restore Format

- **Full backup bundle (`.mvpbak` directory bundle):**
  - `manifest.json` (`formatVersion`, `schemaMigrationCount`, `appVersion`, `createdAt`, `sqliteSHA256`, `includesMediaFiles: false`).
  - Single-file `DELETE`-journal SQLite snapshot produced online under WAL via `DatabaseWriter.backup(to:)`, excluding original media/subtitle files and regenerable caches.
  - Restore validates manifest, schema version bounds, SHA-256 checksum, `PRAGMA integrity_check`, and `PRAGMA foreign_key_check`, takes an automatic pre-restore recovery snapshot (`Backups/pre-restore-*.sqlite`), closes active pools (`AppDatabase.close()`), and restores atomically with automatic rollback on failure (`ADR-005`).
- **Pre-migration & restore crash-recovery safety (`v6`–`v7`):** Existing on-disk databases automatically receive a `Backups/pre-migration-*.sqlite` GRDB online snapshot before any unapplied migration executes. `v6` adds `media_items`, `media_locations`, `media_key_aliases`, `resume_positions`, `playback_history`, `media_bookmarks`, `media_chapters`, `study_notes`, `study_notes_fts` (FTS5 `unicode61`), `question_markers`, `flashcards`, `review_queue_items`, `watched_intervals`, `study_sessions`, and `ab_loop_presets`, while migrating Phase 1–5 `recent_media_sessions` and preference keys non-destructively. `v7_phase7_transcript_workspace` adds `transcripts`, `transcript_segments`, `transcript_segments_fts` (FTS5 `unicode61` with `AI`/`AD`/`AU` triggers), and indexes on `study_notes(transcriptSegmentID)` and `flashcards(transcriptSegmentID)` (nullable foreign-key links nulled on transcript replacement so study records survive). `DatabaseBackupService` (`maxSupportedSchemaMigrations = 7`, `.mvpbak` v6/v7 compatible) writes a durable `<db>.restore-state.json` journal across `preparing`/`replacing`/`verifying`/`committed` stages and `<db>.restore-staging.sqlite`, enabling `AppDatabase.openOnDisk(..., runRestoreRecovery: true)` to recover cleanly from `SIGKILL` process termination without silently creating an empty database.
- **Portable study export:** Markdown (`.md`), UTF-8 Plain Text (`.txt`), RFC-4180 CSV (`.csv` with UTF-8 BOM + spreadsheet formula-injection neutralization), and structured JSON (`.json`) for Notes and Bookmarks without leaking private absolute paths by default.

---

## Phase 8 Additions — Smart Timeline (`v8_phase8_smart_timeline`)

- **`thumbnail_cache_entries`:** Stores `cacheKey` (SHA-256 of `mediaIdentityKey | contentFingerprint | fileSizeBytes | quantizedSec`), `mediaIdentityKey`, `contentFingerprint`, `timestampSec`, `fileName` (`<sha256>.jpg`), `byteSize`, `width`, `height`, `createdAt`, and `lastAccessedAt`, with indexes on `mediaIdentityKey` and `lastAccessedAt`. Backed by `DatabaseBackupService` (`maxSupportedSchemaMigrations = 8`, `.mvpbak` v6/v7/v8 compatible).

---

## Phase 9 Additions — Media Library (`v9_phase9_media_library`)

- **`watched_folders`:** User-selected folders with `securityBookmarkData`, `isRecursive`, `isEnabled`, `lastScannedAt`.
- **`library_collections` & `library_collection_items`:** Hierarchical `course` → `subject` (via `parentID`), `collection`, and `playlist` organization without modifying original media paths.
- **Indexes:** `idx_media_items_library_title`, `idx_media_items_favorite`, `idx_media_items_fingerprint_size`, `idx_library_collections_kind_parent`, `idx_library_collection_items_media`. Backed by `DatabaseBackupService` (`maxSupportedSchemaMigrations = 9`).

---

## Phase 11 Additions — Customization & QoL (`v10_phase11_customization_profiles`)

- **`playback_profiles`:** Stores `id`, `name`, `isBuiltIn` (4 protected built-ins: `Cinema`, `Lecture`, `Medical Study`, `Minimal`), and `payloadJSON`.
- **`media_skip_ranges`:** Per-media `introStartSec`/`introEndSec` and `outroStartSec`/`outroEndSec` (`ON DELETE CASCADE` to `media_items`). Backed by `DatabaseBackupService` (`maxSupportedSchemaMigrations = 10`).

---

## Gate 12A Additions — Privacy & Unified Identity (`v11_gate12a_privacy_and_hardening`)

- **Sanitization Migration (`v11`):** Strips embedded credentials (`user:password@`) and sensitive query tokens from persisted remote URLs in `recent_media_sessions` and `media_locations`, leaving local `file://` history intact.
- **Unified Library Identity:** `LibraryRepository.ingestScannedFiles` delegates exclusively to `StudyRepository.resolveIncomingMedia` (`MediaIdentityMatcher.resolve`) and `createMediaItem`/`relinkMediaItem`, eliminating divergent matching rules.

---

## Phase 12B (RC3) Additions — Privacy-Safe Persistence (`v12_rc3_privacy_hardening`)

- **`recent_media_sessions.requiresReauthorization` (`INTEGER NOT NULL DEFAULT 0`):** Explicit persisted flag marking remote URLs whose credentials, query strings, fragments, or sensitive path segments were stripped prior to storage, preventing silent replay.
- **Migration (`v12`):** Backfills any `id IS NULL` rows left by legacy `v11` replacements, strips all query strings/fragments/userinfo/sensitive path segments across `recent_media_sessions`, `media_locations`, Phase 3–5 per-media preference tables, and `thumbnail_cache_entries` with collision-safe deduplication keeping the most recent row (`maxSupportedSchemaMigrations = 12`).
