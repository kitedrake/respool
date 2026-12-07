import AppKit
import RespoolCore
import SwiftUI

/// Every setting, grouped. The bar covers the common choices; this is for the rest.
struct SettingsInspector: View {
    @Environment(AppModel.self) private var model

    /// Snapshot mode scrolls the panel to a section by posting this with the section's ID.
    static let scrollRequest = Notification.Name("RespoolScrollSettings")

    var body: some View {
        @Bindable var model = model
        ScrollViewReader { proxy in
            form($model.settings)
                .onReceive(NotificationCenter.default.publisher(for: Self.scrollRequest)) { note in
                    if let id = note.object as? String { proxy.scrollTo(id, anchor: .top) }
                }
        }
    }

    private func form(_ settings: Binding<ConversionSettings>) -> some View {
        Form {
            presetSection
                .id("top")
            formatSection(settings)
            if settings.wrappedValue.container.hasVideo && settings.wrappedValue.effectiveVideoCodec != .none {
                pictureSection(settings)
                    .id("picture")
            }
            if settings.wrappedValue.container.hasAudio {
                soundSection(settings)
                    .id("sound")
            }
            if ![.gif, .m4a].contains(settings.wrappedValue.container) {
                subtitleSection(settings)
                    .id("subtitles")
            }
            outputSection(settings)
                .id("output")
        }
        .formStyle(.grouped)
        .disabled(model.isConverting)
    }

    // MARK: Preset

    private var presetSection: some View {
        Section {
            LabeledContent("Preset") {
                Menu(model.currentPreset?.name ?? "Custom") {
                    ForEach(Preset.Group.allCases.filter { $0 != .saved }, id: \.self) { group in
                        Section(group.title) {
                            ForEach(Preset.builtIn.filter { $0.group == group }) { preset in
                                Button(preset.name) { model.apply(preset) }
                            }
                        }
                    }
                    if !model.userPresets.isEmpty {
                        Section("Saved") {
                            ForEach(model.userPresets) { preset in Button(preset.name) { model.apply(preset) } }
                        }
                    }
                }
                .fixedSize()
            }
        } footer: {
            Text(model.currentPreset?.detail ?? "Your own settings. Save them with the preset menu in the bar to use them again.")
        }
    }

    // MARK: Format

    @ViewBuilder
    private func formatSection(_ settings: Binding<ConversionSettings>) -> some View {
        let value = settings.wrappedValue
        Section {
            Picker("Format", selection: settings.container) {
                ForEach(Container.allCases) { Text($0.title).tag($0) }
            }
            if value.container.hasVideo && value.container.videoCodecs.count > 1 {
                Picker("Video", selection: Binding(get: { value.effectiveVideoCodec }, set: { settings.wrappedValue.videoCodec = $0 })) {
                    ForEach(value.container.videoCodecs) { Text($0.title).tag($0) }
                }
            }
        } header: {
            Text("Format")
        } footer: {
            Text(value.container.summary + (value.container.hasVideo && value.container.videoCodecs.count > 1 ? " " + value.effectiveVideoCodec.summary : ""))
        }
    }

    // MARK: Picture

