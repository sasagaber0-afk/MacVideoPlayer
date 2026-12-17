#!/usr/bin/env bash
set -euo pipefail

ROOT="/Users/tst/Desktop/Data/5th year/مذاكرة ع الرايق /MacVideoPlayer"
RC4_BIN="/tmp/mvp-rc4-dist/MacVideoPlayer.app/Contents/MacOS/MacVideoPlayer"
RC5_BIN="/tmp/mvp-rc5-dist/MacVideoPlayer.app/Contents/MacOS/MacVideoPlayer"
RC6_BIN="$ROOT/Dist/MacVideoPlayer.app/Contents/MacOS/MacVideoPlayer"
LECTURE="/Users/tst/Desktop/Data/5th year/مذاكرة ع الرايق /05_Nephrology_Electr_Visual_Lecture/05_Nephrology_Electr_Visual_Lecture.mp4"
V4K60="/tmp/macvideoplayer-evidence/rc4-perf/synth_4k60_65s.mp4"
OUT="/tmp/macvideoplayer-evidence/rc6/controlled-ab-benchmarks.txt"
rm -f "$OUT"

run_one() {
  local label="$1"
  local bin="$2"
  shift 2
  local db="/tmp/macvideoplayer-evidence/rc6/ab_db_${RANDOM}_$$.sqlite"
  rm -f "$db" "${db}-wal" "${db}-shm"
  echo "=== $label ===" | tee -a "$OUT"
  # Ensure foreground visibility for RC4/RC5/RC6 identically.
  (sleep 1.5; osascript -e 'tell application "System Events" to set frontmost of (first process whose name is "MacVideoPlayer") to true' >/dev/null 2>&1 || true) &
  caffeinate -d -i -m -s "$bin" --db-path "$db" --window-size 1280x720 --speed 1.0 "$@" >> "$OUT" 2>&1
  rm -f "$db" "${db}-wal" "${db}-shm"
}

for ver in RC4 RC5 RC6; do
  case "$ver" in
    RC4) BIN="$RC4_BIN" ;;
    RC5) BIN="$RC5_BIN" ;;
    RC6) BIN="$RC6_BIN" ;;
  esac
  for rep in 1 2 3; do
    run_one "$ver | 1080p_Lecture_60s | rep=$rep" "$BIN" --open "$LECTURE" --smoke-exit-after 60
    run_one "$ver | 4K60_60s | rep=$rep" "$BIN" --open "$V4K60" --smoke-exit-after 60
    run_one "$ver | Study_Transcript_30s | rep=$rep" "$BIN" --open "$LECTURE" --open-study --seed-study-demo --smoke-exit-after 30
  done
done

echo "CONTROLLED_AB_DONE" | tee -a "$OUT"
