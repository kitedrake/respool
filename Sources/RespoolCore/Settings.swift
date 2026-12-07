import Foundation

// MARK: Choices

public enum Container: String, Codable, CaseIterable, Identifiable, Sendable {
    case mp4, mkv, mov, webm, gif, m4a
    public var id: String { rawValue }
    public var fileExtension: String { rawValue }
    public var title: String {
        switch self {
        case .mp4: return "MP4"
        case .mkv: return "MKV"
        case .mov: return "MOV"
        case .webm: return "WebM"
        case .gif: return "Animated GIF"
        case .m4a: return "M4A (audio only)"
        }
    }
    public var summary: String {
        switch self {
        case .mp4: return "Plays everywhere: phones, tablets, browsers, TVs."
        case .mkv: return "Keeps everything: all audio tracks, picture subtitles, chapters."
        case .mov: return "Apple's format; for Final Cut, iMovie and ProRes."
        case .webm: return "For the web: AV1 video with Opus sound."
        case .gif: return "A silent looping animation."
        case .m4a: return "Just the sound."
        }
    }
    public var hasVideo: Bool { self != .m4a }
    public var hasAudio: Bool { self != .gif }
    public var videoCodecs: [VideoCodec] {
        switch self {
        case .mp4: return [.h264, .hevc, .av1, .copy]
        case .mkv: return [.h264, .hevc, .av1, .prores, .copy]
        case .mov: return [.h264, .hevc, .prores, .copy]
        case .webm: return [.av1]
        case .gif: return [.gif]
        case .m4a: return [.none]
        }
    }
    public var audioCodecs: [AudioCodec] {
        switch self {
        case .mp4: return [.aac, .opus, .ac3, .eac3, .flac, .copy, .none]
        case .mov: return [.aac, .ac3, .eac3, .pcm, .copy, .none]
        case .mkv: return [.aac, .opus, .ac3, .eac3, .flac, .pcm, .copy, .none]
        case .webm: return [.opus, .none]
        case .gif: return [.none]
        case .m4a: return [.aac, .ac3, .eac3, .flac, .copy]
        }
    }
}

public enum VideoCodec: String, Codable, CaseIterable, Identifiable, Sendable {
    case h264, hevc, av1, prores, copy, gif, none
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .h264: return "H.264"
        case .hevc: return "HEVC (H.265)"
        case .av1: return "AV1"
        case .prores: return "ProRes"
        case .copy: return "Keep as Is (no re-encoding)"
        case .gif: return "GIF"
        case .none: return "None"
        }
    }
    public var shortTitle: String {
        switch self {
        case .hevc: return "HEVC"
        case .copy: return "Original"
        default: return title
        }
    }
    public var summary: String {
        switch self {
        case .h264: return "Plays on everything, including old devices. Biggest files."
        case .hevc: return "About half the size of H.264 at the same look. Plays on devices from about 2016 on."
        case .av1: return "Smallest files. Needs a recent phone, tablet or browser."
        case .prores: return "Big, easy to edit. For editing apps, not for watching."
        case .copy: return "Copies the picture untouched: fast and lossless, but no smaller."
        case .gif: return "Up to 256 colours."
        case .none: return "No picture."
        }
    }
    public var encodes: Bool { [.h264, .hevc, .av1, .prores, .gif].contains(self) }
    /// Apple's hardware encoders cover these.
    public var hasHardwareEncoder: Bool { [.h264, .hevc].contains(self) }
    public var canBeTenBit: Bool { self == .hevc || self == .av1 }
}

/// Software encoders (x264, x265, SVT-AV1) compress best; Apple's media engine is many times faster.
public enum EncoderKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case software, hardware
    public var id: String { rawValue }
    public var title: String { self == .software ? "Best Compression" : "Fast (Apple Hardware)" }
}

public enum RateMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case quality, targetSize, bitrate
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .quality: return "Constant Quality"
        case .targetSize: return "Fit a File Size"
        case .bitrate: return "Average Bit Rate"
        }
    }
}

/// Five steps from best to smallest; each encoder maps them to its own scale (`Encoding`).
public enum QualityLevel: Int, Codable, CaseIterable, Identifiable, Sendable {
    case best, high, good, small, smallest
    public var id: Int { rawValue }
    public var title: String {
        switch self {
        case .best: return "Best"
        case .high: return "High"
        case .good: return "Good"
        case .small: return "Small"
        case .smallest: return "Smallest"
        }
    }
    public var detail: String {
        switch self {
        case .best: return "Hard to tell from the original. Large."
        case .high: return "Very close to the original."
        case .good: return "Looks clean on phones, tablets and laptops."
        case .small: return "Some softness on big screens."
        case .smallest: return "Visibly softer; for sharing."
        }
    }
}

