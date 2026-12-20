import Domain
import Foundation
import Persistence
import XCTest

final class DomainAndPersistenceTests: XCTestCase {
    func testTimecodeFormatting() {
        XCTAssertEqual(TimecodeFormatter.format(0), "00:00")
        XCTAssertEqual(TimecodeFormatter.format(65.9), "01:05")
        XCTAssertEqual(TimecodeFormatter.format(3661), "1:01:01")
        XCTAssertEqual(TimecodeFormatter.format(-5), "00:00")
        XCTAssertEqual(TimecodeFormatter.format(.nan), "00:00")
        XCTAssertEqual(TimecodeFormatter.remaining(current: 30, duration: 90), "-01:00")
    }

    func testPlaybackErrorDescriptions() {
        let err = PlaybackError.corruptMedia("unrecognized format")
        XCTAssertTrue(err.localizedDescription.contains("unrecognized format"))
        let perm = PlaybackError.permissionDenied("/tmp/locked.mp4")
        XCTAssertTrue(perm.localizedDescription.contains("/tmp/locked.mp4"))
    }

    func testGRDBMigrationsAndUpsertTransactions() throws {
        let db = try AppDatabase.makeInMemory()
        XCTAssertGreaterThanOrEqual(try db.schemaVersionCount(), 5)

        let session1 = RecentMediaSessionRecord(
            urlString: "file:///tmp/lecture1.mp4",
            title: "Lecture 1",
            lastPositionSeconds: 120.5,
            durationSeconds: 5220.0
        )
        try db.upsertRecentSession(session1)

        let updated = RecentMediaSessionRecord(
            urlString: "file:///tmp/lecture1.mp4",
            title: "Lecture 1 Updated",
            lastPositionSeconds: 345.0,
            durationSeconds: 5220.0
        )
        try db.upsertRecentSession(updated)

        let fetched = try db.fetchRecentSessions()
        XCTAssertEqual(fetched.count, 1)
        XCTAssertEqual(fetched.first?.title, "Lecture 1 Updated")
        XCTAssertEqual(fetched.first?.lastPositionSeconds, 345.0)
    }

    func testPreferencesPersistenceRoundTrip() throws {
        let db = try AppDatabase.makeInMemory()
        let initial = try db.loadPreferences()
        XCTAssertEqual(initial, PlayerPreferences())

        let updated = PlayerPreferences(
            preferredPlaybackSpeed: 1.5,
            preservePitch: false,
            shortSeekInterval: 10,
            longSeekInterval: 60,
            defaultVolume: 0.72,
            rememberVolume: true,
            showRemainingTime: false,
            autoHideControlsDelay: 5.0,
            appearance: .light,
            doubleClickTogglesFullscreen: false,
            resumePlaybackBehavior: false
        )
        try db.savePreferences(updated)
        XCTAssertEqual(try db.loadPreferences(), updated)
    }

    func testPlaybackSpeedPresetClampingAndFormatting() {
        XCTAssertEqual(PlaybackSpeedPreset.clamp(0.1), 0.25)
        XCTAssertEqual(PlaybackSpeedPreset.clamp(8.0), 4.0)
        XCTAssertEqual(PlaybackSpeedPreset.clamp(.nan), 1.0)
        XCTAssertEqual(PlaybackSpeedPreset.step(from: 1.0, delta: 0.05), 1.05)
        XCTAssertEqual(PlaybackSpeedPreset.format(1.0), "1.0×")
        XCTAssertEqual(PlaybackSpeedPreset.format(1.25), "1.25×")
    }

    func testPlaybackQueueRepeatAndShuffleStateMachine() {
        let items = (1...3).map {
            QueueItem(url: URL(fileURLWithPath: "/tmp/vid\($0).mp4"), title: "Video \($0)", duration: 60)
        }
        var q = PlaybackQueueState(items: items, currentIndex: 0, repeatMode: .off, isShuffleEnabled: false)
        XCTAssertTrue(q.hasNext)
        XCTAssertFalse(q.hasPrevious)
        XCTAssertEqual(q.advanceNext(manual: true)?.title, "Video 2")
        XCTAssertEqual(q.advanceNext(manual: true)?.title, "Video 3")
        XCTAssertFalse(q.hasNext)
        XCTAssertNil(q.advanceNext(manual: true))

        q.repeatMode = .all
        XCTAssertEqual(q.advanceNext(manual: true)?.title, "Video 1")
        XCTAssertEqual(q.advancePrevious()?.title, "Video 3")

        q.repeatMode = .one
        XCTAssertEqual(q.advanceNext(manual: false)?.title, "Video 3")

        q.repeatMode = .off
        q.isShuffleEnabled = true
        let picked = q.advanceNext(manual: true, randomIndex: { _ in 0 })
        XCTAssertEqual(picked?.title, "Video 1")

        q.remove(at: 0)
        XCTAssertEqual(q.items.count, 2)
    }

