#!/usr/bin/env bash
# Phase 3 synthetic corpus: track/subtitle/sidecar/sync fixtures. Fully synthetic and legal.
set -euo pipefail

FFMPEG="${FFMPEG:-/Users/tst/.local/bin/ffmpeg}"
DIR="$(cd "$(dirname "$0")" && pwd)"
[[ -x "$FFMPEG" ]] || { echo "ERROR: ffmpeg not found at $FFMPEG" >&2; exit 1; }
F() { "$FFMPEG" -y -hide_banner -loglevel error "$@"; }

echo "Generating Phase 3 corpus in: $DIR"

# --- Subtitle fixtures -------------------------------------------------------
cat > "$DIR/p3_english.srt" <<'EOF'
1
00:00:00,500 --> 00:00:03,000
English cue 1: Glomerular filtration rate (eGFR)

2
00:00:03,500 --> 00:00:06,000
English cue 2: Nephrotic vs nephritic syndrome

3
00:00:06,500 --> 00:00:09,000
English cue 3: HbA1c < 6.5% target
EOF

cat > "$DIR/p3_arabic_only.srt" <<'EOF'
1
00:00:00,500 --> 00:00:03,000
الترشيح الكبيبي الطبيعي في الكلى السليمة

2
00:00:03,500 --> 00:00:06,000
المتلازمة الكلوية والمتلازمة الالتهابية

3
00:00:06,500 --> 00:00:09,000
متابعة وظائف الكلى بشكل دوري
EOF

cat > "$DIR/p3_arabic_only.vtt" <<'EOF'
WEBVTT

00:00:00.500 --> 00:00:03.000
الترشيح الكبيبي الطبيعي في الكلى السليمة

00:00:03.500 --> 00:00:06.000
المتلازمة الكلوية والمتلازمة الالتهابية
EOF

# SSA (v4.00, not v4.00+) sample with mixed Arabic/English medical text.
cat > "$DIR/p3_mixed_medical.ssa" <<'EOF'
[Script Info]
Title: Phase 3 SSA fixture
ScriptType: v4.00

[V4 Styles]
Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, TertiaryColour, BackColour, Bold, Italic, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, AlphaLevel, Encoding
Style: Default,Geeza Pro,28,&H00FFFFFF,&H000000FF,&H00000000,&H80000000,0,0,1,2,1,2,20,20,30,0,178

[Events]
Format: Marked, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
Dialogue: Marked=0,0:00:00.50,0:00:03.00,Default,,0,0,0,,معدل eGFR أقل من 60 mL/min/1.73m²
Dialogue: Marked=0,0:00:03.50,0:00:06.00,Default,,0,0,0,,ضغط الدم 130/80 mmHg مع HbA1c 6.5%
EOF

# Malformed subtitle (binary-ish garbage, not a recognizable subtitle format)
printf '\x00\x01\x02garbage-not-a-subtitle\xff\xfe\n###\n' > "$DIR/p3_malformed.srt"
# Wrong-extension unsupported file
echo "not a subtitle" > "$DIR/p3_unsupported.txt"

# --- Tiny clip used by sidecar tests (copied next to subtitle files in temp dirs) -------------
F -f lavfi -i "testsrc2=size=320x180:rate=30:duration=3" \
  -f lavfi -i "sine=frequency=440:sample_rate=48000:duration=3" \
  -c:v libx264 -pix_fmt yuv420p -preset ultrafast -c:a aac -ac 2 -b:a 64k \
  "$DIR/p3_tiny.mp4"

# --- MKV with 3 audio tracks (stereo / mono / 5.1) + 4 subtitle tracks, 20 s ----------------
F -f lavfi -i "testsrc2=size=640x360:rate=30:duration=20" \
  -f lavfi -i "sine=frequency=440:sample_rate=48000:duration=20" \
  -f lavfi -i "sine=frequency=660:sample_rate=44100:duration=20" \
  -f lavfi -i "sine=frequency=880:sample_rate=48000:duration=20" \
  -i "$DIR/p3_english.srt" -i "$DIR/p3_arabic_only.srt" -i "$DIR/p3_mixed_medical.ssa" -i "$DIR/p3_arabic_only.vtt" \
  -map 0:v -map 1:a -map 2:a -map 3:a -map 4:s -map 5:s -map 6:s -map 7:s \
  -c:v libx264 -pix_fmt yuv420p -preset ultrafast \
  -c:a:0 aac -ac:a:0 2 -c:a:1 aac -ac:a:1 1 -ar:a:1 44100 -c:a:2 ac3 -ac:a:2 6 \
  -c:s:0 srt -c:s:1 srt -c:s:2 ssa -c:s:3 webvtt \
  -metadata:s:a:0 language=eng -metadata:s:a:0 title="English Stereo" \
  -metadata:s:a:1 language=ara -metadata:s:a:1 title="Arabic Mono" \
  -metadata:s:a:2 language=fra -metadata:s:a:2 title="French 5.1" \
  -disposition:a:0 default -disposition:a:1 0 -disposition:a:2 0 \
  -metadata:s:s:0 language=eng -metadata:s:s:0 title="English" \
  -metadata:s:s:1 language=ara -metadata:s:s:1 title="Arabic" \
  -metadata:s:s:2 language=ara -metadata:s:s:2 title="Mixed Medical SSA" \
  -metadata:s:s:3 language=ara -metadata:s:s:3 title="Arabic WebVTT" \
  -disposition:s:0 default -disposition:s:1 0 -disposition:s:2 0 -disposition:s:3 0 \
  "$DIR/p3_multi_audio_sub.mkv"

# --- MKV with NO language/title metadata (2 audio, 2 subs) -------------------------------
F -f lavfi -i "testsrc2=size=320x180:rate=30:duration=6" \
  -f lavfi -i "sine=frequency=500:sample_rate=48000:duration=6" \
  -f lavfi -i "sine=frequency=900:sample_rate=48000:duration=6" \
  -i "$DIR/p3_english.srt" -i "$DIR/p3_arabic_only.srt" \
  -map 0:v -map 1:a -map 2:a -map 3:s -map 4:s -map_metadata -1 \
  -c:v libx264 -pix_fmt yuv420p -preset ultrafast -c:a aac -c:s srt \
  -metadata:s:a:0 language= -metadata:s:a:1 language= -metadata:s:s:0 language= -metadata:s:s:1 language= \
  "$DIR/p3_no_metadata.mkv"

# --- Sync flash/beep clip: white flash + 1 kHz beep together at every whole second --------
F -f lavfi -i "color=c=black:s=640x360:r=30:d=10,drawbox=x=0:y=0:w=640:h=360:color=white:t=fill:enable='lt(mod(t,1),0.1)'" \
  -f lavfi -i "sine=frequency=1000:sample_rate=48000:duration=10,volume='if(lt(mod(t,1),0.1),1,0)':eval=frame" \
  -c:v libx264 -pix_fmt yuv420p -preset ultrafast -c:a aac -ac 2 -b:a 128k \
  "$DIR/p3_sync_flash_beep.mp4"

echo "Phase 3 corpus complete."
