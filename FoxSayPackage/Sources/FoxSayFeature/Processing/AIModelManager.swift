import Foundation
import MLXLLM
import MLXLMCommon
// MLXHuggingFace supplies the #hubDownloader / #huggingFaceTokenizerLoader macros.
// HuggingFace and Tokenizers must also be in scope: the macros expand to
// HuggingFace.HubClient and Tokenizers references at the call site.
import MLXHuggingFace
import HuggingFace
import Tokenizers

/// Manages AI models for text transformation
@MainActor
public class AIModelManager: ObservableObject {
    public static let shared = AIModelManager()

    // MARK: - UserDefaults Keys

    private static let downloadedModelsKey = "aiDownloadedModelIds"
    private static let selectedModelIdKey = "aiSelectedModelId"

    // MARK: - Published Properties

    /// IDs of downloaded models
    @Published public private(set) var downloadedModelIds: Set<String> = []

    /// Currently selected model ID
    @Published public var selectedModelId: String? {
        didSet {
            UserDefaults.standard.set(selectedModelId, forKey: Self.selectedModelIdKey)
            // Unload current model when selection changes
            if selectedModelId != oldValue {
                unload()
            }
        }
    }

    /// Download state
    @Published public private(set) var isDownloading = false
    @Published public private(set) var downloadProgress: Double = 0
    @Published public private(set) var downloadError: String?
    @Published public private(set) var downloadingModelId: String?

    /// Model loading state
    @Published public private(set) var isPreloading = false
    @Published public private(set) var isModelLoaded = false

    /// The currently loaded model container
    private var loadedModel: ModelContainer?
    private var loadedModelId: String?

    // MARK: - Computed Properties

    /// The models to show in settings
    public var availableModels: [AIModel] {
        AIModel.offered(downloaded: downloadedModelIds, selected: selectedModelId)
    }

    /// Whether the selected model is ready (downloaded)
    public var isModelReady: Bool {
        guard let selectedId = selectedModelId else { return false }
        return downloadedModelIds.contains(selectedId)
    }

    /// Get the currently selected model
    public var selectedModel: AIModel? {
        guard let id = selectedModelId else { return nil }
        return AIModel.model(withId: id)
    }

    // MARK: - Initialization

    private init() {
        // Load downloaded model IDs from UserDefaults
        if let data = UserDefaults.standard.data(forKey: Self.downloadedModelsKey),
           let ids = try? JSONDecoder().decode(Set<String>.self, from: data) {
            downloadedModelIds = ids
        }

        // Load selected model ID
        selectedModelId = UserDefaults.standard.string(forKey: Self.selectedModelIdKey)

        // Validate downloaded models still exist on disk
        Task {
            await validateDownloadedModels()
            // Preload selected model if available
            if isModelReady {
                try? await preload()
            }
        }
    }

    // MARK: - Model Management

    /// Check if a specific model is downloaded
    public func isDownloaded(_ modelId: String) -> Bool {
        downloadedModelIds.contains(modelId)
    }

    /// The folder the hub downloader keeps a model in. Ask the library rather than
    /// spelling the path out: it moved from ~/Library/Caches/models to the shared
    /// Hugging Face cache in 2.0.0, and a hardcoded copy of the old path made every
    /// model look deleted at the next launch.
    nonisolated static func directory(of model: AIModel, in cache: HubCache = .default) -> URL? {
        Repo.ID(rawValue: model.huggingFaceId).map { cache.repoDirectory(repo: $0, kind: .model) }
    }

    /// Check that a model's configuration and all its weights are on disk, so a
    /// download that was cut short doesn't count.
    nonisolated static func existsOnDisk(_ model: AIModel, in cache: HubCache = .default) -> Bool {
        struct Index: Decodable { let weight_map: [String: String] }
        let files = FileManager.default
        guard let snapshots = directory(of: model, in: cache)?.appending(component: "snapshots"),
              let revisions = try? files.contentsOfDirectory(at: snapshots, includingPropertiesForKeys: nil)
        else { return false }

        return revisions.contains { revision in
            func has(_ name: String) -> Bool {
                files.fileExists(atPath: revision.appending(path: name).path)
            }
            guard has("config.json") else { return false }
            if let data = try? Data(contentsOf: revision.appending(component: "model.safetensors.index.json")),
               let index = try? JSONDecoder().decode(Index.self, from: data) {
                return Set(index.weight_map.values).allSatisfy(has)
            }
            let names = (try? files.contentsOfDirectory(atPath: revision.path)) ?? []
            return names.contains { $0.hasSuffix(".safetensors") && has($0) }
        }
    }

    /// Match the list of downloaded models to what is on disk. This also brings back
    /// models that 2.0.0 to 2.3.0 downloaded and then lost track of.
    private func validateDownloadedModels() async {
        let onDisk = await Task.detached {
            Set(AIModel.registry.filter { Self.existsOnDisk($0) }.map(\.id))
        }.value

        if onDisk != downloadedModelIds {
            downloadedModelIds = onDisk
            saveDownloadedModelIds()
        }
    }

