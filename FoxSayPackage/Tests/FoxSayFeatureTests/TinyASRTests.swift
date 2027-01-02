import AVFoundation
import Foundation
import Testing
@testable import FoxSayFeature

@Suite("tinyasr speech recognition")
struct TinyASRTests {
    @Test("tinyasr is selectable, multilingual and uses the batch path")
    func registry() throws {
        let engine = TinyASREngine(language: .russian)
        let info = try #require(ModelRegistry.info(for: .tinyASR))
        #expect(info.id == engine.identifier)
        #expect(info.displayName == engine.name)
        #expect(info.sizeBytes == engine.modelSize)
        #expect(ModelRegistry.filter(languageSupport: .multilingual).contains { $0.type == .tinyASR })
        #expect(!info.type.isStreaming)
        #expect(!info.type.isWhisperModel)
        #expect(TinyASRPack.source.scheme == "https")
        #expect(TinyASRPack.source.pathComponents.contains { $0.count == 40 })
        #expect(engine.pack.files.allSatisfy { $0.sha256.count == 64 && $0.bytes > 0 })
    }

    @Test("Every tinyasr language maps to a single pack and the shared VAD")
    func languageCatalog() throws {
        let directory = URL.temporaryDirectory.appending(component: UUID().uuidString)
        let packs = TinyASRPack.all
        let languages = TinyASRLanguage.all
        #expect(packs.count == 38)
        #expect(Set(packs.map(\.name)).count == packs.count)
        #expect(Set(languages.map(\.id)).count == 94)
        #expect(languages.count == Set(packs.flatMap(\.codes)).count)
        for pack in packs {
            #expect(pack.file.remoteName == pack.name + ".tzf.gz")
            #expect(pack.file.sha256.count == 64)
            #expect(pack.file.downloadSize > 0 && pack.expandedBytes > pack.file.downloadSize)
        }
        for language in languages {
            let pack = language.pack(in: directory)
            #expect(pack.codes.contains(language.id))
            let files = pack.files
            #expect(files.map(\.remoteName) == [pack.name + ".tzf.gz", "silero_vad.onnx.gz"])
            #expect(TinyASRLanguage.search(language.id).first == language)
        }
        #expect(!FileManager.default.fileExists(atPath: directory.path))
    }

