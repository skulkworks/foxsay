import Accelerate
import Foundation
import OnnxRuntimeBindings

/// Full-context RNN-T. The encoder and greedy decoder are kept off the main
/// thread by LocalSpeechEngine. Both exports have the same two output heads.
final class GigaAMRecognizer {
    private let environment: ORTEnv
    private let encoder: ORTSession
    private let decoder: ORTSession
    private let vocabulary: [String]
    private let multilingual: Bool

    init(model: LocalSpeechModel, directory: URL) throws {
        let prefix = model.rawValue
        multilingual = model == .multilingual
        let vocab = directory.appending(component: prefix + "_e2e_vocab.txt")
        vocabulary = try Self.parseVocabulary(String(contentsOf: vocab, encoding: .utf8))

        environment = try ORTEnv(loggingLevel: .error)
        let options = try ORTSessionOptions()
        try options.setIntraOpNumThreads(4)
        encoder = try ORTSession(env: environment,
            modelPath: directory.appending(component: prefix + "_encoder.int8.onnx").path,
            sessionOptions: options)
        // The small recurrent steps take longer with thread-pool overhead.
        try options.setIntraOpNumThreads(1)
        decoder = try ORTSession(env: environment,
            modelPath: directory.appending(component: prefix + "_advance.onnx").path,
            sessionOptions: options)
    }

    static func parseVocabulary(_ text: String) throws -> [String] {
        var pieces = [String]()
        for line in text.split(whereSeparator: \.isNewline) {
            guard let separator = line.lastIndex(of: " "),
                  Int(line[line.index(after: separator)...]) == pieces.count else {
                throw CocoaError(.fileReadCorruptFile)
            }
            pieces.append(String(line[..<separator]).replacingOccurrences(of: "▁", with: " "))
        }
        guard pieces.first == "<unk>", pieces.last == "<blk>" else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return pieces
    }

    func transcribe(_ audio: [Float], checkCancellation: () throws -> Void) throws -> String {
        var parts = [String]()
        var start = 0
        while start < audio.count {
            try checkCancellation()
            let end = Self.chunkEnd(in: audio, from: start)
            let text = try autoreleasepool { try recognize(Array(audio[start..<end])) }
            if !text.isEmpty { parts.append(text) }
            start = end
        }
        return parts.joined(separator: " ")
    }

    /// Keep attention bounded. For long dictations, split near the quietest
    /// 100 ms in the last four seconds without dropping any samples.
    static func chunkEnd(in audio: [Float], from start: Int) -> Int {
        let rate = 16_000
        let limit = start + 20 * rate
        guard limit < audio.count else { return audio.count }
        let window = rate / 10
        var best = limit
        var minimum = Float.infinity
        for end in stride(from: limit, through: limit - 4 * rate, by: -window / 2) {
            let energy = vDSP.sumOfSquares(audio[(end - window)..<end])
            if energy < minimum {
                minimum = energy
                best = end - window / 2
            }
        }
        return best
    }

