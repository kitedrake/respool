import Foundation

public struct ConversionOutcome: Sendable, Equatable {
    public var output: URL
    public var bytes: Int64
    public var notes: [String]
    public var seconds: Double
}

public struct ProgressReport: Sendable, Equatable {
    public var fraction: Double
    /// How many times faster than real time the current pass runs.
    public var speed: Double?
    public var secondsLeft: Double?
    public var pass: Int
    public var passes: Int
}

/// Converts one file: finds black bars if asked, runs the planned ffmpeg passes into a hidden file next to the
/// destination, retries Fit a File Size with less when the file came out too big, then moves the file into place.
/// The original is never written to.
public enum Converter {
    /// How long ffmpeg may go without getting further through the video before it's taken as stuck and stopped.
    public nonisolated(unsafe) static var stallTimeout: TimeInterval = 120

    public static func convert(input: URL, info knownInfo: MediaInfo? = nil, to output: URL, settings: ConversionSettings,
                               trim: Trim = Trim(), progress: @escaping (ProgressReport) -> Void = { _ in },
                               isCancelled: @escaping () -> Bool = { false }) throws -> ConversionOutcome {
        let started = Date()
        let info = try knownInfo ?? Probe.info(input)
        let fileManager = FileManager.default
        let directory = output.deletingLastPathComponent()
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let temp = directory.appendingPathComponent(".\(output.deletingPathExtension().lastPathComponent).respool-\(UUID().uuidString.prefix(8)).\(output.pathExtension)")
        let work = fileManager.temporaryDirectory.appendingPathComponent("respool-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: work, withIntermediateDirectories: true)
        defer {
            try? fileManager.removeItem(at: temp)
            try? fileManager.removeItem(at: work)
        }
        let ffmpeg = try Tools.ffmpeg()
        var notes: [String] = []

        var crop: CropRect?
        let codec = settings.effectiveVideoCodec
        if settings.cropBlackBars, settings.container.hasVideo, codec.encodes, let video = info.mainVideo {
            progress(ProgressReport(fraction: 0, speed: nil, secondsLeft: nil, pass: 0, passes: 1))
            crop = try CropDetector.detect(input: input, info: info, video: video, trim: trim, hardwareDecoding: settings.hardwareDecoding,
                                           isCancelled: isCancelled)
            if let crop {
                let rotated = video.rotation == 90 || video.rotation == 270
                let (w, h) = rotated ? (video.height, video.width) : (video.width, video.height)
                notes.append("Cropped black bars: \(w)×\(h) → \(crop.width)×\(crop.height).")
            }
        }

        /// Runs the planned passes into `temp`, encoding again with less when Fit a File Size came out too big.
        func encode(_ settings: ConversionSettings) throws -> (bytes: Int64, notes: [String]) {
            var scale = 1.0
            var bytes: Int64 = 0
            var planNotes: [String] = []
            for attempt in 0..<3 {
                let plan = try Planner.plan(input: input, output: temp, info: info, settings: settings, trim: trim,
                                            options: .init(crop: crop, passLogPrefix: work.appendingPathComponent("pass").path, bitrateScale: scale))
                planNotes = plan.notes
                let weights: [Double] = plan.passes.count == 2 ? [0.3, 0.7] : [1]
                var done = 0.0
                let passStart = Date()
                for (number, arguments) in plan.passes.enumerated() {
                    let weight = weights[number]
                    try runPass(ffmpeg, arguments, stallTimeout: stallTimeout, isCancelled: isCancelled) { update in
                        let within = plan.duration > 0 ? min(1, max(0, update.time / plan.duration)) : 0
                        let fraction = done + weight * (update.finished ? 1 : within)
                        let elapsed = Date().timeIntervalSince(passStart)
                        let left = fraction > 0.02 ? elapsed * (1 - fraction) / fraction : nil
                        progress(ProgressReport(fraction: fraction, speed: update.speed, secondsLeft: left, pass: number + 1,
                                                passes: plan.passes.count))
                    }
                    done += weight
                }
                bytes = (try? fileManager.attributesOfItem(atPath: temp.path)[.size] as? NSNumber)?.int64Value ?? 0
                guard bytes > 0 else { throw Tools.ToolError.failed("ffmpeg made an empty file.") }
                if let target = plan.targetBytes, bytes > target {
                    if attempt < 2 {
                        scale *= Double(target) / Double(bytes) * 0.97
                        try? fileManager.removeItem(at: temp)
                        continue
                    }
                    planNotes.append("Came out at \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .decimal)), over the size asked for.")
                }
                if let target = plan.targetBytes, attempt > 0, bytes <= target {
                    planNotes.append("Encoded again with a lower bit rate to stay under \(ConversionSettings.sizeText(settings.targetSizeMB)).")
                }
                break
            }
            return (bytes, planNotes)
        }

        let bytes: Int64
        var planNotes: [String]
        let hardwareDecoded = settings.hardwareDecoding && codec.encodes && info.mainVideo?.hardwareDecodable == true
        do {
            (bytes, planNotes) = try encode(settings)
        } catch let error as Tools.ToolError where error != .cancelled && hardwareDecoded && !isCancelled() {
            // Apple's decoder can fail on files it says it reads, and FFmpeg sometimes hangs when it does. Reading
            // in software is slower but always works.
            try? fileManager.removeItem(at: temp)
            var software = settings
            software.hardwareDecoding = false
            (bytes, planNotes) = try encode(software)
            planNotes.append("Apple's hardware decoder couldn't read this video, so it was read in software.")
        }
        notes += planNotes

        if settings.keepFileDates, let attributes = try? fileManager.attributesOfItem(atPath: input.path) {
            var dates: [FileAttributeKey: Any] = [:]
            if let created = attributes[.creationDate] { dates[.creationDate] = created }
            if let modified = attributes[.modificationDate] { dates[.modificationDate] = modified }
            try? fileManager.setAttributes(dates, ofItemAtPath: temp.path)
        }
        if fileManager.fileExists(atPath: output.path) {
            _ = try fileManager.replaceItemAt(output, withItemAt: temp)
        } else {
            try fileManager.moveItem(at: temp, to: output)
        }
        return ConversionOutcome(output: output, bytes: bytes, notes: notes, seconds: Date().timeIntervalSince(started))
    }
}

extension Converter {
    /// Runs one ffmpeg pass that reports with `-progress pipe:1`, handing each report to `onUpdate`. Stops ffmpeg and
    /// throws when it goes `stallTimeout` seconds without getting further: a stuck ffmpeg keeps reporting the same
    /// time without ever ending.
    static func runPass(_ executable: URL, _ arguments: [String], stallTimeout: TimeInterval, isCancelled: @escaping () -> Bool,
                        onUpdate: @escaping (ProgressParser.Update) -> Void) throws {
        let watch = StallWatch(timeout: stallTimeout)
        var parser = ProgressParser()
        do {
            try Tools.stream(executable, arguments, isCancelled: { isCancelled() || watch.isStalled }) { data in
                guard let update = parser.feed(data) else { return }
                watch.saw(update.time)
                onUpdate(update)
            }
        } catch Tools.ToolError.cancelled where watch.isStalled && !isCancelled() {
            throw Tools.ToolError.failed("ffmpeg stopped getting any further and was stopped after \(Int(stallTimeout)) seconds.")
        }
    }
}

/// Notices when the time ffmpeg reports stops moving.
final class StallWatch: @unchecked Sendable {
    private let lock = NSLock()
    private let timeout: TimeInterval
    private var lastTime = -1.0
    private var lastChange = Date()
    private var tripped = false

