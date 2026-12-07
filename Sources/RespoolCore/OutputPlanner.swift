import Foundation

/// Decides where each converted file goes and what it is called.
public enum OutputPlanner {
    public enum Resolution: Equatable, Sendable {
        case write(URL)
        case skip(URL)
    }

    /// Tokens for the file name pattern.
    public static let tokens: [(token: String, title: String)] = [
        ("{name}", "Original name"), ("{preset}", "Preset"), ("{resolution}", "Resolution"), ("{codec}", "Video codec"),
    ]

    /// Where a file would go before checking for existing files. `sourceRoot` is the folder the file was dropped with
    /// (nil for files dropped on their own); with "keep folder structure" its layout is recreated.
    public static func plannedURL(for input: URL, sourceRoot: URL?, settings: ConversionSettings, info: MediaInfo?,
                                  presetName: String? = nil) -> URL {
        var directory = input.deletingLastPathComponent()
        if settings.destination == .folder, let path = settings.folderPath {
            directory = URL(fileURLWithPath: path, isDirectory: true)
            if settings.keepFolderStructure, let sourceRoot {
                let rootParent = sourceRoot.deletingLastPathComponent().standardizedFileURL.path
                let parent = input.deletingLastPathComponent().standardizedFileURL.path
                if parent.hasPrefix(rootParent) {
                    let relative = parent.dropFirst(rootParent.count).split(separator: "/").map(String.init)
                    for component in relative { directory.appendPathComponent(component, isDirectory: true) }
                }
            }
        }
        let name = fileName(pattern: settings.namePattern, input: input, settings: settings, info: info, presetName: presetName)
        return directory.appendingPathComponent(name).appendingPathExtension(settings.container.fileExtension)
    }

    public static func fileName(pattern: String, input: URL, settings: ConversionSettings, info: MediaInfo?, presetName: String?) -> String {
        let original = input.deletingPathExtension().lastPathComponent
        var name = pattern.isEmpty ? "{name}" : pattern
        var resolution = ""
        if let video = info?.mainVideo {
            let shown = video.displaySize
            let fitted = settings.resolution.fit(width: shown.width, height: shown.height)
            resolution = "\(min(fitted.width, fitted.height))p"
        }
        let codec = settings.container.hasVideo ? settings.effectiveVideoCodec.shortTitle : settings.effectiveAudioCodec.shortTitle
        let values: [String: String] = [
            "{name}": original,
            "{preset}": presetName ?? "",
            "{resolution}": resolution,
            "{codec}": codec,
        ]
        for (token, value) in values { name = name.replacingOccurrences(of: token, with: value) }
        // No path separators or leading dots; collapse what empty tokens leave behind.
        name = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        name = name.trimmingCharacters(in: CharacterSet(charactersIn: " .-_").union(.whitespaces))
        while name.contains("  ") { name = name.replacingOccurrences(of: "  ", with: " ") }
        return name.isEmpty ? original : name
    }

    /// Applies the collision policy. `taken` holds paths already claimed in this batch (other outputs and every input),
    /// which are never written over.
    public static func resolve(_ planned: URL, input: URL, policy: CollisionPolicy, taken: Set<String>) -> Resolution {
        let key = pathKey(planned)
        let isOriginal = samePath(planned, input)
        let claimed = taken.contains(key)
        let exists = FileManager.default.fileExists(atPath: planned.path)
        if !exists && !claimed && !isOriginal { return .write(planned) }
        if isOriginal || claimed { return .write(uniqueURL(planned, taken: taken)) }
        switch policy {
        case .replace: return .write(planned)
        case .skip: return .skip(planned)
        case .keepBoth: return .write(uniqueURL(planned, taken: taken))
        }
    }

    /// "Film.mp4" → "Film 2.mp4", "Film 3.mp4"… as the Finder does.
    static func uniqueURL(_ url: URL, taken: Set<String>) -> URL {
        let directory = url.deletingLastPathComponent()
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        var number = 2
        while true {
            let candidate = directory.appendingPathComponent("\(base) \(number)").appendingPathExtension(ext)
            if !FileManager.default.fileExists(atPath: candidate.path), !taken.contains(pathKey(candidate)) { return candidate }
            number += 1
        }
    }

    /// Paths compare case-insensitively, as on the default macOS volume format.
    public static func pathKey(_ url: URL) -> String { url.standardizedFileURL.resolvingSymlinksInPath().path.lowercased() }

    public static func samePath(_ a: URL, _ b: URL) -> Bool { pathKey(a) == pathKey(b) }
}

/// Finds video files in dropped items.
public enum VideoFileScanner {
    public struct Found: Sendable, Equatable {
        public var url: URL
        /// The dropped folder this file was found in, if any.
        public var root: URL?
    }

    public static func scan(_ urls: [URL]) -> [Found] {
        var found: [Found] = []
        for url in urls {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { continue }
            if isDirectory.boolValue {
                let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey],
                                                                options: [.skipsHiddenFiles, .skipsPackageDescendants])
                var inFolder: [URL] = []
                while let item = enumerator?.nextObject() as? URL {
                    if Probe.videoExtensions.contains(item.pathExtension.lowercased()) { inFolder.append(item) }
                }
                inFolder.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
                found += inFolder.map { Found(url: $0, root: url) }
            } else {
                found.append(Found(url: url, root: nil))
            }
        }
        return found
    }
}

/// Times typed by people: "83", "83.5", "1:23", "1:02:03.5".
public enum Timecode {
    public static func parse(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false).map { Double($0.replacingOccurrences(of: ",", with: ".")) }
        guard !parts.isEmpty, parts.count <= 3, parts.allSatisfy({ $0 != nil && $0! >= 0 }) else { return nil }
        return parts.reduce(0) { $0 * 60 + $1! }
    }

    public static func text(_ seconds: Double) -> String {
        let whole = Int(seconds)
        let fraction = seconds - Double(whole)
        let hours = whole / 3600, minutes = (whole % 3600) / 60, secs = whole % 60
        let base = hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, secs) : String(format: "%d:%02d", minutes, secs)
        return fraction >= 0.05 ? base + String(format: ".%d", Int((fraction * 10).rounded(.down))) : base
    }
}
