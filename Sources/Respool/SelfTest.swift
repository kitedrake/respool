import Foundation
import RespoolCore

/// `Respool --self-test FOLDER`: makes test videos in FOLDER with the bundled ffmpeg (an HDR "film" in MKV with
/// letterbox bars, a 7.1, a 5.1 and a commentary track, subtitles and chapters; a portrait phone clip), converts them
/// with the presets and checks the results with ffprobe.
enum SelfTest {
    static func run(folder: URL?) -> Int32 {
        let folder = folder ?? FileManager.default.temporaryDirectory.appendingPathComponent("Respool self-test \(UUID().uuidString.prefix(6))")
        var failures: [String] = []
        func expect(_ condition: Bool, _ message: String) {
            if !condition { failures.append(message) }
        }
        do {
            try? FileManager.default.removeItem(at: folder)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let film = try makeFilm(in: folder)
            let phone = try makePhoneClip(in: folder)
            let filmInfo = try Probe.info(film)
            expect(filmInfo.mainVideo?.hdr == .hdr10, "fixture: the film isn't seen as HDR10")
            expect(filmInfo.audio.count == 3 && filmInfo.audio[0].channels == 8, "fixture: the film's audio tracks are wrong")
            expect(filmInfo.chapterCount == 2, "fixture: the film has \(filmInfo.chapterCount) chapters instead of 2")

            func convert(_ input: URL, _ presetID: String, _ name: String, trim: Trim = Trim(),
                         _ change: (inout ConversionSettings) -> Void = { _ in }) throws -> (ConversionOutcome, MediaInfo) {
                var settings = Preset.builtIn(presetID)!.settings
                change(&settings)
                let output = folder.appendingPathComponent(name).appendingPathExtension(settings.container.fileExtension)
                let started = Date()
                let outcome = try Converter.convert(input: input, to: output, settings: settings, trim: trim)
                let info = try Probe.info(outcome.output)
                print(String(format: "ok %@: %@, %@ in %.1f s", presetID, info.summary,
                             ByteCountFormatter.string(fromByteCount: outcome.bytes, countStyle: .file), Date().timeIntervalSince(started))
                      + (outcome.notes.isEmpty ? "" : "\n     " + outcome.notes.joined(separator: "\n     ")))
                return (outcome, info)
            }
            func check(_ label: String, _ body: () throws -> Void) {
                do { try body() } catch { failures.append("\(label): \(error.localizedDescription)") }
            }

            check("1080p Movie") {
                let (outcome, info) = try convert(film, "movie-1080p", "Film 1080p") { $0.cropBlackBars = true }
                let video = info.mainVideo
                expect(video?.codec == "hevc", "1080p Movie: video is \(video?.codec ?? "missing")")
                expect(video?.width == 1920 && (800...812).contains(video?.height ?? 0), "1080p Movie: \(video?.width ?? 0)×\(video?.height ?? 0) instead of 1920×810 (cropped)")
                expect(video?.hdr == nil && video?.bitDepth == 10, "1080p Movie: not 10-bit SDR")
                expect(info.audio.count == 3 && info.audio.allSatisfy { $0.codec == "aac" && $0.channels == 2 }, "1080p Movie: audio isn't 3 stereo AAC tracks")
                expect(info.audio.first?.title == "English · Stereo · AAC", "1080p Movie: track title \(info.audio.first?.title ?? "none")")
                expect(info.audio.last?.title == "Director's Commentary", "1080p Movie: the commentary lost its title")
                expect(info.subtitles.count == 1 && info.subtitles.first?.codec == "mov_text", "1080p Movie: subtitles not kept as text")
                expect(info.chapterCount == 2, "1080p Movie: chapters not kept")
                expect(abs(info.duration - 4) < 0.15, "1080p Movie: \(info.duration) s instead of 4")
                expect(outcome.notes.contains { $0.hasPrefix("HDR converted") }, "1080p Movie: no HDR note")
                expect(outcome.notes.contains { $0.hasPrefix("Cropped black bars") }, "1080p Movie: no crop note")
            }
            check("1080p Movie, Fast") {
                let (_, info) = try convert(film, "movie-1080p-fast", "Film 1080p fast")
                expect(info.mainVideo?.codec == "hevc" && info.mainVideo?.height == 1080, "1080p Movie, Fast: \(info.mainVideo?.summary ?? "no video")")
            }
            check("Surround") {
                let (_, info) = try convert(film, "movie-1080p-surround", "Film surround", trim: Trim(start: 1, end: 3)) { $0.hdr = .keep }
                expect(info.mainVideo?.hdr == .hdr10, "Surround: HDR not kept")
                expect(info.audio.first?.codec == "eac3" && info.audio.first?.channels == 6, "Surround: first track isn't E-AC-3 5.1")
                // The last subtitle may run on a little past the end.
                expect(info.duration > 1.9 && info.duration < 2.9, "Surround: \(info.duration) s instead of 2 (trimmed)")
                expect(info.subtitles.count == 1, "Surround: subtitles not kept")
            }
            check("Under a size") {
                let (outcome, info) = try convert(phone, "under-10", "Phone under 2 MB") { $0.targetSizeMB = 2 }
                expect(outcome.bytes <= 2_000_000, "Under a size: \(outcome.bytes) bytes, over 2 MB")
                expect(outcome.bytes >= 1_400_000, "Under a size: only \(outcome.bytes) bytes, far under 2 MB")
                expect(info.mainVideo?.codec == "h264", "Under a size: not H.264")
                expect((info.mainVideo?.width ?? 9999) <= 720 && (info.mainVideo?.height ?? 9999) <= 1280, "Under a size: picture too big")
                expect((info.mainVideo?.frameRate ?? 99) <= 30.01, "Under a size: \(info.mainVideo?.frameRate ?? 0) fps")
            }
            check("Streaming AV1") {
                let (_, info) = try convert(phone, "streaming-av1", "Phone AV1", trim: Trim(end: 4))
                expect(info.mainVideo?.codec == "av1" && info.audio.first?.codec == "opus", "Streaming AV1: \(info.summary)")
                expect(info.mainVideo?.width == 1080 && info.mainVideo?.height == 1920, "Streaming AV1: portrait size changed")
            }
            check("GIF") {
                let (_, info) = try convert(phone, "gif", "Phone", trim: Trim(start: 2, end: 4))
                expect(info.mainVideo?.codec == "gif" && info.audio.isEmpty, "GIF: \(info.summary)")
                expect(min(info.mainVideo?.width ?? 999, info.mainVideo?.height ?? 999) <= 360, "GIF: bigger than 360p")
            }
            check("Change Container Only") {
                let (outcome, info) = try convert(film, "remux", "Film remux")
                expect(info.mainVideo?.codec == "hevc" && info.mainVideo?.width == 2560, "Remux: picture changed")
                expect(info.audio.map(\.codec) == ["aac", "eac3", "aac"], "Remux: audio \(info.audio.map(\.codec))")
                expect(info.audio.first?.channels == 6, "Remux: the 7.1 FLAC track should become AAC 5.1")
                expect(outcome.notes.contains { $0.contains("can't go in MP4") }, "Remux: no note about the FLAC track")
            }
            check("Sound Only") {
                let (_, info) = try convert(film, "audio", "Film sound")
                expect(info.video.isEmpty && info.audio.count == 1 && info.audio.first?.codec == "aac", "Sound Only: \(info.summary)")
            }
            check("ProRes") {
                let (_, info) = try convert(phone, "prores", "Phone ProRes", trim: Trim(end: 1))
                expect(info.mainVideo?.codec == "prores" && info.audio.first?.codec.hasPrefix("pcm_") == true, "ProRes: \(info.summary)")
                // ProRes in: Apple's hardware decoder once hung FFmpeg on it.
                let (_, back) = try convert(folder.appendingPathComponent("Phone ProRes.mov"), "movie-1080p-fast", "Phone from ProRes")
                expect(back.mainVideo?.codec == "hevc" && back.mainVideo?.height == 1920, "From ProRes: \(back.summary)")
            }
        } catch {
            failures.append(error.localizedDescription)
        }
        if failures.isEmpty {
            print("Self-test passed (\(folder.path)).")
            return 0
        }
        print("Self-test FAILED:\n" + failures.map { "  \($0)" }.joined(separator: "\n"))
        return 1
    }

