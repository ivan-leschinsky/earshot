import Foundation

/// UserDefaults keys shared by the app and earshot-cli (the CLI reads the app's domain).
public enum DefaultsKey {
    public static let suite = "one.vano.Earshot"

    public static let microphoneEnabled = "microphoneEnabled"
    public static let systemEnabled = "systemEnabled"
    /// Core Audio device UID; empty = built-in microphone, "default" = system default input.
    public static let microphoneUID = "microphoneUID"
    public static let speechModel = "speechModel"
    /// "auto", "ru" or "en".
    public static let language = "language"
    public static let vadThreshold = "vadThreshold"
    public static let silenceSeconds = "silenceSeconds"
    public static let echoFilter = "echoFilter"
    public static let retentionDays = "retentionDays"

    public static let llmBaseURL = "llmBaseURL"
    public static let llmModel = "llmModel"
    public static let llmContextTokens = "llmContextTokens"
    public static let workdayStartHour = "workdayStartHour"
    public static let workdayEndHour = "workdayEndHour"
}

public enum DefaultsValue {
    public static let llmBaseURL = "http://localhost:11434/v1"
    public static let llmContextTokens = 8192
    public static let vadThreshold = 0.5
    public static let silenceSeconds = 0.8
    public static let retentionDays = 30
    public static let workdayStartHour = 9
    public static let workdayEndHour = 19
}

/// Where Earshot keeps its files: ~/Library/Application Support/Earshot.
public enum EarshotPaths {
    public static var root: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "Earshot", directoryHint: .isDirectory)
    }
    public static var models: URL { root.appending(path: "Models", directoryHint: .isDirectory) }
    public static var transcripts: URL { root.appending(path: "Transcripts", directoryHint: .isDirectory) }
}
