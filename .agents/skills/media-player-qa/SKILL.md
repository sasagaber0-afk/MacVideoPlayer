---
name: media-player-qa
description: Use when planning, running, or auditing functional, regression, corpus, database, or performance tests for MacVideoPlayer and before declaring any phase gate ready for review.
---

# Media Player QA

## Core Principle

**Evidence before assertions. Run real tests on real media files and real Mac hardware, record exact commands and metrics, and never weaken assertions to turn a gate green.**

## Mandatory QA Matrix

Run all applicable checks for the active phase:

1. **Container & codec corpus:** Validate MP4 (H.264/AAC), MOV (HEVC 8-bit), MKV (HEVC 10-bit/Opus), AV1, VP9/WebM, MPEG-TS, multi-track MKV (audio + subtitle + chapters), 4K 60fps, and corrupt/truncated media.
2. **Core playback state:** Open, play, pause, accurate seek, relative seek (+/-5s, +/-30s), frame step, speed (0.25x–4.0x) with pitch preservation, A-B loop, repeat/shuffle, and clean EOF.
3. **Track & subtitle reliability:** Audio track switching without A/V drift, embedded + external SRT/VTT/ASS load/unload, delay offset, sidecar auto-matching.
4. **Stability & leak tests:** Repeated open → play → seek → close cycles (5x–20x) verifying bounded RSS memory, zero stuck threads, and responsive UI; long-duration playback check (using real 87-min lecture recording).
5. **Persistence & data integrity:** Migration forward tests, backup/restore verification, moved/renamed file relinking preserving notes/bookmarks/flashcards/history, and verifying original media files are never deleted on library removal.
6. **Performance measurements:** Cold launch time, file-select-to-first-frame latency, seek latency, CPU %, RSS memory, and hardware decode status (`VideoToolbox` vs software fallback).

## Reporting Rules

- Classify every matrix item explicitly as `PASS`, `FAIL`, or `BLOCKED` with exact observed output.
- Include hardware model, macOS version, Xcode/Swift version, and exact file names in every report.
- **Never** delete failing tests, skip assertions, or fabricate unexecuted counts/timings.
- A `PASS` gate requires zero unresolved critical or high-severity defects.
