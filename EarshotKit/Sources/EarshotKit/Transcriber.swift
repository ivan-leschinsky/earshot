import FluidAudio
import Foundation
import os

/// Owns the loaded speech model and turns phrases into text, one at a time.
public actor Transcriber {
    public enum LoadPhase: Sendable, Equatable {
        case downloading(Double)
        case compiling
    }

    public private(set) var model: SpeechModel?
    private enum Engine {
        case parakeet(AsrManager)
        case gigaAM(GigaAM)
        case cohere(CoherePipeline, CoherePipeline.LoadedModels)
    }
    private var engine: Engine?
    private let root: URL
    private let log = Logger(subsystem: "one.vano.Earshot", category: "asr")

    public init(modelsRoot: URL = EarshotPaths.models) {
        root = modelsRoot
    }

    /// Downloads the model if needed (first time: minutes), compiles and loads it.
    public func load(_ model: SpeechModel, progress: (@Sendable (LoadPhase) -> Void)? = nil) async throws {
        if self.model == model, engine != nil { return }
        unload()
        let started = Date()
        let directory = model.directory(in: root)
        switch model.engine {
        case .parakeet(let version, _):
            let models = try await AsrModels.downloadAndLoad(to: directory, version: version) {
                switch $0.phase {
                case .listing, .downloading: progress?(.downloading($0.fractionCompleted))
                case .compiling: progress?(.compiling)
                }
            }
            let manager = AsrManager(config: .default)
            try await manager.loadModels(models)
            engine = .parakeet(manager)
        case .gigaAM(let package):
            try await package.prepare(at: directory, progress: progress)
            progress?(.compiling)
            engine = .gigaAM(try await GigaAM(directory: directory))
        case .cohere:
            if !model.isDownloaded(in: root) {
                try await model.download(in: root) { progress?(.downloading($0)) }
            }
            progress?(.compiling)
            let models = try await CoherePipeline.loadModels(
                encoderDir: directory, decoderDir: directory, vocabDir: directory, model: .transcribe2Nano,
                wordTimestamps: false)
            engine = .cohere(CoherePipeline(), models)
        }
        self.model = model
        log.info("Loaded \(model.rawValue, privacy: .public) in \(Date().timeIntervalSince(started), format: .fixed(precision: 1))s")
    }

    public func unload() {
        engine = nil
        model = nil
    }

    /// Text of the phrase, trimmed; empty when nothing was recognized.
    public func transcribe(_ samples: [Float], language: LanguageHint = .auto) async throws -> String {
        guard let engine else { throw TranscriberError.notLoaded }
        // The models want at least ~1 s; pad short phrases with silence.
        let padded = samples.count >= 16_000 ? samples : samples + [Float](repeating: 0, count: 16_000 - samples.count)
        let text: String
        switch engine {
        case .parakeet(let asr):
            var state = try TdtDecoderState(decoderLayers: await asr.decoderLayerCount)
            text = try await asr.transcribe(padded, decoderState: &state, language: language.fluid).text
        case .gigaAM(let model):
            text = try await model.transcribe(padded, language: language == .auto ? nil : language.rawValue)
        case .cohere(let pipeline, let models):
            // No Russian in this model: anything but "English only" is left to its own language detection.
            text = try await pipeline.transcribeLong(
                audio: padded, models: models, language: language == .en ? .english : nil
            ).text
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public enum TranscriberError: LocalizedError {
    case notLoaded

    public var errorDescription: String? { localized("The speech model is not loaded yet") }
}
