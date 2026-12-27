import Foundation
import Testing

@testable import SimpleCapture

/// docs/PLAN.md M6.3 / M6.4: the export sheet's choices, the settings JSON it sends, the
/// estimate wording, presets, the free-space rule, the scene rule of D.6 and the end states.
@MainActor
@Suite(.serialized)
struct ExportSheetModelTests {
    // MARK: Whitelist and settings

    @Test func onlyTheG2FormatsAreOffered() {
        #expect(ExportChoices.formats == [.mp4, .mov, .gif])
        #expect(ExportChoices.videoCodecs == [.h264, .hevc])
        var allowed: [String] = []
        for f in ExportFormat.allCases {
            for v in VideoCodec.allCases {
                for a in AudioCodec.allCases {
                    var s = ExportSettings.forFormat(f)
                    s.video = v
                    s.audio = a
                    if ExportChoices.isAllowed(s) { allowed.append("\(f)/\(v)/\(a)") }
                }
            }
        }
        #expect(
            allowed.sorted() == [
                "gif/gif/none", "mov/h264/aac", "mov/h264/none", "mov/hevc/aac", "mov/hevc/none",
                "mp4/h264/aac", "mp4/h264/none", "mp4/hevc/aac", "mp4/hevc/none",
            ], "MP4 and MOV may leave the sound out (ADR-063)")
    }

    @Test func everySettingTheSheetCanMakeIsInTheWhitelist() {
        var inputs = ExportFormat.allCases.map { ExportSettings.forFormat($0) }
        var odd = ExportSettings.forFormat(.mp4)
        odd.video = .av1
        odd.audio = .opus
        odd.fps = 48
        odd.quality = .custom(crf: 23, kbps: nil)
        inputs.append(odd)
        for s in inputs {
            #expect(ExportChoices.isAllowed(ExportChoices.phoneSettings(s)), "\(s)")
        }
        let fixed = ExportChoices.phoneSettings(odd)
        #expect(fixed.video == .h264)
        #expect(fixed.audio == .aac)
        #expect(fixed.fps == 30)
        #expect(fixed.quality == .custom(crf: nil, kbps: 8000))
    }

    @Test func movStartsAsH264AndGifUsesThePaletteWriter() {
        let mov = ExportChoices.defaults(for: .mov)
        #expect(mov.video == .h264)
        #expect(mov.audio == .aac)
        let gif = ExportChoices.defaults(for: .gif)
        #expect(gif.gif.mode == .palette)
        #expect(gif.size == .long(960))
        #expect(gif.fps == 15)
        let webm = ExportChoices.phoneSettings(ExportSettings.forFormat(.webm))
        #expect(webm.format == .mp4)
    }

    @Test func settingsJSONFollowsTheChoices() async throws {
        let backend = FakeExportBackend()
        let model = makeModel(backend)
        await model.load()
        model.setFormat(.mov)
        model.settings.video = .hevc
        model.setQualityTier(.targetSize)
        model.setSizeKey("class:720")
        model.settings.fps = 24
        model.settingsChanged()
        let json = try EngineJSON.encode(model.settings)
        let tree = try MirrorCheck.tree(json)
        let want = try MirrorCheck.tree(
            """
            {"audio":"aac","audio_kbps":null,"encoder":"best","format":"mov","fps":24,
             "gif":{"colors":256,"dither":true,"lossy":100,"mode":"palette","motion_quality":80,"quality":80,
                    "repeat":{"kind":"forever"}},
             "name":"{title}","out_dir":null,"quality":{"mb":25,"tier":"target_size"},"separate":false,
             "size":{"kind":"class","value":720},"upscale":false,"video":"hevc"}
            """)
        #expect(MirrorCheck.difference(want, tree) == nil, "\(json)")
    }

    @Test func gifChoicesBecomeGifSettings() async throws {
        let backend = FakeExportBackend()
        let model = makeModel(backend)
        await model.load()
        model.setFormat(.gif)
        model.settings.gif.repeat_ = .times(4)
        model.settings.fps = 10
        model.settingsChanged()
        #expect(model.settings.video == .gif)
        #expect(model.settings.audio == .none)
        #expect(model.qualityTiersAreHidden)
        let json = try MirrorCheck.tree(try EngineJSON.encode(model.settings))
        guard case .object(let o) = json, case .object(let gif)? = o["gif"] else {
            Issue.record("not an object")
            return
        }
        #expect(o["format"] == .string("gif"))
        #expect(o["fps"] == .int(10))
        #expect(gif["mode"] == .string("palette"))
        #expect(gif["repeat"] == .object(["kind": .string("times"), "times": .int(4)]))
        #expect(ExportChoices.gifRepeat(model.settings.gif.repeat_) == .times(4))
    }

    @Test func frameRatesStopAtTheRecordingRate() {
        #expect(ExportChoices.fpsChoices(format: .mp4, recordingFPS: 30) == [15, 24, 25, 30])
        #expect(ExportChoices.fpsChoices(format: .mov, recordingFPS: 60) == [15, 24, 25, 30, 50, 60])
        #expect(ExportChoices.fpsChoices(format: .gif, recordingFPS: 30) == [5, 8, 10, 12, 15, 20, 25, 30])
        #expect(ExportChoices.effectiveFPS(60, format: .mp4, recordingFPS: 30) == 30)
        #expect(ExportChoices.effectiveFPS(50, format: .gif, recordingFPS: 24) == 20)
    }

    @Test func sizeMenuMatchesTheDesktop() {
        let video = ExportChoices.sizeOptions(format: .mp4, reference: SizePx(w: 1280, h: 720))
        #expect(
            video.map(\.key) == [
                "original", "class:2160", "class:1440", "class:1080", "class:720", "class:480", "custom",
            ])
        #expect(video[0].label == "Original (1280 × 720)")
        let gif = ExportChoices.sizeOptions(format: .gif, reference: nil)
        #expect(
            gif.map(\.key) == [
                "original", "long:960", "class:1080", "class:720", "class:480", "class:360", "class:240",
                "custom",
            ])
        let vertical = ExportChoices.sizeOptions(format: .mp4, reference: nil, current: .long(1920))
        #expect(vertical.map(\.key).suffix(2) == ["long:1920", "custom"])
        #expect(vertical.first { $0.key == "long:1920" }?.label == "Long side 1920")
        #expect(
            ExportChoices.sizeOptions(format: .gif, reference: nil, current: .long(960)).count == gif.count)
        #expect(ExportChoices.size(forKey: "class:1080", customWidth: 0) == .sizeClass(1080))
        #expect(ExportChoices.size(forKey: "custom", customWidth: 640) == .width(640))
    }

    @Test func customSizeKeepsTheAspectRatio() async {
        let model = makeModel(FakeExportBackend())
        await model.load()
        model.setSizeKey("custom")
        model.setCustomWidth(640)
        #expect(model.customHeight == 360)
        #expect(model.settings.size == .width(640))
        model.setCustomHeight(180)
        #expect(model.customWidth == 320)
        #expect(model.settings.size == .height(180))
    }

    // MARK: Estimate and wording

    @Test func estimateWordingMatchesTheDesktop() throws {
        #expect(ExportChoices.formatBytes(999) == "999 B")
        #expect(ExportChoices.formatBytes(1_500) == "1.5 KB")
        #expect(ExportChoices.formatBytes(41_340) == "41 KB")
        #expect(ExportChoices.formatBytes(148_824) == "149 KB")
        #expect(ExportChoices.formatBytes(2_340_000_000) == "2.3 GB")
        #expect(ExportChoices.formatSeconds(0.013) == "1 s")
        #expect(ExportChoices.formatSeconds(42.4) == "42 s")
        #expect(ExportChoices.formatSeconds(150) == "3 min")
        let e = try fixtureEstimate()
        #expect(ExportChoices.estimateLine(e) == "320 × 180 · 30 fps · about 40 KB–145 KB · about 1 s")
        #expect(ExportChoices.estimateSpoken(e).contains("320 by 180 pixels"))
    }

    @Test func progressWordingMatchesTheDesktop() {
        #expect(
            ExportChoices.progressLine(fraction: 0.454, etaSeconds: 2.2, finishing: false)
                == "Exporting 45% · about 3 s left")
        #expect(
            ExportChoices.progressLine(fraction: 0.1, etaSeconds: nil, finishing: false) == "Exporting 10%")
        #expect(ExportChoices.progressLine(fraction: 1, etaSeconds: nil, finishing: true) == "Finishing…")
    }

    @Test func estimateFollowsTheSettingsAndStaleRepliesAreDropped() async throws {
        let backend = FakeExportBackend()
        let model = makeModel(backend)
        await model.load()
        #expect(model.estimateIsCurrent)
        #expect(model.canStart)
        model.settings.fps = 24
        #expect(!model.estimateIsCurrent)
        #expect(!model.canStart)
        await model.refreshEstimate()
        #expect(model.estimateIsCurrent)
        #expect(backend.estimated.last?.fps == 24)
        backend.estimateError = "no project is open in the editor"
        model.settings.fps = 25
        await model.refreshEstimate()
        #expect(model.estimate == nil)
        #expect(model.estimateError == "no project is open in the editor")
        #expect(!model.canStart)
    }

    /// Desktop ADR-112: the whole video unless the marked part is chosen.
    @Test func onlyTheMarkedPartIsEstimatedAndExportedWhenChosen() async throws {
        let backend = FakeExportBackend()
        let part = TimeSpanNs(1_000_000_000, 2_000_000_000)
        let model = makeModel(backend, range: part)
        await model.load()
        #expect(backend.estimatedRange == nil)
        model.onlyRange = true
        #expect(!model.canStart, "the estimate is for the whole video")
        await model.refreshEstimate()
        #expect(model.canStart)
        #expect(backend.estimatedRange == part)
        await model.start()
        #expect(backend.startedRange == part)
    }

    @Test func h264OverFourKIsBlocked() throws {
        var e = try fixtureEstimate()
        e.canvas = SizePx(w: 5120, h: 2880)
        var s = ExportChoices.defaults(for: .mp4)
        #expect(ExportChoices.blocker(s, estimate: e) != nil)
        s.video = .hevc
        #expect(ExportChoices.blocker(s, estimate: e) == nil)
    }

    @Test func audioBitrateFollowsTheDesktopTiers() {
        var s = ExportChoices.defaults(for: .mp4)
        #expect(ExportChoices.audioBitrate(s, durationNs: 60_000_000_000) == 160_000)
        s.quality = .small
        #expect(ExportChoices.audioBitrate(s, durationNs: 60_000_000_000) == 128_000)
        s.quality = .high
        #expect(ExportChoices.audioBitrate(s, durationNs: 60_000_000_000) == 256_000)
        s.audio_kbps = 192
        #expect(ExportChoices.audioBitrate(s, durationNs: 60_000_000_000) == 192_000)
        s.audio_kbps = nil
        s.quality = .targetSize(mb: 18)
        #expect(ExportChoices.audioBitrate(s, durationNs: 60_000_000_000) == 128_000)
        s.quality = .targetSize(mb: 1)
        #expect(ExportChoices.audioBitrate(s, durationNs: 60_000_000_000) == 64_000)
    }

    @Test func aPlaceSetsWhatItTakes() async throws {
        let backend = FakeExportBackend()
        let real = try EditorFixtures.decode(ExportOptions.self, "editor-export-options.json")
        backend.options.places = real.places
        backend.options.recording_fps = 60
        let model = makeModel(backend)
        await model.load()
        #expect(model.places.map(\.id) == ["tiktok", "reels", "shorts", "youtube", "email", "slack", "gif"])
        #expect(model.place == nil && model.ownFrame == nil)
        model.settings.name = "Mine"
        model.settings.cover_file = true
        for place in model.places {
            model.use(place)
            #expect(model.place?.id == place.id)
            #expect(ExportChoices.isAllowed(model.settings))
            #expect(model.settings.name == "Mine" && model.settings.cover_file)
            #expect(
                model.settings.size == place.settings.size && model.settings.quality == place.settings.quality
            )
        }
        let tiktok = try #require(model.places.first)
        model.use(tiktok)
        #expect(model.settings.frame == .r9x16 && model.settings.fps == 60 && model.settings.upscale)
        #expect(model.ownFrame == .r9x16, "the project is 16:9")
        #expect(model.sizeOptions.first?.label == "Original", "that size is the project's")
        model.setSizeKey("custom")
        model.setCustomWidth(720)
        #expect(model.customHeight == 1280)
        backend.options.ratio = [9, 16]
        await model.reloadOptions()
        #expect(model.ownFrame == nil, "the project has the shape now")
        model.use(nil)
        #expect(model.place == nil && model.settings.frame == nil && model.settings.size == .width(720))
    }

    @Test func aFrameHasAListedShapeOrNone() {
        #expect(ExportChoices.aspect(ofRatio: [1080, 1920]) == .r9x16)
        #expect(ExportChoices.aspect(ofRatio: [16, 9]) == .r16x9)
        #expect(
            ExportChoices.aspect(ofRatio: [1366, 1024]) == nil, "an original shape that is no listed one")
    }

    @Test func outputFileNameComesFromThePlan() {
        #expect(
            ExportChoices.outputFileName(estimateFile: "/var/x/Documents/My Demo 2026.mp4", format: .mp4)
                == "My Demo 2026.mp4")
        #expect(ExportChoices.outputFileName(estimateFile: "/a/b/Clip.mov", format: .gif) == "Clip.gif")
        #expect(ExportChoices.outputFileName(estimateFile: nil, format: .mov) == "Export.mov")
    }

    // MARK: Per-format memory and presets (M6.4)

    @Test func opensWithTheLastFormatAsItWasUsed() async {
        let backend = FakeExportBackend()
        var mov = ExportChoices.defaults(for: .mov)
        mov.video = .hevc
        mov.quality = .high
        backend.options.store = ExportStore(last_format: .mov, per_format: ["mov": mov], presets: [])
        let model = makeModel(backend)
        await model.load()
        #expect(model.settings.format == .mov)
        #expect(model.settings.video == .hevc)
        #expect(model.settings.quality == .high)
        model.setFormat(.mp4)
        #expect(model.settings == ExportChoices.defaults(for: .mp4))
        model.setFormat(.mov)
        #expect(model.settings.video == .hevc)
    }

    @Test func presetsSaveApplyAndDelete() async {
        let backend = FakeExportBackend()
        let model = makeModel(backend)
        await model.load()
        model.setFormat(.gif)
        model.settings.fps = 10
        model.presetName = "  Docs GIF  "
        await model.savePreset()
        #expect(backend.saved.map(\.name) == ["Docs GIF"])
        #expect(backend.saved.first?.settings.fps == 10)
        #expect(model.presets.map(\.name) == ["Docs GIF"])
        #expect(model.presetName.isEmpty)

        model.setFormat(.mp4)
        model.applyPreset(named: "Docs GIF")
        #expect(model.settings.format == .gif)
        #expect(model.settings.fps == 10)

        await model.deletePreset(named: "Docs GIF")
        #expect(backend.deleted == ["Docs GIF"])
        #expect(model.presets.isEmpty)
    }

    @Test func aPresetFromAnotherFormatIsBroughtIntoTheWhitelist() async {
        let backend = FakeExportBackend()
        backend.options.store.presets = [NamedSettings(name: "Old", settings: ExportSettings.forFormat(.mov))]
        let model = makeModel(backend)
        await model.load()
        model.applyPreset(named: "Old")
        #expect(model.settings.format == .mov)
        #expect(ExportChoices.isAllowed(model.settings))
    }

    // MARK: Exporting

    @Test func refusesToStartUnder500MBAndSaysHowMuch() async {
        let backend = FakeExportBackend()
        let model = makeModel(backend, free: 100_000_000)
        await model.load()
        await model.start()
        #expect(backend.started.isEmpty)
        #expect(model.phase == .choosing)
        let notice = model.notice ?? ""
        #expect(notice.contains("Free up"))
        #expect(notice.contains("MB"))
    }

    @Test func theRealFreeSpaceProbeWorksBeforeTheExportsFolderExists() async throws {
        let backend = FakeExportBackend()
        let writers = FakeWriterFactory()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(
            "sheet-fresh-\(UUID().uuidString)/exports", isDirectory: true)
        var services = ExportSheetModel.Services(exportsDir: dir)
        services.makeWriter = { _, url, loop, audio, progress, completion in
            writers.make(
                url: url, loop: loop, audioBitrate: audio, progress: progress, completion: completion)
        }
        services.estimateDelay = .milliseconds(1)
        let model = ExportSheetModel(backend: backend, services: services)
        await model.load()
        await model.start()
        #expect(model.notice == nil)
        #expect(model.phase == .exporting)
        #expect(backend.started.count == 1)
        await model.close()
        try? FileManager.default.removeItem(at: dir.deletingLastPathComponent())
    }

    @Test func exportRunsTheWriterAndSavesToTheFolder() async throws {
        let backend = FakeExportBackend()
        let writers = FakeWriterFactory()
        let idle = IdleLog()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sheet-\(UUID().uuidString)")
        let model = makeModel(backend, writers: writers, idle: idle, destination: .folder(dir))
        await model.load()
        await model.start()
        #expect(model.phase == .exporting)
        #expect(idle.values == [true])
        let started = try #require(backend.started.first)
        #expect(started.settings == model.settings)
        #expect(started.url.lastPathComponent == "export.mp4")
        let w = try #require(writers.last)
        #expect(w.started)
        #expect(w.audioBitrate == 160_000)
        #expect(w.loop == .forever)

        w.progress(ExportWriteProgress(framesDone: 45, framesTotal: 90, restarts: 0))
        #expect(await until { model.fraction == 0.5 })
        #expect(model.progressLine.hasPrefix("Exporting 50%"))

        try Data("x".utf8).write(to: started.url)
        w.completion(.success(started.url))
        #expect(await until { model.phase == .finished("Saved to export.mp4") })
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("export.mp4").path))
        #expect(idle.values == [true, false])
        try? FileManager.default.removeItem(at: dir)
    }

    @Test func theMacDestinationKeepsTheExportUnderAFreeName() async throws {
        let backend = FakeExportBackend()
        let writers = FakeWriterFactory()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("kept-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: dir.appendingPathComponent("export.mp4"))
        let model = makeModel(backend, writers: writers, destination: .mac(dir))
        await model.load()
        await model.start()
        let w = try #require(writers.last)
        let url = try #require(backend.started.first?.url)
        try Data("new".utf8).write(to: url)
        w.completion(.success(url))
        #expect(await until { if case .finished = model.phase { true } else { false } })
        if case .finished(let text) = model.phase {
            #expect(text.contains("export 2.mp4") && text.contains("Mac"), "\(text)")
        }
        let kept = ExportsFolder(url: dir).items().map(\.name).sorted()
        #expect(kept == ["export 2.mp4", "export.mp4"])
        #expect(!FileManager.default.fileExists(atPath: url.path), "moved, not copied")
        try? FileManager.default.removeItem(at: dir)
    }

    @Test func photosDestinationSaysSavedToPhotos() async throws {
        let backend = FakeExportBackend()
        let writers = FakeWriterFactory()
        let saved = URLLog()
        let model = makeModel(backend, writers: writers, photos: saved)
        await model.load()
        await model.start()
        let w = try #require(writers.last)
        let url = try #require(backend.started.first?.url)
        try Data("x".utf8).write(to: url)
        w.completion(.success(url))
        #expect(await until { model.phase == .finished("Saved to Photos") })
        #expect(saved.urls == [url])
        #expect(model.shareURLs == [url], "Share is offered with the exported file")
        #expect(model.keptURL == nil, "Copy is only for a file that stays")
        #expect(FileManager.default.fileExists(atPath: url.path))
        await model.close()
        #expect(!FileManager.default.fileExists(atPath: url.path), "the temporary file is deleted")
    }

    /// The cover made with the video goes where the video goes, except to Exports.
    @Test func theCoverIsSavedBesideTheVideo() async throws {
        let backend = FakeExportBackend()
        let writers = FakeWriterFactory()
        let saved = URLLog()
        let model = makeModel(backend, writers: writers, photos: saved)
        await model.load()
        model.settings.cover_file = true
        await model.refreshEstimate()
        let cover = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).jpg")
        try Data("c".utf8).write(to: cover)
        backend.coverFile = cover
        await model.start()
        let sent = try #require(backend.started.first)
        #expect(sent.settings.cover_file)
        try Data("x".utf8).write(to: sent.url)
        writers.last?.completion(.success(sent.url))
        #expect(await until { model.phase == .finished("Saved to Photos") })
        #expect(saved.urls == [sent.url, cover] && model.shareURLs == [sent.url, cover])
        await model.close()
        #expect(!FileManager.default.fileExists(atPath: cover.path))
        model.destination = .mac(FileManager.default.temporaryDirectory)
        #expect(!model.canSaveCover)
    }

    @Test func aPhotosRefusalKeepsTheFileForFiles() async throws {
        let backend = FakeExportBackend()
        let writers = FakeWriterFactory()
        let model = makeModel(backend, writers: writers, photosFail: true)
        await model.load()
        await model.start()
        let w = try #require(writers.last)
        let url = try #require(backend.started.first?.url)
        try Data("x".utf8).write(to: url)
        w.completion(.success(url))
        #expect(await until { model.phase == .awaitingFiles(url) })
        #expect(FileManager.default.fileExists(atPath: url.path), "the export is kept")
        #expect(model.notice?.contains("You can change this in Settings") == true)
        #expect(model.notice?.hasSuffix("You can save the export to Files instead.") == true)
        model.filesFinished(.saved(url))
        #expect(model.phase == .finished("Saved to Files"))
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func filesDestinationWaitsForThePicker() async throws {
        let backend = FakeExportBackend()
        let writers = FakeWriterFactory()
        let model = makeModel(backend, writers: writers, destination: .files)
        await model.load()
        await model.start()
        let url = try #require(backend.started.first?.url)
        try Data("x".utf8).write(to: url)
        try #require(writers.last).completion(.success(url))
        #expect(await until { model.phase == .awaitingFiles(url) })
        model.filesFinished(.cancelled)
        #expect(model.phase == .awaitingFiles(url))
        #expect(model.notice != nil)
        model.filesFinished(.saved(URL(fileURLWithPath: "/elsewhere/export.mp4")))
        #expect(model.phase == .finished("Saved to Files"))
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    /// Desktop ADR-125: a folder of files goes to Files, whatever the destination says.
    @Test func separateFilesGoToFilesAsAFolder() async throws {
        let backend = FakeExportBackend()
        let model = makeModel(backend)
        await model.load()
        model.destination = .photos
        model.settings.separate = true
        #expect(model.target == .files)
        await model.refreshEstimate()
        await model.start()
        let source = try #require(backend.separateSource)
        #expect(await until { model.phase == .awaitingFiles(source.folder) })
        #expect(try FileManager.default.contentsOfDirectory(atPath: source.folder.path).count == 3)
        model.filesFinished(.saved(source.folder))
        #expect(model.phase == .finished("Saved to Files"))
        #expect(!FileManager.default.fileExists(atPath: source.folder.path))

        model.settings.separate = false
        #expect(model.target == .photos)
        model.settings.separate = true
        model.setFormat(.gif)
        #expect(!model.separate && !model.settings.separate)
    }

    @Test func aWriterFailureIsReported() async throws {
        let backend = FakeExportBackend()
        let writers = FakeWriterFactory()
        let model = makeModel(backend, writers: writers)
        await model.load()
        await model.start()
        try #require(writers.last).completion(.failure(.writer("disk full")))
        #expect(
            await until {
                model.phase == .failed("Export failed: The export could not be written: disk full")
            })
        model.tryAgain()
        #expect(model.phase == .choosing)
    }

    @Test func anEngineRefusalIsReported() async {
        let backend = FakeExportBackend()
        backend.startError = "this device cannot export Webm"
        let idle = IdleLog()
        let model = makeModel(backend, idle: idle)
        await model.load()
        await model.start()
        #expect(model.phase == .failed("Export failed: this device cannot export Webm"))
        #expect(idle.values == [true, false])
    }

    @Test func cancelReturnsToTheChoices() async throws {
        let backend = FakeExportBackend()
        let writers = FakeWriterFactory()
        let model = makeModel(backend, writers: writers)
        await model.load()
        await model.start()
        let w = try #require(writers.last)
        model.cancel()
        #expect(w.cancelled)
        w.completion(.failure(.cancelled))
        #expect(await until { model.phase == .choosing })
        #expect(model.notice == "Export cancelled.")
    }

    @Test func sceneResignStopsPullingAndActiveResumes() async throws {
        let backend = FakeExportBackend()
        let writers = FakeWriterFactory()
        let model = makeModel(backend, writers: writers)
        await model.load()
        await model.start()
        let w = try #require(writers.last)
        model.sceneActiveChanged(false)
        #expect(w.pauses == 1)
        model.sceneActiveChanged(false)
        #expect(w.pauses == 1)
        model.sceneActiveChanged(true)
        #expect(w.resumes == 1)
    }

    @Test func anExportStartedWhileInactiveStartsPaused() async throws {
        let backend = FakeExportBackend()
        let writers = FakeWriterFactory()
        let model = makeModel(backend, writers: writers)
        await model.load()
        model.sceneActiveChanged(false)
        await model.start()
        let w = try #require(writers.last)
        #expect(w.started)
        #expect(w.pauses == 1)
    }

    @Test func aRestartIsShown() async throws {
        let backend = FakeExportBackend()
        let writers = FakeWriterFactory()
        let model = makeModel(backend, writers: writers)
        await model.load()
        await model.start()
        let w = try #require(writers.last)
        w.progress(ExportWriteProgress(framesDone: 1, framesTotal: 90, restarts: 1))
        #expect(await until { model.restarts == 1 })
        #expect(model.fraction < 0.02)
    }

    @Test func closeCancelsAndClosesTheSession() async throws {
        let backend = FakeExportBackend()
        let writers = FakeWriterFactory()
        let idle = IdleLog()
        let model = makeModel(backend, writers: writers, idle: idle)
        await model.load()
        await model.start()
        await model.close()
        #expect(try #require(writers.last).cancelled)
        #expect(backend.closed == 1)
        #expect(idle.values.last == false)
    }

    @Test func gifExportPassesTheLoop() async throws {
        let backend = FakeExportBackend()
        let writers = FakeWriterFactory()
        let model = makeModel(backend, writers: writers)
        await model.load()
        model.setFormat(.gif)
        model.settings.gif.repeat_ = .once
        await model.refreshEstimate()
        await model.start()
        #expect(try #require(writers.last).loop == .once)
        #expect(backend.started.first?.url.pathExtension == "gif")
    }

    // MARK: Helpers

    private func makeModel(
        _ backend: FakeExportBackend, writers: FakeWriterFactory = FakeWriterFactory(),
        idle: IdleLog = IdleLog(),
        photos: URLLog = URLLog(), photosFail: Bool = false, free: Int64 = 50_000_000_000,
        destination: ExportDestination = .photos, range: TimeSpanNs? = nil
    ) -> ExportSheetModel {
        var services = ExportSheetModel.Services(
            exportsDir: FileManager.default.temporaryDirectory.appendingPathComponent(
                "sheet-exports-\(UUID().uuidString)"))
        services.freeBytes = { _ in free }
        services.saveToPhotos = { url in
            if photosFail { throw PhotosExportDestination.Failure.denied }
            photos.urls.append(url)
        }
        services.makeWriter = { source, url, loop, audio, progress, completion in
            writers.make(
                url: url, loop: loop, audioBitrate: audio, progress: progress, completion: completion)
        }
        services.setIdleTimerDisabled = { idle.values.append($0) }
        services.estimateDelay = .milliseconds(1)
        return ExportSheetModel(backend: backend, services: services, destination: destination, range: range)
    }

    private func fixtureEstimate() throws -> ExportEstimate {
        let bundle = Bundle(for: MirrorBundleToken.self)
        let dir = try #require(bundle.url(forResource: "fixtures", withExtension: nil))
        let data = try Data(contentsOf: dir.appendingPathComponent("editor-export-estimate.json"))
        return try EngineJSON.decode(ExportEstimate.self, from: data)
    }

    private func until(_ condition: @MainActor () -> Bool) async -> Bool {
        for _ in 0..<4000 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return condition()
    }
}

