import FluidAudio
import Foundation
import Testing

@testable import EarshotKit

private let utc: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/Moscow")!
    return c
}()

private func date(_ s: String) -> Date {
    try! Date("\(s)+03:00", strategy: .iso8601)
}

private func u(_ start: String, _ seconds: TimeInterval = 3, _ source: Source = .microphone, _ text: String = "x")
    -> Utterance
{
    let d = date(start)
    return Utterance(start: d, end: d.addingTimeInterval(seconds), source: source, text: text)
}

@Suite struct TranscriptStoreTests {
    let dir = FileManager.default.temporaryDirectory.appending(path: "earshot-tests-\(UUID().uuidString)")

    @Test func appendReadDeleteAcrossDays() async throws {
        let store = TranscriptStore(directory: dir, calendar: utc)
        defer { try? FileManager.default.removeItem(at: dir) }
        let late = u("2026-11-15T23:59:00", 3, .system, "вчера")
        let early = u("2026-11-16T00:01:00", 3, .microphone, "сегодня")
        let noon = u("2026-11-16T12:00:00", 3, .microphone, "обед")
        for x in [noon, late, early] { try await store.append(x) }

        let all = await store.utterances(in: DateInterval(start: date("2026-11-15T00:00:00"), duration: 86400 * 2))
        #expect(all.map(\.text) == ["вчера", "сегодня", "обед"])
        #expect(await store.days() == [date("2026-11-16T00:00:00"), date("2026-11-15T00:00:00")])

        try await store.delete(in: DateInterval(start: date("2026-11-15T23:58:00"), end: date("2026-11-16T00:05:00")))
        let left = await store.utterances(in: DateInterval(start: date("2026-11-15T00:00:00"), duration: 86400 * 2))
        #expect(left.map(\.text) == ["обед"])
        #expect(await store.days() == [date("2026-11-16T00:00:00")], "empty day file is removed")

        try await store.delete(noon)
        #expect(await store.days().isEmpty)
    }

    @Test func survivesTornLineAndPurges() async throws {
        let store = TranscriptStore(directory: dir, calendar: utc)
        defer { try? FileManager.default.removeItem(at: dir) }
        try await store.append(u("2026-10-01T10:00:00"))
        try await store.append(u("2026-11-16T10:00:00", 3, .microphone, "ok"))
        let file = dir.appending(path: "2026-11-16.jsonl")
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("{\"broken\":".utf8))
        try handle.close()
        try await store.append(u("2026-11-16T10:01:00", 3, .microphone, "after"))

        let day = DateInterval(start: date("2026-11-16T00:00:00"), duration: 86400)
        #expect(await store.utterances(in: day).map(\.text) == ["ok", "after"], "torn line skipped, next append intact")

        try await store.purge(keepingDays: 30, now: date("2026-11-16T12:00:00"))
        #expect(await store.days() == [date("2026-11-16T00:00:00")])
    }
}

@Suite struct EchoFilterTests {
    @Test func dropsMicRepeatOfSystemSpeech() {
        let sys = u("2026-11-16T10:00:00", 4, .system, "Релиз переносим на понедельник, баг с оплатой")
        let echo = u("2026-11-16T10:00:01", 4, .microphone, "релиз переносим на понедельник")
        let mine = u("2026-11-16T10:00:06", 2, .microphone, "Окей, понял, тогда я предупрежу маркетинг")
        let later = u("2026-11-16T10:05:00", 4, .microphone, "релиз переносим на понедельник")
        let result = EchoFilter.removingEchoes([sys, echo, mine, later])
        #expect(result.map(\.id) == [sys.id, mine.id, later.id])
    }
}

