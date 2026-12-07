import AppKit
import Observation
import RespoolCore
import SwiftUI
import UniformTypeIdentifiers

@Observable @MainActor
final class AppModel {
    static let shared = AppModel()

    struct Item: Identifiable {
        let id = UUID()
        let url: URL
        /// The dropped folder the file came from, for "keep folder structure".
        let root: URL?
        var info: MediaInfo?
        var trim = Trim()
        var state: State = .reading
        var progress: ProgressReport?
        var output: URL?
        var outputBytes: Int64 = 0
        var notes: [String] = []

        var isBusy: Bool { state == .queued || state == .converting }
        var sourceBytes: Int64 { info?.size ?? 0 }
    }

    enum State: Equatable {
        case reading, ready, unreadable(String), queued, converting, done, skipped(String), failed(String)
    }

    struct Summary: Equatable {
        var converted = 0
        var skipped = 0
        var failed = 0
        var stopped = false
        var before: Int64 = 0
        var after: Int64 = 0
        var outputs: [URL] = []
    }

    var items: [Item] = []
    /// List thumbnails, made after a file is read.
    var thumbnails: [Item.ID: NSImage] = [:]
    var settings: ConversionSettings { didSet { if settings != oldValue { save() } } }
    var userPresets: [Preset] { didSet { savePresets() } }
    var recentFolders: [String] { didSet { UserDefaults.standard.set(recentFolders, forKey: "recentFolders") } }
    var isConverting = false
    var showInspector: Bool { didSet { UserDefaults.standard.set(showInspector, forKey: "showInspector") } }
    var summary: Summary?
    /// The file whose start and end are being set.
    var trimming: Item.ID?
    let toolsMissing = !Tools.isAvailable