    func testM3UPlaylistParserAndResumePolicy() {
        let m3u = """
        #EXTM3U
        #EXTINF:125,Part 1 - Glomerulonephritis
        01_intro.mp4

        #EXTINF:240,Part 2 - Nephrotic Syndrome
        /Volumes/Study/02_nephrotic.mkv
        https://example.com/blocked_in_phase2.m3u8
        file:///tmp/03_review.mp4
        """
        let baseDir = URL(fileURLWithPath: "/Users/student/Lectures", isDirectory: true)
        let parsed = M3UPlaylistParser.parse(contents: m3u, baseDirectory: baseDir)
        XCTAssertEqual(parsed.count, 3)
        XCTAssertEqual(parsed[0].title, "Part 1 - Glomerulonephritis")
        XCTAssertEqual(parsed[0].duration, 125)
        XCTAssertEqual(parsed[0].url.path, "/Users/student/Lectures/01_intro.mp4")
        XCTAssertEqual(parsed[1].url.path, "/Volumes/Study/02_nephrotic.mkv")
        XCTAssertEqual(parsed[2].url.path, "/tmp/03_review.mp4")

        XCTAssertFalse(ResumePositionPolicy.shouldResume(position: 4.9, duration: 100))
        XCTAssertTrue(ResumePositionPolicy.shouldResume(position: 25.0, duration: 100))
        XCTAssertFalse(ResumePositionPolicy.shouldResume(position: 96.0, duration: 100))
    }

    func testTrackPresentationNeverInventsMetadata() {
        let emptyTrack = MediaTrack(engineTrackID: 3, kind: .audio)
        XCTAssertNil(emptyTrack.languageDisplayName)
        XCTAssertNil(emptyTrack.formatLabel)
        XCTAssertNil(emptyTrack.channelDescription)
        XCTAssertNil(emptyTrack.sampleRateDescription)
        XCTAssertEqual(emptyTrack.menuTitle, "Track 3")
        XCTAssertEqual(emptyTrack.menuDetail, "")

        let richAudio = MediaTrack(
            engineTrackID: 1,
            kind: .audio,
            languageCode: "eng",
            title: "English Stereo",
            codec: "aac",
            isDefault: true,
            channelCount: 2,
            channelLayout: "stereo",
            sampleRate: 48000
        )
        XCTAssertEqual(richAudio.menuTitle, "English Stereo")
        XCTAssertTrue(richAudio.menuDetail.contains("AAC"))
        XCTAssertTrue(richAudio.menuDetail.contains("Stereo"))
        XCTAssertTrue(richAudio.menuDetail.contains("48 kHz"))
        XCTAssertTrue(richAudio.menuDetail.contains("Default"))

        let bitmapSub = MediaTrack(
            engineTrackID: 4,
            kind: .subtitle,
            languageCode: "eng",
            codec: "hdmv_pgs_subtitle",
            isForced: true
        )
        XCTAssertEqual(bitmapSub.subtitleFormatKind, .bitmap)
        XCTAssertTrue(bitmapSub.menuDetail.contains("PGS (bitmap)"))
        XCTAssertTrue(bitmapSub.menuDetail.contains("image-based"))
        XCTAssertTrue(bitmapSub.menuDetail.contains("Forced"))
    }