@Suite struct TimeWindowTests {
    @Test func intervals() {
        let now = date("2026-11-16T14:30:00")
        #expect(TimeWindow.lastMinutes(30).interval(now: now, calendar: utc).start == date("2026-11-16T14:00:00"))
        #expect(TimeWindow.today.interval(now: now, calendar: utc).start == date("2026-11-16T00:00:00"))
        let work = TimeWindow.workday.interval(now: now, calendar: utc, workdayHours: 9...19)
        #expect(work.start == date("2026-11-16T09:00:00") && work.end == now)
        let early = TimeWindow.workday.interval(now: date("2026-11-16T07:00:00"), calendar: utc)
        #expect(early.duration == 0)
        #expect(TimeWindow.yesterday.interval(now: now, calendar: utc).duration == 86400)
    }
}

@Suite struct SpeechSegmenterTests {
    let chunk = [Float](repeating: 0, count: 4096)  // 0.256 s
    let t0 = Date(timeIntervalSince1970: 1000)

    func feed(_ probabilities: [Float], into s: inout SpeechSegmenter) -> [Phrase] {
        probabilities.enumerated().compactMap { i, p in
            s.push(chunk, probability: p, at: t0.addingTimeInterval(Double(i) * 0.256))
        }
    }

    @Test func phraseWithPreRollEndsAfterSilence() {
        var s = SpeechSegmenter(source: .system)
        let phrases = feed([0.1, 0.1, 0.9, 0.8, 0.4, 0.9, 0.1, 0.1, 0.1, 0.1, 0.1], into: &s)
        #expect(phrases.count == 1)
        let p = phrases[0]
        #expect(p.source == .system)
        #expect(p.start == t0.addingTimeInterval(0.256), "starts at the pre-roll chunk")
        // pre-roll + 4 speech-ish chunks (0.4 is above 0.5-0.15) + 4 quiet chunks until 0.8 s of silence
        #expect(p.samples.count == 4096 * 9)
        #expect(s.flush() == nil)
    }

    @Test func dropsBlipsAndCutsLongSpeech() {
        var s = SpeechSegmenter(source: .microphone)
        #expect(feed([0.9, 0.1, 0.1, 0.1, 0.1], into: &s).isEmpty, "0.256 s of speech is below minSpeech")

        var long = SpeechSegmenter(source: .microphone, config: .init(maxDuration: 2))
        let phrases = feed(Array(repeating: 0.9, count: 20), into: &long)
        #expect(phrases.count == 2)
        #expect(phrases.allSatisfy { $0.duration >= 2 && $0.duration < 2.3 })
        #expect(long.flush() != nil, "the rest is returned on flush")
    }

    @Test func speechLevelIgnoresQuietChunks() {
        // Speech chunks at amplitude 0.1 (-20 dBFS), quiet tail at 0.001: the level is the speech's.
        var s = SpeechSegmenter(source: .microphone)
        let loud = [Float](repeating: 0.1, count: 4096)
        let quiet = [Float](repeating: 0.001, count: 4096)
        var phrase: Phrase?
        for (i, p) in [Float](arrayLiteral: 0.9, 0.9, 0.9, 0.1, 0.1, 0.1, 0.1).enumerated() {
            phrase = s.push(p > 0.5 ? loud : quiet, probability: p, at: t0.addingTimeInterval(Double(i) * 0.256)) ?? phrase
        }
        let level = try! #require(phrase).speechLevel
        #expect(abs(level - -20) < 0.1)
    }

    @Test func quietMicrophonePhrasesAreGated() {
        let quiet = Phrase(source: .microphone, start: t0, samples: [], speechLevel: -55)
        let loud = Phrase(source: .microphone, start: t0, samples: [], speechLevel: -30)
        let system = Phrase(source: .system, start: t0, samples: [], speechLevel: -70)
        let gated = SpeechPipeline.Settings(minMicrophoneLevel: -50)
        #expect(!gated.accepts(quiet))
        #expect(gated.accepts(loud))
        #expect(gated.accepts(system), "system audio is never gated")
        #expect(SpeechPipeline.Settings().accepts(quiet), "no gate by default")
    }
}

