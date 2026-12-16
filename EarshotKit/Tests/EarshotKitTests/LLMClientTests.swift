import Foundation
import Synchronization
import Testing
@testable import EarshotKit

@Suite struct ThinkFilterTests {
    func run(_ chunks: [String], buffered: Bool = false) -> String {
        var filter = ThinkFilter(buffered: buffered)
        return chunks.map { filter.feed($0) }.joined() + filter.finish()
    }

    @Test func plainTextPassesThroughImmediately() {
        var filter = ThinkFilter()
        #expect(filter.feed("Hello, ") == "Hello, ")
        #expect(filter.feed("world") == "world")
        #expect(filter.finish() == "")
    }

    @Test func removesThinkBlock() {
        #expect(run(["<think>hmm</think>\n\nAnswer"]) == "Answer")
        #expect(run(["a<think>x</think>b<think>y</think>c"]) == "abc")
    }

    @Test func tagsSplitAcrossChunks() {
        #expect(run(["<thi", "nk>reason", "ing</th", "ink>", "\n", "Ans", "wer <", "b>"]) == "Answer <b>")
        #expect(run(["<", "t", "h", "i", "n", "k", ">", "x", "<", "/", "think", ">", "ok"]) == "ok")
    }

    @Test func unterminatedThinkIsDropped() {
        #expect(run(["Hi <think>still thinking"]) == "Hi ")
    }

    @Test func missingOpeningTag() {
        // Buffered: everything before a stray </think> is thinking.
        #expect(run(["Okay, the user", " wants…</th", "ink>\n\nОтвет"], buffered: true) == "Ответ")
        #expect(run(["No tags at all"], buffered: true) == "No tags at all")
        #expect(run(["<think>a</think>b</think>c"], buffered: true) == "bc")
        // Unbuffered can't take back what it streamed; it only drops the tag.
        #expect(run(["reasoning</think>Answer"]) == "reasoningAnswer")
    }
}

@Suite struct SSEParseTests {
    @Test func parsesLines() {
        #expect(LLMClient.parseSSELine(#"data: {"choices":[{"delta":{"content":"Hi"}}]}"#) == .delta("Hi"))
        #expect(LLMClient.parseSSELine(#"data:{"choices":[{"delta":{"content":" there"}}]}"#) == .delta(" there"))
        #expect(LLMClient.parseSSELine("data: [DONE]") == .done)
        #expect(LLMClient.parseSSELine(": keep-alive") == nil)
        #expect(LLMClient.parseSSELine("") == nil)
        #expect(LLMClient.parseSSELine(#"data: {"choices":[{"delta":{"role":"assistant"}}]}"#) == nil)
        #expect(LLMClient.parseSSELine(#"data: {"choices":[{"delta":{"reasoning_content":"hmm"}}]}"#) == nil)
        #expect(LLMClient.parseSSELine(#"data: {"error":{"message":"overloaded"}}"#) == .error("overloaded"))
    }
}

/// Answers requests per host, so parallel tests don't share handlers.
final class StubProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest, Data) -> (status: Int, body: String)
    static let handlers = Mutex<[String: Handler]>([:])

    static func session(host: String, _ handler: @escaping Handler) -> URLSession {
        handlers.withLock { $0[host] = handler }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        return URLSession(configuration: config)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        let handler = Self.handlers.withLock { $0[url.host() ?? ""] }!
        let (status, body) = handler(request, Self.body(of: request))
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    /// URLSession hands the body to protocols as a stream.
    private static func body(of request: URLRequest) -> Data {
        if let data = request.httpBody { return data }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while case let n = stream.read(&buffer, maxLength: buffer.count), n > 0 { data.append(buffer, count: n) }
        return data
    }
}

@Suite struct LLMClientTests {
    @Test func listsModelsSorted() async throws {
        let session = StubProtocol.session(host: "models.test") { request, _ in
            guard request.url?.path() == "/v1/models" else { return (404, "wrong path \(request.url!)") }
            return (200, #"{"object":"list","data":[{"id":"qwen3:8b"},{"id":"gemma3:4b"}]}"#)
        }
        let client = LLMClient(endpoint: LLMEndpoint(baseURL: URL(string: "http://models.test/v1/")!, model: ""), session: session)
        #expect(try await client.listModels() == ["gemma3:4b", "qwen3:8b"])
    }

    @Test func streamsDeltasWithoutThinking() async throws {
        let sse = [
            ": ping",
            #"data: {"choices":[{"delta":{"role":"assistant","content":""}}]}"#,
            #"data: {"choices":[{"delta":{"content":"<thi"}}]}"#,
            #"data: {"choices":[{"delta":{"content":"nk>hidden</think>\n\n"}}]}"#,
            #"data: {"choices":[{"delta":{"content":"При"}}]}"#,
            #"data: {"choices":[{"delta":{"content":"вет"}}]}"#,
            "data: [DONE]",
            #"data: {"choices":[{"delta":{"content":"after done"}}]}"#,
        ].map { $0 + "\n\n" }.joined()
        let session = StubProtocol.session(host: "chat.test") { request, body in
            guard request.url?.path() == "/v1/chat/completions" else { return (404, "wrong path \(request.url!)") }
            guard request.value(forHTTPHeaderField: "Authorization") == "Bearer sk-1" else { return (401, "no auth") }
            let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any]
            guard json?["stream"] as? Bool == true, json?["model"] as? String == "m",
                  (json?["messages"] as? [[String: String]])?.last?["content"] == "hi"
            else { return (400, "bad body") }
            return (200, sse)
        }
        let client = LLMClient(endpoint: LLMEndpoint(baseURL: URL(string: "http://chat.test/v1")!, model: "m", apiKey: "sk-1"),
                               session: session)
        var deltas: [String] = []
        for try await delta in client.stream([.system("s"), .user("hi")]) { deltas.append(delta) }
        #expect(deltas.joined() == "Привет")
        #expect(try await client.complete([.user("hi")]) == "Привет")
    }

