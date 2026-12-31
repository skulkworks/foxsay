import Foundation

/// Manages transcription models and model downloads
@MainActor
public class ModelManager: ObservableObject {
    public static let shared = ModelManager()

    @Published public private(set) var currentModelType: ModelType
    @Published private(set) var tinyASRLanguage = TinyASRLanguage.saved()
    @Published public private(set) var isDownloading = false
    @Published public private(set) var downloadProgress: Double = 0
    @Published public private(set) var downloadError: String?
    @Published public private(set) var isModelReady = false
    @Published public private(set) var isPreloading = false
    @Published public private(set) var isModelLoaded = false
    /// Disk held by models an earlier version of FoxSay downloaded elsewhere.
    @Published public private(set) var reclaimableBytes: Int64 = 0

    private var models: [ModelType: any TranscriptionEngine] = [:]
    private var downloadTask: Task<Void, Error>?

    private init() {
        // Read from both old and new keys for backward compatibility
        let savedModel = UserDefaults.standard.string(forKey: "selectedModel")
            ?? UserDefaults.standard.string(forKey: "selectedEngine")
            ?? "parakeet"
        currentModelType = ModelType(rawValue: savedModel) ?? .parakeetV2

        // Initialize available models
        // Whisper variants
        models[.whisperTiny] = WhisperKitEngine(modelType: .whisperTiny)
        models[.whisperBase] = WhisperKitEngine(modelType: .whisperBase)
        models[.whisperSmall] = WhisperKitEngine(modelType: .whisperSmall)
        models[.whisperLargeTurbo] = WhisperKitEngine(modelType: .whisperLargeTurbo)
        models[.whisperKit] = models[.whisperBase]  // Legacy alias points to base

        // Parakeet variants
        models[.parakeetV2] = ParakeetEngine(version: .v2)
        models[.parakeetV3] = ParakeetEngine(version: .v3)
        models[.parakeetTdtCtc110m] = ParakeetEngine(version: .tdtCtc110m)
        models[.parakeetJa] = ParakeetEngine(version: .tdtJa)

        // Streaming
        models[.nemotronStreaming] = NemotronStreamingEngine()

        for model in LocalSpeechModel.allCases {
            models[model.type] = LocalSpeechEngine(model, language: tinyASRLanguage)
        }

        // Check initial model state and preload if ready
        Task {
            // Before deciding what is downloaded, let each model claim anything an
            // older FoxSay left in a different folder. Run first, or the update
            // that changed the folder reads as "model gone" and re-downloads it.
            for model in distinctModels {
                await model.adoptLegacyDownload()
            }

            if !isPreloading && !isModelLoaded && !isDownloading {
                await prepareSelection()
            }
            await refreshReclaimableStorage()
        }
    }

    /// Every engine, once each. `.whisperKit` is an alias holding the same object
    /// as `.whisperBase`, so walking the dictionary itself visits one twice —
    /// harmless when asking each to do something idempotent, wrong when adding
    /// their numbers up.
    private var distinctModels: [any TranscriptionEngine] {
        models.compactMap { type, model in type == .whisperKit ? nil : model }
    }

    /// Get the currently selected model
    public var currentModel: (any TranscriptionEngine)? {
        models[currentModelType]
    }

    /// Select a different model
    public func selectModel(_ type: ModelType) async {
        guard !isDownloading, type != currentModelType || (!isPreloading && !isModelLoaded) else { return }
        let previous = currentModel as? LocalSpeechEngine
        currentModelType = type
        UserDefaults.standard.set(type.rawValue, forKey: "selectedModel")
        downloadError = nil
        isModelReady = false
        isModelLoaded = false
        await prepareSelection(unloading: previous)
    }

    /// Only an explicit language choice starts a download. Restoring settings
    /// at launch and selecting the tinyasr card must leave the network idle.
    func selectTinyASRLanguage(_ language: TinyASRLanguage) async {
        guard currentModelType == .tinyASR, !isDownloading, !isPreloading,
              let previous = currentModel as? LocalSpeechEngine else { return }
        tinyASRLanguage = language
        UserDefaults.standard.set(language.id, forKey: TinyASRLanguage.defaultsKey)
        downloadError = nil

        if isModelLoaded, previous.pack?.codes.contains(language.id) == true {
            await previous.useLanguage(language)
            return
        }

        models[.tinyASR] = LocalSpeechEngine(.tinyASR, language: language)
        isModelReady = false
        isModelLoaded = false
        await prepareSelection(unloading: previous)
        guard currentModelType == .tinyASR, tinyASRLanguage == language, !isModelReady else { return }
        // The shared download path publishes errors, cancellation and progress
        // to both the setup assistant and the Speech Models pane.
        try? await downloadCurrentModel()
    }

    /// File checks can take a moment on large models. Keep the download
    /// button hidden until we've established that files are missing.
    private func prepareSelection(unloading previous: LocalSpeechEngine? = nil) async {
        let type = currentModelType
        isPreloading = true
        // Avoid keeping multiple large ONNX sessions resident after switching.
        await previous?.unload()
        guard currentModelType == type else { return }
        await refreshModelReadyState()
        guard currentModelType == type else { return }
        isPreloading = false
        if isModelReady { await preloadCurrentModel() }
    }

