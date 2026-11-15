import Foundation

/// Hides microphone utterances that repeat what the system audio said (ADR-0006).
public enum EchoFilter {
    /// - Parameters:
    ///   - slack: seconds of time misalignment tolerated between the two sources.
    ///   - threshold: share of the mic utterance's words that must appear in nearby system speech.
    public static func removingEchoes(
        _ utterances: [Utterance], slack: TimeInterval = 3, threshold: Double = 0.6
    ) -> [Utterance] {
        let system = utterances.filter { $0.source == .system }
        guard !system.isEmpty else { return utterances }
        return utterances.filter { utterance in
            guard utterance.source == .microphone else { return true }
            let words = wordSet(utterance.text)
            guard !words.isEmpty else { return true }
            let nearby = system.filter {
                $0.start <= utterance.end + slack && utterance.start <= $0.end + slack
            }
            guard !nearby.isEmpty else { return true }
            let heard = nearby.reduce(into: Set<String>()) { $0.formUnion(wordSet($1.text)) }
            let shared = Double(words.intersection(heard).count) / Double(words.count)
            return shared < threshold
        }
    }

    static func wordSet(_ text: String) -> Set<String> {
        Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
    }
}
