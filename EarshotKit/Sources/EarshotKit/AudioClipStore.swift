@preconcurrency import AVFoundation
import Foundation

/// Sound of utterances, kept only when the owner turns it on (ADR-0016): one AAC file per utterance,
/// a folder per local day, so whole days can be purged.
public struct AudioClipStore: Sendable {
    public let directory: URL
    private let calendar: Calendar
    private let dayFormat: Date.ISO8601FormatStyle

    public init(directory: URL = EarshotPaths.audio, calendar: Calendar = .current) {
        self.directory = directory
        self.calendar = calendar
        dayFormat = Date.ISO8601FormatStyle(timeZone: calendar.timeZone).year().month().day()
    }

    public func url(for utterance: Utterance) -> URL {
        folder(for: utterance.start).appending(path: utterance.id.uuidString + ".m4a")
    }

    public func exists(_ utterance: Utterance) -> Bool {
        FileManager.default.fileExists(atPath: url(for: utterance).path)
    }

    /// Rate of new clips: what the Mac's microphone records, so a clip sounds like the microphone itself.
    public static let sampleRate = 48_000.0

    /// Encodes mono samples to AAC: 64 kbit/s at 48 kHz (~8 KB per second of speech), 32 kbit/s at 16 kHz,
    /// the rate of clips saved before 48 kHz and of phrases whose 48 kHz audio was already gone.
    public func save(_ samples: [Float], sampleRate: Double = sampleRate, for utterance: Utterance) throws {
        guard let buffer = Self.buffer(samples, sampleRate: sampleRate) else { return }
        try FileManager.default.createDirectory(at: folder(for: utterance.start), withIntermediateDirectories: true)
        // The file is finished when it goes out of scope.
        let file = try Self.aacFile(at: url(for: utterance), sampleRate: sampleRate)
        try file.write(from: buffer)
    }

    /// Joins the clips of `utterances` in time order into one AAC file, keeping the real pause between phrases
    /// but no longer than `maxPause` seconds. Utterances without a clip are skipped. Clips of different rates are
    /// brought to the highest one. Returns how many clips went in; with none, writes nothing.
    @discardableResult
    public func merge(_ utterances: [Utterance], to destination: URL, maxPause: TimeInterval = 2) throws -> Int {
        let picked = try utterances.sorted { $0.start < $1.start }.filter(exists).map {
            ($0, try AVAudioFile(forReading: url(for: $0), commonFormat: .pcmFormatFloat32, interleaved: false))
        }
        guard let rate = picked.map(\.1.processingFormat.sampleRate).max() else { return 0 }
        try? FileManager.default.removeItem(at: destination)
        let output = try Self.aacFile(at: destination, sampleRate: rate)
        var previousEnd: Date?
        for (utterance, input) in picked {
            guard let read = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: AVAudioFrameCount(input.length))
            else { continue }
            try input.read(into: read)
            let samples = input.processingFormat.sampleRate == rate
                ? Array(UnsafeBufferPointer(start: read.floatChannelData![0], count: Int(read.frameLength)))
                : StreamResampler(from: input.processingFormat, sampleRate: rate)?.convert(read) ?? []
            if let previousEnd {
                // Phrases of two sources can overlap: no pause then.
                let pause = min(max(utterance.start.timeIntervalSince(previousEnd), 0), maxPause)
                if let silence = Self.buffer([Float](repeating: 0, count: Int(pause * rate)), sampleRate: rate) {
                    try output.write(from: silence)
                }
            }
            if let buffer = Self.buffer(samples, sampleRate: rate) { try output.write(from: buffer) }
            previousEnd = max(previousEnd ?? utterance.end, utterance.end)
        }
        return picked.count
    }

    private static func buffer(_ samples: [Float], sampleRate: Double) -> AVAudioPCMBuffer? {
        guard !samples.isEmpty,
            let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false),
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))
        else { return nil }
        buffer.frameLength = buffer.frameCapacity
        samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        return buffer
    }

    /// AAC mono (ADR-0016).
    private static func aacFile(at url: URL, sampleRate: Double) throws -> AVAudioFile {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: sampleRate > Phrase.sampleRate ? 64_000 : 32_000,
        ]
        return try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
    }

    public func delete(_ utterance: Utterance) {
        try? FileManager.default.removeItem(at: url(for: utterance))
    }

    public func delete(day: Date) {
        try? FileManager.default.removeItem(at: folder(for: day))
    }

    public func deleteAll() {
        try? FileManager.default.removeItem(at: directory)
    }

    /// Deletes day folders older than `days` days. `days <= 0` keeps everything.
    public func purge(keepingDays days: Int, now: Date = Date()) throws {
        guard days > 0, let cutoff = calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: now))
        else { return }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        for name in names {
            guard let day = try? dayFormat.parse(name), calendar.startOfDay(for: day) < cutoff else { continue }
            try FileManager.default.removeItem(at: directory.appending(path: name, directoryHint: .isDirectory))
        }
    }

    public func sizeOnDisk() -> Int64 {
        directory.allocatedSize
    }

    private func folder(for date: Date) -> URL {
        directory.appending(path: dayFormat.format(date), directoryHint: .isDirectory)
    }
}

/// The last minute of one source's audio at `AudioClipStore.sampleRate`, so a phrase can be saved at that rate
/// once it is recognized, by its start and end time (ADR-0016). Kept only while phrase audio is being saved.
public struct RecentAudio: Sendable {
    private var chunks: [(start: Date, samples: [Float])] = []
    private let keep: TimeInterval
    private let rate = AudioClipStore.sampleRate

    /// Must outlast the longest phrase (30 s) plus the time to recognize it.
    public init(keeping seconds: TimeInterval = 60) {
        keep = seconds
    }

    public mutating func append(_ samples: [Float], start: Date) {
        guard !samples.isEmpty else { return }
        chunks.append((start, samples))
        let cutoff = start.addingTimeInterval(-keep)
        if let first = chunks.firstIndex(where: { $0.start >= cutoff }), first > 0 { chunks.removeFirst(first) }
    }

    /// Audio from `start` to `end`, nil when its beginning is no longer kept. Whole chunks inside the range go in
    /// untouched, so the jitter of their timestamps never cuts the sound; only the edges are trimmed by time.
    public func samples(from start: Date, to end: Date) -> [Float]? {
        // 50 ms: chunk times come from the audio callback and wobble by a few milliseconds.
        guard let first = chunks.first, first.start <= start.addingTimeInterval(0.05), start < end else { return nil }
        var result: [Float] = []
        for chunk in chunks where chunk.start < end {
            let count = chunk.samples.count
            let from = min(max(Int((start.timeIntervalSince(chunk.start) * rate).rounded()), 0), count)
            let to = min(max(Int((end.timeIntervalSince(chunk.start) * rate).rounded()), 0), count)
            if from < to { result += chunk.samples[from..<to] }
        }
        return result.isEmpty ? nil : result
    }
}
