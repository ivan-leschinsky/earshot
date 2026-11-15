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
        let pipeline = SpeechPipeline(transcriber: transcriber, vad: vad, settings: .init()) { utterance in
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

default:
    print(usage)
}
