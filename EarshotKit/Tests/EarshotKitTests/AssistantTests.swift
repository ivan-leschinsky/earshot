import Foundation
import Synchronization
import Testing
@testable import EarshotKit

@Suite struct AssistantTests {
    /// Records what the assistant sends to the LLM.
    final class FakeLLM: Sendable {
        let completes = Mutex<[[ChatMessage]]>([])
        let streams = Mutex<[[ChatMessage]]>([])

        func assistant(contextTokens: Int) -> Assistant {
            Assistant(
                contextTokens: contextTokens,
                complete: { messages in
                    let n = self.completes.withLock { $0.append(messages); return $0.count }
                    return "- NOTE-\(n)"
                },
                stream: { messages in
                    self.streams.withLock { $0.append(messages) }
                    return AsyncThrowingStream { $0.yield("Отв"); $0.yield("ет"); $0.finish() }
                })
        }
    }

    static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    static func date(_ s: String) -> Date { try! Date(s, strategy: .iso8601) }

    static func utterances(_ count: Int, text: String = "обсуждали релиз и сроки") -> [Utterance] {
        (0..<count).map { i in
            let start = date("2026-11-16T09:00:00Z").addingTimeInterval(Double(i) * 60)
            return Utterance(start: start, end: start + 5, source: i.isMultiple(of: 2) ? .microphone : .system, text: "\(text) \(i)")
        }
    }

    func collect(_ stream: AsyncThrowingStream<AssistantEvent, Error>) async throws -> [AssistantEvent] {
        var events: [AssistantEvent] = []
        for try await event in stream { events.append(event) }
        return events
    }

    @Test func smallWindowIsOneStreamedRequest() async throws {
        let llm = FakeLLM()
        let events = try await collect(llm.assistant(contextTokens: 8192)
            .answer(question: "Что решили?", utterances: Self.utterances(3), windowTitle: "Последние 30 минут"))
        #expect(llm.completes.withLock { $0.count } == 0)
        let streams = llm.streams.withLock { $0 }
        #expect(streams.count == 1)
        let user = try #require(streams.first?.last)
        #expect(user.role == "user")
        #expect(user.content.contains("Что решили?"))
        #expect(user.content.contains("Последние 30 минут"))
        #expect(user.content.contains(": обсуждали релиз и сроки 0"))
        #expect(user.content.contains("Собеседник: обсуждали релиз и сроки 1"))
        #expect(streams.first?.first?.role == "system")
        #expect(events.filter { if case .delta = $0 { true } else { false } } == [.delta("Отв"), .delta("ет")])
    }

    @Test func largeWindowIsCompressedIntoNotes() async throws {
        let llm = FakeLLM()
        // 1000 tokens -> 2500 chars, minus 1500 reserve = 1000 chars per request; input is ~200 lines * ~40 chars.
        let utterances = Self.utterances(200)
        let events = try await collect(llm.assistant(contextTokens: 1000)
            .answer(question: "Саммари", utterances: utterances, windowTitle: "Сегодня"))

        let completes = llm.completes.withLock { $0 }
        #expect(completes.count > 3)
        // Every raw line went to exactly one compress call, in order.
        let sent = completes.flatMap { $0.last!.content.split(separator: "\n").filter { $0.hasPrefix("[") } }.map(String.init)
        #expect(sent == Assistant.transcriptText(utterances))
        #expect(completes.allSatisfy { $0.last!.content.count <= 1000 + 200 })

        let statuses = events.compactMap { if case .status(let s) = $0 { s } else { nil } }
        #expect(statuses.first == "Сжимаю часть 1 из \(completes.count)…")
        #expect(statuses.last == "Отвечаю по заметкам…")

        let final = try #require(llm.streams.withLock { $0 }.first?.last?.content)
        #expect(llm.streams.withLock { $0.count } == 1)
        #expect(final.contains("NOTE-1"))
        #expect(final.contains("NOTE-\(completes.count)"))
        #expect(!final.contains("обсуждали релиз"))
        #expect(events.last == .delta("ет"))
    }

    @Test func emptyWindowMakesNoCalls() async throws {
        let llm = FakeLLM()
        let events = try await collect(llm.assistant(contextTokens: 8192)
            .answer(question: "Саммари", utterances: [], windowTitle: "Сегодня"))
        #expect(events.count == 1)
        guard case .delta(let text) = events.first else { Issue.record("expected a delta"); return }
        #expect(text.contains("ничего не записано"))
        #expect(llm.completes.withLock { $0.count } == 0)
        #expect(llm.streams.withLock { $0.count } == 0)
    }

