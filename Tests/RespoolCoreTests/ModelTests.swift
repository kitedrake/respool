import XCTest
@testable import RespoolCore

final class ModelTests: XCTestCase {
    func testResolutionFitsInsideATurnedBoxAndNeverEnlarges() {
        XCTAssertTrue(Resolution.r1080.fit(width: 3840, height: 2160) == (1920, 1080))
        XCTAssertTrue(Resolution.r1080.fit(width: 3840, height: 1600) == (1920, 800))
        XCTAssertTrue(Resolution.r1080.fit(width: 1080, height: 1920) == (1080, 1920))
        XCTAssertTrue(Resolution.r720.fit(width: 1080, height: 1920) == (720, 1280))
        XCTAssertTrue(Resolution.r1080.fit(width: 1280, height: 720) == (1280, 720))
        XCTAssertTrue(Resolution.r720.fit(width: 1440, height: 1080) == (960, 720))
        XCTAssertTrue(Resolution.same.fit(width: 1919, height: 1081) == (1920, 1082))
    }

    func testFrameRateCapsDropFramesEvenly() {
        XCTAssertEqual(FrameRateCap.fps30.outputRate(for: 59.94)!, 29.97, accuracy: 0.001)
        XCTAssertEqual(FrameRateCap.fps30.outputRate(for: 50)!, 25, accuracy: 0.001)
        XCTAssertEqual(FrameRateCap.fps30.outputRate(for: 120)!, 30, accuracy: 0.001)
        XCTAssertNil(FrameRateCap.fps30.outputRate(for: 29.97))
        XCTAssertNil(FrameRateCap.fps60.outputRate(for: 60))
        XCTAssertEqual(FrameRateCap.fps15.outputRate(for: 60)!, 15, accuracy: 0.001)
        XCTAssertEqual(FrameRateCap.fps24.outputRate(for: 30)!, 24, accuracy: 0.001)
        XCTAssertEqual(Planner.rateText(30000.0 / 1001), "30000/1001")
        XCTAssertEqual(Planner.rateText(25), "25")
    }