    init(timeout: TimeInterval) { self.timeout = timeout }

    func saw(_ time: Double) {
        lock.withLock {
            if time > lastTime {
                lastTime = time
                lastChange = Date()
            }
        }
    }

    /// True once no progress has come for `timeout` seconds; stays true after that.
    var isStalled: Bool {
        lock.withLock {
            if !tripped && Date().timeIntervalSince(lastChange) > timeout { tripped = true }
            return tripped
        }
    }
}

/// Reads ffmpeg's `-progress` output: `key=value` lines, a block ending in `progress=continue` or `progress=end`.
public struct ProgressParser {
    public struct Update: Equatable {
        public var time: Double
        public var speed: Double?
        public var finished: Bool
    }

    private var buffer = ""
    private var time = 0.0
    private var speed: Double?

    public init() {}

    public mutating func feed(_ data: Data) -> Update? {
        buffer += String(decoding: data, as: UTF8.self)
        var latest: Update?
        while let newline = buffer.firstIndex(of: "\n") {
            let line = buffer[..<newline].trimmingCharacters(in: .whitespaces)
            buffer.removeSubrange(...newline)
            guard let equals = line.firstIndex(of: "=") else { continue }
            let key = line[..<equals], value = line[line.index(after: equals)...]
            switch key {
            case "out_time_us", "out_time_ms":
                // Both are microseconds (out_time_ms is misnamed).
                if let micro = Double(value), micro >= 0 { time = micro / 1_000_000 }
            case "speed":
                speed = Double(value.replacingOccurrences(of: "x", with: "").trimmingCharacters(in: .whitespaces))
            case "progress":
                latest = Update(time: time, speed: speed, finished: value == "end")
            default:
                break
            }
        }
        return latest
    }
}

/// Finds black bars by sampling a few moments of the film and keeping the rectangle that holds every sample's
/// picture, so a dark scene can't make it cut into the image.
public enum CropDetector {
    public static func detect(input: URL, info: MediaInfo, video: VideoStream, trim: Trim, hardwareDecoding: Bool,
                              isCancelled: @escaping () -> Bool) throws -> CropRect? {
        let ffmpeg = try Tools.ffmpeg()
        let start = trim.start ?? 0
        let end = min(trim.end ?? info.duration, info.duration)
        let length = max(0, end - start)
        let moments = length > 20 ? [0.1, 0.25, 0.4, 0.55, 0.7, 0.85].map { start + length * $0 } : [start + length * 0.5]
        var found: [CropRect] = []
        var useHardware = hardwareDecoding && video.hardwareDecodable
        for moment in moments {
            func sample(hardware: Bool) throws -> String {
                var arguments = ["-hide_banner", "-nostdin", "-loglevel", "info"]
                if hardware { arguments += ["-hwaccel", "videotoolbox"] }
                arguments += ["-ss", String(format: "%.3f", max(0, moment)), "-i", input.path, "-map", "0:\(video.index)", "-t", "2",
                              "-vf", "cropdetect=round=2:reset=0", "-an", "-sn", "-f", "null", "-"]
                return try Tools.runCapturingErrors(ffmpeg, arguments, timeout: 60, isCancelled: isCancelled)
            }
            let log: String
            do {
                log = try sample(hardware: useHardware)
            } catch let error as Tools.ToolError where error != .cancelled && useHardware {
                // As when converting: if Apple's decoder fails or hangs, read in software from here on.
                useHardware = false
                log = try sample(hardware: false)
            }
            if let rect = lastCrop(in: log) { found.append(rect) }
        }
        let rotated = video.rotation == 90 || video.rotation == 270
        let (fullW, fullH) = rotated ? (video.height, video.width) : (video.width, video.height)
        return union(found, width: fullW, height: fullH)
    }

