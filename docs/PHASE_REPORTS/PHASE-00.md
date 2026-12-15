# Phase 0 Completion Report — Discovery, Product Contract, and Feasibility Spikes

```text
Phase: Phase 0 — Discovery, Product Contract, and Risk Reduction
Scope completed:
  - Audited workspace isolation, hardware, macOS 27.2.1 SDK, Xcode 27.2, Swift 6.4.2, signing identities, and media tools.
  - Preserved all pre-existing parent workspace files (Paradox IM Quiz + study lecture folders) untouched.
  - Initialized isolated MacVideoPlayer repository (Git main) with MAC_VIDEO_PLAYER_MASTER_PLAN.md and AGENTS.md.
  - Created all 7 required project-scoped Agent Skills under MacVideoPlayer/.agents/skills/ and symlinked at workspace root.
  - Built legal 9-file synthetic media corpus + 3 bilingual subtitle fixtures + read-only 87m lecture reference + MANIFEST.md.
  - Executed real feasibility spikes across all 3 candidates: libmpv (MPVKit 1.1.1), VLCKit 4.0 (4.0.0-dev), and AVFoundation.
  - Built and smoke-tested MPVWindowPoC demonstrating real SwiftUI + macOS 26 Liquid Glass + CAMetalLayer (MoltenVK) video playback.
  - Captured and visually inspected rendered Arabic + English medical subtitle PNG screenshots for both libmpv and VLCKit 4.0.
  - Authored all 14 required Phase 0 documents, 3 ADRs (ADR-001, ADR-002, ADR-003), and THIRD_PARTY_NOTICES.md.

Scope not completed:
  - Custom reproducible dynamic LGPL build of libmpv (deferred to Phase 1/12 pending PO approval of packaging approach & build tools like meson/ninja/cmake).
  - Application shell implementation (explicitly Phase 1; blocked awaiting Gate 0 approval).

Files/modules changed:
  - MacVideoPlayer/.gitignore
  - MacVideoPlayer/AGENTS.md
  - MacVideoPlayer/MAC_VIDEO_PLAYER_MASTER_PLAN.md
  - MacVideoPlayer/THIRD_PARTY_NOTICES.md
  - MacVideoPlayer/.agents/skills/{macos-liquid-glass-design,swiftui-macos-engineering,media-engine-integration,subtitle-bidi-qa,media-player-qa,macos-release-engineering,macos-accessibility-performance}/SKILL.md
  - .agents/skills -> ../MacVideoPlayer/.agents/skills (workspace discovery symlink only; zero tracked parent files modified)
  - MacVideoPlayer/docs/{PRODUCT_SPEC,ARCHITECTURE,PLAYBACK_ENGINE_EVALUATION,DATA_MODEL,DESIGN_SYSTEM,FEATURE_TRACEABILITY,ROADMAP_AND_PHASE_GATES,TEST_STRATEGY,RISK_REGISTER,THIRD_PARTY_DEPENDENCIES,KNOWN_LIMITATIONS}.md
  - MacVideoPlayer/docs/decisions/{ADR-001-playback-engine,ADR-002-macos-target-and-architecture,ADR-003-persistence-sqlite-grdb}.md
  - MacVideoPlayer/docs/PHASE_REPORTS/PHASE-00.md + artifacts/phase-00/*.png (9 subtitle frame captures)
  - MacVideoPlayer/Spike/TestCorpus/{generate_corpus.sh,MANIFEST.md,sample_arabic_mixed.{srt,vtt,ass}}
  - MacVideoPlayer/Spike/EngineSpike/{AVFoundationSpike,MPVSpike,VLCKitSpike}/...

Architecture decisions:
  - ADR-001 (Proposed): Select libmpv as primary playback engine behind PlaybackEngine abstraction; use AVFoundation only for native metadata/QuickLook helpers; replace MPVKit static/no-TLS prebuilt bundle with a reproducible LGPL dynamic build before release.
  - ADR-002 (Proposed): Target macOS 26.0+ (native Liquid Glass baseline), Apple Silicon primary (Intel universal binary TBD by PO), Swift 6 + SwiftUI + AppKit hybrid.
  - ADR-003 (Proposed): Local-first SQLite persistence via GRDB.swift (v7.12.1, MIT) with UUID media identities, security-scoped bookmarks, FTS5, migrations, and .mvpbak backup/restore.

Tests executed (exact commands):
  1. bash "$ROOT/MacVideoPlayer/Spike/TestCorpus/generate_corpus.sh"
  2. swift run --package-path "$ROOT/MacVideoPlayer/Spike/EngineSpike/AVFoundationSpike" --scratch-path /tmp/MacVideoPlayerSpikeBuild/AVFoundationSpike AVFoundationSpikeRunner "$ROOT/MacVideoPlayer/Spike/TestCorpus" "$ROOT/01_Nephrology_GN_Visual_Lecture/01_Nephrology_GN_Visual_Lecture.mp4"
  3. swift run --package-path "$ROOT/MacVideoPlayer/Spike/EngineSpike/MPVSpike" --scratch-path /tmp/MacVideoPlayerSpikeBuild/MPVSpike MPVSpikeRunner "$ROOT/MacVideoPlayer/Spike/TestCorpus" "$ROOT/MacVideoPlayer/docs/PHASE_REPORTS/artifacts/phase-00" "$ROOT/01_Nephrology_GN_Visual_Lecture/01_Nephrology_GN_Visual_Lecture.mp4" "$ROOT/01_Nephrology_GN_Visual_Lecture/subtitles/01_Nephrology_GN.srt"
  4. swift run --package-path "$ROOT/MacVideoPlayer/Spike/EngineSpike/MPVSpike" --scratch-path /tmp/MacVideoPlayerSpikeBuild/MPVSpike MPVWindowPoC --file "$ROOT/01_Nephrology_GN_Visual_Lecture/01_Nephrology_GN_Visual_Lecture.mp4" --sub "$ROOT/01_Nephrology_GN_Visual_Lecture/subtitles/01_Nephrology_GN.srt" --seek 25 --smoke-seconds 3.5
  5. swift build --package-path "$ROOT/MacVideoPlayer/Spike/EngineSpike/VLCKitSpike" --scratch-path /tmp/MacVideoPlayerSpikeBuild/VLCKitSpike && DYLD_FRAMEWORK_PATH="$BIN_DIR" "$BIN_DIR/VLCKitSpikeRunner" "$ROOT/MacVideoPlayer/Spike/TestCorpus" "$ROOT/MacVideoPlayer/docs/PHASE_REPORTS/artifacts/phase-00" "$ROOT/01_Nephrology_GN_Visual_Lecture/01_Nephrology_GN_Visual_Lecture.mp4" "$ROOT/01_Nephrology_GN_Visual_Lecture/subtitles/01_Nephrology_GN.srt"

Automated test results:
  - AVFoundationSpikeRunner: PASS 5/9 valid+lecture clips (MP4, MOV, TS, 4K60, 87m lecture); FAIL 4/8 valid clips (-11828 on all MKV/WebM); corrupt MP4 rejected cleanly (-11829); 5x RSS delta 55.62 -> 58.28 MB (+2.66 MB).
  - MPVSpikeRunner: PASS 8/8 valid clips + 87m lecture (hwdec=videotoolbox on H.264/HEVC 8&10-bit/VP9/4K60; SW fallback on AV1/MPEG-2); 2A+2S+3 chapters, aid/sid/secondary-sid switch, frame-step (+0.034s), speed=1.5+pitch, brightness/contrast, af=lavfi equalizer all PASS; corrupt MP4 failed cleanly in 18.6ms (-17); 6/6 subtitle PNGs saved via screenshot-raw; 5x RSS delta 300.55 -> 304.95 MB (+4.41 MB).
  - MPVWindowPoC: PASS — Retina 2.0x CAMetalLayer (2240x1320) + GlassEffectContainer + .glassEffect(.regular) launched, seeked to 25s, played to 27.50s via videotoolbox, destroyed VkDevice/VkInstance cleanly (exit 0).
  - VLCKitSpikeRunner: PASS 8/8 valid clips + 87m lecture (videotoolbox on H.264/HEVC/4K60; SW dav1d/avcodec on AV1/VP9/MPEG-2); gotoNextFrame Pending(1), adjustFilter, 18 EQ presets, dual selectTextTracks PASS; corrupt MP4 timed out 6006ms before state=4; 3/3 VLC PNGs saved; 5x RSS delta 255.33 -> 257.55 MB (+2.22 MB).

Manual tests performed:
  - Visual PNG inspection (via read_file) of 5 libmpv captures (mpv_sub_srt_mixed.png, mpv_sub_srt_numbers.png, mpv_sub_ass_dualpos.png, mpv_sub_real_nephrology_25s.png, mpv_sub_dual_tracks.png) and 3 VLCKit 4.0 captures (vlc_sub_srt_mixed.png, vlc_sub_ass_dualpos.png, vlc_sub_real_nephrology_25s.png).
  - Confirmed libmpv renders Arabic SRT RTL base direction accurately, whereas VLCKit 4.0 SRT renderer places Arabic clauses in LTR visual order. Logged two concrete libass/FriBidi nuances for Phase 4 resolution.

Media files/device/macOS versions tested:
  - Machine: Apple M1 (arm64), 8 GB RAM
  - OS: macOS 27.2.1 (26B131); Xcode 27.2 (27B52), MacOSX27.2.sdk, Swift 6.4.2
  - Corpus: 9 synthetic ffmpeg files + 3 bilingual subtitle fixtures + real 87m 1080p lecture (01_Nephrology_GN_Visual_Lecture.mp4 + 01_Nephrology_GN.srt).

Performance observations:
  - libmpv load latency: 33.9ms–208.1ms (40ms–80ms warm); 87m 1080p MP4 load 79.9ms, seek to 3.5s in 63.9ms; 4K60 seek 895.0ms; debug binary 40 MB (system linkage only); LGPL MPVKit universal slice 165 MB.
  - VLCKit 4.0 load latency: 20.8ms–87.3ms; dynamic VLCKit.framework universal slice 105 MB (874.2 MB multi-platform SPM download).
  - AVFoundation load latency: 44.2ms–507.5ms (cold); 0 MB binary overhead.

Accessibility review:
  - Design System & macos-accessibility-performance skill establish mandatory VoiceOver, Reduce Transparency, Increase Contrast, Reduce Motion, and non-color-only marker rules. (UI accessibility testing begins Phase 1–2.)

Security/privacy review:
  - Zero AI features, zero telemetry, zero network calls in app design.
  - Uncovered critical MPVKit patch (0004-default-tls-verify-off.patch) disabling TLS verification; mitigated in ADR-001 by requiring TLS verification enabled in production dynamic build.
  - Documented LGPL static-vs-dynamic compliance requirement and sandbox sidecar folder permission UX risk.

Known defects:
  - None blocking Phase 0. Two subtitle bidi nuances documented in KNOWN_LIMITATIONS.md for Phase 4 resolution: (1) mixed `30 mg/g albumin...` token reordering in SRT; (2) raw `.ass` LTR base direction without explicit bidi encoding/isolates.

Known limitations:
  - Documented completely in docs/KNOWN_LIMITATIONS.md.

Regressions checked:
  - Verified parent workspace (`Paradox IM Quiz` Git repo) has zero modified or deleted tracked files.

Documentation updated:
  - All 15 docs + 3 ADRs + AGENTS.md + THIRD_PARTY_NOTICES.md + 7 skills created and cross-checked.

Feature traceability status:
  - 100% of Parts IV & V non-AI requirements indexed in docs/FEATURE_TRACEABILITY.md across Phases 0–12 (zero omissions).

Gate status: PASS (Ready for Product-Owner Gate 0 Review)
Recommended next phase: Phase 1 — Native Foundation and Playback Core (DO NOT START until PO approves)
Product-owner approval required: YES
```

