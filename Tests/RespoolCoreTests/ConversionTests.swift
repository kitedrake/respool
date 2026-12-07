import XCTest
@testable import RespoolCore

/// Real conversions with the ffmpeg that test.sh points RESPOOL_FFMPEG_DIR at; skipped without it.
final class ConversionTests: XCTestCase {
    var folder: URL!

    override func setUpWithError() throws {
        try XCTSkipUnless(Tools.isAvailable, "Set RESPOOL_FFMPEG_DIR (test.sh does) to run real conversions.")
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("respool-conversion-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let folder { try? FileManager.default.removeItem(at: folder) }
    }

    /// A 6-second 1280×720 clip at 50 fps with stereo sound.
    private func makeClip() throws -> URL {
        let clip = folder.appendingPathComponent("clip.mov")
        try Tools.run(try Tools.ffmpeg(), ["-hide_banner", "-loglevel", "error", "-y",
                                           "-f", "lavfi", "-i", "testsrc2=size=1280x720:rate=50:duration=6",
                                           "-f", "lavfi", "-i", "sine=f=440:d=6:sample_rate=44100",
                                           "-c:v", "libx264", "-preset", "ultrafast", "-c:a", "aac_at", "-ac", "2", clip.path])
        return clip
    }

    func testMessagingPresetMakesASmallPhoneFriendlyFile() throws {
        let clip = try makeClip()
        var reports: [ProgressReport] = []
        let output = folder.appendingPathComponent("out.mp4")
        let outcome = try Converter.convert(input: clip, to: output, settings: Preset.builtIn("messaging")!.settings,
                                            progress: { reports.append($0) })
        XCTAssertEqual(outcome.output, output)
        let info = try Probe.info(output)
        XCTAssertEqual(info.mainVideo?.codec, "h264")
        XCTAssertEqual(info.mainVideo?.frameRate ?? 0, 25, accuracy: 0.01)
        XCTAssertEqual(info.audio.first?.codec, "aac")
        XCTAssertEqual(info.audio.first?.sampleRate, 44100)
        XCTAssertEqual(info.duration, 6, accuracy: 0.1)
        XCTAssertFalse(reports.isEmpty)
        XCTAssertEqual(reports.last?.fraction ?? 0, 1, accuracy: 0.001)
        // No hidden working files are left behind.
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix(".") }
        XCTAssertEqual(leftovers, [])
    }

    func testStoppingLeavesNothingBehind() throws {
        let clip = try makeClip()
        let output = folder.appendingPathComponent("stopped.mp4")
        var settings = Preset.builtIn("upload")!.settings
        settings.speed = .smaller
        let start = Date()
        XCTAssertThrowsError(try Converter.convert(input: clip, to: output, settings: settings,
                                                   isCancelled: { Date().timeIntervalSince(start) > 0.3 })) { error in
            XCTAssertEqual(error as? Tools.ToolError, .cancelled)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix(".") }
        XCTAssertEqual(leftovers, [])
    }

    func testThumbnail() throws {
        let clip = try makeClip()
        let png = try XCTUnwrap(Thumbnail.png(for: clip, info: try Probe.info(clip), height: 90))
        XCTAssertEqual(png.prefix(4), Data([0x89, 0x50, 0x4E, 0x47]))
    }
}
