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

    /// Encodes 16 kHz mono samples to AAC, 32 kbit/s (~4 KB per second of speech).
    public func save(_ samples: [Float], for utterance: Utterance) throws {
        guard !samples.isEmpty,
            let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false),
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))
        else { return }
        buffer.frameLength = buffer.frameCapacity
        samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }

        try FileManager.default.createDirectory(at: folder(for: utterance.start), withIntermediateDirectories: true)
        // The file is finished when it goes out of scope.
        let file = try Self.aacFile(at: url(for: utterance))
        try file.write(from: buffer)
    }

    /// Joins the clips of `utterances` in time order into one AAC file, keeping the real pause between phrases
    /// but no longer than `maxPause` seconds. Utterances without a clip are skipped. Returns how many clips went in;
    /// with none, writes nothing.
    @discardableResult
    public func merge(_ utterances: [Utterance], to destination: URL, maxPause: TimeInterval = 2) throws -> Int {
        let picked = utterances.sorted { $0.start < $1.start }.filter(exists)
        guard !picked.isEmpty else { return 0 }
        try? FileManager.default.removeItem(at: destination)
        let output = try Self.aacFile(at: destination)
        let format = output.processingFormat
        let silence = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(maxPause * format.sampleRate) + 1)!
        silence.frameLength = silence.frameCapacity
        silence.floatChannelData![0].update(repeating: 0, count: Int(silence.frameLength))
        var previousEnd: Date?
        for utterance in picked {
            let input = try AVAudioFile(forReading: url(for: utterance), commonFormat: .pcmFormatFloat32, interleaved: false)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: AVAudioFrameCount(input.length))
            else { continue }
            try input.read(into: buffer)
            if let previousEnd {
                // Phrases of two sources can overlap: no pause then.
                let pause = min(max(utterance.start.timeIntervalSince(previousEnd), 0), maxPause)
                silence.frameLength = AVAudioFrameCount(pause * format.sampleRate)
                if silence.frameLength > 0 { try output.write(from: silence) }
            }
            try output.write(from: buffer)
            previousEnd = max(previousEnd ?? utterance.end, utterance.end)
        }
        return picked.count
    }

    /// AAC 16 kHz mono, 32 kbit/s (ADR-0016).
    private static func aacFile(at url: URL) throws -> AVAudioFile {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 32_000,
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
