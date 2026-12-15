# Dynamic LGPL libmpv Build Provenance

- **Build Date:** 2026-12-15T04:20:23Z
- **Host:** macOS 27.2.1 (26B131) / arm64
- **Compiler:** Apple clang version 21.0.0 (clang-2100.4.1.1)
- **SDK:** /Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX27.2.sdk
- **Toolchain:** meson 1.12.1, ninja 1.13.2.git.kitware.jobserver-pipe-1, pkgconf pkgconf-3.0.11 (f4e5305910aed8100c5b51ec4c73fd8fd1cb73a9)
- **Target:** `arm64` only, `MACOSX_DEPLOYMENT_TARGET=26.0`
- **Reproduce Command:** `bash Scripts/build_libmpv_lgpl.sh`

## Pinned Upstream Sources

| Component | Tag | Resolved Commit / Release | License |
|---|---|---|---|
| `dav1d` | `1.5.5` | `6c7bee685677fd997a431302be4fea8ea4017606` | BSD-2-Clause |
| `FFmpeg` | `n9.1` | `74e4393595cf2b5857f0da925c4e0dd74ea306e5` | LGPL v2.1+ (`--disable-gpl --disable-nonfree --enable-shared --enable-videotoolbox --enable-securetransport --enable-libdav1d`) |
| `freetype` | `VER-2-14-3` | `0a0221a1347e2f1e07c395263540026e9a0aa7c7` | FreeType License (FTL) |
| `fribidi` | `v1.0.18` | `15393e4937aa95bcf865d92143735746aeb654fa` | LGPL v2.1+ |
| `harfbuzz` | `15.2.0` | `ed51d202cfd0c29372d3ee056eb0dc715688a410` | MIT |
| `libunibreak` | `libunibreak_8_0_1` | tarball `libunibreak-8.0.1.tar.gz` | zlib/libpng |
| `libass` | `0.17.5` | `4a05d8127f525943ebf45fdc6497c9e665947f0d` | ISC (`-Dcoretext=enabled -Dfontconfig=disabled -Dlibunibreak=enabled`) |
| `libplacebo` | `v7.387.0` | `275f7dea27924cdd34ab2e6c20e448b6bc4fab65` | LGPL v2.1+ (`-Dopengl=enabled -Dvulkan=disabled`) |
| `mpv` | `v0.41.0` | `41f6a645068483470267271e1d09966ca3b9f413` | LGPL v2.1+ (`-Dlibmpv=true -Dcplayer=false -Dgpl=false -Dgl-cocoa=enabled -Dvideotoolbox-gl=enabled`) |

## SHA-256 Checksums (Real arm64 Dynamic Libraries)

