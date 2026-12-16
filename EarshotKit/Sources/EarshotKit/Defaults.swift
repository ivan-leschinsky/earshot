import Foundation

/// UserDefaults keys shared by the app and earshot-cli (the CLI reads the app's domain).
public enum DefaultsKey {
    public static let suite = "one.vano.Earshot"

    public static let microphoneEnabled = "microphoneEnabled"
    public static let systemEnabled = "systemEnabled"
    /// Recognize system audio only while another app uses the microphone (a call), not videos or music.
    public static let systemOnlyDuringCalls = "systemOnlyDuringCalls"
    /// Core Audio device UID; empty = built-in microphone, "default" = system default input.
    public static let microphoneUID = "microphoneUID"
    public static let speechModel = "speechModel"
    /// "auto" or a language code such as "en".
    public static let language = "language"
    public static let vadThreshold = "vadThreshold"
    public static let silenceSeconds = "silenceSeconds"
    /// Drop microphone phrases quieter than `minMicLevel` (dBFS).
    public static let micGate = "micGate"
    public static let minMicLevel = "minMicLevel"
    public static let echoFilter = "echoFilter"
    public static let retentionDays = "retentionDays"
    /// Keep the sound of utterances (ADR-0016) and for how many days (0 = as long as the text).
    public static let keepAudio = "keepAudio"
    public static let audioRetentionDays = "audioRetentionDays"

    /// Tell voices apart (ADR-0017), how strictly, the owner's voiceprint and names.
    public static let speakersEnabled = "speakersEnabled"
    public static let speakerThreshold = "speakerThreshold"
    public static let ownerVoice = "ownerVoice"
    public static let ownerNames = "ownerNames"
    public static let autoSpeakerNames = "autoSpeakerNames"

    /// "builtin" (ADR-0021) or "server"; chosen once at the first launch, see `chooseAssistant`.
    public static let llmProvider = "llmProvider"
    public static let builtInModel = "builtInModel"
    public static let llmBaseURL = "llmBaseURL"
    public static let llmModel = "llmModel"
    public static let llmContextTokens = "llmContextTokens"
    /// Summary of the workday as a notification at its end; the day it was last sent ("2026-11-16").
    public static let workdaySummary = "workdaySummary"
    public static let lastWorkdaySummary = "lastWorkdaySummary"
    public static let workdayStartHour = "workdayStartHour"
    public static let workdayEndHour = "workdayEndHour"
}

public enum DefaultsValue {
    public static let llmBaseURL = "http://localhost:11434/v1"
    /// 32K: qwen3:4b in Ollama takes ~7.5 GB and reads 30 minutes of talk in one request (measured, ADR-0013).
    public static let llmContextTokens = 32_768
    public static let vadThreshold = 0.5
    public static let silenceSeconds = 0.8
    public static let minMicLevel = -50.0
    public static let retentionDays = 30
    public static let audioRetentionDays = 7
    public static let speakerThreshold = 0.4
    public static let workdayStartHour = 9
    public static let workdayEndHour = 19

    /// Registers the defaults above so the app, its settings and earshot-cli read the same values.
    public static func register(in defaults: UserDefaults) {
        defaults.register(defaults: [
            DefaultsKey.microphoneEnabled: true,
            DefaultsKey.systemEnabled: true,
            DefaultsKey.systemOnlyDuringCalls: true,
            DefaultsKey.microphoneUID: "",
            DefaultsKey.speechModel: SpeechModel.default.rawValue,
            DefaultsKey.language: LanguageHint.auto.rawValue,
            DefaultsKey.vadThreshold: vadThreshold,
            DefaultsKey.silenceSeconds: silenceSeconds,
            DefaultsKey.micGate: true,
            DefaultsKey.minMicLevel: minMicLevel,
            DefaultsKey.echoFilter: true,
            DefaultsKey.retentionDays: retentionDays,
            DefaultsKey.keepAudio: false,
            DefaultsKey.audioRetentionDays: audioRetentionDays,
            DefaultsKey.speakersEnabled: true,
            DefaultsKey.speakerThreshold: speakerThreshold,
            DefaultsKey.ownerNames: "",
            DefaultsKey.autoSpeakerNames: true,
            DefaultsKey.builtInModel: BuiltInModel.recommended.rawValue,
            DefaultsKey.llmBaseURL: llmBaseURL,
            DefaultsKey.llmModel: "",
            DefaultsKey.llmContextTokens: llmContextTokens,
            DefaultsKey.workdaySummary: true,
            DefaultsKey.workdayStartHour: workdayStartHour,
            DefaultsKey.workdayEndHour: workdayEndHour,
        ])
    }
}