@Suite struct SpeakerLabelTests {
    @Test func titlesAndLabelsFromOlderVersions() async throws {
        #expect(SpeakerLabel.title("Me", in: .ru) == "Я" && SpeakerLabel.title("Me", in: .en) == "Me")
        #expect(SpeakerLabel.title("Speaker 2", in: .ru) == "Собеседник 2")
        #expect(SpeakerLabel.title("Nearby 1", in: .ru) == "Рядом 1")
        #expect(SpeakerLabel.title("Nearby Anna", in: .ru) == "Nearby Anna", "a name is not a label")
        #expect(["Я", "Собеседник 12", "Рядом 1", "Маша", "Speaker 3"].map(SpeakerLabel.canonical)
            == ["Me", "Speaker 12", "Nearby 1", "Маша", "Speaker 3"])

        let dir = FileManager.default.temporaryDirectory.appending(path: "labels-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptStore(directory: dir, calendar: utc)
        var old = u("2026-11-16T10:00:00", 3, .system)
        old.speaker = "Собеседник 1"
        try await store.append(old)
        #expect(await store.utterances(in: DateInterval(start: old.start, duration: 1)).first?.speaker == "Speaker 1")
        try SpeakerNames(entries: ["Собеседник 1": .init(name: "Анна", manual: true)]).save(day: old.start, directory: dir)
        #expect(SpeakerNames.load(day: old.start, directory: dir).display("Speaker 1") == "Анна")
    }
}

@Suite struct SpeakerFilesTests {
    @Test func voicesGoWithTheText() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "speakers-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for name in ["2026-10-01-mic", "2026-10-01-names", "2026-11-15-system", "2026-11-16-mic", "2026-11-16-names"] {
            try Data("[]".utf8).write(to: dir.appending(path: name + ".json"))
        }
        func left() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted() }
        let noon = date("2026-11-16T12:00:00")

        try SpeakerFiles.purge(keepingDays: 0, now: noon, directory: dir)
        #expect(try left().count == 5, "0 keeps everything")
        try SpeakerFiles.purge(keepingDays: 30, now: noon, directory: dir)
        #expect(try left() == ["2026-11-15-system.json", "2026-11-16-mic.json", "2026-11-16-names.json"])
        try SpeakerFiles.delete(day: noon, directory: dir)
        #expect(try left() == ["2026-11-15-system.json"])
        try SpeakerFiles.deleteAll(directory: dir)
        #expect(try left().isEmpty)
    }
}

@Suite struct LanguageHintTests {
    @Test func everyModelOffersItsOwnLanguages() {
        let counts: [SpeechModel: Int] = [
            .gigaAMMultilingual: 21, .gigaAMV4: 2, .parakeetV3: 25, .parakeetUltra: 25, .parakeetRedux: 25, .cohereNano: 14,
        ]
        for model in SpeechModel.allCases {
            let hints = model.languageHints
            #expect(hints.prefix(2).map(\.rawValue) == ["auto", "en"])
            #expect(Set(hints).count == hints.count && hints.count == counts[model]! + 1, "\(model)")
            #expect(hints.allSatisfy { $0.title != $0.rawValue }, "every language has a name")
        }
        // Parakeet takes a hint only for languages FluidAudio knows.
        #expect(SpeechModel.parakeetV3.languages.allSatisfy { Language(rawValue: $0) != nil })
    }

    @Test func unknownLanguageBecomesAutomatic() {
        let russian = LanguageHint(rawValue: "ru")
        #expect(SpeechModel.gigaAMMultilingual.supported(russian) == russian)
        #expect(SpeechModel.cohereNano.supported(russian) == .auto)
        #expect(SpeechModel.gigaAMV4.supported(LanguageHint(rawValue: "fr")) == .auto)
    }

    @Test func detectsLanguages() {
        #expect(LanguageHint.detect("Экспорт возьму на себя, сделаю до четверга.") == "ru")
        #expect(LanguageHint.detect("Please send me the release notes by Friday.") == "en")
        #expect(LanguageHint.detect("Je vous envoie les textes avant vendredi.") == "fr")
        #expect(LanguageHint.detect("200") == nil)
    }
}