```text
af1cd4d92c01240b6208bf01f05488accfe2eb759043341498d7760b94781dff  libass.9.dylib
af1cd4d92c01240b6208bf01f05488accfe2eb759043341498d7760b94781dff  libass.dylib
86fb8482d1e56053fa3fc94f952607100377c6d87d3762424f6c9c0110816d71  libavcodec.63.24.100.dylib
86fb8482d1e56053fa3fc94f952607100377c6d87d3762424f6c9c0110816d71  libavcodec.63.dylib
86fb8482d1e56053fa3fc94f952607100377c6d87d3762424f6c9c0110816d71  libavcodec.dylib
2d8dc4bcd84f241a08d3586df4d868a67b24ad094b0ae8ed4010d9b1118f2ef9  libavdevice.63.5.100.dylib
2d8dc4bcd84f241a08d3586df4d868a67b24ad094b0ae8ed4010d9b1118f2ef9  libavdevice.63.dylib
2d8dc4bcd84f241a08d3586df4d868a67b24ad094b0ae8ed4010d9b1118f2ef9  libavdevice.dylib
2934c15ae3f01385286053ea690b7f292a6d6a997a78618f09dbceb1caa30fde  libavfilter.12.8.100.dylib
2934c15ae3f01385286053ea690b7f292a6d6a997a78618f09dbceb1caa30fde  libavfilter.12.dylib
2934c15ae3f01385286053ea690b7f292a6d6a997a78618f09dbceb1caa30fde  libavfilter.dylib
5bd0571eae8b0db37cc9b48db146084a923437da030a577e31bccec75a53c5ba  libavformat.63.16.100.dylib
5bd0571eae8b0db37cc9b48db146084a923437da030a577e31bccec75a53c5ba  libavformat.63.dylib
5bd0571eae8b0db37cc9b48db146084a923437da030a577e31bccec75a53c5ba  libavformat.dylib
507f3a6f0140112608805163fc9f709671ad473095443a0171f39d4e49604848  libavutil.61.19.100.dylib
507f3a6f0140112608805163fc9f709671ad473095443a0171f39d4e49604848  libavutil.61.dylib
507f3a6f0140112608805163fc9f709671ad473095443a0171f39d4e49604848  libavutil.dylib
5096791f203726e52f66c3762de76cfce3a1a8b813be6569587b430273fc9c6d  libdav1d.7.dylib
5096791f203726e52f66c3762de76cfce3a1a8b813be6569587b430273fc9c6d  libdav1d.dylib
b3182d23c456849908aa24509f5e5c34455fa9c497a8b25c931d262c0e7ba816  libfreetype.6.dylib
b3182d23c456849908aa24509f5e5c34455fa9c497a8b25c931d262c0e7ba816  libfreetype.dylib
c538a8b0e12e844c6612ae46b956389d46d1a4ccf4fd89d489d3c17e39ef44a7  libfribidi.0.dylib
c538a8b0e12e844c6612ae46b956389d46d1a4ccf4fd89d489d3c17e39ef44a7  libfribidi.dylib
8da16fda594e8389c406b1b51fb9a5053c76f58b2cc7ace3c00d6b96f3c8ae7a  libharfbuzz-gpu.0.dylib
8da16fda594e8389c406b1b51fb9a5053c76f58b2cc7ace3c00d6b96f3c8ae7a  libharfbuzz-gpu.dylib
1dfde86332fb105cde9e07ae80c2d6fc7feff3524345e428b456a20d1c98f4b3  libharfbuzz-raster.0.dylib
1dfde86332fb105cde9e07ae80c2d6fc7feff3524345e428b456a20d1c98f4b3  libharfbuzz-raster.dylib
f88b5099a21b0f87c071fd1c108d973f618e6b5b6d4ee714d63022793d060b83  libharfbuzz-subset.0.dylib
f88b5099a21b0f87c071fd1c108d973f618e6b5b6d4ee714d63022793d060b83  libharfbuzz-subset.dylib
6237993da43a6368a81cfbc3ca25e37db402dd8977e6638b770cf0132af9b684  libharfbuzz-vector.0.dylib
6237993da43a6368a81cfbc3ca25e37db402dd8977e6638b770cf0132af9b684  libharfbuzz-vector.dylib
515275045137f99cf724596d183e9abbd7a284cc019a3c191b6101ee21a2ae97  libharfbuzz.0.dylib
515275045137f99cf724596d183e9abbd7a284cc019a3c191b6101ee21a2ae97  libharfbuzz.dylib
6a49fa195c0fdc89e45192743b6fc766a04659787e28090395bd0a4ad48126df  libmpv.2.dylib
6a49fa195c0fdc89e45192743b6fc766a04659787e28090395bd0a4ad48126df  libmpv.dylib
78ee97156e86854d3b685e9fb5624630d6b9bcafb9198a6cc229306e8a88c260  libplacebo.387.dylib
78ee97156e86854d3b685e9fb5624630d6b9bcafb9198a6cc229306e8a88c260  libplacebo.dylib
97d15593fe824ff923e505181b92397f43f31a6d0d7c3b77f0dedc803e8b1760  libswresample.7.6.100.dylib
97d15593fe824ff923e505181b92397f43f31a6d0d7c3b77f0dedc803e8b1760  libswresample.7.dylib
97d15593fe824ff923e505181b92397f43f31a6d0d7c3b77f0dedc803e8b1760  libswresample.dylib
01f4e9dfbceea7f4d0b27974c091657eab571ea502ebc81e97d7ec734b19eb37  libswscale.10.5.100.dylib
01f4e9dfbceea7f4d0b27974c091657eab571ea502ebc81e97d7ec734b19eb37  libswscale.10.dylib
01f4e9dfbceea7f4d0b27974c091657eab571ea502ebc81e97d7ec734b19eb37  libswscale.dylib
2d80810003e2810c467dfbc83188d4eebbaf2886350f9c60ee90b4c92493d046  libunibreak.8.dylib
2d80810003e2810c467dfbc83188d4eebbaf2886350f9c60ee90b4c92493d046  libunibreak.dylib
```