## Decisions Requiring Product-Owner Sign-Off Before Phase 1

1. **Primary Engine (`ADR-001`):** Approve **`libmpv`** behind our `PlaybackEngine` abstraction (with `AVFoundation` strictly for native metadata/QuickLook helpers).
2. **Engine Packaging Strategy (`ADR-001`):** Confirm preference between:
   - *(Recommended)* Setting up a **reproducible, LGPL-only dynamically linked `libmpv` + `FFmpeg` `.xcframework` build** (requires installing `meson`/`ninja`/`cmake`/`pkg-config` or CI build) with TLS verification enabled; OR
   - Using pinned `MPVKit 1.1.1` (`_MPVKit` LGPL product) temporarily during Phase 1–2 while switching to the dynamic LGPL build prior to release.
3. **Deployment Target & CPU Architecture (`ADR-002`):**
   - Approve **macOS 26.0+** baseline for native Liquid Glass.
   - Confirm whether **Apple Silicon (`arm64`) only** is acceptable or whether **Universal (`arm64 + x86_64`) Intel Mac support** is required.
4. **Persistence Stack (`ADR-003`):** Approve **SQLite via `GRDB.swift`** (`v7.12.1`, MIT) for Phase 3/6 persistence.
5. **Authorization to begin Phase 1.**