    @Test func noAuthHeaderWithoutKey() async throws {
        let session = StubProtocol.session(host: "noauth.test") { request, _ in
            request.value(forHTTPHeaderField: "Authorization") == nil ? (200, #"{"data":[]}"#) : (400, "unexpected auth")
        }
        let client = LLMClient(endpoint: LLMEndpoint(baseURL: URL(string: "http://noauth.test/v1")!, model: "", apiKey: ""),
                               session: session)
        #expect(try await client.listModels() == [])
    }

    @Test func httpErrorCarriesServerMessage() async throws {
        let session = StubProtocol.session(host: "err.test") { _, _ in
            (404, #"{"error":{"message":"model \"llama9\" not found, try pulling it first","type":"api_error"}}"#)
        }
        let client = LLMClient(endpoint: LLMEndpoint(baseURL: URL(string: "http://err.test/v1")!, model: "llama9"), session: session)
        do {
            _ = try await client.complete([.user("hi")])
            Issue.record("expected an error")
        } catch {
            #expect(error as? LLMError == LLMError(status: 404, message: #"model "llama9" not found, try pulling it first"#))
            #expect(error.localizedDescription.contains("404"))
            #expect(error.localizedDescription.contains("not found, try pulling it first"))
        }
        // {"error":"..."} form, and from listModels.
        let session2 = StubProtocol.session(host: "err2.test") { _, _ in (401, #"{"error":"invalid api key"}"#) }
        let client2 = LLMClient(endpoint: LLMEndpoint(baseURL: URL(string: "http://err2.test/v1")!, model: ""), session: session2)
        await #expect(throws: LLMError(status: 401, message: "invalid api key")) { try await client2.listModels() }
    }
}

/// Ollama: native /api/chat with num_ctx, so the server doesn't allocate its default 256K context (ADR-0013).
@Suite struct OllamaTests {
    @Test func parsesNDJSONLines() {
        #expect(LLMClient.parseOllamaLine(#"{"message":{"role":"assistant","content":"Hi"},"done":false}"#) == .delta("Hi"))
        #expect(LLMClient.parseOllamaLine(#"{"message":{"role":"assistant","content":""},"done":true}"#) == .done)
        #expect(LLMClient.parseOllamaLine(#"{"error":"model not found"}"#) == .error("model not found"))
        #expect(LLMClient.parseOllamaLine("") == nil)
    }

    @Test func resolveDetectsOllama() async throws {
        let ollama = StubProtocol.session(host: "ollama.test") { request, _ in
            request.url?.path() == "/api/version" ? (200, #"{"version":"0.12.0"}"#) : (404, "")
        }
        let found = try await LLMEndpoint.resolve(
            baseURL: "http://ollama.test/v1", model: "m", apiKey: nil, contextTokens: 8192, session: ollama)
        #expect(found.ollamaContextTokens == 8192)

        let other = StubProtocol.session(host: "other.test") { _, _ in (404, "") }
        let plain = try await LLMEndpoint.resolve(
            baseURL: "http://other.test/v1", model: "m", apiKey: nil, contextTokens: 8192, session: other)
        #expect(plain.ollamaContextTokens == nil)
    }

    @Test func streamsThroughNativeChatWithContextSize() async throws {
        let lines = [
            #"{"message":{"role":"assistant","content":"<think>x</think>"},"done":false}"#,
            #"{"message":{"role":"assistant","content":"При"},"done":false}"#,
            #"{"message":{"role":"assistant","content":"вет"},"done":false}"#,
            #"{"message":{"role":"assistant","content":""},"done":true}"#,
        ].joined(separator: "\n")
        let session = StubProtocol.session(host: "native.test") { request, body in
            guard request.url?.path() == "/api/chat" else { return (404, "wrong path \(request.url!)") }
            let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any]
            let options = json?["options"] as? [String: Any]
            guard json?["model"] as? String == "m", json?["stream"] as? Bool == true, json?["think"] as? Bool == false,
                  options?["num_ctx"] as? Int == 4096,
                  // complete() caps the reply so a looping model can't run for minutes in the background.
                  options?["num_predict"] as? Int == LLMClient.maxCompleteTokens
            else { return (400, "bad body") }
            return (200, lines)
        }
        var endpoint = LLMEndpoint(baseURL: URL(string: "http://native.test/v1")!, model: "m")
        endpoint.ollamaContextTokens = 4096
        let client = LLMClient(endpoint: endpoint, session: session)
        #expect(try await client.complete([.user("hi")]) == "Привет")
    }
}
