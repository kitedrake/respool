import Foundation
import RespoolCore

/// `Respool --convert …`, `--info …`, `--presets` and `--self-test`: the same engine without the window.
enum CommandLineTool {
    static let usage = """
    Respool — video converter

      Respool --convert FILE|FOLDER… [--preset ID] [options]
      Respool --info FILE…
      Respool --presets
      Respool --self-test FOLDER

    Without --preset, conversions start from "movie-1080p" (see --presets for the others).
    Options (each replaces what the preset says):
      --out FOLDER              write into FOLDER (default: next to each original)
      --format mp4|mkv|mov|webm|gif|m4a
      --video h264|hevc|av1|prores|copy|none
      --hardware | --software   Apple's encoder (fast) or x264/x265/SVT-AV1 (smaller)
      --quality best|high|good|small|smallest
      --crf N                   the encoder's own quality number (Apple's encoders: 1–100)
      --size MB                 fit every video under MB megabytes
      --bitrate KBPS            average video bit rate
      --peak KBPS               cap the bit rate in quality mode
      --speed faster|balanced|smaller
      --resolution same|2160|1440|1080|720|540|480|360
      --fps same|60|30|24|15|12|10   highest frame rate
      --keep-hdr | --sdr        keep HDR, or convert it to normal colour (default)
      --8bit                    no 10-bit colour
      --crop                    crop black bars
      --deinterlace auto|on|off
      --denoise off|light|medium|strong
      --audio aac|opus|ac3|eac3|flac|pcm|copy|none
      --channels same|5.1|stereo|mono
      --audio-bitrate KBPS      for stereo; more channels get more
      --tracks all|main|LANGUAGES   e.g. --tracks eng,fra
      --no-commentary
      --dialogue                clear dialogue when mixing surround to stereo
      --even-volume             even out loud and quiet parts
      --subs keep|none|LANGUAGES
      --burn forced|first       burn picture subtitles into the picture
      --start TIME | --end TIME convert part (seconds or h:mm:ss)
      --name PATTERN            file name, e.g. "{name} {resolution}"
      --replace | --skip        when a file exists (default: keep both)
      --dry-run                 print the ffmpeg commands instead of running them
    """

    static func run(_ arguments: [String]) -> Int32 {
        guard let command = arguments.first else { print(usage); return 1 }
        let rest = Array(arguments.dropFirst())
        switch command {
        case "--convert": return convert(rest)
        case "--info": return info(rest)
        case "--presets":
            for group in Preset.Group.allCases where group != .saved {
                print(group.title)
                for preset in Preset.builtIn where preset.group == group {
                    print("  \(preset.id.padding(toLength: 22, withPad: " ", startingAt: 0)) \(preset.name): \(preset.detail)")
                }
            }
            return 0
        case "--self-test": return SelfTest.run(folder: rest.first.map { URL(fileURLWithPath: $0, isDirectory: true) })
        default: print(usage); return command == "--help" ? 0 : 1
        }
    }

    private static func info(_ paths: [String]) -> Int32 {
        var status: Int32 = 0
        for path in paths {
            let url = URL(fileURLWithPath: path)
            do {
                let info = try Probe.info(url)
                print("\(url.lastPathComponent): \(info.containerTitle) · \(info.summary) · \(info.size)")
                for video in info.video {
                    let (w, h) = video.displaySize
                    print("  video #\(video.index): \(video.codecTitle) \(w)×\(h) \(VideoStream.frameRateText(video.frameRate)) \(video.pixelFormat)"
                          + (video.hdr.map { " \($0.rawValue)" } ?? "") + (video.isInterlaced ? " interlaced" : "") + (video.rotation != 0 ? " turned \(video.rotation)°" : ""))
                }
                for audio in info.audio {
                    print("  audio #\(audio.index): \(audio.summary) \(audio.layout ?? "") \(audio.sampleRate) Hz" + (audio.language.map { " [\($0)]" } ?? "")
                          + (audio.title.map { " “\($0)”" } ?? "") + (audio.isDefault ? " default" : "") + (audio.isCommentary ? " commentary" : ""))
                }
                for subtitle in info.subtitles {
                    print("  subtitle #\(subtitle.index): \(subtitle.codec)" + (subtitle.language.map { " [\($0)]" } ?? "")
                          + (subtitle.title.map { " “\($0)”" } ?? "") + (subtitle.looksForced ? " forced" : ""))
                }
                if info.chapterCount > 0 { print("  \(info.chapterCount) chapters") }
            } catch {
                print("\(url.lastPathComponent): \(error.localizedDescription)")
                status = 1
            }
        }
        return status
    }

