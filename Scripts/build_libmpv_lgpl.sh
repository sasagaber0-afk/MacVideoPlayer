#!/usr/bin/env bash
set -euo pipefail

# Reproducible, pinned, arm64-only, dynamically linked LGPL libmpv build script.
# Zero MPVKit, zero GPL/nonfree components, TLS verification enabled via SecureTransport.

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
VENDOR_DIR="$PROJECT_ROOT/Vendor/libmpv"

BUILD_ROOT="/tmp/mvp-deps-build"
SRC_DIR="$BUILD_ROOT/src"
HOST_DIR="$BUILD_ROOT/host"
STAGE_DIR="$BUILD_ROOT/stage"
VENV_BIN="/tmp/mvp-build-venv/bin"

MESON="$VENV_BIN/meson"
NINJA="$VENV_BIN/ninja"

if [[ ! -x "$MESON" || ! -x "$NINJA" ]]; then
  echo "ERROR: meson/ninja missing in $VENV_BIN" >&2
  exit 1
fi

SDKROOT="$(xcrun --show-sdk-path --sdk macosx)"
CC="$(xcrun --find clang)"
CXX="$(xcrun --find clang++)"
NCPU="$(sysctl -n hw.ncpu)"

export CC CXX SDKROOT
export MACOSX_DEPLOYMENT_TARGET="26.0"
COMMON_CFLAGS="-arch arm64 -mmacosx-version-min=26.0 -O2 -isysroot $SDKROOT"
COMMON_LDFLAGS="-arch arm64 -mmacosx-version-min=26.0 -Wl,-headerpad_max_install_names -isysroot $SDKROOT"

mkdir -p "$SRC_DIR" "$HOST_DIR" "$STAGE_DIR"

# Pinned upstream revisions
PKGCONF_TAG="pkgconf-3.0.11"
DAV1D_TAG="1.5.5"
FFMPEG_TAG="n9.1"
FREETYPE_TAG="VER-2-14-3"
FRIBIDI_TAG="v1.0.18"
HARFBUZZ_TAG="15.2.0"
LIBUNIBREAK_VER="8.0.1"
LIBUNIBREAK_TAG="libunibreak_8_0_1"
LIBASS_TAG="0.17.5"
LIBPLACEBO_TAG="v7.387.0"
MPV_TAG="v0.41.0"

clone_pinned() {
  local url="$1"
  local tag="$2"
  local dest="$3"
  if [[ ! -d "$dest/.git" ]]; then
    git clone --depth 1 --branch "$tag" --recurse-submodules --shallow-submodules "$url" "$dest"
  fi
  git -C "$dest" rev-parse HEAD
}

export PATH="$HOST_DIR/bin:$VENV_BIN:$PATH"

echo "=== [0/9] Building host pkgconf ($PKGCONF_TAG) ==="
PKGCONF_COMMIT=$(clone_pinned "https://github.com/pkgconf/pkgconf.git" "$PKGCONF_TAG" "$SRC_DIR/pkgconf")
if [[ ! -x "$HOST_DIR/bin/pkg-config" ]]; then
  rm -rf "$BUILD_ROOT/b-pkgconf"
  "$MESON" setup "$BUILD_ROOT/b-pkgconf" "$SRC_DIR/pkgconf" \
    --prefix="$HOST_DIR" --libdir=lib --buildtype=release
  "$NINJA" -C "$BUILD_ROOT/b-pkgconf" -j"$NCPU" install
  ln -sf pkgconf "$HOST_DIR/bin/pkg-config"
fi

export PKG_CONFIG="$HOST_DIR/bin/pkg-config"
export PKG_CONFIG_PATH="$STAGE_DIR/lib/pkgconfig"

