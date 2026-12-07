import AppKit
import RespoolCore
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @State private var isTargeted = false

    var body: some View {
        @Bindable var model = model
        Group {
            if model.items.isEmpty {
                DropZone(isTargeted: isTargeted) { model.chooseFiles() }
            } else {
                FileList()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) {
            ConvertBar()
                .padding(.horizontal, 16)
                .padding(.bottom, 14)
        }
        .overlay(alignment: .top) {
            if model.toolsMissing {
                Label("Respool's FFmpeg tools are missing from the app, so it can't read or convert videos. Reinstall Respool.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .padding(10)
                    .glassEffect(.regular.tint(.orange.opacity(0.3)), in: .rect(cornerRadius: 12))
                    .padding(12)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            model.add(urls)
            return true
        } isTargeted: { isTargeted = $0 }
        .overlay {
            if isTargeted && !model.items.isEmpty {
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(Color.accentColor, lineWidth: 3)
                    .padding(6)
                    .allowsHitTesting(false)
            }
        }
        .navigationTitle("Respool")
        .navigationSubtitle(subtitle)
        .toolbar {
            ToolbarItemGroup {
                Button { model.chooseFiles() } label: { Label("Add Videos", systemImage: "plus") }
                    .help("Add videos or folders")
                Button { model.clear() } label: { Label("Clear List", systemImage: "trash") }
                    .help("Remove all videos from the list (the files themselves are not touched)")
                    .disabled(model.items.isEmpty || model.isConverting)
            }
            ToolbarItem {
                Button { model.showInspector.toggle() } label: { Label("Settings", systemImage: "slider.horizontal.3") }
                    .help(model.showInspector ? "Hide conversion settings" : "Show all conversion settings")
            }
        }
        .inspector(isPresented: $model.showInspector) {
            SettingsInspector()
                .inspectorColumnWidth(min: 310, ideal: 340, max: 440)
        }
        .sheet(item: Binding(get: { model.trimming.flatMap { id in model.items.first { $0.id == id } }.map(TrimTarget.init) },
                             set: { model.trimming = $0?.id })) { target in
            TrimSheet(target: target)
        }
    }

    private var subtitle: String {
        guard !model.items.isEmpty else { return "" }
        let files = model.items.count == 1 ? "1 video" : "\(model.items.count) videos"
        if model.isReading { return "\(files) · reading…" }
        return "\(files) · \(MediaInfo.durationText(model.totalDuration)) · \(model.totalBytes.byteText)"
    }
}

struct DropZone: View {
    let isTargeted: Bool
    let choose: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "film.stack")
                .font(.system(size: 54, weight: .light))
                .foregroundStyle(isTargeted ? Color.accentColor : .secondary)
                .symbolEffect(.bounce, value: isTargeted)
            VStack(spacing: 6) {
                Text("Drop videos or folders")
                    .font(.title2.weight(.semibold))
                Text("MKV, MP4, MOV, AVI, WebM and more: films, phone clips, screen recordings.\nPick a preset below and press Convert. Your originals are never changed.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            Button("Choose Videos…", action: choose)
                .buttonStyle(.glass)
                .controlSize(.large)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            RoundedRectangle(cornerRadius: 22)
                .strokeBorder(isTargeted ? Color.accentColor : Color.secondary.opacity(0.35),
                              style: StrokeStyle(lineWidth: isTargeted ? 3 : 1.5, dash: isTargeted ? [] : [7, 6]))
                .background(isTargeted ? Color.accentColor.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: 22))
                .padding(.horizontal, 24)
                .padding(.top, 20)
                .padding(.bottom, 90)
        }
        .padding(.bottom, 70)
    }
}

struct FileList: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            ForEach(model.items) { item in
                FileRow(item: item)
            }
        }
        .listStyle(.inset)
        .alternatingRowBackgrounds(.disabled)
        .scrollContentBackground(.hidden)
        .safeAreaPadding(.bottom, 80)
    }
}

struct FileRow: View {
    @Environment(AppModel.self) private var model
    let item: AppModel.Item
    @State private var hovering = false
    @State private var showingDetails = false

