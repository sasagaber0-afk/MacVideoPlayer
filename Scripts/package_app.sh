#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
SCRATCH_PATH="${SCRATCH_PATH:-/tmp/MacVideoPlayerBuild}"
OUT_DIR="${OUT_DIR:-$PROJECT_ROOT/Dist}"
APP_BUNDLE="$OUT_DIR/MacVideoPlayer.app"
SIGN_IDENTITY="${SIGN_IDENTITY:-Apple Development: sasa.gaber0@gmail.com (78L5834Z6K)}"

echo "=== [1/6] Building Release arm64 MacVideoPlayer binary (WMO + dead_strip) ==="
swift build \
  --package-path "$PROJECT_ROOT" \
  --scratch-path "$SCRATCH_PATH" \
  -c release \
  --arch arm64 \
  -Xswiftc -whole-module-optimization \
  -Xlinker -dead_strip \
  --product MacVideoPlayer

BIN_DIR="$(swift build --package-path "$PROJECT_ROOT" --scratch-path "$SCRATCH_PATH" -c release --arch arm64 --show-bin-path)"
BIN_PATH="$BIN_DIR/MacVideoPlayer"
if [[ ! -x "$BIN_PATH" ]]; then
  echo "ERROR: Release binary missing at $BIN_PATH" >&2
  exit 1
fi

echo "=== [2/6] Assembling MacVideoPlayer.app bundle ==="
rm -rf "$APP_BUNDLE"
mkdir -p \
  "$APP_BUNDLE/Contents/MacOS" \
  "$APP_BUNDLE/Contents/Frameworks" \
  "$APP_BUNDLE/Contents/Resources" \
  "$OUT_DIR/Symbols"

cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/MacVideoPlayer"
dsymutil "$BIN_PATH" -o "$OUT_DIR/Symbols/MacVideoPlayer.dSYM" 2>/dev/null || true
chmod u+w "$APP_BUNDLE/Contents/MacOS/MacVideoPlayer"
strip -x "$APP_BUNDLE/Contents/MacOS/MacVideoPlayer"
cp -a "$PROJECT_ROOT/Vendor/libmpv/lib/"*.dylib "$APP_BUNDLE/Contents/Frameworks/"
# Hardened Runtime dyld requires each @rpath leaf filename to match its Mach-O LC_ID_DYLIB leaf.
# Normalize FFmpeg major-SONAME symlinks (e.g. libavcodec.63.dylib -> libavcodec.63.24.100.dylib)
# into canonical real files whose filename == LC_ID_DYLIB leaf, and remove unversioned dev symlinks.
for d in "$APP_BUNDLE/Contents/Frameworks/"*.dylib; do
  if [[ -L "$d" ]]; then
    base="$(basename "$d")"
    target="$(readlink "$d")"
    # Keep versioned SONAME entries (contains a digit segment before .dylib)
    if [[ "$base" =~ \.[0-9]+\.dylib$ && -f "$APP_BUNDLE/Contents/Frameworks/$target" ]]; then
      real_target="$APP_BUNDLE/Contents/Frameworks/$target"
      rm -f "$d"
      mv "$real_target" "$d"
      chmod u+w "$d"
      install_name_tool -id "@rpath/$base" "$d"
    else
      rm -f "$d"
    fi
  fi
done
# Prune unreferenced optional HarfBuzz helper dylibs not linked by any binary/library
rm -f \
  "$APP_BUNDLE/Contents/Frameworks/libharfbuzz-gpu.0.dylib" \
  "$APP_BUNDLE/Contents/Frameworks/libharfbuzz-raster.0.dylib" \
  "$APP_BUNDLE/Contents/Frameworks/libharfbuzz-subset.0.dylib" \
  "$APP_BUNDLE/Contents/Frameworks/libharfbuzz-vector.0.dylib"
cp "$PROJECT_ROOT/THIRD_PARTY_NOTICES.md" "$APP_BUNDLE/Contents/Resources/"
cp "$PROJECT_ROOT/LGPL_SOURCE_OFFER.md" "$APP_BUNDLE/Contents/Resources/"
cp "$PROJECT_ROOT/Vendor/libmpv/BUILD_PROVENANCE.md" "$APP_BUNDLE/Contents/Resources/"

if [[ -d "$PROJECT_ROOT/Resources/AppIcon.icon" ]]; then
  echo "=== [3/6] Compiling Native Liquid Glass AppIcon.icon via actool ==="
  ICON_TMP="/tmp/mvp_actool_$$"
  rm -rf "$ICON_TMP"
  mkdir -p "$ICON_TMP"
  xcrun actool "$PROJECT_ROOT/Resources/AppIcon.icon" \
    --compile "$APP_BUNDLE/Contents/Resources" \
    --output-format human-readable-text \
    --notices \
    --warnings \
    --output-partial-info-plist "$ICON_TMP/partial.plist" \
    --app-icon AppIcon \
    --include-all-app-icons \
    --enable-on-demand-resources NO \
    --development-region en \
    --target-device mac \
    --minimum-deployment-target 26.0 \
    --platform macosx
  rm -rf "$ICON_TMP"
