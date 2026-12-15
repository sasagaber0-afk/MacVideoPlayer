# ADR-004: Stable Media Identity and Non-Destructive File Relinking

- **Status:** Accepted (Phase 6)
- **Date:** 2026-12-15
- **Context:** Phases 3–5 keyed per-media preferences by `url.absoluteString` and byte size, causing saved preferences and study links to break on file rename/move and creating collision risk if another file reused a previous path. Full-file SHA-256 hashing on multi-gigabyte 1–3 hour lecture recordings on every open would introduce multi-second latency.
- **Decision:**
  1. Every studied or opened file receives a persistent UUID (`MediaItemRecord.id`) backed by `media_items`, `media_locations` (storing `urlString`, macOS `volumeUUID`, SHA-256 hash of `URLResourceKey.fileResourceIdentifierKey`, security-scoped bookmark `Data`, and `availabilityState`), and `media_key_aliases` (bridging legacy Phase 3–5 per-video preference keys).
  2. Off the main actor (`MediaFingerprintService.sample(url:)` via `Task.detached`), compute a partial SHA-256 over the first 64 KB + middle 64 KB + tail 64 KB + big-endian exact `Int64` byte length.
  3. Resolution tiers (`MediaIdentityMatcher.resolve`):
     - Tier 1: Same `(volumeUUID, fileResourceIDHash)` and matching fingerprint -> automatic `.exactMatch` (handles Finder/APFS rename & move cleanly).
     - Tier 2: Same `urlString` with matching fingerprint -> `.exactMatch`; same `urlString` with mismatch -> `.replacedAtPath` (user prompt, never silent merge).
     - Tier 3: Cross-volume move when the prior primary location no longer exists on disk and exactly 1 record shares `(contentFingerprint, fileSizeBytes)` -> `.exactMatch`; if >1 unlinked candidates match -> `.ambiguousMatch` prompt; if an identical copy still exists on disk at another inode/path -> distinct `.newMedia` to avoid cross-polluting separate copies.
  4. Manual relinking updates `media_locations`, refreshes `contentFingerprint`, warns when byte size/fingerprint differs (`MediaIdentityMatcher.relinkWarnings`), and migrates Phase 3–5 per-video keys without modifying original media files or orphaned study records.
- **Consequences:** <5 ms identity sampling regardless of multi-GB lecture size; rename/move/missing-file recovery preserves UUID identity and all Phase 3–6 records; no silent cross-video contamination.
