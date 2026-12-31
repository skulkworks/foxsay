import Foundation
import os.log

private let providerLog = OSLog(subsystem: "com.foxsay", category: "LLM-PROVIDER")

/// Result of a connection test to a remote provider
public enum ConnectionTestResult: Equatable, Sendable {
    case idle
    case testing
    case success([String])
    case failure(String)

    init(_ result: Result<[String], RemoteLLMError>) {
        switch result {
        case .success(let ids): self = .success(ids)
        case .failure(let error): self = .failure(error.localizedDescription)
        }
    }
}

/// Central coordinator for LLM providers (local and remote)
@MainActor
public class LLMProviderManager: ObservableObject {
    public static let shared = LLMProviderManager(defaults: .standard)

    typealias ModelList = Result<[String], RemoteLLMError>
    private let defaults: UserDefaults
    private let listModels: @MainActor (RemoteProvider) async -> ModelList
    private var activeTests: [UUID: Task<ModelList, Never>] = [:]

    // MARK: - UserDefaults Keys

    private static let providerTypeKey = "llmProviderType"
    private static let remoteProvidersKey = "llmRemoteProviders"
    private static let selectedRemoteProviderIdKey = "llmSelectedRemoteProviderId"

    // MARK: - Published Properties

    /// The type of provider currently selected
    @Published public var providerType: LLMProviderType {
        didSet {
            defaults.set(providerType.rawValue, forKey: Self.providerTypeKey)
            os_log(.info, log: providerLog, "Provider type changed to: %{public}@", providerType.rawValue)
        }
    }

    /// List of configured remote providers
    @Published public var remoteProviders: [RemoteProvider] {
        didSet {
            saveRemoteProviders()
        }
    }

    /// ID of the currently selected remote provider
    @Published public var selectedRemoteProviderId: UUID? {
        didSet {
            if let id = selectedRemoteProviderId {
                defaults.set(id.uuidString, forKey: Self.selectedRemoteProviderIdKey)
            } else {
                defaults.removeObject(forKey: Self.selectedRemoteProviderIdKey)
            }
        }
    }

    /// Successful results also serve as the in-memory model cache.
    @Published public private(set) var connectionTestResults: [UUID: ConnectionTestResult] = [:]

    // MARK: - Computed Properties

    /// Whether ANY provider is ready to use (local model OR remote provider)
    public var isReady: Bool {
        isLocalReady || isRemoteReady
    }

    /// Whether a local model is ready
    public var isLocalReady: Bool {
        AIModelManager.shared.isModelReady
    }

    /// Whether a remote provider is ready
    public var isRemoteReady: Bool {
        guard let selectedId = selectedRemoteProviderId,
              let provider = remoteProviders.first(where: { $0.id == selectedId }),
              provider.isEnabled else {
            return false
        }
        return true
    }

    /// The actual active provider type (based on what's configured, not the tab)
    public var activeProviderType: LLMProviderType? {
        if isLocalReady { return .local }
        if isRemoteReady { return .remote }
        return nil
    }

    /// Get the currently selected remote provider
    public var selectedRemoteProvider: RemoteProvider? {
        guard let id = selectedRemoteProviderId else { return nil }
        return remoteProviders.first { $0.id == id }
    }

    // MARK: - Initialization

    init(
        defaults: UserDefaults,
        listModels: @escaping @MainActor (RemoteProvider) async -> ModelList = {
            await RemoteLLMService(provider: $0).testConnection()
        }
    ) {
        self.defaults = defaults
        self.listModels = listModels

        // Load provider type
        if let typeString = defaults.string(forKey: Self.providerTypeKey),
           let type = LLMProviderType(rawValue: typeString) {
            providerType = type
        } else {
            providerType = .local
        }

        // Load remote providers
        if let data = defaults.data(forKey: Self.remoteProvidersKey),
           let providers = try? JSONDecoder().decode([RemoteProvider].self, from: data) {
            remoteProviders = providers
            // Ensure all built-in presets exist (restore any that were deleted)
            restoreMissingPresets()
        } else {
            // Initialize with presets
            remoteProviders = RemoteProvider.presets.map { $0.createCopy() }
        }

        // Load selected remote provider ID
        if let idString = defaults.string(forKey: Self.selectedRemoteProviderIdKey),
           let id = UUID(uuidString: idString) {
            selectedRemoteProviderId = id
        }

        os_log(.info, log: providerLog, "LLMProviderManager initialized: type=%{public}@, providers=%d",
               providerType.rawValue, remoteProviders.count)
    }

    /// Restore any missing built-in presets
    private func restoreMissingPresets() {
        let existingURLs = Set(remoteProviders.map { $0.baseURL })
        for preset in RemoteProvider.presets {
            if !existingURLs.contains(preset.baseURL) {
                os_log(.info, log: providerLog, "Restoring missing preset: %{public}@", preset.name)
                remoteProviders.insert(preset.createCopy(), at: 0)
            }
        }
    }