    /// 4 s of 2560×1440 HEVC 10-bit marked HDR10, with 180-pixel bars top and bottom; 7.1 FLAC (titled like an Atmos
    /// track), French E-AC-3 5.1 and an AAC commentary; English subtitles; two chapters.
    static func makeFilm(in folder: URL) throws -> URL {
        let film = folder.appendingPathComponent("Test Film.mkv")
        let subtitles = folder.appendingPathComponent("film.srt")
        try "1\n00:00:00,500 --> 00:00:02,000\nHello.\n\n2\n00:00:02,500 --> 00:00:03,800\nGoodbye.\n".write(to: subtitles, atomically: true, encoding: .utf8)
        let chapters = folder.appendingPathComponent("chapters.txt")
        try ";FFMETADATA1\ntitle=Test Film\n[CHAPTER]\nTIMEBASE=1/1000\nSTART=0\nEND=2000\ntitle=One\n[CHAPTER]\nTIMEBASE=1/1000\nSTART=2000\nEND=4000\ntitle=Two\n"
            .write(to: chapters, atomically: true, encoding: .utf8)
        let tones = (0..<8).map { "0.2*sin(\(220 + 55 * $0)*2*PI*t)" }
        try Tools.run(try Tools.ffmpeg(), [
            "-hide_banner", "-loglevel", "error", "-y",
            "-f", "lavfi", "-i", "testsrc2=size=2560x1080:rate=24000/1001:duration=4",
            "-f", "lavfi", "-i", "aevalsrc=\(tones.joined(separator: "|")):s=48000:d=4:c=7.1",
            "-f", "lavfi", "-i", "aevalsrc=\(tones.prefix(6).joined(separator: "|")):s=48000:d=4:c=5.1(side)",
            "-f", "lavfi", "-i", "sine=f=330:d=4:sample_rate=48000",
            "-i", subtitles.path, "-i", chapters.path,
            "-map", "0:v", "-map", "1:a", "-map", "2:a", "-map", "3:a", "-map", "4:s", "-map_metadata", "5", "-map_chapters", "5",
            "-vf", "pad=2560:1440:0:180:black,setparams=color_primaries=bt2020:color_trc=smpte2084:colorspace=bt2020nc",
            "-c:v", "libx265", "-preset", "ultrafast", "-pix_fmt", "yuv420p10le", "-x265-params", "log-level=error",
            "-color_primaries", "bt2020", "-color_trc", "smpte2084", "-colorspace", "bt2020nc",
            "-c:a:0", "flac", "-metadata:s:a:0", "title=TrueHD Atmos 7.1", "-metadata:s:a:0", "language=eng",
            "-c:a:1", "eac3", "-b:a:1", "384k", "-metadata:s:a:1", "language=fre",
            "-c:a:2", "aac_at", "-ac:a:2", "2", "-metadata:s:a:2", "title=Director's Commentary", "-metadata:s:a:2", "language=eng",
            "-c:s", "srt", "-metadata:s:s:0", "language=eng",
            film.path,
        ])
        return film
    }

    /// 20 s of portrait 1080×1920 H.264 at 60 fps with stereo AAC, as a phone makes.
    static func makePhoneClip(in folder: URL) throws -> URL {
        let clip = folder.appendingPathComponent("Test Phone Clip.mov")
        try Tools.run(try Tools.ffmpeg(), [
            "-hide_banner", "-loglevel", "error", "-y",
            "-f", "lavfi", "-i", "testsrc2=size=1080x1920:rate=60:duration=20",
            "-f", "lavfi", "-i", "sine=f=500:d=20:sample_rate=48000",
            "-c:v", "libx264", "-preset", "ultrafast", "-crf", "18", "-pix_fmt", "yuv420p",
            "-c:a", "aac_at", "-b:a", "192k", "-ac", "2", clip.path,
        ])
        return clip
    }
}
