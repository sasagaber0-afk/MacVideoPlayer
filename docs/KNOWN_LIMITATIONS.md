# MacVideoPlayer — Known Limitations

All limitations observed in Phase 0 are recorded honestly without concealment.

---

## 1. Engine & Codec Limitations (Verified on Apple M1, macOS 27.2.1)

1. **No AV1 Hardware Decode on Apple M1:** Apple M1 hardware lacks a dedicated AV1 VideoToolbox decoder (unlike M3+). `libmpv` automatically falls back to software decoding via `libdav1d` (`hwdec=no` observed on `sample_av1.mkv`), increasing CPU/battery load on high-bitrate AV1 files.
2. **No MPEG-2 Hardware Decode (`sample_mpeg2.ts`):** Decoded in software (`hwdec=no`); MPEG-TS exact-seek deviation measured `0.343s` due to TS packet/keyframe structure.
3. **`MPVKit 1.1.1` Prebuilt Image-Encoder Stripping:** `MPVKit` compiles FFmpeg with `--disable-encoders`, causing `mpv` `screenshot-to-file` to fail with error `-12` (`Could not open libavcodec encoder for saving images`). Screenshot capture must use `screenshot-raw` + native `CGImage`/`NSBitmapImageRep` PNG/JPEG encoding (or enable PNG/MJPEG encoders in our custom LGPL dynamic build).
4. **`MPVKit 1.1.1` Default TLS Verification Patch:** Upstream `MPVKit` applies `0004-default-tls-verify-off.patch` because GnuTLS lacks sandbox CA trust store integration. Production builds must explicitly enable TLS certificate verification (`tls-verify=yes` with verified CA bundle or SecureTransport/OpenSSL trust integration) before Phase 10 network streaming.
5. **Dual-Subtitle Independent Styling (`libmpv`):** `libmpv` renders two simultaneous subtitle tracks cleanly (`sid` + `secondary-sid`), verified in `mpv_sub_dual_tracks.png`. However, `secondary-sid` shares global plain-text style properties or honors embedded ASS styles differently from primary subtitles (`secondary-sub-ass-override` limits); full independent styling parity for arbitrary secondary text tracks must be validated honestly in Phase 4 and unsupported controls disabled via `PlaybackCapabilities`.
6. **HDR Presentation:** MoltenVK reports `VK_EXT_hdr_metadata` and `VK_EXT_swapchain_colorspace` capability on Apple M1, but true HDR/EDR output requires testing on an HDR/XDR display with `CAMetalLayer.wantsExtendedDynamicRangeContent` verification in Phase 2/5. Do not claim HDR active without display-verified evidence.

---

## 2. Subtitle & Arabic/Bilingual Limitations Found in Phase 0

1. **Raw `.ass` Base Paragraph Direction (`sample_arabic_mixed.ass`):** `libass` rendered `mpv_sub_ass_dualpos.png` with LTR paragraph base direction by default (placing Arabic words from left to right relative to trailing English `(Stage 3b)` and placing `mmHg` at the right of line 2), whereas `libmpv` SRT playback (`mpv_sub_srt_mixed.png`) applied RTL paragraph base direction cleanly.
2. **Mixed RTL + Symbolic Fraction/Inequality Strings (`sample_arabic_mixed.srt` line 2):** In `النسبة الطبيعية: < 30 mg/g albumin-to-creatinine ratio`, `FriBidi` reordered `mg/g` to the left of `albumin-to-creatinine ratio 30` (`mpv_sub_srt_numbers.png`). Phase 4 (`subtitle-bidi-qa`) must test Unicode Bidi isolates (`RLI`/`LRI`/`PDI`) or `libass` bidi configuration for mixed Arabic + Latin unit cues.

---

## 3. Platform, Sandbox & Release Limitations

1. **macOS 26+ Baseline:** Native Liquid Glass (`glassEffect`, `GlassEffectContainer`) requires `@available(macOS 26.0, *)`. Pre-macOS 26 versions are unsupported in the initial baseline unless an explicit AppKit material fallback is authorized.
2. **Picture-in-Picture (`AVPictureInPictureController`):** Apple's native PiP controller expects `AVPlayerLayer` or `AVSampleBufferDisplayLayer`, not an external `MoltenVK` `CAMetalLayer`. Phase 10 must validate sample-buffer forwarding vs an Always-on-Top Mini Player.
3. **Code Signing Certificate:** Currently only `Apple Development: sasa.gaber0@gmail.com (78L5834Z6K)` is installed on this machine; public distribution (`Developer ID Application` + `notarytool`) is blocked until Phase 12 signing credentials are configured.
4. **No Homebrew / CMake / Meson / SwiftLint Installed Yet:** Building a custom dynamic LGPL `libmpv` `.xcframework` in Phase 1/12 will require installing build tools (`meson`, `ninja`, `cmake`, `pkg-config`) or running a reproducible CI build container.
5. **Zero AI in Current Scope:** Automatic transcription, AI summaries, AI flashcards, and semantic search are intentionally absent.
