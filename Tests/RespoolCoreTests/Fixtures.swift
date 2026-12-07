import Foundation
@testable import RespoolCore

/// Made-up files for planning tests: no ffmpeg needed.
enum Fixtures {
    /// A 4K HDR10 HEVC film in MKV: TrueHD Atmos 7.1 (English), E-AC-3 5.1 (French), a stereo commentary, English text
    /// subtitles and forced English picture subtitles.
    static var film: MediaInfo {
        MediaInfo(formatName: "matroska,webm", duration: 7860, size: 32_000_000_000, bitRate: 32_000_000, title: "Film",
                  video: [VideoStream(index: 0, codec: "hevc", profile: "Main 10", width: 3840, height: 2160, frameRate: 24000.0 / 1001,
                                      pixelFormat: "yuv420p10le", bitDepth: 10, colorTransfer: "smpte2084", colorPrimaries: "bt2020",
                                      colorSpace: "bt2020nc", fieldOrder: "progressive")],
                  audio: [AudioStream(index: 1, codec: "truehd", profile: "Dolby TrueHD + Dolby Atmos", channels: 8, layout: "7.1",
                                      language: "eng", title: "TrueHD Atmos 7.1", isDefault: true),
                          AudioStream(index: 2, codec: "eac3", channels: 6, layout: "5.1(side)", language: "fre", bitRate: 640_000),
                          AudioStream(index: 3, codec: "aac", channels: 2, layout: "stereo", language: "eng", title: "Director's Commentary",
                                      isCommentary: true, bitRate: 128_000)],
                  subtitles: [SubtitleStream(index: 4, codec: "subrip", language: "eng"),
                              SubtitleStream(index: 5, codec: "hdmv_pgs_subtitle", language: "eng", title: "Forced", isForced: true,
                                             width: 1920, height: 1080)],
                  chapterCount: 12)
    }

    /// A 30-second portrait phone clip stored landscape and turned 90°, 59.94 fps.
    static var phone: MediaInfo {
        MediaInfo(formatName: "mov,mp4,m4a,3gp,3g2,mj2", duration: 30, size: 60_000_000,
                  video: [VideoStream(index: 0, codec: "hevc", width: 1920, height: 1080, rotation: 90, frameRate: 59.94, pixelFormat: "yuv420p")],
                  audio: [AudioStream(index: 1, codec: "aac", channels: 2, layout: "stereo", isDefault: true)])
    }

    static func preset(_ id: String, _ change: (inout ConversionSettings) -> Void = { _ in }) -> ConversionSettings {
        var settings = Preset.builtIn(id)!.settings
        change(&settings)
        return settings
    }

    static let input = URL(fileURLWithPath: "/Volumes/Films/Film.mkv")
    static let output = URL(fileURLWithPath: "/Volumes/Films/Film.mp4")

    static func plan(_ info: MediaInfo, _ settings: ConversionSettings, trim: Trim = Trim(), crop: CropRect? = nil) throws -> EncodePlan {
        try Planner.plan(input: input, output: output, info: info, settings: settings, trim: trim,
                         options: .init(crop: crop, passLogPrefix: "/tmp/pass", appleSilicon: true))
    }
}

extension Array where Element == String {
    /// The value after `flag`, e.g. "-crf" → "23".
    func value(after flag: String) -> String? {
        guard let index = firstIndex(of: flag), index + 1 < count else { return nil }
        return self[index + 1]
    }

    func values(after flag: String) -> [String] {
        indices.filter { self[$0] == flag && $0 + 1 < count }.map { self[$0 + 1] }
    }
}