    // MARK: - Backward Compatibility

    /// Alias for currentModelType (backward compatibility)
    public var currentEngineType: ModelType { currentModelType }

    /// Alias for currentModel (backward compatibility)
    public var currentEngine: (any TranscriptionEngine)? { currentModel }

    /// Alias for isModelLoaded (backward compatibility)
    public var isEngineReady: Bool { isModelLoaded }

    /// Select engine (backward compatibility)
    public func selectEngine(_ type: ModelType) async {
        await selectModel(type)
    }

    /// Refresh the model ready state
    public func refreshModelReadyState() async {
        guard let model = currentModel else {
            isModelReady = false
            isModelLoaded = false
            return
        }
        let type = currentModelType
        let ready = await model.isModelDownloaded
        guard currentModelType == type else { return }
        isModelReady = ready
        if !ready { isModelLoaded = false }
    }

    /// Preload the current model into memory
    public func preloadCurrentModel() async {
        guard let model = currentModel else { return }
        guard isModelReady else { return }
        guard !isModelLoaded, !isPreloading else { return }

        let type = currentModelType
        downloadError = nil
        isPreloading = true
        print("FoxSay: Starting model preload...")

        do {
            try await model.preload()
            guard currentModelType == type else { return }
            isModelLoaded = true
            print("FoxSay: Model preload complete")
        } catch {
            guard currentModelType == type else { return }
            print("FoxSay: Model preload failed: \(error)")
            if model is LocalSpeechEngine { downloadError = error.localizedDescription }
        }

        isPreloading = false
    }

    // Backward compatibility alias
    public func preloadCurrentEngine() async {
        await preloadCurrentModel()
    }

    /// Download the model for the current selection
    public func downloadCurrentModel() async throws {
        guard !isDownloading, !isPreloading else { throw CancellationError() }
        guard let model = currentModel else {
            throw TranscriptionError.engineNotAvailable
        }

        isDownloading = true
        downloadProgress = 0
        downloadError = nil

        // Start progress polling task
        let progressTask = Task {
            while !Task.isCancelled {
                let progress = await model.downloadProgress
                await MainActor.run {
                    self.downloadProgress = progress
                }
                try await Task.sleep(nanoseconds: 100_000_000)  // 100ms
            }
        }
        defer { progressTask.cancel() }

        // The download runs in a task we hold on to, which is what makes
        // cancelDownload() work: without a handle on it, cancelling could only
        // ever hide the progress bar and leave the download running.
        let download = Task { try await model.downloadModel() }
        downloadTask = download
        defer { downloadTask = nil }

        do {
            try await download.value

            downloadProgress = 1.0
            await refreshModelReadyState()
            isDownloading = false

            // Preload the model after download
            await preloadCurrentModel()
        } catch is CancellationError {
            // The user stopped it. Nothing to report as an error.
            // Still rethrown, so a caller doesn't mistake a stopped download for
            // a finished one and move on to whatever comes after it.
            isDownloading = false
            downloadProgress = 0
            await refreshModelReadyState()
            throw CancellationError()
        } catch {
            isDownloading = false
            downloadError = error.localizedDescription
            throw error
        }
    }

    /// Stop a running download.
    /// Completed, verified files can be reused on the next attempt.
    public func cancelDownload() {
        downloadTask?.cancel()
    }

    /// Delete model copies left behind by an earlier version of FoxSay.
    public func reclaimLegacyStorage() async {
        for model in distinctModels {
            await model.reclaimLegacyStorage()
        }
        await refreshReclaimableStorage()
    }

    private func refreshReclaimableStorage() async {
        var total: Int64 = 0
        for model in distinctModels {
            total += await model.reclaimableBytes
        }
        reclaimableBytes = total
    }

    /// Transcribe audio using the current model
    public func transcribe(audioBuffer: [Float]) async throws -> TranscriptionResult {
        guard let model = currentModel else {
            throw TranscriptionError.engineNotAvailable
        }

        guard await model.isModelDownloaded else {
            throw TranscriptionError.modelNotDownloaded
        }

        let startTime = CFAbsoluteTimeGetCurrent()
        let result = try await model.transcribe(audioBuffer: audioBuffer)
        let processingTime = CFAbsoluteTimeGetCurrent() - startTime

        return TranscriptionResult(
            text: result.text,
            confidence: result.confidence,
            processingTime: processingTime,
            wasDevCorrected: result.wasDevCorrected,
            originalText: result.originalText
        )
    }

    /// Cancel ongoing transcription
    public func cancelTranscription() async {
        await currentModel?.cancel()
    }

    /// Clean up resources
    public func cleanup() async {
        cancelDownload()
        await cancelTranscription()
    }

    /// Get model directory path (nonisolated for use in actors)
    public nonisolated static var modelsDirectory: URL {
        let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        ).first!
        return appSupport.appendingPathComponent("FoxSay/Models", isDirectory: true)
    }
}

/// Type alias for backward compatibility
public typealias EngineManager = ModelManager
