# Phase 0 Legal Media Test Corpus Manifest

All synthetic clips in this directory are deterministically generated via `generate_corpus.sh` using local `ffmpeg` (`testsrc2` video + `sine` audio generators) and carry zero third-party copyright restrictions. The external medical lecture video is a pre-existing workspace asset referenced read-only (`../..`).

| File | Source / License | Container | Video Codec / Profile / PixFmt | Resolution & FPS | Audio Tracks | Subtitle Tracks / Chapters | Expected Result |
|---|---|---|---|---|---|---|---|
| `sample_h264_aac.mp4` | Generated (`ffmpeg testsrc2`, CC0-equivalent local fixture) | MP4 | H.264 High (`yuv420p`) | 1920×1080 @ 30fps (6s) | 1× AAC LC 48kHz stereo | None | Baseline playback + VideoToolbox HW decode |
| `sample_hevc_8bit.mov` | Generated (`ffmpeg testsrc2`) | QuickTime MOV | HEVC 8-bit (`hvc1`, `yuv420p`) | 1920×1080 @ 30fps (6s) | 1× AAC LC 48kHz stereo | None | Baseline MOV + VideoToolbox HW decode |
| `sample_hevc_10bit.mkv` | Generated (`ffmpeg testsrc2`) | Matroska MKV | HEVC Main10 (`yuv420p10le`) | 1920×1080 @ 30fps (6s) | 1× Opus 48kHz stereo | None | MKV + 10-bit HEVC + Opus (`AVPlayer` expected fail on MKV/Opus) |
| `sample_av1.mkv` | Generated (`ffmpeg libsvtav1`) | Matroska MKV | AV1 Main (`yuv420p`) | 1280×720 @ 30fps (5s) | 1× Opus 48kHz stereo | None | SW decode on Apple M1 (M1 lacks AV1 HW decoder) |
| `sample_vp9.webm` | Generated (`ffmpeg libvpx-vp9`) | WebM | VP9 (`yuv420p`) | 1280×720 @ 30fps (5s) | 1× Opus 48kHz stereo | None | WebM/VP9/Opus decode (`AVPlayer` expected fail) |
| `sample_mpeg2.ts` | Generated (`ffmpeg mpeg2video`) | MPEG-TS | MPEG-2 (`yuv420p`) | 1280×720 @ 30fps (5s) | 1× MP2 48kHz stereo | None | TS demux + SW/HW decode (`AVPlayer` expected fail on MPEG-2) |
| `sample_multitrack.mkv` | Generated (`ffmpeg`) | Matroska MKV | H.264 (`yuv420p`) | 1280×720 @ 30fps (9s) | 2× AAC (`eng` 440Hz, `ara` 880Hz) | 2× embedded SRT (`eng`, `ara` mixed); 3 chapters (`0s`, `3s`, `6s`) | Track switching, chapter discovery, embedded SRT Arabic bidi |
| `sample_4k_60fps.mp4` | Generated (`ffmpeg`) | MP4 | H.264 (`yuv420p`) | 3840×2160 @ 60fps (4s) | 1× AAC 48kHz stereo | None | 4K60 VideoToolbox HW decode & smooth seek |
| `sample_corrupt.mp4` | Truncated 1024-byte header of `sample_h264_aac.mp4` | Broken MP4 | N/A | N/A | N/A | N/A | Clean error reporting, zero crash/hang |
| `sample_arabic_mixed.srt` | Authored fixture (Git-tracked) | SubRip `.srt` | — | — | — | Arabic RTL + English medical terms + numbers/units/parens | Clean Arabic shaping, RTL direction, embedded LTR numbers/units |
| `sample_arabic_mixed.vtt` | Authored fixture (Git-tracked) | WebVTT `.vtt` | — | — | — | Arabic RTL + English medical terms + numbers/units/parens | Clean WebVTT parsing and bidi shaping |
| `sample_arabic_mixed.ass` | Authored fixture (Git-tracked) | ASS v4+ `.ass` | — | — | — | `Geeza Pro` bottom RTL + `Helvetica Neue` top English | Style honor, multi-line bidi, dual-position ASS layering |
| `../../../01_Nephrology_GN_Visual_Lecture/01_Nephrology_GN_Visual_Lecture.mp4` | Pre-existing user lecture (read-only) | MP4 | H.264 High (`yuv420p`) | 1920×1080 @ 30fps (5220s / 87m) | 1× AAC 44.1kHz stereo | Embedded `mov_text` + external `01_Nephrology_GN.srt` / `.vtt` | Long-duration lecture seek, memory, and real bilingual SRT check |