    @Test("Scripts, dialects and language names are searchable and selections survive a relaunch")
    func languageSelection() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let initial = [
            (["en-US"], "en"), (["ru-RU"], "ru"), (["pt-BR", "en-US"], "pt"), (["nb-NO"], "no-Bokmål"),
            (["zh-Hant-TW"], "zh-Hant"), (["zh-Hans-CN"], "zh-Hans"), (["sr-Latn-RS"], "sr_latn"),
            (["cy-GB", "fr-FR"], "fr"), (["cy-GB"], "en"), ([], "en"),
        ]
        for (preferred, code) in initial {
            #expect(TinyASRLanguage.saved(in: defaults, preferred: preferred).id == code)
        }
        #expect(TinyASRLanguage.search(" EN ").first?.id == "en")
        #expect(TinyASRLanguage.search("  ") == TinyASRLanguage.all)
        let cases = [
            ("zh-Hant", "traditional", "zh"), ("sr_latn", "Latin", "bg-sr-hr-bs-sl-mk"),
            ("ar-Gulf", "Gulf", "ar"), ("no-Bokmål", "Bokmål", "nl-sv-no-da-is-af"),
            ("uz-Cyrl", "Cyrillic", "uz"), ("ja-Kana", "Katakana", "ja"),
            ("ru", "русский", "en-ru-uk"), ("fa", "Persian", "fa"), ("bn", "Bengali", "bn"),
        ]
        let directory = URL.temporaryDirectory.appending(component: suite)
        for (code, query, name) in cases {
            defaults.set(code, forKey: TinyASRLanguage.defaultsKey)
            let language = TinyASRLanguage.saved(in: defaults)
            #expect(language.id == code)
            #expect(TinyASRLanguage.search(query).contains(language), "Missing \(code) for \(query)")
            #expect(language.pack(in: directory).name == name)
        }
        defaults.set("unknown", forKey: TinyASRLanguage.defaultsKey)
        #expect(TinyASRLanguage.saved(in: defaults, preferred: ["de-DE"]).id == "de")
    }

    @Test("An existing compatible pack is preferred over another download and verified before use")
    func cachedLanguage() async throws {
        let root = URL.temporaryDirectory.appending(component: UUID().uuidString)
        let directory = root.appending(component: ModelType.tinyASR.rawValue)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let english = try #require(TinyASRLanguage.all.first { $0.id == "en" })
        let spanish = try #require(TinyASRLanguage.all.first { $0.id == "es" })
        #expect(english.pack(in: directory).name == "en-ru-uk")
        let pack = spanish.pack(in: directory)
        #expect(pack.name == "en-es-it-pt")
        for file in pack.files {
            let url = directory.appending(component: file.name)
            try Data().write(to: url)
            let handle = try FileHandle(forWritingTo: url)
            try handle.truncate(atOffset: UInt64(file.bytes))
            try handle.close()
        }
        let engine = TinyASREngine(root: root, language: english)
        #expect(engine.pack.name == pack.name)
        #expect(engine.modelSize == pack.file.downloadSize + TinyASRPack.vad.downloadSize)
        #expect(await engine.isModelDownloaded == false)
    }

    @Test("A cached tinyasr archive is unpacked only during loading and bounded by its declared size")
    func tinyASRUnpacking() throws {
        let root = URL.temporaryDirectory.appending(component: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let compressed = try #require(Data(base64Encoded: "H4sIAAAAAAAA/8tIzcnJ11Eozy/KSQEAOnKr/wwAAAA="))
        let file = TinyASRFile(name: "test.tzf.gz", bytes: Int64(compressed.count), sha256: "")
        let source = root.appending(component: file.name)
        try compressed.write(to: source)
        let pack = TinyASRPack(name: "test", codes: ["en"], file: file, expandedBytes: 12)
        let temporary = try pack.withModelURL(in: root) { url in
            let text = try String(contentsOf: url, encoding: .utf8)
            #expect(text == "hello, world")
            return url
        }
        #expect(!FileManager.default.fileExists(atPath: temporary.path))
        let tooSmall = TinyASRPack(name: "test", codes: ["en"], file: file, expandedBytes: 11)
        #expect(throws: CocoaError.self) { try tooSmall.withModelURL(in: root) { _ in } }
        #expect(try Data(contentsOf: source) == compressed)
    }

    @Test("An absent model never triggers a network request on dictation")
    func absentWeights() async throws {
        let root = URL.temporaryDirectory.appending(component: UUID().uuidString)
        let engine = TinyASREngine(root: root, language: .russian)
        #expect(await engine.isModelDownloaded == false)
        do {
            _ = try await engine.transcribe(audioBuffer: [0.2])
            Issue.record("Missing weights should prevent inference")
        } catch TranscriptionError.modelNotDownloaded {}
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }

    @Test("Invalid input is rejected before loading the model")
    func invalidAudio() async throws {
        let engine = TinyASREngine(language: .russian)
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
        let file = TinyASRFile(name: "test.tzf", bytes: 12,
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

    @Test("The installed Russian pack transcribes speech offline",
          .enabled(if: ProcessInfo.processInfo.environment["FOXSAY_ASR_TEST_AUDIO"] != nil))
    func installedPack() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["FOXSAY_ASR_TEST_AUDIO"])
        let audio = try AVAudioFile(forReading: URL(fileURLWithPath: path))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: audio.processingFormat,
                                                 frameCapacity: AVAudioFrameCount(audio.length)))
        try audio.read(into: buffer)
        let channel = try #require(buffer.floatChannelData?[0])
        let samples = Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
        let engine = TinyASREngine(language: .russian)
        try #require(await engine.isModelDownloaded)
        try await engine.preload()
        let text = try await engine.transcribe(audioBuffer: samples).text.lowercased()
        #expect(text.contains("хорошая погода"), "tinyasr returned \(text)")
        let silence = try await engine.transcribe(audioBuffer: [Float](repeating: 0, count: 16_000))
        #expect(silence.text.isEmpty)
        await engine.unload()
    }
}