echo "=== [1/9] Building dav1d ($DAV1D_TAG) [BSD-2-Clause] ==="
DAV1D_COMMIT=$(clone_pinned "https://code.videolan.org/videolan/dav1d.git" "$DAV1D_TAG" "$SRC_DIR/dav1d")
if [[ ! -e "$STAGE_DIR/lib/libdav1d.dylib" ]]; then
  rm -rf "$BUILD_ROOT/b-dav1d"
  "$MESON" setup "$BUILD_ROOT/b-dav1d" "$SRC_DIR/dav1d" \
    --prefix="$STAGE_DIR" --libdir=lib --buildtype=release \
    -Ddefault_library=shared -Denable_tools=false -Denable_tests=false \
    -Dc_args="$COMMON_CFLAGS" -Dc_link_args="$COMMON_LDFLAGS"
  "$NINJA" -C "$BUILD_ROOT/b-dav1d" -j"$NCPU" install
fi

echo "=== [2/9] Building FFmpeg ($FFMPEG_TAG) [LGPL v2.1+, SecureTransport + VideoToolbox + dav1d] ==="
FFMPEG_COMMIT=$(clone_pinned "https://github.com/FFmpeg/FFmpeg.git" "$FFMPEG_TAG" "$SRC_DIR/ffmpeg")
if [[ ! -e "$STAGE_DIR/lib/libavcodec.dylib" ]]; then
  mkdir -p "$BUILD_ROOT/b-ffmpeg"
  (
    cd "$BUILD_ROOT/b-ffmpeg"
    "$SRC_DIR/ffmpeg/configure" \
      --prefix="$STAGE_DIR" \
      --arch=arm64 \
      --cc="$CC" \
      --cxx="$CXX" \
      --extra-cflags="$COMMON_CFLAGS" \
      --extra-ldflags="$COMMON_LDFLAGS" \
      --enable-shared \
      --disable-static \
      --disable-gpl \
      --disable-nonfree \
      --disable-programs \
      --disable-doc \
      --disable-debug \
      --enable-pthreads \
      --enable-videotoolbox \
      --enable-audiotoolbox \
      --enable-securetransport \
      --enable-libdav1d \
      --disable-gnutls \
      --disable-openssl \
      | tee "$BUILD_ROOT/ffmpeg_configure.log"
    make -j"$NCPU"
    make install
  )
fi

echo "=== [3/9] Building FreeType ($FREETYPE_TAG) [FTL] ==="
FREETYPE_COMMIT=$(clone_pinned "https://gitlab.freedesktop.org/freetype/freetype.git" "$FREETYPE_TAG" "$SRC_DIR/freetype")
if [[ ! -e "$STAGE_DIR/lib/libfreetype.dylib" ]]; then
  rm -rf "$BUILD_ROOT/b-freetype"
  "$MESON" setup "$BUILD_ROOT/b-freetype" "$SRC_DIR/freetype" \
    --prefix="$STAGE_DIR" --libdir=lib --buildtype=release \
    -Ddefault_library=shared -Dzlib=system -Dbzip2=disabled -Dpng=disabled -Dharfbuzz=disabled -Dbrotli=disabled -Dtests=disabled \
    -Dc_args="$COMMON_CFLAGS" -Dc_link_args="$COMMON_LDFLAGS"
  "$NINJA" -C "$BUILD_ROOT/b-freetype" -j"$NCPU" install
fi

echo "=== [4/9] Building FriBidi ($FRIBIDI_TAG) [LGPL v2.1+] ==="
FRIBIDI_COMMIT=$(clone_pinned "https://github.com/fribidi/fribidi.git" "$FRIBIDI_TAG" "$SRC_DIR/fribidi")
if [[ ! -e "$STAGE_DIR/lib/libfribidi.dylib" ]]; then
  rm -rf "$BUILD_ROOT/b-fribidi"
  "$MESON" setup "$BUILD_ROOT/b-fribidi" "$SRC_DIR/fribidi" \
    --prefix="$STAGE_DIR" --libdir=lib --buildtype=release \
    -Ddefault_library=shared -Ddocs=false -Dtests=false -Dbin=false \
    -Dc_args="$COMMON_CFLAGS" -Dc_link_args="$COMMON_LDFLAGS"
  "$NINJA" -C "$BUILD_ROOT/b-fribidi" -j"$NCPU" install
fi