    @ViewBuilder
    private func pictureSection(_ settings: Binding<ConversionSettings>) -> some View {
        let value = settings.wrappedValue
        let codec = value.effectiveVideoCodec
        Section {
            if codec.hasHardwareEncoder {
                Picker("Encoder", selection: settings.encoder) {
                    ForEach(EncoderKind.allCases) { Text($0.title).tag($0) }
                }
            }
            if codec == .prores {
                Picker("Flavour", selection: settings.quality) {
                    ForEach([QualityLevel.best, .good, .small, .smallest]) { Text(ProResProfile($0).title).tag($0) }
                }
            } else if codec == .gif {
                Picker("Colours", selection: settings.gifColors) {
                    ForEach([256, 128, 64, 32, 16], id: \.self) { Text("\($0)").tag($0) }
                }
            } else if codec != .copy {
                Picker("Rate control", selection: settings.rateMode) {
                    ForEach(RateMode.allCases) { Text($0.title).tag($0) }
                }
                switch value.rateMode {
                case .quality:
                    Picker("Quality", selection: Binding(get: { value.customQuality == nil ? value.quality.rawValue : -1 },
                                                         set: { level in
                        if level >= 0 {
                            settings.wrappedValue.customQuality = nil
                            settings.wrappedValue.quality = QualityLevel(rawValue: level) ?? .good
                        } else {
                            settings.wrappedValue.customQuality = Planner.qualityValue(codec, value.quality, hardware: value.usesHardware)
                        }
                    })) {
                        ForEach(QualityLevel.allCases) { Text($0.title).tag($0.rawValue) }
                        Text("Custom").tag(-1)
                    }
                    if let custom = value.customQuality {
                        let range = value.usesHardware ? 1...100 : codec == .av1 ? 1...63 : 0...51
                        Stepper(value: Binding(get: { custom }, set: { settings.wrappedValue.customQuality = min(max($0, range.lowerBound), range.upperBound) }),
                                in: range) {
                            LabeledContent(value.usesHardware ? "Quality (1–100)" : "CRF", value: "\(custom)")
                        }
                    }
                    Toggle("Cap the bit rate for streaming", isOn: Binding(get: { value.peakBitrateKbps != nil },
                                                                          set: { settings.wrappedValue.peakBitrateKbps = $0 ? 6000 : nil }))
                        .disabled(value.usesHardware)
                    if let peak = value.peakBitrateKbps, !value.usesHardware {
                        kbpsField("Peak bit rate", value: peak) { settings.wrappedValue.peakBitrateKbps = $0 }
                    }
                case .targetSize:
                    LabeledContent("Size limit") {
                        HStack(spacing: 4) {
                            TextField("Size limit", value: settings.targetSizeMB, format: .number)
                                .labelsHidden()
                                .multilineTextAlignment(.trailing)
                                .frame(width: 70)
                            Text("MB")
                        }
                    }
                case .bitrate:
                    kbpsField("Video bit rate", value: value.videoBitrateKbps) { settings.wrappedValue.videoBitrateKbps = $0 }
                }
                if !value.usesHardware {
                    Picker("Speed", selection: settings.speed) {
                        ForEach(Speed.allCases) { Text($0.title).tag($0) }
                    }
                }
            }
            if codec != .copy {
                Picker("Largest picture", selection: settings.resolution) {
                    ForEach(Resolution.allCases) { Text($0.title).tag($0) }
                }
                Picker("Frame rate", selection: settings.frameRate) {
                    ForEach(FrameRateCap.allCases) { Text($0.title).tag($0) }
                }
                Picker("HDR", selection: settings.hdr) {
                    ForEach(HDRHandling.allCases) { Text($0.title).tag($0) }
                }
                if codec.canBeTenBit {
                    Toggle("10-bit colour", isOn: settings.tenBit)
                        .help("Smoother gradients and slightly smaller files. Every HEVC and AV1 player since about 2017 handles it.")
                }
                Toggle("Crop black bars", isOn: settings.cropBlackBars)
                    .help("Finds letterbox and pillarbox bars by looking at a few moments of the video, and keeps everything that's ever lit.")
                Picker("Deinterlace", selection: settings.deinterlace) {
                    ForEach(Deinterlace.allCases) { Text($0.title).tag($0) }
                }
                Picker("Reduce noise", selection: settings.denoise) {
                    ForEach(Denoise.allCases) { Text($0.title).tag($0) }
                }
            }
        } header: {
            Text("Picture")
        } footer: {
            Text(pictureFooter(value))
        }
    }

    private func pictureFooter(_ settings: ConversionSettings) -> String {
        let codec = settings.effectiveVideoCodec
        if codec == .copy { return "The picture is copied as it is: none of the picture settings apply." }
        if codec == .gif { return "GIFs have no sound and up to 256 colours. Fewer colours make smaller files." }
        var text = ""
        switch settings.rateMode {
        case .quality:
            text = "Constant quality spends bits where the picture needs them: the file size depends on the video."
            if settings.peakBitrateKbps != nil { text += " The cap keeps busy scenes from spiking, which helps streaming." }
        case .targetSize:
            text = "Every video comes out under the size, made smaller if it's long. Two passes with the software encoder."
        case .bitrate:
            text = "The same number of bits every second, whatever the picture."
        }
        if settings.usesHardware { text += " Apple's encoder is much faster; the software encoders make smaller files for the same look." }
        if settings.hdr == .toSDR { text += " HDR videos are converted to normal colour, so they look right on every screen." }
        return text
    }

