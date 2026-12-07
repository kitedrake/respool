import XCTest
@testable import RespoolCore

final class PlanningTests: XCTestCase {
    func testMoviePresetOnA4KHDRFilm() throws {
        let plan = try Fixtures.plan(Fixtures.film, Fixtures.preset("movie-1080p"))
        let args = plan.passes[0]
        XCTAssertEqual(plan.passes.count, 1)
        XCTAssertEqual(args.value(after: "-c:v"), "libx265")
        XCTAssertEqual(args.value(after: "-crf"), "23")
        XCTAssertEqual(args.value(after: "-tag:v"), "hvc1")
        XCTAssertEqual(args.value(after: "-hwaccel"), "videotoolbox")
        let graph = try XCTUnwrap(args.value(after: "-filter_complex"))
        XCTAssertTrue(graph.contains("scale=1920:1080"), graph)
        XCTAssertTrue(graph.contains("tonemap=tonemap=hable"), graph)
        XCTAssertTrue(graph.hasSuffix("format=yuv420p10le[v]"), graph)
        XCTAssertEqual(args.value(after: "-color_trc"), "bt709")
        XCTAssertEqual(plan.outputSize?.width, 1920)
        // Three tracks, the main one first and default, mixed to stereo with clear dialogue.
        XCTAssertEqual(args.values(after: "-map").filter { $0.hasPrefix("0:") }, ["0:1", "0:2", "0:3", "0:4"])
        XCTAssertEqual(args.value(after: "-c:a:0"), "aac_at")
        XCTAssertEqual(args.value(after: "-b:a:0"), "160k")
        XCTAssertEqual(args.value(after: "-filter:a:0"), "pan=stereo|FL<FC+0.30*FL+0.30*BL+0.30*SL|FR<FC+0.30*FR+0.30*BR+0.30*SR")
        XCTAssertEqual(args.value(after: "-filter:a:1"), "pan=stereo|FL<FC+0.30*FL+0.30*SL|FR<FC+0.30*FR+0.30*SR")
        XCTAssertEqual(args.value(after: "-ac:a:2"), nil, "the commentary is stereo already")
        XCTAssertTrue(args.contains("handler_name=English · Stereo · AAC"))
        XCTAssertTrue(args.contains("handler_name=Director's Commentary"))
        XCTAssertEqual(args.value(after: "-disposition:a:0"), "default")
        XCTAssertEqual(args.value(after: "-disposition:a:1"), "0")
        // Text subtitles become MP4 text; the picture subtitles can't go in MP4, which the notes say.
        XCTAssertEqual(args.value(after: "-c:s:0"), "mov_text")
        XCTAssertNil(args.value(after: "-c:s:1"))
        XCTAssertTrue(plan.notes.contains { $0.contains("1 picture subtitle track") }, "\(plan.notes)")
        XCTAssertTrue(plan.notes.contains("HDR converted to normal colour (SDR)."))
        XCTAssertEqual(args.value(after: "-movflags"), "+faststart")
        XCTAssertEqual(args.last, Fixtures.output.path)
    }

    func testKeepingHDRNeedsAnHDRCapableCodec() throws {
        let kept = try Fixtures.plan(Fixtures.film, Fixtures.preset("movie-1080p") { $0.hdr = .keep })
        XCTAssertEqual(kept.passes[0].value(after: "-color_trc"), "smpte2084")
        XCTAssertTrue(kept.passes[0].value(after: "-x265-params")!.contains("hdr10-opt=1"))
        XCTAssertFalse(kept.passes[0].value(after: "-filter_complex")!.contains("tonemap"))

        let h264 = try Fixtures.plan(Fixtures.film, Fixtures.preset("streaming") { $0.hdr = .keep })
        XCTAssertTrue(h264.passes[0].value(after: "-filter_complex")!.contains("tonemap"))
        XCTAssertTrue(h264.notes.contains { $0.hasPrefix("H.264 can't carry HDR") })
    }

