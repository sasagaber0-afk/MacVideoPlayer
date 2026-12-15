# AGENTS.md — Always-On Project Rules for MacVideoPlayer

These rules are binding across every phase, agent, subagent, and contributor working inside `MacVideoPlayer/`.

## Isolation & Workspace Integrity

1. **Workspace isolation:** All MacVideoPlayer source code, documentation, build artifacts, skills, and git history live exclusively inside `MacVideoPlayer/`. Never modify, delete, move, or pollute files belonging to the parent workspace (`Paradox IM Quiz`, medical lecture directories, PDFs, HTML files, or the parent `.git` repository).
2. **Preserve existing user data:** Never delete or mutate user media files outside `MacVideoPlayer/`, including the read-only lecture corpus in `../01_Nephrology_GN_Visual_Lecture/` through `../06_Nephrology_Remain_Visual_Lecture/`.

## Locked Scope & Platform Constraints

3. **macOS only in the current scope:** Build a native Mac desktop application. Windows, iOS, and Android targets are explicitly out of scope in the current product phase; do not scaffold or build them now.
4. **Native SwiftUI/AppKit application:** Use native Swift (Swift 6 strict concurrency where feasible), SwiftUI, AppKit, and Apple system frameworks. Do not use Electron, React, Chromium, or web-view wrappers.
5. **Zero AI features in the current scope:** No AI transcription, AI summarization, AI-generated chapters/questions/flashcards, semantic search, LLM chat, model downloads, API-key settings, AI providers, or AI placeholder UI. Ordinary playback and all manual study tools must function 100% offline without network access.
6. **Preserve every non-AI requirement:** Every non-AI capability listed in `MAC_VIDEO_PLAYER_MASTER_PLAN.md` and tracked in `docs/FEATURE_TRACEABILITY.md` remains in scope and must not be silently omitted, merged away, or forgotten.

## Phase Discipline & Quality Gates

7. **One phase at a time:** Implement only the active phase's scope. Never start a subsequent phase without explicit product-owner approval of the preceding phase gate.
8. **No fake controls or unsupported claims:** Every visible UI control must map to a genuine engine or domain operation. Report unsupported codecs, protocols, HDR modes, or dual-subtitle limits honestly via capability flags.
9. **No unapproved architecture pivots:** Do not change the approved playback engine, persistence engine, or major architectural boundaries without a written ADR in `docs/decisions/` and product-owner approval.
10. **Never weaken tests:** Do not delete failing tests, weaken assertions, or mark failures as expected to achieve a green gate. Fix defects or report the gate as `FAIL`/`BLOCKED`.
11. **Test on real files and real Mac hardware:** Validate playback, Arabic/English bidirectional subtitles, performance, memory, and thermals on real media files and real Mac hardware, not synthetic compile checks or SwiftUI previews alone.
12. **Report actual execution:** Cite only commands actually run, outputs actually observed, and screenshots/files actually inspected. Never invent test results, timings, or compatibility claims.

## Data Integrity, Licensing & Documentation

13. **Protect user data:** All persistent schema changes must go through explicit, tested migrations (`GRDB.swift`). Provide backup/restore before risky migrations. Never delete original user media files when removing library records.
14. **Dependency & license discipline:** Pin dependency versions, verify licenses and transitive dependencies, and keep `docs/THIRD_PARTY_DEPENDENCIES.md` and `THIRD_PARTY_NOTICES.md` current.
15. **Keep living docs synchronized:** Update `docs/FEATURE_TRACEABILITY.md`, `docs/ROADMAP_AND_PHASE_GATES.md`, `docs/KNOWN_LIMITATIONS.md`, and `docs/PHASE_REPORTS/PHASE-XX.md` at the completion of every phase.

## Mandatory Project Skills

Consult the project-scoped skills in `.agents/skills/` before performing relevant work:

- `macos-liquid-glass-design` — Liquid Glass hierarchy, SwiftUI/AppKit materials, tokens, layout composition, Light/Dark review.
- `swiftui-macos-engineering` — Swift 6 concurrency, feature modules, AppKit bridges, deterministic resource lifecycle.
- `media-engine-integration` — Playback Abstraction Layer, pinned native engine builds, track/capability mapping, hardware decode verification.
- `subtitle-bidi-qa` — SRT/VTT/ASS verification, Arabic RTL shaping, mixed Arabic-English medical terminology, visual inspection.
- `media-player-qa` — Corpus matrix testing, seek/repeat/speed/track tests, memory/CPU checks, defect reporting.
- `macos-release-engineering` — Signing, hardened runtime, entitlements, notarization, DMG/ZIP packaging, clean-install testing.
- `macos-accessibility-performance` — VoiceOver, keyboard focus, Increase Contrast, Reduce Transparency/Motion, main-thread & memory hygiene.
