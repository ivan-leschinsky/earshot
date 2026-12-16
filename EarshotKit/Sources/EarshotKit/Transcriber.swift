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
    private var asr: AsrManager?
    private let root: URL
    private let log = Logger(subsystem: "one.vano.Earshot", category: "asr")

    public init(modelsRoot: URL = EarshotPaths.models) {
        root = modelsRoot
    }

    /// Downloads the model if needed (first time: minutes), compiles it for the Neural Engine and loads it.
    public func load(_ model: SpeechModel, progress: (@Sendable (LoadPhase) -> Void)? = nil) async throws {
        if self.model == model, asr != nil { return }
        unload()
        let started = Date()
        let models = try await AsrModels.downloadAndLoad(to: model.directory(in: root), version: model.version) {
            switch $0.phase {
            case .listing, .downloading: progress?(.downloading($0.fractionCompleted))
            case .compiling: progress?(.compiling)
            }
        }
        let manager = AsrManager(config: .default)
        try await manager.loadModels(models)
        asr = manager
        self.model = model
        log.info("Loaded \(model.rawValue, privacy: .public) in \(Date().timeIntervalSince(started), format: .fixed(precision: 1))s")
    }

    public func unload() {
        asr = nil
        model = nil
    }

    /// Text of the phrase, trimmed; empty when nothing was recognized.
    public func transcribe(_ samples: [Float], language: LanguageHint = .auto) async throws -> String {
        guard let asr else { throw TranscriberError.notLoaded }
        // The model wants at least ~1 s; pad short phrases with silence.
        let padded = samples.count >= 16_000 ? samples : samples + [Float](repeating: 0, count: 16_000 - samples.count)
        var state = try TdtDecoderState(decoderLayers: await asr.decoderLayerCount)
        let result = try await asr.transcribe(padded, decoderState: &state, language: language.fluid)
        return result.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public enum TranscriberError: LocalizedError {
    case notLoaded

    public var errorDescription: String? { localized("The speech model is not loaded yet") }
}