    func testHardwareEncoderUsesAppleQualityScale() throws {
        let plan = try Fixtures.plan(Fixtures.film, Fixtures.preset("movie-1080p-fast"))
        let args = plan.passes[0]
        XCTAssertEqual(args.value(after: "-c:v"), "hevc_videotoolbox")
        XCTAssertEqual(args.value(after: "-q:v"), "62")
        XCTAssertEqual(args.value(after: "-profile:v"), "main10")
        XCTAssertTrue(args.value(after: "-filter_complex")!.hasSuffix("format=p010le[v]"))

        let intel = try Planner.plan(input: Fixtures.input, output: Fixtures.output, info: Fixtures.film,
                                     settings: Fixtures.preset("movie-1080p-fast"), options: .init(appleSilicon: false))
        XCTAssertNotNil(intel.passes[0].value(after: "-b:v"))
        XCTAssertNil(intel.passes[0].value(after: "-q:v"))
    }

    func testFitASizeTwoPassesAndShrinksThePicture() throws {
        // 30 s in 10 MB: about 2.5 Mbps, of which 96 kbps sound.
        let plan = try Fixtures.plan(Fixtures.phone, Fixtures.preset("under-10"))
        XCTAssertEqual(plan.passes.count, 2)
        XCTAssertEqual(plan.targetBytes, 10_000_000)
        let first = plan.passes[0], second = plan.passes[1]
        XCTAssertEqual(first.value(after: "-pass"), "1")
        XCTAssertEqual(second.value(after: "-pass"), "2")
        XCTAssertEqual(first.value(after: "-f"), "null")
        XCTAssertTrue(first.contains("-an"))
        let kbps = Int(second.value(after: "-b:v")!.dropLast())!
        XCTAssertEqual(kbps, Int(10_000_000.0 * 8 / 1000 / 30 * 0.96) - 96)
        // Portrait: 720p turned, 59.94 fps halved.
        XCTAssertEqual(plan.outputSize?.width, 720)
        XCTAssertEqual(plan.outputSize?.height, 1280)
        XCTAssertTrue(second.value(after: "-filter_complex")!.contains("fps=30000/1001"))

        // Three minutes in 10 MB: the picture steps down so each pixel gets enough bits.
        var long = Fixtures.phone
        long.duration = 180
        let small = try Fixtures.plan(long, Fixtures.preset("under-10"))
        XCTAssertLessThan(min(small.outputSize!.width, small.outputSize!.height), 720)
        XCTAssertTrue(small.notes.contains { $0.contains("so it fits in 10 MB") })
        // Sound gets at most a fifth of the budget.
        XCTAssertLessThanOrEqual(Int(small.passes[1].value(after: "-b:a:0")!.dropLast())!, 96)

        // An hour can't fit.
        long.duration = 3600
        XCTAssertThrowsError(try Fixtures.plan(long, Fixtures.preset("under-10"))) { error in
            guard case PlanError.tooLong = error else { return XCTFail("\(error)") }
        }
    }

    func testX265TwoPassUsesItsOwnStatsOption() throws {
        let plan = try Fixtures.plan(Fixtures.phone, Fixtures.preset("under-25") { $0.videoCodec = .hevc })
        XCTAssertTrue(plan.passes[0].value(after: "-x265-params")!.hasSuffix(":pass=1:stats=/tmp/pass-x265.log"))
        XCTAssertNil(plan.passes[0].value(after: "-pass"))
    }

    func testRetryScaleLowersTheBitRate() throws {
        let normal = try Fixtures.plan(Fixtures.phone, Fixtures.preset("under-10"))
        let retry = try Planner.plan(input: Fixtures.input, output: Fixtures.output, info: Fixtures.phone, settings: Fixtures.preset("under-10"),
                                     options: .init(passLogPrefix: "/tmp/pass", bitrateScale: 0.9, appleSilicon: true))
        XCTAssertLessThan(Int(retry.passes[1].value(after: "-b:v")!.dropLast())!, Int(normal.passes[1].value(after: "-b:v")!.dropLast())!)
    }

    func testOnlyH264AndHEVCGoToTheHardwareDecoder() throws {
        func decoder(_ codec: String, _ pixelFormat: String) throws -> String? {
            var info = Fixtures.phone
            info.video[0].codec = codec
            info.video[0].pixelFormat = pixelFormat
            return try Fixtures.plan(info, Fixtures.preset("movie-1080p")).passes[0].value(after: "-hwaccel")
        }
        XCTAssertEqual(try decoder("h264", "yuv420p"), "videotoolbox")
        XCTAssertEqual(try decoder("hevc", "yuv420p10le"), "videotoolbox")
        // ProRes hung FFmpeg where Apple's decoder couldn't read it; 4:2:2 and other codecs aren't worth the risk.
        XCTAssertNil(try decoder("prores", "yuv422p10le"))
        XCTAssertNil(try decoder("h264", "yuv422p10le"))
        XCTAssertNil(try decoder("mpeg2video", "yuv420p"))
        XCTAssertNil(try Fixtures.plan(Fixtures.phone, Fixtures.preset("movie-1080p") { $0.hardwareDecoding = false })
            .passes[0].value(after: "-hwaccel"))
    }