/// Who answers questions.
public enum AssistantProvider: String, Sendable {
    case builtIn = "builtin"
    case server
}

extension UserDefaults {
    /// New users start with the built-in assistant; whoever used Earshot before keeps the server they set up.
    /// On a Mac with 8 GB names are not guessed by default: that would load the model during every call.
    public func chooseAssistant(usedBefore: Bool, lowMemory: Bool = BuiltInModel.lowMemory) {
        guard string(forKey: DefaultsKey.llmProvider) == nil else { return }
        set((usedBefore ? AssistantProvider.server : .builtIn).rawValue, forKey: DefaultsKey.llmProvider)
        if !usedBefore, lowMemory { set(false, forKey: DefaultsKey.autoSpeakerNames) }
    }

    public var assistantProvider: AssistantProvider {
        string(forKey: DefaultsKey.llmProvider).flatMap(AssistantProvider.init) ?? .server
    }

    public var builtInModel: BuiltInModel {
        string(forKey: DefaultsKey.builtInModel).flatMap(BuiltInModel.init) ?? .recommended
    }

    /// Context of the assistant in use.
    public var assistantContextTokens: Int {
        assistantProvider == .builtIn ? builtInModel.contextTokens : integer(forKey: DefaultsKey.llmContextTokens)
    }

    /// Work hours from settings, start <= end even if the owner swapped them.
    public var workdayHours: ClosedRange<Int> {
        let start = integer(forKey: DefaultsKey.workdayStartHour)
        let end = integer(forKey: DefaultsKey.workdayEndHour)
        return min(start, end)...max(start, end)
    }

    public var llmBaseURL: String { string(forKey: DefaultsKey.llmBaseURL) ?? "" }

    /// The owner's voiceprint (256 floats), nil until recorded in settings.
    public var ownerVoice: [Float]? {
        get {
            guard let data = data(forKey: DefaultsKey.ownerVoice), data.count == 256 * MemoryLayout<Float>.size else { return nil }
            return data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        }
        set {
            if let newValue { set(newValue.withUnsafeBufferPointer { Data(buffer: $0) }, forKey: DefaultsKey.ownerVoice) } else {
                removeObject(forKey: DefaultsKey.ownerVoice)
            }
        }
    }
    public var llmModel: String { string(forKey: DefaultsKey.llmModel) ?? "" }

    /// Recognition settings for a new pipeline.
    public var pipelineSettings: SpeechPipeline.Settings {
        SpeechPipeline.Settings(
            segmenter: .init(
                threshold: Float(double(forKey: DefaultsKey.vadThreshold)),
                silence: double(forKey: DefaultsKey.silenceSeconds)),
            language: string(forKey: DefaultsKey.language).map(LanguageHint.init) ?? .auto,
            minMicrophoneLevel: bool(forKey: DefaultsKey.micGate) ? Float(double(forKey: DefaultsKey.minMicLevel)) : nil)
    }
}

/// Where Earshot keeps its files: ~/Library/Application Support/Earshot.
public enum EarshotPaths {
    public static var root: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "Earshot", directoryHint: .isDirectory)
    }
    public static var models: URL { root.appending(path: "Models", directoryHint: .isDirectory) }
    /// What Earshot heard. EARSHOT_DATA points it to another folder (demo screenshots); models stay shared.
    public static var data: URL {
        ProcessInfo.processInfo.environment["EARSHOT_DATA"].map { URL(filePath: $0, directoryHint: .isDirectory) } ?? root
    }
    public static var transcripts: URL { data.appending(path: "Transcripts", directoryHint: .isDirectory) }
    public static var audio: URL { data.appending(path: "Audio", directoryHint: .isDirectory) }
    public static var speakers: URL { data.appending(path: "Speakers", directoryHint: .isDirectory) }
}