extension ExportSheetModel {
    fileprivate var qualityTiersAreHidden: Bool {
        ExportChoices.qualityTiers(format: settings.format).isEmpty
    }
}

@MainActor
final class IdleLog {
    var values: [Bool] = []
}

@MainActor
final class URLLog {
    var urls: [URL] = []
}

/// Stands in for the engine: options from the fixture shape, an estimate that echoes the
/// settings, and a record of every call.
@MainActor
final class FakeExportBackend: ExportBackend {
    var options = ExportOptions(
        store: ExportStore(),
        available: ExportAvailability(
            video: ["h264": EncoderAvailability(best: true, fast: true)], gifski: false),
        recording_fps: 30, reference: SizePx(w: 1280, h: 720), ratio: [16, 9], default_dir: nil)
    var coverFile: URL?
    var estimateError: String?
    var startError: String?
    var estimated: [ExportSettings] = []
    var started: [(settings: ExportSettings, url: URL)] = []
    var estimatedRange: TimeSpanNs?
    var startedRange: TimeSpanNs?
    var saved: [NamedSettings] = []
    var deleted: [String] = []
    var closed = 0

    struct Failure: LocalizedError {
        let text: String
        var errorDescription: String? { text }
    }

    func loadOptions() async throws -> ExportOptions { options }