public enum Speed: String, Codable, CaseIterable, Identifiable, Sendable {
    case faster, balanced, smaller
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .faster: return "Faster"
        case .balanced: return "Balanced"
        case .smaller: return "Smaller (Slower)"
        }
    }
}

/// The largest picture to make: fits inside a 16:9 box (turned for portrait videos). Never enlarges.
public enum Resolution: String, Codable, CaseIterable, Identifiable, Sendable {
    case same, r2160, r1440, r1080, r720, r540, r480, r360
    public var id: String { rawValue }
    public var shortSide: Int? {
        switch self {
        case .same: return nil
        case .r2160: return 2160
        case .r1440: return 1440
        case .r1080: return 1080
        case .r720: return 720
        case .r540: return 540
        case .r480: return 480
        case .r360: return 360
        }
    }
    public var title: String {
        switch self {
        case .same: return "Original Size"
        case .r2160: return "4K (2160p)"
        default: return "\(shortSide!)p"
        }
    }
    public var shortTitle: String { self == .same ? "Original Size" : self == .r2160 ? "4K" : "\(shortSide!)p" }
    /// Fits a picture of `width`×`height` in this box; even sizes, never larger than the original.
    public func fit(width: Int, height: Int) -> (width: Int, height: Int) {
        guard width > 0, height > 0 else { return (width, height) }
        var scale = 1.0
        if let short = shortSide {
            let long = short * 16 / 9
            let (boxW, boxH) = width >= height ? (long, short) : (short, long)
            scale = min(1, Double(boxW) / Double(width), Double(boxH) / Double(height))
        }
        func even(_ value: Double) -> Int { max(2, Int((value / 2).rounded()) * 2) }
        return (even(Double(width) * scale), even(Double(height) * scale))
    }
}

/// The highest frame rate to keep. Faster sources drop frames evenly (59.94 → 29.97).
public enum FrameRateCap: String, Codable, CaseIterable, Identifiable, Sendable {
    case same, fps60, fps30, fps24, fps15, fps12, fps10
    public var id: String { rawValue }
    public var limit: Double? {
        switch self {
        case .same: return nil
        case .fps60: return 60
        case .fps30: return 30
        case .fps24: return 24
        case .fps15: return 15
        case .fps12: return 12
        case .fps10: return 10
        }
    }
    public var title: String { self == .same ? "Same as Source" : "Up to \(Int(limit!)) fps" }

    /// The rate a source of `fps` comes out at: the source divided by the smallest whole number that brings it to the
    /// limit or under, so frames are dropped evenly. Nil when nothing changes.
    public func outputRate(for fps: Double) -> Double? {
        guard let limit, fps > limit + 0.01 else { return nil }
        let divisor = (fps / limit - 0.001).rounded(.up)
        let even = fps / divisor
        // A divisor that lands far under the limit (50 → 25 for 30 fps) is still smooth; GIFs and odd rates use the limit.
        return even >= limit * 0.75 ? even : limit
    }
}

public enum HDRHandling: String, Codable, CaseIterable, Identifiable, Sendable {
    case toSDR, keep
    public var id: String { rawValue }
    public var title: String { self == .toSDR ? "Convert to Normal Colour (SDR)" : "Keep HDR" }
}

public enum Deinterlace: String, Codable, CaseIterable, Identifiable, Sendable {
    case auto, on, off
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .auto: return "When the Source Is Interlaced"
        case .on: return "Always"
        case .off: return "Never"
        }
    }
}

public enum Denoise: String, Codable, CaseIterable, Identifiable, Sendable {
    case off, light, medium, strong
    public var id: String { rawValue }
    public var title: String { rawValue.capitalized }
}

public enum TrackChoice: String, Codable, CaseIterable, Identifiable, Sendable {
    case all, main, languages
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .all: return "All Tracks"
        case .main: return "Main Track Only"
        case .languages: return "These Languages"
        }
    }
}

