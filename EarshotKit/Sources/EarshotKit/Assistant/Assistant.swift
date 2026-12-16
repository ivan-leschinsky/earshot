import Foundation

public enum AssistantEvent: Sendable, Equatable {
    /// Progress text for the UI ("Condensing part 2 of 5…").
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
    /// How the owner is called, in any languages ("Ivan, Vanya, Иван"); empty if unknown.
    let ownerNames: String
    let language: AppLanguage
    let complete: Complete
    let stream: Stream
    var text: AssistantText { .of(language) }

    public init(
        contextTokens: Int, ownerNames: String = "", language: AppLanguage = .current, complete: @escaping Complete,
        stream: @escaping Stream
    ) {
        self.contextTokens = contextTokens
        self.ownerNames = ownerNames
        self.language = language
        self.complete = complete
        self.stream = stream
    }

    public init(client: LLMClient, contextTokens: Int, ownerNames: String = "") {
        self.init(
            contextTokens: contextTokens, ownerNames: ownerNames, complete: { try await client.complete($0) },
            stream: { client.stream($0) })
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
        var lines = Self.transcriptText(utterances, language: language)
        guard !lines.isEmpty else {
            emit(.delta(text.empty))
            return
        }

        let budget = charBudget
        var round = 0
        while Self.size(lines) > budget {
            guard round < Self.maxRounds else {
                lines = Self.dropOldest(lines, budget: budget, marker: text.omitted)
                break
            }
            round += 1
            let parts = Self.chunks(lines, budget: budget)
            var notes: [String] = []
            for (index, part) in parts.enumerated() {
                try Task.checkCancellation()
                emit(.status(text.compressing(round, index + 1, parts.count)))
                notes.append(try await complete(compressMessages(part, question: question, windowTitle: windowTitle)))
            }
            lines = notes.flatMap { $0.split(separator: "\n").map(String.init) }
                .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        }

        try Task.checkCancellation()
        emit(.status(round == 0 ? text.answering : text.answeringFromNotes))
        let messages = answerMessages(lines, notes: round > 0, question: question, windowTitle: windowTitle, now: now)
        for try await delta in stream(messages) {
            try Task.checkCancellation()
            emit(.delta(delta))
        }
    }

