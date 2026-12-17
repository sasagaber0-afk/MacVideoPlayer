# MacVideoPlayer — App Icon Design Research

- **Target Platform:** macOS 26+ / macOS 27 Golden Gate (`arm64`)
- **Toolchain:** Xcode 27.2 (`actool` 27.2), Icon Composer `.icon` bundle format

---

## 1. Product Visual Identity Audit

Inspection of the live `v1.0.0-rc7` application (`01_transport_redesigned_dark.png`, `02_transport_redesigned_light.png`) established:
- **Core Aesthetic:** Native macOS Liquid Glass floating transport bar and unified toolbar over a distraction-free video canvas.
- **Product Personality:** Focus, optical precision, cinematic clarity, calm confidence, structured academic study (lectures, timestamps, notes, transcripts, flashcards), and zero visual clutter.
- **Color Harmony:** Deep obsidian/midnight surfaces, cool graphite, glacial blue, crystal white highlights, and sapphire blue active accents (`AccentColor` / timeline progress).

---

## 2. Apple Design Language & Icon Composer Analysis (macOS 26 / macOS 27 Golden Gate)

1. **macOS 27 Golden Gate Liquid Glass Refinements:**
   - Tighter optical refraction and sharper layer depth stratification compared to first-generation Liquid Glass.
   - Bolder, richer underlying color contrast (deep midnight indigo/obsidian base) so foreground glass elements retain crisp separation in dense Dock and Finder grids.
   - Full-bleed square canvas (`1024×1024`) with **no baked-in squircle masks or drop shadows**, allowing macOS to apply system corner geometry, ambient shadows, and specular lighting dynamically.
2. **System & Pro App Reference Principles:**
   - *QuickTime Player / Final Cut Pro / Logic Pro / Preview / Apple TV:* One dominant geometric idea, generous negative space, crisp 16 px–32 px silhouette readability, and disciplined color restraint.
   - MacVideoPlayer must remain immediately distinguishable from QuickTime (blue Q ring), Apple TV (monochrome/rainbow Apple TV wordmark), VLC (traffic cone), and IINA (stylized film/play ring).
3. **Technical Layer Architecture (`.icon` Bundle):**
   - Separate SVG vector artwork per Z-plane inside `Resources/AppIcon.icon/Assets/` coordinated by `icon.json` with `glass`, `specular`, `translucency`, `shadow`, and `fill-specializations` (Default & Dark).
