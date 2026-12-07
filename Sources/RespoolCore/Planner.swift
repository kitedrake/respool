import Foundation

/// A part of a file to convert, in seconds from its start.
public struct Trim: Codable, Equatable, Sendable {
    public var start: Double?
    public var end: Double?

    public init(start: Double? = nil, end: Double? = nil) {
        self.start = start
        self.end = end
    }

    public var isEmpty: Bool { (start ?? 0) <= 0 && end == nil }
}

/// A rectangle of the picture to keep, in pixels.
public struct CropRect: Equatable, Sendable {
    public var width: Int
    public var height: Int
    public var x: Int
    public var y: Int

    public init(width: Int, height: Int, x: Int, y: Int) {
        self.width = width
        self.height = height
        self.x = x
        self.y = y
    }
}

/// The ffmpeg runs for one conversion and what to tell the user about it.
public struct EncodePlan: Sendable {
    /// Arguments for each ffmpeg run, in order (two for two-pass encodes).
    public var passes: [[String]]
    public var notes: [String]
    /// Seconds of the source being converted.
    public var duration: Double
    public var outputSize: (width: Int, height: Int)?
    public var videoBitrateKbps: Int?
    /// Size the file must stay under, in bytes (Fit a File Size).
    public var targetBytes: Int64?
}

public enum PlanError: LocalizedError, Equatable {
    case nothingToConvert
    case emptyRange
    case tooLong(neededMB: Double)
    case cannotCopy(String)

    public var errorDescription: String? {
        switch self {
        case .nothingToConvert: return "Nothing to convert: these settings keep neither picture nor sound from this file."
        case .emptyRange: return "The end is before the start."
        case .tooLong(let needed):
            return "Too long for that size: this clip needs at least \(ConversionSettings.sizeText((needed).rounded(.up))). Pick a bigger size or shorten it."
        case .cannotCopy(let message): return message
        }
    }
}

/// Turns settings and a probed file into ffmpeg arguments. Pure: it runs nothing, so it is easy to test.
public enum Planner {
    public struct Options: Sendable {
        public var crop: CropRect?
        /// Where two-pass encodes keep their statistics (a path prefix in a temporary folder).
        public var passLogPrefix: String
        /// Multiplies the computed video bit rate (Fit a File Size retries with less when a file came out too big).
        public var bitrateScale: Double
        /// Apple's encoders take a quality number only on Apple silicon.
        public var appleSilicon: Bool

        public init(crop: CropRect? = nil, passLogPrefix: String = NSTemporaryDirectory() + "respool-pass",
                    bitrateScale: Double = 1, appleSilicon: Bool = Planner.isAppleSilicon) {
            self.crop = crop
            self.passLogPrefix = passLogPrefix
            self.bitrateScale = bitrateScale
            self.appleSilicon = appleSilicon
        }
    }

    public static var isAppleSilicon: Bool {
        #if arch(arm64)
        return true
        #else
        var translated: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("sysctl.proc_translated", &translated, &size, nil, 0) == 0 && translated == 1
        #endif
    }

    // MARK: Encoder scales

    /// Constant-quality numbers per level, best to smallest. x264 and x265 use CRF (lower is better); SVT-AV1 its own
    /// CRF (0–63); Apple's encoders a quality from 1 to 100 (higher is better).
    public static func qualityValue(_ codec: VideoCodec, _ level: QualityLevel, hardware: Bool) -> Int {
        let table: [Int]
        switch (codec, hardware) {
        case (.h264, false): table = [18, 20, 23, 26, 29]
        case (.hevc, false): table = [18, 21, 23, 26, 29]
        case (.av1, _): table = [22, 27, 32, 37, 43]
        case (.h264, true): table = [80, 72, 64, 56, 48]
        case (.hevc, true): table = [78, 70, 62, 54, 46]
        default: table = [0, 0, 0, 0, 0]
        }
        return table[level.rawValue]
    }

    static func x264Preset(_ speed: Speed) -> String { ["faster", "medium", "slower"][Speed.allCases.firstIndex(of: speed)!] }
    static func x265Preset(_ speed: Speed) -> String { ["fast", "medium", "slow"][Speed.allCases.firstIndex(of: speed)!] }
    static func svtPreset(_ speed: Speed) -> String { ["10", "7", "5"][Speed.allCases.firstIndex(of: speed)!] }

