import Foundation

/// A named set of picture, sound and subtitle choices. Built-in presets have fixed IDs; saved ones get a UUID.
public struct Preset: Codable, Identifiable, Equatable, Sendable {
    public enum Group: String, Codable, CaseIterable, Sendable {
        case watch, share, web, edit, saved
        public var title: String {
            switch self {
            case .watch: return "Watch"
            case .share: return "Share"
            case .web: return "Web"
            case .edit: return "Edit and Keep"
            case .saved: return "Saved"
            }
        }
    }

    public var id: String
    public var name: String
    public var group: Group
    public var detail: String
    public var settings: ConversionSettings

    public init(id: String = UUID().uuidString, name: String, group: Group = .saved, detail: String = "", settings: ConversionSettings) {
        self.id = id
        self.name = name
        self.group = group
        self.detail = detail
        self.settings = settings.presetValue()
    }

    public static func decodeList(_ data: Data) -> [Preset] {
        guard let items = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return items.compactMap { item in
            guard let id = item["id"] as? String, let name = item["name"] as? String else { return nil }
            let settings = (item["settings"]).flatMap { try? JSONSerialization.data(withJSONObject: $0) }.map(ConversionSettings.decode)
                ?? ConversionSettings()
            return Preset(id: id, name: name, group: .saved, detail: item["detail"] as? String ?? "", settings: settings)
        }
    }

    public static func builtIn(_ id: String) -> Preset? { builtIn.first { $0.id == id } }

    public static let defaultID = "movie-1080p"

    private static func make(_ id: String, _ name: String, _ group: Group, _ detail: String, _ configure: (inout ConversionSettings) -> Void) -> Preset {
        var settings = ConversionSettings()
        configure(&settings)
        return Preset(id: id, name: name, group: group, detail: detail, settings: settings)
    }

