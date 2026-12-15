# Third-Party Notices & License Inventory

**Last Updated:** 2026-12-15 (Phase 1)  
This notice file is embedded verbatim inside `MacVideoPlayer.app/Contents/Resources/THIRD_PARTY_NOTICES.md` alongside `LGPL_SOURCE_OFFER.md` and `BUILD_PROVENANCE.md`.

---

## 1. Bundled Open-Source Dynamic Libraries (`Contents/Frameworks/*.dylib`)

All components below are built from unmodified upstream sources using `Scripts/build_libmpv_lgpl.sh` for Apple Silicon (`arm64`) with GPL/nonfree disabled and are dynamically linked as replaceable `.dylib` libraries under `MacVideoPlayer.app/Contents/Frameworks/`:

### libmpv / mpv (`v0.41.0`)
- **Upstream:** https://github.com/mpv-player/mpv (`41f6a645068483470267271e1d09966ca3b9f413`)
- **License:** GNU Lesser General Public License v2.1 or later (`LGPL-2.1-or-later`, built with `-Dgpl=false`)
- **Bundled Binary:** `libmpv.2.dylib`

### FFmpeg (`n9.1`)
- **Upstream:** https://git.ffmpeg.org/ffmpeg.git (`74e4393595cf2b5857f0da925c4e0dd74ea306e5`)
- **License:** GNU Lesser General Public License v2.1 or later (`LGPL-2.1-or-later`, configured with `--disable-gpl --disable-nonfree`)
- **Bundled Binaries:** `libavcodec.63.dylib`, `libavdevice.63.dylib`, `libavfilter.12.dylib`, `libavformat.63.dylib`, `libavutil.61.dylib`, `libswresample.7.dylib`, `libswscale.10.dylib`

### libplacebo (`v7.387.0`)
- **Upstream:** https://code.videolan.org/videolan/libplacebo.git (`275f7dea27924cdd34ab2e6c20e448b6bc4fab65`)
- **License:** GNU Lesser General Public License v2.1 or later (`LGPL-2.1-or-later`)
- **Bundled Binary:** `libplacebo.387.dylib`

### FriBidi (`v1.0.18`)
- **Upstream:** https://github.com/fribidi/fribidi (`15393e4937aa95bcf865d92143735746aeb654fa`)
- **License:** GNU Lesser General Public License v2.1 or later (`LGPL-2.1-or-later`)
- **Bundled Binary:** `libfribidi.0.dylib`

### libass (`0.17.5`)
- **Upstream:** https://github.com/libass/libass (`4a05d8127f525943ebf45fdc6497c9e665947f0d`)
- **License:** ISC License
- **Bundled Binary:** `libass.9.dylib`

### dav1d (`1.5.5`)
- **Upstream:** https://code.videolan.org/videolan/dav1d.git (`6c7bee685677fd997a431302be4fea8ea4017606`)
- **License:** BSD 2-Clause License
- **Bundled Binary:** `libdav1d.7.dylib`

### HarfBuzz (`15.2.0`)
- **Upstream:** https://github.com/harfbuzz/harfbuzz (`ed51d202cfd0c29372d3ee056eb0dc715688a410`)
- **License:** Old MIT License
- **Bundled Binary:** `libharfbuzz.0.dylib`

### FreeType (`VER-2-14-3`)
- **Upstream:** https://gitlab.freedesktop.org/freetype/freetype.git (`0a0221a1347e2f1e07c395263540026e9a0aa7c7`)
- **License:** FreeType License (FTL)
- **Bundled Binary:** `libfreetype.6.dylib`

### libunibreak (`8.0.1`)
- **Upstream:** https://github.com/adah1972/libunibreak
- **License:** zlib/libpng License
- **Bundled Binary:** `libunibreak.8.dylib`

---

## 2. Bundled Swift Packages

### GRDB.swift (`v7.12.1`)
- **Upstream:** https://github.com/groue/GRDB.swift.git (`ba709ef3c4976c5bde0eea7e997d6a7e31ac1c8d`)
- **License:** MIT License

---

## 3. LGPL Corresponding Source Offer

In compliance with LGPL v2.1 Section 4 / Section 6, dynamic linking alone does not waive LGPL notice or source-offer obligations. Please see `LGPL_SOURCE_OFFER.md` and `BUILD_PROVENANCE.md` (included in `Contents/Resources/` and at the repository root) for exact pinned upstream commits, reproducible build scripts, and three-year written source availability.

---

## 4. Historical Phase 0 Evaluation Notes

`MPVKit 1.1.1` (along with bundled `MoltenVK`/`GnuTLS`) and `VLCKit 4.0.0-dev` were evaluated only inside `Spike/EngineSpike/` during Phase 0 and are **not** linked, embedded, or distributed by `MacVideoPlayer.app`.
