# MacVideoPlayer RC9 — Release Acceptance Report

- **Version:** `1.0.0-rc9` (Build `21`)
- **Architecture:** Native macOS 26+, Apple Silicon `arm64`, Swift 6, SwiftUI + AppKit, Liquid Glass UI, dynamic LGPL `libmpv v0.41.0` + `FFmpeg n9.1`, VideoToolbox, SQLite + GRDB (Schema v12), Zero AI.

## Verification Gates
- **Automated Test Suite (`swift test`):** **111/111 PASS** (`LibmpvIntegrationTests` 10/10, `DomainAndPersistenceTests` 46/46, `AppPresentationTests` 55/55 including 8 new `RC9InteractionAndLayoutTests`), 0 failures, 0 skipped. Log: `docs/verification/rc9/swift_test_rc9.log`.
- **Release Packaging (`./Scripts/package_app.sh`):** PASS (`Dist/MacVideoPlayer.app`, `41M`), WMO + `-dead_strip`, `Assets.car` (`2.1M`) + `AppIcon.icns` (`53K`).
- **Code Signing & Linkage:** `codesign --verify --deep --strict` PASS (ad-hoc / Apple Development local signing); `otool -L` clean; `ZERO_AI_MATCHES=0`.
- **Clean-Room Launch:** `--db-path /tmp/rc9_cleanroom.sqlite` launched cleanly, `PRAGMA integrity_check = ok`, `PRAGMA foreign_key_check` clean, graceful `SIGTERM` exit.
- **Visual UI Matrix:** 12 real packaged-app screenshots in `docs/verification/rc9/` verified.
- **Installers & Checksums:**
  - `Dist/MacVideoPlayer-1.0.0-rc9-arm64.dmg` — SHA-256 `97ae8f17a63f911f0c6ec3a1fec2fb5f477582f23dad38a0aedbc9de3e659c87`
  - `Dist/MacVideoPlayer-1.0.0-rc9-arm64.zip` — SHA-256 `cf60e418f6e678ee058c50219ad49f1529c3cce5b89d5381777cc378254f419e`

## Honest `NOT TESTED` / `BLOCKED` External & Manual Items
- **Developer ID Signing & Apple Notarization:** `BLOCKED` (no Developer ID Application / notarytool credentials configured for public distribution).
- **Live `osascript` / Accessibility Synthetic Click & Drag Automation:** `BLOCKED` / `NOT TESTED` (requires interactive macOS Accessibility TCC permission).
- **Manual Human Acceptance:** Audible Audio DSP effectiveness, physical CoreAudio hotplug, live VoiceOver walkthrough, physical multi-monitor drag/fullscreen, and final product-owner acceptance remain `NOT TESTED`.
