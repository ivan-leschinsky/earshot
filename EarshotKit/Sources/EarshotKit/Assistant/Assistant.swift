import Foundation

public enum AssistantEvent: Sendable, Equatable {
    /// Progress text for the UI ("Сжимаю часть 2 из 5…").
    case status(String)
    /// A piece of the answer.
    case delta(String)
}

/// Answers a question about the utterances of a window; map-reduce when they don't fit (ADR-0009).
public struct Assistant: Sendable {
    public typealias Complete = @Sendable ([ChatMessage]) async throws -> String
    public typealias Stream = @Sendable ([ChatMessage]) -> AsyncThrowingStream<String, Error>

    /// ADR-0009: rough chars per token for ru/en text.
    static let charsPerToken = 2.5
    /// Part of the context left for the system prompt, the question and the answer.
    static let reserveShare = 0.25
    static let minReserveChars = 1500
    /// Floor so a tiny context still makes progress.
    static let minBudgetChars = 500
    static let maxRounds = 4

    let contextTokens: Int
    let complete: Complete
    let stream: Stream

    public init(contextTokens: Int, complete: @escaping Complete, stream: @escaping Stream) {
        self.contextTokens = contextTokens
        self.complete = complete
        self.stream = stream
    }

    public init(client: LLMClient, contextTokens: Int) {
        self.init(contextTokens: contextTokens, complete: { try await client.complete($0) }, stream: { client.stream($0) })
    }

    /// Characters of transcript (or notes) that fit in one request.
    var charBudget: Int {
        let total = Int(Double(contextTokens) * Self.charsPerToken)
        let reserve = max(Int(Double(total) * Self.reserveShare), Self.minReserveChars)
        return max(total - reserve, Self.minBudgetChars)
    }