    func testTrackFingerprintAndMatcherTiersAndOrdinal() {
        let t1 = MediaTrack(engineTrackID: 10, kind: .audio, languageCode: "ara", title: "Commentary", codec: "aac", channelCount: 2)
        let t2 = MediaTrack(engineTrackID: 11, kind: .audio, languageCode: "ara", title: "Commentary", codec: "aac", channelCount: 2)
        let t3 = MediaTrack(engineTrackID: 12, kind: .audio, languageCode: "eng", title: "Main", codec: "ac3", channelCount: 6)
        let tracks = [t1, t2, t3]

        let fpSecond = TrackFingerprint.make(for: t2, among: tracks)
        XCTAssertEqual(fpSecond.ordinal, 1)

        // Simulated reload where engine IDs shift (10,11,12 -> 1,2,3)
        let reloaded = [
            MediaTrack(engineTrackID: 1, kind: .audio, languageCode: "ara", title: "Commentary", codec: "aac", channelCount: 2),
            MediaTrack(engineTrackID: 2, kind: .audio, languageCode: "ara", title: "Commentary", codec: "aac", channelCount: 2),
            MediaTrack(engineTrackID: 3, kind: .audio, languageCode: "eng", title: "Main", codec: "ac3", channelCount: 6)
        ]
        let matchedExact = TrackMatcher.match(fpSecond, in: reloaded)
        XCTAssertEqual(matchedExact?.track.engineTrackID, 2)
        XCTAssertEqual(matchedExact?.quality, .exact)

        // Tier 2 approximate match (re-encoded Main track from ac3 6ch to aac 2ch)
        let fpMain = TrackFingerprint.make(for: t3, among: tracks)
        let reencoded = [
            MediaTrack(engineTrackID: 1, kind: .audio, languageCode: "eng", title: "Main", codec: "aac", channelCount: 2)
        ]
        let matchedApprox = TrackMatcher.match(fpMain, in: reencoded)
        XCTAssertEqual(matchedApprox?.track.engineTrackID, 1)
        XCTAssertEqual(matchedApprox?.quality, .approximate)

        // Unmatched track returns nil cleanly
        let unmatched = TrackMatcher.match(fpMain, in: [
            MediaTrack(engineTrackID: 1, kind: .audio, languageCode: "fra", title: "Dub", codec: "opus", channelCount: 2)
        ])
        XCTAssertNil(unmatched)
    }

    func testSidecarSubtitleMatcherRulesAndAmbiguity() {
        let dir = URL(fileURLWithPath: "/tmp/Lectures", isDirectory: true)
        let files = [
            "Lecture.mp4",
            "Lecture.SRT",
            "Lecture.ar.srt",
            "Lecture.en.sdh.vtt",
            "Lecture.mp4.ass",
            "Lecture 2.srt",
            "Lecture.final.srt",
            "Unrelated.srt",
            "Lecture.txt"
        ]
        let candidates = SidecarSubtitleMatcher.candidates(mediaFileName: "Lecture.mp4", directory: dir, directoryFileNames: files)
        XCTAssertEqual(candidates.count, 4)
        XCTAssertEqual(Set(candidates.filter(\.isExactName).map(\.displayName)), ["Lecture.SRT", "Lecture.mp4.ass"])

        if case let .ambiguous(list) = SidecarSubtitleMatcher.decide(candidates) {
            XCTAssertEqual(list.count, 4)
        } else {
            XCTFail("Expected ambiguous decision when multiple sidecar candidates exist")
        }

        if case let .unique(arPick) = SidecarSubtitleMatcher.decide(candidates, preferredLanguages: ["ara"]) {
            XCTAssertEqual(arPick.displayName, "Lecture.ar.srt")
        } else {
            XCTFail("Expected unique match for ara -> Lecture.ar.srt")
        }

        let single = SidecarSubtitleMatcher.candidates(mediaFileName: "Solo.mp4", directory: dir, directoryFileNames: ["Solo.ar.ssa"])
        if case let .unique(pick) = SidecarSubtitleMatcher.decide(single) {
            XCTAssertEqual(pick.languageTag, "ar")
        } else {
            XCTFail("Expected unique single sidecar")
        }
    }

    func testSyncDelayNormalizationAndFormatting() {
        XCTAssertEqual(SyncDelay.normalize(999), 60)
        XCTAssertEqual(SyncDelay.normalize(-999), -60)
        XCTAssertEqual(SyncDelay.normalize(.nan), 0)
        XCTAssertEqual(SyncDelay.normalize(0.1 + 0.1 + 0.1), 0.3)
        XCTAssertEqual(SyncDelay.format(0), "0 ms")
        XCTAssertEqual(SyncDelay.format(0.25), "+250 ms")
        XCTAssertEqual(SyncDelay.format(-0.15), "-150 ms")
    }

