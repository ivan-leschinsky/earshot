import FluidAudio
import Foundation

/// Speech recognition models offered in settings (ADR-0001, ADR-0002).
public enum SpeechModel: String, CaseIterable, Sendable, Identifiable {
    case parakeetV3 = "parakeet-v3"
    case parakeetUltra = "parakeet-ultra"
    case parakeetRedux = "parakeet-redux"

    public static let `default` = SpeechModel.parakeetV3

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .parakeetV3: "Parakeet v3"
        case .parakeetUltra: "Parakeet Ultra"
        case .parakeetRedux: "Parakeet Redux"
        }
    }

    public var summary: String {
        switch self {
        case .parakeetV3: "Баланс скорости и точности. Neural Engine, ~90 МБ памяти."
        case .parakeetUltra: "Дообученная v3: точнее на русском и английском, та же скорость."
        case .parakeetRedux: "Меньше на диске, но идёт мимо Neural Engine: ~2.6 ГБ памяти и долгий старт."
        }
    }

    /// Download size, megabytes (measured).
    public var downloadMB: Int {
        switch self {
        case .parakeetV3: 470
        case .parakeetUltra: 613
        case .parakeetRedux: 213
        }
    }

    var version: AsrModelVersion {
        switch self {
        case .parakeetV3: .v3
        case .parakeetUltra: .ultra
        case .parakeetRedux: .redux
        }
    }

    private var repo: Repo {
        switch self {
        case .parakeetV3: .parakeetV3
        case .parakeetUltra: .parakeetUltra
        case .parakeetRedux: .parakeetRedux
        }
    }

    /// Folder with this model's files.
    public func directory(in root: URL = EarshotPaths.models) -> URL {
        root.appending(path: repo.folderName, directoryHint: .isDirectory)
    }

    public func isDownloaded(in root: URL = EarshotPaths.models) -> Bool {
        AsrModels.modelsExist(at: directory(in: root), version: version)
    }

    public func sizeOnDisk(in root: URL = EarshotPaths.models) -> Int64 {
        directory(in: root).allocatedSize
    }

    /// Downloads the model files without loading them (settings: "Скачать").
    public func download(in root: URL = EarshotPaths.models, progress: (@Sendable (Double) -> Void)? = nil) async throws {
        _ = try await AsrModels.download(to: directory(in: root), version: version) { progress?($0.fractionCompleted) }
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
        case .auto: "Авто (русский и английский)"
        case .ru: "Только русский"
        case .en: "Только английский"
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
