# MacVideoPlayer — Phase 4 Gate Report: Delay UI Fix + Subtitle Studio & Arabic/Bilingual QA

**Date:** 2026-12-15  
**Target Environment:** Apple M1 (`arm64`), 8 GB RAM, macOS 27.2.1 (`MacOSX27.2.sdk`), deployment target `macOS 26.0+`  
**Historical Baselines Preserved:**
- Phase 2 (`efd1d08`)
- Phase 3 (`6ba71e4`)
- Phase 3 Performance Investigation (`46da3ad`)
- Workstream 1 — Phase 3 Delay UI Fix (`ec79c4e`, separate focused commit)

**Status:** **READY FOR PRODUCT-OWNER REVIEW (GATE 4 — Strict Arabic/BiDi Release Blocker Verified Visually)**

---

## 1. Delay UI Bug Fix (`ec79c4e`)

### Root Cause
Audio Delay and Subtitle Delay controls previously lived inside nested `Menu` buttons in `TrackMenus.swift`. On macOS AppKit/SwiftUI, pressing any interactive button inside a `Menu` immediately triggers `NSMenu` dismissal, causing the menu/delay controls to flicker and close after a single tap instead of staying open for repeated adjustments.

### Files Changed in `ec79c4e`
- `Sources/PlayerUI/SyncDelayPopoverView.swift` (new dedicated compact delay editor)
- `Sources/PlayerUI/FloatingTransportBarView.swift` (anchored Sync Delay button + `.popover(isPresented: $viewModel.isDelayPopoverPresented)`)
- `Sources/PlayerUI/TrackMenus.swift` (removed nested `Menu` delay buttons; added `Open Sync Delay Editor…` action)
- `Sources/PlayerUI/PlayerViewModel.swift` (`@Published public var isDelayPopoverPresented = false`, excluded from `scheduleControlsAutoHide()`, kept open across playback ticks)
- `Sources/App/MacVideoPlayerApp.swift` (`--open-delay` CLI verification support)
- `Tests/AppPresentationTests/AppPresentationTests.swift` (`testDelayPopoverStaysOpenThroughRepeatedInteractionsAndPlaybackTicks`)

### Final Interaction Design
- **Dedicated Popover (`SyncDelayPopoverView`)** anchored cleanly to the floating transport bar (`arrowEdge: .top`), owned by the stable `PlayerViewModel.isDelayPopoverPresented` state rather than a volatile menu or child view identity.
- Separate independent controls for **Audio Delay** (`−50 ms` / `+50 ms` / `Reset 0 ms`) and **Subtitle Delay** (`−100 ms` / `+100 ms` / `Reset 0 ms`), updating ms values live while playback continues.
- Remains open across repeated step taps, resets, and playback state ticks; closes intentionally via `Done`, `Escape`, or outside click.
- **Note on Screenshot Capture:** `phase3_delay_popover.png` captures the main `CGWindowID` window with the active transport-bar Delay trigger (`isDelayPopoverPresented = true`); AppKit renders `.popover(...)` inside a separate child `NSPopoverWindow`, while `testDelayPopoverStaysOpenThroughRepeatedInteractionsAndPlaybackTicks` verifies popover presentation persistence programmatically across repeated delay mutations and timer ticks.

---

## 2. Subtitle Studio Architecture & Features

### Architectural Boundary
UI controls (`SubtitleStudioView`) interact strictly with `@MainActor` `PlayerViewModel` (`PlayerViewModel+SubtitleStudio.swift`), which persists `SubtitleStyle` and `SubtitlePreset` records via `AppDatabase` (`SQLite` + `GRDB.swift 7.12.1`) and forwards typed `SubtitleStyle` / `secondaryVerticalPos` calls across `PlaybackSession` (`PlaybackContracts.swift`) to `LibmpvPlaybackSession`. SwiftUI views never import `Libmpv`.

