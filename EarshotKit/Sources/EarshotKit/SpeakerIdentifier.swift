import CoreML
import FluidAudio
import Foundation
import os

/// Who spoke a phrase: per-day voice clusters from WeSpeaker embeddings (ADR-0017).
///
/// System audio voices become "Собеседник 1, 2…". Microphone phrases are told apart only once the owner has
/// recorded a voice sample: their voice is "Я", other voices in the room "Рядом 1, 2…".
public actor SpeakerIdentifier {
    public static let owner = "Я"

    private let diarizer = DiarizerManager()
    private var managers: [Source: SpeakerManager] = [:]
    private var day: Date?
    private var threshold: Float
    private var ownerVoice: [Float]?
    private let directory: URL
    private let calendar = Calendar.current
    private let log = Logger(subsystem: "one.vano.Earshot", category: "speakers")

    /// Downloads (~13 MB, once) and loads the speaker models. CPU only: 37 ms per phrase, ~70 MB.
    public static func load(threshold: Float, ownerVoice: [Float]?) async throws -> SpeakerIdentifier {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuOnly
        // download(to:) takes the repo folder and writes next to it.
        let models = try await DiarizerModels.download(
            to: EarshotPaths.models.appending(path: Repo.diarizer.folderName, directoryHint: .isDirectory),
            configuration: configuration)
        return SpeakerIdentifier(models: models, threshold: threshold, ownerVoice: ownerVoice)
    }

    init(models: consuming DiarizerModels, threshold: Float, ownerVoice: [Float]?, directory: URL = EarshotPaths.speakers) {
        diarizer.initialize(models: models)
        self.threshold = threshold
        self.ownerVoice = ownerVoice
        self.directory = directory
    }

    /// The speaker's label, or nil: a phrase too short to start a new voice, or microphone without the owner's sample.
    public func identify(_ samples: [Float], source: Source, at date: Date) -> String? {
        guard source == .system || ownerVoice != nil, !samples.isEmpty else { return nil }
        let today = calendar.startOfDay(for: date)
        if today != day {
            day = today
            managers = [:]
        }
        let embedding: [Float]
        do { embedding = try diarizer.extractSpeakerEmbedding(from: samples) } catch {
            log.error("Embedding failed: \(error)")
            return nil
        }
        var manager = managers[source] ?? makeManager(source, day: today)
        let known = Set(manager.speakerIds)
        guard var speaker = manager.assignSpeaker(embedding, speechDuration: Float(samples.count) / 16_000) else {
            managers[source] = manager
            return nil
        }
        if !known.contains(speaker.id) {
            // FluidAudio 0.18.3 ignores assignSpeaker(newName:) and names it "Speaker N": rename here.
            let others = manager.getSpeakerList().filter { !$0.isPermanent }.count
            speaker.name = "\(source == .system ? "Собеседник" : "Рядом") \(others)"
            manager.upsertSpeaker(speaker)
        }
        managers[source] = manager
        save(manager, source, day: today)
        return speaker.name
    }

    /// A voiceprint from a few seconds of the owner's speech.
    public func voiceprint(_ samples: [Float]) throws -> [Float] {
        try diarizer.extractSpeakerEmbedding(from: samples)
    }

    public func update(threshold: Float, ownerVoice: [Float]?) {
        if threshold != self.threshold || ownerVoice != self.ownerVoice { managers = [:] }
        self.threshold = threshold
        self.ownerVoice = ownerVoice
    }

    // MARK: - Day state on disk, so labels survive a restart within the day

    private func makeManager(_ source: Source, day: Date) -> SpeakerManager {
        // Distance = 1 - cosine. New voices only from phrases of 2 s or more: shorter ones are unreliable.
        var manager = SpeakerManager(speakerThreshold: threshold, embeddingThreshold: 0.28, minSpeechDuration: 2)
        if source == .microphone, let ownerVoice {
            manager.initializeKnownSpeakers([
                Speaker(id: "owner", name: Self.owner, currentEmbedding: ownerVoice, isPermanent: true)
            ])
        }
        if let data = try? Data(contentsOf: file(source, day: day)),
            let saved = try? JSONDecoder().decode([Speaker].self, from: data)
        {
            manager.initializeKnownSpeakers(saved.filter { !$0.isPermanent })
        }
        return manager
    }

    private func save(_ manager: SpeakerManager, _ source: Source, day: Date) {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(manager.getSpeakerList()).write(to: file(source, day: day), options: .atomic)
        } catch {
            log.error("Saving speakers failed: \(error)")
        }
    }

    private func file(_ source: Source, day: Date) -> URL {
        directory.appending(path: "\(SpeakerNames.dayName(day))-\(source.rawValue).json")
    }
}

/// Names for the day's speaker labels: guessed by the assistant from the conversation or typed by the owner.
public struct SpeakerNames: Codable, Sendable, Equatable {
    public struct Entry: Codable, Sendable, Equatable {
        public var name: String
        /// Typed by the owner: the assistant never overwrites it.
        public var manual: Bool

        public init(name: String, manual: Bool) {
            self.name = name
            self.manual = manual
        }
    }

    public var entries: [String: Entry] = [:]

    public init(entries: [String: Entry] = [:]) {
        self.entries = entries
    }

    /// The name for a label, or the label itself.
    public func display(_ label: String) -> String {
        entries[label].map(\.name).flatMap { $0.isEmpty ? nil : $0 } ?? label
    }

    /// Adds guessed names, keeping the owner's own ones.
    public mutating func merge(guessed: [String: String]) {
        for (label, name) in guessed where entries[label]?.manual != true {
            entries[label] = Entry(name: name, manual: false)
        }
    }

    /// "2026-11-16": the local day as file names use it.
    public static func dayName(_ day: Date) -> String {
        day.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
    }

    public static func load(day: Date, directory: URL = EarshotPaths.speakers) -> SpeakerNames {
        let url = directory.appending(path: "\(dayName(day))-names.json")
        guard let data = try? Data(contentsOf: url) else { return SpeakerNames() }
        return (try? JSONDecoder().decode(SpeakerNames.self, from: data)) ?? SpeakerNames()
    }

    public func save(day: Date, directory: URL = EarshotPaths.speakers) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: directory.appending(path: "\(Self.dayName(day))-names.json"), options: .atomic)
    }
}
