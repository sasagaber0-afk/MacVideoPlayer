---
name: subtitle-bidi-qa
description: Use when testing, styling, or debugging SRT, VTT, ASS/SSA, or embedded subtitles, especially Arabic RTL rendering, mixed Arabic-English medical terminology, numbers/punctuation order, font fallback, or dual-subtitle layouts.
---

# Subtitle & Bidirectional Text QA

## Core Principle

**Never assume `.layoutDirection` or CSS-style alignment fixes Arabic/English bidirectional subtitles. Render real frames through the actual playback engine and visually inspect the output.**

## Mandatory Test Cases (All Required for Gate Pass)

Validate every subtitle renderer change against real SRT, VTT, ASS/SSA, and embedded `mov_text`/MKV tracks containing:

1. **Pure Arabic RTL:** Ligatures (`لا`, `لإ`, `لأ`), tashkeel/diacritics, connected glyphs, zero disconnected boxes (`tofu`) or reversed letters.
2. **Pure English LTR:** Standard medical lecture captions and abbreviations.
3. **Mixed Arabic + English medical terminology:** E.g., `يتم حساب معدل الترشيح الكبيبي (eGFR) بوحدة mL/min/1.73m² في مرضى CKD Stage 3b`.
4. **Numbers, punctuation, slashes, and parentheses:** E.g., `ضغط الدم 130/80 mmHg (الطبيعي < 120/80)` and `HbA1c >= 6.5%` — verify parentheses do not flip backwards (`)(`) and numbers keep left-to-right digit order inside RTL sentences.
5. **Multi-line mixed fragments:** Line breaks between Arabic clause and English term must preserve logical reading order and proper alignment.
6. **ASS/SSA styling overrides:** Custom font, outline, shadow, background box, margin, and scale overrides behave predictably without clipping Arabic ascenders/descenders.
7. **Font fallback:** When the selected Latin font lacks Arabic glyphs, HarfBuzz/CoreText/Fontconfig fallback must select a clean Arabic font (never tofu boxes).
8. **Dual subtitles (when engine capability = true):** Check vertical separation, collision avoidance, independent font size/color, and clean toggle off.

## Required Verification Procedure

1. Load representative video + test fixtures (`sample_arabic_mixed.srt`, `.vtt`, `.ass`, and real lecture `01_Nephrology_GN.srt`).
2. Render frames with subtitles enabled (live app screenshot or engine `screenshot-to-file` with subtitles).
3. **Visually inspect every rendered PNG image directly** (`read_file`) for glyph shaping, directionality, wrapping, contrast, and baseline clipping.
4. Record engine/shaper behavior (`libass` + `HarfBuzz` + `FriBidi` + `CoreText`/fontconfig) and log any engine-specific limitations honestly in `docs/KNOWN_LIMITATIONS.md`.
