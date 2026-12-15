# ADR-003: Local Persistence Strategy — SQLite via GRDB.swift

**Status:** Accepted (Approved by Product Owner at Gate 0, 2026-12-15)  
**Date:** 2026-12-15  
**Phase:** Phase 0 → Phase 1 (Database foundation initialized in Phase 1; full Study Mode schema in Phase 6)

---

## Context

MacVideoPlayer is strictly local-first and offline-capable (no cloud, no mandatory account, zero AI), yet requires durable relational persistence across 26 domain entities (`MediaItem`, `MediaLocation`, `StudyNote`, `Bookmark`, `Chapter`, `TranscriptDocument`, `TranscriptSegment`, `QuestionMarker`, `Flashcard`, `ReviewQueueItem`, `PlaybackProfile`, preferences, etc.), full-text search across long transcripts and notes, atomic transactions, explicit schema migrations, and consistent backup/restore.

## Decision

Adopt **SQLite** via **GRDB.swift** (`v7.12.1`, MIT License, verified Swift 6 / macOS compatible):
1. **Why SQLite + GRDB.swift:**
   - Relational foreign-key integrity (`ON DELETE CASCADE` / `SET NULL`), FTS5 full-text search for notes and 10,000+ transcript segments, WAL mode concurrency, and deterministic `DatabaseMigrator` forward migrations.
   - `GRDB.swift` supports Swift 6 strict concurrency (`ValueObservation`, `DatabasePool`), SQLite `Database.backup(to:)` for consistent `.mvpbak` snapshots, and carries a clean permissive MIT license with minimal footprint.
2. **Why not SwiftData / CoreData:**
   - CoreData/SwiftData schema migration determinism, FTS5 full-text indexing, raw SQL performance across thousands of transcript segments, and portable consistent SQLite backup exports are significantly more predictable and transparent in `GRDB.swift`.
3. **Path-Independent Identity & File Relinking:**
   - Media items are keyed by immutable UUID (`MediaItem.id`), paired with macOS security-scoped bookmark data and a partial-file SHA-256 `contentFingerprint` in `MediaLocation` so moved/renamed files relink cleanly without losing study data.

## Consequences

- **Positive:** Zero risk of cloud lock-in, sub-millisecond FTS5 transcript/note queries, clean `.mvpbak` backup/restore, explicit migration testability.
- **Obligations (Active from Phase 1):** Pin `GRDB.swift` at `exact: "7.12.1"`, commit `Package.resolved` under version control, enforce `DatabaseMigrator` forward migrations and atomic transactions from the initial schema onward, test every migration step against pre-upgrade snapshots, and include MIT attribution in `THIRD_PARTY_NOTICES.md`.
