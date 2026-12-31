import CryptoKit
import Foundation
import zlib

/// Fixed exports only. No downloaded Python, model scripts or remote inference.
enum LocalSpeechModel: String, CaseIterable, Sendable {
    case v4 = "v4_rnnt"
    case multilingual = "multilingual_v2_rnnt"
    case tinyASR = "en-ru-uk"

    var type: ModelType {
        switch self {
        case .v4: .gigaAMv4
        case .multilingual: .gigaAMMultilingualV2
        case .tinyASR: .tinyASR
        }
    }

    var source: URL {
        let path: String
        switch self {
        case .v4:
            path = "TypeWhisper/gigaam-v4-onnx/resolve/9ae7c36c908bf7386913b447f6d9d6d2e856d3f8"
        case .multilingual:
            path = "DonYin/gigaam-multilingual-v2-onnx/resolve/1a61a2fb7d5d4fb739e069b1e8bed0b5f5b5baf0"
        case .tinyASR:
            path = "TelegramMessenger/TinyASR/resolve/0b8ad96c026b90e3d47e20fa2b3d7b0c87a68239/models"
        }
        return URL(string: "https://huggingface.co/")!.appending(path: path)
    }

    var files: [SpeechModelFile] {
        switch self {
        case .v4:
            [
                SpeechModelFile(name: "v4_rnnt_encoder.int8.onnx", bytes: 241_509_989,
                    sha256: "539acb92a0c5e996d16e30d14317171060a56ddc0005ff1feb1abbe2b32c6ae9"),
                SpeechModelFile(name: "v4_rnnt_advance.onnx", bytes: 12_754_722,
                    sha256: "2bda88eafc6272315b7d4fb452e60967777c8b2f7f641662b4a9c10c8ede1223"),
                SpeechModelFile(name: "v4_rnnt_e2e_vocab.txt", bytes: 9_982,
                    sha256: "4af4f59269ff664ea6a55838b12fa0cb5e07bd5e019202b4d38b3fbc9275e923"),
            ]
        case .multilingual:
            [
                SpeechModelFile(name: "multilingual_v2_rnnt_encoder.int8.onnx", bytes: 780_700_803,
                    sha256: "0929f08fb05cf7c18ea11a30318770377fe1de3879d07722c16c662b85a15082"),
                SpeechModelFile(name: "multilingual_v2_rnnt_advance.onnx", bytes: 23_010_854,
                    sha256: "32eac2abd4c5fbcc3cded3a4f62280ff719b11f2e4353bef69fe4a7151e90d30"),
                SpeechModelFile(name: "multilingual_v2_rnnt_e2e_vocab.txt", bytes: 40_401,
                    sha256: "0d6873073f5ba056dcd2ecd57654f27ff84c2474c7b399b6d39a9dfecdf533f1"),
            ]
        case .tinyASR:
            [
                SpeechModelFile(name: "en-ru-uk.tzf", bytes: 38_257_705,
                    sha256: "78ab8bfdf294829dcc804ec9403283bb9ce4e69483ea59812c49ea5934b7ee69",
                    gzipBytes: 33_400_935),
                SpeechModelFile(name: "silero_vad.onnx", bytes: 2_204_103,
                    sha256: "f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31",
                    gzipBytes: 1_936_861),
            ]
        }
    }

    var downloadSize: Int64 { files.reduce(0) { $0 + $1.downloadSize } }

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
                let remote = source.appending(component: file.remoteName)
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

struct SpeechModelFile: Sendable {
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
            try decompress(temporary, to: staged)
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

    private func decompress(_ source: URL, to destination: URL) throws {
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
                guard count == 0, written == bytes else { throw CocoaError(.fileReadCorruptFile) }
                return
            }
            written += Int64(count)
            guard written <= bytes else { throw CocoaError(.fileReadCorruptFile) }
            try output.write(contentsOf: buffer.prefix(Int(count)))
        }
    }
}
