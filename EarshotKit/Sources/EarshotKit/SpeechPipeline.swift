import FluidAudio
import Foundation
import Synchronization
import os

/// Audio in, utterances out: 16 kHz chunks -> VAD -> phrases -> text (ADR-0003).
///
/// `feed` is safe to call from audio threads. Each source has its own ordered queue; both share the VAD model
/// and the transcriber, which serializes recognition.
public final class SpeechPipeline: Sendable {
    public struct Settings: Sendable, Equatable {
        public var segmenter = SpeechSegmenter.Config()
        public var language = LanguageHint.auto
        /// Microphone phrases quieter than this (dBFS) are dropped before recognition: far, quiet speech is
        /// mostly misheard. nil: no gate. System audio is never gated.
        public var minMicrophoneLevel: Float?

        public init(
            segmenter: SpeechSegmenter.Config = .init(), language: LanguageHint = .auto, minMicrophoneLevel: Float? = nil
        ) {
            self.segmenter = segmenter
            self.language = language
            self.minMicrophoneLevel = minMicrophoneLevel
        }

        public func accepts(_ phrase: Phrase) -> Bool {
            guard phrase.source == .microphone, let minMicrophoneLevel else { return true }
            return phrase.speechLevel >= minMicrophoneLevel
        }
    }

    /// The utterance and the 16 kHz samples it was recognized from.
    public typealias Handler = @Sendable (Utterance, [Float]) async -> Void

    /// Settings the workers read on every chunk, so changing them needs no restart.
    private final class Current: Sendable {
        let value: Mutex<Settings>
        init(_ settings: Settings) { value = Mutex(settings) }
        func get() -> Settings { value.withLock { $0 } }
    }

    private let inputs: [Source: AsyncStream<([Float], Date)>.Continuation]
    private let workers: [Task<Void, Never>]
    private let current: Current

    /// - Parameters:
    ///   - vad: shared Silero VAD (`SpeechPipeline.loadVAD()`).
    ///   - onUtterance: called for every non-empty utterance, in order per source.
    public init(transcriber: Transcriber, vad: VadManager, settings: Settings, onUtterance: @escaping Handler) {
        let current = Current(settings)
        var inputs: [Source: AsyncStream<([Float], Date)>.Continuation] = [:]
        var workers: [Task<Void, Never>] = []
        for source in Source.allCases {
            let (stream, continuation) = AsyncStream.makeStream(of: ([Float], Date).self)
            inputs[source] = continuation
            workers.append(Task.detached(priority: .utility) {
                await Self.run(
                    source: source, stream: stream, vad: vad, transcriber: transcriber, settings: current,
                    onUtterance: onUtterance)
            })
        }
        self.inputs = inputs
        self.workers = workers
        self.current = current
    }

    /// New thresholds, pause and language apply from the next chunk; the phrase in progress continues.
    public func update(_ settings: Settings) {
        current.value.withLock { $0 = settings }
    }

    /// Loads (downloading once, ~2 MB) the Silero VAD model into Earshot's models folder.
    public static func loadVAD() async throws -> VadManager {
        try await VadManager(config: VadConfig(), modelDirectory: EarshotPaths.root)
    }

    /// 16 kHz mono samples of `source`; `start` is the time of the first sample.
    public func feed(_ samples: [Float], from source: Source, start: Date) {
        inputs[source]?.yield((samples, start))
    }

    /// Stops accepting audio, finishes the phrases in flight and waits until their text is delivered.
    public func finish() async {
        for input in inputs.values { input.finish() }
        for worker in workers { await worker.value }
    }

    private static func run(
        source: Source, stream: AsyncStream<([Float], Date)>, vad: VadManager, transcriber: Transcriber,
        settings current: Current, onUtterance: Handler
    ) async {
        let log = Logger(subsystem: "one.vano.Earshot", category: "pipeline")
        let chunkSize = VadManager.chunkSize
        var segmenter = SpeechSegmenter(source: source, config: current.get().segmenter)
        var vadState = await vad.makeStreamState()
        var pending: [Float] = []
        var pendingStart = Date()

        func deliver(_ phrase: Phrase) async {
            let settings = current.get()
            guard settings.accepts(phrase) else {
                log.debug("Dropped quiet phrase: \(phrase.speechLevel, format: .fixed(precision: 1)) dBFS")
                return
            }
            do {
                let text = try await transcriber.transcribe(phrase.samples, language: settings.language)
                guard text.contains(where: \.isLetter) else { return }
                await onUtterance(
                    Utterance(
                        start: phrase.start, end: phrase.end, source: source, lang: LanguageHint.detect(text),
                        text: text),
                    phrase.samples)
            } catch {
                log.error("Transcription failed (\(source.rawValue, privacy: .public)): \(error)")
            }
        }

        for await (samples, start) in stream {
            // Re-anchored to every buffer's wall-clock time: counting samples alone drifts from the clock over hours,
            // and saved phrase audio is cut from `RecentAudio` by these times.
            pendingStart = start.addingTimeInterval(-Double(pending.count) / Phrase.sampleRate)
            pending += samples
            while pending.count >= chunkSize {
                let chunk = Array(pending.prefix(chunkSize))
                pending.removeFirst(chunkSize)
                let chunkStart = pendingStart
                pendingStart += Double(chunkSize) / Phrase.sampleRate
                let probability: Float
                do {
                    let result = try await vad.processStreamingChunk(chunk, state: vadState)
                    vadState = result.state
                    probability = result.probability
                } catch {
                    log.error("VAD failed: \(error)")
                    probability = 0
                }
                segmenter.config = current.get().segmenter
                if let phrase = segmenter.push(chunk, probability: probability, at: chunkStart) {
                    await deliver(phrase)
                }
            }
        }
        if let phrase = segmenter.flush() { await deliver(phrase) }
    }
}