    private static func convert(_ arguments: [String]) -> Int32 {
        var settings = Preset.builtIn(Preset.defaultID)!.settings
        var presetName = Preset.builtIn(Preset.defaultID)!.name
        var inputs: [URL] = []
        var trim = Trim()
        var dryRun = false
        var index = 0
        func value() -> String? {
            index += 1
            return index < arguments.count ? arguments[index] : nil
        }
        func fail(_ message: String) -> Int32 {
            FileHandle.standardError.write(Data((message + "\n").utf8))
            return 1
        }
        // The preset first, so the other options change it whatever their order.
        if let at = arguments.firstIndex(of: "--preset"), at + 1 < arguments.count {
            let name = arguments[at + 1].lowercased()
            guard let preset = Preset.builtIn.first(where: { $0.id == name || $0.name.lowercased() == name })
                    ?? Preset.builtIn.first(where: { $0.id.hasPrefix(name) || $0.name.lowercased().hasPrefix(name) }) else {
                return fail("Unknown preset \(arguments[at + 1]). See Respool --presets.")
            }
            settings = settings.applying(preset: preset.settings)
            presetName = preset.name
        }
        while index < arguments.count {
            let argument = arguments[index]
            switch argument {
            case "--preset": _ = value()
            case "--out":
                guard let path = value() else { return fail("--out needs a folder.") }
                settings.destination = .folder
                settings.folderPath = URL(fileURLWithPath: path).path
            case "--format":
                guard let v = value(), let container = Container(rawValue: v) else { return fail("--format: mp4, mkv, mov, webm, gif or m4a.") }
                settings.container = container
                if container == .gif { settings.videoCodec = .gif }
            case "--video":
                guard let v = value(), let codec = VideoCodec(rawValue: v) else { return fail("--video: h264, hevc, av1, prores, copy or none.") }
                settings.videoCodec = codec
            case "--hardware": settings.encoder = .hardware
            case "--software": settings.encoder = .software
            case "--quality":
                guard let v = value(), let level = QualityLevel.allCases.first(where: { $0.title.lowercased() == v.lowercased() }) else {
                    return fail("--quality: best, high, good, small or smallest.")
                }
                settings.rateMode = .quality
                settings.quality = level
                settings.customQuality = nil
            case "--crf":
                guard let v = value(), let number = Int(v) else { return fail("--crf needs a number.") }
                settings.rateMode = .quality
                settings.customQuality = number
            case "--size":
                guard let v = value(), let megabytes = Double(v), megabytes > 0 else { return fail("--size needs megabytes.") }
                settings.rateMode = .targetSize
                settings.targetSizeMB = megabytes
            case "--bitrate":
                guard let v = value(), let kbps = Int(v), kbps > 0 else { return fail("--bitrate needs kbps.") }
                settings.rateMode = .bitrate
                settings.videoBitrateKbps = kbps
            case "--peak":
                guard let v = value(), let kbps = Int(v), kbps > 0 else { return fail("--peak needs kbps.") }
                settings.peakBitrateKbps = kbps
            case "--speed":
                guard let v = value(), let speed = Speed(rawValue: v) else { return fail("--speed: faster, balanced or smaller.") }
                settings.speed = speed
            case "--resolution":
                guard let v = value(), let resolution = v == "same" ? .same : Resolution(rawValue: "r" + v.replacingOccurrences(of: "p", with: "")) else {
                    return fail("--resolution: same, 2160, 1440, 1080, 720, 540, 480 or 360.")
                }
                settings.resolution = resolution
            case "--fps":
                guard let v = value(), let cap = v == "same" ? .same : FrameRateCap(rawValue: "fps" + v) else { return fail("--fps: same, 60, 30, 24, 15, 12 or 10.") }
                settings.frameRate = cap
            case "--keep-hdr": settings.hdr = .keep
            case "--sdr": settings.hdr = .toSDR
            case "--8bit": settings.tenBit = false
            case "--crop": settings.cropBlackBars = true
            case "--deinterlace":
                guard let v = value(), let choice = Deinterlace(rawValue: v) else { return fail("--deinterlace: auto, on or off.") }
                settings.deinterlace = choice
            case "--denoise":
                guard let v = value(), let choice = Denoise(rawValue: v) else { return fail("--denoise: off, light, medium or strong.") }
                settings.denoise = choice
            case "--audio":
                guard let v = value(), let codec = AudioCodec(rawValue: v) else { return fail("--audio: aac, opus, ac3, eac3, flac, pcm, copy or none.") }
                settings.audioCodec = codec
            case "--channels":
                guard let v = value() else { return fail("--channels: same, 5.1, stereo or mono.") }
                switch v {
                case "same": settings.audioChannels = .same
                case "5.1": settings.audioChannels = .upTo51
                case "stereo", "2": settings.audioChannels = .stereo
                case "mono", "1": settings.audioChannels = .mono
                default: return fail("--channels: same, 5.1, stereo or mono.")
                }
            case "--audio-bitrate":
                guard let v = value(), let kbps = Int(v), kbps > 0 else { return fail("--audio-bitrate needs kbps.") }
                settings.audioBitrateKbps = kbps
            case "--tracks":
                guard let v = value() else { return fail("--tracks: all, main or languages.") }
                switch v {
                case "all": settings.audioTracks = .all
                case "main": settings.audioTracks = .main
                default:
                    settings.audioTracks = .languages
                    settings.audioLanguages = v
                }
            case "--no-commentary": settings.skipCommentary = true
            case "--dialogue": settings.dialogueBoost = true
            case "--even-volume": settings.evenOutVolume = true
            case "--subs":
                guard let v = value() else { return fail("--subs: keep, none or languages.") }
                switch v {
                case "keep", "all": settings.subtitles = .keep
                case "none": settings.subtitles = .none
                default:
                    settings.subtitles = .languages
                    settings.subtitleLanguages = v
                }
            case "--burn":
                guard let v = value(), let choice = BurnIn(rawValue: v) else { return fail("--burn: forced or first.") }
                settings.burnIn = choice
            case "--start":
                guard let v = value(), let time = Timecode.parse(v) else { return fail("--start needs a time.") }
                trim.start = time
            case "--end":
                guard let v = value(), let time = Timecode.parse(v) else { return fail("--end needs a time.") }
                trim.end = time
            case "--name":
                guard let v = value() else { return fail("--name needs a pattern.") }
                settings.namePattern = v
            case "--replace": settings.collision = .replace
            case "--skip": settings.collision = .skip
            case "--dry-run": dryRun = true
            default:
                if argument.hasPrefix("--") { return fail("Unknown option \(argument).\n\n" + usage) }
                inputs.append(URL(fileURLWithPath: argument))
            }
            index += 1
        }
        let found = VideoFileScanner.scan(inputs)
        guard !found.isEmpty else { return fail("No videos given.") }
        var taken = Set(found.map { OutputPlanner.pathKey($0.url) })
        var status: Int32 = 0
        for file in found {
            do {
                let info = try Probe.info(file.url)
                let planned = OutputPlanner.plannedURL(for: file.url, sourceRoot: file.root, settings: settings, info: info, presetName: presetName)
                guard case .write(let output) = OutputPlanner.resolve(planned, input: file.url, policy: settings.collision, taken: taken) else {
                    print("\(file.url.lastPathComponent): skipped, \(planned.lastPathComponent) exists")
                    continue
                }
                taken.insert(OutputPlanner.pathKey(output))
                if dryRun {
                    let plan = try Planner.plan(input: file.url, output: output, info: info, settings: settings, trim: trim)
                    for pass in plan.passes { print("ffmpeg " + pass.map(quoted).joined(separator: " ")) }
                    for note in plan.notes { print("  note: \(note)") }
                    continue
                }
                var shown = -1
                let outcome = try Converter.convert(input: file.url, info: info, to: output, settings: settings, trim: trim, progress: { report in
                    let percent = Int(report.fraction * 100)
                    if percent != shown {
                        shown = percent
                        FileHandle.standardError.write(Data("\r\(file.url.lastPathComponent): \(percent)%".utf8))
                    }
                })
                FileHandle.standardError.write(Data("\r".utf8))
                print("\(file.url.lastPathComponent) → \(outcome.output.path) (\(ByteCountFormatter.string(fromByteCount: outcome.bytes, countStyle: .file)), \(Int(outcome.seconds)) s)")
                for note in outcome.notes { print("  note: \(note)") }
            } catch {
                FileHandle.standardError.write(Data("\r".utf8))
                print("\(file.url.lastPathComponent): \(error.localizedDescription)")
                status = 1
            }
        }
        return status
    }

    static func quoted(_ argument: String) -> String {
        argument.allSatisfy({ $0.isLetter || $0.isNumber || "-_./:=+,".contains($0) }) ? argument : "'" + argument.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
