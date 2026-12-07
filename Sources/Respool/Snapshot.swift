import AppKit
import RespoolCore
import SwiftUI

/// Development aid: `RESPOOL_SNAPSHOT=<folder> RESPOOL_FILES=<a:b:c>` adds the files, saves PNGs of the main states
/// (light and dark, default and minimum size) into the folder, converts copies into `<folder>/converted` and quits.
/// `RESPOOL_SNAPSHOT_ONLY=<name>,<name>` takes only those shots and skips the waits for the others. Settings are
/// restored afterwards; originals are never touched.
enum Snapshot {
    nonisolated(unsafe) private static var only: Set<String>?

    static func runIfRequested(_ model: AppModel) {
        let environment = ProcessInfo.processInfo.environment
        guard let folder = environment["RESPOOL_SNAPSHOT"].map({ URL(fileURLWithPath: $0, isDirectory: true) }) else { return }
        let files = (environment["RESPOOL_FILES"] ?? "").split(separator: ":").map { URL(fileURLWithPath: String($0)) }
        only = environment["RESPOOL_SNAPSHOT_ONLY"].map { Set($0.split(separator: ",").map(String.init)) }
        func settle(_ milliseconds: Int, for names: String...) async {
            guard names.contains(where: wanted) else { return }
            try? await Task.sleep(for: .milliseconds(milliseconds))
        }
        Task { @MainActor in
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let saved = model.settings, savedInspector = model.showInspector, savedRecent = model.recentFolders
            model.settings = Preset.builtIn(Preset.defaultID)!.settings
            model.showInspector = false
            NSApp.appearance = NSAppearance(named: .aqua)
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            NSApp.activate(ignoringOtherApps: true)
            NSApp.windows.first { $0.isVisible }?.makeKeyAndOrderFront(nil)
            resize(920, 580)
            await settle(1000, for: "1-empty")
            capture(folder, "1-empty")

            model.add(files)
            try? await Task.sleep(for: .milliseconds(300))
            while model.isReading { try? await Task.sleep(for: .milliseconds(100)) }
            // Thumbnails come a moment after the files are read.
            for _ in 0..<40 where model.thumbnails.count < model.items.filter({ $0.info?.mainVideo != nil }).count {
                try? await Task.sleep(for: .milliseconds(100))
            }
            await settle(500, for: "2-list")
            capture(folder, "2-list")

            model.showInspector = true
            resize(1240, 800)
            await settle(1800, for: "3-settings", "3-settings-dark")
            capture(folder, "3-settings")
            NSApp.appearance = NSAppearance(named: .darkAqua)
            await settle(600, for: "3-settings-dark")
            capture(folder, "3-settings-dark")
            NSApp.appearance = NSAppearance(named: .aqua)

            model.apply(Preset.builtIn("under-10")!)
            await settle(300, for: "4-share", "4-share-dark")
            NotificationCenter.default.post(name: SettingsInspector.scrollRequest, object: "picture")
            await settle(700, for: "4-share")
            capture(folder, "4-share")
            NSApp.appearance = NSAppearance(named: .darkAqua)
            await settle(600, for: "4-share-dark")
            capture(folder, "4-share-dark")
            NSApp.appearance = NSAppearance(named: .aqua)
            NotificationCenter.default.post(name: SettingsInspector.scrollRequest, object: "top")

            model.showInspector = false
            resize(920, 580)
            var convert = Preset.builtIn("movie-1080p-fast")!.settings
            convert.destination = .folder
            convert.folderPath = folder.appendingPathComponent("converted").path
            model.settings = convert
            if ["5-converting", "6-done", "7-done-dark"].contains(where: wanted) {
                model.convert()
                try? await Task.sleep(for: .milliseconds(1200))
                capture(folder, "5-converting")
                while model.isConverting { try? await Task.sleep(for: .milliseconds(100)) }
            }
            await settle(500, for: "6-done")
            capture(folder, "6-done")
            NSApp.appearance = NSAppearance(named: .darkAqua)
            await settle(600, for: "7-done-dark")
            capture(folder, "7-done-dark")
            model.clear()
            await settle(500, for: "8-empty-dark")
            capture(folder, "8-empty-dark")
            NSApp.appearance = nil
            model.add(files)
            while model.isReading || model.items.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
            for _ in 0..<40 where model.thumbnails.count < model.items.filter({ $0.info?.mainVideo != nil }).count {
                try? await Task.sleep(for: .milliseconds(100))
            }
            resize(700, 420)
            await settle(700, for: "9-minimum-size")
            capture(folder, "9-minimum-size")

            model.settings = saved
            model.showInspector = savedInspector
            model.recentFolders = savedRecent
            NSApp.terminate(nil)
        }
    }

    @MainActor static func resize(_ width: CGFloat, _ height: CGFloat) {
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }) else { return }
        var frame = window.frame
        frame.origin.y += frame.height - height
        frame.size = NSSize(width: width, height: height)
        window.setFrame(frame, display: true)
    }

    static func wanted(_ name: String) -> Bool { only?.contains(name) ?? true }

    @MainActor static func capture(_ folder: URL, _ name: String) {
        guard wanted(name) else { return }
        let url = folder.appendingPathComponent(name + ".png")
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }) else { return }
        // The real on-screen pixels: AppKit's own rendering can't draw Liquid Glass or the list.
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-x", "-o", "-l", "\(window.windowNumber)", url.path]
        try? process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 || !FileManager.default.fileExists(atPath: url.path) {
            FileHandle.standardError.write(Data("Couldn't capture \(name): screencapture needs Screen Recording permission.\n".utf8))
        }
    }
}
