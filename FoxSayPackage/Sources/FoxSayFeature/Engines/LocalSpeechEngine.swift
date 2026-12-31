import Foundation
import os
import TinyASR

/// One actor owns the native recognizer and serializes access to its sessions.
actor LocalSpeechEngine: TranscriptionEngine {
    private enum Recognizer {
        case gigaAM(GigaAMRecognizer)
        case tinyASR(TinyASR.Model)
    }

    private let model: LocalSpeechModel
    private let directory: URL
    private let files: [SpeechModelFile]
    private var language: TinyASRLanguage
    nonisolated let pack: TinyASRPack?
    private let progress = ModelDownloadProgress()
    private let cancelled = OSAllocatedUnfairLock(initialState: false)
    private var recognizer: Recognizer?
    private var verified = false

    nonisolated var identifier: String { model.type.rawValue }
    nonisolated var name: String { model.type.displayName }
    nonisolated var modelSize: Int64 { files.reduce(0) { $0 + $1.downloadSize } }
    nonisolated var downloadProgress: Double { progress.value }

    init(_ model: LocalSpeechModel, root: URL = ModelManager.modelsDirectory,
         language: TinyASRLanguage = .russian) {
        self.model = model
        self.language = language
        let folder = root.appending(component: model.type.rawValue, directoryHint: .isDirectory)
        directory = folder
        pack = model == .tinyASR ? language.pack(in: folder) : nil
        files = model.files(for: pack ?? .original)
    }

    /// The decoder accepts a language per utterance. Keep the loaded weights
    /// when a second language uses the same pack.
    func useLanguage(_ selection: TinyASRLanguage) {
        guard pack?.codes.contains(selection.id) == true else { return }
        language = selection
    }

    var isModelDownloaded: Bool {
        // A selection checks readiness, then preloads and transcribes. Hash
        // once per selection rather than reading 804 MB on every hotkey press.
        guard files.allSatisfy({ $0.hasExpectedSize(in: directory) }) else {
            verified = false
            return false
        }
        if !verified {
            verified = files.allSatisfy { $0.isValid(in: directory) }
        }
        return verified
    }

    func downloadModel() async throws {
        do {
            try await model.download(files, to: directory, progress: progress)
            verified = true
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw error
        }
    }

    func preload() throws {
        guard recognizer == nil else { return }
        guard isModelDownloaded else { throw TranscriptionError.modelNotDownloaded }
        switch model {
        case .v4, .multilingual:
            recognizer = .gigaAM(try GigaAMRecognizer(model: model, directory: directory))
        case .tinyASR:
            guard let pack else { throw TranscriptionError.engineNotAvailable }
            let tiny = try pack.withModelURL(in: directory) { url in
                try TinyASR.Model(asrURL: url, vadURL: directory.appending(component: LocalSpeechModel.vad.name),
                                  threads: 4)
            }
            guard tiny.languages.contains(language.id) else {
                throw TranscriptionError.transcriptionFailed("Language unavailable in the installed tinyasr pack.")
            }
            recognizer = .tinyASR(tiny)
        }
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
        let text: String
        switch recognizer {
        case .gigaAM(let gigaAM):
            text = try gigaAM.transcribe(audioBuffer, checkCancellation: checkCancellation)
        case .tinyASR(let tiny):
            let file = try tiny.makeFileRecognizer(language: language.id)
            var words = [TinyASR.Word]()
            for start in stride(from: 0, to: audioBuffer.count, by: 16_000) {
                try checkCancellation()
                let end = min(start + 16_000, audioBuffer.count)
                let pcm = audioBuffer[start..<end].map { min(1, max(-1, $0)) }
                words += try file.push(pcm)
            }
            words += try file.finish()
            text = TinyASR.Word.render(words)
        case nil:
            throw TranscriptionError.engineNotAvailable
        }
        try checkCancellation()
        return TranscriptionResult(text: text)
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