    func testRemuxCopiesWhatFitsAndConvertsTheRest() throws {
        let plan = try Fixtures.plan(Fixtures.film, Fixtures.preset("remux"))
        let args = plan.passes[0]
        XCTAssertEqual(args.value(after: "-c:v"), "copy")
        XCTAssertEqual(args.value(after: "-tag:v"), "hvc1")
        XCTAssertNil(args.value(after: "-hwaccel"))
        XCTAssertNil(args.value(after: "-filter_complex"))
        // TrueHD can't go in MP4: AAC 5.1 instead, with a note. E-AC-3 and AAC are copied.
        XCTAssertEqual(args.value(after: "-c:a:0"), "aac_at")
        XCTAssertEqual(args.value(after: "-ac:a:0"), "6")
        XCTAssertEqual(args.value(after: "-c:a:1"), "copy")
        XCTAssertEqual(args.value(after: "-c:a:2"), "copy")
        XCTAssertTrue(plan.notes.contains { $0.contains("TrueHD Atmos 7.1 can't go in MP4") && $0.contains("Atmos height layer") })

        var vc1 = Fixtures.film
        vc1.video[0].codec = "vc1"
        XCTAssertThrowsError(try Fixtures.plan(vc1, Fixtures.preset("remux")))
        XCTAssertNoThrow(try Fixtures.plan(vc1, Fixtures.preset("remux") { $0.container = .mkv }))
    }

    func testBurningInForcedPictureSubtitles() throws {
        let plan = try Fixtures.plan(Fixtures.film, Fixtures.preset("movie-1080p") { $0.burnIn = .forced })
        let args = plan.passes[0]
        let graph = try XCTUnwrap(args.value(after: "-filter_complex"))
        XCTAssertTrue(graph.contains("[0:5]scale=3840:2160,scale=1920:1080[sub]"), graph)
        XCTAssertTrue(graph.contains("[base][sub]overlay=eof_action=pass,format=yuv420p10le[v]"), graph)
        XCTAssertFalse(args.contains("0:5"), "the burned-in track isn't also kept")
        XCTAssertFalse(plan.notes.contains { $0.contains("picture subtitle track") }, "\(plan.notes)")
        XCTAssertTrue(plan.notes.contains("Burned in English subtitles."))
    }

    func testTrimSeeksBeforeTheInputAndLimitsTheLength() throws {
        let plan = try Fixtures.plan(Fixtures.film, Fixtures.preset("messaging"), trim: Trim(start: 90, end: 120))
        let args = plan.passes[0]
        let seek = try XCTUnwrap(args.firstIndex(of: "-ss")), input = try XCTUnwrap(args.firstIndex(of: "-i"))
        XCTAssertLessThan(seek, input)
        XCTAssertEqual(args.value(after: "-ss"), "90.000")
        XCTAssertEqual(args.value(after: "-t"), "30.000")
        XCTAssertEqual(plan.duration, 30)
        XCTAssertThrowsError(try Fixtures.plan(Fixtures.film, Fixtures.preset("messaging"), trim: Trim(start: 50, end: 40)))
    }

    func testTrimmedMatroskaWithSubtitlesStartsAtZero() throws {
        let plan = try Fixtures.plan(Fixtures.film, Fixtures.preset("movie-1080p-surround"), trim: Trim(start: 60))
        XCTAssertEqual(plan.passes[0].value(after: "-avoid_negative_ts"), "disabled")
        XCTAssertEqual(plan.passes[0].values(after: "-c:s:0"), ["copy"])
    }

    func testCropComesBeforeScaling() throws {
        let plan = try Fixtures.plan(Fixtures.film, Fixtures.preset("movie-1080p"), crop: CropRect(width: 3840, height: 1600, x: 0, y: 280))
        let graph = try XCTUnwrap(plan.passes[0].value(after: "-filter_complex"))
        XCTAssertTrue(graph.contains("crop=3840:1600:0:280,scale=1920:800"), graph)
    }