    public func answer(question: String, utterances: [Utterance], windowTitle: String, now: Date = Date()) -> AsyncThrowingStream<AssistantEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await run(question: question, utterances: utterances, windowTitle: windowTitle, now: now) {
                        continuation.yield($0)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func run(question: String, utterances: [Utterance], windowTitle: String, now: Date,
                     emit: (AssistantEvent) -> Void) async throws {
        var lines = Self.transcriptText(utterances)
        guard !lines.isEmpty else {
            emit(.delta("В этом окне ничего не записано."))
            return
        }

        let budget = charBudget
        var round = 0
        while Self.size(lines) > budget {
            guard round < Self.maxRounds else {
                lines = Self.dropOldest(lines, budget: budget)
                break
            }
            round += 1
            let parts = Self.chunks(lines, budget: budget)
            var notes: [String] = []
            for (index, part) in parts.enumerated() {
                try Task.checkCancellation()
                let what = round == 1 ? "часть" : "заметки, часть"
                emit(.status("Сжимаю \(what) \(index + 1) из \(parts.count)…"))
                notes.append(try await complete(Self.compressMessages(part, question: question, windowTitle: windowTitle)))
            }
            lines = notes.flatMap { $0.split(separator: "\n").map(String.init) }
                .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        }

        try Task.checkCancellation()
        emit(.status(round == 0 ? "Отвечаю…" : "Отвечаю по заметкам…"))
        let messages = Self.answerMessages(lines, notes: round > 0, question: question, windowTitle: windowTitle, now: now)
        for try await delta in stream(messages) {
            try Task.checkCancellation()
            emit(.delta(delta))
        }
    }

    /// One line per utterance: "[14:05] Я: …"; "[15.11 14:05] …" when the utterances span several days.
    public static func transcriptText(_ utterances: [Utterance], calendar: Calendar = .current) -> [String] {
        let sorted = utterances.sorted { $0.start < $1.start }
        guard let first = sorted.first, let last = sorted.last else { return [] }
        let multiDay = !calendar.isDate(first.start, inSameDayAs: last.start)
        return sorted.compactMap { utterance in
            let text = utterance.text.split(whereSeparator: \.isNewline).joined(separator: " ")
                .trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { return nil }
            let c = calendar.dateComponents([.day, .month, .hour, .minute], from: utterance.start)
            let time = String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
            let stamp = multiDay ? String(format: "%02d.%02d ", c.day ?? 0, c.month ?? 0) + time : time
            let speaker = utterance.source == .microphone ? "Я" : "Собеседник"
            return "[\(stamp)] \(speaker): \(text)"
        }
    }

    // MARK: - Budget

    static func size(_ lines: [String]) -> Int {
        lines.reduce(0) { $0 + $1.count + 1 }
    }

    /// Splits lines into chunks of at most `budget` chars; a line is never split, an over-long one is truncated.
    static func chunks(_ lines: [String], budget: Int) -> [[String]] {
        var result: [[String]] = []
        var current: [String] = []
        var size = 0
        for var line in lines {
            if line.count + 1 > budget { line = String(line.prefix(budget - 2)) + "…" }
            if size + line.count + 1 > budget, !current.isEmpty {
                result.append(current)
                current = []
                size = 0
            }
            current.append(line)
            size += line.count + 1
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    /// Last resort after maxRounds: keep the newest lines that fit.
    static func dropOldest(_ lines: [String], budget: Int) -> [String] {
        let marker = "(начало окна не поместилось в контекст и опущено)"
        var kept: [String] = []
        var size = marker.count + 1
        for line in lines.reversed() {
            guard size + line.count + 1 <= budget else { break }
            kept.append(line)
            size += line.count + 1
        }
        return [marker] + kept.reversed()
    }

    // MARK: - Prompts

    static let systemPrompt = """
        Ты помогаешь владельцу разбираться в его собственных разговорах. Тебе дают расшифровку, которую \
        автоматически сделало распознавание речи, и вопрос владельца о ней.

        Как читать расшифровку:
        - Каждая строка это реплика: [время] говорящий: текст.
        - «Я» это сам владелец (его микрофон). «Собеседник» это звук с компьютера, обычно другая сторона звонка \
        или видео.
        - Распознавание ошибается: встречаются неверно услышанные слова, обрывки и повторы одной и той же фразы. \
        Восстанавливай смысл по контексту, но не додумывай.
        - Если вместо расшифровки даны заметки, это сжатый пересказ той же расшифровки.

        Как отвечать:
        - На языке вопроса.
        - Кратко и конкретно, списками, без вступлений и общих слов.
        - Указывай время в скобках, например (14:05), когда это помогает найти место в разговоре.
        - Опирайся только на расшифровку. Не придумывай факты, имена, числа и договорённости, которых в ней нет.
        - Если в расшифровке нет ответа на вопрос, так и скажи.
        """

    static let compressPrompt = """
        Ты сжимаешь часть расшифровки разговоров в заметки. По заметкам потом ответят на вопрос владельца обо всём \
        окне, а саму расшифровку уже не покажут, поэтому всё нужное должно остаться в заметках.

        Расшифровку сделало автоматическое распознавание речи: возможны ошибки и повторы. «Я» это владелец, \
        «Собеседник» это звук с компьютера (обычно другая сторона звонка). Если на входе уже заметки, сожми их ещё.

        Сохрани:
        - факты и решения;
        - задачи и поручения: кто делает, что и к какому сроку;
        - имена, названия, числа, даты и время;
        - всё, что относится к вопросу владельца.
        Время указывай в скобках, например (14:05). Повторы и пустую болтовню выбрасывай.

        Пиши кратко, пунктами, на языке расшифровки. Ничего не добавляй от себя. Только заметки, без вступления \
        и выводов.
        """

    static func compressMessages(_ lines: [String], question: String, windowTitle: String) -> [ChatMessage] {
        [
            .system(compressPrompt),
            .user("""
                Окно: \(windowTitle)
                Вопрос владельца: \(question)

                Расшифровка:
                \(lines.joined(separator: "\n"))
                """),
        ]
    }

    static func answerMessages(_ lines: [String], notes: Bool, question: String, windowTitle: String, now: Date) -> [ChatMessage] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = "EEEE, d MMMM yyyy, HH:mm"
        return [
            .system(systemPrompt),
            .user("""
                Окно: \(windowTitle)
                Сейчас: \(formatter.string(from: now))

                \(notes ? "Заметки по расшифровке" : "Расшифровка"):
                \(lines.joined(separator: "\n"))

                Вопрос: \(question)
                """),
        ]
    }
}