    /// The fewest bits per pixel per frame that still looks clean when fitting a size, per codec.
    static func minimumBitsPerPixel(_ codec: VideoCodec) -> Double {
        switch codec {
        case .hevc: return 0.032
        case .av1: return 0.026
        default: return 0.045
        }
    }

    // MARK: Plan

    public static func plan(input: URL, output: URL, info: MediaInfo, settings: ConversionSettings, trim: Trim = Trim(),
                            options: Options = Options()) throws -> EncodePlan {
        var notes: [String] = []
        let container = settings.container
        var codec = settings.effectiveVideoCodec
        if container.hasVideo, settings.videoCodec != codec, settings.videoCodec != .none, codec != .gif {
            notes.append("\(container.title) can't hold \(settings.videoCodec.shortTitle) video, so it's \(codec.shortTitle).")
        }
        let audioCodec = settings.effectiveAudioCodec
        if container.hasAudio, settings.audioCodec != audioCodec, settings.audioCodec != .none {
            notes.append("\(container.title) can't hold \(settings.audioCodec.shortTitle) sound, so it's \(audioCodec.shortTitle).")
        }
        let video = container.hasVideo && codec != .none ? info.mainVideo : nil
        if container == .gif && video == nil { throw PlanError.nothingToConvert }
        if video == nil { codec = .none }

        // Time range.
        let start = max(0, min(trim.start ?? 0, info.duration))
        let end = min(trim.end ?? info.duration, info.duration > 0 ? info.duration : (trim.end ?? 0))
        let duration = info.duration > 0 ? end - start : 0
        if info.duration > 0 && duration <= 0.04 { throw PlanError.emptyRange }
        let trimmedEnd = trim.end != nil && end < info.duration - 0.01

        var input0: [String] = ["-hide_banner", "-nostdin", "-y", "-loglevel", "error", "-nostats", "-progress", "pipe:1"]
        if settings.hardwareDecoding, video?.hardwareDecodable == true, codec != .copy, codec != .none { input0 += ["-hwaccel", "videotoolbox"] }
        if start > 0 { input0 += ["-ss", seconds(start)] }
        input0 += ["-i", input.path]
        var shared: [String] = []
        if trimmedEnd { shared += ["-t", seconds(duration)] }

        // Audio and subtitle choices come first: Fit a File Size needs the audio bit rate before it sets the video's.
        var audio = audioPlan(info: info, settings: settings, codec: audioCodec, notes: &notes)
        var subtitleArgs: [String] = []
        var burn: SubtitleStream?
        if container != .gif && container != .m4a {
            let picked = pickSubtitles(info: info, settings: settings, notes: &notes)
            burn = picked.burn
            subtitleArgs = picked.args
        }

        var videoArgs: [String] = []
        var filterGraph: String?
        var outputSize: (width: Int, height: Int)?
        var videoKbps: Int?
        var targetBytes: Int64?
        var twoPass = false
        var colorArgs: [String] = []

        if let video {
            if codec == .copy {
                guard canCopy(video: video.codec, into: container) else {
                    throw PlanError.cannotCopy("\(video.codecTitle) video can't go in \(container.title) untouched. Choose MKV, or convert the picture.")
                }
                videoArgs = ["-map", "0:\(video.index)", "-c:v", "copy"]
                if video.codec == "hevc" && (container == .mp4 || container == .mov) { videoArgs += ["-tag:v", "hvc1"] }
                if start > 0 { notes.append("Copied without re-encoding, so it starts at the nearest keyframe before the start time.") }
                outputSize = video.displaySize
            } else {
                let hardware = settings.usesHardware
                // Size after cropping, as shown (turned, square pixels).
                let rotated = video.rotation == 90 || video.rotation == 270
                let pixelW = options.crop?.width ?? (rotated ? video.height : video.width)
                let pixelH = options.crop?.height ?? (rotated ? video.width : video.height)
                let aspect = rotated ? 1 : video.pixelAspect
                let shownW = Int((Double(pixelW) * aspect).rounded())
                var size = settings.resolution.fit(width: shownW, height: pixelH)
                let rate = settings.frameRate.outputRate(for: video.frameRate)
                let fps = rate ?? (video.frameRate > 0 ? video.frameRate : 30)

                // Bit rate for Fit a File Size and Average Bit Rate.
                if codec != .prores && codec != .gif {
                    switch settings.rateMode {
                    case .quality:
                        if hardware && !options.appleSilicon {
                            videoKbps = estimatedKbps(codec: codec, level: settings.quality, width: size.width, height: size.height, fps: fps)
                            notes.append("On Intel Macs Apple's encoder takes a bit rate, not a quality: \(ConversionSettings.bitrateText(videoKbps!)).")
                        }
                    case .bitrate:
                        videoKbps = max(50, Int(Double(settings.videoBitrateKbps) * options.bitrateScale))
                        twoPass = false
                    case .targetSize:
                        guard duration > 0 else { throw PlanError.emptyRange }
                        let bytes = Int64(settings.targetSizeMB * 1_000_000)
                        targetBytes = bytes
                        // 4% for the container and a margin, since encoders don't hit their target exactly.
                        let budget = Double(bytes) * 8 / 1000 / duration * 0.96
                        audio.fit(budgetKbps: budget)
                        let videoBudget = (budget - Double(audio.totalKbps)) * options.bitrateScale
                        guard videoBudget >= 60 else {
                            let needed = (60 + Double(max(audio.minimumKbps, 0))) * duration / 8 / 1000 / 0.96
                            throw PlanError.tooLong(neededMB: needed)
                        }
                        videoKbps = Int(videoBudget)
                        // A picture too big for the bits looks blocky: step down until each pixel gets enough.
                        let floor = minimumBitsPerPixel(codec)
                        let steps: [Resolution] = [.r720, .r540, .r480, .r360]
                        var chosen = size
                        for step in steps {
                            let bpp = videoBudget * 1000 / (Double(chosen.width * chosen.height) * fps)
                            if bpp >= floor { break }
                            let smaller = step.fit(width: shownW, height: pixelH)
                            if smaller.width * smaller.height < chosen.width * chosen.height { chosen = smaller }
                        }
                        if chosen != size {
                            notes.append("Made \(min(chosen.width, chosen.height))p so it fits in \(ConversionSettings.sizeText(settings.targetSizeMB)) without a blocky picture.")
                            size = chosen
                        }
                        twoPass = !hardware && (codec == .h264 || codec == .hevc)
                    }
                }
                outputSize = size

                // Picture filters, in order: deinterlace, crop, resize, frame rate, denoise, HDR, pixel format.
                var chain: [String] = []
                if settings.deinterlace == .on || (settings.deinterlace == .auto && video.isInterlaced) {
                    chain.append("bwdif=mode=send_frame")
                    if settings.deinterlace == .auto { notes.append("Deinterlaced.") }
                }
                if let crop = options.crop {
                    chain.append("crop=\(crop.width):\(crop.height):\(crop.x):\(crop.y)")
                }
                if size.width != pixelW || size.height != pixelH || abs(aspect - 1) > 0.001 {
                    chain.append("scale=\(size.width):\(size.height):flags=lanczos")
                    chain.append("setsar=1")
                }
                if let rate { chain.append("fps=\(rateText(rate))") }
                switch settings.denoise {
                case .off: break
                case .light: chain.append("hqdn3d=1.5:1.5:4:4")
                case .medium: chain.append("hqdn3d=3:2.5:6:5")
                case .strong: chain.append("hqdn3d=5:4:9:8")
                }

                let tenBit = settings.tenBit && codec.canBeTenBit
                var keepHDR = false
                if let hdr = video.hdr {
                    let canKeep = codec.canBeTenBit || codec == .prores
                    keepHDR = settings.hdr == .keep && canKeep && !video.isDolbyVisionOnly
                    if settings.hdr == .keep && !canKeep {
                        notes.append("\(codec.shortTitle) can't carry HDR, so it's converted to normal colour.")
                    }
                    if video.isDolbyVisionOnly {
                        notes.append("Dolby Vision without an HDR10 picture underneath: colours may look off, since only Dolby Vision players read its colour layer.")
                    } else if hdr == .dolbyVision && keepHDR {
                        notes.append("The Dolby Vision layer is dropped; the HDR10 picture underneath is kept.")
                    }
                    if keepHDR {
                        let transfer = video.colorTransfer == "arib-std-b67" ? "arib-std-b67" : "smpte2084"
                        colorArgs = ["-color_primaries", "bt2020", "-color_trc", transfer, "-colorspace", "bt2020nc"]
                        if codec != .prores && !tenBit { notes.append("HDR needs 10-bit, so 10-bit is used.") }
                    } else {
                        notes.append("\(hdr == .hlg ? "HLG" : "HDR") converted to normal colour (SDR).")
                        chain.append(contentsOf: toneMap)
                        colorArgs = ["-color_primaries", "bt709", "-color_trc", "bt709", "-colorspace", "bt709"]
                    }
                }
                let pixelFormat = pixelFormat(codec: codec, hardware: hardware, tenBit: tenBit || keepHDR && codec != .prores)
                if codec == .gif {
                    chain.append("split[a][b];[a]palettegen=max_colors=\(max(2, min(256, settings.gifColors))):stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=3:diff_mode=rectangle")
                } else if let pixelFormat {
                    chain.append("format=\(pixelFormat)")
                }

                // Burned-in picture subtitles go over the finished picture: the subtitle image is cropped and resized
                // the same way first.
                if let burn {
                    var subChain: [String] = []
                    let baseW = rotated ? video.height : video.width, baseH = rotated ? video.width : video.height
                    if let w = burn.width, let h = burn.height, (w != baseW || h != baseH), w > 0, h > 0 {
                        subChain.append("scale=\(baseW):\(baseH)")
                    }
                    if let crop = options.crop { subChain.append("crop=\(crop.width):\(crop.height):\(crop.x):\(crop.y)") }
                    if size.width != pixelW || size.height != pixelH { subChain.append("scale=\(size.width):\(size.height)") }
                    let subPart = subChain.isEmpty ? "null" : subChain.joined(separator: ",")
                    let tail = pixelFormat.map { ",format=\($0)" } ?? ""
                    filterGraph = "[0:\(video.index)]\(chain.joined(separator: ","))[base];[0:\(burn.index)]\(subPart)[sub];[base][sub]overlay=eof_action=pass\(tail)[v]"
                } else {
                    filterGraph = "[0:\(video.index)]\(chain.isEmpty ? "null" : chain.joined(separator: ","))[v]"
                }

                videoArgs = ["-map", "[v]"] + encoderArgs(codec: codec, settings: settings, hardware: hardware, tenBit: tenBit || keepHDR,
                                                          keepHDR: keepHDR, container: container, appleSilicon: options.appleSilicon,
                                                          kbps: videoKbps, twoPass: twoPass) + colorArgs
            }
        }

        if videoArgs.isEmpty && audio.args.isEmpty { throw PlanError.nothingToConvert }

        var muxArgs: [String] = []
        muxArgs += ["-map_metadata", settings.keepMetadata ? "0" : "-1"]
        let chapters = settings.keepChapters && [.mp4, .mkv, .mov, .m4a, .webm].contains(container)
        muxArgs += ["-map_chapters", chapters ? "0" : "-1"]
        if !settings.keepMetadata { muxArgs += ["-fflags", "+bitexact"] }
        switch container {
        case .mp4, .mov, .m4a: muxArgs += ["-movflags", "+faststart"]
        default: break
        }
        if start > 0 && !subtitleArgs.isEmpty && (container == .mkv || container == .webm) {
            // A subtitle showing at the start time begins before it; by default Matroska would shift every stream later
            // to make room. This starts that subtitle at zero instead.
            muxArgs += ["-avoid_negative_ts", "disabled"]
        }
        if audio.needsStrict { muxArgs += ["-strict", "experimental"] }
        muxArgs += ["-f", muxer(container)]

        let filterArgs = filterGraph.map { ["-filter_complex", $0] } ?? []
        let main = input0 + filterArgs + videoArgs + audio.args + subtitleArgs + shared + muxArgs + [output.path]
        var passes: [[String]] = [main]
        if twoPass {
            let first = input0 + filterArgs + passArgs(videoArgs, pass: 1, codec: codec, prefix: options.passLogPrefix) + ["-an", "-sn", "-dn"]
                + shared + ["-f", "null", "/dev/null"]
            let second = input0 + filterArgs + passArgs(videoArgs, pass: 2, codec: codec, prefix: options.passLogPrefix) + audio.args
                + subtitleArgs + shared + muxArgs + [output.path]
            passes = [first, second]
        }
        return EncodePlan(passes: passes, notes: notes, duration: duration, outputSize: outputSize, videoBitrateKbps: videoKbps,
                          targetBytes: targetBytes)
    }

