import Foundation

/// What ffprobe says about a file: its streams and the facts conversions depend on.
public struct MediaInfo: Sendable, Equatable {
    public var formatName: String
    /// The MP4 family's major brand ("qt", "isom", "M4A"…), which tells a MOV from an MP4.
    public var brand: String?
    public var duration: Double
    public var size: Int64
    public var bitRate: Int?
    public var title: String?
    public var video: [VideoStream]
    public var audio: [AudioStream]
    public var subtitles: [SubtitleStream]
    public var chapterCount: Int
    public var attachmentCount: Int

    public init(formatName: String = "", duration: Double = 0, size: Int64 = 0, bitRate: Int? = nil, title: String? = nil,
                video: [VideoStream] = [], audio: [AudioStream] = [], subtitles: [SubtitleStream] = [],
                chapterCount: Int = 0, attachmentCount: Int = 0) {
        self.formatName = formatName
        self.duration = duration
        self.size = size
        self.bitRate = bitRate
        self.title = title
        self.video = video
        self.audio = audio
        self.subtitles = subtitles
        self.chapterCount = chapterCount
        self.attachmentCount = attachmentCount
    }

    /// The picture to convert: the first video stream that isn't cover art.
    public var mainVideo: VideoStream? { video.first { !$0.isCoverArt } }

    /// "MKV", "MP4"… from the demuxer's name.
    public var containerTitle: String {
        let names = formatName.split(separator: ",").map(String.init)
        if names.contains("matroska") { return "MKV" }
        if names.contains("mov") || names.contains("mp4") {
            switch brand {
            case "qt": return "MOV"
            case "M4A", "M4B": return "M4A"
            default: return "MP4"
            }
        }
        let known = ["avi": "AVI", "webm": "WebM", "mpegts": "MPEG-TS", "mpeg": "MPEG", "flv": "FLV", "asf": "WMV",
                     "gif": "GIF", "ogg": "Ogg", "wav": "WAV", "mp3": "MP3", "flac": "FLAC", "aac": "AAC"]
        for name in names { if let title = known[name] { return title } }
        return (names.first ?? "?").uppercased()
    }

    /// One line for a list row, e.g. "4K HDR10 HEVC · 23.976 fps · TrueHD Atmos 7.1 + 2 more · 2 h 11 min".
    public var summary: String {
        var parts: [String] = []
        if let video = mainVideo {
            parts.append(video.summary)
        } else if !audio.isEmpty {
            parts.append("Audio only")
        }
        if let first = audio.first {
            parts.append(first.summary + (audio.count > 1 ? " + \(audio.count - 1) more" : ""))
        }
        if !subtitles.isEmpty { parts.append(subtitles.count == 1 ? "1 subtitle" : "\(subtitles.count) subtitles") }
        parts.append(Self.durationText(duration))
        return parts.joined(separator: " · ")
    }

    public static func durationText(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0 s" }
        let total = Int(seconds.rounded())
        if total < 60 { return seconds < 10 ? String(format: "%.1f s", seconds) : "\(total) s" }
        let hours = total / 3600, minutes = (total % 3600) / 60, secs = total % 60
        if hours > 0 { return "\(hours) h \(minutes) min" }
        return secs == 0 ? "\(minutes) min" : "\(minutes) min \(secs) s"
    }
}

public enum HDRKind: String, Sendable, Equatable {
    case hdr10 = "HDR10", hlg = "HLG", dolbyVision = "Dolby Vision"
}

public struct VideoStream: Sendable, Equatable {
    public var index: Int
    public var codec: String
    public var profile: String?
    public var width: Int
    public var height: Int
    /// Sample aspect ratio (width of a pixel / its height); 1 for square pixels.
    public var pixelAspect: Double
    /// Degrees the picture is turned when shown (phone videos), 0, 90, 180 or 270.
    public var rotation: Int
    public var frameRate: Double
    public var pixelFormat: String
    public var bitDepth: Int
    public var colorTransfer: String?
    public var colorPrimaries: String?
    public var colorSpace: String?
    public var fieldOrder: String?
    public var dolbyVisionProfile: Int?
    /// Dolby Vision's base-layer compatibility: 1 = HDR10, 2 = SDR, 4 = HLG, 0 = none (profile 5).
    public var dolbyVisionCompatibility: Int?
    public var isCoverArt: Bool
    public var bitRate: Int?

