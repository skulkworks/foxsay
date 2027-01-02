import Foundation
import os
import TinyASR

/// Owns one tinyasr language pack and serializes access to its native model.
actor TinyASREngine: TranscriptionEngine {
    nonisolated let pack: TinyASRPack
    private let directory: URL
    private var language: TinyASRLanguage
    private let progress = ModelDownloadProgress()
    private let cancelled = OSAllocatedUnfairLock(initialState: false)
    private var recognizer: TinyASR.Model?
    private var verified = false

    nonisolated var identifier: String { ModelType.tinyASR.rawValue }
    nonisolated var name: String { ModelType.tinyASR.displayName }
    nonisolated var modelSize: Int64 { pack.downloadSize }
    nonisolated var downloadProgress: Double { progress.value }

    init(root: URL = ModelManager.modelsDirectory, language: TinyASRLanguage) {
        self.language = language
        let folder = root.appending(component: ModelType.tinyASR.rawValue, directoryHint: .isDirectory)
        directory = folder
        pack = language.pack(in: folder)
    }

    /// The decoder accepts a language per utterance. Keep the loaded weights
    /// when a second language uses the same pack.
    func useLanguage(_ selection: TinyASRLanguage) {
        guard pack.codes.contains(selection.id) else { return }
        language = selection
    }

    var isModelDownloaded: Bool {
        // Check sizes on every use, but hash the files only once per selection.
        guard pack.files.allSatisfy({ $0.hasExpectedSize(in: directory) }) else {
            verified = false
            return false
        }
        if !verified {
            verified = pack.files.allSatisfy { $0.isValid(in: directory) }
        }
        return verified
    }

    func downloadModel() async throws {
        do {
            try await pack.download(to: directory, progress: progress)
            verified = true
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw error
        }
    }

    func preload() throws {
        guard recognizer == nil else { return }
        guard isModelDownloaded else { throw TranscriptionError.modelNotDownloaded }
        let model = try pack.withModelURL(in: directory) { url in
            try TinyASR.Model(asrURL: url, vadURL: directory.appending(component: TinyASRPack.vad.name),
                              threads: 4)
        }
        guard model.languages.contains(language.id) else {
            throw TranscriptionError.transcriptionFailed("Language unavailable in the installed tinyasr pack.")
        }
        recognizer = model
    }

    func unload() {
        recognizer = nil
        verified = false
    }

    func transcribe(audioBuffer: [Float]) throws -> TranscriptionResult {
        cancelled.withLock { $0 = false }
        try checkCancellation()
        guard !audioBuffer.isEmpty, audioBuffer.allSatisfy(\.isFinite) else {
            throw TranscriptionError.invalidAudio
        }
        try preload()
        guard let recognizer else { throw TranscriptionError.engineNotAvailable }
        let file = try recognizer.makeFileRecognizer(language: language.id)
        var words = [TinyASR.Word]()
        for start in stride(from: 0, to: audioBuffer.count, by: 16_000) {
            try checkCancellation()
            let end = min(start + 16_000, audioBuffer.count)
            let pcm = audioBuffer[start..<end].map { min(1, max(-1, $0)) }
            words += try file.push(pcm)
        }
        words += try file.finish()
        try checkCancellation()
        return TranscriptionResult(text: TinyASR.Word.render(words))
    }

    // Synchronous native inference occupies the actor until the chunk ends.
    nonisolated func cancel() async {
        cancelled.withLock { $0 = true }
    }

    private func checkCancellation() throws {
        try Task.checkCancellation()
        if cancelled.withLock({ $0 }) { throw TranscriptionError.cancelled }
    }
}