public enum AudioCodec: String, Codable, CaseIterable, Identifiable, Sendable {
    case aac, opus, ac3, eac3, flac, pcm, copy, none
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .aac: return "AAC"
        case .opus: return "Opus"
        case .ac3: return "Dolby Digital (AC-3)"
        case .eac3: return "Dolby Digital Plus (E-AC-3)"
        case .flac: return "FLAC (lossless)"
        case .pcm: return "PCM (uncompressed)"
        case .copy: return "Keep as Is"
        case .none: return "No Sound"
        }
    }
    public var shortTitle: String {
        switch self {
        case .ac3: return "AC-3"
        case .eac3: return "E-AC-3"
        case .flac: return "FLAC"
        case .pcm: return "PCM"
        case .copy: return "Original"
        default: return title
        }
    }
    public var hasBitrate: Bool { [.aac, .opus, .ac3, .eac3].contains(self) }
}

public enum ChannelChoice: String, Codable, CaseIterable, Identifiable, Sendable {
    case same, upTo51, stereo, mono
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .same: return "Same as Source"
        case .upTo51: return "Up to 5.1"
        case .stereo: return "Stereo"
        case .mono: return "Mono"
        }
    }
}

public enum SubtitleChoice: String, Codable, CaseIterable, Identifiable, Sendable {
    case keep, languages, none
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .keep: return "Keep All"
        case .languages: return "These Languages"
        case .none: return "Remove"
        }
    }
}

public enum BurnIn: String, Codable, CaseIterable, Identifiable, Sendable {
    case none, forced, first
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .none: return "Don't Burn In"
        case .forced: return "Forced Subtitles"
        case .first: return "First Kept Subtitle"
        }
    }
}

public enum Destination: String, Codable, Sendable {
    case nextToOriginal, folder
}

public enum CollisionPolicy: String, Codable, CaseIterable, Identifiable, Sendable {
    case keepBoth, replace, skip
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .keepBoth: return "Keep Both"
        case .replace: return "Replace"
        case .skip: return "Skip"
        }
    }
}

// MARK: Settings

/// Everything that decides how a file is converted and where it goes. Saved as JSON; fields added later decode with
/// their default, so older saved settings keep working.
public struct ConversionSettings: Codable, Equatable, Sendable {
    // Container and picture
    public var container: Container = .mp4
    public var videoCodec: VideoCodec = .hevc
    public var encoder: EncoderKind = .software
    public var rateMode: RateMode = .quality
    public var quality: QualityLevel = .good
    /// Overrides `quality` with the encoder's own number (CRF for x264/x265/SVT-AV1, 1–100 for Apple's encoders).
    public var customQuality: Int?
    public var targetSizeMB: Double = 25
    public var videoBitrateKbps: Int = 5000
    /// A ceiling on the bit rate in quality mode, for smooth streaming. Nil: none.
    public var peakBitrateKbps: Int?
    public var speed: Speed = .balanced
    public var resolution: Resolution = .r1080
    public var frameRate: FrameRateCap = .same
    public var hdr: HDRHandling = .toSDR
    public var tenBit: Bool = true
    public var cropBlackBars: Bool = false
    public var deinterlace: Deinterlace = .auto
    public var denoise: Denoise = .off
    public var hardwareDecoding: Bool = true

    // Sound
    public var audioTracks: TrackChoice = .all
    public var audioLanguages: String = ""
    public var skipCommentary: Bool = false
    public var audioCodec: AudioCodec = .aac
    public var audioChannels: ChannelChoice = .stereo
    /// For stereo; more channels get proportionally more.
    public var audioBitrateKbps: Int = 160
    public var dialogueBoost: Bool = false
    public var evenOutVolume: Bool = false

    // Subtitles
    public var subtitles: SubtitleChoice = .keep
    public var subtitleLanguages: String = ""
    public var burnIn: BurnIn = .none

    // GIF
    public var gifColors: Int = 256

    // Output
    public var destination: Destination = .nextToOriginal
    public var folderPath: String?
    public var keepFolderStructure: Bool = false
    public var collision: CollisionPolicy = .keepBoth
    public var namePattern: String = "{name}"
    public var keepChapters: Bool = true
    public var keepMetadata: Bool = true
    public var keepFileDates: Bool = false
    public var simultaneous: Int = 1

    public init() {}