### Implemented Controls (`Sources/Domain/SubtitleStudioModels.swift`, `Sources/PlayerUI/SubtitleStudioView.swift`)
1. **Presets Tab (`Presets`):**
   - **7 distinct built-in presets** (all with distinct cohesive typographic/effect/layout profiles):
     1. `Arabic Lecture` (`builtin.arabic_lecture`, `Geeza Pro` 52pt bold, subtle 45% dark plate, BiDi ON)
     2. `English Lecture` (`builtin.english_lecture`, `Helvetica Neue` 46pt regular, outline + shadow)
     3. `Arabic + English` (`builtin.arabic_english`, `Geeza Pro` 48pt bold, warm `#FFF8E7FF` ink on 58% charcoal plate)
     4. `Medical Lecture` (`builtin.medical_lecture`, `Geeza Pro` 46pt bold, crisp 72% dark backing for dense slide readability)
     5. `Large Text` (`builtin.large_text`, `Geeza Pro` 66pt bold, heavy outline & margins)
     6. `High Contrast` (`builtin.high_contrast`, `Geeza Pro` 54pt bold `#FFEB3BFF` yellow ink on 90% black backing)
     7. `Minimal` (`builtin.minimal`, `Helvetica Neue` 40pt regular, 1.2pt outline, no background plate)
   - **Custom Preset Management:** Save custom preset from current settings, rename custom presets, delete custom presets (`isBuiltIn` rows protected against overwrite/deletion), and one-click `Restore Built-in Presets`.
   - **Deviation Indicator:** Header displays `Modified from preset` (`isSubtitleStyleModifiedFromPreset`) whenever live styling diverges from the active preset.
2. **Typography Tab (`Text`):**
   - Recommended system fonts (`Geeza Pro`, `SF Arabic`, `Helvetica Neue`, `Arial`, `Menlo`) plus custom installed system font entry.
   - Font size (`16–84 pt`), Bold & Italic toggles, legible ink color swatches (`White`, `Warm Cream`, `Yellow`, `Cyan`, `Black`), max line width (`40%–100%` mapped via `sub-margin-x`), and persisted `lineSpacing` model setting.
   - Arabic / BiDi Normalization toggle (`bidiNormalizationEnabled`) with explanation banner.
3. **Effects Tab (`Outline & Bg`):**
   - Outline thickness (`0–6 pt`) & outline color (`Black` / `Charcoal` / `White`).
   - Shadow toggle, opacity (`0–100%`), offset (`0–6 pt`), and color.
   - Background plate toggle, opacity (`0–100%`), and color (`sub-back-color`).
4. **Position, Layout & Dual Tab (`Layout & Dual`):**
   - Primary vertical alignment (`Bottom` / `Top`), horizontal alignment (`Left` / `Center` / `Right`), `marginX` (`10–180`), and `marginY` (`10–200`).
   - Direct subtitle synchronization delay shortcut (`−100 ms` / `+100 ms` / `Reset`) and entry point to `SyncDelayPopoverView`.
   - **Dual Subtitle Controls:** Primary track picker (`sid`), secondary track picker (`secondary-sid`), and secondary vertical position slider (`secondary-sub-pos` `0–100%`).
   - **Honest Capability Disclosure:** `libmpv` renders two subtitle tracks simultaneously (`phase4_dual_subtitles_styled.png`) and supports independent vertical positioning via `secondary-sub-pos`, but shares font, size, color, outline, and background options across both tracks (`supportsIndependentSecondarySubtitleStyle == false`). The UI explicitly notes this limitation and never presents non-functional fake per-track color/font controls.
5. **Live Preview & Reset Actions:** Every adjustment calls `applySubtitleStyle(_:)` immediately while playing; footer provides `Reset` (resets current video override to profile/default) and `Save as Default` (updates `active_subtitle_profile_v1` profile preference).

### Persistence & Migration (`Sources/Persistence/AppDatabase.swift`)
- Added schema migration **`v4_phase4_subtitle_studio`** creating:
  - `subtitle_presets` (`id`, `name`, `isBuiltIn`, `styleJSON`, `updatedAt`, seeded with all 7 built-ins).
  - `video_subtitle_styles` (`mediaKey`, `presetID`, `styleJSON`, `secondaryVerticalPos`, `updatedAt`).
  - Profile default storage via existing `preferences` / `active_subtitle_profile_v1` key.
- Precedence enforced on media open: per-video `video_subtitle_styles` > saved profile style > `SubtitleStyle()` defaults.
- Upgrade from Phase 3 (`v3_phase3_track_preferences`) to `v4_phase4_subtitle_studio` tested in `DomainAndPersistenceTests` with zero loss of Phase 2/3 speed or per-media audio/sub track rows.

---

## 3. Arabic RTL & Bilingual Medical QA (Strict Release Blocker)

