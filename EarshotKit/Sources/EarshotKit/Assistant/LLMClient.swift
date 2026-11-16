import Foundation

public struct ChatMessage: Codable, Sendable, Equatable {
    public var role: String
    public var content: String

    public init(role: String, content: String) {
        self.role = role
        self.content = content
    }

    public static func system(_ content: String) -> ChatMessage { ChatMessage(role: "system", content: content) }
    public static func user(_ content: String) -> ChatMessage { ChatMessage(role: "user", content: content) }
    public static func assistant(_ content: String) -> ChatMessage { ChatMessage(role: "assistant", content: content) }
}

/// See CONTEXT.md: "Эндпоинт". baseURL is e.g. http://localhost:11434/v1.
public struct LLMEndpoint: Sendable, Equatable {
    public var baseURL: URL
    public var model: String
    public var apiKey: String?

    public init(baseURL: URL, model: String, apiKey: String? = nil) {
        self.baseURL = baseURL
        self.model = model
        self.apiKey = apiKey
    }
}

extension LLMEndpoint {
    /// The endpoint from settings. With no model chosen, the first one the server lists.
    public static func fromSettings(_ defaults: UserDefaults, apiKey: String?) async throws -> LLMEndpoint {
        let base = defaults.string(forKey: DefaultsKey.llmBaseURL) ?? ""
        guard let url = URL(string: base), url.scheme != nil, url.host() != nil else {
            throw SettingsError("Укажите эндпоинт ассистента в настройках, например \(DefaultsValue.llmBaseURL)")
        }
        let model = defaults.string(forKey: DefaultsKey.llmModel) ?? ""
        if !model.isEmpty { return LLMEndpoint(baseURL: url, model: model, apiKey: apiKey) }
        let models = try await LLMClient(endpoint: LLMEndpoint(baseURL: url, model: "", apiKey: apiKey)).listModels()
        guard let first = models.first else { throw SettingsError("На эндпоинте \(base) нет ни одной модели") }
        return LLMEndpoint(baseURL: url, model: first, apiKey: apiKey)
    }
}

/// Settings are missing or wrong; the text tells the owner what to fix.
public struct SettingsError: LocalizedError, Sendable {
    public var errorDescription: String?

    public init(_ message: String) { errorDescription = message }
}

/// A server error; its localizedDescription is shown to the user as is.
public struct LLMError: LocalizedError, Sendable, Equatable {
    /// nil when the error came inside a 200 stream.
    public var status: Int?
    public var message: String

    public init(status: Int?, message: String) {
        self.status = status
        self.message = message
    }

    public var errorDescription: String? {
        let detail = message.isEmpty ? "" : ": \(message)"
        if let status { return "Ассистент ответил ошибкой HTTP \(status)\(detail)" }
        return "Ассистент ответил ошибкой\(detail)"
    }
}

/// One `data:` line of a Chat Completions SSE stream.
public enum SSEEvent: Sendable, Equatable {
    case delta(String)
    case done
    case error(String)
}

/// OpenAI-compatible Chat Completions client (ADR-0008).
public struct LLMClient: Sendable {
    public let endpoint: LLMEndpoint
    let session: URLSession

    public init(endpoint: LLMEndpoint, session: URLSession = .shared) {
        self.endpoint = endpoint
        self.session = session
    }

    /// GET {base}/models -> sorted model ids.
    public func listModels() async throws -> [String] {
        let (data, response) = try await session.data(for: request("models"))
        try Self.check(response, body: data)
        struct Models: Decodable {
            struct Model: Decodable { let id: String }
            let data: [Model]
        }
        return try JSONDecoder().decode(Models.self, from: data).data.map(\.id).sorted()
    }

    /// Streams content deltas with <think> blocks removed.
    public func stream(_ messages: [ChatMessage], temperature: Double = 0.3) -> AsyncThrowingStream<String, Error> {
        deltas(messages, temperature: temperature, filter: ThinkFilter())
    }

    /// The whole answer. Unlike stream(), also drops thinking that comes without an opening <think>.
    public func complete(_ messages: [ChatMessage], temperature: Double = 0.3) async throws -> String {
        var text = ""
        for try await delta in deltas(messages, temperature: temperature, filter: ThinkFilter(buffered: true)) {
            text += delta
        }
        return text
    }

    private func deltas(_ messages: [ChatMessage], temperature: Double, filter: ThinkFilter) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    struct Body: Encodable {
                        let model: String
                        let messages: [ChatMessage]
                        let temperature: Double
                        let stream: Bool
                    }
                    let body = Body(model: endpoint.model, messages: messages, temperature: temperature, stream: true)
                    var request = self.request("chat/completions")
                    request.httpMethod = "POST"
                    request.httpBody = try JSONEncoder().encode(body)
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    // Local servers may load the model and read a long prompt before the first byte.
                    request.timeoutInterval = 600

