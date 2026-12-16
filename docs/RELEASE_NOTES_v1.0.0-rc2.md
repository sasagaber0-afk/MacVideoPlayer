# MacVideoPlayer `v1.0.0-rc2` (Build 14) Release Notes

**Status:** `COMPLETE WITH CONDITIONS` (Gate 12A Audit Corrections Applied; pending Developer ID notarization & deferred human/hardware QA).  
**Database Schema:** `v11_gate12a_privacy_and_hardening` (automatic migration from `v1`–`v10`).

## Gate 12A Corrections in `v1.0.0-rc2`
- **Unified Media Identity:** Library scanning and Direct Open now share the single `MediaIdentityMatcher.resolve` policy, protecting study records on in-place edits and path reuse, with recursive/non-recursive offline scoping and surfaced ingestion errors.
- **Remote URL Privacy:** Sensitive stream credentials (`user:password@`, `?token=`) are sanitized before SQLite persistence, recent sessions, and `.mvpbak` backups (`v11` migration cleans existing remote entries).
- **Phase 11 Wiring & Streaming Lifecycle:** Custom shortcut editor + runtime execution, video-surface scroll wheel, reduced-translucency material fallback, Sleep Timer `endOfCurrentItem` precedence over repeat/queue, Intro/Outro skip UI, custom profile updates, stream `"Retry Stream"` button, and honest deferral of system-wide global hotkeys.
- **Restore Rollback Safety:** Failed rollbacks now throw `.restoreAndRollbackFailed` without silently creating an empty database, and all DB-dependent background tasks cancel before restore.
