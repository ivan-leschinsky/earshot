import Accelerate
import CoreML
import CryptoKit
import Foundation

/// A GigaAM model converted to Core ML: where it is downloaded from and how it becomes ready to run (ADR-0020).
///
/// Both GigaAM models share one format ("GigaAM native model asset format v1", FORMAT.md in the repos): an encoder in
/// `stage-NN` parts with one function per window length, and the decoder as plain Float32 weights.
struct GigaAMPackage: Sendable, Equatable {
    let repo: String
    /// Pinned commit: the files can't change under us.
    let revision: String

    static let multilingualV2 = GigaAMPackage(
        repo: "ilsvls/gigaam-multilingual-v2-int8-coreml", revision: "85430bb0be8cda3a04997705fa873aff5b3d408e")
    static let v4 = GigaAMPackage(
        repo: "ilsvls/gigaam-v4-adaptive-coreml", revision: "3b72964e23eeddb149db128a3b7c90d08d307ffd")

    var folderName: String { String(repo.split(separator: "/").last!) }

    /// Written last, when every file is verified and compiled.
    private static let marker = "ready"

    func isReady(at directory: URL) -> Bool {
        FileManager.default.fileExists(atPath: directory.appending(path: Self.marker).path)
    }

    struct Release: Decodable {
        struct File: Decodable {
            var path: String
            var size: Int64
            var sha256: String
        }
        var files: [File]

        /// What recognition needs: Earshot has its own VAD and uses only the formatted (`e2e`) decoder.
        var needed: [File] {
            files.filter { file in
                !file.path.split(separator: "/").contains("..")
                    && !file.path.hasPrefix("vad.") && file.path != "raw.f32" && !file.path.contains("manifest-")
            }
        }
    }

    /// Downloads what is missing, checks it and compiles the encoder. The source packages are deleted after
    /// compilation, otherwise every model would take twice its size on disk.
    func prepare(at directory: URL, progress: (@Sendable (Transcriber.LoadPhase) -> Void)?) async throws {
        if isReady(at: directory) { return }
        try await Preparations.shared.run(directory.path) { try await downloadAndCompile(to: directory, progress: progress) }
    }

    private func downloadAndCompile(
        to directory: URL, progress: (@Sendable (Transcriber.LoadPhase) -> Void)?
    ) async throws {
        progress?(.downloading(0))
        let files = try JSONDecoder().decode(
            Release.self, from: Data(contentsOf: await fetch("release.json", progress: nil))
        ).needed
        let total = Double(files.reduce(0) { $0 + $1.size })
        var done: Int64 = 0
        let fm = FileManager.default
        for file in files {
            let target = directory.appending(path: file.path)
            let have = (try? fm.attributesOfItem(atPath: target.path)[.size] as? Int64) == file.size
            if !have && !isCompiled(file, in: directory) {
                let before = done
                let temporary = try await fetch(file.path) { progress?(.downloading((Double(before) + Double($0)) / total)) }
                defer { try? fm.removeItem(at: temporary) }
                let digest = try SHA256.hash(data: Data(contentsOf: temporary, options: .mappedIfSafe))
                guard digest.map({ String(format: "%02x", $0) }).joined() == file.sha256 else {
                    throw GigaAMError.corrupted(file.path)
                }
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
                try fm.moveItem(at: temporary, to: target)
            }
            done += file.size
            progress?(.downloading(Double(done) / total))
        }
        progress?(.compiling)
        for package in try Self.stages(in: directory, extension: "mlpackage") {
            let compiled = try await MLModel.compileModel(at: package)
            let target = package.deletingPathExtension().appendingPathExtension("mlmodelc")
            if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
            try fm.moveItem(at: compiled, to: target)
            try fm.removeItem(at: package)
        }
        try Data().write(to: directory.appending(path: Self.marker))
    }

    /// Encoder parts in the order they run.
    static func stages(in directory: URL, extension ext: String) throws -> [URL] {
        try FileManager.default
            .contentsOfDirectory(at: directory.appending(path: "encoder-shared"), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == ext }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// An interrupted `prepare` may have compiled this file's package and deleted it already.
    private func isCompiled(_ file: Release.File, in directory: URL) -> Bool {
        guard let range = file.path.range(of: ".mlpackage/") else { return false }
        let compiled = file.path[..<range.lowerBound] + ".mlmodelc"
        return FileManager.default.fileExists(atPath: directory.appending(path: String(compiled)).path)
    }

    private func fetch(_ path: String, progress: (@Sendable (Int64) -> Void)?) async throws -> URL {
        let url = URL(string: "https://huggingface.co/\(repo)/resolve/\(revision)/\(path)")!
        let (file, response) = try await URLSession.shared.download(from: url, delegate: DownloadProgress(report: progress))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            try? FileManager.default.removeItem(at: file)
            throw GigaAMError.download(path)
        }
        return file
    }
}

