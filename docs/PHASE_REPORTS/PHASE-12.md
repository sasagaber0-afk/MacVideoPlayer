# Phase 12 Report — Release Hardening & Delivery (`v1.0.0-rc1`, Build 13)

**Date:** 2026-12-16  
**Application Version:** `v1.0.0-rc1` (Build `13`)  
**Database Schema:** `v10_phase11_customization_profiles` (all 10 migrations `v1`–`v10`)  
**Automated Tests:** **65 / 65 PASS** (0 failures, 0 skipped, 0 SwiftUI runtime warnings)  
**Gate 12 Disposition:** **COMPLETE WITH CONDITIONS** (Release Candidate verified; public release blocked pending Developer ID notarization & deferred human/hardware manual QA)

---

## 1. Functional Regression & Data Safety
- **Full Automated Suite (`/tmp/macvideoplayer-evidence/phase-12/final-tests.txt`):** **65 / 65 PASS** after final code edit:
  - `DomainAndPersistenceTests`: **41 / 41 PASS**
  - `LibmpvIntegrationTests`: **10 / 10 PASS**
  - `AppPresentationTests`: **14 / 14 PASS**
  - SwiftUI `"Publishing changes from within view updates"` warnings: **0**
- **Clean-Room `v10` Launch (`/tmp/macvideoplayer-evidence/phase-12/clean-room-launch.txt`):** `openMs=520.0`, `cpu=31.2%`, `rss=157.62MB`, `dropped=1`, `hwdec=videotoolbox`, `tls=true`, `err=none`, all 10 migrations present, `PRAGMA integrity_check = ok`, `PRAGMA foreign_key_check` = 0 violations.

---

## 2. Controlled 5-Repetition Release Performance Benchmarks (`/tmp/macvideoplayer-evidence/phase-12/performance.txt`)
Measured on `Dist/MacVideoPlayer.app` (`v1.0.0-rc1`, Build 13, arm64 Release, `--speed 1.0 --smoke-exit-after 5`, isolated `--db-path`):

| Workload | Open ms (Median / Min–Max) | CPU % (Median) | RSS MB (Median) | Individual Dropped Frames |
|---|---:|---:|---:|---|
| **1080p H.264** (`sample_h264_aac.mp4`) | `370.8` (`350.3–459.5`) | `29.9%` | `195.94 MB` | `[2, 1, 0, 0, 0]` (median `0`, max `2`) |
| **4K60 H.264** (`sample_4k_60fps.mp4`) | `423.4` (`384.0–485.5`) | `28.3%` | `260.48 MB` | `[9, 5, 3, 2, 3]` (median `3`, max `9`) |

*Note:* 4K60 warmup frame drops (`[9, 5, 3, 2, 3]`) remain explicitly documented on the 8 GB M1 baseline rather than masked by averages.

---

## 3. Packaging, Signing, Linkage & Zero-AI Audit
- **Deliverables (`Dist/`):**
  - `Dist/MacVideoPlayer.app` (`v1.0.0-rc1`, Build 13, arm64 Release)
  - `Dist/MacVideoPlayer-1.0.0-rc1-arm64.zip` (`19M`, SHA-256 `ccba7991e022dd49da2769d87491d79144bd533e44c117e57ec5ba1b18f9aa80`)
  - `Dist/MacVideoPlayer-1.0.0-rc1-arm64.dmg` (`21M`, SHA-256 `d164a660320b55da28ec1251111760d86d852ae81ffb3b4ea557ee37744919c0`)
- **Code Signing (`codesign.txt`):** `codesign --verify --deep --strict`: valid on disk, satisfies Designated Requirement, signed with `Apple Development` certificate. **Developer ID Application signing & notarization: BLOCKED / NOT TESTED** (no Developer ID certificate in keychain).
- **Dynamic Linkage (`otool-linkage.txt`):** Zero `/opt/homebrew`, `/usr/local`, or workspace paths; dynamic LGPL-only FFmpeg/`libmpv` stack (`@rpath`).
- **Zero-AI Audit (`zero-ai-audit.txt`):** `ZERO_AI_HITS=0`.

---

## 4. Outstanding Mandatory Human / Hardware Checks (NOT TESTED)
1. **Gate 5 Audio Studio DSP Manual Listening & Hotplug:** Equalizer, Speech Clarity, `dynaudnorm`, `afftdn`, `alimiter`, and physical USB/Bluetooth output switching/hotplug.
2. **Live VoiceOver Walkthrough:** Full interactive VoiceOver & Accessibility Inspector pass.
3. **Product-Owner Manual QA:** Study, Transcript, Smart Timeline, Media Library, Streaming, and Customization workspaces.
4. **Physical Multi-Monitor Fullscreen Move & Apple Developer ID Notarization / Stapling.**
