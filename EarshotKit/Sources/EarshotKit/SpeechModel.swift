import FluidAudio
import Foundation
import NaturalLanguage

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
        case .gigaAMMultilingual: localized("21 languages, also mixed in one conversation. Runs on the CPU, ~100 MB of memory.")
        case .gigaAMV4: localized("2 languages: English and Russian. Lighter and twice as fast as Multilingual, but misses quiet speech more often.")
        case .parakeetV3: localized("25 languages. Balance of speed and accuracy. Neural Engine, ~90 MB of memory.")
        case .parakeetUltra: localized("25 languages. Fine-tuned v3: more accurate, same speed.")
        case .parakeetRedux: localized("25 languages. Smaller on disk, but bypasses the Neural Engine: ~2.6 GB of memory and a slow start.")
        case .cohereNano: localized("14 languages. Neural Engine.")
        }
    }

    /// Codes of the languages the model recognizes.
    var languages: [String] {
        switch self {
        case .gigaAMMultilingual:
            ["az", "ba", "be", "de", "en", "es", "fr", "hy", "it", "ka", "kk", "ky", "nl", "pl", "pt", "ro", "ru", "tg", "tk", "tt", "uz"]
        case .gigaAMV4: ["en", "ru"]
        case .parakeetV3, .parakeetUltra, .parakeetRedux:
            ["bg", "cs", "da", "de", "el", "en", "es", "et", "fi", "fr", "hr", "hu", "it", "lt", "lv", "mt", "nl", "pl", "pt", "ro",
             "ru", "sk", "sl", "sv", "uk"]
        case .cohereNano: CohereAsrConfig.Language.allCases.map(\.rawValue)
        }
    }

    /// What settings offer for this model: automatic, English, then the rest by name.
    public var languageHints: [LanguageHint] {
        let rest = languages.filter { $0 != "en" }.map(LanguageHint.init)
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        return [.auto, LanguageHint(rawValue: "en")] + rest
    }

    /// `hint`, or automatic when this model doesn't know the language: the choice was made for another model.
    public func supported(_ hint: LanguageHint) -> LanguageHint {
        languages.contains(hint.rawValue) ? hint : .auto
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

/// Recognition language from settings: a language code, or "auto" when the model decides for every phrase.
public struct LanguageHint: RawRepresentable, Hashable, Sendable, Identifiable {
    public static let auto = LanguageHint(rawValue: "auto")

    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public var id: String { rawValue }

    /// "French", "Французский": the name in the interface language.
    public var title: String {
        if self == .auto { return localized("Automatic") }
        let locale = Locale(identifier: AppLanguage.current.rawValue)
        guard let name = locale.localizedString(forLanguageCode: rawValue) else { return rawValue }
        return name.prefix(1).uppercased(with: locale) + name.dropFirst()
    }

    /// The most likely language of the text, nil when it has none.
    public static func detect(_ text: String) -> String? {
        NLLanguageRecognizer.dominantLanguage(for: text)?.rawValue
    }
}
