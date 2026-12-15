# MacVideoPlayer — Third-Party Dependencies Inventory

**Last Updated:** 2026-12-15 (Phase 0)  
**Zero Telemetry Policy:** No analytics, crash-reporting, tracking, or AI SDKs are permitted.

---

## 1. Active Spike-Only Dependencies (`Spike/EngineSpike/`)

| Package / Library | Pinned Version / Ref | License | Usage Scope | Production Decision |
|---|---|---|---|---|
| `MPVKit` (`_MPVKit` LGPL product) | `1.1.1` (`mpv v0.42.0`, `FFmpeg n9.1`, `MoltenVK 1.4.2`, `libass 0.17.5`) | LGPL v2.1+ / LGPL v3 (excl. `-GPL` targets) | **Phase 0 Spike Only** (`MPVSpikeRunner`, `MPVWindowPoC`) | **Replace before release** with reproducible dynamic LGPL build (fixes static LGPL linking, `-GPL` fetch bloat, and `tls-verify=false` patch) |
| `VLCKit` (`VideoLAN`) | `master` @ `84c293abe0` (`VLCKit-4.0-20261209-2142.zip`) | LGPL v2.1+ | **Phase 0 Spike Only** (`VLCKitSpikeRunner`) | **Not selected** (rejected at Phase 0 evaluation; remove spike cache cleanly) |

### Transitive Libraries Inside `MPVKit 1.1.1` (`_MPVKit` LGPL Target)

*Verified directly from `MPVKit 1.1.1` `Package.swift`:*
- `Libmpv` (`mpv v0.42.0`, LGPL v2.1+)
- `FFmpeg` (`Libavcodec`, `Libavdevice`, `Libavfilter`, `Libavformat`, `Libavutil`, `Libswresample`, `Libswscale` `n9.1`, LGPL v2.1+)
- `Libass` (`0.17.5`, ISC), `Libfreetype` (`0.17.5` recipe, FTL/GPLv2), `Libharfbuzz` (`0.17.5` recipe, MIT), `Libfribidi` (`0.17.5` recipe, LGPL v2.1+), `Libunibreak` (`0.17.5` recipe, zlib)
- `MoltenVK` (`1.4.2`, Apache-2.0), `Libshaderc_combined` (`2025.5.0`, Apache-2.0), `Libplacebo` (`7.387.0`, LGPL v2.1+), `lcms2` (`2.17.0`, MIT), `Libdovi` (`3.3.2`, MIT)
- `Libdav1d` (`1.5.3`, BSD-2-Clause), `Libuavs3d` (`1.2.1-fix`, BSD-3-Clause), `Libuchardet` (`0.0.8`, MPL-1.1/GPLv2+/LGPLv2.1+), `Libbluray` (`1.4.0`, LGPL v2.1+), `Libluajit` (`2.1.0-fix`, MIT)
- `GnuTLS` (`3.8.11`, LGPL v2.1+), `nettle` / `hogweed` / `gmp` (LGPL v3+ / GPL/LGPL dual — verify pure LGPL v3 configuration when building custom dynamic FFmpeg/TLS via Apple `SecureTransport` or OpenSSL 3 Apache-2.0 instead!), `Libssl`/`Libcrypto` (`3.3.5`, Apache-2.0)

*Strict Exclusion Rule:* **Never** link `MPVKit-GPL`, `Libmpv-GPL`, `Libav*-GPL`, `Libsmbclient`, `libx264`, or `libx265` GPL components into the MacVideoPlayer app target unless the entire application is explicitly licensed under GPL v3.

---

## 2. Planned Dependencies (Not Yet Added to App Target)

| Candidate Package | URL | License | Target Phase | Purpose & Gate Condition |
|---|---|---|---|---|
| `GRDB.swift` | https://github.com/groue/GRDB.swift | MIT | Phase 3 / Phase 6 | SQLite toolkit, `DatabaseMigrator`, FTS5, `Database.backup(to:)`. Verify exact pinned version (e.g. `7.12.1`) before adding. |
| `KeyboardShortcuts` | https://github.com/sindresorhus/KeyboardShortcuts | MIT | Phase 11 | Strictly optional, user-opted-in global shortcuts only. Native SwiftUI `.keyboardShortcut` handles all in-app shortcuts. |
| `Sparkle` | https://sparkle-project.org | MIT | Phase 12 | Optional signed app updates if direct DMG/ZIP release requires auto-update; verify EdDSA signing & HTTPS appcast. |
| `swift-snapshot-testing` | https://github.com/pointfreeco/swift-snapshot-testing | MIT | Phase 2+ (Test Target Only) | Snapshot regression tests alongside interaction/functional tests. |
| `SwiftLint` / `SwiftFormat` | realm / nicklockwood | MIT | Phase 1+ (Dev Tooling) | Optional code linting & formatting if installed in dev toolchain. |
