# Phase 10 Report — Streaming, Networking & Advanced Window Modes

**Date:** 2026-12-16  
**Application Version:** `v0.10.0` (Build `11`)  
**Baseline:** `39b19c3` (Phase 9 Media Library & Organization)  
**Automated Tests:** **62 / 62 PASS** (0 failures, 0 skipped, 0 SwiftUI runtime warnings)  
**Technical Gate 10:** **PASS** (advancing automatically to Phase 11 under the 2026-12-16 `/goal` continuous autonomous execution authorization)

---

## 1. Implemented Scope

### 1.1 Network Streaming & URL Safety (`NetworkStreamModels.swift`, `OpenNetworkStreamSheetView.swift`, `PlayerViewModel+NetworkAndWindow.swift`)
- `NetworkURLValidator`: validates `http`, `https`, `rtsp`, and `file` URLs, detects HLS (`.m3u8`) and MPEG-DASH (`.mpd`), rejects unsafe/unsupported schemes (`javascript:`, malformed), and sanitizes embedded credentials (`user:password@`) and sensitive query parameters (`token`, `sig`, `key`, `auth`, `password`, `secret`) before display or recent-stream storage.
- `LibmpvPlaybackSession.load(media:)`: fixed remote URL loading to pass `media.url.absoluteString` (instead of `media.url.path`) to `mpv` `loadfile` while preserving `tls-verify=yes` unconditionally and skipping local `FileManager` / `MediaFingerprintService` checks for remote URLs.
- `M3UPlaylistParser`: added `includeRemoteURLs: Bool = false` (preserving Phase 2 local-only default while enabling remote URLs in `.m3u`/`.m3u8` playlists).
- `OpenNetworkStreamSheetView` (`⌘U`), `NetworkPlaybackStatus` busy/retry/cancel banner, bounded retry (`retryCurrentStream`), and `--open-url` CLI support.

### 1.2 Advanced Window Modes (`MacVideoPlayerApp.swift`, `PlayerWindowView.swift`, `PlayerDomainModels.swift`)
- Added `WindowLayoutMode.miniPlayer`, `isAlwaysOnTop` (`NSWindow.Level.floating`), and `isBorderlessWindow` (`[.borderless, .resizable]` + `isMovableByWindowBackground`) wired via Combine (`bindWindowModes`) without recreating `NSWindow` or `VideoRenderHost`.
- Added menu shortcuts (`⌘U`, `⌃⌘M`, `⌃⌘T`, `⌃⌘B`) and CLI flags (`--mini-player`, `--always-on-top`, `--borderless`).

---

## 2. Honest Protocol & PiP Disclosures

| Capability | Status | Notes |
|---|---|---|
| Direct HTTP media URLs & HLS (`.m3u8`) | **PASS** | Verified end-to-end against controlled local Python HTTP/HLS test server (`testPhase10LocalHTTPAndHLSStreamPlaybackTLSAndWindowModes`) |
| TLS verification (`tls-verify=yes`) | **PASS** | Verified `diagnostics.tlsVerifyEnabled == true` during streaming; never disabled |
| Mounted NAS / Network Folders | **PASS** | Handled via local `file://` security-scoped access and Phase 9 watched folders |
| HTTPS / MPEG-DASH (`.mpd`) / RTSP | **PARTIAL (Validator + Engine)** | `NetworkURLValidator` & `libmpv` FFmpeg demuxer support verified; live remote HTTPS/DASH/RTSP server tests not run in offline sandbox |
| Native macOS `AVPictureInPictureController` | **NOT SUPPORTED (`RSK-09`)** | `AVPictureInPictureController` requires `AVPlayerLayer` / `AVSampleBufferDisplayLayer`, whereas `libmpv` renders via `CAOpenGLLayer`. **Floating Mini Player** (`420×236`, Always-on-Top, borderless) is the honest compatible alternative |
| Multi-monitor physical external-display move | **NOT TESTED** | Deferred to Phase 12 / manual hardware QA |

---

## 3. Verification Evidence

- **Automated Test Suite (`62 / 62 PASS`, 0 SwiftUI warnings):** Logged in `/tmp/macvideoplayer-evidence/phase-10/final-tests.txt`:
  - `LibmpvIntegrationTests`: **10 / 10 PASS**
  - `DomainAndPersistenceTests`: **39 / 39 PASS** (includes 3 suites in `Phase10NetworkAndWindowTests`)
  - `AppPresentationTests`: **13 / 13 PASS** (includes `testPhase10LocalHTTPAndHLSStreamPlaybackTLSAndWindowModes`)
- **Packaging, Linkage, Zero-AI & Clean-Room Launch (`/tmp/macvideoplayer-evidence/phase-10/`):**
  - `Dist/MacVideoPlayer.app`: `50M`, `v0.10.0` Build `11`, `codesign --verify --deep --strict`: valid & satisfies Designated Requirement.
  - `otool -L`: zero external paths; dynamic LGPL-only stack.
  - Zero-AI static grep: `ZERO_AI_HITS=0`.
  - Clean-room launch: `openMs=523.8`, `cpu=32.9%`, `rss=148.44MB`, `dropped=1`, `hwdec=videotoolbox`, `tls=true`, `err=none`.
- **Screenshots (`docs/PHASE_REPORTS/artifacts/phase-10/`):** Inspected `phase10_mini_player_dark.png` and `phase10_borderless_dark.png`.

**Technical Gate 10:** **PASS** — Advancing automatically to Phase 11 (Advanced Customization & QoL Completion) per `/goal` authorization.