    /// Download a model
    public func downloadModel(_ model: AIModel) async throws {
        guard !isDownloading else { return }
        guard !downloadedModelIds.contains(model.id) else { return }

        isDownloading = true
        downloadProgress = 0
        downloadError = nil
        downloadingModelId = model.id

        print("FoxSay: Starting AI model download: \(model.huggingFaceId)")

        do {
            // Load the model - this downloads it if not cached.
            //
            // The reported fraction is real, straight from the hub downloader.
            // A timer used to walk the bar to 80% over its first sixteen seconds
            // alongside this, and whichever number was higher won — so on any
            // model that took more than sixteen seconds to fetch, which is all
            // of them, the bar raced ahead of the download and then sat still
            // waiting for reality to catch up. Only the real number now.
            let container = try await loadModelContainer(
                from: #hubDownloader(),
                using: #huggingFaceTokenizerLoader(),
                id: model.huggingFaceId
            ) { progress in
                Task { @MainActor in
                    let fraction = progress.fractionCompleted
                    if fraction > self.downloadProgress {
                        self.downloadProgress = fraction
                    }
                }
            }

            downloadProgress = 0.95

            // Store the loaded model if this is the selected model
            if selectedModelId == model.id {
                loadedModel = container
                loadedModelId = model.id
                isModelLoaded = true
            }

            downloadProgress = 1.0
            isDownloading = false
            downloadingModelId = nil

            // Mark as downloaded
            downloadedModelIds.insert(model.id)
            saveDownloadedModelIds()

            print("FoxSay: AI model download complete: \(model.name)")
        } catch {
            isDownloading = false
            downloadingModelId = nil
            downloadError = error.localizedDescription
            print("FoxSay: AI model download failed: \(error)")
            throw error
        }
    }

    /// Delete a downloaded model
    public func deleteModel(_ model: AIModel) {
        guard downloadedModelIds.contains(model.id) else { return }

        // Unload if this is the currently loaded model
        if loadedModelId == model.id {
            unload()
        }

        // Remove from disk
        if let directory = Self.directory(of: model) {
            try? FileManager.default.removeItem(at: directory)
        }

        // Update state
        downloadedModelIds.remove(model.id)
        saveDownloadedModelIds()

        // Clear selection if this was the selected model
        if selectedModelId == model.id {
            selectedModelId = nil
        }

        print("FoxSay: AI model deleted: \(model.name)")
    }

    /// Select a model
    public func selectModel(_ model: AIModel) {
        selectedModelId = model.id
    }

    /// Preload the selected model into memory
    public func preload() async throws {
        guard loadedModel == nil else { return }
        guard let model = selectedModel else {
            throw AIModelError.noModelSelected
        }
        guard downloadedModelIds.contains(model.id) else {
            throw AIModelError.modelNotDownloaded
        }

        isPreloading = true
        print("FoxSay: Preloading AI model: \(model.name)")

        do {
            let startTime = CFAbsoluteTimeGetCurrent()
            loadedModel = try await loadModelContainer(
                from: #hubDownloader(),
                using: #huggingFaceTokenizerLoader(),
                id: model.huggingFaceId
            )
            loadedModelId = model.id
            let loadTime = CFAbsoluteTimeGetCurrent() - startTime

            print("FoxSay: AI model preloaded in \(String(format: "%.2f", loadTime))s")

            isPreloading = false
            isModelLoaded = true
        } catch {
            isPreloading = false
            print("FoxSay: AI model preload failed: \(error)")
            throw error
        }
    }

    /// Get the loaded model container for inference
    public func getModel() async throws -> ModelContainer {
        if let model = loadedModel, loadedModelId == selectedModelId {
            return model
        }

        // Try to load if downloaded
        if isModelReady {
            try await preload()
            if let model = loadedModel {
                return model
            }
        }

        throw AIModelError.modelNotDownloaded
    }

    /// Unload the model from memory
    public func unload() {
        loadedModel = nil
        loadedModelId = nil
        isModelLoaded = false
    }

    /// Deactivate the current model (unload but keep downloaded)
    public func deactivateModel() {
        unload()
        selectedModelId = nil
        print("FoxSay: AI model deactivated")
    }

    /// Cancel ongoing download
    public func cancelDownload() {
        // Note: The actual download cancellation would need task management
        isDownloading = false
        downloadingModelId = nil
        downloadProgress = 0
    }

    // MARK: - Persistence

    private func saveDownloadedModelIds() {
        if let data = try? JSONEncoder().encode(downloadedModelIds) {
            UserDefaults.standard.set(data, forKey: Self.downloadedModelsKey)
        }
    }
}

// MARK: - Errors

public enum AIModelError: Error, LocalizedError {
    case noModelSelected
    case modelNotDownloaded
    case inferenceFailed(String)
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .noModelSelected:
            return "No AI model selected"
        case .modelNotDownloaded:
            return "AI model not downloaded"
        case .inferenceFailed(let message):
            return "AI inference failed: \(message)"
        case .invalidResponse:
            return "Invalid response from AI model"
        }
    }
}