fi

cat > "$APP_BUNDLE/Contents/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>MacVideoPlayer</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIconName</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.macvideoplayer.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>MacVideoPlayer</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0-rc9</string>
    <key>CFBundleVersion</key>
    <string>26</string>
    <key>LSMinimumSystemVersion</key>
    <string>26.0</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.video</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key>
            <string>Video Media</string>
            <key>CFBundleTypeRole</key>
            <string>Viewer</string>
            <key>LSHandlerRank</key>
            <string>Alternate</string>
            <key>LSItemContentTypes</key>
            <array>
                <string>public.movie</string>
                <string>public.video</string>
                <string>public.mpeg-4</string>
                <string>com.apple.quicktime-movie</string>
            </array>
        </dict>
        <dict>
            <key>CFBundleTypeName</key>
            <string>Audio Media</string>
            <key>CFBundleTypeRole</key>
            <string>Viewer</string>
            <key>LSHandlerRank</key>
            <string>Alternate</string>
            <key>LSItemContentTypes</key>
            <array>
                <string>public.mpeg-4-audio</string>
                <string>com.apple.m4a-audio</string>
                <string>public.audio</string>
                <string>public.mp3</string>
                <string>public.aac-audio</string>
                <string>com.microsoft.waveform-audio</string>
                <string>org.xiph.flac</string>
            </array>
        </dict>
    </array>
</dict>
</plist>
EOF

echo "=== [4/6] Sanitizing executable RPATHs (remove developer workspace path) ==="
chmod u+w "$APP_BUNDLE/Contents/MacOS/MacVideoPlayer"
DEV_VENDOR_RPATH="$PROJECT_ROOT/Vendor/libmpv/lib"
install_name_tool -delete_rpath "$DEV_VENDOR_RPATH" "$APP_BUNDLE/Contents/MacOS/MacVideoPlayer" 2>/dev/null || true

echo "=== [5/6] Verifying standalone bundle linkage & arm64-only slices ==="
otool -L "$APP_BUNDLE/Contents/MacOS/MacVideoPlayer"
NON_SELF_EXEC=$(otool -L "$APP_BUNDLE/Contents/MacOS/MacVideoPlayer" | tail -n +2 | awk '{print $1}' | grep -vE '^(@rpath/|/System/Library/Frameworks/|/usr/lib/)' || true)
if [[ -n "$NON_SELF_EXEC" ]]; then
  echo "ERROR: Executable depends on external non-bundle libraries:" >&2
  echo "$NON_SELF_EXEC" >&2
  exit 1
fi
for d in "$APP_BUNDLE/Contents/Frameworks/"*.dylib; do
  if [[ -L "$d" ]]; then
    echo "ERROR: Unexpected symlink in Frameworks: $d" >&2
    exit 1
  fi
  base="$(basename "$d")"
  archs="$(lipo -archs "$d")"
  if [[ "$archs" != "arm64" ]]; then
    echo "ERROR: $d has unexpected archs: $archs" >&2
    exit 1
  fi
  id_name="$(otool -D "$d" | tail -n +2 | tr -d '[:space:]')"
  if [[ "$id_name" != "@rpath/$base" ]]; then
    echo "ERROR: $d install_name ($id_name) does not match @rpath/$base" >&2
    exit 1
  fi
  NON_SYS=$(otool -L "$d" | tail -n +2 | awk '{print $1}' | grep -vE '^(@rpath/|/System/Library/Frameworks/|/usr/lib/)' || true)
  if [[ -n "$NON_SYS" ]]; then
    echo "ERROR: $d depends on non-bundle paths: $NON_SYS" >&2
    exit 1
  fi
  for rp in $(otool -L "$d" | tail -n +2 | awk '{print $1}' | grep '^@rpath/' || true); do
    leaf="${rp#@rpath/}"
    if [[ ! -f "$APP_BUNDLE/Contents/Frameworks/$leaf" ]]; then
      echo "ERROR: $d missing bundled @rpath target: $leaf" >&2
      exit 1
    fi
  done
done

echo "=== [6/6] Code signing embedded dylibs inside-out + Hardened Runtime app ==="
for d in "$APP_BUNDLE/Contents/Frameworks/"*.dylib; do
  if [[ -L "$d" ]]; then continue; fi
  codesign --force --sign "$SIGN_IDENTITY" --timestamp=none "$d"
done
codesign --force --sign "$SIGN_IDENTITY" --options runtime --timestamp=none "$APP_BUNDLE"
codesign --verify --deep --strict --verbose=4 "$APP_BUNDLE"

echo "SUCCESS: Packaged and verified standalone bundle at $APP_BUNDLE"
du -sh "$APP_BUNDLE"
