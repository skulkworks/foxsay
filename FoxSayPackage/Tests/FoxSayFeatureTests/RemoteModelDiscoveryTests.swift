import Foundation
import Testing
@testable import FoxSayFeature

private func response(_ request: URLRequest, _ json: String, status: Int = 200) throws -> (Data, URLResponse) {
    let url = try #require(request.url)
    let http = try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
    return (Data(json.utf8), http)
}

@Suite("Remote text model discovery")
struct RemoteModelDiscoveryTests {
    @Test("OpenAI includes new model versions and follows the original page cursor")
    func openAI() async throws {
        let provider = RemoteProvider(name: "Renamed", baseURL: "https://api.openai.com/v1/", apiKey: " key\n")
        let service = RemoteLLMService(provider: provider) { request in
            #expect(request.httpMethod == "GET")
            #expect(request.cachePolicy == .reloadIgnoringLocalCacheData)
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer key")
            #expect(request.url?.path == "/v1/models")
            if request.url?.query == nil {
                return try response(request, """
                {"data":[{"id":"gpt-5.3-chat-latest"},{"id":"gpt-5.4"},{"id":"o3"},
                         {"id":"gpt-4o-transcribe"},{"id":"gpt-image-1"},{"id":"text-embedding-3-small"}],
                 "has_more":true,"last_id":"text-embedding-3-small"}
                """)
            }
            #expect(request.url?.query == "after=text-embedding-3-small")
            return try response(request, """
            {"data":[{"id":"gpt-5.4"},{"id":"gpt-99.8-future"},{"id":" gpt-5.4-mini "},{"id":" "},
                     {"id":"ft:gpt-4.1:team:tts:id"},{"id":"omni-moderation-latest"},{"id":"whisper-1"},
                     {"id":"gpt-4o-realtime-preview"},{"id":"gpt-3.5-turbo-instruct"},{"id":"dall-e-3"},
                     {"id":"gpt-5.4-pro"},{"id":"gpt-4o-mini-tts"},{"id":"sora-2"}],"has_more":false}
            """)
        }
        let models = try await service.testConnection().get()
        #expect(models == [
            "ft:gpt-4.1:team:tts:id", "gpt-5.3-chat-latest", "gpt-5.4", "gpt-5.4-mini", "gpt-99.8-future", "o3"
        ])
    }

    @Test("OpenAI lists general text chat aliases, snapshots and fine-tunes without probing generation")
    func openAITextChat() async throws {
        let provider = RemoteProvider(name: "OpenAI", baseURL: "https://api.openai.com/v1", apiKey: "key")
        let accepted = [
            "chat-latest", "chatgpt-4o-latest", "gpt-4o-mini-2024-07-18", "gpt-5.4-nano",
            "gpt-6.3-astra", "gpt-6.2-sol", "o4-mini", "ft:gpt-4.1-mini:team:live-search:id"
        ]
        let excluded = [
            "gpt-live-1.2", "gpt-audio-mini", "gpt-4o-audio-preview", "gpt-4o-mini-search-preview",
            "gpt-5-search-api-2025-10-14", "gpt-6.3-astra-healthcare", "gpt-5.4-pro-2026-03-05",
            "gpt-5.3-codex", "o4-mini-deep-research", "o3-pro", "gpt-4o-realtime-preview",
            "ft:gpt-4o-mini-tts:team:chat:id", "ft::team:gpt-5.4:id", "future-family-pro"
        ]
        let data = try JSONEncoder().encode(["data": (accepted + excluded).map { ["id": $0] }])
        let service = RemoteLLMService(provider: provider) { request in
            #expect(request.httpMethod == "GET")
            #expect(request.url?.absoluteString == "https://api.openai.com/v1/models")
            return try response(request, String(decoding: data, as: UTF8.self))
        }
        let models = try await service.testConnection().get()
        #expect(models == accepted.sorted())
    }

    @Test("A catalog of specialized OpenAI models reports no text chat models")
    func specializedOnly() async {
        let provider = RemoteProvider(name: "OpenAI", baseURL: "https://api.openai.com/v1", apiKey: "key")
        let service = RemoteLLMService(provider: provider) { request in
            try response(request, #"{"data":[{"id":"gpt-live-1.2"},{"id":"gpt-6.1-terra-healthcare"}]}"#)
        }
        guard case .failure(.noTextModels) = await service.testConnection() else {
            Issue.record("Expected an empty text model list")
            return
        }
    }

    @Test("Gemini uses the native catalog but sends the manual ID to the OpenAI chat endpoint")
    func google() async throws {
        let provider = RemoteProvider(
            name: "Google", baseURL: "https://generativelanguage.googleapis.com/v1beta/openai/",
            apiKey: "key", modelName: "custom-model"
        )
        let service = RemoteLLMService(provider: provider) { request in
            if request.httpMethod == "POST" {
                #expect(request.url?.path == "/v1beta/openai/chat/completions")
                #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer key")
                #expect(request.value(forHTTPHeaderField: "x-goog-api-key") == nil)
                let data = try #require(request.httpBody)
                let body = try JSONSerialization.jsonObject(with: data) as? [String: Any]
                #expect(body?["model"] as? String == "custom-model")
                return try response(request, #"{"choices":[{"message":{"content":"Edited."}}]}"#)
            }
            #expect(request.value(forHTTPHeaderField: "x-goog-api-key") == "key")
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            #expect(request.url?.path == "/v1beta/models")
            if request.url?.query == nil {
                return try response(request, """
                {"models":[
                    {"name":"models/gemini-custom","supportedGenerationMethods":["generateContent","countTokens"]},
                    {"name":"models/gemini-embedding","supportedGenerationMethods":["embedContent"]},
                    {"name":"models/gemini-image-preview","supportedGenerationMethods":["generateContent"]},
                    {"name":"models/gemini-tts","supportedGenerationMethods":["generateContent"]},
                    {"name":"models/unspecified"}
                ],"nextPageToken":"a+b&c="}
                """)
            }
            #expect(request.url?.query == "pageToken=a%2Bb%26c%3D")
            return try response(request, """
            {"models":[{"name":"models/gemma","supportedGenerationMethods":["generateContent"]}],"nextPageToken":""}
            """)
        }
        let models = try await service.testConnection().get()
        #expect(models == ["gemini-custom", "gemma"])
        let transformed = try await service.transform("Draft", prompt: "Edit {input}")
        #expect(transformed == "Edited.")
    }

    @Test("OpenRouter uses the key-specific catalog and checks text I/O and chat support")
    func openRouter() async throws {
        let provider = RemoteProvider(name: "Router", baseURL: "https://openrouter.ai/api/v1", apiKey: "key")
        let service = RemoteLLMService(provider: provider) { request in
            #expect(request.url?.absoluteString == "https://openrouter.ai/api/v1/models/user")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer key")
            return try response(request, """
            {"data":[
                {"id":"openrouter/free"},
                {"id":"vendor/mixed","architecture":{"input_modalities":["image","text"],"output_modalities":["text"]},
                 "endpoints":["/api/v1/chat/completions"]},
                {"id":"vendor/no-input","architecture":{"input_modalities":["image"]}},
                {"id":"vendor/no-output","architecture":{"output_modalities":["audio"]}},
                {"id":"vendor/responses","endpoints":["/api/v1/responses"]}
            ]}
            """)
        }
        let models = try await service.testConnection().get()
        #expect(models == ["openrouter/free", "vendor/mixed"])
    }

    @Test("Anthropic authenticates every page and uses after_id")
    func anthropic() async throws {
        let provider = RemoteProvider(name: "Claude", baseURL: "https://api.anthropic.com/v1", apiKey: "key")
        let service = RemoteLLMService(provider: provider) { request in
            #expect(request.value(forHTTPHeaderField: "x-api-key") == "key")
            #expect(request.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            #expect(request.url?.path == "/v1/models")
            if request.url?.query == nil {
                return try response(request, #"{"data":[{"id":"first"}],"has_more":true,"last_id":"first"}"#)
            }
            #expect(request.url?.query == "after_id=first")
            return try response(request, #"{"data":[{"id":"second"}],"has_more":false}"#)
        }
        let models = try await service.testConnection().get()
        #expect(models == ["first", "second"])
    }

    @Test("OpenAI-compatible servers preserve arbitrary IDs and accept optional authentication", arguments: [
        "http://localhost:1234/v1", "http://localhost:11434/v1", "https://api.anthropic.com.example.org/openai.com/v1"
    ])
    func compatible(baseURL: String) async throws {
        let key = baseURL.hasPrefix("https") ? "key" : nil
        let provider = RemoteProvider(name: "OpenAI", baseURL: baseURL, apiKey: key)
        let service = RemoteLLMService(provider: provider) { request in
            #expect(request.url?.absoluteString == baseURL + "/models")
            #expect(request.value(forHTTPHeaderField: "Authorization") == key.map { "Bearer " + $0 })
            #expect(request.value(forHTTPHeaderField: "x-api-key") == nil)
            return try response(request, #"{"data":[{"id":"local/pro:7b","architecture":"llama"},{"id":"custom-tts"}]}"#)
        }
        let models = try await service.testConnection().get()
        #expect(models == ["custom-tts", "local/pro:7b"])
    }

    @Test("Missing keys and malformed URLs fail before a request is sent", arguments: [
        "https://api.openai.com/v1", "https://api.anthropic.com/v1", "https://openrouter.ai/api/v1",
        "https://generativelanguage.googleapis.com/v1beta/openai", "localhost:1234/v1", "file:///tmp"
    ])
    func invalidConfiguration(baseURL: String) async {
        let provider = RemoteProvider(name: "Provider", baseURL: baseURL, apiKey: "  ")
        let service = RemoteLLMService(provider: provider) { _ in
            Issue.record("Unexpected request")
            throw URLError(.badURL)
        }
        let result = await service.testConnection()
        switch result {
        case .failure(.missingAPIKey): #expect(baseURL.hasPrefix("https"))
        case .failure(.invalidURL): #expect(!baseURL.hasPrefix("https"))
        default: Issue.record("Expected a configuration error")
        }
    }

    @Test("A failed page never exposes the response body or returns partial results")
    func unauthorized() async {
        let provider = RemoteProvider(name: "OpenAI", baseURL: "https://api.openai.com/v1", apiKey: "test-key")
        let service = RemoteLLMService(provider: provider) { request in
            if request.url?.query == nil {
                return try response(request, #"{"data":[{"id":"ok"}],"has_more":true,"last_id":"ok"}"#)
            }
            return try response(request, #"{"error":{"message":"Invalid test-key"}}"#, status: 401)
        }
        guard case .failure(let error) = await service.testConnection() else {
            Issue.record("Expected a failure")
            return
        }
        #expect(error.localizedDescription.contains("401"))
        #expect(!error.localizedDescription.contains("test-key"))
    }

    @Test("Invalid payloads, missing cursors and pagination loops fail closed", arguments: [
        "not JSON", "{}", #"{"error":"unauthorized"}"#,
        #"{"data":[{"id":"first"}],"has_more":true}"#,
        #"{"data":[{"id":"first"}],"has_more":true,"last_id":"first"}"#
    ])
    func malformedPage(json: String) async {
        let provider = RemoteProvider(name: "OpenAI", baseURL: "https://api.openai.com/v1", apiKey: "key")
        let service = RemoteLLMService(provider: provider) { try response($0, json) }
        guard case .failure(.decodingFailed) = await service.testConnection() else {
            Issue.record("Expected an invalid model list")
            return
        }
    }

    @Test("Empty text catalogs and offline servers give distinct failures")
    func noModels() async {
        let provider = RemoteProvider(name: "OpenAI", baseURL: "https://api.openai.com/v1", apiKey: "key")
        let empty = RemoteLLMService(provider: provider) { try response($0, #"{"data":[{"id":"whisper-1"}]}"#) }
        let offline = RemoteLLMService(provider: provider) { _ in throw URLError(.notConnectedToInternet) }
        guard case .failure(.noTextModels) = await empty.testConnection(),
              case .failure(.connectionFailed) = await offline.testConnection() else {
            Issue.record("Expected separate empty and offline errors")
            return
        }
    }
}

@Suite("Remote provider model cache")
@MainActor
struct RemoteProviderCacheTests {
    @Test("A manual model survives refresh, failure and reload. Only URL or key changes invalidate the list")
    func manualModel() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let manager = LLMProviderManager(defaults: defaults) { _ in .failure(.noResponse) }
        var provider = RemoteProvider(name: "Custom", baseURL: "http://localhost:1234/v1", modelName: "custom")
        manager.saveProvider(provider, discovery: .success(["one", "two"]))
        provider.modelName = "another-manual-id"
        #expect(!manager.updateProvider(provider))
        #expect(manager.connectionTestResults[provider.id] == .success(["one", "two"]))
        #expect(manager.remoteProviders.first { $0.id == provider.id }?.isVerified == true)

        provider.apiKey = "key"
        #expect(manager.updateProvider(provider))
        #expect(manager.connectionTestResults[provider.id] == .idle)
        #expect(manager.remoteProviders.first { $0.id == provider.id }?.isVerified == false)
        manager.saveProvider(provider, discovery: .success(["three"]))
        provider.baseURL = "http://localhost:11434/v1"
        #expect(manager.updateProvider(provider))
        #expect(manager.connectionTestResults[provider.id] == .idle)

        manager.saveProvider(provider, discovery: .success(["four"]))
        await manager.testConnection(for: provider)
        #expect(manager.connectionTestResults[provider.id] == .failure(RemoteLLMError.noResponse.localizedDescription))
        let reloaded = LLMProviderManager(defaults: defaults)
        let saved = try #require(reloaded.remoteProviders.first { $0.id == provider.id })
        #expect(saved.modelName == "another-manual-id")
        #expect(!saved.isVerified)
        #expect(reloaded.connectionTestResults[provider.id] == nil)
    }

    @Test("Late results cannot overwrite a new catalog or restore a deleted provider")
    func staleResult() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        weak var owner: LLMProviderManager?
        let manager = LLMProviderManager(defaults: defaults) { provider in
            if provider.apiKey == "old" {
                var updated = provider
                updated.apiKey = "new"
                owner?.saveProvider(updated, discovery: .success(["new-model"]))
            } else {
                owner?.deleteProvider(provider)
            }
            #expect(Task.isCancelled)
            return .success(["obsolete"])
        }
        owner = manager
        let provider = RemoteProvider(name: "Custom", baseURL: "http://localhost:1234/v1", apiKey: "old")
        manager.addProvider(provider)
        await manager.testConnection(for: provider)
        #expect(manager.connectionTestResults[provider.id] == .success(["new-model"]))
        let updated = try #require(manager.remoteProviders.first { $0.id == provider.id })
        await manager.testConnection(for: updated)
        #expect(manager.connectionTestResults[provider.id] == nil)
        #expect(!manager.remoteProviders.contains { $0.id == provider.id })
    }
}