echo "=== [5/9] Building HarfBuzz ($HARFBUZZ_TAG) [MIT] ==="
HARFBUZZ_COMMIT=$(clone_pinned "https://github.com/harfbuzz/harfbuzz.git" "$HARFBUZZ_TAG" "$SRC_DIR/harfbuzz")
if [[ ! -e "$STAGE_DIR/lib/libharfbuzz.dylib" ]]; then
  rm -rf "$BUILD_ROOT/b-harfbuzz"
  "$MESON" setup "$BUILD_ROOT/b-harfbuzz" "$SRC_DIR/harfbuzz" \
    --prefix="$STAGE_DIR" --libdir=lib --buildtype=release \
    -Ddefault_library=shared -Dfreetype=enabled -Dcoretext=enabled \
    -Dglib=disabled -Dgobject=disabled -Dcairo=disabled -Dicu=disabled -Dgraphite=disabled \
    -Dtests=disabled -Ddocs=disabled -Dutilities=disabled \
    -Dc_args="$COMMON_CFLAGS" -Dcpp_args="$COMMON_CFLAGS" \
    -Dc_link_args="$COMMON_LDFLAGS" -Dcpp_link_args="$COMMON_LDFLAGS"
  "$NINJA" -C "$BUILD_ROOT/b-harfbuzz" -j"$NCPU" install
fi

echo "=== [6/9] Building libunibreak ($LIBUNIBREAK_VER) [zlib/libpng] ==="
if [[ ! -d "$SRC_DIR/libunibreak-$LIBUNIBREAK_VER" ]]; then
  curl -fsSL "https://github.com/adah1972/libunibreak/releases/download/${LIBUNIBREAK_TAG}/libunibreak-${LIBUNIBREAK_VER}.tar.gz" -o "$SRC_DIR/libunibreak.tar.gz"
  tar -xzf "$SRC_DIR/libunibreak.tar.gz" -C "$SRC_DIR"
fi
if [[ ! -e "$STAGE_DIR/lib/libunibreak.dylib" ]]; then
  mkdir -p "$BUILD_ROOT/b-libunibreak"
  (
    cd "$BUILD_ROOT/b-libunibreak"
    CFLAGS="$COMMON_CFLAGS" LDFLAGS="$COMMON_LDFLAGS" \
    "$SRC_DIR/libunibreak-$LIBUNIBREAK_VER/configure" \
      --prefix="$STAGE_DIR" --enable-shared --disable-static
    make -j"$NCPU"
    make install
  )
fi

echo "=== [7/9] Building libass ($LIBASS_TAG) [ISC] ==="
LIBASS_COMMIT=$(clone_pinned "https://github.com/libass/libass.git" "$LIBASS_TAG" "$SRC_DIR/libass")
if [[ ! -e "$STAGE_DIR/lib/libass.dylib" ]]; then
  rm -rf "$BUILD_ROOT/b-libass"
  "$MESON" setup "$BUILD_ROOT/b-libass" "$SRC_DIR/libass" \
    --prefix="$STAGE_DIR" --libdir=lib --buildtype=release \
    -Ddefault_library=shared -Dcoretext=enabled -Dfontconfig=disabled -Dlibunibreak=enabled \
    -Dtest=disabled -Dcompare=disabled -Dprofile=disabled -Dfuzz=disabled -Dcheckasm=disabled \
    -Dc_args="$COMMON_CFLAGS" -Dc_link_args="$COMMON_LDFLAGS"
  "$NINJA" -C "$BUILD_ROOT/b-libass" -j"$NCPU" install
fi

