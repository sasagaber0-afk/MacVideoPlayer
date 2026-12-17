# RC6 Release Acceptance Report — `MacVideoPlayer v1.0.0-rc6` (Build `18`)

- **Date:** 2026-12-17
- **Version / Build / Schema:** `v1.0.0-rc6` / Build `18` / Schema `v12`
- **Deliverables:**
  - `Dist/MacVideoPlayer.app` (`51 MB`, `codesign --verify --deep --strict --verbose=4` valid on disk)
  - `Dist/MacVideoPlayer-1.0.0-rc6-arm64.zip` (`19 MB`, SHA-256 `d6036814e2e10b546e6ac2055769df140051f6aac455e9bc65e6a945a274ddae`)
  - `Dist/MacVideoPlayer-1.0.0-rc6-arm64.dmg` (`21 MB`, SHA-256 `b1b22d424e5f9aa524034d84a0aa290deac1c01e165bf22292c25ae0a7790854`)

---

## 1. Automated & Technical Release Verification Checklist

| Check | Result | Evidence |
| :--- | :--- | :--- |
| Full Swift Test Suite (`swift test`) | **89 / 89 PASS** (`0` failed, `0` skipped) | `swift-test-final.txt` |
| `BUG-22` – `BUG-27` Remediation | **ALL FIXED & VERIFIED** | `RC6_CORRECTNESS_VERIFICATION_REPORT.md`, `RC6CorrectnessRemediationTests` (6/6) |
| SwiftUI Publishing Warnings | **0 warnings** | `swift-test-final.txt` |
| Clean-Room Launch & Schema `v12` | **PASS** (`v1`–`v12`, `integrity_check = ok`, `foreign_key_check = 0`) | `clean-room-and-db-integrity.txt` |
| Controlled A/B Playback Recovery | **PASS** (`0` sustained foreground 1080p drops; 60 fps 4K60) | `RC6_PLAYBACK_REGRESSION_REPORT.md`, `visibility-isolation.txt`, `controlled-ab-*.txt` |
| Real Interaction & First-Frame Probe | **PASS** (`CATransaction` UI `p95=20.57ms`, GL frame `p95=28.96ms`, blocked-DB forced save `0.050ms`) | `interaction-latency-rc6.txt`, `Scripts/latency_probe.swift` |
| 30-Min & 60-Min Sustained Runs | **COMPLETED** (`err=none`, `DB=ok`, flat RSS `45–96 MB`; late display occlusion recorded honestly) | `sustained-30min-rc6.{log,csv}`, `sustained-60min-rc6.{log,csv}` |
| Code Signing & LGPL Linkage | **PASS** (ad-hoc/local `Apple Development`, `@rpath/libmpv.2.dylib`, no Homebrew paths) | `static-and-linkage-audit.txt` |
| Zero-AI Audit | **PASS** (`0` hits in `Sources/`) | `static-and-linkage-audit.txt` |

---

## 2. Explicit Technical Release Status

**READY FOR PRODUCT-OWNER MANUAL ACCEPTANCE** (with external Developer ID signing/notarization required prior to public distribution).

---

## 3. Remaining External & Manual Prerequisites (Honest Status)

1. **Developer ID Application Signing & Apple Notarization (`BLOCKED`):** No Developer ID Application certificate or App Store Connect notarization credentials exist in this environment; `Dist/MacVideoPlayer.app` is signed locally with `Apple Development` + Hardened Runtime (`--options runtime`).
2. **Gate 5 Audible Audio DSP Quality (`NOT TESTED` manually):** Equalizer, Speech Clarity, Dynamic Volume Normalization, Stationary FFT Noise Reduction (`afftdn`), and Peak Limiting (`alimiter`) require human listening verification.
3. **CoreAudio Device Switching & Hotplug (`NOT TESTED` manually):** Physical AirPods/HDMI/USB audio device hotplug behavior remains manual-only.
4. **Live Interactive VoiceOver Walkthrough (`NOT TESTED` manually):** Accessibility labels/traits were audited in code/tests, but full live VoiceOver screen-reader navigation requires manual QA.
5. **Physical Multi-Monitor Fullscreen & Display Move (`NOT TESTED`):** Single-display environment; external-monitor dragging and fullscreen transitions remain manual-only.
6. **Product-Owner Final Manual Acceptance (`NOT TESTED`):** Subjective playback smoothness, Study/Transcript ergonomics, and final release sign-off rest with the product owner.