    var body: some View {
        HStack(spacing: 12) {
            Button { showingDetails.toggle() } label: {
                ThumbnailView(image: model.thumbnails[item.id], info: item.info, state: item.state)
            }
            .buttonStyle(.plain)
            .help("Show the tracks in this file")
            .disabled(item.info == nil)
            .popover(isPresented: $showingDetails, arrowEdge: .trailing) {
                if let info = item.info { StreamDetails(name: item.url.lastPathComponent, info: info) }
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(item.url.lastPathComponent)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if !item.trim.isEmpty, let info = item.info {
                        Text(trimText(info))
                            .font(.caption.monospacedDigit())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.accentColor.opacity(0.15), in: Capsule())
                            .help("Only this part is converted. Right-click to change it.")
                    }
                }
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            Spacer(minLength: 12)
            status
            Button { model.remove(item.id) } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
            }
            .buttonStyle(.borderless)
            .help("Remove from the list")
            .opacity(hovering && !item.isBusy ? 1 : 0)
            .accessibilityLabel("Remove \(item.url.lastPathComponent) from the list")
        }
        .padding(.vertical, 5)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .contextMenu {
            if let output = item.output, FileManager.default.fileExists(atPath: output.path) {
                Button("Show Converted Video in Finder") { NSWorkspace.shared.activateFileViewerSelecting([output]) }
                Button("Play Converted Video") { NSWorkspace.shared.open(output) }
                Divider()
            }
            Button("Play Original") { NSWorkspace.shared.open(item.url) }
            Button("Show Original in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
            Divider()
            Button("Set Start and End…") { model.trimming = item.id }
                .disabled(item.info == nil || item.isBusy)
            if !item.trim.isEmpty {
                Button("Convert the Whole Video") { model.setTrim(item.id, Trim()) }
                    .disabled(item.isBusy)
            }
            Divider()
            Button("Remove from List") { model.remove(item.id) }.disabled(item.isBusy)
        }
    }

    private func trimText(_ info: MediaInfo) -> String {
        let start = item.trim.start ?? 0
        let end = item.trim.end ?? info.duration
        return "\(Timecode.text(start))–\(Timecode.text(end))"
    }

    private var detail: String {
        guard let info = item.info else {
            if case .unreadable(let message) = item.state { return message }
            return "Reading…"
        }
        if item.state == .done, let output = item.output {
            let folder = output.deletingLastPathComponent().lastPathComponent
            return "→ \(output.lastPathComponent)" + (output.deletingLastPathComponent() == item.url.deletingLastPathComponent() ? "" : " in “\(folder)”")
        }
        return "\(info.containerTitle) · \(info.summary) · \(info.size.byteText)"
    }

    @ViewBuilder private var status: some View {
        switch item.state {
        case .reading:
            ProgressView().controlSize(.small)
        case .ready:
            EmptyView()
        case .queued:
            Text("Waiting")
                .font(.callout)
                .foregroundStyle(.tertiary)
        case .converting:
            let report = item.progress
            VStack(alignment: .trailing, spacing: 2) {
                HStack(spacing: 8) {
                    ProgressView(value: report?.fraction ?? 0)
                        .frame(width: 110)
                    Text("\(Int(((report?.fraction ?? 0) * 100).rounded(.down)))%")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 38, alignment: .trailing)
                }
                Text(progressDetail(report))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
        case .done:
            HStack(spacing: 6) {
                if !item.notes.isEmpty {
                    Image(systemName: "info.circle")
                        .foregroundStyle(.secondary)
                        .help(item.notes.joined(separator: "\n"))
                        .accessibilityLabel(item.notes.joined(separator: " "))
                }
                VStack(alignment: .trailing, spacing: 1) {
                    Label(item.outputBytes.byteText, systemImage: "checkmark.circle.fill")
                        .font(.callout.weight(.medium).monospacedDigit())
                        .foregroundStyle(.green)
                        .labelStyle(.titleAndIcon)
                    if let change = sizeChange {
                        Text(change)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
        case .skipped(let reason):
            Label("Skipped", systemImage: "arrow.uturn.right.circle")
                .font(.callout)
                .foregroundStyle(.secondary)
                .help(reason + " Change “If a file exists” in the settings to replace it or keep both.")
        case .unreadable(let message), .failed(let message):
            Label(item.state == .unreadable(message) ? "Can't Read" : "Failed", systemImage: "exclamationmark.triangle.fill")
                .font(.callout.weight(.medium))
                .foregroundStyle(.orange)
                .help(message)
        }
    }

    private func progressDetail(_ report: ProgressReport?) -> String {
        guard let report else { return "Starting…" }
        if report.pass == 0 { return "Finding black bars…" }
        var parts: [String] = []
        if report.passes > 1 { parts.append("Pass \(report.pass) of \(report.passes)") }
        if let left = report.secondsLeft, report.fraction > 0.02 { parts.append(Self.timeLeft(left)) }
        if let speed = report.speed, speed > 0 { parts.append(String(format: speed >= 10 ? "%.0f×" : "%.1f×", speed)) }
        return parts.isEmpty ? "Starting…" : parts.joined(separator: " · ")
    }

    static func timeLeft(_ seconds: Double) -> String {
        if seconds < 60 { return "under a minute left" }
        let minutes = Int((seconds / 60).rounded())
        if minutes < 60 { return "\(minutes) min left" }
        return "\(minutes / 60) h \(minutes % 60) min left"
    }

    private var sizeChange: String? {
        guard item.sourceBytes > 0, item.outputBytes > 0 else { return nil }
        let ratio = Double(item.outputBytes) / Double(item.sourceBytes)
        if !item.trim.isEmpty { return nil }
        if ratio > 0.995 && ratio < 1.005 { return "same size" }
        // A file never shrinks by 100 %: 99.7 % shows as 99 %.
        if ratio < 1 { return "\(min(99, Int(((1 - ratio) * 100).rounded())))% smaller" }
        return "\(Int(((ratio - 1) * 100).rounded()))% bigger"
    }
}

/// A frame of the video, or a placeholder while it's read.
struct ThumbnailView: View {
    let image: NSImage?
    let info: MediaInfo?
    let state: AppModel.State

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.secondary.opacity(0.12))
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 64, height: 36)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(alignment: .bottomTrailing) {
            if let hdr = info?.mainVideo?.hdr {
                Text(hdr == .dolbyVision ? "DV" : hdr == .hlg ? "HLG" : "HDR")
                    .font(.system(size: 7, weight: .heavy))
                    .padding(.horizontal, 3)
                    .padding(.vertical, 1)
                    .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 3))
                    .foregroundStyle(.white)
                    .padding(2)
            }
        }
        .accessibilityHidden(true)
    }

    private var icon: String {
        if case .unreadable = state { return "questionmark" }
        if let info, info.mainVideo == nil { return "waveform" }
        return "film"
    }
}

