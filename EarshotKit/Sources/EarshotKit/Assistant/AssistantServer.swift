import Darwin
import Foundation
import Synchronization
import os

/// The built-in assistant: llama-server from the app bundle as a child process (ADR-0021).
///
/// A separate process, so a crash of the model never stops recording and quitting it returns all the memory.
/// It listens on this Mac only and answers only requests with a key made up at every start.
public actor AssistantServer {
    private struct Running {
        let process: Process
        let model: URL
        let endpoint: LLMEndpoint
    }

    private let executable: URL
    private var running: Running?
    private var starting: Task<LLMEndpoint, Error>?
    /// For `terminateNow`, which can't wait for the actor.
    private let pid = Mutex<pid_t?>(nil)
    private let log = Logger(subsystem: "one.vano.Earshot", category: "assistant")

    /// Written by a running server, so the next launch can stop one left behind by a crash.
    private let pidFile: URL
    /// What the server printed since its last start; it never prints the conversation.
    private var logFile: URL { pidFile.deletingPathExtension().appendingPathExtension("log") }

    public init(executable: URL, pidFile: URL = EarshotPaths.root.appending(path: "assistant.pid")) {
        self.executable = executable
        self.pidFile = pidFile
        Self.stopLeftover(pidFile, executable: executable)
    }

    /// Starts the server for `model` if it isn't running yet (1 to 4 s) and returns where to send requests.
    public func endpoint(model: URL, contextTokens: Int) async throws -> LLMEndpoint {
        if let starting { _ = try? await starting.value }
        if let running, running.process.isRunning, running.model == model { return running.endpoint }
        stop()
        let task = Task { try await start(model, contextTokens: contextTokens) }
        starting = task
        defer { starting = nil }
        return try await task.value
    }

    public func stop() {
        terminateNow()
        running = nil
    }

    /// When the app quits.
    public nonisolated func terminateNow() {
        pid.withLock {
            if let pid = $0 { kill(pid, SIGTERM) }
            $0 = nil
        }
        try? FileManager.default.removeItem(at: pidFile)
    }

    private func start(_ model: URL, contextTokens: Int) async throws -> LLMEndpoint {
        let port = try Self.freePort()
        let key = UUID().uuidString
        let process = Process()
        process.executableURL = executable
        process.arguments = [
            "-m", model.path, "--host", "127.0.0.1", "--port", "\(port)", "-c", "\(contextTokens)",
            // One request at a time, no cache of earlier ones (8 GB by default), no thinking: it takes minutes.
            "-np", "1", "-cram", "0", "--reasoning", "off",
            "--no-ui", "--no-slots", "--offline",
            // The app stops the server itself; this is for a server left behind by a crash.
            "--sleep-idle-seconds", "600",
        ]
        process.environment = ["LLAMA_API_KEY": key, "HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin"]
        try? FileManager.default.createDirectory(at: pidFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: logFile.path, contents: nil)
        let output = try FileHandle(forWritingTo: logFile)
        process.standardOutput = output
        process.standardError = output
        let started = Date()
        try process.run()
        let id = process.processIdentifier
        pid.withLock { $0 = id }
        try? Data("\(id)".utf8).write(to: pidFile)

        let base = URL(string: "http://127.0.0.1:\(port)")!
        let endpoint = LLMEndpoint(
            baseURL: base.appending(path: "v1"), model: model.deletingPathExtension().lastPathComponent, apiKey: key)
        do {
            while true {
                guard process.isRunning else { throw ServerError.stopped(lastLogLine()) }
                if await Self.isHealthy(base) { break }
                guard Date().timeIntervalSince(started) < 120 else { throw ServerError.stopped(lastLogLine()) }
                try await Task.sleep(for: .milliseconds(100))
            }
        } catch {
            terminateNow()
            throw error
        }
        running = Running(process: process, model: model, endpoint: endpoint)
        log.info("Assistant server ready in \(Date().timeIntervalSince(started), format: .fixed(precision: 1))s")
        return endpoint
    }

    private static func isHealthy(_ base: URL) async -> Bool {
        var request = URLRequest(url: base.appending(path: "health"))
        request.timeoutInterval = 2
        guard let (_, response) = try? await URLSession.shared.data(for: request) else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 200
    }

    private func lastLogLine() -> String {
        let text = (try? String(contentsOf: logFile, encoding: .utf8)) ?? ""
        return text.split(separator: "\n").last.map(String.init) ?? ""
    }

    /// A port nobody listens on right now.
    private static func freePort() throws -> UInt16 {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(descriptor) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let result = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(descriptor, $0, size) == 0 ? getsockname(descriptor, $0, &size) : -1
            }
        }
        guard descriptor >= 0, result == 0 else { throw ServerError.stopped("no free port") }
        return UInt16(bigEndian: address.sin_port)
    }

    private static func stopLeftover(_ file: URL, executable: URL) {
        guard let text = try? String(contentsOf: file, encoding: .utf8), let pid = pid_t(text), pid > 1 else { return }
        var path = [UInt8](repeating: 0, count: 4096)
        // The number may belong to another program by now.
        let length = proc_pidpath(pid, &path, UInt32(path.count))
        if length > 0, String(decoding: path.prefix(Int(length)), as: UTF8.self).hasSuffix("/" + executable.lastPathComponent) {
            kill(pid, SIGTERM)
        }
        try? FileManager.default.removeItem(at: file)
    }
}

enum ServerError: LocalizedError {
    case stopped(String)

    var errorDescription: String? {
        switch self {
        case .stopped(let detail): localized("The built-in assistant did not start: \(detail)")
        }
    }
}
