import AVFoundation
import Foundation
import Testing
@testable import FoxSayFeature

@Suite("Local speech recognition")
struct LocalSpeechTests {
    @Test("The three packages are selectable, multilingual and use the batch path")
    func registry() throws {
        let models = LocalSpeechModel.allCases
        let expected: Set<ModelType> = [.gigaAMv4, .gigaAMMultilingualV2, .tinyASR]
        #expect(Set(models.map(\.type)) == expected)
        let multilingual = ModelRegistry.filter(languageSupport: .multilingual).map(\.type)
        for model in models {
            let engine = LocalSpeechEngine(model)
            let info = try #require(ModelRegistry.info(for: model.type))
            #expect(info.id == engine.identifier)
            #expect(info.displayName == engine.name)
            #expect(info.sizeBytes == engine.modelSize)
            #expect(multilingual.contains(model.type))
            #expect(!model.type.isStreaming)
            #expect(!model.type.isWhisperModel)
            #expect(model.source.scheme == "https")
            #expect(model.source.pathComponents.contains { $0.count == 40 })
            #expect(model.files.allSatisfy { $0.sha256.count == 64 && $0.bytes > 0 })
        }
    }

    @Test("An absent model never triggers a network request on dictation")
    func absentWeights() async throws {
        let root = URL.temporaryDirectory.appending(component: UUID().uuidString)
        for model in LocalSpeechModel.allCases {
            let engine = LocalSpeechEngine(model, root: root)
            #expect(await engine.isModelDownloaded == false)
            do {
                _ = try await engine.transcribe(audioBuffer: [0.2])
                Issue.record("Missing weights should prevent inference")
            } catch TranscriptionError.modelNotDownloaded {}
        }
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }

    @Test("Invalid input is rejected before loading native models")
    func invalidAudio() async throws {
        let engine = LocalSpeechEngine(.tinyASR)
        for samples: [Float] in [[], [.nan], [0, .infinity]] {
            do {
                _ = try await engine.transcribe(audioBuffer: samples)
                Issue.record("Invalid audio was accepted")
            } catch TranscriptionError.invalidAudio {}
        }
    }

    @Test("Corrupt or truncated downloads cannot replace a working model")
    func fileIntegrity() throws {
        let root = URL.temporaryDirectory.appending(component: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = SpeechModelFile(name: "test.tzf", bytes: 12,
            sha256: "09ca7e4eaa6e8ae9c7d261167129184883644d07dfba7cbfbc4c8a2e08360d5b", gzipBytes: 32)
        let source = root.appending(component: file.remoteName)
        let destination = root.appending(component: file.name)
        let compressed = try #require(Data(base64Encoded: "H4sIAAAAAAAA/8tIzcnJ11Eozy/KSQEAOnKr/wwAAAA="))
        try Data("wrong, world".utf8).write(to: destination)
        #expect(file.hasExpectedSize(in: root))
        #expect(!file.isValid(in: root))
        try compressed.write(to: source)
        try file.install(from: source, in: root)
        #expect(file.isValid(in: root))
        try compressed.prefix(12).write(to: source)
        #expect(throws: CocoaError.self) { try file.install(from: source, in: root) }
        #expect(try String(contentsOf: destination, encoding: .utf8) == "hello, world")
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).count == 2)
    }

    @Test("The log-mel frontend pads short audio, applies the log floor and keeps channels first")
    func features() throws {
        let silence = try GigaAMFeatures.logMel([0])
        #expect(silence.count == 64 * 99)
        #expect(silence.allSatisfy { abs($0 - log(Float(1e-9))) < 0.0001 })

        // An impulse at the peak of the first Hann window has unit power at every bin.
        var samples = [Float](repeating: 0, count: 32_000)
        samples[160] = 1
        let spectrum = try GigaAMFeatures.logMel(samples)
        #expect(spectrum.count == 64 * 199)
        #expect(spectrum[199 * 32] > 0)
        #expect(spectrum[199 * 32 + 1] == silence[0])
    }

    @Test("Full-context decoding splits a long clip inside a pause, leaving the tail intact")
    func longDictation() {
        let rate = 16_000
        var clip = [Float](repeating: 0.5, count: 26 * rate)
        let pause = 17 * rate..<18 * rate
        clip.replaceSubrange(pause, with: repeatElement(0, count: pause.count))
        let end = GigaAMRecognizer.chunkEnd(in: clip, from: 0)
        #expect(pause.contains(end))
        #expect(GigaAMRecognizer.chunkEnd(in: clip, from: end) == clip.count)
    }

    @Test("SentencePiece boundaries become spaces and non-contiguous token IDs fail")
    func vocabulary() throws {
        let pieces = try GigaAMRecognizer.parseVocabulary("<unk> 0\n▁привет 1\n! 2\n<blk> 3\n")
        #expect(pieces[1] + pieces[2] == " привет!")
        #expect(throws: CocoaError.self) {
            try GigaAMRecognizer.parseVocabulary("<unk> 0\n▁text 2\n<blk> 3\n")
        }
    }

    @Test("Installed models transcribe a Russian speech fixture offline",
          .enabled(if: ProcessInfo.processInfo.environment["FOXSAY_ASR_TEST_AUDIO"] != nil))
    func installedModels() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["FOXSAY_ASR_TEST_AUDIO"])
        let audio = try AVAudioFile(forReading: URL(fileURLWithPath: path))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: audio.processingFormat,
                                                 frameCapacity: AVAudioFrameCount(audio.length)))
        try audio.read(into: buffer)
        let channel = try #require(buffer.floatChannelData?[0])
        let samples = Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
        for model in LocalSpeechModel.allCases {
            let engine = LocalSpeechEngine(model)
            try #require(await engine.isModelDownloaded)
            try await engine.preload()
            let text = try await engine.transcribe(audioBuffer: samples).text.lowercased()
            #expect(text.contains("хорошая погода"), "\(model.type) returned \(text)")
            let silence = try await engine.transcribe(audioBuffer: [Float](repeating: 0, count: 16_000))
            #expect(silence.text.isEmpty)
            await engine.unload()
        }
    }
}
