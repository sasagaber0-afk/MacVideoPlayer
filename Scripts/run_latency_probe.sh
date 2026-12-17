#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRATCH_PATH="${SCRATCH_PATH:-/tmp/MacVideoPlayerBuild}"
OUT_BIN="${OUT_BIN:-/tmp/macvideoplayer-evidence/rc6/latency_probe_rc6}"
mkdir -p "$(dirname "$OUT_BIN")"

swift build --package-path "$ROOT_DIR" --scratch-path "$SCRATCH_PATH" -c release --arch arm64 --product MacVideoPlayer

REL_DIR="$SCRATCH_PATH/out/Products/Release"
OBJS=$(find \
  "$SCRATCH_PATH/out/Intermediates.noindex/MacVideoPlayer.build/Release/DesignSystem-t.build/Objects-normal/arm64" \
  "$SCRATCH_PATH/out/Intermediates.noindex/MacVideoPlayer.build/Release/Domain-t.build/Objects-normal/arm64" \
  "$SCRATCH_PATH/out/Intermediates.noindex/GRDB.build/Release/GRDB-t.build/Objects-normal/arm64" \
  "$SCRATCH_PATH/out/Intermediates.noindex/MacVideoPlayer.build/Release/MediaServices-t.build/Objects-normal/arm64" \
  "$SCRATCH_PATH/out/Intermediates.noindex/MacVideoPlayer.build/Release/Persistence-t.build/Objects-normal/arm64" \
  "$SCRATCH_PATH/out/Intermediates.noindex/MacVideoPlayer.build/Release/Playback-t.build/Objects-normal/arm64" \
  "$SCRATCH_PATH/out/Intermediates.noindex/MacVideoPlayer.build/Release/PlayerUI-t.build/Objects-normal/arm64" \
  -name '*.o' | sort)

swiftc -O -parse-as-library -target arm64-apple-macos26.0 \
  "$ROOT_DIR/Scripts/latency_probe.swift" \
  $OBJS \
  -I "$REL_DIR" \
  -I "$SCRATCH_PATH/checkouts/GRDB.swift/Sources/GRDBSQLite" \
  -I "$ROOT_DIR/Sources/CLibmpv" \
  -L "$ROOT_DIR/Vendor/libmpv/lib" \
  -Xlinker -rpath -Xlinker "$ROOT_DIR/Vendor/libmpv/lib" \
  -lmpv -lsqlite3 \
  -framework AppKit -framework SwiftUI -framework QuartzCore -framework OpenGL -framework AVFoundation -framework CoreMedia -framework CoreVideo -framework VideoToolbox \
  -o "$OUT_BIN"

caffeinate -d -i -m -s "$OUT_BIN"