    private func recognize(_ samples: [Float]) throws -> String {
        let features = try GigaAMFeatures.logMel(samples)
        let frames = features.count / 64
        var input = [
            "audio_signal": try Self.tensor(features, .float, [1, 64, NSNumber(value: frames)]),
            "length": try Self.tensor([Int64(frames)], .int64, [1]),
        ]
        if multilingual {
            // Language slot 0 requests automatic detection.
            var language = [Float](repeating: 0, count: 32)
            language[0] = 1
            input["language_vector"] = try Self.tensor(language, .float, [1, 32])
        }
        let encoded = try encoder.run(withInputs: input, outputNames: ["head_outputs", "encoded_len"],
                                      runOptions: nil)
        guard let projected = encoded["head_outputs"], let lengths = encoded["encoded_len"] else {
            throw TranscriptionError.transcriptionFailed("Missing GigaAM encoder output")
        }
        let decoded = try decoder.run(withInputs: ["projected": projected, "lengths": lengths],
                                      outputNames: ["tokens"], runOptions: nil)
        guard let tokens = decoded["tokens"] else {
            throw TranscriptionError.transcriptionFailed("Missing GigaAM tokens")
        }
        let info = try tokens.tensorTypeAndShapeInfo()
        let shape = info.shape.map(\.intValue)
        guard shape.count == 3, shape[1] == 2, shape[2] == 1, info.elementType == .int64 else {
            throw TranscriptionError.transcriptionFailed("Unexpected GigaAM token tensor")
        }
        let data = try tokens.tensorData() as Data
        // [steps, heads, batch]. Head 0 is formatted text, head 1 is raw.
        guard data.count == shape[0] * 2 * MemoryLayout<Int64>.size else {
            throw TranscriptionError.transcriptionFailed("Incomplete GigaAM token tensor")
        }
        return try data.withUnsafeBytes { bytes in
            let ids = bytes.bindMemory(to: Int64.self)
            var text = ""
            for step in 0..<shape[0] {
                let id = Int(ids[step * 2])
                if id == -1 || id == 0 || id == vocabulary.count - 1 { continue }
                guard vocabulary.indices.contains(id) else {
                    throw TranscriptionError.transcriptionFailed("Unknown GigaAM token")
                }
                text += vocabulary[id]
            }
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private static func tensor<T>(_ values: [T], _ type: ORTTensorElementDataType,
                                  _ shape: [NSNumber]) throws -> ORTValue {
        let data = values.withUnsafeBytes { NSMutableData(bytes: $0.baseAddress, length: $0.count) }
        return try ORTValue(tensorData: data, elementType: type, shape: shape)
    }
}

/// Matches GigaAM's 16 kHz torchaudio frontend. No centering, pre-emphasis
/// or mel normalization. Both networks expect channels before time.
enum GigaAMFeatures {
    private static let size = 320
    private static let hop = 160
    private static let window = (0..<size).map { 0.5 - 0.5 * cos(2 * Float.pi * Float($0) / Float(size)) }

    // HTK mel triangles. Store only non-zero weights for the 161 positive bins.
    private static let filters: [[(Int, Float)]] = {
        let edges = (0...65).map { 700 * (pow(1 + 8_000.0 / 700, Double($0) / 65) - 1) }
        return (0..<64).map { i in
            let low = edges[i], mid = edges[i + 1], high = edges[i + 2]
            return (0...size / 2).compactMap { bin in
                let hz = Double(bin * 16_000) / Double(size)
                let weight = min((hz - low) / (mid - low), (high - hz) / (high - mid))
                return weight > 0 ? (bin, Float(weight)) : nil
            }
        }
    }()

    static func logMel(_ audio: [Float]) throws -> [Float] {
        var samples = audio
        if samples.count < 16_000 {
            samples.append(contentsOf: repeatElement(0, count: 16_000 - samples.count))
        }
        let frames = 1 + (samples.count - size) / hop
        let dft = try vDSP.DiscreteFourierTransform(count: size, direction: .forward,
                                                   transformType: .complexComplex, ofType: Float.self)
        let zero = [Float](repeating: 0, count: size)
        var input = zero, real = zero, imaginary = zero, power = zero
        var result = [Float](repeating: 0, count: frames * filters.count)
        for frame in 0..<frames {
            let start = frame * hop
            vDSP.multiply(samples[start..<(start + size)], window, result: &input)
            dft.transform(inputReal: input, inputImaginary: zero, outputReal: &real, outputImaginary: &imaginary)
            for k in 0...size / 2 {
                power[k] = real[k] * real[k] + imaginary[k] * imaginary[k]
            }
            for (band, weights) in filters.enumerated() {
                var value: Float = 0
                for (k, weight) in weights { value += power[k] * weight }
                result[band * frames + frame] = log(min(1e9, max(1e-9, value)))
            }
        }
        return result
    }
}
