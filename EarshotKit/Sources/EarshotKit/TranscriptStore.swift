import Foundation
import os

/// Utterances on disk: one JSONL file per local day (ADR-0007).
public actor TranscriptStore {
    public let directory: URL
    private let calendar: Calendar
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private let dayFormat: Date.ISO8601FormatStyle
    private let log = Logger(subsystem: "one.vano.Earshot", category: "store")

    public init(directory: URL = EarshotPaths.transcripts, calendar: Calendar = .current) {
        self.directory = directory
        self.calendar = calendar
        encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        dayFormat = Date.ISO8601FormatStyle(timeZone: calendar.timeZone).year().month().day()
    }

    public func append(_ utterance: Utterance) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = fileURL(for: utterance.start)
        var line = try encoder.encode(utterance)
        line.append(0x0A)
        if let handle = try? FileHandle(forUpdating: url) {
            defer { try? handle.close() }
            let size = try handle.seekToEnd()
            if size > 0 {
                // After a crash mid-write the file may end without "\n": start a fresh line.
                try handle.seek(toOffset: size - 1)
                if try handle.read(upToCount: 1) != Data([0x0A]) { line.insert(0x0A, at: 0) }
                try handle.seekToEnd()
            }
            try handle.write(contentsOf: line)
        } else {
            try line.write(to: url, options: .atomic)
        }
    }

    /// Utterances that start inside `interval`, oldest first.
    public func utterances(in interval: DateInterval) -> [Utterance] {
        days(touching: interval)
            .flatMap { read(fileURL(for: $0)) }
            .filter { interval.contains($0.start) }
            .sorted { $0.start < $1.start }
    }

    /// Removes utterances that start inside `interval` ("forget the last 5 minutes").
    public func delete(in interval: DateInterval) throws {
        for day in days(touching: interval) {
            try rewrite(day) { !interval.contains($0.start) }
        }
    }

    public func delete(_ utterance: Utterance) throws {
        try rewrite(utterance.start) { $0.id != utterance.id }
    }

    /// Start-of-day dates that have a file, newest first.
    public func days() -> [Date] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.compactMap { name -> Date? in
            guard name.hasSuffix(".jsonl") else { return nil }
            return try? dayFormat.parse(String(name.dropLast(6)))
        }
        .map { calendar.startOfDay(for: $0) }
        .sorted(by: >)
    }

    /// Deletes day files older than `days` days. `days <= 0` keeps everything.
    public func purge(keepingDays days: Int, now: Date = Date()) throws {
        guard days > 0, let cutoff = calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: now))
        else { return }
        for day in self.days() where day < cutoff {
            try FileManager.default.removeItem(at: fileURL(for: day))
        }
    }

    public func deleteAll() throws {
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        try FileManager.default.removeItem(at: directory)
    }

    public func sizeOnDisk() -> Int64 {
        directory.allocatedSize
    }

    // MARK: - Files

    private func fileURL(for date: Date) -> URL {
        directory.appending(path: dayFormat.format(date) + ".jsonl")
    }

    private func days(touching interval: DateInterval) -> [Date] {
        var result: [Date] = []
        var day = calendar.startOfDay(for: interval.start)
        while day <= interval.end {
            result.append(day)
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return result
    }

    private func read(_ url: URL) -> [Utterance] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return data.split(separator: 0x0A).compactMap { line in
            do {
                var utterance = try decoder.decode(Utterance.self, from: line)
                utterance.speaker = utterance.speaker.map(SpeakerLabel.canonical)
                return utterance
            } catch {
                // A torn last line after a crash must not hide the whole day.
                log.error("Skipping bad line in \(url.lastPathComponent, privacy: .public): \(error)")
                return nil
            }
        }
    }

    private func rewrite(_ day: Date, keep: (Utterance) -> Bool) throws {
        let url = fileURL(for: day)
        let all = read(url)
        let kept = all.filter(keep)
        guard kept.count != all.count else { return }
        if kept.isEmpty {
            try FileManager.default.removeItem(at: url)
            return
        }
        var data = Data()
        for utterance in kept {
            data.append(try encoder.encode(utterance))
            data.append(0x0A)
        }
        try data.write(to: url, options: .atomic)
    }
}

extension URL {
    /// Total allocated size of a file or a directory tree, in bytes.
    public var allocatedSize: Int64 {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isDirectoryKey]
        guard let values = try? resourceValues(forKeys: keys) else { return 0 }
        if values.isDirectory != true { return Int64(values.totalFileAllocatedSize ?? 0) }
        let items = FileManager.default.enumerator(at: self, includingPropertiesForKeys: Array(keys))
        var total: Int64 = 0
        while let item = items?.nextObject() as? URL {
            total += Int64((try? item.resourceValues(forKeys: keys))?.totalFileAllocatedSize ?? 0)
        }
        return total
    }
}
