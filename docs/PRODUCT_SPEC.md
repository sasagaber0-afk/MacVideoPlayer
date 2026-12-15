# MacVideoPlayer — Product Specification

**Status:** Active Development — Phases 0–5 Approved (Gate 5 Conditional -> Phase 12 Manual DSP QA); Phase 6 Complete Pending Gate 6 Review  
**Platform:** Native macOS Desktop Application (`arm64` Apple Silicon; `macOS 26.0+` / `MacVideoPlayer` v0.6.0)  
**Minimum macOS Target:** Recommended macOS 26+ (native Liquid Glass baseline; evaluated on macOS 27.2.1)  
**AI Scope:** Explicitly Zero AI in the current product

---

## 1. Vision & Product North Star

MacVideoPlayer combines a reliable, broad-format native macOS media engine with a distraction-free **Watch** mode and a structured **Study** workspace for video lectures.

> **Simple at first glance. Deep when you need it. Reliable all the time.**

### Quality Priority Order (Binding Trade-Off Tiebreaker)

1. Correct and reliable playback.
2. Native Mac quality and responsive interaction.
3. Data integrity for notes, bookmarks, progress, and library records.
4. Accurate subtitle rendering, especially Arabic RTL and mixed Arabic-English medical terminology.
5. Performance, thermals, memory use, and battery efficiency.
6. Complete and discoverable study workflows.
7. Advanced customization.
8. Decorative polish.

---

## 2. Locked Scope Boundaries

| Area | Decision |
|---|---|
| Target platform | macOS only (`AppKit` + `SwiftUI`) |
| Out-of-scope platforms | Windows, iOS, iPadOS, Android, web/Electron |
| Network requirement | 100% offline capable for local files and all manual study tools; no account, no cloud, no ads, no telemetry |
| AI exclusion | Zero AI features, zero AI UI, zero LLM/ASR/transcription models, zero API-key UI, zero AI placeholders |
| Direct play without import | Opening any media file via File Open, Open With, or Drag-and-Drop plays immediately without forcing library import |

---

## 3. Dual Core Experiences

### 3.1 Watch Experience

- Open a file via Finder (`Open With`), `⌘O`, drag-and-drop, playlist/M3U, or supported stream URL.
- Clean, unobstructed media surface with floating Liquid Glass controls that appear on interaction and recede cleanly.
- Fast timeline scrubbing with hover thumbnail previews (Phase 8), configurable seek steps, speed presets/custom speeds (with pitch preservation), multi-track audio and subtitle switching, sidecar subtitle auto-matching, A-B loop, sleep timer, and native Fullscreen / Theater / Minimal / Mini Player / Picture-in-Picture modes.
- Honest diagnostics panel reporting actual codec, resolution, active hardware decoder (`VideoToolbox` vs software fallback), and clear recovery messages for corrupt or unsupported files.

### 3.2 Study Experience

- Single toggle into **Study Mode** reveals resizable contextual panels (Chapters, Transcript, Notes, Bookmarks, Question Markers, Flashcards, Review Queue) while keeping the video anchored.
- **Subtitle Studio:** Full typography, color, outline, shadow, background, positioning, line spacing, presets (`Arabic Lecture`, `English Lecture`, `Arabic + English`, `Medical Lecture`, `Large Text`, `High Contrast`, `Minimal`), per-video/per-profile memory, and dual subtitles (subject to engine capability). Verified for Arabic RTL + embedded English medical terms, numbers, units, and parentheses.
- **Audio & Video Studios:** Real engine-backed DSP/filters (multi-band EQ, delay, normalization, loudness, brightness, contrast, saturation, gamma, hue, zoom/pan, aspect ratio, rotation, crop, flip) with one-action Reset to Original and an explicit **Non-Diagnostic Medical-Use Boundary Notice**.
- **Manual Study Tools:**
  - Timestamped **Notes** (categories, tags, color labels, search/filter, link to chapter/bookmark/transcript segment, export).
  - **Bookmarks** (title, description, category/color, timestamp jump, export).
  - **Chapters & Markers** (read embedded chapters; create/rename/reorder/delete user chapters; manual **Question Markers** and **Review/Important Markers**).
  - **Manual Flashcards & Blind Review Mode:** Create flashcards manually from current timestamp or selected transcript segment (front, back, tags, deep link back to video timestamp); review with Blind Review mode concealing prompts or answers until revealed on demand.
  - **Review Queue & Study Timer:** Track watched segments, manual review queue status, study sessions, and elapsed study duration.
  - **User-Configurable Study Organization:** Editable hierarchy (e.g., `Courses → Subjects → Lectures`, sample categories such as Internal Medicine, Cardiology, Gastroenterology, Nephrology, Neurology — never hardcoded).
- **Transcript Workspace (Manual / Imported Only):** Import `.txt`, `.srt`, `.vtt`, and timed text; manually create/edit segments; click to seek; highlight current segment without aggressive auto-scroll; search text and navigate matches; copy text; create note/bookmark/question/flashcard from segment; user sync offset; honest empty state when no transcript exists.

---

## 4. Non-Functional & Compliance Acceptance Criteria

- **Accessibility:** Full VoiceOver labels/values/hints, logical keyboard focus order, customizable in-app shortcuts, respect for Increase Contrast, Reduce Transparency, Reduce Motion, and non-color-only marker coding.
- **Privacy & Security:** Strict sandbox/security-scoped bookmark hygiene, no arbitrary file deletion when removing library entries, no DRM or auth bypass on streams, safe parsing of playlists/subtitles, and local backup/restore (`JSON`/SQLite archive) preserving study data across updates and moved/renamed files.
- **Medical-Use Disclaimer:** Video Studio adjustments (brightness, contrast, gamma, sharpness, zoom) are convenience/display aids only and are **never** validated diagnostic imaging tools.

---

## 5. Complete Feature Index

Every individual requirement derived from Parts IV and V of `MAC_VIDEO_PLAYER_MASTER_PLAN.md` is tracked with a stable ID (`REQ-*`), assigned phase (Phases 0–12), acceptance criteria, and test mapping in [FEATURE_TRACEABILITY.md](FEATURE_TRACEABILITY.md).