    // MARK: Video

    /// HDR to SDR: to linear light, BT.709 primaries, Hable's curve (keeps highlights), back to BT.709.
    static let toneMap = ["zscale=t=linear:npl=100", "format=gbrpf32le", "zscale=p=bt709", "tonemap=tonemap=hable:desat=0",
                          "zscale=t=bt709:m=bt709:r=tv"]

    static func pixelFormat(codec: VideoCodec, hardware: Bool, tenBit: Bool) -> String? {
        switch codec {
        case .h264: return hardware ? "nv12" : "yuv420p"
        case .hevc: return hardware ? (tenBit ? "p010le" : "nv12") : (tenBit ? "yuv420p10le" : "yuv420p")
        case .av1: return tenBit ? "yuv420p10le" : "yuv420p"
        case .prores: return "yuv422p10le"
        default: return nil
        }
    }

    static func encoderArgs(codec: VideoCodec, settings: ConversionSettings, hardware: Bool, tenBit: Bool, keepHDR: Bool,
                            container: Container, appleSilicon: Bool, kbps: Int?, twoPass: Bool) -> [String] {
        let level = settings.quality
        let quality = settings.customQuality ?? qualityValue(codec, level, hardware: hardware)
        var args: [String] = []
        var rate: [String] = []
        if let kbps {
            rate = ["-b:v", "\(kbps)k"]
            if !hardware && !twoPass && settings.rateMode != .quality {
                rate += ["-maxrate", "\(kbps * 3 / 2)k", "-bufsize", "\(kbps * 3)k"]
            }
        } else if codec != .prores && codec != .gif {
            rate = hardware ? ["-q:v", "\(quality)"] : ["-crf", "\(quality)"]
            if let peak = settings.peakBitrateKbps, !hardware {
                rate += ["-maxrate", "\(peak)k", "-bufsize", "\(peak * 2)k"]
            }
        }
        let tag = (container == .mp4 || container == .mov) ? ["-tag:v", "hvc1"] : []
        switch codec {
        case .h264:
            args = hardware ? ["-c:v", "h264_videotoolbox", "-allow_sw", "1", "-profile:v", "high"]
                            : ["-c:v", "libx264", "-preset", x264Preset(settings.speed), "-profile:v", "high"]
            args += rate
        case .hevc:
            if hardware {
                args = ["-c:v", "hevc_videotoolbox", "-allow_sw", "1", "-profile:v", tenBit ? "main10" : "main"] + tag + rate
            } else {
                var params = "log-level=error"
                if keepHDR { params += ":hdr10-opt=1:repeat-headers=1" }
                args = ["-c:v", "libx265", "-preset", x265Preset(settings.speed)] + tag + rate + ["-x265-params", params]
            }
        case .av1:
            args = ["-c:v", "libsvtav1", "-preset", svtPreset(settings.speed)] + rate + ["-svtav1-params", "tune=0"]
        case .prores:
            args = ["-c:v", "prores_ks", "-profile:v", "\(ProResProfile(level).rawValue)", "-vendor", "apl0"]
        case .gif:
            args = ["-c:v", "gif", "-loop", "0"]
        default:
            break
        }
        return args
    }

