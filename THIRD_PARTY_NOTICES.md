# Third-Party Notices & License Inventory

This file tracks third-party open-source components evaluated or bundled by MacVideoPlayer. Full license texts and source-availability notices for any dynamically linked LGPL libraries will be embedded in the application bundle (`Contents/Resources/THIRD_PARTY_NOTICES.md`) prior to distribution (Phase 12).

---

## Current Phase 0 Status

No shipping application binary exists yet. The Phase 0 technical spikes (`Spike/EngineSpike/`) temporarily evaluated the following open-source packages:

### 1. libmpv / mpv (`https://github.com/mpv-player/mpv`)
- **Spike Version:** `mpv v0.42.0` (via `MPVKit 1.1.1`)
- **License:** GNU Lesser General Public License v2.1 or later (when built without GPL components)
- **Compliance Note:** Production builds must dynamically link LGPL libraries (`.framework` / `.dylib`) or provide relinkable object files, preserve copyright notices, and exclude `-GPL` components.

### 2. FFmpeg (`https://ffmpeg.org`)
- **Spike Version:** `n9.1` (via `MPVKit 1.1.1`)
- **License:** GNU Lesser General Public License v2.1 or later (LGPL build; GPL encoders/filters disabled)

### 3. Subtitle & Graphics Libraries (via `libmpv` stack)
- **libass** (`0.17.5`) — ISC License
- **HarfBuzz** — Old MIT License
- **FriBidi** — GNU LGPL v2.1+
- **FreeType** — FreeType License (FTL)
- **libunibreak** — zlib/libpng License
- **MoltenVK** (`1.4.2`) — Apache License 2.0
- **shaderc** (`2025.5.0`) — Apache License 2.0
- **libplacebo** (`7.387.0`) — GNU LGPL v2.1+
- **Little CMS (`lcms2`)** (`2.17.0`) — MIT License
- **libdovi** (`3.3.2`) — MIT License
- **dav1d** (`1.5.3`) — BSD 2-Clause License
- **uavs3d** (`1.2.1`) — BSD 3-Clause License
- **uchardet** (`0.0.8`) — MPL 1.1 / GPL 2.0+ / LGPL 2.1+
- **libbluray** (`1.4.0`) — GNU LGPL v2.1+
- **LuaJIT** (`2.1.0`) — MIT License

### 4. VLCKit (Evaluated & Not Selected)
- **Spike Version:** `VLCKit 4.0.0-dev` (`84c293abe0`)
- **License:** GNU LGPL v2.1+
- **Status:** Evaluated in Phase 0 spike only; not bundled into the product.

### 5. Planned Production Dependencies (Phase 3–12 Candidates)
- **GRDB.swift** (`v7.12.1`) — MIT License (pending Phase 3/6 integration)
- **Sparkle** — MIT License (pending Phase 12 evaluation)
- **KeyboardShortcuts** — MIT License (pending Phase 11 evaluation)
- **swift-snapshot-testing** — MIT License (test-only candidate)