    public init(index: Int = 0, codec: String = "h264", profile: String? = nil, width: Int = 1920, height: Int = 1080,
                pixelAspect: Double = 1, rotation: Int = 0, frameRate: Double = 30, pixelFormat: String = "yuv420p",
                bitDepth: Int = 8, colorTransfer: String? = nil, colorPrimaries: String? = nil, colorSpace: String? = nil,
                fieldOrder: String? = nil, dolbyVisionProfile: Int? = nil, dolbyVisionCompatibility: Int? = nil,
                isCoverArt: Bool = false, bitRate: Int? = nil) {
        self.index = index
        self.codec = codec
        self.profile = profile
        self.width = width
        self.height = height
        self.pixelAspect = pixelAspect
        self.rotation = rotation
        self.frameRate = frameRate
        self.pixelFormat = pixelFormat
        self.bitDepth = bitDepth
        self.colorTransfer = colorTransfer
        self.colorPrimaries = colorPrimaries
        self.colorSpace = colorSpace
        self.fieldOrder = fieldOrder
        self.dolbyVisionProfile = dolbyVisionProfile
        self.dolbyVisionCompatibility = dolbyVisionCompatibility
        self.isCoverArt = isCoverArt
        self.bitRate = bitRate
    }

    public var hdr: HDRKind? {
        if let profile = dolbyVisionProfile, profile > 0 { return .dolbyVision }
        switch colorTransfer {
        case "smpte2084": return .hdr10
        case "arib-std-b67": return .hlg
        default: return nil
        }
    }

    /// Dolby Vision without an HDR10, HLG or SDR picture underneath (profile 5): its colours only come out right in a
    /// Dolby Vision player.
    public var isDolbyVisionOnly: Bool {
        guard let profile = dolbyVisionProfile else { return false }
        return profile == 5 || (dolbyVisionCompatibility ?? 1) == 0
    }

    public var isInterlaced: Bool { ["tt", "bb", "tb", "bt"].contains(fieldOrder ?? "") }

    /// The size the picture is shown at: turned for phone videos, stretched for non-square pixels.
    public var displaySize: (width: Int, height: Int) {
        var w = Double(width) * (pixelAspect > 0 ? pixelAspect : 1), h = Double(height)
        if rotation == 90 || rotation == 270 { swap(&w, &h) }
        return (Int(w.rounded()), Int(h.rounded()))
    }

    public var codecTitle: String { Self.codecTitle(codec) }

    /// Whether to read this stream with Apple's hardware decoder: 8-bit H.264 and 8- or 10-bit HEVC in 4:2:0. With
    /// anything else (ProRes on a Mac without a ProRes decoder, 4:2:2 or 4:4:4 footage) it can fail, and FFmpeg can
    /// then wait forever instead of stopping.
    public var hardwareDecodable: Bool {
        switch codec {
        case "h264": return ["yuv420p", "yuvj420p"].contains(pixelFormat)
        case "hevc": return ["yuv420p", "yuvj420p", "yuv420p10le"].contains(pixelFormat)
        default: return false
        }
    }

    public static func codecTitle(_ codec: String) -> String {
        switch codec {
        case "h264": return "H.264"
        case "hevc": return "HEVC"
        case "av1": return "AV1"
        case "vp9": return "VP9"
        case "vp8": return "VP8"
        case "prores": return "ProRes"
        case "mpeg2video": return "MPEG-2"
        case "mpeg4": return "MPEG-4"
        case "msmpeg4v3": return "DivX 3"
        case "vc1", "wmv3": return "VC-1"
        case "mjpeg": return "Motion JPEG"
        case "gif": return "GIF"
        case "dnxhd": return "DNxHD"
        default: return codec.uppercased()
        }
    }