    func testMigrationUpgradeFromV2ToV3AndTrackPreferencePersistence() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("mvp-p3-mig-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let dbURL = tmpDir.appendingPathComponent("upgrade.sqlite")

        // Create genuine v2 database with Phase 1 session + Phase 2 preferences
        do {
            let v2 = try AppDatabase.openOnDisk(at: dbURL, migrateUpTo: "v2_phase2_preferences")
            XCTAssertEqual(try v2.schemaVersionCount(), 2)
            try v2.upsertRecentSession(RecentMediaSessionRecord(
                urlString: "file:///tmp/neph.mp4",
                title: "Nephrology",
                lastPositionSeconds: 412,
                durationSeconds: 5220
            ))
            try v2.savePreferences(PlayerPreferences(preferredPlaybackSpeed: 1.75, shortSeekInterval: 10))
        }

        // Open with full v5 migrator: Phase 1/2/3/4 data preserved + v5 Studio tables populated
        let v3 = try AppDatabase.openOnDisk(at: dbURL)
        XCTAssertGreaterThanOrEqual(try v3.schemaVersionCount(), 5)
        XCTAssertEqual(try v3.fetchRecentSession(urlString: "file:///tmp/neph.mp4")?.lastPositionSeconds, 412)
        XCTAssertEqual(try v3.loadPreferences().preferredPlaybackSpeed, 1.75)
        XCTAssertEqual(try v3.loadPreferences().shortSeekInterval, 10)

        let audioFP = TrackFingerprint(kind: .audio, language: "ara", title: "Arabic Mono", codec: "aac", channelCount: 1, ordinal: 0)
        let extRef = ExternalSubtitleRef(path: "/tmp/sub.ar.srt", bookmark: Data([1, 2, 3]))
        let pref = MediaTrackPreference(
            mediaKey: "file:///tmp/neph.mp4",
            fileSize: 123456,
            audio: .track(audioFP),
            subtitle: .external(extRef),
            subtitlesEnabled: false,
            audioDelay: -0.25,
            subtitleDelay: 0.4
        )
        try v3.saveTrackPreference(pref)
        XCTAssertEqual(try v3.trackPreferenceCount(), 1)

        let loaded = try v3.fetchTrackPreference(mediaKey: "file:///tmp/neph.mp4")
        XCTAssertEqual(loaded?.audio, .track(audioFP))
        XCTAssertEqual(loaded?.subtitle, .external(extRef))
        XCTAssertEqual(loaded?.subtitlesEnabled, false)
        XCTAssertEqual(loaded?.audioDelay, -0.25)
        XCTAssertEqual(loaded?.subtitleDelay, 0.4)

        try v3.deleteTrackPreference(mediaKey: "file:///tmp/neph.mp4")
        XCTAssertNil(try v3.fetchTrackPreference(mediaKey: "file:///tmp/neph.mp4"))
        XCTAssertEqual(try v3.trackPreferenceCount(), 0)
    }

    func testSubtitleBidiNormalizerASSAndSRTIsolation() {
        // Pure English cue must remain untouched
        let engLine = "eGFR < 30 mL/min/1.73m² and HbA1c >= 6.5%"
        XCTAssertEqual(SubtitleBidiNormalizer.normalizeCueLine(engLine), engLine)

        // Mixed Arabic-English cue wraps comparison & parenthesized tokens in LRI..PDI & anchors RLM
        let mixedSRT = "النسبة الطبيعية: < 30 mg/g albumin-to-creatinine ratio في مرضى CKD (Stage 3b)"
        let normSRT = SubtitleBidiNormalizer.normalizeCueLine(mixedSRT)
        XCTAssertTrue(normSRT.hasPrefix("\u{200F}"))
        XCTAssertTrue(normSRT.contains("\u{2066}< 30 mg/g\u{2069}"))
        XCTAssertTrue(normSRT.contains("\u{2066}CKD (Stage 3b)\u{2069}"))

        // ASS upgrades Encoding:1 -> -1 (UAX #9 auto-direction per line) while adding RLM + LRI/PDI on Arabic dialogue lines
        let rawASS = """
        [V4+ Styles]
        Format: Name, Fontname, Fontsize, Encoding
        Style: Default,Geeza Pro,46,1

        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Dialogue: 0,0:00:00.20,0:00:03.00,Default,,0,0,0,,معدل eGFR < 30 mL/min
        """
        let normASS = SubtitleBidiNormalizer.normalizeASS(rawASS)
        XCTAssertTrue(normASS.contains("Style: Default,Geeza Pro,46,-1"))
        XCTAssertTrue(normASS.contains("\u{200F}"))
        XCTAssertTrue(normASS.contains("\u{2066}< 30 mL/min\u{2069}"))
    }