    /// The same video arguments for one pass of a two-pass encode.
    static func passArgs(_ videoArgs: [String], pass: Int, codec: VideoCodec, prefix: String) -> [String] {
        var args = videoArgs
        if codec == .hevc, let index = args.firstIndex(of: "-x265-params"), index + 1 < args.count {
            args[index + 1] += ":pass=\(pass):stats=\(prefix)-x265.log"
        } else {
            args += ["-pass", "\(pass)", "-passlogfile", prefix]
        }
        return args
    }

    static func estimatedKbps(codec: VideoCodec, level: QualityLevel, width: Int, height: Int, fps: Double) -> Int {
        let bpp = [0.15, 0.11, 0.08, 0.06, 0.045][level.rawValue] * (codec == .hevc ? 0.7 : 1)
        return max(300, Int(Double(width * height) * fps * bpp / 1000))
    }

    static func canCopy(video codec: String, into container: Container) -> Bool {
        switch container {
        case .mkv: return true
        case .mp4: return ["h264", "hevc", "av1", "mpeg4", "mpeg2video", "vp9"].contains(codec)
        case .mov: return ["h264", "hevc", "mpeg4", "mpeg2video", "prores", "mjpeg", "dnxhd"].contains(codec)
        case .webm: return ["av1", "vp9", "vp8"].contains(codec)
        case .gif: return codec == "gif"
        case .m4a: return false
        }
    }

