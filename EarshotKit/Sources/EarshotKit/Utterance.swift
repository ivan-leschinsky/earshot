import Foundation

/// Where the sound came from. See CONTEXT.md: "Источник".
public enum Source: String, Codable, Sendable, CaseIterable {
    /// The owner's microphone: their own voice and the room.
    case microphone = "mic"
    /// What the Mac plays: usually the other side of a call.
    case system
}

/// Recognized text of one phrase. See CONTEXT.md: "Реплика".
public struct Utterance: Codable, Sendable, Identifiable, Hashable {
    public var id: UUID
    public var start: Date
    public var end: Date
    public var source: Source
    /// BCP-47 language code guessed from the text ("ru", "en"), nil when unsure.
    public var lang: String?
    public var text: String
    /// Speaker label from `SpeakerIdentifier` ("Собеседник 2", "Я"), nil when unknown.
    public var speaker: String?

    public init(
        id: UUID = UUID(), start: Date, end: Date, source: Source, lang: String? = nil, text: String, speaker: String? = nil
    ) {
        self.id = id
        self.start = start
        self.end = end
        self.source = source
        self.lang = lang
        self.text = text
        self.speaker = speaker
    }
}