    func testSubtitleStudioBuiltInAndCustomPresetsAndV3ToV4Migration() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("mvp-p4-mig-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let dbURL = tmpDir.appendingPathComponent("upgrade_v4.sqlite")

        do {
            let v3 = try AppDatabase.openOnDisk(at: dbURL, migrateUpTo: "v3_phase3_track_preferences")
            XCTAssertEqual(try v3.schemaVersionCount(), 3)
            try v3.savePreferences(PlayerPreferences(preferredPlaybackSpeed: 1.25))
            try v3.saveTrackPreference(MediaTrackPreference(mediaKey: "file:///tmp/vid.mp4", audioDelay: 0.1))
        }

        let v4 = try AppDatabase.openOnDisk(at: dbURL)
        XCTAssertGreaterThanOrEqual(try v4.schemaVersionCount(), 5)
        XCTAssertEqual(try v4.loadPreferences().preferredPlaybackSpeed, 1.25)
        XCTAssertEqual(try v4.fetchTrackPreference(mediaKey: "file:///tmp/vid.mp4")?.audioDelay, 0.1)

        // All 7 distinct built-in presets seeded cleanly
        let presets = try v4.fetchSubtitlePresets()
        XCTAssertEqual(presets.filter(\.isBuiltIn).count, 7)

        // Custom preset CRUD without affecting built-ins
        let custom = SubtitlePreset(name: "Nephrology Night", isBuiltIn: false, style: SubtitleStyle(fontSize: 58, backgroundEnabled: true))
        try v4.saveCustomSubtitlePreset(custom)
        try v4.renameCustomSubtitlePreset(id: custom.id, newName: "Nephrology Night v2")
        let afterRename = try v4.fetchSubtitlePresets()
        XCTAssertTrue(afterRename.contains { $0.id == custom.id && $0.name == "Nephrology Night v2" })

        try v4.deleteCustomSubtitlePreset(id: custom.id)
        XCTAssertFalse(try v4.fetchSubtitlePresets().contains { $0.id == custom.id })

        // Per-video & profile style persistence + delete reset
        let s1 = SubtitleStyle(fontSize: 60, textColorHex: "#FFEB3BFF", backgroundEnabled: true)
        try v4.saveVideoSubtitleStyle(mediaKey: "file:///tmp/v1.mp4", presetID: "builtin.high_contrast", style: s1, secondaryVerticalPos: 12)
        let fetched = try v4.fetchVideoSubtitleStyle(mediaKey: "file:///tmp/v1.mp4")
        XCTAssertEqual(fetched?.style.fontSize, 60)
        XCTAssertEqual(fetched?.secondaryVerticalPos, 12)
        try v4.deleteVideoSubtitleStyle(mediaKey: "file:///tmp/v1.mp4")
        XCTAssertNil(try v4.fetchVideoSubtitleStyle(mediaKey: "file:///tmp/v1.mp4"))

        try v4.saveProfileSubtitleStyle(s1)
        XCTAssertEqual(try v4.loadProfileSubtitleStyle().fontSize, 60)
    }

