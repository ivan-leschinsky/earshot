import EarshotKit
import FluidAudio
import Foundation

// earshot-cli: the same pipeline as the app, without UI or microphone permissions.

let usage = """
    usage:
      earshot-cli transcribe [--model parakeet-v3|parakeet-ultra|parakeet-redux] [--store] <audio>...
          Runs files through VAD + recognition like live audio. --store appends utterances to today's transcript.
      earshot-cli models
          Lists speech models and whether they are downloaded.
      earshot-cli ask [--window 30m|today|workday|yesterday] [--model <name>] <question>
          Asks the assistant from Earshot's settings about the stored utterances of the window.
          API key, if the endpoint needs one: EARSHOT_API_KEY.
    """

var args = Array(CommandLine.arguments.dropFirst())
@MainActor func option(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    defer { args.removeSubrange(i...i + 1) }
    return args[i + 1]
}
@MainActor func flag(_ name: String) -> Bool {
    guard let i = args.firstIndex(of: name) else { return false }
    args.remove(at: i)
    return true
}
func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

let time = Date.FormatStyle().hour(.twoDigits(amPM: .omitted)).minute().second()

switch args.first {
case "models":
    for model in SpeechModel.allCases {
        let state = model.isDownloaded() ? "downloaded, \(model.sizeOnDisk() / 1_000_000) MB" : "not downloaded"
        print("\(model.rawValue.padding(toLength: 16, withPad: " ", startingAt: 0)) \(state)  \(model.directory().path)")
    }

case "transcribe":
    args.removeFirst()
    let modelName = option("--model") ?? SpeechModel.default.rawValue
    guard let model = SpeechModel(rawValue: modelName) else { fail("unknown model \(modelName)") }
    let store = flag("--store") ? TranscriptStore() : nil
    guard !args.isEmpty else { fail(usage) }

    let transcriber = Transcriber()
    let started = Date()
    try await transcriber.load(model) { phase in
        if case .compiling = phase { FileHandle.standardError.write(Data("compiling…\n".utf8)) }
    }
    let vad = try await SpeechPipeline.loadVAD()
    FileHandle.standardError.write(Data(String(format: "models ready in %.1fs\n", Date().timeIntervalSince(started)).utf8))

    for path in args {
        let samples = try AudioConverter().resampleAudioFile(path: path)
        // Pretend the file is being recorded right now, ending at this moment.
        let fileStart = Date().addingTimeInterval(-Double(samples.count) / 16_000)
        let pipeline = SpeechPipeline(transcriber: transcriber, vad: vad, settings: .init()) { utterance, _ in
            print("[\(utterance.start.formatted(time))-\(utterance.end.formatted(time))] \(utterance.lang ?? "--") \(utterance.text)")
            try? await store?.append(utterance)
        }
        let t0 = Date()
        // Feed in 100 ms pieces, like an audio callback would.
        for offset in stride(from: 0, to: samples.count, by: 1600) {
            let piece = Array(samples[offset..<min(offset + 1600, samples.count)])
            pipeline.feed(piece, from: .system, start: fileStart.addingTimeInterval(Double(offset) / 16_000))
        }
        await pipeline.finish()
        FileHandle.standardError.write(
            Data(String(format: "%@: %.1fs audio in %.2fs\n", path, Double(samples.count) / 16_000, Date().timeIntervalSince(t0)).utf8))
    }

case "ask":
    args.removeFirst()
    let defaults = UserDefaults(suiteName: DefaultsKey.suite)!
    DefaultsValue.register(in: defaults)
    let windowName = option("--window") ?? "30m"
    let modelName = option("--model")
    let window: TimeWindow
    switch windowName {
    case "today": window = .today
    case "workday": window = .workday
    case "yesterday": window = .yesterday
    default:
        guard windowName.hasSuffix("m"), let minutes = Int(windowName.dropLast()) else { fail("bad --window \(windowName)") }
        window = .lastMinutes(minutes)
    }
    let question = args.joined(separator: " ")
    guard !question.isEmpty else { fail(usage) }

    let endpoint = try await LLMEndpoint.resolve(
        baseURL: defaults.llmBaseURL, model: modelName ?? defaults.llmModel, apiKey: ProcessInfo.processInfo.environment["EARSHOT_API_KEY"],
        contextTokens: defaults.integer(forKey: DefaultsKey.llmContextTokens))
    var utterances = await TranscriptStore().utterances(in: window.interval(workdayHours: defaults.workdayHours))
    if defaults.bool(forKey: DefaultsKey.echoFilter) { utterances = EchoFilter.removingEchoes(utterances) }
    let api = endpoint.ollamaContextTokens.map { "ollama native, num_ctx \($0)" } ?? "openai"
    FileHandle.standardError.write(Data("\(window.title): \(utterances.count) utterances, \(endpoint.model), \(api)\n".utf8))
    let assistant = Assistant(client: LLMClient(endpoint: endpoint), contextTokens: defaults.integer(forKey: DefaultsKey.llmContextTokens))
    for try await event in assistant.answer(question: question, utterances: utterances, windowTitle: window.title) {
        switch event {
        case .status(let text): FileHandle.standardError.write(Data((text + "\n").utf8))
        case .delta(let text): print(text, terminator: "")
        }
    }
    print()

default:
    print(usage)
}
