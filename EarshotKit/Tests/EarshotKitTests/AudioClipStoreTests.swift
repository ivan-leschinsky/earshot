import AVFoundation
import Foundation
import Testing
@testable import EarshotKit

/// One second of a 440 Hz tone at `rate`.
private func tone(_ rate: Double) -> [Float] {
    (0..<Int(rate)).map { Float(sin(Double($0) * 2 * .pi * 440 / rate)) * 0.3 }
}

@Suite struct AudioClipStoreTests {
    @Test func savesPlayableClipsAndDeletesThem() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "clips-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AudioClipStore(directory: directory)
        let start = Date(timeIntervalSince1970: 1_763_280_000)  // 2025-11-16
        let utterance = Utterance(start: start, end: start + 1, source: .microphone, text: "тест")
        let second = tone(AudioClipStore.sampleRate)

        try store.save(second, for: utterance)
        #expect(store.exists(utterance))
        let file = try AVAudioFile(forReading: store.url(for: utterance))
        #expect(abs(Double(file.length) / file.fileFormat.sampleRate - 1) < 0.15, "about one second of audio")
        #expect(store.sizeOnDisk() > 0)

        store.delete(utterance)
        #expect(!store.exists(utterance))

        // Purge removes whole old days, keeps recent ones.
        let old = Utterance(start: start - 10 * 86_400, end: start - 10 * 86_400 + 1, source: .system, text: "old")
        try store.save(second, for: old)
        try store.save(second, for: utterance)
        try store.purge(keepingDays: 3, now: start)
        #expect(!store.exists(old))
        #expect(store.exists(utterance))
        store.delete(day: Calendar.current.startOfDay(for: start))
        #expect(!store.exists(utterance))
    }

    @Test func mergesClipsInTimeOrderSkippingMissingOnes() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "clips-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AudioClipStore(directory: directory)
        let start = Date(timeIntervalSince1970: 1_763_280_000)
        let first = Utterance(start: start, end: start + 1, source: .microphone, text: "раз")
        let soon = Utterance(start: start + 1.5, end: start + 2.5, source: .system, text: "два")
        let later = Utterance(start: start + 60, end: start + 61, source: .system, text: "три")
        let silent = Utterance(start: start + 30, end: start + 31, source: .system, text: "без звука")
        // An old 16 kHz clip and two 48 kHz ones.
        try store.save(tone(16_000), sampleRate: 16_000, for: first)
        for utterance in [soon, later] { try store.save(tone(48_000), for: utterance) }

        let merged = directory.appending(path: "merged.m4a")
        #expect(try store.merge([later, silent, soon, first], to: merged, maxPause: 2) == 3)
        let file = try AVAudioFile(forReading: merged)
        #expect(file.fileFormat.sampleRate == 48_000, "brought to the highest rate")
        // 1 s clip, real 0.5 s pause, 1 s clip, 57.5 s pause capped at 2 s, 1 s clip.
        #expect(abs(Double(file.length) / file.fileFormat.sampleRate - 5.5) < 0.2, "three clips, real and capped pauses")

        // Overwrites an existing file, writes nothing when no clip exists.
        #expect(try store.merge([first], to: merged) == 1)
        let alone = try AVAudioFile(forReading: merged)
        #expect(alone.fileFormat.sampleRate == 16_000)
        #expect(abs(Double(alone.length) / alone.fileFormat.sampleRate - 1) < 0.15)
        #expect(try store.merge([silent], to: directory.appending(path: "none.m4a")) == 0)
        #expect(!FileManager.default.fileExists(atPath: directory.appending(path: "none.m4a").path))
    }

    @Test func recentAudioCutsPhrasesByTime() throws {
        var recent = RecentAudio(keeping: 2)
        let start = Date(timeIntervalSince1970: 1_763_280_000)
        // 3 s of 10 ms chunks, each filled with its number, so the edges can be checked.
        for i in 0..<300 { recent.append([Float](repeating: Float(i), count: 480), start: start + Double(i) / 100) }

        let cut = try #require(recent.samples(from: start + 2.005, to: start + 2.5))
        #expect(cut.count == 23_760, "0.495 s at 48 kHz")
        #expect(cut.first == 200 && cut.last == 249)
        #expect(recent.samples(from: start + 0.5, to: start + 1) == nil, "older than the 2 s kept")
    }
}