/// Every track in a file, for deciding what to keep.
struct StreamDetails: View {
    let name: String
    let info: MediaInfo

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(name).font(.headline).lineLimit(2)
            Text("\(info.containerTitle) · \(MediaInfo.durationText(info.duration)) · \(info.size.byteText)"
                 + (info.bitRate.map { " · \(ConversionSettings.bitrateText($0 / 1000))" } ?? "")
                 + (info.chapterCount > 0 ? " · \(info.chapterCount) chapters" : ""))
                .font(.callout)
                .foregroundStyle(.secondary)
            if !info.video.isEmpty {
                section("Picture", info.video.map { video in
                    let (w, h) = video.displaySize
                    var parts = ["\(video.codecTitle)\(video.profile.map { " \($0)" } ?? "")", "\(w)×\(h)", VideoStream.frameRateText(video.frameRate)]
                    parts.append("\(video.bitDepth)-bit")
                    if let hdr = video.hdr { parts.append(hdr.rawValue + (video.dolbyVisionProfile.map { " profile \($0)" } ?? "")) }
                    if video.isInterlaced { parts.append("interlaced") }
                    if video.isCoverArt { parts.append("cover art") }
                    return parts.joined(separator: " · ")
                })
            }
            if !info.audio.isEmpty {
                section("Sound", info.audio.map { audio in
                    var parts = [audio.summary]
                    if let language = audio.languageName { parts.insert(language, at: 0) }
                    if let title = audio.title { parts.append("“\(title)”") }
                    if audio.isDefault { parts.append("default") }
                    if audio.isCommentary { parts.append("commentary") }
                    return parts.joined(separator: " · ")
                })
            }
            if !info.subtitles.isEmpty {
                section("Subtitles", info.subtitles.map { subtitle in
                    var parts = [subtitle.isImage ? "Picture" : "Text"]
                    if let language = Languages.name(subtitle.language) { parts.insert(language, at: 0) }
                    if let title = subtitle.title { parts.append("“\(title)”") }
                    if subtitle.looksForced { parts.append("forced") }
                    if subtitle.isDefault { parts.append("default") }
                    return parts.joined(separator: " · ")
                })
            }
        }
        .padding(16)
        .frame(width: 380, alignment: .leading)
    }

    private func section(_ title: String, _ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.subheadline.weight(.semibold))
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                Text("\(index + 1). \(line)")
                    .font(.callout)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct TrimTarget: Identifiable {
    let id: AppModel.Item.ID
    let name: String
    let duration: Double
    let trim: Trim

    init(_ item: AppModel.Item) {
        id = item.id
        name = item.url.lastPathComponent
        duration = item.info?.duration ?? 0
        trim = item.trim
    }
}

/// Start and end times for converting part of a video.
struct TrimSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let target: TrimTarget
    @State private var start = ""
    @State private var end = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Convert Part of “\(target.name)”").font(.headline)
            Text("Times as seconds or minutes:seconds, like 1:30 or 1:02:03.5. The video is \(Timecode.text(target.duration)) long.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Form {
                TextField("Start", text: $start, prompt: Text("0:00"))
                TextField("End", text: $end, prompt: Text(Timecode.text(target.duration)))
            }
            if let problem {
                Text(problem).font(.callout).foregroundStyle(.orange)
            }
            HStack {
                Button("Whole Video") {
                    model.setTrim(target.id, Trim())
                    dismiss()
                }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Set") {
                    model.setTrim(target.id, parsed)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(problem != nil)
            }
        }
        .padding(20)
        .frame(width: 400)
        .onAppear {
            start = target.trim.start.map(Timecode.text) ?? ""
            end = target.trim.end.map(Timecode.text) ?? ""
        }
    }

    private var parsed: Trim {
        let s = Timecode.parse(start)
        let e = Timecode.parse(end)
        return Trim(start: (s ?? 0) > 0 ? s : nil, end: e.flatMap { $0 < target.duration - 0.01 ? $0 : nil })
    }

    private var problem: String? {
        if !start.isEmpty && Timecode.parse(start) == nil { return "The start isn't a time." }
        if !end.isEmpty && Timecode.parse(end) == nil { return "The end isn't a time." }
        let s = Timecode.parse(start) ?? 0, e = Timecode.parse(end) ?? target.duration
        if s >= target.duration { return "The start is after the end of the video." }
        if e <= s { return "The end must come after the start." }
        return nil
    }
}
