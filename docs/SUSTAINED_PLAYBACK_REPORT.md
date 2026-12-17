# MacVideoPlayer RC8 — Sustained Playback Report

- **Version:** `v1.0.0-rc8` (Build 20)
- **Hardware / OS:** Apple M1, 8 GB RAM, macOS 27.2.1 (`arm64`)
- **Fixture:** `05_Nephrology_Electr_Visual_Lecture.mp4` (`4471.142s`, H.264, `1280×720` foreground visible window, `speed=1.0`, Study Workspace open with seeded demo records, automated interactions every 120s: `zoom_pan`, `bookmark_reset_zoom`, `seek_plus_15s`, `note_eq`, `subtitle_style`, `caffeinate -d -i -m -s`)

---

## 1. 60-Minute Uninterrupted Study & Playback Verification

- **Wall Duration:** `3600.00s` (`1h 00m 04s` total process runtime)
- **Playback Position Reached:** `3688.53s` (includes periodic automated `+15s` seeks)
- **Visibility:** **`visible=true` for all 119/119 30s intervals** (`visible_rows=119, occluded_rows=0`), `active=true`
- **Frames:** `rendered=107,965`, `dropped=1` (`startupDropped=0`, `sustainedDropped=1`, `pacingP50=32.96 ms`, `pacingP95=45.49 ms`, `pacingMax=85.56 ms`)
- **Decoder & Security:** `hwdec=videotoolbox`, `tls=true`, `err=none`, `recovery=none`
- **CPU:** `29.2%` overall (`27.3%` min, `29.3%` median, `30.5%` max across 119 intervals)
- **Memory Stability (Zero Growth):**
  - `rss_mb`: `start=233.72 MB`, `median=193.11 MB`, `max=247.83 MB`, `end=191.39 MB`
  - `phys_mb`: `start=261.99 MB`, `median=319.20 MB`, `max=349.88 MB`, `end=319.25 MB`
- **Thermal State:** `nominal` across all 119 intervals
- **Post-Run Database Integrity (`sustained_rc8.sqlite`):** `PRAGMA integrity_check` = `ok`, `PRAGMA foreign_key_check` = empty (0 violations)

## 2. 120-Minute Workload Status
- **Status:** `NOT TESTED` / deferred in this session after completing the uninterrupted 60-minute `visible=true` run.
