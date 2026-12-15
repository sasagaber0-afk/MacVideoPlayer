# MacVideoPlayer — Test Strategy & Quality Assurance Plan

**Skill Bindings:** `.agents/skills/media-player-qa/SKILL.md`, `.agents/skills/subtitle-bidi-qa/SKILL.md`, `.agents/skills/macos-accessibility-performance/SKILL.md`

---

## 1. Testing Philosophy

- **Evidence before assertions:** Every gate requires real executed test commands and observed output on Mac hardware. SwiftUI previews and compile checks alone never satisfy a gate.
- **Zero weakened tests:** Never delete failing tests, relax thresholds without justification, or mark regressions as expected failures.
- **Zero AI scope creep:** Automated grep/audit checks verify zero AI classes, model references, API-key settings, or placeholder AI UI exist.

---

## 2. Four Test Layers

### Layer 1 — Unit Tests (`XCTest` / Swift Testing)
- Domain state machines (`PlaybackState`, `ABLoopPreset`, `ReviewQueueItem`, `BlindReview` reveal state).
- Timecode formatting, seek interval math, resume threshold rules (`< 5s` start / `> 95%` completion).
- Sidecar subtitle filename matching and preference scoping (`media > profile > global`).
- Playlist (`M3U`/`M3U8`) and transcript (`TXT`/`SRT`/`VTT`) parsers including malformed/adversarial inputs.
- SQLite (`GRDB.swift`) repository CRUD, FTS5 search, migrations, relinking fingerprint matcher, and backup/restore round-trips.

### Layer 2 — Integration Tests (`XCTest` against Real Media Corpus)
- Engine initialization, `PlaybackCapabilities` accuracy, clean shutdown (`mpv_terminate_destroy` / adapter close).
- Full corpus playback verification across containers, codecs, bit depths, multi-track audio/subtitles, and chapters.
- External `.srt` / `.vtt` / `.ass` load/unload, sync offset, and dual-subtitle capability checks.
- Corrupt/truncated file recovery (`sample_corrupt.mp4`).
- Thumbnail extraction timestamp accuracy and disk cache clear verification.
- Repeated open/play/seek/close cycle memory (RSS) leak checks.

### Layer 3 — UI Tests (`XCUITest`)
- Open file via dialog / drag-and-drop; verify window title & playback controls state.
- Play/pause/seek via UI buttons and keyboard shortcuts (`Space`, arrow keys, `⌘←`/`⌘→`).
- Speed presets, track switching, Subtitle Studio live controls, Audio/Video Studio reset-to-original.
- Study Mode panel toggle, adding timestamped note/bookmark/flashcard, Blind Review hide/reveal, transcript search & click-to-seek.
- Fullscreen, Theater, Minimal layout transitions.

### Layer 4 — Manual Hardware & Visual QA (Recorded per Build)
- Human inspection of rendered PNG frames / live window for **Arabic RTL + mixed English medical subtitles** (`subtitle-bidi-qa` release blocker).
- Visual review of Liquid Glass legibility over bright slides and dark cinema scenes in both Light and Dark appearances.
- Accessibility verification with VoiceOver, Reduce Transparency, Increase Contrast, and Reduce Motion enabled.
- Activity Monitor CPU %, GPU %, Energy Impact, thermal, and audio-route switching (speakers ↔ Bluetooth/wired headphones) on real MacBook/Apple Silicon hardware.
- Phase 12 clean-install test via packaged DMG/ZIP on a clean macOS user account with zero dev tools installed.

---

## 3. Legal Test Corpus & Device Matrix

### 3.1 Corpus Summary
Tracked via `Spike/TestCorpus/generate_corpus.sh` and `Spike/TestCorpus/MANIFEST.md`:
- Synthetic `ffmpeg` corpus (`H.264/MP4`, `HEVC 8-bit/MOV`, `HEVC 10-bit/MKV`, `AV1/MKV`, `VP9/WebM`, `MPEG-2/TS`, multi-track `MKV` with 2 audio + 2 sub + 3 chapters, `4K 60fps/MP4`, truncated corrupt `MP4`).
- Authored bilingual `.srt`, `.vtt`, and `.ass` medical subtitle fixtures testing Arabic RTL, English LTR, medical terms (`eGFR`, `CKD Stage 3b`, `HbA1c >= 6.5%`), units (`mL/min/1.73m²`, `mmHg`), numbers, slashes, and parentheses.
- Read-only 87-minute real lecture recording (`01_Nephrology_GN_Visual_Lecture.mp4` + `01_Nephrology_GN.srt`).

*Additional Phase 1+ corpus additions needed:* VFR (variable frame rate) clip, AVI/FLV/WMV legacy samples, AC3/DTS/FLAC audio samples, and local HTTP/HLS/RTSP loopback fixtures (Phase 10).

### 3.2 Baseline Hardware & OS Matrix
| Machine | Chip / RAM | macOS Build | Xcode / Swift | Role |
|---|---|---|---|---|
| Primary Dev Machine | Apple M1 (arm64), 8 GB | macOS 27.2.1 (`26B131`) | Xcode 27.2 (`27B52`), Swift 6.4.2 | Baseline primary test target |
| Intel Mac (`x86_64`) | TBD | TBD | — | Required only if PO selects Universal Binary at Gate 0 |

---

## 4. Performance & Reliability Baseline Policy

*Note (Gate 7):* Automated test coverage now spans **49 tests** across `DomainAndPersistenceTests` (29: 24 Phase 1–6/6A suites + 5 `Phase7TranscriptTests` suites covering parser, timeline index, `v6→v7` migration & `.mvpbak` v6 restore, CRUD/FTS5/isolation, and 10,000-segment stress), `LibmpvIntegrationTests` (10: includes `testPhase7TranscriptTimelineEnginePlaybackSyncExactSeekAndTemporarySegmentRepeat`), and `AppPresentationTests` (10: includes 15-step `testPhase7EndToEndTranscriptWorkspaceWorkflowIsolationRelinkRepeatAndZeroSwiftUIWarnings`), plus 4-boundary `SIGKILL` restore process-termination tests (`Phase1Bench --test-restore-crash`), packaged Watch vs Study vs Transcript benchmarks, and zero SwiftUI runtime warnings.

Targets are anchored to real Phase 0/1 measurements on Apple M1 (8 GB) rather than arbitrary guesses:
- Track cold launch time, open-to-first-frame latency, accurate seek latency, 1080p/4K CPU % and VideoToolbox activation, RSS delta across repeated open/close cycles, and 87-minute long-playback stability.
- Any >20% regression against established Phase 1 baselines blocks subsequent phase gates until investigated.