    @Test func speakerLabelsAndGuessedNames() {
        let lines = Assistant.transcriptText([
            Utterance(start: Self.date("2026-11-16T10:00:00Z"), end: Self.date("2026-11-16T10:00:02Z"), source: .system, text: "Маша, ты успеешь?", speaker: "Собеседник 1"),
            Utterance(start: Self.date("2026-11-16T10:00:05Z"), end: Self.date("2026-11-16T10:00:07Z"), source: .system, text: "Да, Олег", speaker: "Маша"),
        ], calendar: Self.utc)
        #expect(lines == ["[10:00] Собеседник 1: Маша, ты успеешь?", "[10:00] Маша: Да, Олег"])

        // Who calls whom: the dialog from the live test, where the model alone swapped Samantha and Daniel.
        let dialog: [(String, Assistant.Mentions)] = [
            ("Собеседник 1", .init(addressed: ["Daniel"])),
            ("Собеседник 2", .init(addressed: ["Samantha"])),
            ("Собеседник 3", .init(own: "Марина")),
            ("Собеседник 1", .init(addressed: ["Marina", "Daniel"])),
            ("Собеседник 2", .init(addressed: ["Samantha"])),
            ("Собеседник 3", .init()),
        ]
        #expect(Assistant.inferNames(dialog, ownerNames: "Иван, Ivan")
            == ["Собеседник 1": "Samantha", "Собеседник 2": "Daniel", "Собеседник 3": "Марина"])
        // A model may list a self-introduction as an address too: the introduction wins.
        let svetlana: [(String, Assistant.Mentions)] = [
            ("Я", .init(addressed: ["Олег"])),
            ("Собеседник 1", .init(addressed: ["Иван"])),
            ("Собеседник 2", .init(addressed: ["Света"], own: "Света")),
            ("Я", .init(addressed: ["Света", "Олег"])),
            ("Собеседник 1", .init()),
        ]
        #expect(Assistant.inferNames(svetlana, ownerNames: "Иван, Ivan") == ["Собеседник 1": "Олег", "Собеседник 2": "Света"])
        // The owner's name is never given to someone else; a lone mention with no reply names nobody.
        #expect(Assistant.inferNames([("Собеседник 1", .init(addressed: ["Иван"])), ("Я", .init())], ownerNames: "Иван") == [:])
        #expect(Assistant.parseMentions(#"[{"n": 2, "addressed": ["Olga"], "self": null}, {"n": 3, "self": "Пётр"}]"#, count: 3)
            == [1: .init(addressed: ["Olga"]), 2: .init(own: "Пётр")])

        var names = SpeakerNames(entries: ["Собеседник 1": .init(name: "Олег Петрович", manual: true)])
        names.merge(guessed: ["Собеседник 1": "Олег", "Собеседник 2": "Маша"])
        #expect(names.display("Собеседник 1") == "Олег Петрович", "manual names win")
        #expect(names.display("Собеседник 2") == "Маша")
        #expect(names.display("Собеседник 3") == "Собеседник 3")
    }

    @Test func transcriptLines() {
        let oneDay = [
            Utterance(start: Self.date("2026-11-16T09:05:00Z"), end: Self.date("2026-11-16T09:05:04Z"), source: .microphone, text: " Привет,\nкак дела? "),
            Utterance(start: Self.date("2026-11-16T14:30:00Z"), end: Self.date("2026-11-16T14:30:03Z"), source: .system, text: "Нормально"),
            Utterance(start: Self.date("2026-11-16T14:31:00Z"), end: Self.date("2026-11-16T14:31:01Z"), source: .system, text: "  "),
        ]
        #expect(Assistant.transcriptText(oneDay, calendar: Self.utc) == [
            "[09:05] Я: Привет, как дела?",
            "[14:30] Собеседник: Нормально",
        ])

        let twoDays = [
            Utterance(start: Self.date("2026-11-16T00:10:00Z"), end: Self.date("2026-11-16T00:10:02Z"), source: .system, text: "Уже ночь"),
            Utterance(start: Self.date("2026-11-15T23:50:00Z"), end: Self.date("2026-11-15T23:50:02Z"), source: .microphone, text: "Поздно"),
        ]
        #expect(Assistant.transcriptText(twoDays, calendar: Self.utc) == [
            "[15.11 23:50] Я: Поздно",
            "[16.11 00:10] Собеседник: Уже ночь",
        ])
    }

    @Test func budgetAndChunks() {
        #expect(Assistant(contextTokens: 8192, complete: { _ in "" }, stream: { _ in AsyncThrowingStream { $0.finish() } }).charBudget == 15360)
        let chunks = Assistant.chunks(["aaaa", "bbbb", "cccc", String(repeating: "x", count: 50)], budget: 10)
        #expect(chunks == [["aaaa", "bbbb"], ["cccc"], ["xxxxxxxx…"]])
        #expect(Assistant.dropOldest(["old", "new"], budget: 56) == ["(начало окна не поместилось в контекст и опущено)", "new"])
    }

    @Test func cancellingStopsWork() async throws {
        let started = Mutex(0)
        let assistant = Assistant(
            contextTokens: 1000,
            complete: { _ in
                started.withLock { $0 += 1 }
                try await Task.sleep(for: .seconds(30))
                return "never"
            },
            stream: { _ in AsyncThrowingStream { $0.finish() } })
        let task = Task {
            for try await _ in assistant.answer(question: "?", utterances: Self.utterances(200), windowTitle: "") {}
        }
        while started.withLock({ $0 }) == 0 { await Task.yield() }
        task.cancel()
        _ = await task.result
        #expect(started.withLock { $0 } == 1)
    }
}
