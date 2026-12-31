import Foundation

/// Protocol defining the interface for speech-to-text engines
public protocol TranscriptionEngine: Sendable {
    /// Display name of the engine
    var name: String { get }

    /// Unique identifier for the engine
    var identifier: String { get }

    /// Whether the model is downloaded and ready to use
    var isModelDownloaded: Bool { get async }

    /// Current download progress (0.0 - 1.0)
    var downloadProgress: Double { get async }

    /// Size of the model in bytes (for display purposes)
    var modelSize: Int64 { get }

    /// Download the model files
    func downloadModel() async throws

    /// Take over a model an earlier version of FoxSay downloaded somewhere else,
    /// so that updating the app doesn't cost the user a re-download.
    func adoptLegacyDownload() async

    /// Disk taken up by a copy of this model that an earlier version of FoxSay
    /// downloaded and nothing uses any more. Zero when there is nothing to reclaim.
    var reclaimableBytes: Int64 { get async }

    /// Delete that copy.
    func reclaimLegacyStorage() async

    /// Transcribe audio buffer to text
    /// - Parameter audioBuffer: Float array of audio samples at 16kHz mono
    /// - Returns: Transcription result
    func transcribe(audioBuffer: [Float]) async throws -> TranscriptionResult

    /// Cancel any ongoing transcription
    func cancel() async

    /// Preload the model into memory for faster first transcription
    func preload() async throws
}

extension TranscriptionEngine {
    /// Most engines have never moved their models, so there is nothing to adopt
    /// and nothing left behind to reclaim.
    public func adoptLegacyDownload() async {}
    public var reclaimableBytes: Int64 {
        get async { 0 }
    }
    public func reclaimLegacyStorage() async {}
}

/// Errors that can occur during transcription
public enum TranscriptionError: LocalizedError {
    case modelNotDownloaded
    case transcriptionFailed(String)
    case cancelled
    case invalidAudio
    case engineNotAvailable

    public var errorDescription: String? {
        switch self {
        case .modelNotDownloaded:
            return "Model not downloaded"
        case .transcriptionFailed(let reason):
            return "Transcription failed: \(reason)"
        case .cancelled:
            return "Transcription cancelled"
        case .invalidAudio:
            return "Invalid audio data"
        case .engineNotAvailable:
            return "Engine not available"
        }
    }
}

/// Available model types
public enum ModelType: String, CaseIterable, Identifiable, Codable, Sendable {
    // Whisper variants via WhisperKit
    case whisperTiny = "whisper-tiny"
    case whisperBase = "whisper-base"
    case whisperSmall = "whisper-small"
    case whisperLargeTurbo = "whisper-large-turbo"

    // Parakeet variants via FluidAudio
    case parakeetV2 = "parakeet"  // Keep raw value for backward compatibility
    case parakeetV3 = "parakeet-v3"
    case parakeetTdtCtc110m = "parakeet-tdt-ctc-110m"
    case parakeetJa = "parakeet-ja"

    // Streaming via FluidAudio — transcribes while you speak
    case nemotronStreaming = "nemotron-streaming"

    case gigaAMv4 = "gigaam-v4-rnnt"
    case gigaAMMultilingualV2 = "gigaam-multilingual-v2-rnnt"
    // Preserve the saved selection and shared cache of the original three-language build.
    case tinyASR = "tinyasr-en-ru-uk"

    // Legacy alias
    case whisperKit = "whisperkit"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .whisperTiny: return "Whisper Tiny"
        case .whisperBase, .whisperKit: return "Whisper Base"
        case .whisperSmall: return "Whisper Small"
        case .whisperLargeTurbo: return "Whisper Large Turbo"
        case .parakeetV2: return "Parakeet V2"
        case .parakeetV3: return "Parakeet V3"
        case .parakeetTdtCtc110m: return "Parakeet TDT-CTC 110M"
        case .parakeetJa: return "Parakeet Japanese"
        case .nemotronStreaming: return "Nemotron Streaming"
        case .gigaAMv4: return "GigaAM-v4 RNN-T"
        case .gigaAMMultilingualV2: return "GigaAM Multilingual v2"
        case .tinyASR: return "tinyasr"
        }
    }

    public var shortName: String {
        switch self {
        case .whisperTiny: return "Whisper Tiny"
        case .whisperBase, .whisperKit: return "Whisper Base"
        case .whisperSmall: return "Whisper Small"
        case .whisperLargeTurbo: return "Whisper Turbo"
        case .parakeetV2: return "Parakeet V2"
        case .parakeetV3: return "Parakeet V3"
        case .parakeetTdtCtc110m: return "Parakeet 110M"
        case .parakeetJa: return "Parakeet JA"
        case .nemotronStreaming: return "Nemotron Live"
        case .gigaAMv4: return "GigaAM-v4"
        case .gigaAMMultilingualV2: return "GigaAM Multi v2"
        case .tinyASR: return displayName
        }
    }

    public var description: String {
        switch self {
        case .whisperTiny:
            return "Fastest, good for quick dictation (~39MB)"
        case .whisperBase, .whisperKit:
            return "Fast and reliable (~74MB)"
        case .whisperSmall:
            return "Good balance of speed and accuracy (~244MB)"
        case .whisperLargeTurbo:
            return "Best accuracy, optimized for speed (~809MB)"
        case .parakeetV2:
            return "English-only, highest recall (~450MB)"
        case .parakeetV3:
            return "Multilingual, 25 languages (~480MB)"
        case .parakeetTdtCtc110m:
            return "English-only, smallest and fastest Parakeet (~230MB)"
        case .parakeetJa:
            return "Japanese-only, tuned for Japanese speech (~620MB)"
        case .nemotronStreaming:
            return "Types as you speak, English (~590MB)"
        case .gigaAMv4:
            return "Russian and English with automatic punctuation (254 MB)"
        case .gigaAMMultilingualV2:
            return "Automatic language detection across 21 languages (804 MB)"
        case .tinyASR:
            return "Choose a language to download its pack (30–40 MB)."
        }
    }

    public var isMultilingual: Bool {
        switch self {
        case .whisperTiny, .whisperBase, .whisperKit, .whisperSmall, .whisperLargeTurbo, .parakeetV3,
             .gigaAMv4, .gigaAMMultilingualV2, .tinyASR:
            return true
        case .parakeetV2, .parakeetTdtCtc110m, .parakeetJa, .nemotronStreaming:
            return false
        }
    }

    /// Whether this model transcribes while the user is still speaking.
    public var isStreaming: Bool {
        self == .nemotronStreaming
    }

    /// WhisperKit model name for this type
    public var whisperKitModelName: String? {
        switch self {
        case .whisperTiny: return "tiny"
        case .whisperBase, .whisperKit: return "base"
        case .whisperSmall: return "small"
        case .whisperLargeTurbo: return "large-v3-turbo"
        default: return nil
        }
    }

    /// Whether this is a Whisper-based model
    public var isWhisperModel: Bool {
        whisperKitModelName != nil
    }
}

/// Type alias for backward compatibility
public typealias EngineType = ModelType
