#!/usr/bin/env bash
set -euo pipefail

FFMPEG="${FFMPEG:-/Users/tst/.local/bin/ffmpeg}"
DIR="$(cd "$(dirname "$0")" && pwd)"

if [[ ! -x "$FFMPEG" ]]; then
  echo "ERROR: ffmpeg not found at $FFMPEG" >&2
  exit 1
fi

echo "Generating Phase 0 legal synthetic test corpus in: $DIR"

# 1. MP4 H.264 High + AAC
"$FFMPEG" -y -hide_banner -loglevel error \
  -f lavfi -i "testsrc2=size=1920x1080:rate=30:duration=6" \
  -f lavfi -i "sine=frequency=440:sample_rate=48000:duration=6" \
  -c:v libx264 -profile:v high -pix_fmt yuv420p -preset ultrafast \
  -c:a aac -ac 2 -b:a 128k \
  "$DIR/sample_h264_aac.mp4"

# 2. MOV HEVC 8-bit + AAC
"$FFMPEG" -y -hide_banner -loglevel error \
  -f lavfi -i "testsrc2=size=1920x1080:rate=30:duration=6" \
  -f lavfi -i "sine=frequency=523.25:sample_rate=48000:duration=6" \
  -c:v libx265 -tag:v hvc1 -pix_fmt yuv420p -preset ultrafast \
  -c:a aac -ac 2 -b:a 128k \
  "$DIR/sample_hevc_8bit.mov"

# 3. MKV HEVC 10-bit + Opus
"$FFMPEG" -y -hide_banner -loglevel error \
  -f lavfi -i "testsrc2=size=1920x1080:rate=30:duration=6" \
  -f lavfi -i "sine=frequency=587.33:sample_rate=48000:duration=6" \
  -c:v libx265 -pix_fmt yuv420p10le -preset ultrafast \
  -c:a libopus -ac 2 -b:a 96k \
  "$DIR/sample_hevc_10bit.mkv"

# 4. MKV AV1 + Opus
"$FFMPEG" -y -hide_banner -loglevel error \
  -f lavfi -i "testsrc2=size=1280x720:rate=30:duration=5" \
  -f lavfi -i "sine=frequency=659.25:sample_rate=48000:duration=5" \
  -c:v libsvtav1 -preset 10 -pix_fmt yuv420p \
  -c:a libopus -ac 2 -b:a 96k \
  "$DIR/sample_av1.mkv"

# 5. WebM VP9 + Opus
"$FFMPEG" -y -hide_banner -loglevel error \
  -f lavfi -i "testsrc2=size=1280x720:rate=30:duration=5" \
  -f lavfi -i "sine=frequency=698.46:sample_rate=48000:duration=5" \
  -c:v libvpx-vp9 -deadline realtime -cpu-used 8 -pix_fmt yuv420p \
  -c:a libopus -ac 2 -b:a 96k \
  "$DIR/sample_vp9.webm"

# 6. MPEG-TS MPEG-2 + MP2
"$FFMPEG" -y -hide_banner -loglevel error \
  -f lavfi -i "testsrc2=size=1280x720:rate=30:duration=5" \
  -f lavfi -i "sine=frequency=783.99:sample_rate=48000:duration=5" \
  -c:v mpeg2video -b:v 4000k -pix_fmt yuv420p \
  -c:a mp2 -ac 2 -b:a 192k \
  -f mpegts "$DIR/sample_mpeg2.ts"

# 7. Multi-track MKV (2 audio tracks, 2 subtitle tracks, 3 chapters)
ENG_SRT="$DIR/.tmp_eng.srt"
cat > "$ENG_SRT" << 'EOF'
1
00:00:00,200 --> 00:00:03,000
Chapter 1: Glomerular Filtration Rate (eGFR) Basics

2
00:00:03,000 --> 00:00:06,000
Chapter 2: Nephrotic vs Nephritic Syndrome Comparison

3
00:00:06,000 --> 00:00:09,000
Chapter 3: Summary & HbA1c < 6.5% Targets
EOF

FFMETA="$DIR/.tmp_chapters.txt"
cat > "$FFMETA" << 'EOF'
;FFMETADATA1
[CHAPTER]
TIMEBASE=1/1000
START=0
END=3000
title=Intro & Baseline
[CHAPTER]
TIMEBASE=1/1000
START=3000
END=6000
title=Glomerular Filtration
[CHAPTER]
TIMEBASE=1/1000
START=6000
END=9000
title=Clinical Review
EOF

"$FFMPEG" -y -hide_banner -loglevel error \
  -f lavfi -i "testsrc2=size=1280x720:rate=30:duration=9" \
  -f lavfi -i "sine=frequency=440:sample_rate=48000:duration=9" \
  -f lavfi -i "sine=frequency=880:sample_rate=48000:duration=9" \
  -i "$ENG_SRT" \
  -i "$DIR/sample_arabic_mixed.srt" \
  -i "$FFMETA" \
  -map 0:v -map 1:a -map 2:a -map 3:s -map 4:s -map_metadata 5 \
  -c:v libx264 -pix_fmt yuv420p -preset ultrafast \
  -c:a aac -ac 2 -b:a 128k \
  -c:s srt \
  -metadata:s:a:0 language=eng -metadata:s:a:0 title="English 440Hz" \
  -metadata:s:a:1 language=ara -metadata:s:a:1 title="Arabic 880Hz" \
  -metadata:s:s:0 language=eng -metadata:s:s:0 title="English Medical" \
  -metadata:s:s:1 language=ara -metadata:s:s:1 title="Arabic-English Mixed" \
  "$DIR/sample_multitrack.mkv"

rm -f "$ENG_SRT" "$FFMETA"

# 8. 4K 60fps H.264 + AAC
"$FFMPEG" -y -hide_banner -loglevel error \
  -f lavfi -i "testsrc2=size=3840x2160:rate=60:duration=4" \
  -f lavfi -i "sine=frequency=440:sample_rate=48000:duration=4" \
  -c:v libx264 -pix_fmt yuv420p -preset ultrafast -crf 28 \
  -c:a aac -ac 2 -b:a 128k \
  "$DIR/sample_4k_60fps.mp4"

# 9. Corrupt / truncated MP4 (first 1024 bytes of valid header -> broken moov/mdat)
head -c 1024 "$DIR/sample_h264_aac.mp4" > "$DIR/sample_corrupt.mp4"

echo "Corpus generation complete:"
ls -lh "$DIR"
