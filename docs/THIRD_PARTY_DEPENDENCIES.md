# MacVideoPlayer — Third-Party Dependencies Inventory

**Last Updated:** 2026-12-15 (Phase 1)  
**Zero Telemetry & Zero AI Policy:** No analytics, crash-reporting, tracking, or AI SDKs are permitted.

---

## 1. Active Production Dependencies (MacVideoPlayer App & Libraries)

### A. Swift Package Manager (`Package.swift` + `Package.resolved`)

| Package | Pinned Version | Resolved Commit | License | Target Module | Purpose |
|---|---|---|---|---|---|
| `GRDB.swift` | `exact: "7.12.1"` | `ba709ef3c4976c5bde0eea7e997d6a7e31ac1c8d` | MIT | `Persistence` | SQLite `DatabasePool`, WAL, migrations, transaction-safe records |

### B. Reproducible Dynamic LGPL Playback Stack (`Scripts/build_libmpv_lgpl.sh` -> `Vendor/libmpv/` -> `Contents/Frameworks/`)

All binaries are built natively for `arm64`, `MACOSX_DEPLOYMENT_TARGET=26.0`, with GPL/nonfree disabled (`--disable-gpl --disable-nonfree`, `-Dgpl=false`) and TLS verification intact (`SecureTransport`). Complete SHA-256 checksums are recorded in `Vendor/libmpv/BUILD_PROVENANCE.md`.

| Component | Tag | Pinned Commit / Source | License | Bundled Dynamic Libraries (`Contents/Frameworks/`) | Role |
|---|---|---|---|---|---|
| `mpv` (`libmpv`) | `v0.41.0` | `41f6a645068483470267271e1d09966ca3b9f413` | LGPL v2.1+ | `libmpv.2.dylib` | Core playback, track control, OpenGL render API (`vo=libmpv`) |
| `FFmpeg` | `n9.1` | `74e4393595cf2b5857f0da925c4e0dd74ea306e5` | LGPL v2.1+ | `libavcodec.63.dylib`, `libavdevice.63.dylib`, `libavfilter.12.dylib`, `libavformat.63.dylib`, `libavutil.61.dylib`, `libswresample.7.dylib`, `libswscale.10.dylib` | Demuxing, decoding, VideoToolbox HW accel, SecureTransport TLS |
| `libplacebo` | `v7.387.0` | `275f7dea27924cdd34ab2e6c20e448b6bc4fab65` | LGPL v2.1+ | `libplacebo.387.dylib` | Color management & OpenGL GPU rendering pipeline (`-Dvulkan=disabled`) |
| `libass` | `0.17.5` | `4a05d8127f525943ebf45fdc6497c9e665947f0d` | ISC | `libass.9.dylib` | ASS/SRT/VTT subtitle rendering (`-Dcoretext=enabled`) |
| `dav1d` | `1.5.5` | `6c7bee685677fd997a431302be4fea8ea4017606` | BSD-2-Clause | `libdav1d.7.dylib` | Fast software AV1 video decoding on M1 |
| `HarfBuzz` | `15.2.0` | `ed51d202cfd0c29372d3ee056eb0dc715688a410` | MIT | `libharfbuzz.0.dylib` (unused raster/vector/subset/gpu sublibs stripped on app pack) | OpenType Arabic contextual shaping |
| `FriBidi` | `v1.0.18` | `15393e4937aa95bcf865d92143735746aeb654fa` | LGPL v2.1+ | `libfribidi.0.dylib` | Unicode Bidirectional Algorithm (UAX #9) |
| `FreeType` | `VER-2-14-3` | `0a0221a1347e2f1e07c395263540026e9a0aa7c7` | FreeType License (FTL) | `libfreetype.6.dylib` | Glyph rasterization |
| `libunibreak` | `libunibreak_8_0_1` | `libunibreak-8.0.1.tar.gz` | zlib/libpng | `libunibreak.8.dylib` | Unicode line breaking |

**Excluded Components:** Zero GPL libraries (`x264`, `x265`, `libsmbclient`, `MPVKit-GPL`, `gnutls`/`nettle`/`gmp`) and zero `MPVKit` prebuilts exist in the application target. TLS uses Apple `SecureTransport` via system Security.framework rather than GnuTLS.

---

## 2. Retired Phase 0 Evaluation Spikes (`Spike/EngineSpike/` Only — Not Linked by App)

| Spike Dependency | Version | Status | Disposition |
|---|---|---|---|
| `MPVKit` (`_MPVKit`) | `1.1.1` | Retired spike artifact | **Excluded from production per Gate 0.** Rejected due to static binary structure, upstream `0004-default-tls-verify-off.patch`, and `--disable-encoders`. |
| `VLCKit` (`VideoLAN`) | `4.0.0-dev` (`84c293abe0`) | Rejected at Gate 0 | **Not used.** Retained only under isolated `Spike/EngineSpike/VLCKitSpike/`. |

---

## 3. Future Planned Dependencies (Not Added Yet)

| Candidate Package | License | Target Phase | Gate Condition |
|---|---|---|---|
| `KeyboardShortcuts` | MIT | Phase 11 | Strictly optional opt-in global shortcuts only |
| `Sparkle` | MIT | Phase 12 | Direct DMG/ZIP release auto-updater (EdDSA + HTTPS appcast) |
