import Foundation

/// Labels of the day's voices as they are stored; `title` is what the owner and the assistant see.
public enum SpeakerLabel {
    public static let owner = "Me"

    /// "Speaker 2" for a voice in a call, "Nearby 1" for someone else at the microphone.
    static func numbered(_ source: Source, _ number: Int) -> String {
        "\(source == .system ? "Speaker" : "Nearby") \(number)"
    }

    /// Versions before 0.2 stored the labels in Russian.
    static func canonical(_ stored: String) -> String {
        if stored == "Я" { return owner }
        for (old, new) in [("Собеседник ", "Speaker "), ("Рядом ", "Nearby ")] where stored.hasPrefix(old) {
            return new + stored.dropFirst(old.count)
        }
        return stored
    }

    /// The label in the interface language; anything that is not a label (a person's name) stays as it is.
    public static func title(_ label: String, in language: AppLanguage = .current) -> String {
        guard language == .ru else { return label }
        if label == owner { return "Я" }
        let parts = label.split(separator: " ")
        guard parts.count == 2, Int(parts[1]) != nil else { return label }
        switch parts[0] {
        case "Speaker": return "Собеседник \(parts[1])"
        case "Nearby": return "Рядом \(parts[1])"
        default: return label
        }
    }
}
