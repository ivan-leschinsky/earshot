import Foundation
import Testing

@testable import EarshotKit

@Suite struct AssistantServerTests {
    let dir = FileManager.default.temporaryDirectory.appending(path: "server-\(UUID().uuidString)")

    /// Stands in for llama-server: the same arguments, key and endpoints; writes a line to `starts` at every start.
    private func fakeServer() throws -> URL {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appending(path: "llama-server")
        let script = """
            #!/usr/bin/python3
            import http.server, json, os, sys
            a = sys.argv
            open(os.path.join(os.path.dirname(a[0]), "starts"), "a").write(a[a.index("-m") + 1] + "\\n")
            if "broken" in a[a.index("-m") + 1]: sys.exit("cannot load the model")
            class H(http.server.BaseHTTPRequestHandler):
                def do_GET(self):
                    ok = self.path == "/health" or self.headers.get("Authorization") == "Bearer " + os.environ["LLAMA_API_KEY"]
                    body = json.dumps({"data": [{"id": "fake"}]} if ok else {"error": {"message": "wrong key"}}).encode()
                    self.send_response(200 if ok else 401); self.end_headers(); self.wfile.write(body)
                def log_message(self, *_): pass
            http.server.HTTPServer((a[a.index("--host") + 1], int(a[a.index("--port") + 1])), H).serve_forever()
            """
        try Data(script.utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        return file
    }

    private var starts: [String] {
        ((try? String(contentsOf: dir.appending(path: "starts"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    @Test func startsOnceAnswersWithItsKeyAndStops() async throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let pidFile = dir.appending(path: "assistant.pid")
        let server = AssistantServer(executable: try fakeServer(), pidFile: pidFile)
        let (first, second) = (URL(filePath: "/models/a.gguf"), URL(filePath: "/models/b.gguf"))

        async let one = server.endpoint(model: first, contextTokens: 1024)
        async let two = server.endpoint(model: first, contextTokens: 1024)
        let (a, b) = try await (one, two)
        #expect(a == b && starts == ["/models/a.gguf"], "two questions at once share one server")
        #expect(a.baseURL.host() == "127.0.0.1")
        #expect(try await LLMClient(endpoint: a).listModels() == ["fake"])
        var stranger = a
        stranger.apiKey = "guess"
        await #expect(throws: LLMError.self) { try await LLMClient(endpoint: stranger).listModels() }
        let pid = try #require(pid_t(String(contentsOf: pidFile, encoding: .utf8)))

        let c = try await server.endpoint(model: second, contextTokens: 1024)
        #expect(starts == ["/models/a.gguf", "/models/b.gguf"] && c.apiKey != a.apiKey, "another model, another server")
        #expect(kill(pid, 0) != 0, "the first one is gone")

        await server.stop()
        #expect(!FileManager.default.fileExists(atPath: pidFile.path))
        await #expect(throws: (any Error).self) { try await LLMClient(endpoint: c).listModels() }
        #expect(try await LLMClient(endpoint: server.endpoint(model: second, contextTokens: 1024)).listModels() == ["fake"], "starts again")
        await server.stop()
    }

    @Test func reportsWhyItDidNotStart() async throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let server = AssistantServer(executable: try fakeServer(), pidFile: dir.appending(path: "assistant.pid"))
        let error = await #expect(throws: ServerError.self) {
            try await server.endpoint(model: URL(filePath: "/models/broken.gguf"), contextTokens: 1024)
        }
        #expect(error?.localizedDescription.contains("cannot load the model") == true)
    }
}

@Suite struct BuiltInModelTests {
    @Test func newUsersGetTheBuiltInAssistantOthersKeepTheirServer() throws {
        func defaults(_ body: (UserDefaults) -> Void) -> UserDefaults {
            let defaults = UserDefaults(suiteName: "earshot-tests-\(UUID().uuidString)")!
            body(defaults)
            DefaultsValue.register(in: defaults)
            return defaults
        }
        let new = defaults { $0.chooseAssistant(usedBefore: false, lowMemory: false) }
        #expect(new.assistantProvider == .builtIn && new.bool(forKey: DefaultsKey.autoSpeakerNames))
        #expect(new.assistantContextTokens == new.builtInModel.contextTokens)
        let small = defaults { $0.chooseAssistant(usedBefore: false, lowMemory: true) }
        #expect(small.assistantProvider == .builtIn && !small.bool(forKey: DefaultsKey.autoSpeakerNames))
        let old = defaults { $0.chooseAssistant(usedBefore: true, lowMemory: true) }
        #expect(old.assistantProvider == .server && old.bool(forKey: DefaultsKey.autoSpeakerNames))
        #expect(old.assistantContextTokens == DefaultsValue.llmContextTokens)
        let chosen = defaults {
            $0.set("builtin", forKey: DefaultsKey.llmProvider)
            $0.chooseAssistant(usedBefore: true, lowMemory: false)
        }
        #expect(chosen.assistantProvider == .builtIn, "asked once")
    }

    @Test func damagedDownloadIsRefused() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "download-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("abc".utf8).write(to: file)
        try Download.verify(file, sha256: "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        #expect(throws: DownloadError.self) { try Download.verify(file, sha256: String(repeating: "0", count: 64)) }
    }
}
