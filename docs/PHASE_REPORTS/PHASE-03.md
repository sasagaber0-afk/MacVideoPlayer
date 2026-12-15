# Phase 3 Report — Audio & Subtitle Track Foundations (+ Phase 2 Closure Audit)

**Baseline:** `efd1d08` (Gate 2). **Zero AI:** grep over `Sources/` and `Tests/` → `ZERO_AI_CLEAN`. **Phase 4/5 not started.**
Hardware: MacBookAir10,1 (Apple M1, 8 GB), macOS 27.2.1 (26B131), Swift 6.4.2.

---

## 1. Phase 2 Closure Audit (source + tests inspected)

| Requirement | Implemented | Tested | Verdict |
|---|---|---|---|
| Menu commands & shortcuts (Space, arrows, ⇧arrows, `,` `.`, `[ ] \`, `L`, `M`, `S`, `F`, `H`, …) | Yes (`MacVideoPlayerApp`) | Shortcut catalog test; actual key dispatch not automated | Implemented / partially verified |
| Configurable seek intervals (short/long) | Yes (Settings, menu labels, `seekShort/seekLong`) | **Gap found → added assertions** in `testFullPlayerLifecycle…` (1 s / 2 s intervals move playback) | Now tested |
| Speed presets / fine step / pitch | Yes | Yes (Phase 2 tests) | PASS |
| Timeline scrub, elapsed/remaining | Yes | Seek tested; drag/hover gesture not UI-automated | Implemented |
| Fullscreen / Minimal / Theater | Yes | Minimal/Theater state tested; live fullscreen Space animation not driven | PARTIAL (unchanged) |
| Previous / Next, queue | Yes | Yes | PASS |
| Repeat | Yes | State machine unit test | PASS |
| **Shuffle** | Yes (queue + button) | State machine test only → **added** VM-level `toggleShuffle` + next in `testFullPlayerLifecycle…` | Now tested |
| **A-B Loop UI** | Yes (menu items, `L` cycle, timeline markers) | **Gap:** only explicit set/clear were tested → **added** `cycleABLoop` A→B→clear test | Now tested |
| **Show/hide controls** | `H` menu item toggled the raw flag and left the auto-hide task running | **Bug fixed:** new `toggleControlsVisibility()` (cancels pending auto-hide), used by menu; test added | Fixed + tested |
| Frame step, screenshot | Yes | Yes | PASS |

No required Phase 2 functionality was found missing; three verification gaps and one small behaviour bug (above) were closed.

---

## 2. What Was Implemented (Phase 3)

- **Track discovery** (`LibmpvPlaybackSession.refreshTracksAndMetadata`): id, language, title, codec, default/forced/external, plus audio `demux-channel-count`, `demux-channels` layout, `demux-samplerate`. Missing values stay `nil`; UI never invents language/channel info (`TrackModels.swift`: `languageDisplayName`, `formatLabel`, `channelDescription`, `menuDetail`).
- **Selection**: audio off/track, subtitle off/track (+secondary), visibility toggle; IDs validated → typed `PlaybackError.trackSelectionFailed`; failures surface in the error banner and state is re-synced.
- **Delays**: `audio-delay` / `sub-delay` (±60 s, ms rounding), menu steps ±100 ms / ±10 ms, reset; shown in menu titles, help text and Diagnostics. Reset on each new file load so sync never leaks between videos.
- **External subtitles**: SRT/VTT/ASS/SSA via picker, drag & drop and sidecar; extension, existence, readability and "no cues" validation; returns the created `TrackID`; replace semantics (new one first, then old removed); unload; security-scoped access sessions retained.
- **Sidecar auto-match** (`SidecarSubtitleMatcher`): `Base.ext`, `Base.<lang>[.flag].ext`, `Base.<media-ext>[.lang].ext`, case-insensitive; anything else (`Lecture 2.srt`, `Lecture.final.srt`) rejected. One candidate → auto-load (only if the container has no embedded subtitles); several → never guessed, listed under "Files Next to This Video" with a notice (language preference hook exists, unused by UI); once per load, single directory listing.
- **Source visibility**: `subtitleSourceDescription` ("Auto-matched sidecar: …", "Loaded file: …", "Embedded: …") in HUD, menu, help text, Diagnostics.
- **Per-media persistence**: migration `v3_phase3_track_preferences` (structured columns, no JSON blob; Phase 1/2 data untouched). Choices stored as track *fingerprints* (language/title/codec/channels/ordinal) + external file path/bookmark; matcher has 4 tiers; unmatched → engine default + visible notice. File-size change discards stale choices. Reset-to-default clears row and engine state.
- **Audio output fix**: `ao=coreaudio,avfoundation` (see §4).
- **UI**: `TrackMenus.swift` (audio and subtitle menus in the existing glass transport bar) plus "Audio & Subtitles" menu-bar menu; Diagnostics shows AO driver/device/params, delays and subtitle source.

Files: new `Domain/TrackModels.swift`, `PlayerUI/PlayerViewModel+Tracks.swift`, `PlayerUI/TrackMenus.swift`, `Spike/TestCorpus/generate_phase3_corpus.sh` + `p3_*` fixtures; modified `PlaybackModels`, `PlaybackErrorAndCapabilities`, `PlaybackContracts`, `LibmpvPlaybackSession`, `AppDatabase`, `PlayerViewModel`, `FloatingTransportBarView`, `DiagnosticsSheetView`, `MacVideoPlayerApp`, `package_app.sh` (0.3.0), 3 test files, docs.

---

## 3. Test Results (`swift test`, final run after last code edit)

**22 / 22 passed, 0 failures** (LibmpvIntegrationTests 6/6 in 20.5 s, DomainAndPersistenceTests 12/12, AppPresentationTests 4/4 in 12.3 s). All 13 earlier tests still pass (one count assertion `schemaVersionCount 2→3` updated for the new migration; no assertion weakened). Two intermediate failures during development were fixed in the test timing (frame-settle wait before reading `sub-text`) and an incorrect assumption in my sidecar-order assertion (both `Lecture.SRT` and `Lecture.mp4.ass` are exact-name); production logic was not loosened.

| # | Required test | Result | Evidence |
|---|---|---|---|
| 1 | Track discovery | PASS | 3 audio (stereo/mono 44.1 k/5.1 AC-3) + 4 subtitle tracks with real metadata |
| 2 | Audio selection | PASS | switching keeps playback time; invalid ID → `trackSelectionFailed` |
| 3 | Subtitle selection | PASS | all 4 embedded tracks render cue text |
| 4 | Enable/disable | PASS | visibility + off |
| 5 | External load | PASS | SRT, VTT, ASS, SSA cue text present |
| 6 | Unload | PASS | track removed |
| 7 | Auto-match | PASS | unique auto-load, ambiguity not guessed |
| 8 | Manual override | PASS | pick candidate, replace with SSA, bad files leave active subtitle intact |
| 9 | Audio delay | PASS (state) / NOT TESTED (audible) | property round-trip ±; see §4 |
| 10 | Subtitle delay | PASS | +2 s hides cue at 1.0 s; negative value; reset |
| 11 | Persistence | PASS | audio track, SSA subtitle, both delays, hidden subtitles restored |
| 12 | Reset-to-default | PASS | row deleted, delays 0, visible |
| 13 | After app restart | PASS | new DB handle + new engine (3 sessions) |
| 14 | Rapid switching | PASS | 18 audio+subtitle switches |
| 15 | Long playback w/ track changes | PARTIAL | 87-min lecture with seeks/add/remove subtitle/delay; not a real-time long soak |
| 16 | Repeated open/close | PASS | 10 cycles RSS 245.47→237.70 MB (−7.77 MB) |
| — | v2→v3 migration | PASS | genuine v2 DB upgraded, sessions + prefs preserved |
| — | Missing metadata, malformed/unsupported subtitles, multiple sidecars | PASS | `p3_no_metadata.mkv`, `p3_malformed.srt`, `p3_unsupported.txt` |
| — | Unsupported (bitmap) subtitle track | NOT TESTED | no PGS/DVD fixture created |

---

## 4. Real Audio Output (honest status)

- Hardware seen by macOS: `MacBook Air Speakers` (default output).
- **Finding:** libmpv `ao=coreaudio` selects that device then fails: `unable to set the input channel layout on the audio unit (-50)` → "no sound". This was also the cause of the "no sound" log in earlier phases (it was previously attributed to a headless shell — that attribution was wrong).
- **Fix:** `coreaudio,avfoundation`. With it the engine reports `driver=avfoundation, dev=auto, 48000 Hz · stereo · float`; track switch to a different audio stream, mute, volume 40 and `audio-delay 0.25` were applied and read back in a standalone probe, and the diagnostics line appeared in the test log.
- **NOT verified:** that sound is audible, that volume/mute are audible, that track switches sound different, and that delay is audible/correct (no listening was possible). Delay *direction* is also not conclusively verified (see KNOWN_LIMITATIONS #8). **Audio status: PARTIAL.**

**Manual test for the product owner (≈3 min):** open `Spike/TestCorpus/p3_multi_audio_sub.mkv` (corpus: run `generate_phase3_corpus.sh`). (1) Play with ♪ menu: English = 440 Hz tone, Arabic = 880 Hz mono, French = 5.1 — each switch should change pitch/channel without the picture stopping. (2) `M` mutes, ↑/↓ change loudness. (3) Open `p3_sync_flash_beep.mp4` (white flash + beep each second): with delay 0 they should coincide; set "Play audio later +300 ms" and the beep should lag the flash; "earlier −300 ms" should lead it. Report any of these that fail. Also try headphones/Bluetooth/HDMI if used.

---

## 5. Release Benchmarks (Apple M1 / 8 GB, final build)

| Metric | Phase 2 (Gate 2) | Phase 3 |
|---|---|---|
| Cold start / initial RSS | 468.0 ms / 83.7 MB | 541.2 ms / 84.9 MB |
| 1080p H.264 | open 340.6 ms, CPU 11.8 %, RSS 98.97 MB, dropped 0 | open 577.6 ms, CPU 15.9 %, RSS 130.0 MB, **dropped 2** |
| 4K60 | 196.1 ms, 21.9 %, 109.2 MB, dropped 0 | 262.4 ms, 27.8 %, 201.2 MB, dropped 0 |
| 87 min lecture | 160.8 ms, 13.0 %, 91.4 MB, dropped 0 | 205.4 ms, 15.4 %, 211.8 MB, dropped 0 |
| 14× seek | 33.6 ms/seek | 35.3 ms/seek |
| 5× window resize | 548.7 ms, dropped 0 | 239.7 ms, CPU 62.1 %, dropped 0 |
| 10× open/close | +12.91 MB | −46.72 MB (before 234.67 → after 187.95) |

Regressions are real and unexplained: higher open times/CPU/RSS and 2 dropped frames in the first 1080p run. Likely contributors are the new post-load track/sidecar work and a different audio output path (avfoundation, which now actually opens), but this was **not profiled**; single runs on a shared dev machine are noisy. Recommend a profiling pass (and repeat runs) before Gate 3 sign-off.

---

## 6. Packaging & Screenshots

`Dist/MacVideoPlayer.app` 0.3.0 (39 MB): `otool -L` only `@rpath/libmpv.2.dylib` + system libs; `codesign --verify --deep --strict` OK (Apple Development; Developer ID/notarization remain Phase 12). Copied to `/tmp` and launched outside the workspace: `hwdec=videotoolbox tls=true err=none` for all three runs.
Inspected PNGs (`docs/PHASE_REPORTS/artifacts/phase-03/`):
- `phase3_sidecar_automatch.png` — HUD "Auto-matched subtitle: Lecture.ar.srt", Arabic cue visible under the glass bar. PASS.
- `phase3_multitrack_embedded_sub.png` — embedded English subtitle on MKV; note window shows inactive traffic lights (not key window) and the large subtitle is partly covered by the control bar (pre-existing layout; subtitle position is Phase 4). PARTIAL.
- `phase3_no_metadata_light.png` — light appearance; embedded English cue behind the bar. Rendering OK.
Not captured: the open audio/subtitle **menus** (SwiftUI menus are not capturable by the window snapshot); menu content is covered by hosting/unit tests only.

---

## 7. Acceptance Matrix

| Criterion | Status |
|---|---|
| Phase 2 closure audit | PASS (gaps closed, see §1) |
| Audio track discovery/metadata | PASS |
| Audio selection (no reset/crash) | PASS |
| Audio off | PASS |
| Audio delay (control, state, persistence) | PASS |
| Audible output / mute / volume / switch / delay by ear | **PARTIAL – NOT TESTED by listening** |
| Embedded subtitle discovery/selection/visibility | PASS |
| Unsupported/bitmap subtitle track | NOT TESTED (labelled "image-based") |
| External SRT/VTT/ASS/SSA load, unload, replace, errors | PASS |
| Security-scoped/sandbox external access | PARTIAL (non-sandboxed run only) |
| Sidecar matching, ambiguity, override, no repeat load | PASS |
| Subtitle delay | PASS |
| Per-media persistence, restart, stale-track fallback, reset | PASS (fallback matcher unit-tested; notice path not UI-tested) |
| GRDB migration v3, Phase 2 data kept | PASS |
| Menus native/consistent | PARTIAL (screenshots of menus not possible) |
| Release performance | PARTIAL (regressions §5) |
| Clean-room package | PASS |
| Arabic ASS / SRT `<` issues | Unchanged, still open (Phase 4) |
| Parent workspace untouched | PASS (only `MacVideoPlayer/` committed) |

## 8. Known Limitations / Risks
See `KNOWN_LIMITATIONS.md` #7–13 and `RISK_REGISTER.md` `RSK-12` (audio), `RSK-13` (media identity).

**Recommendation:** technically ready for review with two open items — manual audible check (§4) and the benchmark regression (§5). Phase 4 has not been started.