    private func kbpsField(_ title: String, value: Int, set: @escaping (Int) -> Void) -> some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                TextField("kbps", value: Binding(get: { value }, set: { set(max(50, $0)) }), format: .number)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 70)
                Text("kbps")
            }
        }
    }

    // MARK: Sound

    @ViewBuilder
    private func soundSection(_ settings: Binding<ConversionSettings>) -> some View {
        let value = settings.wrappedValue
        let codec = value.effectiveAudioCodec
        Section {
            Picker("Format", selection: Binding(get: { codec }, set: { settings.wrappedValue.audioCodec = $0 })) {
                ForEach(value.container.audioCodecs) { Text($0.title).tag($0) }
            }
            if codec != .none {
                Picker("Tracks", selection: settings.audioTracks) {
                    ForEach(TrackChoice.allCases) { Text($0.title).tag($0) }
                }
                if value.audioTracks == .languages {
                    TextField("Languages", text: settings.audioLanguages, prompt: Text("eng, fra"))
                }
                Toggle("Leave out commentary", isOn: settings.skipCommentary)
            }
            if codec != .none && codec != .copy {
                Picker("Channels", selection: settings.audioChannels) {
                    ForEach(ChannelChoice.allCases) { Text($0.title).tag($0) }
                }
                if codec.hasBitrate {
                    Picker("Bit rate", selection: settings.audioBitrateKbps) {
                        ForEach([64, 96, 128, 160, 192, 224, 256, 320], id: \.self) { Text("\($0) kbps").tag($0) }
                    }
                }
                Toggle("Clear dialogue when mixing to stereo", isOn: settings.dialogueBoost)
                    .help("Surround tracks put voices in the centre channel. This mix keeps it at full level and the rest lower, so voices stay clear on tablet and laptop speakers.")
                    .disabled(value.audioChannels != .stereo)
                Toggle("Even out the volume", isOn: settings.evenOutVolume)
                    .help("Quieter explosions, louder whispers: for watching without turning the volume up and down.")
            }
        } header: {
            Text("Sound")
        } footer: {
            Text(soundFooter(value))
        }
    }

    private func soundFooter(_ settings: ConversionSettings) -> String {
        switch settings.effectiveAudioCodec {
        case .aac: return "Apple's AAC encoder. The bit rate is for stereo; 5.1 tracks get twice as much."
        case .opus: return "Opus sounds better than AAC at low bit rates. MP4 and WebM players since about 2019 play it."
        case .ac3, .eac3: return "Dolby Digital, for TVs and receivers. Up to 5.1 channels."
        case .flac: return "Lossless: sounds exactly like the source, but large."
        case .pcm: return "Uncompressed, for editing."
        case .copy: return "Every kept track is copied untouched. A track the format can't hold (TrueHD or DTS in MP4) becomes AAC, and the row says so."
        case .none: return "The video will be silent."
        }
    }

    // MARK: Subtitles

    @ViewBuilder
    private func subtitleSection(_ settings: Binding<ConversionSettings>) -> some View {
        let value = settings.wrappedValue
        Section {
            Picker("Keep", selection: settings.subtitles) {
                ForEach(SubtitleChoice.allCases) { Text($0.title).tag($0) }
            }
            if value.subtitles == .languages {
                TextField("Languages", text: settings.subtitleLanguages, prompt: Text("eng, fra"))
            }
            if value.effectiveVideoCodec != .copy {
                Picker("Burn into picture", selection: settings.burnIn) {
                    ForEach(BurnIn.allCases) { Text($0.title).tag($0) }
                }
            }
        } header: {
            Text("Subtitles")
        } footer: {
            Text(value.container == .mkv
                 ? "MKV keeps every subtitle as it is. Burning in works with picture subtitles (Blu-ray, DVD)."
                 : "Text subtitles are kept as tracks players can turn on. Picture subtitles (Blu-ray, DVD) only fit in MKV, but forced ones can be burned in.")
        }
    }

    // MARK: Output

    @ViewBuilder
    private func outputSection(_ settings: Binding<ConversionSettings>) -> some View {
        let value = settings.wrappedValue
        Section {
            LabeledContent("Save to") {
                Menu(model.destinationTitle) {
                    Button("Next to Originals") { settings.wrappedValue.destination = .nextToOriginal }
                    ForEach(model.recentFolders, id: \.self) { path in
                        Button(FileManager.default.displayName(atPath: path)) { model.useFolder(path) }
                    }
                    Divider()
                    Button("Choose Folder…") { model.chooseFolder() }
                }
                .fixedSize()
            }
            if value.destination == .folder {
                Toggle("Keep folder structure", isOn: settings.keepFolderStructure)
            }
            Picker("If a file exists", selection: settings.collision) {
                ForEach(CollisionPolicy.allCases) { Text($0.title).tag($0) }
            }
            LabeledContent("File name") {
                HStack(spacing: 4) {
                    TextField("Name", text: settings.namePattern, prompt: Text("{name}"))
                        .multilineTextAlignment(.trailing)
                    Menu {
                        ForEach(OutputPlanner.tokens, id: \.token) { token in
                            Button(token.title) { settings.wrappedValue.namePattern += (value.namePattern.isEmpty ? "" : " ") + token.token }
                        }
                    } label: {
                        Image(systemName: "plus.circle")
                    }
                    .menuStyle(.button)
                    .buttonStyle(.borderless)
                    .fixedSize()
                    .help("Insert a token")
                }
            }
            Toggle("Keep chapters", isOn: settings.keepChapters)
            Toggle("Keep title and other information", isOn: settings.keepMetadata)
            Toggle("Keep original file dates", isOn: settings.keepFileDates)
            Stepper(value: settings.simultaneous, in: 1...4) {
                LabeledContent("Convert at once", value: value.simultaneous == 1 ? "1 video" : "\(value.simultaneous) videos")
            }
            Toggle("Decode with Apple hardware", isOn: settings.hardwareDecoding)
                .help("Reads H.264 and HEVC with the Mac's media engine, which is faster and frees the processor for encoding.")
        } header: {
            Text("Output")
        } footer: {
            Text("One video at a time is usually fastest: each encode already uses every core. The original is never changed; a name that's taken gets a number.")
        }
    }
}
