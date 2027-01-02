import Foundation
import HuggingFace
import Testing
@testable import FoxSayFeature

@Suite("AI model storage")
struct AIModelStorageTests {
    /// Lay a model out the way the hub downloader does.
    private func write(_ files: [String: String], for model: AIModel, in cache: HubCache) throws {
        let directory = try #require(AIModelManager.directory(of: model, in: cache))
            .appending(path: "snapshots/abc123")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (name, text) in files {
            try Data(text.utf8).write(to: directory.appending(component: name))
        }
    }

    @Test("A downloaded model is found where the hub library keeps it, and a partial one isn't")
    func findsDownloads() throws {
        let root = URL.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = HubCache(cacheDirectory: root)
        let models = AIModel.registry
        let index = #"{"weight_map": {"a": "one.safetensors", "b": "two.safetensors"}}"#

        #expect(!AIModelManager.existsOnDisk(models[0], in: cache))

        try write(["config.json": "{}"], for: models[0], in: cache)
        #expect(!AIModelManager.existsOnDisk(models[0], in: cache))
        try write(["model.safetensors": ""], for: models[0], in: cache)
        #expect(AIModelManager.existsOnDisk(models[0], in: cache))

        try write(["config.json": "{}", "model.safetensors.index.json": index, "one.safetensors": ""],
                  for: models[1], in: cache)
        #expect(!AIModelManager.existsOnDisk(models[1], in: cache))
        try write(["two.safetensors": ""], for: models[1], in: cache)
        #expect(AIModelManager.existsOnDisk(models[1], in: cache))
    }
}