echo "=== [8/9] Building libplacebo ($LIBPLACEBO_TAG) [LGPL v2.1+] ==="
LIBPLACEBO_COMMIT=$(clone_pinned "https://code.videolan.org/videolan/libplacebo.git" "$LIBPLACEBO_TAG" "$SRC_DIR/libplacebo")
if [[ ! -e "$STAGE_DIR/lib/libplacebo.dylib" ]]; then
  rm -rf "$BUILD_ROOT/b-libplacebo"
  "$MESON" setup "$BUILD_ROOT/b-libplacebo" "$SRC_DIR/libplacebo" \
    --prefix="$STAGE_DIR" --libdir=lib --buildtype=release \
    -Ddefault_library=shared -Dopengl=enabled -Dgl-proc-addr=enabled \
    -Dvulkan=disabled -Dshaderc=disabled -Dglslang=disabled -Dd3d11=disabled -Dlcms=disabled -Dlibdovi=disabled \
    -Ddemos=false -Dtests=false -Dbench=false \
    -Dc_args="$COMMON_CFLAGS" -Dcpp_args="$COMMON_CFLAGS" \
    -Dc_link_args="$COMMON_LDFLAGS" -Dcpp_link_args="$COMMON_LDFLAGS"
  "$NINJA" -C "$BUILD_ROOT/b-libplacebo" -j"$NCPU" install
fi

echo "=== [9/9] Building libmpv ($MPV_TAG) [LGPL v2.1+, dynamic, Zero GPL] ==="
MPV_COMMIT=$(clone_pinned "https://github.com/mpv-player/mpv.git" "$MPV_TAG" "$SRC_DIR/mpv")
rm -rf "$BUILD_ROOT/b-mpv"
"$MESON" setup "$BUILD_ROOT/b-mpv" "$SRC_DIR/mpv" \
  --prefix="$STAGE_DIR" --libdir=lib --buildtype=release \
  -Dlibmpv=true -Dcplayer=false -Dgpl=false \
  -Dgl-cocoa=enabled -Dvideotoolbox-gl=enabled -Dcoreaudio=enabled \
  -Dmacos-cocoa-cb=disabled -Dswift-build=enabled -Dswift-flags="-target arm64-apple-macos26.0" -Dvulkan=disabled \
  -Dlua=disabled -Dmanpage-build=disabled -Dhtml-build=disabled -Dpdf-build=disabled \
  -Dc_args="$COMMON_CFLAGS" -Dobjc_args="$COMMON_CFLAGS" \
  -Dc_link_args="$COMMON_LDFLAGS" -Dobjc_link_args="$COMMON_LDFLAGS" \
  | tee "$BUILD_ROOT/mpv_meson.log"
"$NINJA" -C "$BUILD_ROOT/b-mpv" -j"$NCPU" install

echo "=== Staging and Relocating @rpath Dylibs into Vendor/libmpv ==="
rm -rf "$VENDOR_DIR/lib" "$VENDOR_DIR/include"
mkdir -p "$VENDOR_DIR/lib" "$VENDOR_DIR/include"

cp -R "$STAGE_DIR/include/mpv" "$VENDOR_DIR/include/"
cp -a "$STAGE_DIR/lib/"*.dylib "$VENDOR_DIR/lib/"

# Rewrite install_name (-id) and all staged inter-library references to @rpath/<dylib>
for dylib in "$VENDOR_DIR/lib/"*.dylib; do
  if [[ -L "$dylib" ]]; then
    continue
  fi
  base="$(basename "$dylib")"
  chmod u+w "$dylib"
  install_name_tool -id "@rpath/$base" "$dylib"
  while IFS= read -r dep; do
    dep_base="$(basename "$dep")"
    if [[ -e "$VENDOR_DIR/lib/$dep_base" ]]; then
      install_name_tool -change "$dep" "@rpath/$dep_base" "$dylib"
    fi
  done < <(otool -L "$dylib" | tail -n +2 | awk '{print $1}' | grep -E "^(/tmp/|/opt/|/usr/local/|@rpath/)" || true)
done

echo "=== Linkage, Architecture, License & TLS Audit ==="
BAD_LINK=0
for dylib in "$VENDOR_DIR/lib/"*.dylib; do
  if [[ -L "$dylib" ]]; then continue; fi
  arch_info="$(lipo -archs "$dylib")"
  if [[ "$arch_info" != "arm64" ]]; then
    echo "ERROR: $dylib arch=$arch_info (expected arm64 only)" >&2
    BAD_LINK=1
  fi
  non_sys=$(otool -L "$dylib" | tail -n +2 | awk '{print $1}' | grep -vE '^(@rpath/|/System/Library/Frameworks/|/usr/lib/)' || true)
  if [[ -n "$non_sys" ]]; then
    echo "ERROR: $dylib has non-relocated linkage:" >&2
    echo "$non_sys" >&2
    BAD_LINK=1
  fi