    func testPhase5VideoAndAudioDomainModelsGeometryAndFilterGraphBuilder() throws {
        // Zoom & Pan geometry
        let z0 = ZoomState(mode: .custom, scale: 10.0)
        XCTAssertEqual(z0.scale, ZoomState.maxScale)
        let zMin = ZoomState(mode: .custom, scale: 0.1)
        XCTAssertEqual(zMin.scale, ZoomState.minScale)
        XCTAssertEqual(ZoomState(mode: .fit, scale: 2.0).mpvVideoZoom, 1.0, accuracy: 0.001)

        // Pan clamping at 1.0x Fit centers to zero; at 2.0x allows bounded non-zero pan
        let centered = ZoomPanGeometry.clampedPan(PanState(x: 0.4, y: -0.3), forScale: 1.0, mode: .fit)
        XCTAssertTrue(centered.isCentered)
        let zoomedPan = ZoomPanGeometry.zoomAroundAnchor(
            currentScale: 1.0,
            newScale: 2.0,
            currentPan: PanState(),
            anchorNormalized: (x: 0.85, y: 0.25),
            mode: .custom
        )
        XCTAssertLessThan(zoomedPan.x, 0)
        XCTAssertGreaterThan(zoomedPan.y, 0)

        // Fit-to-width / fit-to-height aspect multipliers
        let fitW = ZoomPanGeometry.effectiveZoomForFitMode(.fitToWidth, sourceAspect: 4.0 / 3.0, canvasAspect: 16.0 / 9.0)
        XCTAssertNotNil(fitW)
        XCTAssertGreaterThan(fitW!, 1.2)

        // Aspect ratios, Crop & Rotation
        XCTAssertEqual(AspectRatioMode.source.mpvAspectOverrideString, "-1")
        XCTAssertEqual(AspectRatioMode.ratio16x9.mpvAspectOverrideString, "16:9")
        let crop = CropState(topPercent: 10, bottomPercent: 10, leftPercent: 5, rightPercent: 15)
        XCTAssertTrue(crop.isActive)
        XCTAssertEqual(crop.mpvVideoCropString, "80%x80%+5%+10%")
        XCTAssertEqual(VideoRotation.deg0.rotatedClockwise(), .deg90)
        XCTAssertEqual(VideoRotation.deg0.rotatedCounterclockwise(), .deg270)

        // Adjustments clamping & distinct built-in video presets
        let adj = VideoAdjustmentState(brightness: 250, contrast: -140, sharpen: 3.0)
        XCTAssertEqual(adj.brightness, 100)
        XCTAssertEqual(adj.contrast, -100)
        XCTAssertEqual(adj.sharpen, 1.5)
        XCTAssertEqual(VideoPreset.builtInPresets.count, 5)
        for i in 0..<VideoPreset.builtInPresets.count {
            for j in (i + 1)..<VideoPreset.builtInPresets.count {
                XCTAssertNotEqual(VideoPreset.builtInPresets[i].state, VideoPreset.builtInPresets[j].state)
            }
        }

        // Audio EQ clamping, flat graph & DSP lavfi pipeline
        let eq = AudioEqualizerState(isEnabled: true, preampDB: 18, bandGainsDB: [20, -25])
        XCTAssertEqual(eq.preampDB, 12.0)
        XCTAssertEqual(eq.bandGainsDB.count, 10)
        XCTAssertEqual(eq.bandGainsDB[0], 12.0)
        XCTAssertEqual(eq.bandGainsDB[1], -12.0)

        let flatState = AudioProcessingState()
        XCTAssertEqual(AudioFilterGraphBuilder.buildLavfiGraph(for: flatState), "")

        let activeState = AudioProcessingState(
            equalizer: AudioEqualizerState(isEnabled: true, preampDB: 1.5, bandGainsDB: [-3, 0, 0, 0, 0, 3, 4, 0, 0, 0]),
            speechClarity: .moderate,
            isVolumeNormalizationEnabled: true,
            noiseReduction: .light,
            channelMode: .mono
        )
        let graph = AudioFilterGraphBuilder.buildLavfiGraph(for: activeState)
        XCTAssertTrue(graph.hasPrefix("lavfi=["))
        XCTAssertTrue(graph.contains("afftdn=nr=6"))
        XCTAssertTrue(graph.contains("highpass=f=95"))
        XCTAssertTrue(graph.contains("acompressor="))
        XCTAssertTrue(graph.contains("equalizer=f=1000"))
        XCTAssertTrue(graph.contains("dynaudnorm="))
        XCTAssertTrue(graph.contains("alimiter="))
        XCTAssertEqual(AudioPreset.builtInPresets.count, 4)

        // Audio device JSON parser deduplicates CoreAudio vs AVFoundation
        let sampleJSON = """
        [
          {"name":"auto","description":"Autoselect device"},
          {"name":"coreaudio/BuiltInSpeakerDevice","description":"MacBook Air Speakers"},
          {"name":"avfoundation/BuiltInSpeakerDevice","description":"MacBook Air Speakers"}
        ]
        """
        let parsedDevices = AudioOutputDevice.parseMpvDeviceListJSON(sampleJSON)
        XCTAssertEqual(parsedDevices.map(\.id), ["auto", "avfoundation/BuiltInSpeakerDevice"])
    }

