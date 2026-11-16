import AVFoundation
import Foundation
import Testing
@testable import EarshotKit

@Suite struct AudioClipStoreTests {
    @Test func savesPlayableClipsAndDeletesThem() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "clips-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AudioClipStore(directory: directory)
        let start = Date(timeIntervalSince1970: 1_763_280_000)  // 2025-11-16
        let utterance = Utterance(start: start, end: start + 1, source: .microphone, text: "тест")
        let second = (0..<16_000).map { Float(sin(Double($0) * 2 * .pi * 440 / 16_000)) * 0.3 }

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
}
