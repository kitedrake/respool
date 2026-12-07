import AppKit
import RespoolCore
import SwiftUI

/// The floating glass bar: preset, resolution, quality or size, destination and the Convert button.
struct ConvertBar: View {
    @Environment(AppModel.self) private var model
    @State private var naming = false
    @State private var presetName = ""
    @State private var askingSize = false
    @State private var sizeText = ""

    static let sizes: [Double] = [8, 10, 16, 25, 50, 100, 250, 500]

    var body: some View {
        GlassEffectContainer {
            HStack(spacing: 8) {
                presetMenu
                if model.settings.container.hasVideo && model.settings.effectiveVideoCodec != .copy {
                    resolutionMenu
                }
                qualityMenu
                destinationMenu
                Spacer(minLength: 6)
                summary
                convertButton
            }
            .padding(.leading, 10)
            .padding(.trailing, 8)
            .padding(.vertical, 8)
            .glassEffect(.regular, in: .capsule)
        }
        .alert("Save Preset", isPresented: $naming) {
            TextField("Name", text: $presetName)
            Button("Save") { model.savePreset(named: presetName) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Saves the picture, sound and subtitle settings. Where files go isn't part of a preset.")
        }
        .alert("Fit a File Size", isPresented: $askingSize) {
            TextField("Megabytes", text: $sizeText)
            Button("Set") {
                if let value = Double(sizeText.replacingOccurrences(of: ",", with: ".")), value >= 0.5 { setSize(value) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The largest each video may be, in megabytes (MB).")
        }
    }

    // MARK: Preset

    private var presetMenu: some View {
        Menu {
            ForEach(Preset.Group.allCases.filter { $0 != .saved }, id: \.self) { group in
                Section(group.title) {
                    ForEach(Preset.builtIn.filter { $0.group == group }) { preset in presetButton(preset) }
                }
            }
            if !model.userPresets.isEmpty {
                Section("Saved") {
                    ForEach(model.userPresets) { preset in presetButton(preset) }
                }
            }
            Divider()
            Button("Save Current Settings as Preset…") {
                presetName = ""
                naming = true
            }
            if !model.userPresets.isEmpty {
                Menu("Delete Preset") {
                    ForEach(model.userPresets) { preset in
                        Button(preset.name) { model.deletePreset(preset) }
                    }
                }
            }
            Divider()
            Button("Custom Settings…") { model.showInspector = true }
        } label: {
            Label(model.currentPreset?.name ?? "Custom", systemImage: "film.stack")
                .fontWeight(.semibold)
                .lineLimit(1)
                .frame(maxWidth: 190)
        }
        .menuStyle(.button)
        .buttonStyle(.glass)
        .fixedSize()
        .help(model.currentPreset?.detail ?? "Your own settings. Save them as a preset to use them again.")
        .disabled(model.isConverting)
    }

    private func presetButton(_ preset: Preset) -> some View {
        Button {
            model.apply(preset)
        } label: {
            if model.currentPreset?.id == preset.id { Image(systemName: "checkmark") }
            Text(preset.name)
            if !preset.detail.isEmpty { Text(preset.detail) }
        }
    }

    // MARK: Resolution

    private var resolutionMenu: some View {
        Menu {
            ForEach(Resolution.allCases) { resolution in
                Button {
                    model.settings.resolution = resolution
                } label: {
                    if model.settings.resolution == resolution { Image(systemName: "checkmark") }
                    Text(resolution.title)
                }
            }
            Divider()
            Text("Videos are never enlarged. Portrait videos fit the same box turned.")
        } label: {
            Text(model.settings.resolution.shortTitle)
                .lineLimit(1)
        }
        .menuStyle(.button)
        .buttonStyle(.glass)
        .fixedSize()
        .help("Largest picture size")
        .disabled(model.isConverting)
    }

    // MARK: Quality

    private var qualityMenu: some View {
        let settings = model.settings
        let codec = settings.effectiveVideoCodec
        return Menu {
            if !settings.container.hasVideo || codec == .none {
                ForEach([96, 128, 160, 192, 256, 320], id: \.self) { kbps in
                    Button {
                        model.settings.audioBitrateKbps = kbps
                    } label: {
                        if settings.audioBitrateKbps == kbps { Image(systemName: "checkmark") }
                        Text("\(kbps) kbps")
                    }
                }
            } else if codec == .copy {
                Text("The picture is copied untouched.")
            } else if codec == .prores {
                ForEach(QualityLevel.allCases.filter { $0 != .high }) { level in
                    Button {
                        model.settings.quality = level
                    } label: {
                        if ProResProfile(settings.quality) == ProResProfile(level) { Image(systemName: "checkmark") }
                        Text(ProResProfile(level).title)
                    }
                }
            } else if codec == .gif {
                ForEach([256, 128, 64, 32], id: \.self) { colors in
                    Button {
                        model.settings.gifColors = colors
                    } label: {
                        if settings.gifColors == colors { Image(systemName: "checkmark") }
                        Text("\(colors) colours")
                    }
                }
            } else {
                Section("Constant Quality") {
                    ForEach(QualityLevel.allCases) { level in
                        Button {
                            model.settings.rateMode = .quality
                            model.settings.quality = level
                            model.settings.customQuality = nil
                        } label: {
                            if settings.rateMode == .quality && settings.customQuality == nil && settings.quality == level { Image(systemName: "checkmark") }
                            Text(level.title)
                            Text(level.detail)
                        }
                    }
                }
                Section("Fit a File Size") {
                    ForEach(Self.sizes, id: \.self) { size in
                        Button {
                            setSize(size)
                        } label: {
                            if settings.rateMode == .targetSize && settings.targetSizeMB == size { Image(systemName: "checkmark") }
                            Text("Under " + ConversionSettings.sizeText(size))
                        }
                    }
                    Button("Other Size…") {
                        sizeText = ConversionSettings.sizeText(settings.targetSizeMB).replacingOccurrences(of: " MB", with: "")
                        askingSize = true
                    }
                }
            }
            Divider()
            Button("More Settings…") { model.showInspector = true }
        } label: {
            Text(settings.qualitySummary)
                .lineLimit(1)
        }
        .menuStyle(.button)
        .buttonStyle(.glass)
        .fixedSize()
        .help("Quality, or the size each video must fit in")
        .disabled(model.isConverting)
    }

    private func setSize(_ megabytes: Double) {
        model.settings.rateMode = .targetSize
        model.settings.targetSizeMB = megabytes
    }

    // MARK: Destination

    private var destinationMenu: some View {
        Menu {
            Button {
                model.settings.destination = .nextToOriginal
            } label: {
                if model.settings.destination == .nextToOriginal { Image(systemName: "checkmark") }
                Text("Next to Originals")
            }
            if !model.recentFolders.isEmpty {
                Section("Folders") {
                    ForEach(model.recentFolders, id: \.self) { path in
                        Button {
                            model.useFolder(path)
                        } label: {
                            if model.settings.destination == .folder && model.settings.folderPath == path { Image(systemName: "checkmark") }
                            Text(FileManager.default.displayName(atPath: path))
                            Text((path as NSString).abbreviatingWithTildeInPath)
                        }
                    }
                }
            }
            Button("Choose Folder…") { model.chooseFolder() }
            Divider()
            Toggle("Keep Folder Structure", isOn: Binding(get: { model.settings.keepFolderStructure },
                                                          set: { model.settings.keepFolderStructure = $0 }))
                .disabled(model.settings.destination != .folder)
            Picker("If a File Exists", selection: Binding(get: { model.settings.collision }, set: { model.settings.collision = $0 })) {
                ForEach(CollisionPolicy.allCases) { Text($0.title).tag($0) }
            }
            if model.settings.destination == .folder, let path = model.settings.folderPath {
                Divider()
                Button("Show Folder in Finder") { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
            }
        } label: {
            Label(model.destinationTitle, systemImage: model.settings.destination == .folder ? "folder" : "arrow.turn.down.right")
                .lineLimit(1)
                .frame(maxWidth: 150)
        }
        .menuStyle(.button)
        .buttonStyle(.glass)
        .fixedSize()
        .help(model.settings.destination == .folder ? (model.settings.folderPath.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? "")
              : "Converted videos are saved next to each original")
        .disabled(model.isConverting)
    }

    // MARK: Summary and Convert

    @ViewBuilder private var summary: some View {
        if let summary = model.summary, !model.isConverting {
            HStack(spacing: 8) {
                Text(summaryText(summary))
                    .font(.callout)
                    .foregroundStyle(summary.failed > 0 ? .orange : .secondary)
                    .lineLimit(1)
                    .fixedSize()
                    .help(summary.before > 0 ? "\(summary.before.byteText) → \(summary.after.byteText)" : "")
                if !summary.outputs.isEmpty {
                    Button("Show") { model.revealOutputs() }
                        .buttonStyle(.link)
                        .help("Show the converted videos in the Finder")
                }
            }
        } else if model.isConverting {
            let left = model.items.filter(\.isBusy).count
            Text(left == 1 ? "1 video left" : "\(left) videos left")
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize()
        }
    }

    private func summaryText(_ summary: AppModel.Summary) -> String {
        var parts: [String] = []
        if summary.converted > 0 || (summary.skipped == 0 && summary.failed == 0) { parts.append("Converted \(summary.converted)") }
        if summary.skipped > 0 { parts.append("\(summary.skipped) skipped") }
        if summary.failed > 0 { parts.append("\(summary.failed) failed") }
        if summary.stopped { parts.append("stopped") }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private var convertButton: some View {
        if model.isConverting {
            Button(action: model.stop) {
                Label("Stop", systemImage: "stop.fill")
                    .labelStyle(.titleAndIcon)
                    .padding(.horizontal, 4)
            }
            .buttonStyle(.glass)
            .controlSize(.large)
            .keyboardShortcut(".", modifiers: .command)
        } else {
            Button(action: model.convert) {
                Label(convertTitle, systemImage: "arrow.triangle.2.circlepath")
                    .padding(.horizontal, 4)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(model.convertibleCount == 0 || model.isReading || model.toolsMissing)
        }
    }

    private var convertTitle: String {
        let count = model.convertibleCount
        return count <= 1 ? "Convert" : "Convert \(count)"
    }
}
