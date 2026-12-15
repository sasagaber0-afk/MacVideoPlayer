# ADR-005: Schema Migrations, Pre-Migration Snapshots, and `.mvpbak` Backup/Restore

- **Status:** Accepted (Phase 6)
- **Date:** 2026-12-15
- **Context:** Phase 6 introduces relational study records (`media_bookmarks`, `study_notes`, `study_notes_fts` FTS5 Unicode61, `media_chapters`, `question_markers`, `flashcards`, `review_queue_items`, `watched_intervals`, `study_sessions`, `ab_loop_presets`, `resume_positions`, `playback_history`) that learners accumulate over months or years. Schema upgrades or restores must never corrupt or lose prior Phase 1–5 settings or study data.
- **Decision:**
  1. Forward-only additive GRDB migration `v6_phase6_study_foundation` creates all normalized Study tables with `PRAGMA foreign_keys = ON`, `ON DELETE CASCADE` from `media_items`, and `ON DELETE SET NULL` for optional note links (`chapterID`, `bookmarkID`), while reconciling legacy `recent_media_sessions` and Phase 3–5 per-video keys non-destructively.
  2. `AppDatabase.openOnDisk` inspects `migrator.hasCompletedMigrations(db)` prior to migrating existing on-disk databases and captures an automatic GRDB online `backup(to:)` snapshot under `Backups/pre-migration-*.sqlite` before executing any unapplied migration. Failed migrations leave the original/backup DB recoverable without silent reset.
  3. `.mvpbak` bundles (`DatabaseBackupService`) pair `manifest.json` (format version, schema migration count, app version, SHA-256 checksum, `includesMediaFiles: false`) with a single-file `DELETE`-journal SQLite snapshot generated safely under live WAL writers. Restore validates manifest, version bounds, SHA-256, `PRAGMA integrity_check`, and `PRAGMA foreign_key_check`, takes an automatic pre-restore safety snapshot, closes active handles (`AppDatabase.close()`), and restores atomically with automatic rollback on error.
- **Consequences:** Crash-safe, WAL-safe portable backups excluding large media files; deterministic pre-migration and pre-restore recovery paths.
