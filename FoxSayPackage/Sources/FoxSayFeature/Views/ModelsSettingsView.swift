import SwiftUI

/// Models settings view with rich model cards
public struct ModelsSettingsView: View {
    @ObservedObject private var modelManager = ModelManager.shared
    @State private var selectedFilter: ModelFilter = .all

    public init() {}

    private var filteredModels: [TranscriptionModelInfo] {
        switch selectedFilter {
        case .all:
            return ModelRegistry.allModels
        case .fast:
            return ModelRegistry.allModels.filter { $0.speedRating >= 4 }
        case .accurate:
            return ModelRegistry.allModels.filter { $0.accuracyRating >= 5 }
        case .english:
            return ModelRegistry.allModels.filter { $0.languageSupport == .englishOnly }
        case .multilingual:
            return ModelRegistry.filter(languageSupport: .multilingual)
        }
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                SettingsPaneHeader(
                    "Speech Models",
                    description: "Choose the model that transcribes your speech, trading speed against accuracy and language coverage."
                )

                // Active model indicator
                if let modelInfo = ModelRegistry.info(for: modelManager.currentModelType) {
                    activeModelIndicator(modelInfo)
                    if let error = modelManager.downloadError {
                        Text(error)
                            .font(.callout)
                            .foregroundStyle(Color.statusError)
                            .textSelection(.enabled)
                    }
                }

                // Filters
                HStack(spacing: 6) {
                    ForEach(ModelFilter.allCases) { filter in
                        SettingsFilterPill(
                            title: filter.title,
                            isSelected: selectedFilter == filter
                        ) {
                            selectedFilter = filter
                        }
                    }
                    Spacer()
                }

                // Model Cards
                VStack(spacing: 10) {
                    ForEach(filteredModels) { modelInfo in
                        ModelCardView(modelInfo: modelInfo)
                            .disabled(modelManager.isDownloading && modelManager.currentModelType != modelInfo.type)
                    }
                }

                if modelManager.reclaimableBytes > 0 {
                    reclaimableStorage(modelManager.reclaimableBytes)
                }

                Spacer()
            }
            .padding(24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func activeModelIndicator(_ modelInfo: TranscriptionModelInfo) -> some View {
        HStack(spacing: 12) {
            IconTile(systemName: "waveform", isActive: true)

            VStack(alignment: .leading, spacing: 3) {
                Text("Active Model")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    Text(modelInfo.displayName)
                        .font(.headline)

                    if modelManager.isDownloading {
                        StatusCaption(text: "Downloading", color: .accentColor)
                    } else if modelManager.isPreloading {
                        ProgressView()
                            .controlSize(.small)
                    } else if modelManager.isModelLoaded {
                        StatusCaption(text: "Loaded", color: .statusOK)
                    } else if !modelManager.isModelReady {
                        StatusCaption(text: "Not downloaded", color: .statusWarning)
                    }
                }
            }

            Spacer()
            if modelInfo.type == .tinyASR {
                if modelManager.isDownloading {
                    ProgressView(value: modelManager.downloadProgress)
                        .progressViewStyle(.linear)
                        .frame(maxWidth: 80)
                    Button("Cancel") { modelManager.cancelDownload() }
                        .controlSize(.small)
                } else {
                    TinyASRLanguagePicker()
                    if !modelManager.isPreloading && !modelManager.isModelReady {
                        DownloadModelButton()
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }

    /// Offer to delete models an earlier FoxSay downloaded into a folder this
    /// version no longer reads. Only appears when there is something to remove,
    /// and only ever removes that older copy.
    private func reclaimableStorage(_ bytes: Int64) -> some View {
        HStack(spacing: 12) {
            IconTile(systemName: "internaldrive")

            VStack(alignment: .leading, spacing: 3) {
                Text("Unused model files")
                    .font(.headline)

                Text("An earlier version of FoxSay kept its speech models in a different folder. Nothing reads that copy now.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 12)

            Text(bytes.formatted(.byteCount(style: .file)))
                .font(.caption)
                .fontWeight(.medium)
                .monospacedDigit()

            Button("Remove") {
                Task { await modelManager.reclaimLegacyStorage() }
            }
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }
}

/// Shared by setup and settings. Opening the list never starts a download.
struct TinyASRLanguagePicker: View {
    @ObservedObject private var manager = ModelManager.shared
    @State private var showingLanguages = false
    @State private var search = ""
    @FocusState private var searching: Bool

    var body: some View {
        Button {
            search = ""
            showingLanguages = true
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "globe")
                Text(manager.tinyASRLanguage.title).lineLimit(1)
                Image(systemName: "chevron.down").font(.caption2)
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(manager.isDownloading || manager.isPreloading)
        .help("Choose a dictation language and download its pack if needed")
        .accessibilityLabel("Dictation language")
        .accessibilityValue(manager.tinyASRLanguage.title)
        .popover(isPresented: $showingLanguages) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Dictation language").font(.headline)
                TextField("Search by language or code", text: $search)
                    .textFieldStyle(.roundedBorder)
                    .focused($searching)
                let matches = TinyASRLanguage.search(search)
                if matches.isEmpty {
                    ContentUnavailableView.search(text: search)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(matches) { language in
                                row(language)
                            }
                        }
                    }
                    .id(search)
                }
                Text("Choose a language to download its pack. All packs share one speech detector.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .frame(width: 350, height: 390)
            .onAppear { searching = true }
        }
    }

    private func row(_ language: TinyASRLanguage) -> some View {
        let directory = ModelManager.modelsDirectory.appending(component: ModelType.tinyASR.rawValue)
        let pack = language.pack(in: directory)
        let bytes = pack.files
            .filter { !$0.hasExpectedSize(in: directory) }.reduce(Int64(0)) { $0 + $1.downloadSize }
        let selected = manager.tinyASRLanguage == language

        return Button {
            showingLanguages = false
            Task { await manager.selectTinyASRLanguage(language) }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "checkmark")
                    .foregroundStyle(Color.accentColor)
                    .opacity(selected ? 1 : 0)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(language.title).lineLimit(1)
                    Text("\(language.nativeName) · \(language.id)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if bytes > 0 {
                    Label(bytes.formatted(.byteCount(style: .file)), systemImage: "arrow.down.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color.statusOK)
                        .accessibilityHidden(true)
                }
            }
            .padding(6)
            .background(selected ? Color.accentColor.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityValue(bytes == 0 ? "Downloaded" : "")
        .help(pack.name)
    }
}

/// Downloads the current model, or the pack for the current tinyasr language.
private struct DownloadModelButton: View {
    var body: some View {
        Button("Download") {
            Task { try? await ModelManager.shared.downloadCurrentModel() }
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.small)
    }
}

/// Filter options for models
enum ModelFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case fast = "Fast"
    case accurate = "Accurate"
    case english = "English"
    case multilingual = "Multilingual"

    var id: String { rawValue }
    var title: String { rawValue }
}

/// Rich model card view
struct ModelCardView: View {
    let modelInfo: TranscriptionModelInfo
    @ObservedObject private var modelManager = ModelManager.shared

    private var isSelected: Bool {
        modelManager.currentModelType == modelInfo.type
    }

    var body: some View {
        Button {
            Task {
                await modelManager.selectModel(modelInfo.type)
            }
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                // Header row
                HStack(spacing: 12) {
                    IconTile(systemName: iconName, isActive: isSelected, size: 40)

                    // Title and badges
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            Text(modelInfo.displayName)
                                .font(.headline)

                            if isSelected && modelManager.isModelLoaded {
                                ChipLabel(text: "Active", tinted: true)
                            } else if isSelected {
                                ChipLabel(text: "Selected", tinted: true)
                            }
                        }

                        // Badges
                        HStack(spacing: 4) {
                            ForEach(modelInfo.badges, id: \.self) { badge in
                                ChipLabel(text: badge.rawValue, tinted: badge == .recommended)
                            }
                        }
                    }

                    Spacer()

                    // Status / Action
                    statusView
                }

                // Description
                Text(modelInfo.description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)

                // Metrics row
                HStack(spacing: 18) {
                    RatingDots(label: "Accuracy", value: modelInfo.accuracyRating)
                    RatingDots(label: "Speed", value: modelInfo.speedRating)

                    Spacer()

                    if modelInfo.type == .tinyASR {
                        metricValue("30–40 MB", label: "Per pack")
                    } else {
                        metricValue(modelInfo.formattedSize, label: "Size")
                    }
                    metricValue(modelInfo.languageSupport.rawValue, label: "Languages")
                }
            }
            .selectableCard(isSelected: isSelected)
        }
        .buttonStyle(.plain)
    }

    private var iconName: String {
        switch modelInfo.type {
        case .whisperTiny, .whisperBase, .whisperSmall, .whisperKit:
            return "waveform.badge.mic"
        case .whisperLargeTurbo:
            return "waveform.badge.magnifyingglass"
        case .parakeetV2:
            return "waveform"
        case .parakeetV3:
            return "globe"
        case .parakeetTdtCtc110m:
            return "waveform"
        case .parakeetJa:
            return "character.bubble"
        case .nemotronStreaming:
            return "text.cursor"
        case .tinyASR:
            return "cpu"
        }
    }

    private func metricValue(_ value: String, label: String) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(value)
                .font(.caption)
                .fontWeight(.medium)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }

    @ViewBuilder
    private var statusView: some View {
        let isCurrentModel = isSelected

        if isCurrentModel && modelManager.isDownloading {
            HStack(spacing: 6) {
                VStack(spacing: 4) {
                    // Nothing has arrived yet: the download stack spends its first
                    // several seconds listing the repository before a byte moves,
                    // and a determinate bar pinned at 0% through that reads as a
                    // download that never started.
                    if modelManager.downloadProgress > 0 {
                        ProgressView(value: modelManager.downloadProgress)
                            .progressViewStyle(.linear)
                            .frame(width: 70)
                        Text("\(Int(modelManager.downloadProgress * 100))%")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    } else {
                        ProgressView()
                            .controlSize(.small)
                        Text("Preparing…")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                // Pad the stop glyph so a near miss doesn't select the card.
                Button {
                    modelManager.cancelDownload()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                        .padding(6)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Stop downloading")
            }
        } else if isCurrentModel && modelManager.isPreloading {
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.small)
                Text("Loading…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else if isCurrentModel && modelInfo.type == .tinyASR && modelManager.downloadError == nil {
            // The active model header can be offscreen when selecting this card.
            HStack(spacing: 8) {
                TinyASRLanguagePicker()
                // The language shown may not have its pack yet.
                if !modelManager.isModelReady {
                    DownloadModelButton()
                }
            }
        } else if isCurrentModel && modelManager.isModelLoaded {
            Label("Ready", systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(Color.statusOK)
                .labelStyle(.titleAndIcon)
        } else if isCurrentModel && modelManager.isModelReady && modelManager.downloadError != nil {
            Button("Retry") {
                Task { await modelManager.preloadCurrentModel() }
            }
            .controlSize(.small)
        } else if isCurrentModel && modelManager.isModelReady {
            Label("Downloaded", systemImage: "checkmark.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else if isCurrentModel && !modelManager.isModelReady {
            DownloadModelButton()
        } else {
            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
    }
}

#Preview {
    ModelsSettingsView()
        .frame(width: 450, height: 600)
}
