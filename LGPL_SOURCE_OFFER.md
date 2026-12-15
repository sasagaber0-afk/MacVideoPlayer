# LGPL Corresponding Source & Build Offer

MacVideoPlayer dynamically links unmodified upstream open-source libraries licensed under the **GNU Lesser General Public License version 2.1 or later (LGPL v2.1+)** (`libmpv`, `FFmpeg`, `FriBidi`, `libplacebo`).

In accordance with Section 4 / Section 6 of the LGPL:

1. **Dynamic Linking & Relinkability:** All LGPL libraries are distributed as separate dynamic shared libraries (`.dylib`) inside `MacVideoPlayer.app/Contents/Frameworks/` so end users may inspect, modify, and replace compatible LGPL library builds independently.
2. **Exact Reproducible Build Script & Flags:** The exact pinned git tags, commits, configure/meson options, and SHA-256 checksums used to produce the bundled dynamic binaries are recorded in:
   - `Scripts/build_libmpv_lgpl.sh`
   - `Vendor/libmpv/BUILD_PROVENANCE.md`
3. **Corresponding Source Availability:** MacVideoPlayer configures `FFmpeg` strictly with `--disable-gpl --disable-nonfree` and `mpv` with `-Dgpl=false`. Complete unmodified upstream source repositories for every pinned release tag are publicly archived and reproducible via `Scripts/build_libmpv_lgpl.sh`, and a complete corresponding source archive for any distributed release is available alongside the release package upon request for at least three years from distribution.