    public static let builtIn: [Preset] = [
        // Watch
        make("movie-1080p", "1080p Movie", .watch,
             "HEVC in normal colour, every audio track as stereo AAC, text subtitles kept. A two-hour film comes out at about 1.5–4 GB.") { s in
            s.container = .mp4; s.videoCodec = .hevc; s.encoder = .software; s.quality = .good; s.resolution = .r1080
            s.audioCodec = .aac; s.audioChannels = .stereo; s.audioBitrateKbps = 160; s.dialogueBoost = true
        },
        make("movie-1080p-fast", "1080p Movie, Fast", .watch,
             "The same with Apple's hardware encoder: several times faster, files about a third bigger.") { s in
            s.container = .mp4; s.videoCodec = .hevc; s.encoder = .hardware; s.quality = .good; s.resolution = .r1080
            s.audioCodec = .aac; s.audioChannels = .stereo; s.audioBitrateKbps = 160; s.dialogueBoost = true
        },
        make("movie-720p", "720p Movie, Small", .watch,
             "For small screens and little space: about 0.7–1.5 GB for two hours.") { s in
            s.container = .mp4; s.videoCodec = .hevc; s.quality = .small; s.resolution = .r720
            s.audioCodec = .aac; s.audioChannels = .stereo; s.audioBitrateKbps = 128; s.dialogueBoost = true
        },
        make("movie-1080p-surround", "1080p Movie, Surround", .watch,
             "For a TV or media server: MKV with 5.1 sound (E-AC-3) and every subtitle, picture subtitles included.") { s in
            s.container = .mkv; s.videoCodec = .hevc; s.quality = .high; s.resolution = .r1080
            s.audioCodec = .eac3; s.audioChannels = .upTo51; s.audioBitrateKbps = 224
        },
        make("shrink", "Same Size, Smaller File", .watch,
             "Keeps the resolution and frame rate and re-encodes as HEVC. Phone videos usually shrink to a third or less.") { s in
            s.container = .mp4; s.videoCodec = .hevc; s.quality = .good; s.resolution = .same
            s.audioCodec = .aac; s.audioChannels = .upTo51; s.audioBitrateKbps = 160
        },

        // Share
        make("messaging", "Messaging", .share,
             "720p H.264 that plays on every phone and starts at once. About 5–15 MB a minute.") { s in
            s.container = .mp4; s.videoCodec = .h264; s.quality = .small; s.resolution = .r720; s.frameRate = .fps30
            s.audioTracks = .main; s.audioCodec = .aac; s.audioChannels = .stereo; s.audioBitrateKbps = 96
            s.subtitles = .none; s.keepChapters = false
        },
        make("under-10", "Under 10 MB", .share,
             "Fits Discord's free limit. Long clips get a smaller picture so they still look clean.") { s in
            fitSize(&s, 10)
        },
        make("under-16", "Under 16 MB", .share,
             "Fits WhatsApp's limit for videos.") { s in
            fitSize(&s, 16)
        },
        make("under-25", "Under 25 MB", .share,
             "Fits most email attachment limits.") { s in
            fitSize(&s, 25)
        },
        make("gif", "Animated GIF", .share,
             "A silent, looping 360p animation at up to 15 fps. Best for a few seconds.") { s in
            s.container = .gif; s.videoCodec = .gif; s.resolution = .r360; s.frameRate = .fps15; s.audioCodec = .none
            s.subtitles = .none; s.keepChapters = false
        },

        // Web
        make("streaming", "Streaming Quality", .web,
             "Like YouTube's 1080p: H.264 with the bit rate capped so it streams smoothly. About 20–35 MB a minute.") { s in
            s.container = .mp4; s.videoCodec = .h264; s.quality = .good; s.resolution = .r1080; s.frameRate = .fps60
            s.peakBitrateKbps = 6000; s.audioTracks = .main; s.audioCodec = .aac; s.audioChannels = .stereo; s.audioBitrateKbps = 128
        },
        make("streaming-av1", "Streaming Quality, AV1", .web,
             "Like YouTube's AV1 streams: about half the size of H.264 for the same look, for recent devices and browsers.") { s in
            s.container = .mp4; s.videoCodec = .av1; s.quality = .good; s.resolution = .r1080; s.frameRate = .fps60
            s.peakBitrateKbps = 3500; s.audioTracks = .main; s.audioCodec = .opus; s.audioChannels = .stereo; s.audioBitrateKbps = 128
        },
        make("upload", "Upload Master", .web,
             "High-quality H.264 at the original size, for YouTube or Vimeo to re-encode. Large.") { s in
            s.container = .mp4; s.videoCodec = .h264; s.quality = .best; s.speed = .smaller; s.resolution = .same
            s.audioTracks = .main; s.audioCodec = .aac; s.audioChannels = .stereo; s.audioBitrateKbps = 320
        },

        // Edit and keep
        make("prores", "ProRes for Editing", .edit,
             "ProRes 422 with uncompressed sound in a MOV, for Final Cut, Premiere or DaVinci Resolve. Very large.") { s in
            s.container = .mov; s.videoCodec = .prores; s.quality = .high; s.resolution = .same; s.hdr = .keep
            s.audioCodec = .pcm; s.audioChannels = .same; s.subtitles = .none
        },
        make("remux", "Change Container Only", .edit,
             "Copies picture and sound untouched into a new container: seconds instead of hours, no quality lost. Text subtitles are converted to fit.") { s in
            s.container = .mp4; s.videoCodec = .copy; s.resolution = .same; s.hdr = .keep; s.audioCodec = .copy; s.audioChannels = .same
        },
        make("audio", "Sound Only", .edit,
             "Just the main audio track, as AAC in an M4A file.") { s in
            s.container = .m4a; s.videoCodec = .none; s.audioTracks = .main; s.audioCodec = .aac; s.audioChannels = .stereo
            s.audioBitrateKbps = 256; s.subtitles = .none
        },
    ]

    private static func fitSize(_ s: inout ConversionSettings, _ megabytes: Double) {
        s.container = .mp4; s.videoCodec = .h264; s.rateMode = .targetSize; s.targetSizeMB = megabytes
        s.resolution = .r720; s.frameRate = .fps30
        s.audioTracks = .main; s.audioCodec = .aac; s.audioChannels = .stereo; s.audioBitrateKbps = 96
        s.subtitles = .none; s.keepChapters = false
    }
}