    /// One line per utterance: "[14:05] Me: …"; "[15.11 14:05] …" when the utterances span several days.
    public static func transcriptText(
        _ utterances: [Utterance], language: AppLanguage = .current, calendar: Calendar = .current
    ) -> [String] {
        let labels = AssistantText.of(language)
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
            let speaker = utterance.speaker.map { SpeakerLabel.title($0, in: language) }
                ?? (utterance.source == .microphone ? labels.me : labels.speaker)
            return "[\(stamp)] \(speaker): \(text)"
        }
    }

    // MARK: - Speaker names

    /// Names in one line: whom the speaker addresses by name, and the name they give themselves.
    public struct Mentions: Sendable, Equatable {
        public var addressed: [String] = []
        public var own: String?

        public init(addressed: [String] = [], own: String? = nil) {
            self.addressed = addressed
            self.own = own
        }
    }

    /// Names for the day's voices (settings: "Guess speakers' names automatically"). The model only extracts
    /// who is called by which name; who is who is worked out here, which a small model gets wrong on its own.
    public func guessSpeakerNames(_ utterances: [Utterance]) async throws -> [String: String] {
        var spoken = utterances.filter { $0.speaker != nil && !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
        while Self.size(Self.transcriptText(spoken, language: language)) > charBudget, !spoken.isEmpty { spoken.removeFirst() }
        guard spoken.contains(where: { $0.speaker != SpeakerLabel.owner }) else { return [:] }
        let lines = Self.transcriptText(spoken, language: language).enumerated().map { "\($0.offset + 1). \($0.element)" }
        let reply = try await complete([.system(text.mentions), .user(lines.joined(separator: "\n"))])
        let mentions = Self.parseMentions(reply, count: spoken.count)
        return Self.inferNames(
            spoken.enumerated().map { ($0.element.speaker!, mentions[$0.offset] ?? Mentions()) }, ownerNames: ownerNames)
    }

    /// The JSON array of the reply, keyed by 0-based line index.
    static func parseMentions(_ reply: String, count: Int) -> [Int: Mentions] {
        guard let open = reply.firstIndex(of: "["), let close = reply.lastIndex(of: "]"), open < close,
            let items = try? JSONSerialization.jsonObject(with: Data(reply[open...close].utf8)) as? [[String: Any]]
        else { return [:] }
        func clean(_ value: Any?) -> String? {
            guard let name = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                !name.isEmpty, name.count <= 40
            else { return nil }
            return name
        }
        return items.reduce(into: [:]) { result, item in
            guard let n = item["n"] as? Int, (1...count).contains(n) else { return }
            let addressed = (item["addressed"] as? [Any] ?? []).compactMap(clean)
            let own = clean(item["self"])
            if !addressed.isEmpty || own != nil { result[n - 1] = Mentions(addressed: addressed, own: own) }
        }
    }

    /// Who is who from who calls whom:
    /// - introducing oneself is strong evidence (+5);
    /// - a name in an address goes to the next voices that answer (+2, then +1);
    /// - whoever says a name in an address is not that person;
    /// - the owner's names are never given to anyone else;
    /// - a name left over with exactly one unnamed voice that never said it goes to that voice.
    static func inferNames(_ lines: [(speaker: String, mentions: Mentions)], ownerNames: String) -> [String: String] {
        let owner = Set(ownerNames.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() })
        var score: [String: [String: Int]] = [:]
        var addressedBy: [String: Set<String>] = [:]
        var spelling: [String: String] = [:]
        for (index, line) in lines.enumerated() {
            if let own = line.mentions.own {
                spelling[own.lowercased()] = own
                score[line.speaker, default: [:]][own.lowercased(), default: 0] += 5
            }
            // A model sometimes lists the speaker's own name as an address too.
            for name in line.mentions.addressed where name.lowercased() != line.mentions.own?.lowercased() {
                let key = name.lowercased()
                spelling[key] = spelling[key] ?? name
                addressedBy[line.speaker, default: []].insert(key)
                let answers = lines[(index + 1)...].filter { $0.speaker != line.speaker }.prefix(2)
                for (rank, answer) in answers.enumerated() {
                    score[answer.speaker, default: [:]][key, default: 0] += rank == 0 ? 2 : 1
                }
            }
        }
        let voices = Set(lines.map(\.speaker)).subtracting([SpeakerLabel.owner])
        let candidates = score.flatMap { label, names in names.map { (label: label, name: $0.key, score: $0.value) } }
            .filter { voices.contains($0.label) && !owner.contains($0.name) && addressedBy[$0.label]?.contains($0.name) != true }
            .sorted { ($0.score, $1.label, $1.name) > ($1.score, $0.label, $0.name) }
        var result: [String: String] = [:]
        var taken: Set<String> = []
        for candidate in candidates where result[candidate.label] == nil && !taken.contains(candidate.name) {
            result[candidate.label] = spelling[candidate.name]
            taken.insert(candidate.name)
        }
        for name in Set(addressedBy.values.flatMap { $0 }).subtracting(taken).subtracting(owner).sorted() {
            let open = voices.filter { result[$0] == nil && addressedBy[$0]?.contains(name) != true }
            if open.count == 1, let voice = open.first {
                result[voice] = spelling[name]
                taken.insert(name)
            }
        }
        return result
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
    static func dropOldest(_ lines: [String], budget: Int, marker: String) -> [String] {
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

    private func compressMessages(_ lines: [String], question: String, windowTitle: String) -> [ChatMessage] {
        [
            .system(text.compress),
            .user("""
                \(text.period): \(windowTitle)
                \(text.ownerQuestion): \(question)

                \(text.transcript):
                \(lines.joined(separator: "\n"))
                """),
        ]
    }

    private func answerMessages(
        _ lines: [String], notes: Bool, question: String, windowTitle: String, now: Date
    ) -> [ChatMessage] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: text.dateLocale)
        formatter.dateFormat = "EEEE, d MMMM yyyy, HH:mm"
        return [
            .system(text.system + (ownerNames.isEmpty ? "" : text.ownerNames(ownerNames))),
            .user("""
                \(text.period): \(windowTitle)
                \(text.now): \(formatter.string(from: now))

                \(notes ? text.notes : text.transcript):
                \(lines.joined(separator: "\n"))

                \(text.question): \(question)
                """),
        ]
    }
}