    func estimate(_ settings: ExportSettings, range: TimeSpanNs?) async throws -> ExportEstimate {
        estimated.append(settings)
        estimatedRange = range
        if let estimateError { throw Failure(text: estimateError) }
        let ext = settings.format == .gif ? "gif" : settings.format.rawValue
        return ExportEstimate(
            canvas: SizePx(w: 1280, h: 720), fps: settings.fps, frames: 90, duration_ns: 3_000_000_000,
            file: "/var/Documents/export.\(ext)", bytes_low: 1_000_000, bytes_high: 3_000_000, seconds: 2,
            audio: true, less_compatible: nil, too_large_for_fast: false)
    }

    func savePreset(name: String, settings: ExportSettings) async throws -> ExportStore {
        saved.append(NamedSettings(name: name, settings: settings))
        options.store.presets.removeAll { $0.name == name }
        options.store.presets.append(NamedSettings(name: name, settings: settings))
        return options.store
    }

    func deletePreset(name: String) async throws -> ExportStore {
        deleted.append(name)
        options.store.presets.removeAll { $0.name == name }
        return options.store
    }

    func startExport(_ settings: ExportSettings, range: TimeSpanNs?, outURL: URL) async throws
        -> any ExportFrameSource
    {
        startedRange = range
        if let startError { throw Failure(text: startError) }
        started.append((settings, outURL))
        let source = SyntheticFrameSource.video(
            width: 64, height: 36, fps: 30, frames: 3, codec: "h264", container: "mp4")
        source.coverURL = coverFile
        return source
    }

