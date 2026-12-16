import Foundation

/// A continuous stretch of speech from one source, still audio. See CONTEXT.md: "Phrase".
public struct Phrase: Sendable {
    public static let sampleRate = 16_000.0

    public var source: Source
    public var start: Date
    /// 16 kHz mono.
    public var samples: [Float]
    /// Loudness of the speech in the phrase (chunks VAD counted as speech), dBFS.
    public var speechLevel: Float = -160

    public var duration: TimeInterval { Double(samples.count) / Self.sampleRate }
    public var end: Date { start.addingTimeInterval(duration) }
}

/// Turns VAD probabilities of consecutive chunks into phrases (ADR-0003).
public struct SpeechSegmenter: Sendable {
    public struct Config: Sendable, Equatable {
        /// Probability at which speech starts.
        public var threshold: Float = 0.5
        /// Speech continues while probability stays above `threshold - hysteresis`.
        public var hysteresis: Float = 0.15
        /// Silence that ends a phrase.
        public var silence: TimeInterval = 0.8
        /// Longer phrases are cut so text shows up while someone talks non-stop.
        public var maxDuration: TimeInterval = 30
        /// Phrases with less speech than this are dropped (coughs, clicks).
        public var minSpeech: TimeInterval = 0.4

        public init(threshold: Float = 0.5, silence: TimeInterval = 0.8, maxDuration: TimeInterval = 30) {
            self.threshold = threshold
            self.silence = silence
            self.maxDuration = maxDuration
        }
    }

    public let source: Source
    public var config: Config

    private var preRoll: (samples: [Float], start: Date)?
    private var current: Phrase?
    private var speech: TimeInterval = 0
    private var quiet: TimeInterval = 0
    /// Sum of squares and sample count of the speech chunks, for `Phrase.speechLevel`.
    private var energy = 0.0
    private var energyCount = 0

    public init(source: Source, config: Config = Config()) {
        self.source = source
        self.config = config
    }

    /// Feeds one chunk and its speech probability; returns a phrase when one ends.
    public mutating func push(_ chunk: [Float], probability: Float, at start: Date) -> Phrase? {
        let length = Double(chunk.count) / Phrase.sampleRate
        guard var phrase = current else {
            if probability >= config.threshold {
                // Keep the chunk before speech so the first syllable isn't clipped.
                let head = preRoll ?? (samples: [], start: start)
                current = Phrase(source: source, start: head.start, samples: head.samples + chunk)
                speech = length
                quiet = 0
                preRoll = nil
                energy = 0
                energyCount = 0
                addEnergy(chunk)
            } else {
                preRoll = (chunk, start)
            }
            return nil
        }
        phrase.samples += chunk
        current = phrase
        if probability >= config.threshold - config.hysteresis {
            speech += length
            quiet = 0
            addEnergy(chunk)
        } else {
            quiet += length
        }
        if quiet >= config.silence || phrase.duration >= config.maxDuration {
            return flush()
        }
        return nil
    }

    /// Ends the current phrase (stream stopped). Returns it if it had enough speech.
    public mutating func flush() -> Phrase? {
        defer {
            current = nil
            speech = 0
            quiet = 0
        }
        guard var phrase = current, speech >= config.minSpeech else { return nil }
        if energyCount > 0 { phrase.speechLevel = Float(10 * log10(max(energy / Double(energyCount), 1e-16))) }
        return phrase
    }

    private mutating func addEnergy(_ chunk: [Float]) {
        energy += chunk.reduce(0) { $0 + Double($1 * $1) }
        energyCount += chunk.count
    }
}