    static func canCopy(audio codec: String, into container: Container) -> Bool {
        switch container {
        case .mkv: return true
        case .mp4: return ["aac", "mp3", "ac3", "eac3", "alac", "opus"].contains(codec)
        case .mov: return ["aac", "mp3", "ac3", "eac3", "alac"].contains(codec) || codec.hasPrefix("pcm_")
        case .m4a: return ["aac", "alac", "ac3", "eac3"].contains(codec)
        case .webm: return ["opus", "vorbis"].contains(codec)
        case .gif: return false
        }
    }

    static func muxer(_ container: Container) -> String {
        switch container {
        case .mp4: return "mp4"
        case .mkv: return "matroska"
        case .mov: return "mov"
        case .webm: return "webm"
        case .gif: return "gif"
        case .m4a: return "ipod"
        }
    }

    static func seconds(_ value: Double) -> String { String(format: "%.3f", value) }

    /// A frame rate for ffmpeg; NTSC rates as exact fractions (30000/1001).
    static func rateText(_ rate: Double) -> String {
        let ntsc = rate * 1.001
        if abs(ntsc - ntsc.rounded()) < 0.01 && abs(rate - rate.rounded()) > 0.01 { return "\(Int(ntsc.rounded()) * 1000)/1001" }
        if abs(rate - rate.rounded()) < 0.001 { return "\(Int(rate.rounded()))" }
        return String(format: "%.4f", rate)
    }