    /// "4K", "1080p", "720p"… from the shown size.
    public var sizeTitle: String {
        let (w, h) = displaySize
        let long = max(w, h), short = min(w, h)
        if long >= 3800 || short >= 2100 { return "4K" }
        if long >= 2500 || short >= 1400 { return "1440p" }
        if long >= 1900 || short >= 1000 { return "1080p" }
        if long >= 1200 || short >= 700 { return "720p" }
        return "\(w)×\(h)"
    }

    public var summary: String {
        var parts = [sizeTitle]
        if let hdr { parts.append(hdr == .dolbyVision && !isDolbyVisionOnly && dolbyVisionCompatibility == 1 ? "Dolby Vision/HDR10" : hdr.rawValue) }
        parts.append(codecTitle)
        var text = parts.joined(separator: " ")
        if frameRate > 0 { text += " · " + Self.frameRateText(frameRate) + (isInterlaced ? "i" : "") }
        return text
    }

    public static func frameRateText(_ fps: Double) -> String {
        let rounded = (fps * 1000).rounded() / 1000
        if abs(rounded - rounded.rounded()) < 0.001 { return "\(Int(rounded.rounded())) fps" }
        return String(format: "%.3f", rounded).replacingOccurrences(of: #"0+$"#, with: "", options: .regularExpression) + " fps"
    }
}

public struct AudioStream: Sendable, Equatable {
    public var index: Int
    public var codec: String
    public var profile: String?
    public var channels: Int
    public var layout: String?
    public var sampleRate: Int
    public var language: String?
    public var title: String?
    public var isDefault: Bool
    public var isCommentary: Bool
    public var bitRate: Int?

    public init(index: Int = 1, codec: String = "aac", profile: String? = nil, channels: Int = 2, layout: String? = "stereo",
                sampleRate: Int = 48000, language: String? = nil, title: String? = nil, isDefault: Bool = false,
                isCommentary: Bool = false, bitRate: Int? = nil) {
        self.index = index
        self.codec = codec
        self.profile = profile
        self.channels = channels
        self.layout = layout
        self.sampleRate = sampleRate
        self.language = language
        self.title = title
        self.isDefault = isDefault
        self.isCommentary = isCommentary
        self.bitRate = bitRate
    }

    public var isAtmos: Bool { (profile ?? "").localizedCaseInsensitiveContains("atmos") }

    public var codecTitle: String {
        switch codec {
        case "truehd": return "TrueHD"
        case "eac3": return "E-AC-3"
        case "ac3": return "AC-3"
        case "dts": return (profile ?? "").contains("MA") ? "DTS-HD MA" : (profile ?? "").contains("HRA") ? "DTS-HD" : (profile ?? "").contains("X") ? "DTS:X" : "DTS"
        case "aac": return "AAC"
        case "opus": return "Opus"
        case "vorbis": return "Vorbis"
        case "flac": return "FLAC"
        case "alac": return "Apple Lossless"
        case "mp3": return "MP3"
        case "mp2": return "MP2"
        case let pcm where pcm.hasPrefix("pcm_"): return "PCM"
        default: return codec.uppercased()
        }
    }

    public var channelTitle: String { Self.channelTitle(channels) }

    public static func channelTitle(_ channels: Int) -> String {
        switch channels {
        case 1: return "mono"
        case 2: return "stereo"
        case 3: return "2.1"
        case 6: return "5.1"
        case 7: return "6.1"
        case 8: return "7.1"
        default: return "\(channels) ch"
        }
    }

    public var summary: String { "\(codecTitle)\(isAtmos ? " Atmos" : "") \(channelTitle)" }