    static func lastCrop(in log: String) -> CropRect? {
        // cropdetect prints a line per frame; the last one has seen the most.
        guard let last = log.components(separatedBy: "crop=").dropFirst().last else { return nil }
        let numbers = last.prefix { $0.isNumber || $0 == ":" || $0 == "-" }.split(separator: ":").compactMap { Int($0) }
        guard numbers.count == 4, numbers[0] > 0, numbers[1] > 0 else { return nil }
        return CropRect(width: numbers[0], height: numbers[1], x: numbers[2], y: numbers[3])
    }

    /// The smallest rectangle holding all samples; nil when it would keep nearly everything (under 2 % less).
    public static func union(_ rects: [CropRect], width: Int, height: Int) -> CropRect? {
        guard !rects.isEmpty, width > 0, height > 0 else { return nil }
        let left = rects.map(\.x).min()!, top = rects.map(\.y).min()!
        let right = rects.map { $0.x + $0.width }.max()!, bottom = rects.map { $0.y + $0.height }.max()!
        var w = min(width, right) - max(0, left), h = min(height, bottom) - max(0, top)
        w -= w % 2
        h -= h % 2
        guard w > 0, h > 0, Double(w) < Double(width) * 0.98 || Double(h) < Double(height) * 0.98 else { return nil }
        // Very thin results mean the samples were blank (fades to black); don't trust them.
        guard Double(w) > Double(width) * 0.4, Double(h) > Double(height) * 0.4 else { return nil }
        return CropRect(width: w, height: h, x: max(0, left) - max(0, left) % 2, y: max(0, top) - max(0, top) % 2)
    }
}

/// A small still for the list.
public enum Thumbnail {
    /// PNG data of a frame about a tenth of the way in, `height` pixels tall, tone-mapped for HDR.
    public static func png(for input: URL, info: MediaInfo, height: Int = 144) -> Data? {
        guard let ffmpeg = try? Tools.ffmpeg(), let video = info.mainVideo else { return nil }
        let at = info.duration > 0 ? min(max(info.duration * 0.1, 0), max(0, info.duration - 0.5)) : 0
        var chain = ["scale=-2:\(height):flags=bicubic"]
        if video.hdr != nil && !video.isDolbyVisionOnly { chain += Planner.toneMap }
        chain.append("format=rgb24")
        var arguments = ["-hide_banner", "-nostdin", "-loglevel", "error"]
        if at > 0 { arguments += ["-ss", String(format: "%.3f", at)] }
        arguments += ["-i", input.path, "-map", "0:\(video.index)", "-frames:v", "1", "-vf", chain.joined(separator: ","),
                      "-f", "image2pipe", "-c:v", "png", "-"]
        guard let data = try? Tools.run(ffmpeg, arguments), !data.isEmpty else { return nil }
        return data
    }
}

extension Tools {
    /// Runs a tool and returns what it wrote to standard error (ffmpeg's log), for filters that report there.
    /// Throws `.failed` if it's still running after `timeout` seconds.
    static func runCapturingErrors(_ executable: URL, _ arguments: [String], timeout: TimeInterval? = nil,
                                   isCancelled: @escaping () -> Bool) throws -> String {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        let errors = Pipe()
        process.standardError = errors
        let collected = LockedData()
        let done = DispatchSemaphore(value: 0)
        errors.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                done.signal()
            } else {
                collected.append(data)
            }
        }
        try process.run()
        let started = Date()
        var timedOut = false
        while process.isRunning {
            if isCancelled() { process.terminate() }
            if let timeout, !timedOut, Date().timeIntervalSince(started) > timeout {
                timedOut = true
                process.terminate()
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        process.waitUntilExit()
        _ = done.wait(timeout: .now() + 5)
        if isCancelled() { throw ToolError.cancelled }
        if timedOut { throw ToolError.failed("\(executable.lastPathComponent) took longer than \(Int(timeout ?? 0)) seconds.") }
        return collected.text
    }
}
