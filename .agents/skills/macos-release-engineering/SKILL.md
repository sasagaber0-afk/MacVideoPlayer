---
name: macos-release-engineering
description: Use when configuring signing, entitlements, hardened runtime, dependency bundling, notarization, DMG/ZIP packaging, Sparkle updates, or clean-install verification for MacVideoPlayer.
---

# macOS Release Engineering

## Core Principle

**A release artifact is broken if it depends on Homebrew or developer-machine paths, lacks verified signing/entitlements, or omits required open-source notices.**

## Mandatory Release Checks

1. **Zero external machine dependencies:** Run `otool -L` and `dyld` inspection across the `.app` main executable and every embedded `.framework` / `.dylib`. Ensure every non-system dependency resolves via `@rpath` / `@executable_path` inside the app bundle (never `/opt/homebrew` or `/usr/local`).
2. **Minimal entitlements & hardened runtime:**
   - Enable Hardened Runtime (`ENABLE_HARDENED_RUNTIME = YES`).
   - Request only justified entitlements (`com.apple.security.app-sandbox` if sandboxed, `com.apple.security.files.user-selected.read-write`, `com.apple.security.files.bookmarks.app-scope`, `com.apple.security.network.client` only for documented streams/updates).
   - Never add `disable-library-validation` or `allow-unsigned-executable-memory` unless a native dependency strictly proves it unavoidable and it is documented in `docs/RISK_REGISTER.md`.
3. **Code signing & notarization:**
   - Sign embedded binaries inside-out before signing the outer `.app` bundle.
   - Verify with `codesign --verify --deep --strict --verbose=4`.
   - For external distribution, sign with `Developer ID Application`, notarize with `xcrun notarytool submit --wait`, staple (`xcrun stapler staple`), and validate with `spctl --assess --type execute --verbose=4`.
4. **Packaging & clean install:** Build DMG/ZIP, mount/extract on a clean macOS user account or machine without developer tools, and verify launch + media playback + subtitle rendering.
5. **Licensing & notices:** Verify `THIRD_PARTY_NOTICES.md` and license files are bundled (inside `Contents/Resources/` or accessible from About), including LGPL dynamic-linking compliance / source availability offers for `libmpv`/`FFmpeg`/`VLCKit`.
6. **Sparkle updates (if enabled):** Verify EdDSA signature keys, `SUFeedURL` HTTPS transport, and rollback documentation.