    func testSavedSettingsSurviveUnknownValues() throws {
        var settings = ConversionSettings()
        settings.videoCodec = .av1
        settings.targetSizeMB = 16
        var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as! [String: Any]
        object["container"] = "avi"          // from a newer version
        object["somethingNew"] = true
        object.removeValue(forKey: "denoise")
        let decoded = ConversionSettings.decode(try JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(decoded.videoCodec, .av1)
        XCTAssertEqual(decoded.targetSizeMB, 16)
        XCTAssertEqual(decoded.container, .mp4)
        XCTAssertEqual(decoded.denoise, .off)
        XCTAssertEqual(ConversionSettings.decode(Data("nonsense".utf8)), ConversionSettings())
    }

    func testPresetsKeepWhereFilesGo() {
        var settings = ConversionSettings()
        settings.destination = .folder
        settings.folderPath = "/tmp/out"
        settings.simultaneous = 2
        let applied = settings.applying(preset: Preset.builtIn("gif")!.settings)
        XCTAssertEqual(applied.container, .gif)
        XCTAssertEqual(applied.folderPath, "/tmp/out")
        XCTAssertEqual(applied.simultaneous, 2)
        XCTAssertEqual(applied.presetValue(), Preset.builtIn("gif")!.settings)
        XCTAssertEqual(Set(Preset.builtIn.map(\.id)).count, Preset.builtIn.count, "preset IDs are unique")
        for (index, preset) in Preset.builtIn.enumerated() {
            XCTAssertFalse(Preset.builtIn[..<index].contains { $0.settings == preset.settings }, "\(preset.id) is the same as another preset")
        }
    }

    func testSavedPresetsDecode() throws {
        let preset = Preset(name: "Mine", settings: Preset.builtIn("messaging")!.settings)
        let decoded = Preset.decodeList(try JSONEncoder().encode([preset]))
        XCTAssertEqual(decoded, [preset])
    }

    func testProbeParsesFfprobeJSON() throws {
        let json = """
        {"streams":[
          {"index":0,"codec_name":"hevc","codec_type":"video","profile":"Main 10","width":3840,"height":2160,"pix_fmt":"yuv420p10le",
           "avg_frame_rate":"24000/1001","r_frame_rate":"24000/1001","sample_aspect_ratio":"1:1","color_transfer":"smpte2084",
           "color_primaries":"bt2020","field_order":"progressive","disposition":{"default":1,"attached_pic":0},
           "side_data_list":[{"side_data_type":"DOVI configuration record","dv_profile":8,"dv_bl_signal_compatibility_id":1}]},
          {"index":1,"codec_name":"truehd","codec_type":"audio","profile":"Dolby TrueHD + Dolby Atmos","channels":8,"channel_layout":"7.1",
           "sample_rate":"48000","disposition":{"default":1},"tags":{"language":"eng","title":"Atmos"}},
          {"index":2,"codec_name":"aac","codec_type":"audio","channels":2,"sample_rate":"48000","disposition":{"default":0,"comment":0},
           "tags":{"language":"eng","handler_name":"Commentary with the director"}},
          {"index":3,"codec_name":"hdmv_pgs_subtitle","codec_type":"subtitle","width":1920,"height":1080,"disposition":{"forced":1},"tags":{"language":"fre"}},
          {"index":4,"codec_name":"mjpeg","codec_type":"video","width":600,"height":600,"disposition":{"attached_pic":1}},
          {"index":5,"codec_name":"ttf","codec_type":"attachment"}
        ],
        "chapters":[{"id":0},{"id":1}],
        "format":{"format_name":"matroska,webm","duration":"7860.5","size":"32000000000","bit_rate":"32500000","tags":{"title":"Film"}}}
        """
        let info = try Probe.parse(Data(json.utf8))
        XCTAssertEqual(info.containerTitle, "MKV")
        for (brand, title) in [("qt  ", "MOV"), ("isom", "MP4"), ("M4A ", "M4A")] {
            let mov = #"{"format":{"format_name":"mov,mp4,m4a,3gp,3g2,mj2","tags":{"major_brand":"\#(brand)"}}}"#
            XCTAssertEqual(try Probe.parse(Data(mov.utf8)).containerTitle, title)
        }
        XCTAssertEqual(info.duration, 7860.5)
        XCTAssertEqual(info.chapterCount, 2)
        XCTAssertEqual(info.attachmentCount, 1)
        let video = try XCTUnwrap(info.mainVideo)
        XCTAssertEqual(video.index, 0)
        XCTAssertEqual(video.bitDepth, 10)
        XCTAssertEqual(video.hdr, .dolbyVision)
        XCTAssertFalse(video.isDolbyVisionOnly)
        XCTAssertEqual(video.frameRate, 23.976, accuracy: 0.001)
        XCTAssertTrue(info.video[1].isCoverArt)
        XCTAssertTrue(info.audio[0].isAtmos)
        XCTAssertEqual(info.audio[0].summary, "TrueHD Atmos 7.1")
        XCTAssertEqual(info.audio[1].title, "Commentary with the director")
        XCTAssertTrue(info.audio[1].isCommentary)
        XCTAssertTrue(info.subtitles[0].isImage && info.subtitles[0].looksForced)
        XCTAssertEqual(info.summary, "4K Dolby Vision/HDR10 HEVC · 23.976 fps · TrueHD Atmos 7.1 + 1 more · 1 subtitle · 2 h 11 min")
    }

    func testRotationAndPhoneSizes() throws {
        let json = """
        {"streams":[{"index":0,"codec_name":"hevc","codec_type":"video","width":1920,"height":1080,"pix_fmt":"yuv420p",
          "avg_frame_rate":"30/1","side_data_list":[{"side_data_type":"Display Matrix","rotation":-90}]}],
         "format":{"format_name":"mov,mp4,m4a,3gp,3g2,mj2","duration":"12"}}
        """
        let video = try XCTUnwrap(try Probe.parse(Data(json.utf8)).mainVideo)
        XCTAssertEqual(video.rotation, 90)
        XCTAssertTrue(video.displaySize == (1080, 1920))
        XCTAssertEqual(video.sizeTitle, "1080p")
    }

    func testLanguages() {
        XCTAssertTrue(Languages.matches("fre", ["fr"]))
        XCTAssertTrue(Languages.matches("fra", ["French"]))
        XCTAssertTrue(Languages.matches("eng", ["en", "de"]))
        XCTAssertFalse(Languages.matches("und", ["en"]))
        XCTAssertFalse(Languages.matches("ger", ["fr"]))
        XCTAssertEqual(Languages.list("eng, fra; de"), ["eng", "fra", "de"])
        XCTAssertEqual(Languages.name("ger"), "German")
    }

    func testTimecodes() {
        XCTAssertEqual(Timecode.parse("83.5"), 83.5)
        XCTAssertEqual(Timecode.parse("1:23"), 83)
        XCTAssertEqual(Timecode.parse("1:02:03,5"), 3723.5)
        XCTAssertNil(Timecode.parse("1:xx"))
        XCTAssertNil(Timecode.parse(""))
        XCTAssertEqual(Timecode.text(83), "1:23")
        XCTAssertEqual(Timecode.text(3723.5), "1:02:03.5")
    }

    func testProgressParser() {
        var parser = ProgressParser()
        XCTAssertNil(parser.feed(Data("frame=10\nout_time_us=1500000\nspe".utf8)))
        let update = parser.feed(Data("ed=2.5x\nprogress=continue\n".utf8))
        XCTAssertEqual(update, ProgressParser.Update(time: 1.5, speed: 2.5, finished: false))
        XCTAssertEqual(parser.feed(Data("out_time_us=4000000\nspeed=N/A\nprogress=end\n".utf8))?.finished, true)
    }

    func testCropUnionKeepsEverythingEverLit() {
        let rects = [CropRect(width: 3840, height: 1600, x: 0, y: 280), CropRect(width: 3840, height: 1560, x: 0, y: 300),
                     CropRect(width: 3600, height: 1600, x: 120, y: 280)]
        XCTAssertEqual(CropDetector.union(rects, width: 3840, height: 2160), CropRect(width: 3840, height: 1600, x: 0, y: 280))
        XCTAssertNil(CropDetector.union([CropRect(width: 1920, height: 1076, x: 0, y: 2)], width: 1920, height: 1080), "too little to crop")
        XCTAssertNil(CropDetector.union([CropRect(width: 200, height: 100, x: 800, y: 500)], width: 1920, height: 1080), "a black frame")
        XCTAssertEqual(CropDetector.lastCrop(in: "x crop=1920:800:0:140\n y crop=1920:804:0:138"), CropRect(width: 1920, height: 804, x: 0, y: 138))
    }

    func testOutputNamesAndCollisions() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("respool-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appendingPathComponent("Clip.mp4")
        try Data().write(to: input)
        var settings = Preset.builtIn("shrink")!.settings
        let planned = OutputPlanner.plannedURL(for: input, sourceRoot: nil, settings: settings, info: Fixtures.phone)
        XCTAssertEqual(planned.lastPathComponent, "Clip.mp4")
        // Never the original: it gets a number.
        let taken: Set<String> = [OutputPlanner.pathKey(input)]
        XCTAssertEqual(OutputPlanner.resolve(planned, input: input, policy: .replace, taken: taken), .write(folder.appendingPathComponent("Clip 2.mp4")))
        settings.namePattern = "{name} {resolution} {codec}"
        settings.resolution = .r720
        XCTAssertEqual(OutputPlanner.plannedURL(for: input, sourceRoot: nil, settings: settings, info: Fixtures.phone).lastPathComponent,
                       "Clip 720p HEVC.mp4")
        settings.namePattern = "{preset}/{name}"
        XCTAssertEqual(OutputPlanner.fileName(pattern: settings.namePattern, input: input, settings: settings, info: nil, presetName: "Under 10 MB"),
                       "Under 10 MB-Clip")
    }

    func testAStuckFfmpegIsStopped() throws {
        // Reports a time once and then waits forever, as ffmpeg did when Apple's decoder failed under it.
        let script = "printf 'out_time_us=0\\nprogress=continue\\n'; exec sleep 30"
        let start = Date()
        let updates = LockedData()
        XCTAssertThrowsError(try Converter.runPass(URL(fileURLWithPath: "/bin/sh"), ["-c", script], stallTimeout: 1,
                                                   isCancelled: { false }, onUpdate: { _ in updates.append(Data([1])) })) { error in
            guard case .failed(let message)? = error as? Tools.ToolError else { return XCTFail("\(error)") }
            XCTAssertTrue(message.contains("stopped getting any further"), message)
        }
        XCTAssertEqual(updates.text.utf8.count, 1)
        XCTAssertLessThan(Date().timeIntervalSince(start), 6)
    }

    func testStoppingStillWinsOverTheStallWatch() throws {
        let start = Date()
        XCTAssertThrowsError(try Converter.runPass(URL(fileURLWithPath: "/bin/sh"), ["-c", "exec sleep 30"], stallTimeout: 60,
                                                   isCancelled: { Date().timeIntervalSince(start) > 0.3 }, onUpdate: { _ in })) { error in
            XCTAssertEqual(error as? Tools.ToolError, .cancelled)
        }
    }
}