    /// Language name for the user, e.g. "English", from the stream's ISO 639 code.
    public var languageName: String? { Languages.name(language) }
}

public struct SubtitleStream: Sendable, Equatable {
    public var index: Int
    public var codec: String
    public var language: String?
    public var title: String?
    public var isDefault: Bool
    public var isForced: Bool
    public var width: Int?
    public var height: Int?

    public init(index: Int = 2, codec: String = "subrip", language: String? = nil, title: String? = nil, isDefault: Bool = false,
                isForced: Bool = false, width: Int? = nil, height: Int? = nil) {
        self.index = index
        self.codec = codec
        self.language = language
        self.title = title
        self.isDefault = isDefault
        self.isForced = isForced
        self.width = width
        self.height = height
    }

    /// Picture subtitles (Blu-ray PGS, DVD): only Matroska carries them, and only these can be burned in.
    public var isImage: Bool { ["hdmv_pgs_subtitle", "dvd_subtitle", "dvb_subtitle", "xsub"].contains(codec) }
    public var isText: Bool { ["subrip", "srt", "ass", "ssa", "mov_text", "webvtt", "text", "microdvd", "subviewer"].contains(codec) }
    /// Forced subtitles translate only the foreign-language parts; some rips mark them only in the title.
    public var looksForced: Bool { isForced || (title ?? "").localizedCaseInsensitiveContains("forced") }
}

/// Reads files with ffprobe.
public enum Probe {
    public static let videoExtensions: Set<String> = [
        "mp4", "m4v", "mov", "mkv", "webm", "avi", "wmv", "asf", "flv", "f4v", "mpg", "mpeg", "m2v", "vob", "ts", "m2ts", "mts",
        "3gp", "3g2", "ogv", "mxf", "dv", "divx", "xvid", "gif", "hevc", "h264", "264", "265", "y4m", "rm", "rmvb",
    ]

    public static func info(_ url: URL) throws -> MediaInfo {
        let data = try Tools.run(try Tools.ffprobe(), ["-v", "error", "-hide_banner", "-print_format", "json", "-show_format",
                                                       "-show_streams", "-show_chapters", "-i", url.path])
        var info = try parse(data)
        if info.size == 0, let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize { info.size = Int64(size) }
        guard info.mainVideo != nil || !info.audio.isEmpty else {
            throw Tools.ToolError.failed("No video or sound in this file.")
        }
        return info
    }

