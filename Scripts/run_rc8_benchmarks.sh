#!/usr/bin/env bash
set -euo pipefail

APP_PATH="${1:-/tmp/mvp-rc7-baseline/MacVideoPlayer.app}"
OUT_DIR="${2:-/tmp/macvideoplayer-evidence/rc8/baseline-rc7}"
BIN="$APP_PATH/Contents/MacOS/MacVideoPlayer"
LECTURE="/Users/tst/Desktop/Data/5th year/مذاكرة ع الرايق /05_Nephrology_Electr_Visual_Lecture/05_Nephrology_Electr_Visual_Lecture.mp4"
V4K60="/tmp/macvideoplayer-evidence/rc8/synth_4k60_65s.mp4"

mkdir -p "$OUT_DIR"
RAW_LOG="$OUT_DIR/benchmarks.log"
: > "$RAW_LOG"

echo "=== App Size ===" | tee -a "$RAW_LOG"
du -sk "$APP_PATH" "$BIN" | tee -a "$RAW_LOG"

run_smoke() {
  local label="$1"
  shift
  local db="$OUT_DIR/bench_db_${RANDOM}_$$.sqlite"
  rm -f "$db" "${db}-wal" "${db}-shm"
  echo "=== $label ===" | tee -a "$RAW_LOG"
  local t0 t1 elapsed_ms
  t0=$(python3 -c 'import time; print(int(time.perf_counter()*1000))')
  caffeinate -d -i -m -s "$BIN" --db-path "$db" --window-size 1280x720 "$@" >> "$RAW_LOG" 2>&1 || true
  t1=$(python3 -c 'import time; print(int(time.perf_counter()*1000))')
  elapsed_ms=$((t1 - t0))
  echo "WALL_MS=$elapsed_ms" | tee -a "$RAW_LOG"
  rm -f "$db" "${db}-wal" "${db}-shm"
}

echo "--- [1] Launch & Idle Smoke (3 reps) ---" | tee -a "$RAW_LOG"
for rep in 1 2 3; do
  run_smoke "Launch_Idle_2s | rep=$rep" --smoke-exit-after 2
done

echo "--- [2] 1080p Lecture 30s (3 reps) ---" | tee -a "$RAW_LOG"
for rep in 1 2 3; do
  run_smoke "1080p_Lecture_30s | rep=$rep" --open "$LECTURE" --speed 1.0 --smoke-exit-after 30
done

echo "--- [3] 4K60 30s (3 reps) ---" | tee -a "$RAW_LOG"
for rep in 1 2 3; do
  run_smoke "4K60_30s | rep=$rep" --open "$V4K60" --speed 1.0 --smoke-exit-after 30
done

echo "--- [4] Study + Transcript 30s (3 reps) ---" | tee -a "$RAW_LOG"
for rep in 1 2 3; do
  run_smoke "Study_Transcript_30s | rep=$rep" --open "$LECTURE" --open-study --seed-study-demo --speed 1.0 --smoke-exit-after 30
done

echo "--- [5] Speeds 1.5x & 2.0x (15s) ---" | tee -a "$RAW_LOG"
run_smoke "1080p_1.5x_15s" --open "$LECTURE" --speed 1.5 --smoke-exit-after 15
run_smoke "1080p_2.0x_15s" --open "$LECTURE" --speed 2.0 --smoke-exit-after 15

echo "--- [6] Paused 15s (after 2s) ---" | tee -a "$RAW_LOG"
run_smoke "1080p_Paused_15s" --open "$LECTURE" --bench-pause-after 2 --smoke-exit-after 15

echo "--- [7] Sample CPU Profile (1080p 10s) ---" | tee -a "$RAW_LOG"
SAMPLE_DB="$OUT_DIR/sample_db.sqlite"
rm -f "$SAMPLE_DB" "${SAMPLE_DB}-wal" "${SAMPLE_DB}-shm"
caffeinate -d -i -m -s "$BIN" --db-path "$SAMPLE_DB" --window-size 1280x720 --open "$LECTURE" --speed 1.0 --smoke-exit-after 14 > "$OUT_DIR/sample_run.log" 2>&1 &
PID=$!
sleep 4
if kill -0 "$PID" 2>/dev/null; then
  sample "$PID" 5 -file "$OUT_DIR/sample_1080p.txt" >/dev/null 2>&1 || true
fi
wait "$PID" 2>/dev/null || true
rm -f "$SAMPLE_DB" "${SAMPLE_DB}-wal" "${SAMPLE_DB}-shm"

echo "RC8_BENCHMARKS_COMPLETE" | tee -a "$RAW_LOG"