    func testLanguagesAndCommentary() throws {
        let french = try Fixtures.plan(Fixtures.film, Fixtures.preset("movie-1080p") { $0.audioTracks = .languages; $0.audioLanguages = "fr" })
        XCTAssertEqual(french.passes[0].values(after: "-map").filter { $0.hasPrefix("0:") && $0 != "0:4" }, ["0:2"])

        let none = try Fixtures.plan(Fixtures.film, Fixtures.preset("movie-1080p") { $0.audioTracks = .languages; $0.audioLanguages = "jpn" })
        XCTAssertTrue(none.notes.contains { $0.hasPrefix("No sound in jpn") })

        let noCommentary = try Fixtures.plan(Fixtures.film, Fixtures.preset("movie-1080p") { $0.skipCommentary = true })
        XCTAssertFalse(noCommentary.passes[0].contains("0:3"))
    }

    func testSurroundPresetKeeps51() throws {
        let plan = try Fixtures.plan(Fixtures.film, Fixtures.preset("movie-1080p-surround"))
        let args = plan.passes[0]
        XCTAssertEqual(args.value(after: "-c:a:0"), "eac3")
        XCTAssertEqual(args.value(after: "-ac:a:0"), "6")
        XCTAssertEqual(args.value(after: "-b:a:0"), "448k")
        XCTAssertEqual(args.value(after: "-f"), "matroska")
        // MKV keeps both subtitle tracks as they are.
        XCTAssertEqual(args.values(after: "-c:s:0") + args.values(after: "-c:s:1"), ["copy", "copy"])
    }

    func testContainersForceCompatibleCodecs() throws {
        let webm = try Fixtures.plan(Fixtures.phone, Fixtures.preset("messaging") { $0.container = .webm })
        XCTAssertEqual(webm.passes[0].value(after: "-c:v"), "libsvtav1")
        XCTAssertEqual(webm.passes[0].value(after: "-c:a:0"), "libopus")
        XCTAssertTrue(webm.notes.contains { $0.contains("WebM can't hold H.264") })

        let gif = try Fixtures.plan(Fixtures.phone, Fixtures.preset("gif"))
        let graph = try XCTUnwrap(gif.passes[0].value(after: "-filter_complex"))
        XCTAssertTrue(graph.contains("palettegen") && graph.contains("fps=15"), graph)
        XCTAssertNil(gif.passes[0].value(after: "-c:a:0"))

        let sound = try Fixtures.plan(Fixtures.film, Fixtures.preset("audio"))
        XCTAssertFalse(sound.passes[0].contains("[v]"))
        XCTAssertEqual(sound.passes[0].value(after: "-f"), "ipod")
        XCTAssertEqual(sound.passes[0].values(after: "-map"), ["0:1"])
    }

    func testDeinterlaceAndPixelAspect() throws {
        let dvd = MediaInfo(formatName: "mpeg", duration: 60, video: [VideoStream(codec: "mpeg2video", width: 720, height: 576, pixelAspect: 64.0 / 45,
                                                                                  frameRate: 25, fieldOrder: "tt")])
        let plan = try Fixtures.plan(dvd, Fixtures.preset("shrink"))
        let graph = try XCTUnwrap(plan.passes[0].value(after: "-filter_complex"))
        XCTAssertTrue(graph.hasPrefix("[0:0]bwdif=mode=send_frame,scale=1024:576:flags=lanczos,setsar=1"), graph)
        XCTAssertTrue(plan.notes.contains("Deinterlaced."))
    }

    func testDialogueDownmixOnlyForKnownLayouts() {
        XCTAssertNotNil(Planner.dialogueDownmix("5.1"))
        XCTAssertNotNil(Planner.dialogueDownmix("7.1"))
        XCTAssertNil(Planner.dialogueDownmix("quad"))
        XCTAssertNil(Planner.dialogueDownmix(nil))
    }

    func testEveryPresetPlansForBothSamples() throws {
        for preset in Preset.builtIn {
            for info in [Fixtures.film, Fixtures.phone] {
                var trimmed = Trim()
                if preset.settings.rateMode == .targetSize { trimmed = Trim(end: 20) }
                XCTAssertNoThrow(try Fixtures.plan(info, preset.settings, trim: trimmed), preset.id)
            }
        }
    }
}