    /// Turns ffprobe's JSON into `MediaInfo`.
    public static func parse(_ data: Data) throws -> MediaInfo {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Tools.ToolError.failed("ffprobe gave no answer.")
        }
        let format = root["format"] as? [String: Any] ?? [:]
        var info = MediaInfo()
        info.formatName = format["format_name"] as? String ?? ""
        info.duration = double(format["duration"]) ?? 0
        info.size = Int64(double(format["size"]) ?? 0)
        info.bitRate = double(format["bit_rate"]).map { Int($0) }
        info.title = (format["tags"] as? [String: Any]).flatMap { tag($0, "title") }
        info.brand = (format["tags"] as? [String: Any]).flatMap { tag($0, "major_brand") }?.trimmingCharacters(in: .whitespaces)
        info.chapterCount = (root["chapters"] as? [Any])?.count ?? 0
        for stream in root["streams"] as? [[String: Any]] ?? [] {
            let index = stream["index"] as? Int ?? 0
            let codec = stream["codec_name"] as? String ?? "unknown"
            let tags = stream["tags"] as? [String: Any] ?? [:]
            let disposition = stream["disposition"] as? [String: Any] ?? [:]
            func flag(_ key: String) -> Bool { (disposition[key] as? Int ?? 0) != 0 }
            let language = tag(tags, "language").flatMap { $0 == "und" ? nil : $0 }
            switch stream["codec_type"] as? String {
            case "video":
                var video = VideoStream(index: index, codec: codec)
                video.profile = stream["profile"] as? String
                video.width = stream["width"] as? Int ?? 0
                video.height = stream["height"] as? Int ?? 0
                video.pixelAspect = ratio(stream["sample_aspect_ratio"] as? String) ?? 1
                if video.pixelAspect <= 0 { video.pixelAspect = 1 }
                video.frameRate = ratio(stream["avg_frame_rate"] as? String) ?? 0
                if video.frameRate <= 0 || video.frameRate > 1000 { video.frameRate = ratio(stream["r_frame_rate"] as? String) ?? 0 }
                video.pixelFormat = stream["pix_fmt"] as? String ?? ""
                video.bitDepth = bitDepth(pixelFormat: video.pixelFormat, raw: stream["bits_per_raw_sample"])
                video.colorTransfer = stream["color_transfer"] as? String
                video.colorPrimaries = stream["color_primaries"] as? String
                video.colorSpace = stream["color_space"] as? String
                video.fieldOrder = stream["field_order"] as? String
                video.isCoverArt = flag("attached_pic") || flag("still_image")
                video.bitRate = double(stream["bit_rate"]).map { Int($0) }
                for side in stream["side_data_list"] as? [[String: Any]] ?? [] {
                    if let rotation = double(side["rotation"]) {
                        // ffprobe gives the counter-clockwise turn needed; store the shown turn in 0..<360.
                        let degrees = Int(rotation.rounded())
                        video.rotation = ((-degrees % 360) + 360) % 360
                    }
                    if let profile = side["dv_profile"] as? Int {
                        video.dolbyVisionProfile = profile
                        video.dolbyVisionCompatibility = side["dv_bl_signal_compatibility_id"] as? Int
                    }
                }
                if video.rotation == 0, let rotate = tag(tags, "rotate").flatMap(Int.init) { video.rotation = ((rotate % 360) + 360) % 360 }
                info.video.append(video)
            case "audio":
                var audio = AudioStream(index: index, codec: codec)
                audio.profile = stream["profile"] as? String
                audio.channels = stream["channels"] as? Int ?? 2
                audio.layout = stream["channel_layout"] as? String
                audio.sampleRate = Int(double(stream["sample_rate"]) ?? 48000)
                audio.language = language
                audio.title = tag(tags, "title") ?? trackName(tags)
                audio.isDefault = flag("default")
                audio.isCommentary = flag("comment") || (audio.title ?? "").localizedCaseInsensitiveContains("commentary")
                audio.bitRate = double(stream["bit_rate"]).map { Int($0) }
                info.audio.append(audio)
            case "subtitle":
                var subtitle = SubtitleStream(index: index, codec: codec)
                subtitle.language = language
                subtitle.title = tag(tags, "title") ?? trackName(tags)
                subtitle.isDefault = flag("default")
                subtitle.isForced = flag("forced")
                subtitle.width = stream["width"] as? Int
                subtitle.height = stream["height"] as? Int
                info.subtitles.append(subtitle)
            case "attachment":
                info.attachmentCount += 1
            default:
                break
            }
        }
        if info.duration <= 0 {
            info.duration = (root["streams"] as? [[String: Any]] ?? []).compactMap { double($0["duration"]) }.max() ?? 0
        }
        return info
    }

    static func double(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        if let text = value as? String { return Double(text) }
        return nil
    }

    static func ratio(_ text: String?) -> Double? {
        guard let text, !text.isEmpty else { return nil }
        let parts = text.split(whereSeparator: { $0 == "/" || $0 == ":" }).compactMap { Double($0) }
        if parts.count == 2 { return parts[1] == 0 ? nil : parts[0] / parts[1] }
        return Double(text)
    }

    /// MP4 keeps track names as handler names; the usual ones ("SoundHandler", "Core Media Audio") name nothing.
    static func trackName(_ tags: [String: Any]) -> String? {
        guard let name = tag(tags, "handler_name")?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { return nil }
        let generic = name.hasSuffix("Handler") || name.hasPrefix("Core Media") || name.hasPrefix("Apple ") || name.hasPrefix("ISO Media")
            || name.hasPrefix("Mainconcept") || name.hasPrefix("GPAC") || name.hasPrefix("L-SMASH") || name.hasPrefix("Bento4")
            || name.hasPrefix("Lavf") || name.hasPrefix("Imported with GPAC")
        return generic ? nil : name
    }