    func cover() async throws -> URL { throw Failure(text: "none") }

    var separateSource: FakeSeparateSource?
    func startSeparateExport(_ settings: ExportSettings, range: TimeSpanNs?, outDir: URL) async throws
        -> any SeparateExportSource
    {
        startedRange = range
        if let startError { throw Failure(text: startError) }
        let source = try FakeSeparateSource(in: outDir)
        started.append((settings, source.folder))
        separateSource = source
        return source
    }

    func close() async { closed += 1 }
}

/// Records how the model drives its writer; the test completes it by hand.
@MainActor
final class FakeWriterFactory {
    private(set) var writers: [FakeExportWriter] = []
    var last: FakeExportWriter? { writers.last }

    func make(
        url: URL, loop: GifRepeat, audioBitrate: Int,
        progress: @escaping @Sendable (ExportWriteProgress) -> Void,
        completion: @escaping @Sendable (Result<URL, ExportWriterError>) -> Void
    ) -> any ExportWriting {
        let w = FakeExportWriter(
            outputURL: url, loop: loop, audioBitrate: audioBitrate, progress: progress, completion: completion
        )
        writers.append(w)
        return w
    }
}

final class FakeExportWriter: ExportWriting, @unchecked Sendable {
    let outputURL: URL
    let loop: GifRepeat
    let audioBitrate: Int
    let progress: @Sendable (ExportWriteProgress) -> Void
    let completion: @Sendable (Result<URL, ExportWriterError>) -> Void
    private let lock = NSLock()
    private var counts = (started: false, pauses: 0, resumes: 0, cancelled: false)

    init(
        outputURL: URL, loop: GifRepeat, audioBitrate: Int,
        progress: @escaping @Sendable (ExportWriteProgress) -> Void,
        completion: @escaping @Sendable (Result<URL, ExportWriterError>) -> Void
    ) {
        self.outputURL = outputURL
        self.loop = loop
        self.audioBitrate = audioBitrate
        self.progress = progress
        self.completion = completion
    }

    var started: Bool { lock.withLock { counts.started } }
    var pauses: Int { lock.withLock { counts.pauses } }
    var resumes: Int { lock.withLock { counts.resumes } }
    var cancelled: Bool { lock.withLock { counts.cancelled } }

    func start() { lock.withLock { counts.started = true } }
    func pause() { lock.withLock { counts.pauses += 1 } }
    func resume() { lock.withLock { counts.resumes += 1 } }
    func cancel() { lock.withLock { counts.cancelled = true } }
}