    func testPhase5DatabaseMigrationFromV4AndVideoAudioPersistence() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("mvp-p5-mig-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let dbURL = tmpDir.appendingPathComponent("upgrade_v5.sqlite")

        do {
            let v4 = try AppDatabase.openOnDisk(at: dbURL, migrateUpTo: "v4_phase4_subtitle_studio")
            XCTAssertEqual(try v4.schemaVersionCount(), 4)
            try v4.saveTrackPreference(MediaTrackPreference(mediaKey: "file:///tmp/vid.mp4", subtitleDelay: 0.25))
            try v4.saveVideoSubtitleStyle(mediaKey: "file:///tmp/vid.mp4", presetID: "builtin.arabic_lecture", style: SubtitleStyle(fontSize: 54), secondaryVerticalPos: 10)
        }

        let v5 = try AppDatabase.openOnDisk(at: dbURL)
        XCTAssertGreaterThanOrEqual(try v5.schemaVersionCount(), 6)
        XCTAssertEqual(try v5.fetchTrackPreference(mediaKey: "file:///tmp/vid.mp4")?.subtitleDelay, 0.25)
        XCTAssertEqual(try v5.fetchVideoSubtitleStyle(mediaKey: "file:///tmp/vid.mp4")?.style.fontSize, 54)

        XCTAssertEqual(try v5.fetchVideoPresets().filter(\.isBuiltIn).count, 5)
        XCTAssertEqual(try v5.fetchAudioPresets().filter(\.isBuiltIn).count, 4)

        // Built-in presets cannot be deleted
        try v5.deleteCustomVideoPreset(id: "builtin.video.standard")
        try v5.deleteCustomAudioPreset(id: "builtin.audio.standard")
        XCTAssertTrue(try v5.fetchVideoPresets().contains { $0.id == "builtin.video.standard" })
        XCTAssertTrue(try v5.fetchAudioPresets().contains { $0.id == "builtin.audio.standard" })

        // Custom preset CRUD + per-video persistence
        let customV = VideoPreset(name: "Nephro Slides", isBuiltIn: false, state: VideoStudioState(adjustments: VideoAdjustmentState(contrast: 15, sharpen: 0.4)))
        try v5.saveCustomVideoPreset(customV)
        try v5.renameCustomVideoPreset(id: customV.id, newName: "Nephro Slides Pro")
        XCTAssertTrue(try v5.fetchVideoPresets().contains { $0.id == customV.id && $0.name == "Nephro Slides Pro" })

        try v5.saveVideoStudioPreference(mediaKey: "file:///tmp/vid.mp4", presetID: customV.id, state: customV.state)
        XCTAssertEqual(try v5.fetchVideoStudioPreference(mediaKey: "file:///tmp/vid.mp4")?.state.adjustments.contrast, 15)

        try v5.saveZoomPersistencePolicy(.perVideo)
        XCTAssertEqual(try v5.loadZoomPersistencePolicy(), .perVideo)

        let customA = AudioPreset(name: "Quiet Voice", isBuiltIn: false, state: AudioProcessingState(speechClarity: .strong, isVolumeNormalizationEnabled: true))
        try v5.saveCustomAudioPreset(customA)
        try v5.saveAudioStudioPreference(mediaKey: "file:///tmp/vid.mp4", presetID: customA.id, state: customA.state)
        XCTAssertEqual(try v5.fetchAudioStudioPreference(mediaKey: "file:///tmp/vid.mp4")?.state.speechClarity, .strong)
        XCTAssertTrue(try v5.fetchAudioStudioPreference(mediaKey: "file:///tmp/vid.mp4")?.state.isVolumeNormalizationEnabled == true)
    }
}