/// "Download" and "Choose" pressed together must not write the same folder twice: the second caller waits for the first.
actor Preparations {
    static let shared = Preparations()
    private var running: [String: Task<Void, Error>] = [:]

    func run(_ key: String, _ work: @escaping @Sendable () async throws -> Void) async throws {
        if let task = running[key] { return try await task.value }
        let task = Task { try await work() }
        running[key] = task
        defer { running[key] = nil }
        try await task.value
    }
}

/// Async downloads don't call `didWriteData`, so the byte count is observed on the task itself.
private final class DownloadProgress: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let report: (@Sendable (Int64) -> Void)?
    private var observation: NSKeyValueObservation?

    init(report: (@Sendable (Int64) -> Void)?) { self.report = report }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        guard let report else { return }
        observation = task.observe(\.countOfBytesReceived) { task, _ in report(task.countOfBytesReceived) }
    }
}

enum GigaAMError: LocalizedError {
    case download(String)
    case corrupted(String)
    case badFormat(String)

    var errorDescription: String? {
        switch self {
        case .download(let path): localized("Could not download \(path)")
        case .corrupted(let path): localized("\(path) was damaged during the download, try again")
        case .badFormat(let what): localized("Unknown model format: \(what)")
        }
    }
}

/// A loaded GigaAM model: log-mel -> encoder -> greedy RNN-T decoder, all on the CPU.
///
/// Not on the Neural Engine: there Multilingual v2 silently loses about a tenth of the words (ADR-0020). Only the 30 s
/// window is used: with all four, macOS rebuilt its Core ML cache on every launch and let it grow by gigabytes.
actor GigaAM {
    private struct Runtime: Decodable {
        struct Profile: Decodable {
            var frames: Int
            var function: String
        }
        struct Head: Decodable {
            var shapes: [[Int]]
            var pieces: [String]
            var unknown: Int
            var unknownText: String
        }
        var languages: [String]
        var languageDimension: Int
        var encoderWidth: Int
        var heads: [String: Head]
        /// Encoder windows; each is a function in every stage.
        var profiles: [Profile]
    }

    private let mel: GigaAMMel
    private let decoder: GigaAMDecoder
    private let stages: [MLModel]
    /// Window length in mel frames.
    private let window: Int
    private let languages: [String: MLMultiArray]

    init(directory: URL) async throws {
        let runtime = try JSONDecoder().decode(
            Runtime.self, from: Data(contentsOf: directory.appending(path: "runtime.json")))
        guard let head = runtime.heads["e2e"] else { throw GigaAMError.badFormat("e2e") }
        mel = try GigaAMMel(
            window: Self.floats(directory.appending(path: "window.f32")),
            filters: Self.floats(directory.appending(path: "mel.f32")))
        decoder = try GigaAMDecoder(
            weights: Self.floats(directory.appending(path: "e2e.f32")), shapes: head.shapes, pieces: head.pieces,
            unknown: head.unknown, unknownText: head.unknownText)

        var languages: [String: MLMultiArray] = [:]
        if runtime.languageDimension > 0 {
            let table = try Self.floats(directory.appending(path: "languages.f32"))
            let width = runtime.languageDimension
            guard table.count == width * runtime.languages.count else { throw GigaAMError.badFormat("languages.f32") }
            for (row, name) in runtime.languages.enumerated() {
                languages[name] = try Self.array(table[row * width..<(row + 1) * width], shape: [1, width])
            }
        }
        self.languages = languages

        guard let profile = runtime.profiles.max(by: { $0.frames < $1.frames }) else {
            throw GigaAMError.badFormat("profiles")
        }
        window = profile.frames
        let config = MLModelConfiguration()
        config.functionName = profile.function
        config.computeUnits = .cpuOnly
        var stages: [MLModel] = []
        for url in try GigaAMPackage.stages(in: directory, extension: "mlmodelc") {
            stages.append(try await MLModel.load(contentsOf: url, configuration: config))
        }
        self.stages = stages
    }

    /// - Parameter language: a code such as "ru"; nil lets the model decide.
    func transcribe(_ samples: [Float], language: String?) throws -> String {
        // Phrases are capped at 30 s and fit the window (30.7 s); anything longer is cut.
        let limit = GigaAMMel.samples(forFrames: window)
        return try stride(from: 0, to: samples.count, by: limit).map {
            try transcribeWindow(Array(samples[$0..<min($0 + limit, samples.count)]), language: language)
        }.filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func transcribeWindow(_ samples: [Float], language: String?) throws -> String {
        let (features, frames) = mel.logMel(samples)
        guard frames > 0 else { return "" }
        let bins = GigaAMMel.bins

        var padded = [Float](repeating: 0, count: bins * window)
        for bin in 0..<bins {
            padded.replaceSubrange(
                bin * window..<bin * window + frames, with: features[bin * frames..<(bin + 1) * frames])
        }
        var mask = [Float](repeating: 0, count: window)
        mask.replaceSubrange(0..<frames, with: repeatElement(1, count: frames))

        var values: [String: MLMultiArray] = [
            "features": try Self.array(padded[...], shape: [1, bins, window]),
            "mask": try Self.array(mask[...], shape: [1, window]),
        ]
        values["lang"] = languages[language ?? "auto"] ?? languages["auto"]
        for stage in stages {
            // Stages exchange tensors by name.
            let inputs = stage.modelDescription.inputDescriptionsByName.keys
            let output = try stage.prediction(
                from: MLDictionaryFeatureProvider(dictionary: values.filter { inputs.contains($0.key) }))
            for name in output.featureNames { values[name] = output.featureValue(for: name)?.multiArrayValue }
        }
        guard let encoded = values["encoded"] else { throw GigaAMError.badFormat("encoded") }
        return decoder.decode(MLShapedArray<Float>(converting: encoded).scalars, frames: (frames + 3) / 4)
    }

    private static func array(_ values: ArraySlice<Float>, shape: [Int]) throws -> MLMultiArray {
        MLMultiArray(MLShapedArray<Float16>(scalars: values.map { Float16($0) }, shape: shape))
    }

    private static func floats(_ url: URL) throws -> [Float] {
        let data = try Data(contentsOf: url)
        return [Float](unsafeUninitializedCapacity: data.count / 4) { buffer, count in
            count = data.copyBytes(to: buffer) / 4
        }
    }
}

/// Log-mel features of 16 kHz audio: 20 ms Hann windows every 10 ms, 64 bins.
struct GigaAMMel {
    static let bins = 64
    private static let size = 320
    private static let hop = 160
    private static let spectrum = size / 2 + 1

    private let window: [Float]
    /// `bins` rows of `spectrum` weights.
    private let filters: [Float]
    private let dft: vDSP.DiscreteFourierTransform<Float>

    init(window: [Float], filters: [Float]) throws {
        guard window.count == Self.size, filters.count == Self.bins * Self.spectrum else {
            throw GigaAMError.badFormat("mel")
        }
        self.window = window
        self.filters = filters
        dft = try vDSP.DiscreteFourierTransform(
            count: Self.size, direction: .forward, transformType: .complexComplex, ofType: Float.self)
    }

    static func samples(forFrames frames: Int) -> Int { (frames - 1) * hop + size }

    /// `bins` rows of `frames` values.
    func logMel(_ samples: [Float]) -> (features: [Float], frames: Int) {
        guard samples.count >= Self.size else { return ([], 0) }
        let frames = (samples.count - Self.size) / Self.hop + 1
        var power = [Float](repeating: 0, count: Self.spectrum * frames)
        let zeros = [Float](repeating: 0, count: Self.size)
        for frame in 0..<frames {
            let start = frame * Self.hop
            let (real, imaginary) = dft.transform(
                real: vDSP.multiply(samples[start..<start + Self.size], window), imaginary: zeros)
            for k in 0..<Self.spectrum { power[k * frames + frame] = real[k] * real[k] + imaginary[k] * imaginary[k] }
        }
        let mel = multiply(filters, power, rows: Self.bins, inner: Self.spectrum, columns: frames)
        return (vForce.log(vDSP.clip(mel, to: 1e-9...1e9)), frames)
    }
}

/// Greedy RNN-T: one LSTM layer predicts from the last token, a joint layer picks the next token or "blank".
struct GigaAMDecoder {
    private static let hidden = 320
    private static let maxSymbolsPerFrame = 3

    private let encoderWidth: Int
    private let vocabulary: Int
    private let embedding, inputWeights, hiddenWeights, lstmBias: [Float]
    private let encoderWeights, encoderBias, predictionWeights, predictionBias, outputWeights, outputBias: [Float]
    private let pieces: [String]
    private let unknown: Int
    private let unknownText: String
    private var blank: Int { vocabulary - 1 }

    init(weights: [Float], shapes: [[Int]], pieces: [String], unknown: Int, unknownText: String) throws {
        let h = Self.hidden
        guard shapes.count == 11, let vocabulary = shapes[0].first, let encoderWidth = shapes[5].last,
            shapes == [
                [vocabulary, h], [4 * h, h], [4 * h, h], [4 * h], [4 * h], [h, encoderWidth], [h], [h, h], [h],
                [vocabulary, h], [vocabulary],
            ],
            pieces.count == vocabulary - 1, weights.count == shapes.reduce(0, { $0 + $1.reduce(1, *) })
        else { throw GigaAMError.badFormat("decoder") }
        var tensors: [[Float]] = []
        var offset = 0
        for shape in shapes {
            let count = shape.reduce(1, *)
            tensors.append(Array(weights[offset..<offset + count]))
            offset += count
        }
        self.vocabulary = vocabulary
        self.encoderWidth = encoderWidth
        embedding = tensors[0]
        inputWeights = tensors[1]
        hiddenWeights = tensors[2]
        lstmBias = vDSP.add(tensors[3], tensors[4])
        encoderWeights = tensors[5]
        encoderBias = tensors[6]
        predictionWeights = tensors[7]
        predictionBias = tensors[8]
        outputWeights = tensors[9]
        outputBias = tensors[10]
        self.pieces = pieces
        self.unknown = unknown
        self.unknownText = unknownText
    }

    /// - Parameter encoded: `encoderWidth` rows; only the first `frames` columns are speech, the rest is padding.
    func decode(_ encoded: [Float], frames: Int) -> String {
        let h = Self.hidden
        let columns = encoded.count / encoderWidth
        let projected = multiply(encoderWeights, encoded, rows: h, inner: encoderWidth, columns: columns)
        var state = [Float](repeating: 0, count: h)
        var cell = state
        var prediction = step(input: state, state: &state, cell: &cell)
        var tokens: [Int] = []
        for frame in 0..<min(frames, columns) {
            let encoder = (0..<h).map { projected[$0 * columns + frame] + encoderBias[$0] }
            for _ in 0..<Self.maxSymbolsPerFrame {
                let joint = vDSP.threshold(vDSP.add(encoder, prediction), to: 0, with: .zeroFill)
                let logits = vDSP.add(multiply(outputWeights, joint, rows: vocabulary, inner: h, columns: 1), outputBias)
                let token = Int(vDSP.indexOfMaximum(logits).0)
                if token == blank { break }
                tokens.append(token)
                prediction = step(input: Array(embedding[token * h..<(token + 1) * h]), state: &state, cell: &cell)
            }
        }
        return text(tokens)
    }

    /// One LSTM step (gates in PyTorch order i, f, g, o), projected for the joint layer.
    private func step(input: [Float], state: inout [Float], cell: inout [Float]) -> [Float] {
        let h = Self.hidden
        let gates = vDSP.add(
            vDSP.add(
                multiply(inputWeights, input, rows: 4 * h, inner: h, columns: 1),
                multiply(hiddenWeights, state, rows: 4 * h, inner: h, columns: 1)), lstmBias)
        func sigmoid(_ x: Float) -> Float { 1 / (1 + exp(-x)) }
        for k in 0..<h {
            cell[k] = sigmoid(gates[h + k]) * cell[k] + sigmoid(gates[k]) * tanh(gates[2 * h + k])
            state[k] = sigmoid(gates[3 * h + k]) * tanh(cell[k])
        }
        return vDSP.add(multiply(predictionWeights, state, rows: h, inner: h, columns: 1), predictionBias)
    }

    func text(_ tokens: [Int]) -> String {
        tokens.map { $0 == unknown ? unknownText : pieces[$0] }.joined()
            .replacing("\u{2581}", with: " ").trimmingCharacters(in: .whitespaces)
    }
}

/// Row-major matrix product: (rows × inner) · (inner × columns).
private func multiply(_ a: [Float], _ b: [Float], rows: Int, inner: Int, columns: Int) -> [Float] {
    precondition(a.count == rows * inner && b.count == inner * columns)
    return [Float](unsafeUninitializedCapacity: rows * columns) { buffer, count in
        vDSP_mmul(a, 1, b, 1, buffer.baseAddress!, 1, vDSP_Length(rows), vDSP_Length(columns), vDSP_Length(inner))
        count = rows * columns
    }
}