### Root Causes Identified & Resolved
Phase 0/1 logged two rendering defects:
1. **ASS `Encoding: 1` LTR Fallback & Arabic Shaping Pitfalls:**
   - Styles in `.ass` files declaring `Encoding: 0` or `Encoding: 1` instruct `libass` to set FriBidi paragraph base direction to `FRIBIDI_PAR_LTR`, causing mixed Arabic sentences to lay out left-to-right regardless of Unicode `RLM`.
   - Setting `libmpv`'s `sub-spacing` to a non-zero value maps to ASS horizontal character tracking (`\fsp`), which visually **disconnected Arabic cursive letters** in our first Phase 4 test capture! Keeping `sub-spacing = 0` preserves HarfBuzz/CoreText Arabic ligatures and joining completely.
   - Using `\u{202B}` (RLE) + `Encoding: 178` globally was avoided in favor of `Encoding: -1` (`FRIBIDI_PAR_ON` Unicode UAX #9 per-line auto-direction) in `[V4+ Styles]`, which makes Arabic lines RTL while leaving pure-English styles (`TopEnglish`) LTR and keeping UTF-8 HarfBuzz shaping intact.
2. **Mixed Comparison `<`/`>` & Trailing Parenthesis Mirroring:**
   - Inside RTL sentences (`الطبيعية: < 30 mg/g`, `ضغط الدم المستهدف < 130/80 mmHg`, `في مرضى CKD (Stage 3b)`), un-isolated neutral tokens caused UAX #9 mirroring (`<` flipping or `)` detaching onto the left edge as `(CKD (Stage 3b`).

### Implemented Fix (`Sources/Domain/SubtitleBidiNormalizer.swift`)
- **Explicit & Reversible:** Runs only when `bidiNormalizationEnabled == true` and Arabic Unicode scalars (`0x0600..0x06FF`, presentation forms) are detected; **never modifies original subtitle files on disk** (writes cached UTF-8 `.bidi.<ext>` output under `FileManager.default.temporaryDirectory/MacVideoPlayerSubCache`). Pure-English cues return verbatim.
- **ASS Styles (`normalizeASS`):** Upgrades `[V4+ Styles]` `Encoding: 0/1` to `-1` (`FRIBIDI_PAR_ON`), and splits each Arabic `Dialogue:` payload on `\N` to normalize every visual line independently.
- **Per-Line Isolation (`normalizeCueLine`):**
  1. Wraps mixed numeric comparisons (`<=`, `>=`, `<`, `>` + numbers/units like `< 30 mg/g`, `>= 6.5%`, `< 130/80 mmHg`) and parenthesized Latin terms (`CKD (Stage 3b)`) in Unicode `LRI` (`U+2066`) … `PDI` (`U+2069`).
  2. Anchors Arabic-containing lines with leading `RLM` (`U+200F`).

### Visual Inspection Results (`docs/PHASE_REPORTS/artifacts/phase-04/`)
All fixtures were rendered live inside `MacVideoPlayer` / `LibmpvIntegrationTests` after the final edit and visually inspected via PNG inspection:

| Fixture & Timestamp | Expected Bilingual Elements Tested | Render Artifact | Verdict |
|---|---|---|---|
| `sample_arabic_mixed.ass` @ `2.8s` | Top English cue (`HbA1c 6.5% \| ACR < 30 mg/g`) + Bottom Arabic/English (`يتم حساب معدل eGFR بوحدة mL/min/1.73m² في مرضى CKD (Stage 3b)` / `ضغط الدم المستهدف < 130/80 mmHg`), connected glyphs, RTL order, intact `(Stage 3b)` parens, `< 130/80 mmHg` | `phase4_arabic_ass_fixed.png` | **PASS** |
| `sample_arabic_mixed.srt` @ `4.8s` (`Medical Lecture`) | Mixed `ضغط الدم 130/80 mmHg ونتائج HbA1c >= 6.5% مع علاج ACEi / ARB` / `النسبة الطبيعية: < 30 mg/g albumin-to-creatinine ratio` | `phase4_arabic_srt_bidi_fixed.png` | **PASS** |
| `sample_multitrack.mkv` @ `3.2s` | Dual tracks (`sid=2` primary bottom Arabic/English + `secondary-sid=1` top English chapter cue at `secondary-sub-pos=8`) | `phase4_dual_subtitles_styled.png` | **PASS** |
| Clean-room `.app` Dark + `Arabic Lecture` (`sample_arabic_mixed.srt` @ `2.8s`) | Liquid Glass dark transport + `SubtitleStudioView` inspector + `AA Preset: Arabic Lecture` HUD + connected RTL Arabic (`يتم حساب معدل eGFR بوحدة`) | `phase4_subtitle_studio_dark.png` | **PASS** |
| Clean-room `.app` Light + `Medical Lecture` (`sample_arabic_mixed.srt` @ `4.8s`) | Light appearance inspector contrast + RTL medical terms/numbers (`>= 6.5%`, `< 30 mg/g`) | `phase4_subtitle_studio_light.png` | **PASS** |

### Remaining BiDi / Styling Limitations
- Embedded muxed ASS tracks inside `.mkv` containers do not pass through external file rewriting unless extracted/loaded externally; external `.ass/.ssa/.srt/.vtt` files use `SubtitleBidiNormalizer`.
- Inline ASS override positioning tags (`\pos(...)`) or fixed coordinates retain script priority under `sub-ass-override=force`.
- `lineSpacing` persists cleanly in SQLite, while `libmpv`'s `sub-spacing` remains fixed at `0` so HarfBuzz Arabic cursive joining is never broken.

---

## 4. Controlled Release Performance Comparison (`Phase1Bench`)

Measured on **Apple M1 / 8 GB RAM / macOS 27.2.1** using `-c release --arch arm64` after all final Phase 4 code edits:

| Metric | Gate 3 / Baseline (`Phase1Bench` single-run reference) | Phase 4 Post-Edit Release (`Phase1Bench`) | Notes |
|---|---:|---:|---|
| Cold engine + window startup | — | `530.39 ms` (`85.48 MB` RSS) | With GRDB v4 schema + Subtitle Studio state |
| 1080p H.264 (`sample_h264_aac.mp4`) | ~`578 ms` open / `15.9%` CPU / `2` drops | `512.2 ms` open / `16.2%` CPU / `139.06 MB` RSS / `videotoolbox` / `dropped=2` | Steady state nominal |
| 4K60 H.264 (`sample_4k_60fps.mp4`) | `201 MB` RSS (P3) | `242.9 ms` open / `26.4%` CPU / `200.36 MB` RSS / `videotoolbox` / `dropped=0` | Zero frame drops |
| 87m Lecture (`01_Nephrology_GN`) | `197 MB` RSS (P3 median ref) | `190.4 ms` open / `13.7%` CPU / `210.83 MB` RSS / `videotoolbox` / `dropped=0` | Smooth long-form HW decode |
| Timeline Seek (14x on 87m Lecture) | — | `497.0 ms` total (`35.5 ms/seek` avg, `215.56 MB` RSS) | Responsive scrubbing |
| Window Resize (5x, 800..1600) | — | `225.3 ms` wall / `54.6%` peak burst / `215.56 MB` RSS / `dropped=0` | Zero dropped frames |
| 10x Open/Close RSS Stability | Non-growing | `214.31 MB -> 190.86 MB` (`peak 214.31 MB`, `delta = -23.45 MB`) | Zero leak / bounded RSS |

Live Subtitle Studio styling updates mutate `libmpv` properties asynchronously on the engine worker queue with zero UI thread stalls or open/close leaks.

---

## 5. Visual Evidence Index

All screenshots live under `docs/PHASE_REPORTS/artifacts/`:
- [phase3_delay_popover.png](artifacts/phase-03/phase3_delay_popover.png) — Floating transport bar with active Delay trigger (`ec79c4e`).
- [phase4_arabic_ass_fixed.png](artifacts/phase-04/phase4_arabic_ass_fixed.png) — ASS `Encoding: -1` + `LRI/PDI` + `sub-spacing=0` connected RTL Arabic + intact `CKD (Stage 3b)` + `< 130/80 mmHg`.
- [phase4_arabic_srt_bidi_fixed.png](artifacts/phase-04/phase4_arabic_srt_bidi_fixed.png) — SRT Cue 3 mixed medical terminology (`130/80 mmHg`, `>= 6.5%`, `< 30 mg/g`).
- [phase4_dual_subtitles_styled.png](artifacts/phase-04/phase4_dual_subtitles_styled.png) — Concurrent top English (`secondary-sub-pos=8`) + bottom Arabic (`sid`).
- [phase4_subtitle_studio_dark.png](artifacts/phase-04/phase4_subtitle_studio_dark.png) — Clean-room `.app` v0.4.0 Dark Mode + `SubtitleStudioView` (`Arabic Lecture`).
- [phase4_subtitle_studio_light.png](artifacts/phase-04/phase4_subtitle_studio_light.png) — Clean-room `.app` v0.4.0 Light Mode + `SubtitleStudioView` (`Medical Lecture`).

---

## 6. Gate 4 Acceptance Matrix

| Requirement | Verification Evidence | Status |
|---|---|---|
| Delay UI flicker/auto-dismissal fixed | `ec79c4e` (`SyncDelayPopoverView`), `testDelayPopoverStaysOpenThroughRepeatedInteractionsAndPlaybackTicks` | **PASS** |
| Delay popover stays visible across ticks/clicks; separate Audio & Sub reset/steps | `AppPresentationTests` (`testDelayPopoverStaysOpenThroughRepeatedInteractionsAndPlaybackTicks`) | **PASS** |
| Live Subtitle Studio typography, outline, shadow, background, margins, alignment | `SubtitleStudioView`, `LibmpvPlaybackSession.applySubtitleStyle`, `LibmpvIntegrationTests` + Dark/Light `.app` screenshots | **PASS** |
| 7 coherent built-in presets (`Arabic Lecture`, `English Lecture`, `Arabic + English`, `Medical Lecture`, `Large Text`, `High Contrast`, `Minimal`) + Custom CRUD + Restore | `SubtitlePreset.builtInPresets`, `DomainAndPersistenceTests`, `AppPresentationTests` | **PASS** |
| Per-video + profile SQLite/GRDB persistence (`v4_phase4_subtitle_studio` migration) | `testSubtitleStudioBuiltInAndCustomPresetsAndV3ToV4Migration` (`v3 -> v4` upgrade verified) | **PASS** |
| Dual subtitle simultaneous display + vertical separation (`secondary-sub-pos`) + honest limitation disclosure | `phase4_dual_subtitles_styled.png`, `Layout & Dual` tab notice (independent font/color unsupported in `libmpv`) | **PARTIAL** *(dual render + independent vertical pos PASS; independent secondary font/color unsupported by engine & honestly disabled)* |
| Arabic RTL + mixed English medical QA (ASS + SRT + ligatures + `<`/`>` + parens + units) | Visual inspection of `phase4_arabic_ass_fixed.png` & `phase4_arabic_srt_bidi_fixed.png` + `testSubtitleBidiNormalizerASSAndSRTIsolation` | **PASS** |
| External display physical multi-monitor hardware drag | Unavailable physical external display in headless session | **NOT TESTED** *(clean Retina/backing-scale resize automated)* |
| Packaging, Hardened Runtime code signing, `@rpath` linkage, clean-room launch | `Scripts/package_app.sh` (v0.4.0), `codesign --verify --deep --strict` valid, `otool -L` clean, `/tmp/CleanRoomPhase4Verify/` `err=none` | **PASS** |
| Full automated test suite (Phases 1–4 regressions preserved) | `swift test` -> **27 / 27 passed** (`7` LibmpvIntegration + `14` DomainAndPersistence + `6` AppPresentation, `0` failures, `0` skipped) | **PASS** |
| Zero-AI compliance | Static grep across `Sources/` and `Tests/` (`0` AI SDKs/endpoints/keys/placeholders) | **PASS** |
| Phase 5+ strictly untouched | Audio EQ/NR, Video filters, Media Library, Study Workspace remain **NOT STARTED** | **PASS** |

---

## 7. Code Quality, Release & Git Verification

- **Automated Test Suite (`swift test` post-final edit):** `27 / 27` passing (`LibmpvIntegrationTests`: `7/7`, `DomainAndPersistenceTests`: `14/14`, `AppPresentationTests`: `6/6`).
- **Swift 6 Concurrency:** Full `-c release --arch arm64` and debug test builds pass cleanly with zero actor-isolation violations.
- **Release Bundle (`Scripts/package_app.sh`):** Version `0.4.0` (`4`), Hardened Runtime signed cleanly (`codesign --verify --deep --strict`: `valid on disk`), external `@rpath` linkage free of developer workspace paths (`otool -L` clean), clean-room `/tmp/CleanRoomPhase4Verify/MacVideoPlayer.app` launches cleanly (`hwdec=videotoolbox tls=true err=none`).
- **Historical Reports Preserved:** `PHASE-00.md`, `PHASE-01.md`, `PHASE-02.md`, `GATE-2-RENDERING-AND-PLAYER-REVIEW.md`, `PHASE-03.md`, `PHASE-03-PERFORMANCE-INVESTIGATION.md`, and `artifacts/phase-01/*` preserved intact.

**Gate 4 Recommendation:** **Approve Gate 4** and authorize transition to **Phase 5 — Audio Studio & Video Studio**. Stopping here pending explicit Product-Owner review.