    // MARK: Audio

    struct AudioPlan {
        struct Track {
            var source: AudioStream
            var codec: AudioCodec?   // nil: copied
            var channels: Int
            var kbps: Int?
            var filters: [String]
            var title: String?
        }
        var tracks: [Track] = []
        var needsStrict = false
        /// MP4 and MOV keep a track's name as its handler name; players show that.
        var namesAsHandlers = false

        var totalKbps: Int { tracks.reduce(0) { $0 + ($1.kbps ?? ($1.codec == nil ? ($1.source.bitRate ?? 0) / 1000 : 0)) } }
        var minimumKbps: Int { tracks.count * 32 }

        /// Fit a File Size: sound takes at most a fifth of the budget, down to 32 kbps a track.
        mutating func fit(budgetKbps: Double) {
            guard !tracks.isEmpty else { return }
            let share = budgetKbps * 0.2 / Double(tracks.count)
            for index in tracks.indices where tracks[index].codec != nil {
                if let kbps = tracks[index].kbps, Double(kbps) > share {
                    let allowed = [32, 40, 48, 56, 64, 80, 96, 112, 128].last { Double($0) <= share } ?? 32
                    tracks[index].kbps = Planner.snapped(allowed, codec: tracks[index].codec!)
                }
            }
        }

        var args: [String] {
            var args: [String] = []
            for (j, track) in tracks.enumerated() {
                args += ["-map", "0:\(track.source.index)"]
                if namesAsHandlers, let name = track.title ?? track.source.title {
                    args += ["-metadata:s:a:\(j)", "handler_name=\(name)"]
                }
                guard let codec = track.codec else {
                    args += ["-c:a:\(j)", "copy"]
                    args += ["-disposition:a:\(j)", j == 0 ? "default" : "0"]
                    continue
                }
                args += ["-c:a:\(j)", Planner.encoderName(codec, sourceBits: track.source.codec)]
                if let kbps = track.kbps { args += ["-b:a:\(j)", "\(kbps)k"] }
                if track.channels != track.source.channels && !track.filters.contains(where: { $0.hasPrefix("pan=") }) {
                    args += ["-ac:a:\(j)", "\(track.channels)"]
                }
                if codec == .opus {
                    args += ["-ar:a:\(j)", "48000"]
                    if track.channels > 2 { args += ["-mapping_family:a:\(j)", "1"] }
                } else if codec != .flac && codec != .pcm && track.source.sampleRate > 48000 {
                    args += ["-ar:a:\(j)", "48000"]
                }
                if !track.filters.isEmpty { args += ["-filter:a:\(j)", track.filters.joined(separator: ",")] }
                if let title = track.title { args += ["-metadata:s:a:\(j)", "title=\(title)"] }
                args += ["-disposition:a:\(j)", j == 0 ? "default" : "0"]
            }
            return args
        }
    }

