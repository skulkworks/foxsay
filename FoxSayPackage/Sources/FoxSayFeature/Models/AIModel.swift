import Foundation

/// Represents an AI model that can be downloaded and used for text transformation
public struct AIModel: Codable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let description: String
    public let huggingFaceId: String
    public let sizeBytes: Int64
    public let capabilities: [String]
    public let isRecommended: Bool
    /// No longer offered, but still works for anyone who has it.
    public let isRetired: Bool

    public init(
        id: String,
        name: String,
        description: String,
        huggingFaceId: String,
        sizeBytes: Int64,
        capabilities: [String],
        isRecommended: Bool = false,
        isRetired: Bool = false
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.huggingFaceId = huggingFaceId
        self.sizeBytes = sizeBytes
        self.capabilities = capabilities
        self.isRecommended = isRecommended
        self.isRetired = isRetired
    }

    /// Format the size for display (e.g., "900 MB", "1.8 GB")
    public var formattedSize: String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: sizeBytes)
    }

    /// Short name for status display (e.g., "Llama 3B", "Qwen 1.5B")
    public var shortName: String {
        // Remove common suffixes and simplify
        var short = name
            .replacingOccurrences(of: " Instruct", with: "")
            .replacingOccurrences(of: " Mini", with: "")
            .replacingOccurrences(of: "2.5 ", with: "")
            .replacingOccurrences(of: "3.2 ", with: "")

        // Truncate if still too long
        if short.count > 15 {
            short = String(short.prefix(15))
        }
        return short
    }

    /// Every AI model FoxSay knows how to run.
    ///
    /// Chosen by running the vocal-corrections and proofread prompts over 22 models in
    /// January 2027. What matters most is leaving text alone when it contains no
    /// correction, and published scores don't predict that, so test a new model on
    /// FoxSay's own prompts before adding it.
    ///
    /// Retire an entry rather than deleting it. Without one, FoxSay can't load a model
    /// somebody has downloaded and selected, or remove its files.
    public static let registry: [AIModel] = [
        AIModel(
            id: "qwen-1.5b-instruct",
            name: "Qwen 2.5 1.5B Instruct",
            description: "Small and quick. Applies spoken corrections and leaves everything else alone.",
            huggingFaceId: "mlx-community/Qwen2.5-1.5B-Instruct-4bit",
            sizeBytes: 900_000_000,
            capabilities: ["general", "coding"],
            isRecommended: true
        ),
        AIModel(
            id: "qwen3.5-4b",
            name: "Qwen3.5 4B",
            description: "Best quality. The most accurate with spoken corrections and proofreading. Best with 16 GB of memory.",
            huggingFaceId: "mlx-community/Qwen3.5-4B-4bit",
            sizeBytes: 3_060_000_000,
            capabilities: ["general", "coding", "creative"]
        ),
        AIModel(
            id: "gemma-4-e2b-instruct",
            name: "Gemma 4 E2B",
            description: "Strong at proofreading and rewriting, but may trim ordinary sentences. Best with 16 GB of memory.",
            huggingFaceId: "mlx-community/gemma-4-e2b-it-4bit",
            sizeBytes: 3_580_000_000,
            capabilities: ["general", "creative"]
        ),

        // Retired
        AIModel(
            id: "qwen3-1.7b",
            name: "Qwen3 1.7B",
            description: "Alibaba's latest small model. Fast, with excellent instruction following.",
            huggingFaceId: "Qwen/Qwen3-1.7B-MLX-4bit",
            sizeBytes: 914_000_000,
            capabilities: ["general", "coding"],
            isRetired: true
        ),
        AIModel(
            id: "lfm2-1.2b",
            name: "LFM2 1.2B",
            description: "Liquid AI's on-device model. Extremely fast responses.",
            huggingFaceId: "mlx-community/LFM2-1.2B-4bit",
            sizeBytes: 660_000_000,
            capabilities: ["general"],
            isRetired: true
        ),
        AIModel(
            id: "llama-3.2-1b-instruct",
            name: "Llama 3.2 1B Instruct",
            description: "Meta's tiny model. Fastest Llama for quick corrections.",
            huggingFaceId: "mlx-community/Llama-3.2-1B-Instruct-4bit",
            sizeBytes: 710_000_000,
            capabilities: ["general"],
            isRetired: true
        ),
        AIModel(
            id: "gemma-3-1b-instruct",
            name: "Gemma 3 1B Instruct",
            description: "Google's latest compact model. Tiny but slower inference.",
            huggingFaceId: "mlx-community/gemma-3-1b-it-4bit",
            sizeBytes: 733_000_000,
            capabilities: ["general"],
            isRetired: true
        ),
        AIModel(
            id: "gemma-2-2b-instruct",
            name: "Gemma 2 2B Instruct",
            description: "Google's compact model. Fast and memory efficient.",
            huggingFaceId: "mlx-community/gemma-2-2b-it-4bit",
            sizeBytes: 1_400_000_000,
            capabilities: ["general"],
            isRetired: true
        ),
        AIModel(
            id: "qwen-coder-1.5b-instruct",
            name: "Qwen 2.5 Coder 1.5B",
            description: "Fast, instruction-following model. Best for precise text tasks.",
            huggingFaceId: "mlx-community/Qwen2.5-Coder-1.5B-Instruct-4bit",
            sizeBytes: 900_000_000,
            capabilities: ["coding", "general"],
            isRetired: true
        ),
        AIModel(
            id: "qwen3.5-2b",
            name: "Qwen3.5 2B",
            description: "Newest Qwen generation. Top quality for its size, 200+ languages.",
            huggingFaceId: "mlx-community/Qwen3.5-2B-4bit",
            sizeBytes: 1_750_000_000,
            capabilities: ["general", "coding", "creative"],
            isRetired: true
        ),
        AIModel(
            id: "qwen3-4b-instruct",
            name: "Qwen3 4B Instruct",
            description: "Alibaba's latest 4B model. Best small model quality with dual-mode reasoning.",
            huggingFaceId: "mlx-community/Qwen3-4B-Instruct-2507-4bit",
            sizeBytes: 2_260_000_000,
            capabilities: ["general", "coding", "creative"],
            isRetired: true
        ),
        AIModel(
            id: "qwen-coder-3b-instruct",
            name: "Qwen 2.5 Coder 3B",
            description: "Larger coder model. Better instruction following.",
            huggingFaceId: "mlx-community/Qwen2.5-Coder-3B-Instruct-4bit",
            sizeBytes: 1_800_000_000,
            capabilities: ["coding", "general", "creative"],
            isRetired: true
        ),
        AIModel(
            id: "qwen-3b-instruct",
            name: "Qwen 2.5 3B Instruct",
            description: "Balanced performance and quality for most use cases.",
            huggingFaceId: "mlx-community/Qwen2.5-3B-Instruct-4bit",
            sizeBytes: 1_800_000_000,
            capabilities: ["general", "coding", "creative"],
            isRetired: true
        ),
        AIModel(
            id: "llama-3.2-3b-instruct",
            name: "Llama 3.2 3B Instruct",
            description: "Meta's latest small model. Good general performance.",
            huggingFaceId: "mlx-community/Llama-3.2-3B-Instruct-4bit",
            sizeBytes: 1_900_000_000,
            capabilities: ["general", "coding"],
            isRetired: true
        ),
        AIModel(
            id: "phi-4-mini",
            name: "Phi 4 Mini (3.8B)",
            description: "Microsoft's latest small model. Excellent reasoning.",
            huggingFaceId: "mlx-community/phi-4-mini-instruct-4bit",
            sizeBytes: 2_300_000_000,
            capabilities: ["general", "coding", "creative"],
            isRetired: true
        ),
        AIModel(
            id: "mistral-nemo-12b",
            name: "Mistral NeMo 12B",
            description: "High quality model. Best results, requires more memory.",
            huggingFaceId: "mlx-community/Mistral-Nemo-Instruct-2407-4bit",
            sizeBytes: 7_000_000_000,
            capabilities: ["general", "coding", "creative"],
            isRetired: true
        ),
    ]

    /// The models to offer: the current ones, plus any retired one still in use.
    static func offered(downloaded: Set<String>, selected: String?) -> [AIModel] {
        registry.filter { !$0.isRetired || downloaded.contains($0.id) || $0.id == selected }
    }

    /// Get an AI model by its ID
    public static func model(withId id: String) -> AIModel? {
        registry.first { $0.id == id }
    }
}