                    let (bytes, response) = try await session.bytes(for: request)
                    if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                        var data = Data()
                        for try await byte in bytes where data.count < 64_000 { data.append(byte) }
                        try Self.check(response, body: data)
                    }

                    var filter = filter
                    lines: for try await line in bytes.lines {
                        switch Self.parseSSELine(line) {
                        case .delta(let text):
                            let out = filter.feed(text)
                            if !out.isEmpty { continuation.yield(out) }
                        case .done: break lines
                        case .error(let message): throw LLMError(status: nil, message: message)
                        case nil: continue
                        }
                    }
                    let tail = filter.finish()
                    if !tail.isEmpty { continuation.yield(tail) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func request(_ path: String) -> URLRequest {
        var request = URLRequest(url: endpoint.baseURL.appending(path: path))
        if let key = endpoint.apiKey, !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    // MARK: - Pure pieces (tested directly)

    /// Parses one SSE line; nil for comments, empty lines and chunks without content (e.g. reasoning_content).
    public static func parseSSELine(_ line: String) -> SSEEvent? {
        guard line.hasPrefix("data:") else { return nil }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if payload == "[DONE]" { return .done }
        guard let json = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any] else { return nil }
        if let message = errorMessage(json) { return .error(message) }
        let choice = (json["choices"] as? [[String: Any]])?.first
        guard let content = (choice?["delta"] as? [String: Any])?["content"] as? String, !content.isEmpty else { return nil }
        return .delta(content)
    }

    /// Throws LLMError for a non-2xx response, with the server's message when it sent one.
    static func check(_ response: URLResponse, body: Data) throws {
        guard let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) else { return }
        let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        let message = json.flatMap(errorMessage)
            ?? String(decoding: body.prefix(500), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        throw LLMError(status: http.statusCode, message: message)
    }

    /// {"error":{"message":"..."}} or {"error":"..."}.
    private static func errorMessage(_ json: [String: Any]) -> String? {
        switch json["error"] {
        case let error as [String: Any]: (error["message"] as? String) ?? "\(error)"
        case let error as String: error
        default: nil
        }
    }
}

/// Removes <think>…</think> from a stream of chunks, even when a tag is split between chunks.
/// Leading whitespace of the answer is dropped too (models put "\n\n" after </think>).
public struct ThinkFilter: Sendable {
    private static let open = "<think>"
    private static let close = "</think>"

    private var pending = ""
    private var inThink = false
    /// True while text is held back because a later </think> without <think> would make it thinking.
    private var holding: Bool
    private var started = false

    /// buffered: hold text until a tag or the end, so thinking without an opening tag can be dropped.
    /// ponytail: that costs streaming, so stream() runs unbuffered and only complete() gets it.
    public init(buffered: Bool = false) {
        holding = buffered
    }

    public mutating func feed(_ chunk: String) -> String {
        pending += chunk
        var out = ""
        while true {
            if inThink {
                guard let end = pending.range(of: Self.close) else {
                    pending = String(pending.suffix(Self.partialTagLength(pending, [Self.close])))
                    break
                }
                pending = String(pending[end.upperBound...])
                inThink = false
                continue
            }
            let open = pending.range(of: Self.open)
            if let close = pending.range(of: Self.close), open.map({ close.lowerBound < $0.lowerBound }) ?? true {
                // Stray </think>: what was held before it was thinking.
                if !holding { out += pending[..<close.lowerBound] }
                pending = String(pending[close.upperBound...])
                holding = false
                continue
            }
            if let open {
                out += pending[..<open.lowerBound]
                pending = String(pending[open.upperBound...])
                inThink = true
                holding = false
                continue
            }
            if holding { break }
            let keep = Self.partialTagLength(pending, [Self.open, Self.close])
            out += pending.dropLast(keep)
            pending = String(pending.suffix(keep))
            break
        }
        return trimStart(out)
    }

    public mutating func finish() -> String {
        defer { pending = "" }
        return inThink ? "" : trimStart(pending)
    }

    private mutating func trimStart(_ text: String) -> String {
        if started { return text }
        let trimmed = String(text.drop(while: \.isWhitespace))
        started = !trimmed.isEmpty
        return trimmed
    }

    /// Length of the longest suffix of text that is a proper prefix of one of the tags.
    private static func partialTagLength(_ text: String, _ tags: [String]) -> Int {
        for length in stride(from: min(text.count, close.count - 1), to: 0, by: -1) {
            let suffix = text.suffix(length)
            if tags.contains(where: { $0.hasPrefix(suffix) }) { return length }
        }
        return 0
    }
}