    static func encoderName(_ codec: AudioCodec, sourceBits: String) -> String {
        switch codec {
        case .aac: return "aac_at"
        case .opus: return "libopus"
        case .ac3: return "ac3"
        case .eac3: return "eac3"
        case .flac: return "flac"
        case .pcm: return ["pcm_s16le", "pcm_s16be"].contains(sourceBits) ? "pcm_s16le" : "pcm_s24le"
        case .copy, .none: return "copy"
        }
    }

    static func snapped(_ kbps: Int, codec: AudioCodec) -> Int {
        switch codec {
        case .ac3, .eac3:
            let allowed = [32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 384, 448, 512, 576, 640]
            return allowed.min { abs($0 - kbps) < abs($1 - kbps) }!
        case .opus: return max(6, min(510, kbps))
        case .aac: return max(24, min(512, kbps))
        default: return kbps
        }
    }

    static func audioPlan(info: MediaInfo, settings: ConversionSettings, codec: AudioCodec, notes: inout [String]) -> AudioPlan {
        var plan = AudioPlan()
        plan.namesAsHandlers = [.mp4, .mov, .m4a].contains(settings.container)
        guard settings.container.hasAudio, codec != .none, !info.audio.isEmpty else { return plan }
        var candidates = info.audio
        if settings.skipCommentary {
            let plain = candidates.filter { !$0.isCommentary }
            if !plain.isEmpty { candidates = plain }
        }
        let main = candidates.first(where: \.isDefault) ?? candidates[0]
        var chosen: [AudioStream]
        switch settings.audioTracks {
        case .all: chosen = candidates
        case .main: chosen = [main]
        case .languages:
            let wanted = Languages.list(settings.audioLanguages)
            chosen = candidates.filter { Languages.matches($0.language, wanted) }
            if chosen.isEmpty {
                chosen = [main]
                if !wanted.isEmpty { notes.append("No sound in \(wanted.joined(separator: ", ")); kept the main track.") }
            }
        }
        // The main track first, so it plays by default.
        if let first = chosen.firstIndex(of: main), first > 0 { chosen.insert(chosen.remove(at: first), at: 0) }
        if settings.container == .m4a { chosen = Array(chosen.prefix(1)) }

        for source in chosen {
            var track = AudioPlan.Track(source: source, codec: codec, channels: source.channels, kbps: nil, filters: [], title: nil)
            if codec == .copy {
                if canCopy(audio: source.codec, into: settings.container) {
                    track.codec = nil
                    plan.tracks.append(track)
                    continue
                }
                let fallback: AudioCodec = settings.container == .webm ? .opus : .aac
                track.codec = fallback
                track.channels = min(source.channels, 6)
                let lost = source.isAtmos ? " (the Atmos height layer is lost)" : ""
                notes.append("\(source.summary) can't go in \(settings.container.title) as it is, so it's \(fallback.title) \(AudioStream.channelTitle(track.channels))\(lost).")
            }
            let encoder = track.codec!
            var channels = source.channels
            switch settings.audioChannels {
            case .same: break
            case .upTo51: channels = min(channels, 6)
            case .stereo: channels = min(channels, 2)
            case .mono: channels = 1
            }
            if codec == .copy { channels = track.channels }
            if encoder == .ac3 || encoder == .eac3 { channels = min(channels, 6) }
            track.channels = channels
            if encoder.hasBitrate || codec == .copy {
                let base = codec == .copy ? 160 : settings.audioBitrateKbps
                let scaled: Double
                switch channels {
                case 1: scaled = Double(base) * 0.6
                case 2: scaled = Double(base)
                default: scaled = Double(base) * Double(channels) / 3
                }
                track.kbps = snapped(Int(scaled.rounded()), codec: encoder)
            }
            if channels == 2 && source.channels >= 6 && settings.dialogueBoost, let pan = dialogueDownmix(source.layout) {
                track.filters.append(pan)
            }
            if settings.evenOutVolume {
                track.filters.append("loudnorm=I=-16:LRA=7:TP=-1.5")
                track.filters.append("aresample=48000")
            }
            if encoder == .flac && (settings.container == .mp4 || settings.container == .mov) { plan.needsStrict = true }
            if let title = source.title, describesFormat(title) {
                track.title = [source.languageName, AudioStream.channelTitle(channels).capitalized, encoder.shortTitle]
                    .compactMap { $0 }.joined(separator: " · ")
            }
            plan.tracks.append(track)
        }
        return plan
    }

