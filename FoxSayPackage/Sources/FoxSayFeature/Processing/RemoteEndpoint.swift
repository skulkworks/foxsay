import Foundation

extension RemoteProvider {
    var endpoint: RemoteEndpoint {
        RemoteEndpoint(baseURL: baseURL, apiKey: apiKey)
    }
}

/// Identifies the credentials and server a model list belongs to, independent of the selected model.
struct RemoteEndpoint: Equatable, Sendable {
    let baseURL: URL?
    let apiKey: String?

    init(baseURL: String, apiKey: String?) {
        let url = URL(string: baseURL.trimmingCharacters(in: .whitespacesAndNewlines))
        if let url, let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme),
           let host = url.host, !host.isEmpty {
            self.baseURL = url
        } else {
            self.baseURL = nil
        }
        let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.apiKey = key == "" ? nil : key
    }

    private enum API {
        case openAI, google, openRouter, anthropic, compatible
    }

    private var api: API {
        switch baseURL?.host?.lowercased() {
        case "api.openai.com": .openAI
        case "generativelanguage.googleapis.com": .google
        case "openrouter.ai", "eu.openrouter.ai", "us.openrouter.ai": .openRouter
        case "api.anthropic.com": .anthropic
        default: .compatible
        }
    }

    var canListModels: Bool {
        baseURL != nil && (api == .compatible || apiKey != nil)
    }

    func authenticate(_ request: inout URLRequest, listingModels: Bool = false) {
        guard let apiKey else { return }
        switch api {
        case .anthropic:
            request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        case .google where listingModels:
            request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        default:
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
    }

    func modelIDs(using send: RemoteLLMService.SendRequest) async throws -> [String] {
        guard var url = baseURL else { throw RemoteLLMError.invalidURL }
        guard canListModels else { throw RemoteLLMError.missingAPIKey }

        // Google's native list includes generation methods. Keep /openai for chat requests.
        if api == .google, url.lastPathComponent == "openai" {
            url.deleteLastPathComponent()
        }
        url.appendPathComponent("models")
        if api == .openRouter {
            // The authenticated catalog respects the key's restrictions. Omitting offset and
            // limit requests the full list of text-output models.
            url.appendPathComponent("user")
        }

        var ids = Set<String>()
        var seenCursors = Set<String>()
        var pageURL = url
        while true {
            try Task.checkCancellation()
            var request = URLRequest(url: pageURL, cachePolicy: .reloadIgnoringLocalCacheData)
            authenticate(&request, listingModels: true)
            let (data, response) = try await send(request)
            guard let http = response as? HTTPURLResponse else { throw RemoteLLMError.noResponse }
            guard http.statusCode == 200 else {
                // Error bodies can echo the API key. Only surface the HTTP status.
                let message = HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
                throw RemoteLLMError.requestFailed(http.statusCode, message)
            }

            let (models, cursor) = try decodePage(data)
            for model in models {
                let id = model.trimmingCharacters(in: .whitespacesAndNewlines)
                if !id.isEmpty { ids.insert(id) }
            }
            guard let cursor else { break }
            guard let value = cursor.value, !value.isEmpty, seenCursors.insert(value).inserted else {
                throw RemoteLLMError.decodingFailed("Invalid model list cursor")
            }
            pageURL = try nextPage(of: url, cursor: cursor)
        }
        guard !ids.isEmpty else { throw RemoteLLMError.noTextModels }
        return ids.sorted()
    }

    private func nextPage(of url: URL, cursor: URLQueryItem) throws -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw RemoteLLMError.invalidURL
        }
        let items = (components.queryItems ?? []).filter { $0.name != cursor.name }
        components.queryItems = items + [cursor]
        // Some servers decode a literal '+' as a space in opaque page tokens.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let next = components.url else { throw RemoteLLMError.invalidURL }
        return next
    }

    private func decodePage(_ data: Data) throws -> ([String], URLQueryItem?) {
        let decoder = JSONDecoder()
        switch api {
        case .google:
            let page = try decoder.decode(GeminiPage.self, from: data)
            let cursor = page.nextPageToken.flatMap { $0.isEmpty ? nil : URLQueryItem(name: "pageToken", value: $0) }
            return (page.models.compactMap(\.textModelID), cursor)

        case .openRouter:
            let page = try decoder.decode(OpenRouterPage.self, from: data)
            return (page.data.filter(\.supportsTextChat).map(\.id), nil)

        case .openAI, .anthropic, .compatible:
            let page = try decoder.decode(ModelPage.self, from: data)
            let ids = page.data.map(\.id)
            let models = api == .openAI ? ids.filter(Self.isOpenAITextChatModel) : ids
            let cursor = page.has_more == true
                ? URLQueryItem(name: api == .anthropic ? "after_id" : "after", value: page.last_id)
                : nil
            return (models, cursor)
        }
    }

    // FoxSay sends plain text to /chat/completions. Some variants require a different
    // endpoint, specialize in audio, or always search the web before responding.
    private static let specializedVariants: Set<Substring> = [
        "audio", "codex", "computer", "cyber", "embedding", "healthcare", "image",
        "instruct", "live", "moderation", "pro", "realtime", "research", "search",
        "transcribe", "translate", "tts", "video", "voice"
    ]

    private static func isOpenAITextChatModel(_ id: String) -> Bool {
        // Only inspect the base model of a fine-tune, never its user-defined suffix.
        let normalized = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let parts = normalized.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        let base = parts.first == "ft" ? parts.dropFirst().first : parts.first
        guard let base else { return false }

        // OpenAI's /models omits endpoint capabilities. Recognize general-purpose
        // families across versions, named variants and dated snapshots. Apply this
        // fallback only to api.openai.com so local and gateway IDs stay intact.
        if base == "chat-latest" { return true }
        guard base.contains(/^(?:(?:chat)?gpt-\d+(?:\.\d+)?o?|o\d+)(?:-|$)/) else { return false }
        return specializedVariants.isDisjoint(with: base.split(separator: "-"))
    }
}

private struct ModelPage: Decodable {
    struct Model: Decodable {
        let id: String
    }
    let data: [Model]
    let has_more: Bool?
    let last_id: String?
}

private struct GeminiPage: Decodable {
    struct Model: Decodable {
        let name: String
        let supportedGenerationMethods: [String]?

        var textModelID: String? {
            guard supportedGenerationMethods?.contains("generateContent") == true else { return nil }
            let id = String(name.trimmingPrefix("models/"))
            // generateContent also serves specialized image and speech generators.
            let otherTasks: Set<Substring> = ["image", "tts", "audio", "live", "video", "music"]
            return otherTasks.isDisjoint(with: id.lowercased().split(separator: "-")) ? id : nil
        }
    }
    let models: [Model]
    let nextPageToken: String?
}

private struct OpenRouterPage: Decodable {
    struct Model: Decodable {
        struct Architecture: Decodable {
            let input_modalities: [String]?
            let output_modalities: [String]?
        }
        let id: String
        let architecture: Architecture?
        let endpoints: [String]?

        var supportsTextChat: Bool {
            architecture?.input_modalities?.contains("text") != false &&
            architecture?.output_modalities?.contains("text") != false &&
            endpoints?.contains("/api/v1/chat/completions") != false
        }
    }
    let data: [Model]
}