done
if [[ "$BAD_LINK" -ne 0 ]]; then
  exit 1
fi

echo "--- FFmpeg License & SecureTransport Summary ---"
grep -E "^(License:|Enabled protocols:|External libraries:|CFLAGS)" "$BUILD_ROOT/ffmpeg_configure.log" || true
grep -iE "(securetransport|videotoolbox|dav1d|gpl)" "$STAGE_DIR/include/libavutil/avconfig.h" "$BUILD_ROOT/b-ffmpeg/config.h" 2>/dev/null | head -n 25 || true

echo "--- Build Provenance Summary ---"
cat > "$VENDOR_DIR/BUILD_PROVENANCE.md" << EOF
# Dynamic LGPL libmpv Build Provenance

- **Build Date:** $(date -u "+%Y-%m-%dT%H:%M:%SZ")
- **Host:** $(sw_vers -productName) $(sw_vers -productVersion) ($(sw_vers -buildVersion)) / $(uname -m)
- **Compiler:** $(clang --version | head -n 1)
- **SDK:** $SDKROOT
- **Toolchain:** meson $("$MESON" --version), ninja $("$NINJA" --version), pkgconf $PKGCONF_TAG ($PKGCONF_COMMIT)
- **Target:** \`arm64\` only, \`MACOSX_DEPLOYMENT_TARGET=26.0\`
- **Reproduce Command:** \`bash Scripts/build_libmpv_lgpl.sh\`

## Pinned Upstream Sources

| Component | Tag | Resolved Commit / Release | License |
|---|---|---|---|
| \`dav1d\` | \`$DAV1D_TAG\` | \`$DAV1D_COMMIT\` | BSD-2-Clause |
| \`FFmpeg\` | \`$FFMPEG_TAG\` | \`$FFMPEG_COMMIT\` | LGPL v2.1+ (\`--disable-gpl --disable-nonfree --enable-shared --enable-videotoolbox --enable-securetransport --enable-libdav1d\`) |
| \`freetype\` | \`$FREETYPE_TAG\` | \`$FREETYPE_COMMIT\` | FreeType License (FTL) |
| \`fribidi\` | \`$FRIBIDI_TAG\` | \`$FRIBIDI_COMMIT\` | LGPL v2.1+ |
| \`harfbuzz\` | \`$HARFBUZZ_TAG\` | \`$HARFBUZZ_COMMIT\` | MIT |
| \`libunibreak\` | \`$LIBUNIBREAK_TAG\` | tarball \`libunibreak-${LIBUNIBREAK_VER}.tar.gz\` | zlib/libpng |
| \`libass\` | \`$LIBASS_TAG\` | \`$LIBASS_COMMIT\` | ISC (\`-Dcoretext=enabled -Dfontconfig=disabled -Dlibunibreak=enabled\`) |
| \`libplacebo\` | \`$LIBPLACEBO_TAG\` | \`$LIBPLACEBO_COMMIT\` | LGPL v2.1+ (\`-Dopengl=enabled -Dvulkan=disabled\`) |
| \`mpv\` | \`$MPV_TAG\` | \`$MPV_COMMIT\` | LGPL v2.1+ (\`-Dlibmpv=true -Dcplayer=false -Dgpl=false -Dgl-cocoa=enabled -Dvideotoolbox-gl=enabled\`) |

## SHA-256 Checksums (Real arm64 Dynamic Libraries)

\`\`\`text
$(cd "$VENDOR_DIR/lib" && shasum -a 256 *.dylib)
\`\`\`
EOF

echo "SUCCESS: Dynamic LGPL libmpv stack built and audited into $VENDOR_DIR"
ls -lh "$VENDOR_DIR/lib"
