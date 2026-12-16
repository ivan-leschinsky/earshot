import FluidAudio
import Foundation

/// Speech recognition models offered in settings (ADR-0001, ADR-0002, ADR-0020).
public enum SpeechModel: String, CaseIterable, Sendable, Identifiable {
    case gigaAMMultilingual = "gigaam-multilingual-v2"
    case gigaAMV4 = "gigaam-v4"
    case parakeetUltra = "parakeet-ultra"
    case parakeetV3 = "parakeet-v3"
    case parakeetRedux = "parakeet-redux"
    case cohereNano = "cohere-transcribe-2.0-nano"

    public static let `default` = SpeechModel.gigaAMMultilingual

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .gigaAMMultilingual: "GigaAM Multilingual v2"
        case .gigaAMV4: "GigaAM v4"
        case .parakeetV3: "Parakeet v3"
        case .parakeetUltra: "Parakeet Ultra"
        case .parakeetRedux: "Parakeet Redux"
        case .cohereNano: "Cohere Transcribe 2.0 Nano"
        }
    }

    public var summary: String {
        switch self {
        case .gigaAMMultilingual: localized("Best for Russian mixed with English, 21 languages. Runs on the CPU, ~100 MB of memory.")
        case .gigaAMV4: localized("Russian and English. Lighter and twice as fast as Multilingual, but misses quiet speech more often.")
        case .parakeetV3: localized("Balance of speed and accuracy. Neural Engine, ~90 MB of memory.")
        case .parakeetUltra: localized("Fine-tuned v3: more accurate in Russian and English, same speed.")
        case .parakeetRedux: localized("Smaller on disk, but bypasses the Neural Engine: ~2.6 GB of memory and a slow start.")
        case .cohereNano: localized("Does not support Russian. English and 13 more languages, Neural Engine.")
        }
    }

    /// Download size, megabytes (measured).
    public var downloadMB: Int {
        switch self {
        case .gigaAMMultilingual: 794
        case .gigaAMV4: 484
        case .parakeetV3: 470
        case .parakeetUltra: 613
        case .parakeetRedux: 213
        case .cohereNano: 586
        }
    }

    enum Engine {
        case parakeet(AsrModelVersion, Repo)
        case gigaAM(GigaAMPackage)
        case cohere(Repo)
    }

    var engine: Engine {
        switch self {
        case .gigaAMMultilingual: .gigaAM(.multilingualV2)
        case .gigaAMV4: .gigaAM(.v4)
        case .parakeetV3: .parakeet(.v3, .parakeetV3)
        case .parakeetUltra: .parakeet(.ultra, .parakeetUltra)
        case .parakeetRedux: .parakeet(.redux, .parakeetRedux)
        case .cohereNano: .cohere(.cohereTranscribe2NanoCoreml)
        }
    }

    /// Folder with this model's files.
    public func directory(in root: URL = EarshotPaths.models) -> URL {
        let name =
            switch engine {
            case .parakeet(_, let repo), .cohere(let repo): repo.folderName
            case .gigaAM(let package): package.folderName
            }
        return root.appending(path: name, directoryHint: .isDirectory)
    }

    public func isDownloaded(in root: URL = EarshotPaths.models) -> Bool {
        let directory = directory(in: root)
        switch engine {
        case .parakeet(let version, _): return AsrModels.modelsExist(at: directory, version: version)
        case .gigaAM(let package): return package.isReady(at: directory)
        case .cohere:
            return ModelNames.CohereTranscribe.requiredModelsWithWordTimestamps.allSatisfy {
                FileManager.default.fileExists(atPath: directory.appending(path: $0).path)
            }
        }
    }

    public func sizeOnDisk(in root: URL = EarshotPaths.models) -> Int64 {
        directory(in: root).allocatedSize
    }

    /// Downloads the model files without loading them (settings: "Download").
    public func download(in root: URL = EarshotPaths.models, progress: (@Sendable (Double) -> Void)? = nil) async throws {
        let directory = directory(in: root)
        switch engine {
        case .parakeet(let version, _):
            _ = try await AsrModels.download(to: directory, version: version) { progress?($0.fractionCompleted) }
        case .gigaAM(let package):
            try await package.prepare(at: directory) { if case .downloading(let part) = $0 { progress?(part) } }
        case .cohere(let repo):
            try await ModelHub.download(repo, to: root) { progress?($0.fractionCompleted) }
        }
    }

    public func delete(in root: URL = EarshotPaths.models) throws {
        let dir = directory(in: root)
        if FileManager.default.fileExists(atPath: dir.path) { try FileManager.default.removeItem(at: dir) }
    }
}

/// Recognition language hint from settings.
public enum LanguageHint: String, CaseIterable, Sendable, Identifiable {
    case auto, ru, en

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .auto: localized("Auto (Russian and English)")
        case .ru: localized("Russian only")
        case .en: localized("English only")
        }
    }

    var fluid: Language? {
        switch self {
        case .auto: nil
        case .ru: .russian
        case .en: .english
        }
    }

    /// Guesses ru/en from the script of the letters; enough for a two-language app.
    public static func detect(_ text: String) -> String? {
        var cyrillic = 0
        var latin = 0
        for scalar in text.unicodeScalars where CharacterSet.letters.contains(scalar) {
            switch scalar.value {
            case 0x0400...0x04FF: cyrillic += 1
            case 0x0041...0x024F: latin += 1
            default: break
            }
        }
        if cyrillic == 0 && latin == 0 { return nil }
        return cyrillic >= latin ? "ru" : "en"
    }
}