    private var cancellation = Cancellation()
    private var activity: NSObjectProtocol?
    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "Respool conversions"
        queue.qualityOfService = .userInitiated
        return queue
    }()
    private let readers: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "Respool readers"
        queue.qualityOfService = .userInitiated
        queue.maxConcurrentOperationCount = 4
        return queue
    }()

    init() {
        let defaults = UserDefaults.standard
        settings = defaults.data(forKey: "settings").map(ConversionSettings.decode)
            ?? Preset.builtIn(Preset.defaultID)!.settings
        userPresets = defaults.data(forKey: "presets").map(Preset.decodeList) ?? []
        recentFolders = defaults.stringArray(forKey: "recentFolders") ?? []
        showInspector = defaults.bool(forKey: "showInspector")
    }

    private func save() {
        if let data = try? JSONEncoder().encode(settings) { UserDefaults.standard.set(data, forKey: "settings") }
    }

    private func savePresets() {
        if let data = try? JSONEncoder().encode(userPresets) { UserDefaults.standard.set(data, forKey: "presets") }
    }

    // MARK: Files

    var convertibleCount: Int { items.filter { $0.info != nil && !$0.isBusy }.count }
    var isReading: Bool { items.contains { $0.state == .reading } }
    var totalDuration: Double { items.compactMap { item in item.info.map { Self.length(of: item, info: $0) } }.reduce(0, +) }
    var totalBytes: Int64 { items.reduce(0) { $0 + $1.sourceBytes } }

    static func length(of item: Item, info: MediaInfo) -> Double {
        let start = item.trim.start ?? 0
        let end = min(item.trim.end ?? info.duration, info.duration)
        return max(0, end - start)
    }

    func add(_ urls: [URL]) {
        let known = Set(items.map { OutputPlanner.pathKey($0.url) })
        Task.detached(priority: .userInitiated) {
            let found = VideoFileScanner.scan(urls)
            var seen = known
            let fresh = found.filter { seen.insert(OutputPlanner.pathKey($0.url)).inserted }
            let ids = await MainActor.run {
                self.summary = nil
                let added = fresh.map { Item(url: $0.url, root: $0.root) }
                self.items += added
                return added.map(\.id)
            }
            for (id, file) in zip(ids, fresh) {
                self.readers.addOperation {
                    let result = Result { try Probe.info(file.url) }
                    Task { @MainActor in
                        guard let index = self.items.firstIndex(where: { $0.id == id }) else { return }
                        switch result {
                        case .success(let info):
                            self.items[index].info = info
                            self.items[index].state = .ready
                        case .failure(let error):
                            self.items[index].state = .unreadable(error.localizedDescription)
                        }
                    }
                    if case .success(let info) = result, let png = Thumbnail.png(for: file.url, info: info), let image = NSImage(data: png) {
                        Task { @MainActor in self.thumbnails[id] = image }
                    }
                }
            }
        }
    }

    func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.allowedContentTypes = [.movie, .video, .folder] + Probe.videoExtensions.compactMap { UTType(filenameExtension: $0) }
        panel.message = "Choose videos or folders to convert."
        panel.prompt = "Add"
        if panel.runModal() == .OK { add(panel.urls) }
    }

    func remove(_ id: Item.ID) {
        items.removeAll { $0.id == id && !$0.isBusy }
        thumbnails[id] = nil
        if items.isEmpty { summary = nil }
    }

    func removeFinished() {
        let finished = items.filter { item in
            if case .skipped = item.state { return true }
            return item.state == .done
        }.map(\.id)
        items.removeAll { finished.contains($0.id) }
        for id in finished { thumbnails[id] = nil }
        summary = nil
    }

    func clear() {
        guard !isConverting else { return }
        items.removeAll()
        thumbnails.removeAll()
        summary = nil
    }

    func setTrim(_ id: Item.ID, _ trim: Trim) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].trim = trim
    }

    // MARK: Output folder

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.message = "Choose where converted videos go."
        if let path = settings.folderPath { panel.directoryURL = URL(fileURLWithPath: path) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        useFolder(url.path)
    }

    func useFolder(_ path: String) {
        settings.folderPath = path
        settings.destination = .folder
        recentFolders = ([path] + recentFolders.filter { $0 != path }).prefix(4).map { $0 }
    }

    var destinationTitle: String {
        guard settings.destination == .folder, let path = settings.folderPath else { return "Next to Originals" }
        return FileManager.default.displayName(atPath: path)
    }

    // MARK: Presets

    var allPresets: [Preset] { Preset.builtIn + userPresets }

    /// The preset the settings match, if any.
    var currentPreset: Preset? {
        let value = settings.presetValue()
        return userPresets.first { $0.settings == value } ?? Preset.builtIn.first { $0.settings == value }
    }

    func apply(_ preset: Preset) { settings = settings.applying(preset: preset.settings) }

    func savePreset(named name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        userPresets.removeAll { $0.name == trimmed }
        userPresets.append(Preset(name: trimmed, settings: settings))
    }

    func deletePreset(_ preset: Preset) { userPresets.removeAll { $0.id == preset.id } }

    // MARK: Converting

    func convert() {
        guard !isConverting, !toolsMissing else { return }
        let settings = self.settings
        if settings.destination == .folder, settings.folderPath == nil {
            chooseFolder()
            guard self.settings.folderPath != nil else { return }
            return convert()
        }
        let presetName = currentPreset?.name
        // Claim every output first so files in this batch never collide with each other or with an input.
        var taken = Set(items.map { OutputPlanner.pathKey($0.url) })
        var jobs: [(id: Item.ID, input: URL, output: URL, info: MediaInfo, trim: Trim)] = []
        for index in items.indices {
            guard let info = items[index].info, !items[index].isBusy else { continue }
            items[index].notes = []
            items[index].progress = nil
            items[index].output = nil
            let planned = OutputPlanner.plannedURL(for: items[index].url, sourceRoot: items[index].root, settings: settings, info: info,
                                                   presetName: presetName)
            switch OutputPlanner.resolve(planned, input: items[index].url, policy: settings.collision, taken: taken) {
            case .write(let output):
                taken.insert(OutputPlanner.pathKey(output))
                items[index].state = .queued
                jobs.append((items[index].id, items[index].url, output, info, items[index].trim))
            case .skip(let existing):
                items[index].state = .skipped("“\(existing.lastPathComponent)” already exists.")
                items[index].output = existing
            }
        }
        summary = nil
        guard !jobs.isEmpty else {
            summary = Summary(skipped: items.filter { if case .skipped = $0.state { return true }; return false }.count)
            return
        }
        isConverting = true
        cancellation = Cancellation()
        let cancellation = self.cancellation
        queue.maxConcurrentOperationCount = max(1, min(4, settings.simultaneous))
        // Long encodes shouldn't stop when the Mac would otherwise go to sleep.
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled],
                                                         reason: "Converting videos")
        updateDockBadge()
        for job in jobs {
            queue.addOperation { [weak self] in
                guard !cancellation.isCancelled else {
                    Task { @MainActor in self?.finish(job.id, .failure(Tools.ToolError.cancelled)) }
                    return
                }
                Task { @MainActor in self?.setState(job.id, .converting) }
                var lastSent = Date.distantPast
                let result = Result {
                    try Converter.convert(input: job.input, info: job.info, to: job.output, settings: settings, trim: job.trim,
                                          progress: { report in
                        guard Date().timeIntervalSince(lastSent) > 0.25 || report.fraction >= 1 else { return }
                        lastSent = Date()
                        Task { @MainActor in self?.setProgress(job.id, report) }
                    }, isCancelled: { cancellation.isCancelled })
                }
                Task { @MainActor in self?.finish(job.id, result) }
            }
        }
    }

    func stop() {
        cancellation.cancel()
    }

    private func setState(_ id: Item.ID, _ state: State) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].state = state
    }

    private func setProgress(_ id: Item.ID, _ report: ProgressReport) {
        guard let index = items.firstIndex(where: { $0.id == id }), items[index].state == .converting else { return }
        items[index].progress = report
    }

    private func finish(_ id: Item.ID, _ result: Result<ConversionOutcome, Error>) {
        if let index = items.firstIndex(where: { $0.id == id }) {
            switch result {
            case .success(let outcome):
                items[index].state = .done
                items[index].output = outcome.output
                items[index].outputBytes = outcome.bytes
                items[index].notes = outcome.notes
            case .failure(let error as Tools.ToolError) where error == .cancelled:
                items[index].state = .ready
                items[index].progress = nil
            case .failure(let error):
                items[index].state = .failed(error.localizedDescription)
            }
        }
        updateDockBadge()
        guard !items.contains(where: \.isBusy) else { return }
        isConverting = false
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        var summary = Summary(stopped: cancellation.isCancelled)
        for item in items {
            switch item.state {
            case .done:
                summary.converted += 1
                summary.before += item.sourceBytes
                summary.after += item.outputBytes
                if let output = item.output { summary.outputs.append(output) }
            case .skipped: summary.skipped += 1
            case .failed: summary.failed += 1
            default: break
            }
        }
        self.summary = summary
        if !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) }
    }

    private func updateDockBadge() {
        let left = items.filter(\.isBusy).count
        NSApp.dockTile.badgeLabel = left > 0 ? String(left) : nil
    }

    func revealOutputs() {
        guard let outputs = summary?.outputs, !outputs.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(outputs)
    }
}

/// Shared between the main actor and the conversion operations.
final class Cancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false

    var isCancelled: Bool { lock.withLock { flag } }
    func cancel() { lock.withLock { flag = true } }
}

extension Int64 {
    var byteText: String { ByteCountFormatter.string(fromByteCount: self, countStyle: .file) }
}