    // MARK: - Provider Management

    /// Get the appropriate transformer based on what's actually active
    public func getTransformer() async -> (any TextTransformer)? {
        // Check what's actually active (local takes priority if both are somehow configured)
        if isLocalReady {
            return LocalLLMTransformer.shared
        }
        if isRemoteReady, let provider = selectedRemoteProvider, provider.isEnabled {
            return RemoteLLMService(provider: provider)
        }
        return nil
    }

    /// Add a new remote provider
    public func addProvider(_ provider: RemoteProvider) {
        remoteProviders.append(provider)
    }

    /// Update an existing remote provider
    /// Changing the model does not affect the endpoint's catalog or credentials.
    @discardableResult
    public func updateProvider(_ provider: RemoteProvider) -> Bool {
        guard let index = remoteProviders.firstIndex(where: { $0.id == provider.id }) else {
            return false
        }

        let oldProvider = remoteProviders[index]
        let credentialsChanged = oldProvider.endpoint != provider.endpoint
        var updatedProvider = provider
        updatedProvider.isVerified = !credentialsChanged && oldProvider.isVerified
        if credentialsChanged {
            resetConnectionTest(for: provider)
        }

        remoteProviders[index] = updatedProvider
        return credentialsChanged
    }

    /// Delete a remote provider (built-in providers cannot be deleted)
    public func deleteProvider(_ provider: RemoteProvider) {
        guard !provider.isBuiltIn else {
            os_log(.info, log: providerLog, "Cannot delete built-in provider: %{public}@", provider.name)
            return
        }
        remoteProviders.removeAll { $0.id == provider.id }
        if selectedRemoteProviderId == provider.id {
            selectedRemoteProviderId = nil
        }
        activeTests.removeValue(forKey: provider.id)?.cancel()
        connectionTestResults[provider.id] = nil
    }

    /// Select a remote provider (also switches to remote mode and deactivates local model)
    public func selectProvider(_ provider: RemoteProvider) {
        // Deactivate local model when switching to remote
        AIModelManager.shared.deactivateModel()

        selectedRemoteProviderId = provider.id
        providerType = .remote
        os_log(.info, log: providerLog, "Selected remote provider: %{public}@", provider.name)
    }

    /// Activate local mode (deactivates remote provider)
    public func activateLocalMode() {
        selectedRemoteProviderId = nil
        providerType = .local
        os_log(.info, log: providerLog, "Switched to local mode")
    }

    /// Deactivate all providers (both local and remote)
    public func deactivate() {
        // Deactivate local model if active
        if AIModelManager.shared.isModelReady {
            AIModelManager.shared.deactivateModel()
        }
        // Deselect remote provider if selected
        if selectedRemoteProviderId != nil {
            selectedRemoteProviderId = nil
        }
        os_log(.info, log: providerLog, "All providers deactivated")
    }

    /// Commit the editor's result only on save. A cancelled edit must not change the saved catalog.
    func saveProvider(_ provider: RemoteProvider, discovery: ConnectionTestResult) {
        let needsTest: Bool
        if remoteProviders.contains(where: { $0.id == provider.id }) {
            needsTest = updateProvider(provider)
        } else {
            addProvider(provider)
            needsTest = true
        }

        switch discovery {
        case .success, .failure:
            record(discovery, for: provider)
        case .idle, .testing:
            if (needsTest || discovery == .testing) && provider.endpoint.canListModels {
                Task { await testConnection(for: provider) }
            }
        }
    }

    /// Ignore responses from a previous key, URL, deleted provider or superseded test.
    public func testConnection(for provider: RemoteProvider) async {
        guard remoteProviders.contains(where: { $0.id == provider.id && $0.endpoint == provider.endpoint }) else { return }
        let test = Task { await listModels(provider) }
        activeTests.updateValue(test, forKey: provider.id)?.cancel()
        connectionTestResults[provider.id] = .testing
        let result = await test.value
        guard !test.isCancelled else { return }
        record(ConnectionTestResult(result), for: provider)
    }

    private func record(_ result: ConnectionTestResult, for provider: RemoteProvider) {
        guard let index = remoteProviders.firstIndex(where: { $0.id == provider.id }),
              remoteProviders[index].endpoint == provider.endpoint else { return }
        activeTests.removeValue(forKey: provider.id)?.cancel()
        connectionTestResults[provider.id] = result
        if case .success = result {
            remoteProviders[index].isVerified = true
        } else {
            remoteProviders[index].isVerified = false
        }
    }

    /// Reset connection test result for a provider
    public func resetConnectionTest(for provider: RemoteProvider) {
        activeTests.removeValue(forKey: provider.id)?.cancel()
        connectionTestResults[provider.id] = .idle
    }

    // MARK: - Persistence

    private func saveRemoteProviders() {
        if let data = try? JSONEncoder().encode(remoteProviders) {
            defaults.set(data, forKey: Self.remoteProvidersKey)
        }
    }
}