    /// A stereo mix that keeps dialogue clear: the centre channel at full level, the sides and surrounds at 30 %, the
    /// low-frequency channel left out. The "<" makes ffmpeg scale the gains so the mix can't clip.
    static func dialogueDownmix(_ layout: String?) -> String? {
        let layout = (layout ?? "").lowercased()
        let surroundLeft: [String], surroundRight: [String]
        switch layout {
        case "5.1", "5.0": surroundLeft = ["BL"]; surroundRight = ["BR"]
        case "5.1(side)", "5.0(side)": surroundLeft = ["SL"]; surroundRight = ["SR"]
        case "7.1", "7.1(wide)", "7.1(wide-side)": surroundLeft = ["BL", "SL"]; surroundRight = ["BR", "SR"]
        case "6.1": surroundLeft = ["SL"]; surroundRight = ["SR"]
        default: return nil
        }
        let left = (["FC", "0.30*FL"] + surroundLeft.map { "0.30*\($0)" }).joined(separator: "+")
        let right = (["FC", "0.30*FR"] + surroundRight.map { "0.30*\($0)" }).joined(separator: "+")
        return "pan=stereo|FL<\(left)|FR<\(right)"
    }

    /// Titles like "TrueHD Atmos 7.1" describe the old format and would be wrong after converting.
    static func describesFormat(_ title: String) -> Bool {
        let words = ["truehd", "atmos", "dts", "dolby", "ac3", "ac-3", "e-ac-3", "eac3", "dd+", "dd5", "ddp", "flac", "pcm", "lpcm",
                     "7.1", "5.1", "2.0", "stereo", "surround", "aac", "opus", "kbps", "mono"]
        let lower = title.lowercased()
        return words.contains { lower.contains($0) }
    }

    // MARK: Subtitles

    static func pickSubtitles(info: MediaInfo, settings: ConversionSettings, notes: inout [String]) -> (args: [String], burn: SubtitleStream?) {
        let container = settings.container
        var kept: [SubtitleStream]
        switch settings.subtitles {
        case .keep: kept = info.subtitles
        case .none: kept = []
        case .languages:
            let wanted = Languages.list(settings.subtitleLanguages)
            kept = info.subtitles.filter { Languages.matches($0.language, wanted) }
        }
        var burn: SubtitleStream?
        if settings.container.hasVideo && settings.effectiveVideoCodec != .copy && settings.effectiveVideoCodec != .none {
            let pool = settings.subtitles == .languages ? kept : info.subtitles
            switch settings.burnIn {
            case .none: break
            case .forced: burn = pool.first(where: \.looksForced)
            case .first: burn = (settings.subtitles == .none ? info.subtitles : kept).first
            }
            if let candidate = burn, !candidate.isImage {
                notes.append("Text subtitles can't be burned in yet; \(candidate.languageLabel) is kept as a track instead.")
                if !kept.contains(candidate) { kept.append(candidate) }
                burn = nil
            }
            if let burn {
                kept.removeAll { $0 == burn }
                notes.append("Burned in \(burn.languageLabel) subtitles.")
            }
        }
        var args: [String] = []
        var droppedPictures = 0
        var k = 0
        for subtitle in kept {
            let codec: String?
            switch container {
            case .mkv: codec = "copy"
            case .mp4, .mov: codec = subtitle.isText ? "mov_text" : nil
            case .webm: codec = subtitle.isText ? "webvtt" : nil
            default: codec = nil
            }
            guard let codec else {
                if subtitle.isImage { droppedPictures += 1 }
                continue
            }
            args += ["-map", "0:\(subtitle.index)", "-c:s:\(k)", codec]
            if container == .mp4 || container == .mov, let name = subtitle.title ?? Languages.name(subtitle.language) {
                args += ["-metadata:s:s:\(k)", "handler_name=\(name)"]
            }
            k += 1
        }
        if droppedPictures > 0 {
            let tracks = droppedPictures == 1 ? "1 picture subtitle track (Blu-ray or DVD)" : "\(droppedPictures) picture subtitle tracks (Blu-ray or DVD)"
            notes.append("\(tracks) can't go in \(container.title); choose MKV to keep them, or burn in the forced ones.")
        }
        if container == .mkv && kept.contains(where: { ["ass", "ssa"].contains($0.codec) }) && info.attachmentCount > 0 {
            args += ["-map", "0:t?"]
        }
        return (args, burn)
    }
}

extension SubtitleStream {
    var languageLabel: String { Languages.name(language) ?? title ?? "the" }
}
