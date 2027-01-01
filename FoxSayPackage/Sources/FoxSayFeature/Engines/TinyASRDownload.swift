import CryptoKit
import Foundation
import zlib

extension TinyASRPack {
    static let source = URL(string: "https://huggingface.co/TelegramMessenger/TinyASR/resolve/0b8ad96c026b90e3d47e20fa2b3d7b0c87a68239/models")!

    static let vad = TinyASRFile(name: "silero_vad.onnx", bytes: 2_204_103,
        sha256: "f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31",
        gzipBytes: 1_936_861)

    var files: [TinyASRFile] { [file, Self.vad] }
    var downloadSize: Int64 { file.downloadSize + Self.vad.downloadSize }

    func download(to directory: URL, progress: ModelDownloadProgress) async throws {
        progress.reset()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        var completed: Int64 = 0
        for file in files {
            try Task.checkCancellation()
            if !file.isValid(in: directory) {
                // Async URLSession downloads can omit didWriteData on macOS.
                // This session has exactly one active task, including redirects.
                let monitor = Task { [completed] in
                    while !Task.isCancelled {
                        let received = await session.allTasks.first?.countOfBytesReceived ?? 0
                        try Task.checkCancellation()
                        let fraction = Double(completed + received) / Double(downloadSize)
                        progress.advance(to: min(0.99, fraction))
                        try await Task.sleep(for: .milliseconds(150))
                    }
                }
                defer { monitor.cancel() }
                let remote = Self.source.appending(component: file.remoteName)
                try Task.checkCancellation()
                let (temporary, response) = try await session.download(from: remote)
                defer { try? FileManager.default.removeItem(at: temporary) }
                try Task.checkCancellation()
                guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                    throw URLError(.badServerResponse)
                }
                try file.install(from: temporary, in: directory)
            }
            completed += file.downloadSize
            progress.advance(to: Double(completed) / Double(downloadSize))
        }
    }
}

struct TinyASRFile: Sendable {
    let name: String
    let bytes: Int64
    let sha256: String
    var gzipBytes: Int64? = nil

    var remoteName: String { gzipBytes == nil ? name : name + ".gz" }
    var downloadSize: Int64 { gzipBytes ?? bytes }

    func hasExpectedSize(in directory: URL) -> Bool {
        let url = directory.appending(component: name)
        return (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) == Int(bytes)
    }

    func isValid(in directory: URL) -> Bool {
        hasExpectedSize(in: directory) && (try? verify(directory.appending(component: name))) != nil
    }

    private func verify(_ url: URL) throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let block = try handle.read(upToCount: 4 * 1024 * 1024), !block.isEmpty {
            try Task.checkCancellation()
            hash.update(data: block)
        }
        guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == sha256 else {
            throw CocoaError(.fileReadCorruptFile)
        }
    }

    /// Keep a working copy until its replacement has passed the integrity check.
    func install(from temporary: URL, in directory: URL) throws {
        let size = try temporary.resourceValues(forKeys: [.fileSizeKey]).fileSize
        guard size == Int(downloadSize) else { throw CocoaError(.fileReadCorruptFile) }
        let destination = directory.appending(component: name)
        let staged = directory.appending(component: ".\(UUID().uuidString).partial")
        let manager = FileManager.default
        defer { try? manager.removeItem(at: staged) }
        if gzipBytes != nil {
            try Self.decompress(temporary, to: staged, expectedBytes: bytes)
        } else {
            try manager.moveItem(at: temporary, to: staged)
        }
        try verify(staged)
        try Task.checkCancellation()
        if manager.fileExists(atPath: destination.path) {
            _ = try manager.replaceItemAt(destination, withItemAt: staged)
        } else {
            try manager.moveItem(at: staged, to: destination)
        }
    }

    static func decompress(_ source: URL, to destination: URL, expectedBytes: Int64) throws {
        guard let input = gzopen(source.path, "rb") else { throw CocoaError(.fileReadCorruptFile) }
        defer { gzclose(input) }
        try Data().write(to: destination)
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        var buffer = Data(count: 256 * 1024)
        var written: Int64 = 0
        while true {
            try Task.checkCancellation()
            let count = buffer.withUnsafeMutableBytes { gzread(input, $0.baseAddress, UInt32($0.count)) }
            guard count > 0 else {
                guard count == 0, written == expectedBytes else { throw CocoaError(.fileReadCorruptFile) }
                return
            }
            written += Int64(count)
            guard written <= expectedBytes else { throw CocoaError(.fileReadCorruptFile) }
            try output.write(contentsOf: buffer.prefix(Int(count)))
        }
    }
}