    static func tag(_ tags: [String: Any], _ name: String) -> String? {
        for (key, value) in tags where key.lowercased() == name { if let text = value as? String, !text.isEmpty { return text } }
        return nil
    }

    static func bitDepth(pixelFormat: String, raw: Any?) -> Int {
        if let match = pixelFormat.range(of: #"p(\d{2})(le|be)?$"#, options: .regularExpression) {
            let digits = pixelFormat[match].filter(\.isNumber)
            if let depth = Int(digits) { return depth }
        }
        if let raw = double(raw), raw > 0 { return Int(raw) }
        return 8
    }
}

/// ISO 639 language codes as names, and matching the user's language list against stream tags.
public enum Languages {
    /// English name for a two- or three-letter code ("eng", "fre", "fr"), or nil for unknown/undetermined.
    public static func name(_ code: String?) -> String? {
        guard let code = code?.lowercased(), !code.isEmpty, code != "und" else { return nil }
        let two = alpha2(code)
        return Locale(identifier: "en").localizedString(forLanguageCode: two ?? code)
    }

    /// Whether a stream's language tag matches one of the user's entries ("eng", "en", "English", "fr"…).
    public static func matches(_ code: String?, _ wanted: [String]) -> Bool {
        guard let code = code?.lowercased(), code != "und" else { return false }
        let streamTwo = alpha2(code) ?? code
        let streamName = name(code)?.lowercased()
        for entry in wanted {
            let entry = entry.lowercased().trimmingCharacters(in: .whitespaces)
            guard !entry.isEmpty else { continue }
            if entry == code || entry == streamTwo || (alpha2(entry) ?? entry) == streamTwo || entry == streamName { return true }
        }
        return false
    }

    /// Splits "eng, fra; de" into entries.
    public static func list(_ text: String) -> [String] {
        text.split(whereSeparator: { $0 == "," || $0 == ";" || $0 == " " }).map(String.init).filter { !$0.isEmpty }
    }

    /// Three-letter (ISO 639-2, both B and T forms) to two-letter codes, for the languages films usually carry.
    static func alpha2(_ code: String) -> String? {
        if code.count == 2 { return code }
        let table: [String: String] = [
            "eng": "en", "fre": "fr", "fra": "fr", "ger": "de", "deu": "de", "spa": "es", "ita": "it", "por": "pt", "dut": "nl",
            "nld": "nl", "swe": "sv", "nor": "no", "nob": "nb", "nno": "nn", "dan": "da", "fin": "fi", "ice": "is", "isl": "is",
            "pol": "pl", "cze": "cs", "ces": "cs", "slo": "sk", "slk": "sk", "hun": "hu", "rum": "ro", "ron": "ro", "bul": "bg",
            "gre": "el", "ell": "el", "tur": "tr", "rus": "ru", "ukr": "uk", "heb": "he", "ara": "ar", "per": "fa", "fas": "fa",
            "hin": "hi", "tha": "th", "vie": "vi", "ind": "id", "may": "ms", "msa": "ms", "chi": "zh", "zho": "zh", "jpn": "ja",
            "kor": "ko", "hrv": "hr", "srp": "sr", "slv": "sl", "est": "et", "lav": "lv", "lit": "lt", "cat": "ca", "baq": "eu",
            "eus": "eu", "glg": "gl", "wel": "cy", "cym": "cy", "gle": "ga", "tam": "ta", "tel": "te", "ben": "bn", "fil": "tl",
            "tgl": "tl", "lat": "la", "afr": "af", "alb": "sq", "sqi": "sq", "mac": "mk", "mkd": "mk", "bos": "bs",
        ]
        return table[code]
    }
}
