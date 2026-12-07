import Foundation

/// Finds and runs the bundled `ffmpeg` and `ffprobe`.
public enum Tools {
    public enum ToolError: LocalizedError, Equatable {
        case missing(String)
        case failed(String)
        case cancelled

        public var errorDescription: String? {
            switch self {
            case .missing(let tool): return "Respool can't find its \(tool) tool. Reinstall Respool."
            case .failed(let message): return message
            case .cancelled: return "Stopped."
            }
        }
    }

    /// The folder holding ffmpeg and ffprobe: `RESPOOL_FFMPEG_DIR` when set (tests, development), else the app's
    /// `Contents/Helpers`, else the folder next to the running binary.
    public static var directory: URL? {
        if let path = ProcessInfo.processInfo.environment["RESPOOL_FFMPEG_DIR"], !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        let candidates = [
            Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers", isDirectory: true),
            Bundle.main.executableURL?.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Helpers", isDirectory: true),
            Bundle.main.executableURL?.deletingLastPathComponent(),
        ].compactMap { $0 }
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0.appendingPathComponent("ffmpeg").path) }
    }

    public static var isAvailable: Bool { (try? ffmpeg()) != nil && (try? ffprobe()) != nil }

    public static func ffmpeg() throws -> URL { try tool("ffmpeg") }
    public static func ffprobe() throws -> URL { try tool("ffprobe") }

    private static func tool(_ name: String) throws -> URL {
        guard let url = directory?.appendingPathComponent(name), FileManager.default.isExecutableFile(atPath: url.path) else {
            throw ToolError.missing(name)
        }
        return url
    }

    /// Runs a tool to the end and returns what it wrote to standard output. Throws with the end of its error output if
    /// it fails.
    @discardableResult
    public static func run(_ executable: URL, _ arguments: [String], isCancelled: @escaping () -> Bool = { false }) throws -> Data {
        var output = Data()
        try stream(executable, arguments, isCancelled: isCancelled, onOutput: { output.append($0) })
        return output
    }

    /// Runs a tool, handing its standard output to `onOutput` as it arrives. Stops it (and throws `.cancelled`) as soon
    /// as `isCancelled` turns true.
    public static func stream(_ executable: URL, _ arguments: [String], isCancelled: @escaping () -> Bool = { false },
                              onOutput: @escaping (Data) -> Void) throws {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        let errors = LockedData()
        let lock = NSLock()
        let group = DispatchGroup()
        group.enter()
        out.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                group.leave()
            } else {
                lock.withLock { onOutput(data) }
            }
        }
        group.enter()
        err.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                group.leave()
            } else {
                errors.append(data)
            }
        }
        do {
            try process.run()
        } catch {
            out.fileHandleForReading.readabilityHandler = nil
            err.fileHandleForReading.readabilityHandler = nil
            throw ToolError.failed("Couldn't start \(executable.lastPathComponent): \(error.localizedDescription)")
        }
        var stopped = false
        while process.isRunning {
            if !stopped && isCancelled() {
                stopped = true
                process.interrupt()
                // ffmpeg finishes the file on the first interrupt; it isn't wanted, so don't wait long.
                DispatchQueue.global().asyncAfter(deadline: .now() + 3) { if process.isRunning { process.terminate() } }
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        process.waitUntilExit()
        _ = group.wait(timeout: .now() + 5)
        if stopped || isCancelled() { throw ToolError.cancelled }
        guard process.terminationStatus == 0 else {
            throw ToolError.failed(friendlyError(errors.text, tool: executable.lastPathComponent, status: process.terminationStatus))
        }
    }

    /// The useful part of ffmpeg's error output, in plain words where we know them.
    static func friendlyError(_ text: String, tool: String, status: Int32) -> String {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let all = lines.joined(separator: "\n")
        if all.contains("No space left on device") { return "The disk is full." }
        if all.contains("Permission denied") { return "Respool isn't allowed to write there. Choose another folder." }
        if all.contains("Invalid data found when processing input") { return "This file is damaged or isn't a video Respool can read." }
        if all.contains("Error initializing output stream") || all.contains("Error while opening encoder") {
            if let detail = lines.last(where: { !$0.hasPrefix("Error initializing") && !$0.hasPrefix("Conversion failed") }) {
                return "The encoder couldn't start: \(detail)"
            }
        }
        let tail = lines.suffix(3).joined(separator: " ")
        return tail.isEmpty ? "\(tool) stopped with an error (\(status))." : tail
    }
}

/// Error output collected from a reading thread.
final class LockedData: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func append(_ more: Data) {
        lock.withLock {
            data.append(more)
            // Keep the end only: a long encode can write a lot of warnings.
            if data.count > 64_000 { data = data.suffix(32_000) }
        }
    }

    var text: String { lock.withLock { String(decoding: data, as: UTF8.self) } }
}