    /// Decodes saved settings. Unknown values (from a newer Respool, say) fall back to their defaults one by one.
    public static func decode(_ data: Data) -> ConversionSettings {
        guard let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let defaultsData = try? JSONEncoder().encode(ConversionSettings()),
              var merged = try? JSONSerialization.jsonObject(with: defaultsData) as? [String: Any] else { return ConversionSettings() }
        for (key, value) in saved {
            var trial = merged
            trial[key] = value
            if let data = try? JSONSerialization.data(withJSONObject: trial),
               (try? JSONDecoder().decode(ConversionSettings.self, from: data)) != nil {
                merged = trial
            }
        }
        guard let data = try? JSONSerialization.data(withJSONObject: merged),
              let settings = try? JSONDecoder().decode(ConversionSettings.self, from: data) else { return ConversionSettings() }
        return settings
    }

    /// The part a preset sets: everything except where files go and how many at once.
    public func presetValue() -> ConversionSettings {
        var value = self
        let blank = ConversionSettings()
        value.destination = blank.destination
        value.folderPath = blank.folderPath
        value.keepFolderStructure = blank.keepFolderStructure
        value.collision = blank.collision
        value.namePattern = blank.namePattern
        value.keepFileDates = blank.keepFileDates
        value.simultaneous = blank.simultaneous
        value.hardwareDecoding = blank.hardwareDecoding
        return value
    }

    /// These settings with a preset's picture, sound and subtitle choices; where files go stays.
    public func applying(preset: ConversionSettings) -> ConversionSettings {
        var value = preset.presetValue()
        value.destination = destination
        value.folderPath = folderPath
        value.keepFolderStructure = keepFolderStructure
        value.collision = collision
        value.namePattern = namePattern
        value.keepFileDates = keepFileDates
        value.simultaneous = simultaneous
        value.hardwareDecoding = hardwareDecoding
        return value
    }

    /// The codec actually used: containers that allow only some codecs get the closest one.
    public var effectiveVideoCodec: VideoCodec {
        let allowed = container.videoCodecs
        if allowed.contains(videoCodec) { return videoCodec }
        if videoCodec == .prores, allowed.contains(.hevc) { return .hevc }
        return allowed.first ?? .h264
    }

    public var effectiveAudioCodec: AudioCodec {
        let allowed = container.audioCodecs
        if allowed.contains(audioCodec) { return audioCodec }
        return allowed.first ?? .aac
    }

    /// Whether Apple's hardware encoder is used.
    public var usesHardware: Bool {
        effectiveVideoCodec.hasHardwareEncoder && encoder == .hardware
    }

    /// Short text for the bar's quality button, e.g. "Good", "Under 10 MB", "5 Mbps".
    public var qualitySummary: String {
        let codec = effectiveVideoCodec
        if !container.hasVideo || codec == .none { return audioCodec.hasBitrate ? "\(audioBitrateKbps) kbps" : effectiveAudioCodec.shortTitle }
        if codec == .copy { return "Untouched" }
        if codec == .prores { return ProResProfile(quality).title }
        switch rateMode {
        case .quality:
            if let customQuality { return usesHardware ? "Quality \(customQuality)" : (codec == .gif ? "Custom" : "CRF \(customQuality)") }
            return quality.title
        case .targetSize: return "Under " + Self.sizeText(targetSizeMB)
        case .bitrate: return Self.bitrateText(videoBitrateKbps)
        }
    }

    public static func sizeText(_ megabytes: Double) -> String {
        if megabytes >= 1000 { return String(format: megabytes.truncatingRemainder(dividingBy: 1000) == 0 ? "%.0f GB" : "%.1f GB", megabytes / 1000) }
        return megabytes == megabytes.rounded() ? "\(Int(megabytes)) MB" : String(format: "%.1f MB", megabytes)
    }

    public static func bitrateText(_ kbps: Int) -> String {
        kbps >= 1000 ? (kbps % 1000 == 0 ? "\(kbps / 1000) Mbps" : String(format: "%.1f Mbps", Double(kbps) / 1000)) : "\(kbps) kbps"
    }
}

/// ProRes flavours, picked by the quality level.
public enum ProResProfile: Int, Sendable {
    case proxy = 0, lt = 1, standard = 2, hq = 3

    public init(_ level: QualityLevel) {
        switch level {
        case .best: self = .hq
        case .high, .good: self = .standard
        case .small: self = .lt
        case .smallest: self = .proxy
        }
    }

    public var title: String {
        switch self {
        case .proxy: return "ProRes Proxy"
        case .lt: return "ProRes LT"
        case .standard: return "ProRes 422"
        case .hq: return "ProRes HQ"
        }
    }
}
