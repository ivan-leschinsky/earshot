import FluidAudio
import Foundation

let version: AsrModelVersion = switch CommandLine.arguments[1] { case "redux": .redux; case "ultra": .ultra; default: .v3 }
let base = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support/Earshot/Models")
let t0 = Date()
let models = try await AsrModels.downloadAndLoad(to: base.appending(path: "asr"), version: version) { p in
    print("progress", p.fractionCompleted, p.phase)
}
print("load", Date().timeIntervalSince(t0))
let asr = AsrManager(config: .default)
try await asr.loadModels(models)
for path in CommandLine.arguments.dropFirst(2) {
    let samples = try AudioConverter().resampleAudioFile(path: path)
    var state = try TdtDecoderState(decoderLayers: await asr.decoderLayerCount)
    let t1 = Date()
    let r = try await asr.transcribe(samples, decoderState: &state)
    print(String(format: "%.2fs audio=%.1fs", Date().timeIntervalSince(t1), Double(samples.count) / 16000), r.text)
}
